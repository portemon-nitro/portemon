-- PC custody actions: source transfers are prepared against the live mon
-- service and publish only after every domain candidate is current.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local ItemFixture = require("libs.items.tests.item_fixture")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local PcStorageActions = require("libs.hgss.src.field.PcStorageActions")

local T = {}

local function services()
  local catalog = CatalogFixture.makeCatalog()
  local mons = HgssMonService.new({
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
  })
  local factory = CatalogFixture.makeFactory(0x55555555, catalog)
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  return mons, bag
end

local function partyUpdate(mons, slot, change)
  local mon = mons:partyMon(slot)
  change(mon)
  local preparation = assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = slot, mon = mon } }))
  preparation.publish()
end

local function boxUpdate(mons, box, slot, mon)
  local preparation = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = box, slot = slot, mon = mon } } }))
  preparation.publish()
end

-- Occupies every medicine slot while keeping one chosen item out, so an
-- addition of that item can only fit once a slot frees up.
local function fillMedicineExcept(bag, excluded)
  local catalog = bag:catalog()
  for nativeId = 0, 536 do
    if #bag:pocketItems("medicine") >= catalog:pocket("medicine").capacity then
      break
    end
    local key = catalog:itemKeyByNativeId(nativeId)
    if key ~= excluded and catalog:item(key).pocket == "medicine" and bag:quantity(key) == 0 then
      Assert.isTrue(bag:add(key, 1), "setup must occupy the medicine pocket")
    end
  end
  Assert.equal(#bag:pocketItems("medicine"), catalog:pocket("medicine").capacity, "setup fills every medicine slot")
end

local function authoredMail()
  return {
    schema = "g4-mail-v1",
    type = 0,
    author = { trainerId = 12345, name = "MISTY", gender = 1, language = 2, game = 8 },
    icons = {
      { species = "CHIKORITA", form = 0, palette = 2 },
      false,
      { species = "TOTODILE", form = 0, palette = 1 },
    },
    lines = {
      { template = "mail-template:0:0", words = { "1", false } },
      { template = "mail-template:0:1", words = { "2", "3" } },
      { template = "mail-template:0:2", words = { "4", false } },
    },
  }
end

function T.deposit_and_withdraw_keep_single_custody_and_apply_route_normalization()
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  local original = mons:partyMon(0)
  original.condition.currentHp = 1
  original.moves[1].pp = 1
  original.moves[1].ppUps = 2
  local update = assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 0, mon = original } }))
  update.publish()
  local before = mons:partyMon(0)
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local request = {
    kind = "deposit",
    source = { kind = "party", slot = 0 },
    destination = { kind = "box", box = 0, slot = 0 },
  }

  local preview = actions:preview(request)
  Assert.equal(preview.kind, "allowed")
  Assert.equal(mons:partyCount(), 2, "preview retains source custody")
  Assert.isNil(mons:boxMon(0, 0), "preview leaves the box untouched")
  local committed = actions:commit(preview)
  Assert.equal(committed.kind, "changed")
  Assert.equal(mons:partyCount(), 1)
  local stored = assert(mons:boxMon(0, 0))
  Assert.equal(stored.personality, before.personality)
  Assert.equal(stored.nickname, before.nickname)
  Assert.equal(stored.condition.currentHp, mons:derive(stored).maxHp, "deposit restores derived health")
  Assert.equal(stored.moves[1].pp, 49, "deposit restores PP including the two PP Ups")

  local withdraw = actions:preview({
    kind = "withdraw",
    source = { kind = "box", box = 0, slot = 0 },
    destination = { kind = "party", slot = 1 },
  })
  Assert.equal(actions:commit(withdraw).kind, "changed")
  local returned = mons:partyMon(1)
  Assert.equal(returned.personality, before.personality)
  Assert.equal(returned.condition.currentHp, mons:derive(returned).maxHp)
  Assert.deepEqual(returned.condition.effects, {}, "route normalization clears persistent conditions")
  Assert.equal(mons:partyCount(), 2)
  Assert.isNil(mons:boxMon(0, 0), "withdrawal clears the exact source address")
end

function T.stale_joint_item_preview_does_not_change_bag_or_mon()
  local mons, bag = services()
  Assert.isTrue(bag:add("POTION", 1))
  local held = mons:partyMon(0)
  held.heldItem = "POTION"
  local heldPreparation = assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 0, mon = held } }))
  heldPreparation.publish()
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local preview = actions:preview({
    kind = "takeItem",
    source = { kind = "party", slot = 0 },
    item = "POTION",
  })
  Assert.equal(preview.kind, "confirm", "taking an item always asks first")
  local beforeMon, beforeBag = mons:partyMon(0), bag:quantity("POTION")
  local external = mons:partyMon(0)
  external.heldItem = "SITRUS_BERRY"
  local changed = assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 0, mon = external } }))
  changed.publish()

  local result = actions:commit(preview, true)
  Assert.equal(result.kind, "stale")
  Assert.equal(bag:quantity("POTION"), beforeBag, "stale item transfer retains bag quantity")
  Assert.equal(mons:partyMon(0).heldItem, "SITRUS_BERRY", "stale item transfer keeps external mon change")
  Assert.equal(mons:partyMon(0).personality, beforeMon.personality)
end

function T.party_move_cannot_remove_the_last_usable_mon()
  local mons, bag = services()
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local before = mons:partyMon(0)
  local partyRevision, boxRevision = mons:partyRevision(), mons:boxRevision()
  local preview = actions:preview({
    kind = "move",
    source = { kind = "party", slot = 0 },
    destination = { kind = "box", box = 0, slot = 0 },
  })
  Assert.equal(preview.kind, "refused")
  Assert.equal(preview.reason, "last_usable")
  local committed = actions:commit(preview)
  Assert.equal(committed.kind, "refused")
  Assert.equal(committed.reason, "last_usable")
  Assert.equal(mons:partyRevision(), partyRevision)
  Assert.equal(mons:boxRevision(), boxRevision)
  Assert.deepEqual(mons:partyMon(0), before, "refused move leaves party custody intact")
  Assert.isNil(mons:boxMon(0, 0), "refused move leaves destination empty")
end

function T.refusals_follow_the_source_check_order_for_deposit_and_party_release()
  -- PCBox_State_TryDeposit and PCBox_State_TryRelease check the last usable
  -- mon before Mail and the Ball Capsule; release checks the Egg last.
  local mons, bag = services()
  partyUpdate(mons, 0, function(mon)
    mon.mail = authoredMail()
    mon.heldItem = "ITEM_9"
  end)
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local source = { kind = "party", slot = 0 }
  Assert.equal(
    actions:preview({ kind = "deposit", source = source, destination = { kind = "box", box = 0, slot = 0 } }).reason,
    "last_usable",
    "depositing the last usable mon refuses before its Mail"
  )
  Assert.equal(
    actions:preview({ kind = "release", source = source }).reason,
    "last_usable",
    "releasing the last usable mon refuses before its Mail"
  )

  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
  partyUpdate(mons, 1, function(mon)
    mon.isEgg = true
    mon.capsule = { id = 3, seals = {} }
  end)
  Assert.equal(
    actions:preview({ kind = "release", source = { kind = "party", slot = 1 } }).reason,
    "capsule_attached",
    "a party Egg reports its Ball Capsule before the Egg itself"
  )
end

function T.party_to_party_swap_preserves_both_records()
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
  partyUpdate(mons, 0, function(mon)
    mon.nickname = "FIRST"
    mon.heldItem = "POTION"
  end)
  partyUpdate(mons, 1, function(mon)
    mon.nickname = "SECOND"
    mon.moves[1].pp = 2
  end)
  local first, second = mons:partyMon(0), mons:partyMon(1)
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local result = actions:commit(actions:preview({
    kind = "swap",
    source = { kind = "party", slot = 0 },
    destination = { kind = "party", slot = 1 },
  }))
  Assert.equal(result.kind, "changed")
  Assert.deepEqual(mons:partyMon(0), second)
  Assert.deepEqual(mons:partyMon(1), first)
  Assert.equal(mons:partyCount(), 2)
end

function T.party_move_to_trailing_slot_appends_after_removal()
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
  local first, second = mons:partyMon(0), mons:partyMon(1)
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local result = actions:commit(actions:preview({
    kind = "move",
    source = { kind = "party", slot = 0 },
    destination = { kind = "party", slot = 2 },
  }))
  Assert.equal(result.kind, "changed")
  Assert.equal(mons:partyCount(), 2)
  Assert.deepEqual(mons:partyMon(0), second)
  Assert.deepEqual(mons:partyMon(1), first)
end

local function assertPartyMoveAttachmentRefused(attachment, expectedReason)
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
  partyUpdate(mons, 0, function(mon)
    if attachment == "mail" then
      mon.mail = authoredMail()
      mon.heldItem = "ITEM_9"
    else
      mon.capsule = { id = 3, seals = {} }
    end
  end)
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local partyRevision, boxRevision = mons:partyRevision(), mons:boxRevision()
  local preview = actions:preview({
    kind = "move",
    source = { kind = "party", slot = 0 },
    destination = { kind = "box", box = 0, slot = 0 },
  })

  Assert.equal(preview.kind, "refused")
  Assert.equal(preview.reason, expectedReason)
  local committed = actions:commit(preview)
  Assert.equal(committed.kind, "refused")
  Assert.equal(committed.reason, expectedReason)
  Assert.equal(mons:partyRevision(), partyRevision)
  Assert.equal(mons:boxRevision(), boxRevision)
  Assert.isNil(mons:boxMon(0, 0))
end

function T.party_move_refuses_attached_mail_without_changing_custody()
  assertPartyMoveAttachmentRefused("mail", "mail_attached")
end

function T.party_move_refuses_attached_capsule_without_changing_custody()
  assertPartyMoveAttachmentRefused("capsule", "capsule_attached")
end

function T.cross_domain_swap_checks_party_custody_independent_of_request_direction()
  local cases = {
    { name = "mail", expected = "mail_attached", attachment = "mail" },
    { name = "capsule", expected = "capsule_attached", attachment = "capsule" },
    -- PCBox_CanMoveMon refuses only an egg incoming mon when no other
    -- usable party mon remains; a fainted (non-egg) incoming mon swaps.
    { name = "last usable against fainted incoming", expected = "allowed", incoming = "fainted" },
    { name = "last usable against egg incoming", expected = "last_usable", incoming = "egg" },
    { name = "last usable with usable incoming", expected = "allowed", incoming = "usable" },
  }

  for _, case in ipairs(cases) do
    for _, partyIsSource in ipairs({ true, false }) do
      local mons, bag = services()
      if case.incoming ~= nil then
        partyUpdate(mons, 0, function(mon)
          if case.incoming ~= "usable" then
            mon.condition.currentHp = 0
          end
        end)
      else
        local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
        Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
        partyUpdate(mons, 0, function(mon)
          if case.attachment == "mail" then
            mon.mail = authoredMail()
            mon.heldItem = "ITEM_9"
          else
            mon.capsule = { id = 3, seals = {} }
          end
        end)
      end

      local factory = CatalogFixture.makeFactory(0x778899aa, mons:catalog())
      local boxMon = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
      if case.incoming == "fainted" then
        boxMon.condition.currentHp = 0
      elseif case.incoming == "egg" then
        boxMon.isEgg = true
        boxMon.condition.currentHp = 0
      end
      boxUpdate(mons, 0, 8, boxMon)

      local partyAddress = { kind = "party", slot = 0 }
      local boxAddress = { kind = "box", box = 0, slot = 8 }
      local request = {
        kind = "swap",
        source = partyIsSource and partyAddress or boxAddress,
        destination = partyIsSource and boxAddress or partyAddress,
      }
      local preview = PcStorageActions.new({ mons = mons, bag = bag }):preview(request)
      local description = case.name .. (partyIsSource and " (Party source)" or " (Box source)")
      if case.expected == "allowed" then
        Assert.equal(preview.kind, "allowed", description)
      else
        Assert.equal(preview.kind, "refused", description)
        Assert.equal(preview.reason, case.expected, description)
      end
    end
  end
end

function T.cross_domain_swap_normalizes_each_participant_for_its_destination_only()
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
  partyUpdate(mons, 0, function(mon)
    mon.condition.currentHp = 1
    mon.moves[1].pp = 1
    mon.moves[1].ppUps = 2
  end)
  local boxMon = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
  boxMon.condition.currentHp = 1
  boxMon.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
  boxMon.moves[1].pp = 1
  boxUpdate(mons, 0, 8, boxMon)
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local intent = actions:preview({
    kind = "swap",
    source = { kind = "party", slot = 0 },
    destination = { kind = "box", box = 0, slot = 8 },
  })
  Assert.equal(intent.kind, "allowed")
  Assert.equal(actions:commit(intent).kind, "changed")
  local stored = assert(mons:boxMon(0, 8))
  local returned = mons:partyMon(0)
  Assert.equal(stored.condition.currentHp, mons:derive(stored).maxHp)
  Assert.equal(stored.moves[1].pp, 49, "box-bound PP includes the two PP Ups")
  Assert.equal(returned.condition.currentHp, mons:derive(returned).maxHp)
  Assert.deepEqual(returned.condition.effects, {}, "route normalization clears persistent conditions")
  Assert.equal(returned.moves[1].pp, 1, "Party normalization preserves PP")

  local controlMons, controlBag = services()
  local controlFactory = CatalogFixture.makeFactory(0x778899aa, controlMons:catalog())
  local second = controlFactory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
  second.condition.currentHp = 1
  second.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
  second.moves[1].pp = 1
  boxUpdate(controlMons, 0, 8, second)
  boxUpdate(controlMons, 0, 9, controlFactory:createNormal(CatalogFixture.normalRequest()))
  local controlActions = PcStorageActions.new({ mons = controlMons, bag = controlBag })
  local sameDomain = controlActions:preview({
    kind = "swap",
    source = { kind = "box", box = 0, slot = 8 },
    destination = { kind = "box", box = 0, slot = 9 },
  })
  Assert.equal(controlActions:commit(sameDomain).kind, "changed")
  Assert.equal(assert(controlMons:boxMon(0, 9)).condition.currentHp, 1, "same-domain swaps keep stored health")
  Assert.equal(assert(controlMons:boxMon(0, 9)).moves[1].pp, 1, "same-domain swaps keep stored PP")
end

local function assertPartyMoveAttachmentRefused(attachment, expectedReason)
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
  partyUpdate(mons, 0, function(mon)
    if attachment == "mail" then
      mon.mail = authoredMail()
      mon.heldItem = "ITEM_9"
    else
      mon.capsule = { id = 3, seals = {} }
    end
  end)
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local partyRevision, boxRevision = mons:partyRevision(), mons:boxRevision()
  local preview = actions:preview({
    kind = "move",
    source = { kind = "party", slot = 0 },
    destination = { kind = "box", box = 0, slot = 0 },
  })

  Assert.equal(preview.kind, "refused")
  Assert.equal(preview.reason, expectedReason)
  Assert.equal(mons:partyRevision(), partyRevision)
  Assert.equal(mons:boxRevision(), boxRevision)
  Assert.isNil(mons:boxMon(0, 0))
end

function T.party_move_refuses_attached_mail_without_changing_custody()
  assertPartyMoveAttachmentRefused("mail", "mail_attached")
end

function T.party_move_refuses_attached_capsule_without_changing_custody()
  assertPartyMoveAttachmentRefused("capsule", "capsule_attached")
end

function T.cross_domain_swap_checks_party_custody_independent_of_request_direction()
  local cases = {
    { name = "mail", expected = "mail_attached", attachment = "mail" },
    { name = "capsule", expected = "capsule_attached", attachment = "capsule" },
    -- PCBox_CanMoveMon refuses only an egg incoming mon when no other
    -- usable party mon remains; a fainted (non-egg) incoming mon swaps.
    { name = "last usable against fainted incoming", expected = "allowed", incoming = "fainted" },
    { name = "last usable against egg incoming", expected = "last_usable", incoming = "egg" },
    { name = "last usable with usable incoming", expected = "allowed", incoming = "usable" },
  }

  for _, case in ipairs(cases) do
    for _, partyIsSource in ipairs({ true, false }) do
      local mons, bag = services()
      if case.incoming ~= nil then
        partyUpdate(mons, 0, function(mon)
          if case.incoming ~= "usable" then
            mon.condition.currentHp = 0
          end
        end)
      else
        local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
        Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
        partyUpdate(mons, 0, function(mon)
          if case.attachment == "mail" then
            mon.mail = authoredMail()
            mon.heldItem = "ITEM_9"
          else
            mon.capsule = { id = 3, seals = {} }
          end
        end)
      end

      local factory = CatalogFixture.makeFactory(0x778899aa, mons:catalog())
      local boxMon = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
      if case.incoming == "fainted" then
        boxMon.condition.currentHp = 0
      elseif case.incoming == "egg" then
        boxMon.isEgg = true
        boxMon.condition.currentHp = 0
      end
      boxUpdate(mons, 0, 8, boxMon)

      local partyAddress = { kind = "party", slot = 0 }
      local boxAddress = { kind = "box", box = 0, slot = 8 }
      local request = {
        kind = "swap",
        source = partyIsSource and partyAddress or boxAddress,
        destination = partyIsSource and boxAddress or partyAddress,
      }
      local preview = PcStorageActions.new({ mons = mons, bag = bag }):preview(request)
      local description = case.name .. (partyIsSource and " (Party source)" or " (Box source)")
      if case.expected == "allowed" then
        Assert.equal(preview.kind, "allowed", description)
      else
        Assert.equal(preview.kind, "refused", description)
        Assert.equal(preview.reason, case.expected, description)
      end
    end
  end
end

function T.cross_domain_swap_normalizes_each_participant_for_its_destination_only()
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
  partyUpdate(mons, 0, function(mon)
    mon.condition.currentHp = 1
    mon.moves[1].pp = 1
    mon.moves[1].ppUps = 2
  end)
  local boxMon = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
  boxMon.condition.currentHp = 1
  boxMon.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
  boxMon.moves[1].pp = 1
  boxUpdate(mons, 0, 8, boxMon)
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local intent = actions:preview({
    kind = "swap",
    source = { kind = "party", slot = 0 },
    destination = { kind = "box", box = 0, slot = 8 },
  })
  Assert.equal(intent.kind, "allowed")
  Assert.equal(actions:commit(intent).kind, "changed")
  local stored = assert(mons:boxMon(0, 8))
  local returned = mons:partyMon(0)
  Assert.equal(stored.condition.currentHp, mons:derive(stored).maxHp)
  Assert.equal(stored.moves[1].pp, 49, "box-bound PP includes the two PP Ups")
  Assert.equal(returned.condition.currentHp, mons:derive(returned).maxHp)
  Assert.deepEqual(returned.condition.effects, {}, "route normalization clears persistent conditions")
  Assert.equal(returned.moves[1].pp, 1, "Party normalization preserves PP")

  local controlMons, controlBag = services()
  local controlFactory = CatalogFixture.makeFactory(0x778899aa, controlMons:catalog())
  local second = controlFactory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
  second.condition.currentHp = 1
  second.condition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
  second.moves[1].pp = 1
  boxUpdate(controlMons, 0, 8, second)
  boxUpdate(controlMons, 0, 9, controlFactory:createNormal(CatalogFixture.normalRequest()))
  local controlActions = PcStorageActions.new({ mons = controlMons, bag = controlBag })
  local sameDomain = controlActions:preview({
    kind = "swap",
    source = { kind = "box", box = 0, slot = 8 },
    destination = { kind = "box", box = 0, slot = 9 },
  })
  Assert.equal(controlActions:commit(sameDomain).kind, "changed")
  Assert.equal(assert(controlMons:boxMon(0, 9)).condition.currentHp, 1, "same-domain swaps keep stored health")
  Assert.equal(assert(controlMons:boxMon(0, 9)).moves[1].pp, 1, "same-domain swaps keep stored PP")
end

function T.swap_items_transfers_held_items_between_party_and_box_without_bag_changes()
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x778899aa, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  local partyMon = mons:partyMon(0)
  partyMon.heldItem = "POTION"
  local preparation = assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 0, mon = partyMon } }))
  preparation.publish()
  local boxMon = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  boxMon.heldItem = "SITRUS_BERRY"
  local storage = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 8, mon = boxMon } } }))
  storage.publish()

  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local beforeBag = bag:revision()
  local intent = actions:preview({
    kind = "swapItems",
    source = { kind = "party", slot = 0 },
    destination = { kind = "box", box = 0, slot = 8 },
  })
  Assert.equal(intent.kind, "allowed")
  Assert.equal(mons:partyMon(0).heldItem, "POTION", "preview retains the source item")
  Assert.equal(assert(mons:boxMon(0, 8)).heldItem, "SITRUS_BERRY", "preview retains the destination item")
  Assert.isTrue(bag:add("POTION", 1))

  Assert.equal(actions:commit(intent).kind, "changed")
  Assert.equal(mons:partyMon(0).heldItem, "SITRUS_BERRY")
  Assert.equal(assert(mons:boxMon(0, 8)).heldItem, "POTION")
  Assert.equal(bag:quantity("POTION"), 1, "held-item swap does not publish a Bag change")
  Assert.isTrue(bag:revision() > beforeBag, "an unrelated Bag change does not stale a mon-only swap")
end

function T.griseous_orb_cannot_be_given_to_a_non_giratina()
  local mons, bag = services()
  Assert.isTrue(bag:add("ITEM_112", 1))
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local beforeMon, beforeBag = mons:partyMon(0), bag:quantity("ITEM_112")
  local intent = actions:preview({
    kind = "giveItem",
    source = { kind = "party", slot = 0 },
    item = "ITEM_112",
  })
  Assert.equal(intent.kind, "refused")
  Assert.equal(intent.reason, "griseous_orb")
  Assert.deepEqual(mons:partyMon(0), beforeMon)
  Assert.equal(bag:quantity("ITEM_112"), beforeBag)
end

-- PCBox_HandleItemCommand prints the take prompt before PCBox_TakeHeldItemToBag
-- tries Bag_AddItem, so a full Bag still asks first and only refuses at the
-- confirmed transfer.
function T.take_item_with_full_bag_asks_before_the_bag_full_refusal()
  local mons, bag = services()
  partyUpdate(mons, 0, function(mon)
    mon.heldItem = "POTION"
  end)
  fillMedicineExcept(bag, "POTION")
  Assert.isFalse(bag:hasSpace("POTION", 1), "setup must leave no room for the held Potion")
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local preview = actions:preview({ kind = "takeItem", source = { kind = "party", slot = 0 } })
  Assert.equal(preview.kind, "confirm", "taking asks before the Bag capacity is ever tried")
  local result = actions:commit(preview, true)
  Assert.equal(result.kind, "refused")
  Assert.equal(result.reason, "bag_full")
  Assert.equal(mons:partyMon(0).heldItem, "POTION", "the refused take keeps the held item on the mon")
  Assert.equal(bag:quantity("POTION"), 0, "the refused take adds nothing to the Bag")
end

-- PCBox_State_GiveItemFromBag installs the picked item directly: the PC Bag
-- is only offered for an empty hand, so there is no replacement question.
function T.give_item_to_a_holding_mon_installs_without_a_replacement_question()
  local mons, bag = services()
  Assert.isTrue(bag:add("SITRUS_BERRY", 1))
  partyUpdate(mons, 0, function(mon)
    mon.heldItem = "POTION"
  end)
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local intent = actions:preview({
    kind = "giveItem",
    source = { kind = "party", slot = 0 },
    item = "SITRUS_BERRY",
  })
  Assert.equal(intent.kind, "allowed", "giving from the Bag asks no replacement question in the PC Box")
  Assert.equal(actions:commit(intent).kind, "changed")
  Assert.equal(mons:partyMon(0).heldItem, "SITRUS_BERRY")
  Assert.equal(bag:quantity("SITRUS_BERRY"), 0)
  Assert.equal(bag:quantity("POTION"), 1, "the replaced holding returns to the Bag")
end

-- PCBox_CanSwapHeldItems screens the destination Egg, mail on either side,
-- and the Griseous Orb pair; it does not screen holdability.
function T.swap_items_does_not_screen_holdability()
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x778899bb, mons:catalog())
  partyUpdate(mons, 0, function(mon)
    mon.heldItem = "HM01"
  end)
  local boxMon = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  boxMon.heldItem = "SITRUS_BERRY"
  boxUpdate(mons, 0, 8, boxMon)
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local intent = actions:preview({
    kind = "swapItems",
    source = { kind = "party", slot = 0 },
    destination = { kind = "box", box = 0, slot = 8 },
  })
  Assert.equal(intent.kind, "allowed")
  Assert.equal(actions:commit(intent).kind, "changed")
  Assert.equal(mons:partyMon(0).heldItem, "SITRUS_BERRY")
  Assert.equal(assert(mons:boxMon(0, 8)).heldItem, "HM01")
end

-- PCBox_MovePartyMonToEnd saves and restores the moved mon's Aprijuice
-- row (pc_box.c): a trailing party move carries its row to the end slot
-- instead of zeroing it.
function T.party_move_to_trailing_slot_carries_its_aprijuice_row()
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
  local first, second = mons:partyMon(0), mons:partyMon(1)
  local row = { power = 5, stamina = 1, skill = 2, jump = 3, speed = 4 }
  local preparation = assert(mons:preparePartyChanges(mons:partyRevision(), {
    { slot = 0, mon = first, aprijuice = row },
  }))
  preparation.publish()
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local result = actions:commit(actions:preview({
    kind = "move",
    source = { kind = "party", slot = 0 },
    destination = { kind = "party", slot = 2 },
  }))
  Assert.equal(result.kind, "changed")
  Assert.deepEqual(mons:partyMon(0), second)
  Assert.deepEqual(mons:partyMon(1), first)
  Assert.deepEqual(mons:partyAprijuice(1), row, "the moved mon keeps its Aprijuice row at the trailing slot")
end

-- Box entry converts the party record to a BoxPokemon: status effects and
-- mood do not survive, and a Sky Shaymin returns to Land form with the Land
-- form's ability (BoxMon_UpdateShayminForm + UpdateBoxMonAbility).
function T.deposit_normalizes_status_mood_and_sky_shaymin()
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "SHAYMIN" }))))
  partyUpdate(mons, 1, function(mon)
    mon.form = 1
    mon.ability = "SERENE_GRACE"
    mon.mood = 7
    mon.condition.effects = { { key = "sleep", version = 1, state = { turns = 2 } } }
  end)
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local result = actions:commit(actions:preview({
    kind = "deposit",
    source = { kind = "party", slot = 1 },
    destination = { kind = "box", box = 0, slot = 0 },
  }))
  Assert.equal(result.kind, "changed")
  local stored = assert(mons:boxMon(0, 0))
  Assert.equal(stored.form, 0, "Sky Shaymin deposits in Land form")
  Assert.equal(stored.ability, "NATURAL_CURE", "the Land ability follows the form")
  Assert.equal(stored.mood, 0, "box entry clears mood")
  Assert.deepEqual(stored.condition.effects, {}, "box entry drops party status effects")
end

-- A box mon moved (not withdrawn) onto the trailing slot of a full party
-- refuses at preview instead of throwing at commit.
function T.box_move_to_full_party_trailing_slot_refuses_party_full()
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  for _ = 1, 5 do
    Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
  end
  Assert.equal(mons:partyCount(), 6)
  boxUpdate(mons, 0, 0, factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE" })))
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local partyRevision, boxRevision = mons:partyRevision(), mons:boxRevision()
  local preview = actions:preview({
    kind = "move",
    source = { kind = "box", box = 0, slot = 0 },
    destination = { kind = "party", slot = 6 },
  })
  Assert.equal(preview.kind, "refused")
  Assert.equal(preview.reason, "party_full")
  Assert.equal(mons:partyRevision(), partyRevision)
  Assert.equal(mons:boxRevision(), boxRevision)
end

-- PCBox_State_TryRelease checks last-usable/Mail/capsule only for party
-- slots; a boxed mon falls through to the egg check and releases.
function T.boxed_mon_with_mail_or_capsule_can_be_released()
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  local withMail = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
  withMail.mail = authoredMail()
  withMail.heldItem = "ITEM_9"
  boxUpdate(mons, 0, 0, withMail)
  local withCapsule = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE" }))
  withCapsule.capsule = { id = 3, seals = {} }
  boxUpdate(mons, 0, 1, withCapsule)
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  Assert.equal(
    actions:preview({ kind = "release", source = { kind = "box", box = 0, slot = 0 } }).kind,
    "confirm",
    "boxed Mail does not block release"
  )
  Assert.equal(
    actions:preview({ kind = "release", source = { kind = "box", box = 0, slot = 1 } }).kind,
    "confirm",
    "boxed capsule does not block release"
  )
end

-- PCBox_HandleItemCommand refuses eggs for held-item commands before the
-- take/give branches.
function T.take_item_from_an_egg_refuses()
  local mons, bag = services()
  partyUpdate(mons, 0, function(mon)
    mon.isEgg = true
    mon.heldItem = "POTION"
  end)
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local preview = actions:preview({ kind = "takeItem", source = { kind = "party", slot = 0 } })
  Assert.equal(preview.kind, "refused")
  Assert.equal(preview.reason, "egg")
  Assert.equal(mons:partyMon(0).heldItem, "POTION")
end

-- A same-address box swap previews as a refusal rather than a commit-time
-- "written twice" failure.
function T.same_address_box_swap_refuses_at_preview()
  local mons, bag = services()
  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  boxUpdate(mons, 0, 8, factory:createNormal(CatalogFixture.normalRequest()))
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local partyRevision, boxRevision = mons:partyRevision(), mons:boxRevision()
  local preview = actions:preview({
    kind = "swap",
    source = { kind = "box", box = 0, slot = 8 },
    destination = { kind = "box", box = 0, slot = 8 },
  })
  Assert.equal(preview.kind, "refused")
  Assert.equal(mons:partyRevision(), partyRevision)
  Assert.equal(mons:boxRevision(), boxRevision)
end

-- Wallpaper and box-name requests refuse at preview (locked bonus, already
-- selected, out of range, overlong/unencodable name) instead of throwing
-- at commit.
function T.box_metadata_preview_refuses_invalid_locked_and_overlong_values()
  local mons, bag = services()
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local function preview(request)
    return actions:preview(request)
  end
  Assert.equal(preview({ kind = "wallpaper", box = 0, wallpaperId = 16 }).reason, "wallpaper_invalid")
  Assert.equal(preview({ kind = "wallpaper", box = 0, wallpaperId = 32 }).reason, "wallpaper_locked")
  Assert.equal(
    preview({ kind = "wallpaper", box = 0, wallpaperId = mons:boxMetadata(0).wallpaperId }).reason,
    "wallpaper_same"
  )
  Assert.equal(preview({ kind = "boxName", box = 0, name = string.rep("A", 20) }).reason, "box_name")
  Assert.equal(preview({ kind = "boxName", box = 0, name = "\195\169" }).reason, "box_name")
  Assert.equal(preview({ kind = "boxName", box = 0, name = "BOX ONE" }).kind, "allowed")
end

return { tests = T }
