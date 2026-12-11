-- Aprijuice blending, aging, offers, and feeding over the real mart and
-- mon services: queued Apricorns draw stock once, blend after 100 walked
-- steps with the source flavor arithmetic, age by steps and calendar days,
-- and feeding overwrites one party row while consuming exactly one own
-- serving. Presets feed without touching the player's own juice.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local ItemCatalog = require("libs.items.src.ItemCatalog")
local ItemFixture = require("libs.items.tests.item_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MartSave = require("libs.hgss.src.save.MartSave")
local MartService = require("libs.hgss.src.items.MartService")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local BagSave = require("libs.hgss.src.save.BagSave")

local T = {}

local OWN_INDEX = 8

local function zeroRow()
  return { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 }
end

local function juiceMethods(service)
  for _, name in ipairs({
    "aprijuiceState",
    "queueApricornForJuice",
    "noteAprijuiceSteps",
    "ageAprijuiceDays",
    "aprijuiceOffer",
    "feedAprijuice",
  }) do
    Assert.isTrue(
      type(service[name]) == "function",
      "the juice mixer is missing: MartService." .. name .. " must own queue, blend, aging, offer, and feed state"
    )
  end
end

local function resources(options)
  options = options or {}
  local root = ItemFixture.buildAssetRoot()
  local itemCatalog = ItemCatalog.new(root)
  local bag = HgssBagService.new({ catalog = itemCatalog, bag = options.bag or BagSave.empty() })
  local martCatalog = {
    cards = {},
    apricorns = {
      RED_APRICORN = true,
      YLW_APRICORN = true,
      BLU_APRICORN = true,
      GRN_APRICORN = true,
      PNK_APRICORN = true,
      WHT_APRICORN = true,
      BLK_APRICORN = true,
    },
    seals = { SEAL_A = { displayItemKey = "ITEM_0", description = "A" } },
  }
  local profile = { money = options.money or 1000, badges = {}, nationalDex = false }
  local bucket = options.bucket or MartSave.empty()
  for key, quantity in pairs(options.apricorns or {}) do
    bucket.apricorns[key] = quantity
  end
  local service = MartService.new({
    profile = profile,
    bag = bag,
    itemCatalog = itemCatalog,
    catalog = martCatalog,
    bucket = bucket,
  })
  return { bag = bag, catalog = martCatalog, profile = profile, service = service }
end

local function monService()
  local catalog = CatalogFixture.makeCatalog()
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xA17C0001):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0xA17C0002, catalog)
  Assert.isTrue(service:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  Assert.isTrue(service:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE" }))))
  return service, factory, catalog
end

local function rowOf(service, slot0)
  Assert.isTrue(
    type(service.partyAprijuice) == "function",
    "party juice rows are missing: HgssMonService.partyAprijuice must return the occupied slot row"
  )
  return service:partyAprijuice(slot0)
end

local function blend(state, keys)
  for _, key in ipairs(keys) do
    Assert.isTrue(state.service:queueApricornForJuice(key), "queueing " .. key .. " is accepted")
  end
  state.service:noteAprijuiceSteps(100)
end

function T.queue_consumes_stock_once_and_blends_at_one_hundred_steps()
  local state = resources({ apricorns = { RED_APRICORN = 5 } })
  juiceMethods(state.service)
  local service = state.service

  for index = 1, 5 do
    Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"), "queue slot " .. index .. " accepts")
    Assert.equal(service:apricornQuantity("RED_APRICORN"), 5 - index, "each queued Apricorn draws one stock")
    Assert.equal(#service:aprijuiceState().queue, index, "the queue keeps insertion order")
  end
  Assert.deepEqual(
    service:aprijuiceState().queue,
    { "RED_APRICORN", "RED_APRICORN", "RED_APRICORN", "RED_APRICORN", "RED_APRICORN" }
  )

  service:noteAprijuiceSteps(99)
  local beforeBlend = service:aprijuiceState()
  Assert.equal(beforeBlend.servings, 0, "ninety-nine steps never blend early")
  Assert.deepEqual(beforeBlend.flavors, zeroRow(), "an unblended queue contributes no flavor")

  service:noteAprijuiceSteps(1)
  local blended = service:aprijuiceState()
  Assert.equal(#blended.queue, 0, "blending clears the queue")
  Assert.equal(blended.servings, 3, "one blend yields three servings")
  Assert.deepEqual(
    blended.flavors,
    { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
    "five Red Apricorns blend to twenty power with the source signed deltas"
  )
  Assert.equal(service:apricornQuantity("RED_APRICORN"), 0, "blending draws no further stock")

  service:noteAprijuiceSteps(0)
  Assert.deepEqual(service:aprijuiceState(), blended, "a repeated step observation never blends or ages twice")
end

function T.queue_refusals_for_full_queue_and_absent_stock_write_nothing()
  local state = resources({ apricorns = { RED_APRICORN = 6 } })
  juiceMethods(state.service)
  local service = state.service
  for _ = 1, 5 do
    Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"))
  end
  local fullBefore = service:capture()
  Assert.isFalse(service:queueApricornForJuice("RED_APRICORN"), "a sixth queued Apricorn is refused")
  Assert.deepEqual(service:capture(), fullBefore, "a full queue refusal leaves stock and juice intact")
  Assert.equal(service:apricornQuantity("RED_APRICORN"), 1)

  local absent = resources({ apricorns = { YLW_APRICORN = 1 } })
  Assert.isTrue(absent.service:queueApricornForJuice("YLW_APRICORN"))
  local absentBefore = absent.service:capture()
  Assert.isFalse(absent.service:queueApricornForJuice("YLW_APRICORN"), "absent stock refuses before any write")
  Assert.deepEqual(absent.service:capture(), absentBefore, "an absent-stock refusal changes neither stock nor queue")
end

function T.mixed_queue_blends_every_flavor_in_source_order()
  local state = resources({
    apricorns = { RED_APRICORN = 1, YLW_APRICORN = 1, BLU_APRICORN = 1, GRN_APRICORN = 1, PNK_APRICORN = 1 },
  })
  juiceMethods(state.service)
  blend(state, { "RED_APRICORN", "YLW_APRICORN", "BLU_APRICORN", "GRN_APRICORN", "PNK_APRICORN" })
  local juice = state.service:aprijuiceState()
  Assert.equal(juice.servings, 3)
  Assert.deepEqual(
    juice.flavors,
    { power = 2, stamina = 4, skill = 4, jump = 4, speed = 4 },
    "each Apricorn in order raises its flavor and lowers the next, clamped at zero"
  )
  Assert.equal(state.service:apricornTotal(), 0, "every queued Apricorn drew its stock exactly once")
end

function T.repeated_blending_reduces_the_flavor_total_to_one_hundred()
  local state = resources({ apricorns = { BLK_APRICORN = 15 } })
  juiceMethods(state.service)
  local service = state.service

  blend(state, { "BLK_APRICORN", "BLK_APRICORN", "BLK_APRICORN", "BLK_APRICORN", "BLK_APRICORN" })
  Assert.deepEqual(
    service:aprijuiceState().flavors,
    { power = 10, stamina = 10, skill = 10, jump = 10, speed = 10 },
    "five Black Apricorns raise every flavor by two"
  )
  blend(state, { "BLK_APRICORN", "BLK_APRICORN", "BLK_APRICORN", "BLK_APRICORN", "BLK_APRICORN" })
  Assert.deepEqual(
    service:aprijuiceState().flavors,
    { power = 20, stamina = 20, skill = 20, jump = 20, speed = 20 }
  )
  blend(state, { "BLK_APRICORN", "BLK_APRICORN", "BLK_APRICORN", "BLK_APRICORN", "BLK_APRICORN" })
  local juice = service:aprijuiceState()
  Assert.deepEqual(
    juice.flavors,
    { power = 20, stamina = 20, skill = 20, jump = 20, speed = 20 },
    "the source total limit shaves the excess back to one hundred instead of reaching thirty each"
  )
  Assert.equal(juice.servings, 3, "each blend restores three servings")
  Assert.equal(service:apricornQuantity("BLK_APRICORN"), 0)
end

function T.step_and_calendar_aging_keep_remainders_and_respect_the_clock_penalty()
  local state = resources({ apricorns = { RED_APRICORN = 1 } })
  juiceMethods(state.service)
  local service = state.service

  service:ageAprijuiceDays(4, false)
  Assert.equal(service:aprijuiceState().mildness, 0, "calendar aging needs an existing juice")

  blend(state, { "RED_APRICORN" })
  local mildness = service:aprijuiceState().mildness

  service:noteAprijuiceSteps(250)
  Assert.equal(service:aprijuiceState().mildness, mildness + 2, "250 steps age two whole hundreds")
  service:noteAprijuiceSteps(49)
  Assert.equal(service:aprijuiceState().mildness, mildness + 2, "the step remainder is kept, not rounded up")
  service:noteAprijuiceSteps(1)
  Assert.equal(service:aprijuiceState().mildness, mildness + 3, "the kept remainder completes the next hundred")

  service:ageAprijuiceDays(2, false)
  Assert.equal(service:aprijuiceState().mildness, mildness + 23, "two unpenalized days add ten mildness each")
  service:ageAprijuiceDays(3, true)
  Assert.equal(service:aprijuiceState().mildness, mildness + 23, "a penalized clock never ages the juice")
  service:ageAprijuiceDays(100, false)
  Assert.equal(service:aprijuiceState().mildness, 255, "calendar aging caps at the source byte maximum")
end

function T.offers_expose_presets_and_only_an_existing_own_juice()
  local state = resources({ apricorns = { RED_APRICORN = 1 } })
  juiceMethods(state.service)
  local service = state.service

  Assert.isNil(service:aprijuiceOffer(OWN_INDEX), "empty own juice has no own offer")
  Assert.deepEqual(service:aprijuiceOffer(0).flavors, { power = 22, stamina = 0, skill = 10, jump = 0, speed = 0 })
  Assert.equal(service:aprijuiceOffer(0).mildness, 116)
  Assert.deepEqual(service:aprijuiceOffer(1).flavors, { power = 0, stamina = 0, skill = 20, jump = 0, speed = 14 })
  Assert.equal(service:aprijuiceOffer(1).mildness, 120)

  blend(state, { "RED_APRICORN" })
  local own = service:aprijuiceOffer(OWN_INDEX)
  Assert.notNil(own, "blended own juice is offerable")
  Assert.deepEqual(own.flavors, { power = 4, stamina = 0, skill = 0, jump = 0, speed = 0 })
end

function T.feeding_overwrites_the_row_and_consumes_exactly_one_serving_at_a_time()
  local state = resources({ apricorns = { RED_APRICORN = 5 } })
  juiceMethods(state.service)
  local mons = monService()
  blend(state, { "RED_APRICORN", "RED_APRICORN", "RED_APRICORN", "RED_APRICORN", "RED_APRICORN" })
  local service = state.service

  local expected = { power = 40, stamina = -20, skill = 0, jump = 0, speed = 0 }
  local first = service:feedAprijuice(OWN_INDEX, 0, mons:partyRevision(), mons)
  Assert.isTrue(first ~= nil and first ~= false, "feeding the lead mon is accepted")
  Assert.deepEqual(rowOf(mons, 0), expected, "the first flavor earns one-and-a-half times plus ten, the weakest takes the penalty")
  Assert.deepEqual(rowOf(mons, 1), zeroRow(), "the other party member keeps its zero row")
  Assert.equal(service:aprijuiceState().servings, 2, "one feeding consumes one serving")

  local second = service:feedAprijuice(OWN_INDEX, 0, mons:partyRevision(), mons)
  Assert.isTrue(second ~= nil and second ~= false, "feeding again is accepted while servings remain")
  Assert.deepEqual(rowOf(mons, 0), expected, "a second feeding overwrites the row instead of accumulating")
  Assert.equal(service:aprijuiceState().servings, 1)
end

function T.the_last_serving_clears_the_juice_and_further_feeding_is_refused_atomically()
  local state = resources({ apricorns = { RED_APRICORN = 1 } })
  juiceMethods(state.service)
  local mons = monService()
  blend(state, { "RED_APRICORN" })
  local service = state.service

  for slot = 0, 1 do
    local fed = service:feedAprijuice(OWN_INDEX, slot, mons:partyRevision(), mons)
    Assert.isTrue(fed ~= nil and fed ~= false, "serving " .. (slot + 1) .. " is accepted")
  end
  local third = service:feedAprijuice(OWN_INDEX, 0, mons:partyRevision(), mons)
  Assert.isTrue(third ~= nil and third ~= false, "the final serving is accepted")
  local cleared = service:aprijuiceState()
  Assert.equal(cleared.servings, 0)
  Assert.deepEqual(cleared.flavors, zeroRow(), "the last serving clears every flavor")
  Assert.equal(cleared.mildness, 0, "the last serving clears mildness")
  Assert.equal(#cleared.queue, 0)

  local martBefore, monsBefore = service:capture(), mons:capture()
  local refused = service:feedAprijuice(OWN_INDEX, 1, mons:partyRevision(), mons)
  Assert.isTrue(refused == nil or refused == false, "an empty juice refuses another feeding")
  Assert.deepEqual(service:capture(), martBefore, "the refused feeding leaves the mart bucket intact")
  Assert.deepEqual(mons:capture(), monsBefore, "the refused feeding leaves the party intact")
end

function T.stale_preset_and_egg_feedings_write_nothing()
  local state = resources({ apricorns = { RED_APRICORN = 1 } })
  juiceMethods(state.service)
  local mons, factory = monService()
  blend(state, { "RED_APRICORN" })
  local service = state.service

  local martBefore, monsBefore = service:capture(), mons:capture()
  local stale = service:feedAprijuice(OWN_INDEX, 0, mons:partyRevision() + 1, mons)
  Assert.isTrue(stale == nil or stale == false, "a stale party revision refuses the feeding")
  Assert.deepEqual(service:capture(), martBefore, "a stale feeding consumes no serving")
  Assert.deepEqual(mons:capture(), monsBefore, "a stale feeding writes no party row")

  local moneyBefore = state.profile.money
  local preset = service:feedAprijuice(0, 1, mons:partyRevision(), mons)
  Assert.isTrue(preset ~= nil and preset ~= false, "feeding a preset is accepted")
  Assert.deepEqual(
    rowOf(mons, 1),
    { power = 43, stamina = -19, skill = 15, jump = 0, speed = 0 },
    "the preset ranks power then skill with its mildness penalty on the weakest flavor"
  )
  Assert.equal(service:aprijuiceState().servings, 3, "a preset feeding consumes no own serving")
  Assert.deepEqual(
    service:aprijuiceState().flavors,
    { power = 4, stamina = 0, skill = 0, jump = 0, speed = 0 },
    "a preset feeding leaves the own blend intact"
  )
  Assert.equal(state.profile.money, moneyBefore, "feeding itself never charges the wallet twice")

  local egg = factory:createScriptEgg({
    species = "PICHU",
    profile = CatalogFixture.profile(),
    location = 2014,
    date = { year = 2009, month = 9, day = 13 },
  })
  Assert.isTrue(mons:addMon(egg), "the egg joins the party fixture")
  local eggSlot = mons:partyCount() - 1
  martBefore, monsBefore = service:capture(), mons:capture()
  local eggFeed = service:feedAprijuice(OWN_INDEX, eggSlot, mons:partyRevision(), mons)
  Assert.isTrue(eggFeed == nil or eggFeed == false, "an egg slot refuses feeding")
  Assert.deepEqual(service:capture(), martBefore, "the egg refusal consumes no serving")
  Assert.deepEqual(mons:capture(), monsBefore, "the egg refusal writes no row")

  local badSlot = service:feedAprijuice(OWN_INDEX, 99, mons:partyRevision(), mons)
  Assert.isTrue(badSlot == nil or badSlot == false, "an unoccupied slot refuses feeding")
  Assert.deepEqual(service:capture(), martBefore, "the slot refusal consumes no serving")
end

return { tests = T }
