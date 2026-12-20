-- Party juice rows follow custody, never mon identity: two identical
-- records carry independent rows through swaps, edits, storage moves,
-- release, and trade, while every fresh occupant starts at zero and stale
-- or malformed preparations publish nothing.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local ItemFixture = require("libs.items.tests.item_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MartSave = require("libs.hgss.src.save.MartSave")
local MartService = require("libs.hgss.src.items.MartService")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local PcStorageActions = require("libs.hgss.src.field.PcStorageActions")
local PokeathlonPerformance = require("libs.mons.src.gen4.PokeathlonPerformance")

local T = {}

local function row(power, stamina, skill, jump, speed)
  return { power = power, stamina = stamina, skill = skill, jump = jump, speed = speed }
end

local function zeroRow()
  return row(0, 0, 0, 0, 0)
end

local function requireRows(party)
  Assert.isTrue(
    type(party.aprijuice) == "function",
    "party juice rows are missing: Party.aprijuice(slot0) must return the detached occupied-slot row"
  )
end

local function identicalMons(count)
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(0xC0570001, catalog)
  local first = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA", level = 5 }))
  local mons = { first }
  -- Identical records: copy the first record field for field so only
  -- custody can tell the occupants apart.
  local function deepCopy(value)
    if type(value) ~= "table" then
      return value
    end
    local out = {}
    for key, child in pairs(value) do
      out[key] = deepCopy(child)
    end
    return out
  end
  for index = 2, count do
    mons[index] = deepCopy(first)
  end
  return mons, factory, catalog
end

local function seededParty()
  local mons, factory = identicalMons(2)
  local party = Party.new()
  requireRows(party)
  Assert.isTrue(party:add(mons[1]) and party:add(mons[2]), "both identical occupants join")
  local rows = { row(11, 12, 13, 14, 15), row(-21, -22, -23, -24, -25) }
  local seeded = party:withRoster(party:capture().mons, rows)
  return seeded, rows, factory
end

function T.rows_follow_swap_edit_add_and_remove_for_identical_records()
  local party, rows, factory = seededParty()
  Assert.deepEqual(party:aprijuice(0), rows[1], "the first identical occupant carries the first row")
  Assert.deepEqual(party:aprijuice(1), rows[2], "the second identical occupant carries the second row")

  party:swap(0, 1)
  Assert.deepEqual(party:aprijuice(0), rows[2], "swap moves the row with its occupant")
  Assert.deepEqual(party:aprijuice(1), rows[1])

  local edited = party:get(0)
  edited.nickname = "EDITED"
  party:set(0, edited)
  Assert.deepEqual(party:aprijuice(0), rows[2], "a same-occupant record edit preserves the row")

  local detached = party:aprijuice(0)
  detached.power = 127
  Assert.deepEqual(party:aprijuice(0), rows[2], "returned rows are detached copies")

  Assert.isTrue(party:add(factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE" }))))
  Assert.deepEqual(party:aprijuice(2), zeroRow(), "a fresh occupant starts at zero")

  party:remove(0)
  Assert.deepEqual(party:aprijuice(0), rows[1], "removal compacts the following row into the vacated slot")
  Assert.deepEqual(party:aprijuice(1), zeroRow())

  local capture = party:capture()
  Assert.deepEqual(capture.aprijuiceBySlot, { rows[1], zeroRow() }, "capture carries the dense parallel rows")
  local restored = Party.restore(capture, {})
  Assert.deepEqual(restored:aprijuice(0), rows[1], "restore keeps the surviving row")
  Assert.deepEqual(restored:aprijuice(1), zeroRow())
end

function T.staged_updates_preserve_rows_unless_explicit_and_row_changes_move_the_revision()
  local party, rows = seededParty()
  local revision = party:revision()

  local edited = party:get(0)
  edited.heldItem = "POKE_BALL"
  local preserved = party:withChanges({ { slot = 0, mon = edited } }, {})
  Assert.deepEqual(preserved:aprijuice(0), rows[1], "an update without a row keeps the occupant row")
  Assert.equal(preserved:revision(), revision + 1)

  local replacement = row(1, 2, 3, 4, 5)
  local overridden = party:withChanges({ { slot = 1, mon = party:get(1), aprijuice = replacement } }, {})
  Assert.deepEqual(overridden:aprijuice(1), replacement, "an explicit update row replaces the carried row")

  local sameMons = party:capture().mons
  local rowOnly = party:withRoster(sameMons, { rows[2], replacement })
  Assert.equal(rowOnly:revision(), revision + 1, "a row-only roster change still advances the revision")
  local unchanged = party:withRoster(sameMons, { rows[1], rows[2] })
  Assert.equal(unchanged:revision(), revision, "an identical roster and rows stage no change")

  Assert.throws(function()
    party:withRoster(sameMons, { rows[1] })
  end, "a short row array is refused at staging")
  Assert.throws(function()
    party:withRoster(sameMons, { rows[1], { power = 3 } })
  end, "a row missing signed stats is refused at staging")
  Assert.throws(function()
    party:withRoster(sameMons, { row(128, 0, 0, 0, 0), rows[2] })
  end, "a row outside the signed byte range is refused at staging")
  Assert.throws(function()
    party:withRoster(sameMons, { [2] = rows[2] })
  end, "a sparse row array is refused at staging")
  Assert.deepEqual(party:aprijuice(0), rows[1], "refused stagings leave the live party intact")
end

local function monServiceWithMons(count)
  local catalog = CatalogFixture.makeCatalog()
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xC0570010):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0xC0570011, catalog)
  for _ = 1, count do
    Assert.isTrue(service:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  end
  return service, factory
end

local function serviceRow(service, slot0)
  Assert.isTrue(
    type(service.partyAprijuice) == "function",
    "service juice rows are missing: HgssMonService.partyAprijuice(slot0) must return the occupied slot row"
  )
  return service:partyAprijuice(slot0)
end

local function seedServiceRows(service, rows)
  local updates = {}
  for slot0, juiceRow in ipairs(rows) do
    updates[#updates + 1] = { slot = slot0 - 1, mon = service:partyMon(slot0 - 1), aprijuice = juiceRow }
  end
  local preparation, stale = service:preparePartyBatch(service:partyRevision(), updates, {})
  Assert.notNil(preparation, "seeding rows stages: " .. tostring(stale))
  preparation.publish()
end

local function juiceMartWithFiveRedApricorns()
  local itemCatalog = ItemFixture.makeCatalog()
  local bag = HgssBagService.new({ catalog = itemCatalog })
  local catalog = { cards = {}, apricorns = { RED_APRICORN = true }, seals = {} }
  local profile = { money = 1000, badges = {}, nationalDex = false }
  local bucket = MartSave.empty()
  bucket.apricorns.RED_APRICORN = 5
  local service = MartService.new({
    profile = profile,
    bag = bag,
    itemCatalog = itemCatalog,
    catalog = catalog,
    bucket = bucket,
  })
  return service, profile
end

function T.service_rows_survive_ordinary_updates_and_require_explicit_pc_rosters()
  local service = monServiceWithMons(2)
  local rows = { row(31, 32, 33, 34, 35), row(-41, -42, -43, -44, -45) }
  seedServiceRows(service, rows)
  Assert.deepEqual(serviceRow(service, 0), rows[1])
  Assert.deepEqual(serviceRow(service, 1), rows[2])

  local detached = serviceRow(service, 0)
  detached.skill = 99
  Assert.deepEqual(serviceRow(service, 0), rows[1], "service row reads are detached")

  local damaged = service:partyMon(0)
  damaged.condition.currentHp = math.max(1, damaged.condition.currentHp - 1)
  local update = assert(service:preparePartyBatch(service:partyRevision(), { { slot = 0, mon = damaged } }, {}))
  update.publish()
  Assert.deepEqual(serviceRow(service, 0), rows[1], "an ordinary battle-style update preserves the row")

  local stale, staleReason = service:preparePartyBatch(service:partyRevision() + 1, { { slot = 0, mon = damaged } }, {})
  Assert.isNil(stale)
  Assert.equal(staleReason, "stale", "a stale batch publishes neither mons nor rows")
  Assert.deepEqual(serviceRow(service, 0), rows[1])

  local roster = { service:partyMon(0), service:partyMon(1) }
  Assert.throws(function()
    service:preparePcChanges(
      { partyRevision = service:partyRevision(), boxRevision = service:boxRevision() },
      { party = { roster[2], roster[1] } }
    )
  end, "a full party roster without explicit rows is refused")
  Assert.throws(function()
    service:preparePcChanges(
      { partyRevision = service:partyRevision(), boxRevision = service:boxRevision() },
      { partyAprijuice = { rows[2], rows[1] } }
    )
  end, "rows without a party roster are refused")

  local swapped = assert(service:preparePcChanges({
    partyRevision = service:partyRevision(),
    boxRevision = service:boxRevision(),
  }, { party = { roster[2], roster[1] }, partyAprijuice = { rows[2], rows[1] } }))
  swapped.publish()
  Assert.deepEqual(serviceRow(service, 0), rows[2], "an explicit roster publishes its parallel rows")
  Assert.deepEqual(serviceRow(service, 1), rows[1])
end

function T.storage_moves_carry_compact_and_zero_rows_by_custody()
  local service, factory = monServiceWithMons(2)
  local rows = { row(51, 52, 53, 54, 55), row(-61, -62, -63, -64, -65) }
  seedServiceRows(service, rows)
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  local actions = PcStorageActions.new({ mons = service, bag = bag })

  local function commit(request)
    local result = actions:commit(actions:preview(request), true)
    Assert.equal(result.kind, "changed", "storage move commits: " .. tostring(result.reason))
    return result
  end

  commit({ kind = "swap", source = { kind = "party", slot = 0 }, destination = { kind = "party", slot = 1 } })
  Assert.deepEqual(serviceRow(service, 0), rows[2], "a party-to-party swap exchanges rows with the mons")
  Assert.deepEqual(serviceRow(service, 1), rows[1])

  commit({
    kind = "deposit",
    source = { kind = "party", slot = 0 },
    destination = { kind = "box", box = 0, slot = 0 },
  })
  Assert.equal(service:partyCount(), 1)
  Assert.deepEqual(serviceRow(service, 0), rows[1], "deposit compacts the surviving row")
  Assert.notNil(service:boxMon(0, 0), "the deposited mon is boxed without a row")

  commit({
    kind = "withdraw",
    source = { kind = "box", box = 0, slot = 0 },
    destination = { kind = "party", slot = 1 },
  })
  Assert.deepEqual(serviceRow(service, 0), rows[1], "withdrawal preserves the resident row")
  Assert.deepEqual(serviceRow(service, 1), zeroRow(), "a withdrawn mon enters the party at zero")

  local boxed = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
  local fill = assert(service:preparePcChanges({
    partyRevision = service:partyRevision(),
    boxRevision = service:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 5, mon = boxed } } }))
  fill.publish()

  commit({
    kind = "swap",
    source = { kind = "party", slot = 0 },
    destination = { kind = "box", box = 0, slot = 5 },
  })
  Assert.deepEqual(serviceRow(service, 0), zeroRow(), "a box occupant swapped into the party starts at zero")
  Assert.deepEqual(serviceRow(service, 1), zeroRow(), "the displaced resident keeps no row in the box")
  Assert.notNil(service:boxMon(0, 5))

  commit({
    kind = "markings",
    source = { kind = "party", slot = 1 },
    mask = 5,
  })
  Assert.deepEqual(serviceRow(service, 1), zeroRow(), "a marking edit preserves the occupant row")

  local traded = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE" }))
  local keeper = row(71, 72, 73, 74, 75)
  seedServiceRows(service, { keeper, zeroRow() })
  service:exchangePartyMon(1, traded)
  Assert.deepEqual(serviceRow(service, 0), keeper, "trade leaves the untouched occupant row alone")
  Assert.deepEqual(serviceRow(service, 1), zeroRow(), "a traded-in mon starts at zero")

  local beforeRelease = service:partyMon(1)
  Assert.notNil(beforeRelease)
  commit({ kind = "release", source = { kind = "party", slot = 1 } })
  Assert.equal(service:partyCount(), 1)
  Assert.deepEqual(serviceRow(service, 0), keeper, "release compacts the remaining row")
end

function T.feeding_moves_the_party_row_and_mood_with_the_recipient_through_storage_custody()
  local mons = monServiceWithMons(2)
  local mart, profile = juiceMartWithFiveRedApricorns()
  for _ = 1, 5 do
    Assert.isTrue(mart:queueApricornForJuice("RED_APRICORN"), "the fixture queues a Red Apricorn")
  end
  mart:noteAprijuiceSteps(100)
  local expectedRow = row(40, -20, 0, 0, 0)

  local fed = mart:feedAprijuice(8, 0, mons:partyRevision(), mons)
  Assert.isTrue(fed ~= nil and fed ~= false, "feeding the lead party member is accepted")
  Assert.deepEqual(serviceRow(mons, 0), expectedRow, "the accepted feeding publishes the computed modifiers")
  Assert.equal(mons:partyMon(0).mood, 20, "the accepted feeding raises the recipient mood")
  Assert.deepEqual(serviceRow(mons, 1), zeroRow(), "the other occupant keeps its zero row")
  Assert.equal(mons:partyMon(1).mood, 0, "the other occupant keeps its mood")
  Assert.equal(profile.money, 1000, "own feeding leaves the profile wallet untouched")

  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  local actions = PcStorageActions.new({ mons = mons, bag = bag })
  local function commit(request)
    local result = actions:commit(actions:preview(request), true)
    Assert.equal(result.kind, "changed", "storage move commits: " .. tostring(result.reason))
    return result
  end

  commit({ kind = "swap", source = { kind = "party", slot = 0 }, destination = { kind = "party", slot = 1 } })
  Assert.deepEqual(serviceRow(mons, 0), zeroRow(), "the swap moves the untouched occupant row to the lead slot")
  Assert.equal(mons:partyMon(0).mood, 0, "the swap moves the untouched occupant mood to the lead slot")
  Assert.deepEqual(serviceRow(mons, 1), expectedRow, "the swap carries the fed row with its occupant")
  Assert.equal(mons:partyMon(1).mood, 20, "the swap carries the fed mood with its occupant")

  commit({
    kind = "deposit",
    source = { kind = "party", slot = 0 },
    destination = { kind = "box", box = 0, slot = 0 },
  })
  Assert.equal(mons:partyCount(), 1)
  Assert.deepEqual(serviceRow(mons, 0), expectedRow, "deposit compacts the fed occupant row")
  Assert.equal(mons:partyMon(0).mood, 20, "deposit keeps the fed occupant mood")

  commit({
    kind = "withdraw",
    source = { kind = "box", box = 0, slot = 0 },
    destination = { kind = "party", slot = 1 },
  })
  Assert.deepEqual(serviceRow(mons, 0), expectedRow, "withdrawal preserves the resident fed row")
  Assert.equal(mons:partyMon(0).mood, 20, "withdrawal preserves the resident fed mood")
  Assert.deepEqual(serviceRow(mons, 1), zeroRow(), "a withdrawn mon enters the party at zero")

  local bounds = {}
  for _, stat in ipairs(PokeathlonPerformance.STAT_ORDER) do
    bounds[stat] = { base = 50, min = 0, max = 99 }
  end
  local calculated = PokeathlonPerformance.calculate(mons:partyMon(0), 13, serviceRow(mons, 0), bounds)
  for _, stat in ipairs(PokeathlonPerformance.STAT_ORDER) do
    Assert.equal(
      calculated[stat].modifier,
      expectedRow[stat],
      "the performance calculation reads the live custody modifier for " .. stat
    )
  end
end

return { tests = T }
