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
  Assert.deepEqual(service:aprijuiceState().flavors, { power = 20, stamina = 20, skill = 20, jump = 20, speed = 20 })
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
  Assert.deepEqual(
    rowOf(mons, 0),
    expected,
    "the first flavor earns one-and-a-half times plus ten, the weakest takes the penalty"
  )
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

local function openTestShop(service)
  return service:openBuy({
    key = "aprijuice-test-stock",
    currency = "money",
    presentationKind = "items",
    quantityMode = "multiple",
    bonusPolicy = "none",
    entries = {
      {
        key = "test-potion",
        displayItemKey = "POTION",
        description = { kind = "item" },
        unitPrice = 10,
        destination = { kind = "bag", key = "POTION" },
        restriction = { kind = "none" },
      },
    },
  })
end

local function setMood(service, slot0, mood)
  local mon = service:partyMon(slot0)
  mon.mood = mood
  local preparation = assert(service:preparePartyBatch(service:partyRevision(), { { slot = slot0, mon = mon } }, {}))
  preparation.publish()
end

local function ownerSnapshot(mart, mons, profile)
  return { mart = mart:capture(), party = mons:capture(), money = profile.money }
end

local function applyStepSplit(service, counts)
  for _, count in ipairs(counts) do
    service:noteAprijuiceSteps(count)
  end
end

local function repeatSingleSteps(service, count)
  for _ = 1, count do
    service:noteAprijuiceSteps(1)
  end
end

local function freshQueuedRedState()
  local state = resources({ apricorns = { RED_APRICORN = 5 } })
  for _ = 1, 5 do
    Assert.isTrue(state.service:queueApricornForJuice("RED_APRICORN"), "the fresh fixture queues a Red Apricorn")
  end
  return state
end

local function revisedQueuedState()
  local bucket = MartSave.empty()
  bucket.apricorns.BLU_APRICORN = 3
  bucket.aprijuice = {
    queue = {},
    flavors = { power = 20, stamina = 0, skill = 20, jump = 0, speed = 0 },
    mildness = 254,
    servings = 3,
    mixState = 1,
    mixProgress = 0,
    ageRemainder = 0,
  }
  local state = resources({ bucket = bucket })
  Assert.isTrue(state.service:queueApricornForJuice("BLU_APRICORN"), "the revised fixture queues a Blue Apricorn")
  return state
end

function T.projection_reports_progress_notice_and_detached_snapshots_across_reload()
  local state = resources({ apricorns = { RED_APRICORN = 1, YLW_APRICORN = 1 } })
  juiceMethods(state.service)
  local service = state.service

  local empty = service:aprijuiceState()
  Assert.equal(empty.mixProgress, 0, "an empty mixer starts at zero progress")
  Assert.equal(empty.mixState, 0, "an empty mixer carries the idle completion discriminator")
  Assert.equal(empty.ageRemainder, 0, "an empty mixer carries no aging remainder")
  Assert.equal(empty.notice, nil, "an empty mixer has no completion notice")
  Assert.equal(empty.mixThreshold, 100, "the projection names the hundred-step blend threshold")
  Assert.equal(empty.queueCapacity, 5, "the projection exposes the source queue capacity")
  Assert.equal(empty.queueRemaining, 5, "an empty queue exposes its full remaining capacity")
  local emptyRevision = empty.revision
  Assert.equal(type(emptyRevision), "number", "the projection reports its mutation revision")

  Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"))
  service:noteAprijuiceSteps(99)
  local pending = service:aprijuiceState()
  Assert.equal(pending.mixProgress, 99, "pending progress reports admitted steps")
  Assert.equal(pending.mixState, 0, "an unfinished mix carries no completion discriminator")
  Assert.equal(pending.ageRemainder, 99, "pending aging keeps its hundred-step remainder")
  Assert.equal(pending.notice, nil, "an unfinished mix has no completion notice")
  Assert.equal(pending.servings, 0, "an unfinished mix produces no servings")
  Assert.deepEqual(pending.queue, { "RED_APRICORN" })
  Assert.equal(pending.queueRemaining, 4, "a queued Apricorn reduces the remaining capacity fact")
  Assert.isTrue(pending.revision > emptyRevision, "queueing and stepping advance the projection revision")

  local savedBeforeCopy = service:capture()
  local copy = service:aprijuiceState()
  copy.queue[1] = "BLK_APRICORN"
  copy.flavors.power = 63
  copy.notice = "mutated"
  copy.mixProgress = 7
  copy.revision = -1
  local fresh = service:aprijuiceState()
  Assert.deepEqual(fresh.queue, { "RED_APRICORN" }, "returned queue state is detached")
  Assert.deepEqual(fresh.flavors, zeroRow(), "returned flavor state is detached")
  Assert.equal(fresh.notice, nil, "a mutated notice never replaces the published one")
  Assert.equal(fresh.mixProgress, 99, "a mutated progress never replaces the published one")
  Assert.equal(fresh.revision, pending.revision, "a mutated revision never replaces the published one")
  Assert.deepEqual(service:capture(), savedBeforeCopy, "caller mutations never reach the saved mixer")

  service:noteAprijuiceSteps(1)
  local freshBlend = service:aprijuiceState()
  Assert.equal(freshBlend.mixState, 2, "a first blend records the fresh completion discriminator")
  Assert.equal(freshBlend.notice, "fresh", "a first blend raises a fresh completion notice")
  Assert.equal(freshBlend.servings, 3, "the crossing step yields three servings")
  Assert.deepEqual(freshBlend.queue, {}, "blending clears the pending queue")
  Assert.equal(freshBlend.mixProgress, 0, "blending resets the progress counter")
  Assert.equal(freshBlend.ageRemainder, 0, "the crossing step consumes the old aging remainder")
  Assert.deepEqual(
    freshBlend.flavors,
    { power = 4, stamina = 0, skill = 0, jump = 0, speed = 0 },
    "the blend applies the queued flavor"
  )
  Assert.equal(freshBlend.mildness, 1, "the crossing step ages before blending")

  local reopenedFresh = resources({ bucket = service:capture() }).service
  local freshAfterReload = reopenedFresh:aprijuiceState()
  Assert.equal(freshAfterReload.notice, "fresh", "reopening shows an unacknowledged fresh completion notice")
  Assert.equal(freshAfterReload.mixState, 2, "the fresh discriminator survives save and restore")
  Assert.equal(freshAfterReload.servings, 3)
  Assert.deepEqual(freshAfterReload.flavors, freshBlend.flavors)

  Assert.isTrue(service:queueApricornForJuice("YLW_APRICORN"))
  service:noteAprijuiceSteps(100)
  local revised = service:aprijuiceState()
  Assert.equal(revised.mixState, 3, "a blend over existing servings records the revised discriminator")
  Assert.equal(revised.notice, "revised", "a blend over existing servings raises a revised notice")
  Assert.equal(revised.servings, 3, "the revised blend keeps three servings")
  Assert.equal(revised.mixProgress, 0)
  Assert.equal(revised.ageRemainder, 0)
  Assert.deepEqual(revised.queue, {})
  Assert.deepEqual(
    revised.flavors,
    { power = 4, stamina = 0, skill = 4, jump = 0, speed = 0 },
    "the revised blend keeps the existing flavors and applies the new queue"
  )
  Assert.equal(revised.mildness, 2, "the revised blend ages through the crossing step before blending")

  local reopenedRevised = resources({ bucket = service:capture() }).service
  local revisedAfterReload = reopenedRevised:aprijuiceState()
  Assert.equal(revisedAfterReload.notice, "revised")
  Assert.equal(revisedAfterReload.mixState, 3)
  Assert.equal(revisedAfterReload.servings, 3)
end

function T.completion_acknowledgment_is_revision_guarded_and_reload_keeps_pending_notice()
  local state = resources({ apricorns = { RED_APRICORN = 1 } })
  juiceMethods(state.service)
  local service = state.service

  Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"))
  service:noteAprijuiceSteps(100)
  local fresh = service:aprijuiceState()
  Assert.equal(fresh.notice, "fresh")
  local staleRevision = fresh.revision - 1
  local beforeStale = service:capture()
  Assert.isFalse(service:acknowledgeAprijuiceCompletion(staleRevision), "a stale revision refuses acknowledgment")
  Assert.deepEqual(service:capture(), beforeStale, "a stale acknowledgment changes no mixer state")

  local reopenedBefore = resources({ bucket = service:capture() }).service
  Assert.equal(reopenedBefore:aprijuiceState().notice, "fresh", "reopening retains an unacknowledged notice")

  local beforeAck = service:capture()
  Assert.isTrue(service:acknowledgeAprijuiceCompletion(fresh.revision), "the current revision accepts dismissal")
  local afterAck = service:aprijuiceState()
  Assert.equal(afterAck.notice, nil, "dismissal clears the notice")
  Assert.equal(afterAck.mixState, 1, "dismissal leaves the acknowledged completion discriminator")
  Assert.equal(afterAck.revision, fresh.revision + 1, "dismissal advances the revision once")
  Assert.equal(afterAck.servings, fresh.servings, "dismissal leaves servings unchanged")
  Assert.deepEqual(afterAck.flavors, fresh.flavors, "dismissal leaves flavors unchanged")
  Assert.deepEqual(afterAck.queue, fresh.queue, "dismissal leaves the queue unchanged")
  Assert.equal(afterAck.mildness, fresh.mildness, "dismissal leaves mildness unchanged")
  Assert.equal(afterAck.mixProgress, fresh.mixProgress)
  Assert.equal(afterAck.ageRemainder, fresh.ageRemainder)
  beforeAck.aprijuice.mixState = 1
  Assert.deepEqual(service:capture(), beforeAck, "dismissal changes only the completion discriminator")

  local afterAckCapture = service:capture()
  Assert.isFalse(service:acknowledgeAprijuiceCompletion(fresh.revision), "a repeated old revision is refused")
  Assert.isFalse(
    service:acknowledgeAprijuiceCompletion(afterAck.revision),
    "a notice-free mixer refuses acknowledgment"
  )
  Assert.deepEqual(service:capture(), afterAckCapture, "refused acknowledgments change nothing")

  local reopenedAfter = resources({ bucket = service:capture() }).service
  local afterReload = reopenedAfter:aprijuiceState()
  Assert.equal(afterReload.notice, nil, "reopening after dismissal shows no completion notice")
  Assert.equal(afterReload.mixState, 1)
  Assert.equal(afterReload.servings, fresh.servings)

  local revisedState = resources({ apricorns = { BLK_APRICORN = 2 } })
  local revisedService = revisedState.service
  Assert.isTrue(revisedService:queueApricornForJuice("BLK_APRICORN"))
  revisedService:noteAprijuiceSteps(100)
  Assert.equal(revisedService:aprijuiceState().notice, "fresh")
  Assert.isTrue(revisedService:queueApricornForJuice("BLK_APRICORN"))
  revisedService:noteAprijuiceSteps(100)
  local revised = revisedService:aprijuiceState()
  Assert.equal(revised.notice, "revised")
  local beforeRevisedReload = resources({ bucket = revisedService:capture() }).service
  Assert.equal(beforeRevisedReload:aprijuiceState().notice, "revised", "reopening retains a revised notice")
  Assert.isFalse(
    revisedService:acknowledgeAprijuiceCompletion(revised.revision - 1),
    "a stale revised dismissal is refused"
  )
  Assert.isTrue(
    revisedService:acknowledgeAprijuiceCompletion(revised.revision),
    "a current revised dismissal is accepted"
  )
  Assert.equal(revisedService:aprijuiceState().notice, nil)
  Assert.equal(revisedService:aprijuiceState().mixState, 1)
  local afterRevisedReload = resources({ bucket = revisedService:capture() }).service
  Assert.equal(afterRevisedReload:aprijuiceState().notice, nil, "reopening after revised dismissal shows no notice")

  local busyState = resources({ apricorns = { RED_APRICORN = 1 } })
  local busyService = busyState.service
  Assert.isTrue(busyService:queueApricornForJuice("RED_APRICORN"))
  busyService:noteAprijuiceSteps(100)
  local busyProjection = busyService:aprijuiceState()
  local session = openTestShop(busyService)
  local busyBefore = busyService:capture()
  Assert.isFalse(
    busyService:acknowledgeAprijuiceCompletion(busyProjection.revision),
    "a live shop session refuses acknowledgment"
  )
  Assert.deepEqual(busyService:capture(), busyBefore, "a busy refusal changes no mixer state")
  session:close()
  Assert.isTrue(
    busyService:acknowledgeAprijuiceCompletion(busyProjection.revision),
    "closing the shop allows the dismissal"
  )
  Assert.equal(busyService:aprijuiceState().notice, nil)
end

function T.batched_steps_match_single_step_aging_and_blending_with_a_finished_drink_waiting()
  local batched = revisedQueuedState()
  local single = revisedQueuedState()
  local mixed = revisedQueuedState()
  local nearThreshold = revisedQueuedState()
  Assert.deepEqual(
    batched.service:capture(),
    single.service:capture(),
    "identical fixtures start from identical saved state"
  )

  batched.service:noteAprijuiceSteps(250)
  repeatSingleSteps(single.service, 250)
  applyStepSplit(mixed.service, { 37, 63, 100, 50 })
  applyStepSplit(nearThreshold.service, { 99, 101, 50 })

  local batchedCapture = batched.service:capture()
  Assert.deepEqual(batchedCapture.aprijuice, {
    queue = {},
    flavors = { power = 20, stamina = 0, skill = 20, jump = 0, speed = 4 },
    mildness = 246,
    servings = 3,
    mixState = 3,
    mixProgress = 0,
    ageRemainder = 50,
  }, "one large count ages through the crossing step, blends once, and ages the finished drink for the remaining steps")
  Assert.deepEqual(
    single.service:capture(),
    batchedCapture,
    "successive single steps produce the same saved mixer state"
  )
  Assert.deepEqual(mixed.service:capture(), batchedCapture, "mixed partitions produce the same saved mixer state")
  Assert.deepEqual(
    nearThreshold.service:capture(),
    batchedCapture,
    "a crossing inside a later partition produces the same saved mixer state"
  )
  Assert.deepEqual(batchedCapture.apricorns, { BLU_APRICORN = 2 }, "the queued Apricorn is debited exactly once")
end

function T.fresh_blends_match_single_steps_across_partitions_and_keep_stock_once()
  local expected = {
    queue = {},
    flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
    mildness = 2,
    servings = 3,
    mixState = 2,
    mixProgress = 0,
    ageRemainder = 50,
  }
  for _, counts in ipairs({ { 250 }, { 100, 150 }, { 99, 1, 150 }, { 1, 249 } }) do
    local state = freshQueuedRedState()
    applyStepSplit(state.service, counts)
    Assert.deepEqual(state.service:capture().aprijuice, expected, "fresh partition produces the same saved mixer state")
    Assert.deepEqual(state.service:capture().apricorns, {}, "the queued stock is debited exactly once")
  end
  local single = freshQueuedRedState()
  repeatSingleSteps(single.service, 250)
  Assert.deepEqual(single.service:capture().aprijuice, expected, "successive single steps match the fresh blend state")
  Assert.deepEqual(single.service:capture().apricorns, {}, "single steps draw no further stock")
end

function T.zero_exact_threshold_and_one_over_steps_keep_expected_saved_fields()
  local state = resources({ apricorns = { RED_APRICORN = 1 } })
  local service = state.service
  Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"))
  local queued = service:capture()
  service:noteAprijuiceSteps(0)
  Assert.deepEqual(service:capture(), queued, "zero steps change nothing")

  service:noteAprijuiceSteps(99)
  Assert.deepEqual(service:capture().aprijuice, {
    queue = { "RED_APRICORN" },
    flavors = zeroRow(),
    mildness = 0,
    servings = 0,
    mixState = 0,
    mixProgress = 99,
    ageRemainder = 99,
  }, "the step before the threshold keeps pending progress and aging remainder")
  local beforeCrossing = service:capture()
  service:noteAprijuiceSteps(0)
  Assert.deepEqual(service:capture(), beforeCrossing, "a zero step at the threshold never blends")

  service:noteAprijuiceSteps(1)
  Assert.deepEqual(service:capture().aprijuice, {
    queue = {},
    flavors = { power = 4, stamina = 0, skill = 0, jump = 0, speed = 0 },
    mildness = 1,
    servings = 3,
    mixState = 2,
    mixProgress = 0,
    ageRemainder = 0,
  }, "the exact threshold step ages once then blends fresh")
  service:noteAprijuiceSteps(1)
  Assert.deepEqual(service:capture().aprijuice, {
    queue = {},
    flavors = { power = 4, stamina = 0, skill = 0, jump = 0, speed = 0 },
    mildness = 1,
    servings = 3,
    mixState = 2,
    mixProgress = 0,
    ageRemainder = 1,
  }, "one step past the threshold ages the finished drink")
end

function T.pending_only_day_aging_save_round_trip_and_large_step_aging_hold()
  local pending = resources({ apricorns = { RED_APRICORN = 1 } })
  Assert.isTrue(pending.service:queueApricornForJuice("RED_APRICORN"))
  pending.service:noteAprijuiceSteps(50)
  local beforeDays = pending.service:capture()
  pending.service:ageAprijuiceDays(3, false)
  Assert.deepEqual(pending.service:capture(), beforeDays, "calendar days never finish or age a pending-only mix")
  Assert.equal(pending.service:capture().aprijuice.servings, 0)
  Assert.deepEqual(pending.service:capture().aprijuice.queue, { "RED_APRICORN" })

  local reopened = resources({ bucket = pending.service:capture() }).service
  Assert.deepEqual(
    reopened:capture().aprijuice,
    beforeDays.aprijuice,
    "a pending mix survives save and restore unchanged"
  )
  reopened:noteAprijuiceSteps(50)
  Assert.equal(reopened:capture().aprijuice.servings, 3, "the restored pending mix blends after the remaining steps")
  Assert.deepEqual(reopened:capture().aprijuice.queue, {})

  local bucket = MartSave.empty()
  bucket.aprijuice = {
    queue = {},
    flavors = { power = 5, stamina = 0, skill = 0, jump = 0, speed = 0 },
    mildness = 250,
    servings = 2,
    mixState = 1,
    mixProgress = 0,
    ageRemainder = 49,
  }
  local aging = resources({ bucket = bucket })
  aging.service:noteAprijuiceSteps(4000000000)
  local large = aging.service:capture().aprijuice
  Assert.equal(large.mildness, 255, "a large step count saturates at the source byte maximum")
  Assert.equal(large.ageRemainder, 49, "a large step count keeps only the bounded hundred-step remainder")
  Assert.equal(large.servings, 2, "a large step count leaves a finished drink serving count unchanged")
  Assert.deepEqual(large.flavors, { power = 5, stamina = 0, skill = 0, jump = 0, speed = 0 })
  aging.service:noteAprijuiceSteps(0)
  Assert.equal(aging.service:capture().aprijuice.mildness, 255, "a zero step after saturation changes nothing")
end

function T.queueing_with_a_stale_mixer_revision_is_refused_without_changes()
  local state = resources({ apricorns = { RED_APRICORN = 3, YLW_APRICORN = 2 } })
  local service = state.service
  Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"))
  local beforeStale = service:capture()
  Assert.isFalse(
    service:queueApricornForJuice("YLW_APRICORN", 0),
    "a stale mixer revision refuses another queued Apricorn"
  )
  Assert.deepEqual(service:capture(), beforeStale, "a stale queue refusal changes neither stock nor queue")

  local current = service:aprijuiceState()
  Assert.equal(type(current.revision), "number", "the mixer projection reports its mutation revision")
  Assert.isTrue(current.revision > 0, "queueing advances the projection revision")
  Assert.isTrue(
    service:queueApricornForJuice("YLW_APRICORN", current.revision),
    "the current mixer revision is accepted"
  )
  Assert.equal(service:capture().apricorns.YLW_APRICORN, 1, "an accepted queue draws exactly one stock unit")
  Assert.deepEqual(service:capture().aprijuice.queue, { "RED_APRICORN", "YLW_APRICORN" })
end

function T.own_and_preset_feeding_updates_the_recipient_row_and_mood_together()
  local state = resources({ apricorns = { RED_APRICORN = 6 } })
  local service = state.service
  local mons = monService()
  for _ = 1, 5 do
    Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"), "the fixture queues five Red Apricorns")
  end
  service:noteAprijuiceSteps(100)
  Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"), "a pending Apricorn waits behind the finished blend")
  setMood(mons, 1, 120)
  local ownRow = { power = 40, stamina = -20, skill = 0, jump = 0, speed = 0 }
  local presetRow = { power = 43, stamina = -19, skill = 15, jump = 0, speed = 0 }
  local walletBefore = state.profile.money
  local martBefore = service:capture()
  Assert.equal(martBefore.aprijuice.servings, 3)
  Assert.deepEqual(martBefore.aprijuice.queue, { "RED_APRICORN" })

  local preset = service:feedAprijuice(0, 1, mons:partyRevision(), mons)
  Assert.isTrue(preset ~= nil and preset ~= false, "feeding a preset is accepted")
  Assert.deepEqual(preset.aprijuice, presetRow, "the accepted preset returns its committed modifiers")
  Assert.equal(preset.servings, 3, "a trusted preset leaves the own servings untouched")
  Assert.deepEqual(rowOf(mons, 1), presetRow, "the preset overwrites the recipient row")
  Assert.equal(mons:partyMon(1).mood, 127, "the preset raises a near-cap mood to the supported upper bound")
  Assert.deepEqual(rowOf(mons, 0), zeroRow(), "the other party member keeps its zero row")
  Assert.equal(mons:partyMon(0).mood, 0, "the other party member keeps its mood")
  Assert.deepEqual(service:capture().aprijuice, martBefore.aprijuice, "a trusted preset leaves the own mixer unchanged")
  Assert.deepEqual(service:capture().apricorns, martBefore.apricorns, "a trusted preset leaves the stock unchanged")
  Assert.equal(state.profile.money, walletBefore, "a trusted preset never charges the wallet")

  local previousRevision = mons:partyRevision()
  local first = service:feedAprijuice(OWN_INDEX, 0, previousRevision, mons)
  Assert.isTrue(first ~= nil and first ~= false, "feeding the own blend is accepted")
  Assert.deepEqual(first.aprijuice, ownRow, "the own feed returns the committed modifiers")
  Assert.equal(first.servings, 2, "the own feed consumes exactly one serving")
  Assert.deepEqual(rowOf(mons, 0), ownRow, "the own feed replaces the recipient row")
  Assert.equal(mons:partyMon(0).mood, 20, "the own feed raises mood by the bounded project adjustment")
  Assert.equal(service:capture().aprijuice.servings, 2)
  Assert.deepEqual(service:capture().aprijuice.queue, { "RED_APRICORN" }, "a pending queue survives feeding")
  Assert.equal(state.profile.money, walletBefore, "own feeding never charges the wallet")

  local beforeStaleRetry = ownerSnapshot(service, mons, state.profile)
  local staleRetry = service:feedAprijuice(OWN_INDEX, 1, previousRevision, mons)
  Assert.isTrue(staleRetry == nil or staleRetry == false, "reusing the previous party revision is refused")
  Assert.deepEqual(ownerSnapshot(service, mons, state.profile), beforeStaleRetry, "a stale feed retry mutates no owner")

  local second = service:feedAprijuice(OWN_INDEX, 0, mons:partyRevision(), mons)
  Assert.isTrue(second ~= nil and second ~= false, "a second own serving is accepted")
  Assert.equal(second.servings, 1)
  Assert.equal(mons:partyMon(0).mood, 40, "each own serving raises mood by twenty within the bound")
  Assert.deepEqual(rowOf(mons, 0), ownRow, "a repeated own feeding replaces rather than accumulates the row")

  local third = service:feedAprijuice(OWN_INDEX, 0, mons:partyRevision(), mons)
  Assert.isTrue(third ~= nil and third ~= false, "the final own serving is accepted")
  Assert.equal(third.servings, 0)
  Assert.equal(mons:partyMon(0).mood, 60)
  Assert.deepEqual(rowOf(mons, 0), ownRow, "the final serving still applies its modifiers once")
  local cleared = service:capture().aprijuice
  Assert.equal(cleared.servings, 0)
  Assert.deepEqual(cleared.flavors, zeroRow(), "the final serving clears every flavor")
  Assert.equal(cleared.mildness, 0, "the final serving clears mildness")
  Assert.equal(cleared.mixProgress, 0, "the final serving clears step progress")
  Assert.equal(cleared.ageRemainder, 0, "the final serving clears aging remainder")
  Assert.deepEqual(cleared.queue, { "RED_APRICORN" }, "the final serving leaves pending ingredients queued")
  Assert.equal(state.profile.money, walletBefore)
end

function T.ineligible_stale_and_busy_feedings_leave_every_owner_unchanged()
  local state = resources({ apricorns = { RED_APRICORN = 1 } })
  local service = state.service
  local mons, factory = monService()
  blend(state, { "RED_APRICORN" })
  local egg = factory:createScriptEgg({
    species = "PICHU",
    profile = CatalogFixture.profile(),
    location = 2014,
    date = { year = 2009, month = 9, day = 13 },
  })
  Assert.isTrue(mons:addMon(egg), "the egg joins the party fixture")
  local eggSlot = mons:partyCount() - 1

  local function refused(what, index, slot0, revision, expectedMixerRevision)
    local before = ownerSnapshot(service, mons, state.profile)
    local result = service:feedAprijuice(index, slot0, revision, mons, expectedMixerRevision)
    Assert.isTrue(result == nil or result == false, what .. " is refused")
    Assert.deepEqual(ownerSnapshot(service, mons, state.profile), before, what .. " mutates no owner")
  end

  local revision = mons:partyRevision()
  refused("a stale party revision", OWN_INDEX, 0, revision + 1, nil)
  refused("an unsupported preset index", 5, 0, revision, nil)
  refused("a negative offer index", -1, 0, revision, nil)
  refused("a negative party slot", OWN_INDEX, -1, revision, nil)
  refused("an unoccupied party slot", OWN_INDEX, mons:partyCount(), revision, nil)
  refused("an out-of-range party slot", OWN_INDEX, 99, revision, nil)
  refused("an egg recipient", OWN_INDEX, eggSlot, revision, nil)
  refused("a stale mixer revision", OWN_INDEX, 0, revision, 0)

  local projection = service:aprijuiceState()
  Assert.equal(
    type(projection.revision),
    "number",
    "the mixer projection reports its revision for the optional feed guard"
  )
  Assert.isTrue(projection.revision > 0, "the blend advanced the projection revision")

  local session = openTestShop(service)
  local busyBefore = ownerSnapshot(service, mons, state.profile)
  local busy = service:feedAprijuice(OWN_INDEX, 0, revision, mons)
  Assert.isTrue(busy == nil or busy == false, "a live shop session refuses feeding")
  Assert.deepEqual(ownerSnapshot(service, mons, state.profile), busyBefore, "a busy refusal mutates no owner")
  session:close()

  local accepted = service:feedAprijuice(OWN_INDEX, 0, revision, mons, projection.revision)
  Assert.isTrue(accepted ~= nil and accepted ~= false, "the current mixer revision is accepted")
end

function T.paid_preset_quote_is_read_only_detached_and_excludes_non_presets()
  local state = resources({ apricorns = { RED_APRICORN = 6 }, money = 500 })
  local service = state.service

  for _ = 1, 5 do
    Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"))
  end
  service:noteAprijuiceSteps(100)
  Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"))

  for _, index in ipairs({ -1, 5, 6, 7, 8, 99 }) do
    Assert.isNil(service:quoteAprijuicePurchase(index), "no paid quote exists for index " .. index)
  end

  local revisionBefore = service:aprijuiceState().revision
  Assert.equal(type(revisionBefore), "number", "the mixer projection reports its mutation revision")
  local martBefore = service:capture()
  local quote = service:quoteAprijuicePurchase(0)
  Assert.notNil(quote, "the first preset is a paid offer")
  Assert.equal(quote.index, 0)
  Assert.equal(quote.price, 250, "the paid offer carries the independent flat price")
  Assert.equal(quote.revision, revisionBefore, "the quote records the live mixer revision")
  Assert.deepEqual(quote.offer, service:aprijuiceOffer(0), "the quote carries the stable detached preset offer")
  Assert.deepEqual(service:capture(), martBefore, "quoting mutates no saved state")
  Assert.equal(state.profile.money, 500, "quoting never charges the wallet")
  Assert.equal(service:aprijuiceState().revision, revisionBefore, "quoting never advances the revision")

  quote.offer.flavors.power = 63
  quote.price = 1
  quote.revision = -1
  local fresh = assert(service:quoteAprijuicePurchase(0))
  Assert.deepEqual(fresh.offer, service:aprijuiceOffer(0), "mutating a quote never changes the next quote offer")
  Assert.equal(fresh.price, 250, "mutating a quote never changes the next quote price")
  Assert.equal(fresh.revision, revisionBefore, "mutating a quote never changes the next quote revision")
  Assert.deepEqual(service:capture(), martBefore, "mutating a quote never reserves or changes state")
end

function T.paid_purchase_charges_the_quote_once_and_updates_only_the_selected_recipient()
  local state = resources({ apricorns = { RED_APRICORN = 6 }, money = 250 })
  local service = state.service
  local mons = monService()
  for _ = 1, 5 do
    Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"))
  end
  service:noteAprijuiceSteps(100)
  Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"))

  local expectedRow = { power = 43, stamina = -19, skill = 15, jump = 0, speed = 0 }
  local before = ownerSnapshot(service, mons, state.profile)
  local revisionBefore = service:aprijuiceState().revision
  local quote = assert(service:quoteAprijuicePurchase(0))
  Assert.deepEqual(ownerSnapshot(service, mons, state.profile), before, "quoting alone changes no owner")

  local result = service:purchaseAprijuice(0, 0, mons:partyRevision(), quote, mons)
  Assert.isTrue(result ~= nil and result ~= false, "a valid paid purchase is accepted")
  Assert.equal(result.charged, 250, "the committed result reports the charged price")
  Assert.deepEqual(result.aprijuice, expectedRow, "the committed result returns the authoritative modifiers")
  Assert.equal(result.servings, 3, "the paid purchase leaves the own servings unchanged")
  Assert.equal(state.profile.money, 0, "the exact funds are charged once")
  Assert.deepEqual(rowOf(mons, 0), expectedRow, "the selected recipient receives the authoritative modifiers once")
  Assert.equal(mons:partyMon(0).mood, 20, "the selected recipient receives the bounded mood adjustment")
  Assert.deepEqual(rowOf(mons, 1), zeroRow(), "the unselected party member keeps its zero row")
  Assert.equal(mons:partyMon(1).mood, 0, "the unselected party member keeps its mood")
  local afterMart = service:capture()
  Assert.deepEqual(afterMart.aprijuice, before.mart.aprijuice, "the paid preset leaves the own mixer unchanged")
  Assert.deepEqual(afterMart.apricorns, before.mart.apricorns, "the paid preset leaves own stock unchanged")
  local afterState = service:aprijuiceState()
  Assert.equal(afterState.revision, revisionBefore + 1, "the paid transaction advances the service revision once")

  result.aprijuice.power = 127
  Assert.deepEqual(rowOf(mons, 0), expectedRow, "mutating the returned result never reaches the party row")
  local settled = ownerSnapshot(service, mons, state.profile)
  local oldPartyRevision = mons:partyRevision()
  local replayWithOldRevision = service:purchaseAprijuice(0, 0, oldPartyRevision - 1, quote, mons)
  Assert.isTrue(replayWithOldRevision == nil or replayWithOldRevision == false, "replaying the quote is refused")
  Assert.deepEqual(ownerSnapshot(service, mons, state.profile), settled, "a replayed quote mutates no owner")
  local replayWithCurrentRevision = service:purchaseAprijuice(0, 0, oldPartyRevision, quote, mons)
  Assert.isTrue(
    replayWithCurrentRevision == nil or replayWithCurrentRevision == false,
    "a spent quote cannot be reused"
  )
  Assert.deepEqual(ownerSnapshot(service, mons, state.profile), settled, "a spent quote never charges or feeds twice")
  Assert.equal(
    service:aprijuiceState().revision,
    afterState.revision,
    "refused replays never advance the service revision"
  )
end

function T.paid_purchase_refuses_short_funds_stale_or_tampered_quotes_eggs_and_busy_shops()
  local function quotedState(money)
    local state = resources({ apricorns = { RED_APRICORN = 6, YLW_APRICORN = 1 }, money = money })
    local service = state.service
    for _ = 1, 5 do
      Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"))
    end
    service:noteAprijuiceSteps(100)
    Assert.isTrue(service:queueApricornForJuice("RED_APRICORN"))
    return state, monService()
  end

  local function assertRefused(state, mons, what, index, slot0, partyRevision, quote)
    local service = state.service
    local before = ownerSnapshot(service, mons, state.profile)
    local revisionBefore = service:aprijuiceState().revision
    Assert.equal(type(revisionBefore), "number", "the mixer projection reports its mutation revision")
    local refused = service:purchaseAprijuice(index, slot0, partyRevision, quote, mons)
    Assert.isTrue(refused == nil or refused == false, what .. " is refused")
    Assert.deepEqual(ownerSnapshot(service, mons, state.profile), before, what .. " mutates wallet, party, and mixer")
    Assert.equal(service:aprijuiceState().revision, revisionBefore, what .. " leaves the service revision unchanged")
  end

  local short, shortMons = quotedState(249)
  local shortService = short.service
  local shortQuote = assert(shortService:quoteAprijuicePurchase(0))
  assertRefused(short, shortMons, "a balance one unit short", 0, 0, shortMons:partyRevision(), shortQuote)
  Assert.equal(short.profile.money, 249)

  local state, mons, factory = quotedState(500)
  local service = state.service
  local revision = mons:partyRevision()
  local quote = assert(service:quoteAprijuicePurchase(0))

  assertRefused(state, mons, "a stale party revision", 0, 0, revision + 1, quote)
  assertRefused(state, mons, "a negative slot", 0, -1, revision, quote)
  assertRefused(state, mons, "an unoccupied slot", 0, mons:partyCount(), revision, quote)
  assertRefused(state, mons, "an out-of-range slot", 0, 99, revision, quote)
  assertRefused(state, mons, "the own-drink index with a preset quote", 8, 0, revision, quote)

  local egg = factory:createScriptEgg({
    species = "PICHU",
    profile = CatalogFixture.profile(),
    location = 2014,
    date = { year = 2009, month = 9, day = 13 },
  })
  Assert.isTrue(mons:addMon(egg), "the egg joins the party fixture")
  local eggSlot = mons:partyCount() - 1
  local eggRevision = mons:partyRevision()
  local eggQuote = assert(service:quoteAprijuicePurchase(0))
  assertRefused(state, mons, "an egg recipient", 0, eggSlot, eggRevision, eggQuote)

  local staleQuote = assert(service:quoteAprijuicePurchase(0))
  Assert.isTrue(service:tryGiveApricorn("YLW_APRICORN", 1), "an intervening stock write advances the service")
  assertRefused(state, mons, "a quote stale after an intervening stock write", 0, 0, eggRevision, staleQuote)

  local function refusedQuote(what, mutate)
    local candidate = assert(service:quoteAprijuicePurchase(0))
    mutate(candidate)
    assertRefused(state, mons, what, 0, 0, eggRevision, candidate)
  end
  refusedQuote("a tampered price", function(candidate)
    candidate.price = 1
  end)
  refusedQuote("a tampered offer", function(candidate)
    candidate.offer.mildness = 0
  end)
  refusedQuote("a tampered offer index", function(candidate)
    candidate.index = 8
  end)
  refusedQuote("a tampered revision", function(candidate)
    candidate.revision = candidate.revision + 1
  end)

  local busyQuote = assert(service:quoteAprijuicePurchase(0))
  local session = openTestShop(service)
  local busyBefore = ownerSnapshot(service, mons, state.profile)
  local busyRevision = service:aprijuiceState().revision
  local busyResult = service:purchaseAprijuice(0, 0, eggRevision, busyQuote, mons)
  Assert.isTrue(busyResult == nil or busyResult == false, "a live shop session refuses the paid purchase")
  Assert.deepEqual(ownerSnapshot(service, mons, state.profile), busyBefore, "a busy refusal mutates no owner")
  Assert.equal(service:aprijuiceState().revision, busyRevision, "a busy refusal leaves the revision unchanged")
  session:close()
end

return { tests = T }
