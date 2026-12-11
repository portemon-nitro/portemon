-- Battle result publication: every affected owner stages its candidate
-- first, then one synchronous publication installs them together exactly
-- once. Repeating the completion reuses the recorded receipt instead of
-- duplicating rewards, and a preparation failure leaves every live owner
-- on its last known-good state.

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
---@return table the loaded completion owner
local function requirePresent(name, behavior)
  local ok, loaded = pcall(require, name)
  Assert.isTrue(ok, "missing battle completion owner: " .. behavior .. " (" .. name .. ")")
  assert(loaded ~= nil, "the battle completion module loads")
  return loaded --[[@as table]]
end

---@return HgssMonService party owner holding one fixed mon
local function newPartyOwner()
  local catalog = CatalogFixture.makeCatalog()
  local owner = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0x22222222):capture()),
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
  local factory = CatalogFixture.makeFactory(0x33333333, catalog)
  Assert.isTrue(owner:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  return owner
end

---@return HgssBagService bag owner holding a fixed ball stock
local function newBagOwner()
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  Assert.isTrue(bag:add("POKE_BALL", 5))
  return bag
end

local T = {}

---@return HgssMonService party owner holding a full six-mon party and empty boxes
local function newFullPartyOwner()
  local catalog = CatalogFixture.makeCatalog()
  local owner = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0x22222222):capture()),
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
  local factory = CatalogFixture.makeFactory(0xB0000001, catalog)
  local species = { "CHIKORITA", "TOTODILE", "EEVEE", "CHIKORITA", "TOTODILE", "EEVEE" }
  for _, key in ipairs(species) do
    Assert.isTrue(owner:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = key }))))
  end
  Assert.equal(owner:partyCount(), 6, "the exhaustion setup needs a full party")
  return owner
end

-- A caught mon that fits nowhere must refuse during preparation with its
-- capacity context, before any live owner publishes anything.
function T.total_storage_exhaustion_refuses_before_any_publication()
  local Committer = requirePresent(COMMITTER_MODULE, "capture overflow staging")
  local owner = newFullPartyOwner()
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(0xB0000002, catalog)
  local filler = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE" }))
  local filling = {}
  for box = 0, owner:boxCount() - 1 do
    for slot = 0, 29 do
      filling[#filling + 1] = { box = box, slot = slot, mon = filler }
    end
  end
  local staged, stageErr = owner:preparePcChanges({
    partyRevision = owner:partyRevision(),
    boxRevision = owner:boxRevision(),
  }, { boxUpdates = filling })
  Assert.notNil(staged, "the exhaustion setup fills every box slot: " .. tostring(stageErr))
  assert(staged ~= nil, "the filling preparation stages")
  staged.publish()
  for box = 0, owner:boxCount() - 1 do
    for slot = 0, 29 do
      Assert.notNil(owner:boxMon(box, slot), "every box slot is occupied before the attempt")
    end
  end
  local partyRevision = owner:partyRevision()
  local boxRevision = owner:boxRevision()
  local caught = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
  local ok, err = pcall(Committer.prepare, {
    outcome = { id = "outcome-storage-exhausted", result = "capture" },
    partyOwner = owner,
    partyUpdates = {},
    captures = { { captureId = "exhausted-1", success = true, mon = caught } },
  })
  Assert.isFalse(ok, "total exhaustion refuses during preparation")
  Assert.isTrue(
    type(err) == "string" and err:find("box", 1, true) ~= nil,
    "the refusal names box capacity: " .. tostring(err)
  )
  Assert.equal(owner:partyRevision(), partyRevision, "the refusal publishes no party change")
  Assert.equal(owner:boxRevision(), boxRevision, "the refusal publishes no box change")
end

function T.staged_owners_publish_together_exactly_once()
  local party = newPartyOwner()
  local bag = newBagOwner()
  local partyRevision = party:partyRevision()
  local bagRevision = bag:revision()
  local update = party:partyMon(0)
  update.heldItem = "SITRUS_BERRY"
  local partyPrep, partyReason = party:preparePartyChanges(partyRevision, { { slot = 0, mon = update } })
  assert(partyPrep ~= nil, "a current party revision stages: " .. tostring(partyReason))
  local bagPrep, bagReason =
    bag:prepareInventoryChanges(bagRevision, { { op = "take", item = "POKE_BALL", quantity = 1 } })
  assert(bagPrep ~= nil, "a current bag revision stages: " .. tostring(bagReason))
  Assert.isTrue(partyPrep.isCurrent(), "the party candidate stays current before publication")
  Assert.isTrue(bagPrep.isCurrent(), "the bag candidate stays current before publication")
  Assert.equal(party:partyMon(0).heldItem, "NONE", "staging leaves the live party alone")
  Assert.equal(bag:quantity("POKE_BALL"), 5, "staging leaves the live bag alone")

  local Committer = requirePresent(COMMITTER_MODULE, "cross-owner result publication")
  Assert.isTrue(type(Committer.prepare) == "function", "the committer stages every owner before publishing")
  Assert.isTrue(type(Committer.commit) == "function", "the committer publishes staged owners synchronously")

  local outcome = { id = "outcome-together-once", result = "win" }
  local prepared = Committer.prepare({ outcome = outcome, party = partyPrep, bag = bagPrep })
  local receipt = Committer.commit(prepared)
  Assert.isTrue(receipt.committed, "the first commit publishes the staged owners")
  Assert.equal(party:partyRevision(), partyRevision + 1, "the party publishes exactly once")
  Assert.equal(bag:revision(), bagRevision + 1, "the bag publishes exactly once")
  Assert.equal(party:partyMon(0).heldItem, "SITRUS_BERRY", "the staged party update lands")
  Assert.equal(bag:quantity("POKE_BALL"), 4, "the staged ball consumption lands")

  Assert.isTrue(bag:add("POKE_BALL", 1), "an external owner change advances the bag after commit")
  local partyRevisionAfterCommit = party:partyRevision()
  local bagRevisionAfterExternalChange = bag:revision()
  local repeatReceipt = Committer.commit(prepared)
  Assert.equal(repeatReceipt, receipt, "a repeated completion returns the identical receipt")
  Assert.equal(repeatReceipt.outcomeId, receipt.outcomeId, "a repeated completion reuses the recorded receipt")
  Assert.equal(party:partyRevision(), partyRevisionAfterCommit, "a repeated completion never republishes the party")
  Assert.equal(bag:revision(), bagRevisionAfterExternalChange, "a repeated completion never republishes inventory")
  Assert.equal(bag:quantity("POKE_BALL"), 5, "a repeated completion preserves the later inventory change")
end

function T.failed_preparation_leaves_every_live_owner_unchanged()
  local party = newPartyOwner()
  local bag = newBagOwner()
  local partyBefore = party:partyMon(0)
  local partyRevision = party:partyRevision()
  local bagRevision = bag:revision()
  local badUpdate = party:partyMon(0)
  badUpdate.heldItem = "SITRUS_BERRY"

  local staleParty, partyReason = party:preparePartyChanges(partyRevision + 1, { { slot = 0, mon = badUpdate } })
  Assert.isNil(staleParty)
  Assert.equal(partyReason, "stale")
  local staleBag, bagReason =
    bag:prepareInventoryChanges(bagRevision + 1, { { op = "take", item = "POKE_BALL", quantity = 1 } })
  Assert.isNil(staleBag)
  Assert.equal(bagReason, "stale")
  Assert.deepEqual(party:partyMon(0), partyBefore, "a stale party staging touches nothing")
  Assert.equal(party:partyRevision(), partyRevision, "a stale party staging moves no revision")
  Assert.equal(bag:quantity("POKE_BALL"), 5, "a stale bag staging touches nothing")
  Assert.equal(bag:revision(), bagRevision, "a stale bag staging moves no revision")

  local Committer = requirePresent(COMMITTER_MODULE, "atomic cross-owner failure handling")
  local outcome = { id = "outcome-failed-leaves-clean", result = "win" }
  local ok, err = pcall(Committer.prepare, { outcome = outcome, party = staleParty, bag = staleBag })
  Assert.isFalse(ok, "an invalid candidate batch never reaches publication: " .. tostring(err))
  Assert.deepEqual(party:partyMon(0), partyBefore, "a failed batch preserves the last known-good party")
  Assert.equal(bag:quantity("POKE_BALL"), 5, "a failed batch preserves the last known-good bag")
end

function T.stale_candidates_fail_at_commit_before_any_swap()
  local party = newPartyOwner()
  local bag = newBagOwner()
  local partyRevision = party:partyRevision()
  local update = party:partyMon(0)
  update.heldItem = "SITRUS_BERRY"
  local partyPrep = assert(party:preparePartyChanges(partyRevision, { { slot = 0, mon = update } }))
  local bagPrep =
    assert(bag:prepareInventoryChanges(bag:revision(), { { op = "take", item = "POKE_BALL", quantity = 1 } }))

  local Committer = requirePresent(COMMITTER_MODULE, "cross-owner result publication")
  local prepared = Committer.prepare({
    outcome = { id = "outcome-stale-at-commit", result = "win" },
    party = partyPrep,
    bag = bagPrep,
  })
  Assert.isTrue(bag:add("POKE_BALL", 1), "a live restock moves the bag revision after staging")
  Assert.isFalse(bagPrep.isCurrent(), "the staged bag candidate is stale now")

  local ok, err = pcall(Committer.commit, prepared)
  Assert.isFalse(ok, "a stale candidate never publishes: " .. tostring(err))
  Assert.equal(party:partyMon(0).heldItem, "NONE", "the party keeps its last known-good state")
  Assert.equal(party:partyRevision(), partyRevision, "the party publishes nothing")
  Assert.equal(bag:quantity("POKE_BALL"), 6, "the bag keeps only its live restock")
end

function T.independent_transactions_with_the_same_outcome_id_both_publish()
  local Committer = requirePresent(COMMITTER_MODULE, "cross-owner result publication")
  local firstBag = newBagOwner()
  local secondBag = newBagOwner()
  local outcome = { id = "same-launch-id", result = "win" }
  local firstPrepared = Committer.prepare({
    outcome = outcome,
    bag = assert(firstBag:prepareInventoryChanges(firstBag:revision(), {
      { op = "take", item = "POKE_BALL", quantity = 1 },
    })),
  })
  local secondPrepared = Committer.prepare({
    outcome = outcome,
    bag = assert(secondBag:prepareInventoryChanges(secondBag:revision(), {
      { op = "take", item = "POKE_BALL", quantity = 2 },
    })),
  })

  local firstReceipt = Committer.commit(firstPrepared)
  local secondReceipt = Committer.commit(secondPrepared)
  Assert.isTrue(firstReceipt ~= secondReceipt, "each preparation owns its receipt")
  Assert.equal(firstReceipt.outcomeId, secondReceipt.outcomeId, "both receipts retain the textual outcome id")
  Assert.equal(firstBag:quantity("POKE_BALL"), 4, "the first transaction publishes to its bag")
  Assert.equal(secondBag:quantity("POKE_BALL"), 3, "the second transaction publishes to its independent bag")
end

function T.dex_knowledge_publishes_through_the_committer()
  local PokedexKnowledge = require("libs.hgss.src.mons.PokedexKnowledge")
  local PokedexDexFixture = require("libs.hgss.tests.mons.pokedex_dex_fixture")
  local dex = PokedexKnowledge.new(PokedexDexFixture.refsForSpecies({ "CHIKORITA", "EEVEE" }))
  local staged = dex:capture("EEVEE")
  local Committer = requirePresent(COMMITTER_MODULE, "cross-owner result publication")
  local prepared = Committer.prepare({ outcome = { id = "outcome-dex-through-commit", result = "win" }, dex = staged })
  local receipt = Committer.commit(prepared)
  Assert.isTrue(receipt.committed, "the dex batch commits")
  Assert.isTrue(dex:isCaught("EEVEE"), "the staged caught knowledge lands")
  Assert.isTrue(dex:isSeen("EEVEE"), "a caught mon counts as seen")
  local revision = dex:revision()
  Committer.commit(prepared)
  Assert.equal(dex:revision(), revision, "a repeated commit never republishes dex facts")
end

function T.roamer_writeback_applies_before_owner_swaps()
  local Fixture = require("libs.hgss.tests.encounter_fixture")
  local HgssRoamerState = require("libs.hgss.src.encounters.HgssRoamerState")
  local refs = Fixture.refs()
  local state = HgssRoamerState.new({
    records = { Fixture.roamerRecord(Fixture.roamerMon(), 11, "roaming", 0) },
    species = refs.species,
    maps = refs.maps,
  })
  local Committer = requirePresent(COMMITTER_MODULE, "cross-owner result publication")
  local prepared = Committer.prepare({
    outcome = { id = "outcome-roamer-through-commit", result = "capture" },
    roamer = { owner = state, key = "roamer-eevee", outcome = "captured", expectedRevision = 0, details = {} },
  })
  local receipt = Committer.commit(prepared)
  Assert.isTrue(receipt.committed, "the roamer outcome commits")
  Assert.equal(receipt.roamer.lifecycle, "caught", "the receipt carries the settled roamer")
  local ok = pcall(state.prepareEncounter, state, "roamer-eevee")
  Assert.isFalse(ok, "a caught roamer no longer offers encounters")
  local repeatReceipt = Committer.commit(prepared)
  Assert.equal(repeatReceipt.outcomeId, receipt.outcomeId, "a repeated commit reuses the receipt")
end

function T.failing_roamer_writeback_leaves_staged_owners_alone()
  local party = newPartyOwner()
  local partyRevision = party:partyRevision()
  local update = party:partyMon(0)
  update.heldItem = "SITRUS_BERRY"
  local partyPrep = assert(party:preparePartyChanges(partyRevision, { { slot = 0, mon = update } }))
  local Fixture = require("libs.hgss.tests.encounter_fixture")
  local HgssRoamerState = require("libs.hgss.src.encounters.HgssRoamerState")
  local refs = Fixture.refs()
  local state = HgssRoamerState.new({
    records = { Fixture.roamerRecord(Fixture.roamerMon(), 11, "roaming", 0) },
    species = refs.species,
    maps = refs.maps,
  })
  local Committer = requirePresent(COMMITTER_MODULE, "cross-owner result publication")
  local prepared = Committer.prepare({
    outcome = { id = "outcome-roamer-stale-rejected", result = "flee" },
    party = partyPrep,
    roamer = {
      owner = state,
      key = "roamer-eevee",
      outcome = "fled",
      expectedRevision = 4,
      details = { location = 12 },
    },
  })
  local ok, err = pcall(Committer.commit, prepared)
  Assert.isFalse(ok, "a stale roamer delta never commits: " .. tostring(err))
  Assert.equal(party:partyMon(0).heldItem, "NONE", "the staged party update never lands")
  Assert.equal(party:partyRevision(), partyRevision, "the party publishes nothing")
end

-- A full party spills its capture into the first empty box slot even when
-- no box was ever renamed: untouched saves carry nil box names, which
-- read as the localized default instead of crashing preparation.
function T.full_party_capture_with_default_box_names_spills_to_first_empty_slot()
  local Committer = requirePresent(COMMITTER_MODULE, "capture overflow staging")
  local owner = newFullPartyOwner()
  Assert.isNil(owner:boxMetadata(0).name, "the spillover setup needs an unnamed default box")
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(0xB0000003, catalog)
  local caught = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
  local prepared = Committer.prepare({
    outcome = { id = "outcome-default-box-names", result = "capture" },
    partyOwner = owner,
    partyUpdates = {},
    captures = { { captureId = "default-box-1", success = true, mon = caught } },
  })
  local receipt = Committer.commit(prepared)
  Assert.isTrue(receipt.committed, "the default-named spillover commits")
  Assert.equal(#receipt.placements, 1, "the spillover reports its placement")
  Assert.equal(receipt.placements[1].destination, "box", "a full party transfers the capture")
  Assert.equal(receipt.placements[1].box, 0, "the scan starts at the active box")
  Assert.equal(receipt.placements[1].slot, 0, "the scan takes the first empty slot")
  Assert.isTrue(
    type(receipt.placements[1].boxName) == "string" and receipt.placements[1].boxName ~= "",
    "the placement names its destination box"
  )
  Assert.isTrue(
    type(receipt.placements[1].previousBoxName) == "string" and receipt.placements[1].previousBoxName ~= "",
    "the placement names the full active box"
  )
end

-- Battle publication preserves each occupant row through ordinary updates
-- and spillover, while a fresh capture appended to the party starts at
-- zero and a capture spilled to a box carries no row at all.
function T.battle_updates_and_capture_spillover_preserve_custody_rows()
  local Committer = requirePresent(COMMITTER_MODULE, "capture overflow staging")
  local owner = newFullPartyOwner()
  Assert.isTrue(
    type(owner.partyAprijuice) == "function",
    "party juice rows are missing: HgssMonService.partyAprijuice(slot0) must return the occupied slot row"
  )
  local rows = {}
  local seeding = {}
  for slot0 = 0, 5 do
    rows[#rows + 1] = {
      power = 10 + slot0,
      stamina = -10 - slot0,
      skill = slot0,
      jump = slot0 * 2,
      speed = -slot0,
    }
    seeding[#seeding + 1] = { slot = slot0, mon = owner:partyMon(slot0), aprijuice = rows[#rows] }
  end
  local seedPrep = assert(owner:preparePartyBatch(owner:partyRevision(), seeding, {}))
  seedPrep.publish()

  local damaged = owner:partyMon(0)
  damaged.condition.currentHp = math.max(1, damaged.condition.currentHp - 1)
  local evolved = owner:partyMon(1)
  evolved.nickname = "EVOLVED"
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(0xB0000010, catalog)
  local caught = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
  local prepared = Committer.prepare({
    outcome = { id = "outcome-row-custody", result = "capture" },
    partyOwner = owner,
    partyUpdates = { { slot = 0, mon = damaged }, { slot = 1, mon = evolved } },
    captures = { { captureId = "row-custody-1", success = true, mon = caught } },
  })
  local receipt = Committer.commit(prepared)
  Assert.isTrue(receipt.committed, "the spillover commit publishes")
  Assert.equal(receipt.placements[1].destination, "box", "a full party spills the capture")
  for slot0 = 0, 5 do
    Assert.deepEqual(owner:partyAprijuice(slot0), rows[slot0 + 1], "slot " .. slot0 .. " keeps its row")
  end
  Assert.equal(owner:partyMon(1).nickname, "EVOLVED", "the same-occupant update lands")

  local openParty = newPartyOwner()
  local keeper = { power = 61, stamina = 62, skill = 63, jump = 64, speed = 65 }
  local openSeed = assert(openParty:preparePartyBatch(openParty:partyRevision(), {
    { slot = 0, mon = openParty:partyMon(0), aprijuice = keeper },
  }, {}))
  openSeed.publish()
  local fresh = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE" }))
  local appendPrepared = Committer.prepare({
    outcome = { id = "outcome-row-append", result = "capture" },
    partyOwner = openParty,
    partyUpdates = {},
    captures = { { captureId = "row-append-1", success = true, mon = fresh } },
  })
  local appendReceipt = Committer.commit(appendPrepared)
  Assert.isTrue(appendReceipt.committed, "the appended capture commits")
  Assert.deepEqual(openParty:partyAprijuice(0), keeper, "the resident keeps its row")
  Assert.deepEqual(
    openParty:partyAprijuice(1),
    { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
    "a fresh party capture starts at zero"
  )
end

-- A contest-mode capture through the committer spends no ordinary
-- placement: the caught mon rides the receipt as a detached candidate,
-- party updates still publish, and repeating the commit reuses the one
-- receipt without inserting anything.
function T.contest_capture_commits_detached_without_party_or_box_placement()
  local Committer = requirePresent(COMMITTER_MODULE, "battle results publish through the committer")
  local owner = newPartyOwner()
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(0xC04C0001, catalog)
  local caught = factory:createNormal(CatalogFixture.normalRequest({ species = "PICHU", level = 6 }))
  local usedLead = owner:partyMon(0)
  usedLead.condition.currentHp = math.max(1, usedLead.condition.currentHp - 2)
  local prepared = Committer.prepare({
    outcome = {
      id = "contest-commit-1",
      result = "capture",
      captureContext = { mode = "contest", sessionId = "contest-session-1", ballsRemaining = 19 },
    },
    partyOwner = owner,
    partyUpdates = { { slot = 0, mon = usedLead } },
    captures = { { captureId = "contest-commit-1", success = true, mon = caught } },
  })
  local receipt = Committer.commit(prepared)
  Assert.isTrue(receipt.committed, "the contest settlement commits")
  Assert.deepEqual(receipt.placements, {}, "a contest capture receives no party placement")
  Assert.equal(receipt.mode, "contest", "the receipt names the contest mode")
  Assert.equal(#receipt.candidates, 1, "the receipt carries the one detached candidate")
  Assert.deepEqual(receipt.candidates[1].mon, caught, "the candidate keeps its caught record")
  Assert.deepEqual(owner:partyMon(0), usedLead, "the used-lead update publishes")
  Assert.equal(owner:partyCount(), 1, "the candidate joins no party slot")
  local repeated = Committer.commit(prepared)
  Assert.isTrue(repeated == receipt, "repeating the commit reuses the recorded receipt")
  Assert.equal(owner:partyCount(), 1, "repeating the commit inserts nothing")
end

return { tests = T }
