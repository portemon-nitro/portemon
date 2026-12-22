-- The Day Care feature service: canonical custody transfer between the party
-- and the stored slots, the source deposit copy shape, growth and price reads
-- that never mutate, withdrawal restoration with crossed-level learning, the
-- deposit statistic, the one committed-step feed, the source form sanitize, and
-- the two reserved yard objects.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local DaycareService = require("libs.hgss.src.field.DaycareService")
local DaycareState = require("libs.hgss.src.save.DaycareState")
local Experience = require("libs.mons.src.gen4.Experience")
local GameStats = require("libs.hgss.src.mons.GameStats")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local ItemFixture = require("libs.items.tests.item_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local Personality = require("libs.mons.src.gen4.Personality")
local Party = require("libs.mons.src.Party")

local T = {}

local EGG_CALL_TRIGGERED_FLAG = 2450
local EGG_CALL_SUBSCRIBED_FLAG = 2462

local function speciesRefs(catalog)
  return { species = { CHIKORITA = true, TOTODILE = true, EEVEE = true, PICHU = true, SHEDINJA = true, EGG = true } }
end

local function newMons(catalog, seed)
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(seed):capture()),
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
  return service
end

-- A recording actor owner: the yard objects are presentation, so the service's
-- contract is which specs it installs and clears, in order.
local function newActors()
  local record = { installed = {}, cleared = {} }
  function record:installReservedObject(spec)
    self.installed[#self.installed + 1] = spec
    return "map:" .. tostring(spec.mapId) .. ":object:" .. tostring(spec.numericId)
  end
  function record:clearReservedObject(numericId)
    self.cleared[#self.cleared + 1] = numericId
    return nil
  end
  return record
end

-- A recording phone owner: the Day-Care call is one trigger flag on the
-- companion state plus the source ringSoon hurry on the transient phone
-- line, so the fixture observes both without a phone app.
local function newPhone()
  local record = {
    raised = {},
    hurried = {},
    registered = { ["contact.daycare-man"] = true },
    eggTriggerKey = "gear.trigger.5",
    eggCallerKey = "contact.daycare-man",
    eggHatchedTriggerKey = "gear.trigger.0",
  }
  record.state = {
    setTrigger = function(_, key, active)
      record.raised[#record.raised + 1] = { key = key, active = active }
    end,
    readPhone = function()
      local contacts = {}
      for key in pairs(record.registered) do
        contacts[key] = { reward = nil }
      end
      return { contacts = contacts }
    end,
  }
  record.accelerate = function(key)
    record.hurried[#record.hurried + 1] = key
  end
  return record
end

-- The field event state behind the hatched original gift's story flag.
local function newEvents()
  local record = { flags = {} }
  record.state = {
    setFlag = function(_, flag)
      record.flags[flag] = true
    end,
    isFlagSet = function(_, flag)
      return record.flags[flag] == true
    end,
  }
  return record
end

-- The compiled care tables for the fixture species: the egg species each
-- mother resolves to, the offspring egg moves, and the source incense pairs.
local function newCare()
  return {
    eggSpecies = {
      CHIKORITA = "CHIKORITA",
      TOTODILE = "TOTODILE",
      EEVEE = "EEVEE",
      PICHU = "PICHU",
      SHEDINJA = "SHEDINJA",
    },
    eggMoves = { EEVEE = { "TOXIC" } },
    incense = { { baby = "MUNCHLAX", item = "FULL_INCENSE", parent = "SNORLAX" } },
  }
end

-- The service's injected source draws: a mutable scripted linear value list
-- and one mutable 32-bit personality, so a step check is deterministic and the
-- fixture can observe exactly how many values were consumed.
local function newDraws()
  local draws = { values = {}, lcCalls = 0, mtCalls = 0, personality = 0x12345678 }
  function draws.lc()
    draws.lcCalls = draws.lcCalls + 1
    return draws.values[draws.lcCalls] or 0
  end
  function draws.mt()
    draws.mtCalls = draws.mtCalls + 1
    return draws.personality
  end
  return draws
end

---@param catalogOverride table? catalog the fixture world lives on
---@return { service: DaycareService, mons: table, bag: table, stats: table, actors: table, catalog: table, state: table }
local function fixture(catalogOverride)
  local catalog = catalogOverride or CatalogFixture.makeCatalog()
  local mons = newMons(catalog, 0x66666666)
  local factory = CatalogFixture.makeFactory(0x77777777, catalog)
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  local stats = GameStats.new(speciesRefs(catalog))
  local actors = newActors()
  local state = DaycareState.restore(DaycareState.initial(), function(record)
    return mons:validateStoredMon(record)
  end)
  local phone = newPhone()
  local events = newEvents()
  local draws = newDraws()
  local care = newCare()
  local function newService(bagService)
    return DaycareService.new({
      state = state,
      mons = mons,
      bag = bagService,
      stats = stats,
      actors = actors,
      catalog = catalog,
      care = care,
      profile = CatalogFixture.profile(),
      date = function()
        return CatalogFixture.metDate()
      end,
      lc = draws.lc,
      mt = draws.mt,
      identity = { language = "english", game = "heartgold" },
      phone = phone,
      events = {
        state = events.state,
        togepiFlagId = 2435,
        eggCallTriggeredFlagId = EGG_CALL_TRIGGERED_FLAG,
        eggCallSubscribedFlagId = EGG_CALL_SUBSCRIBED_FLAG,
      },
      currentMap = function()
        return { mapId = 42 }
      end,
    })
  end
  return {
    service = newService(bag),
    makeService = newService,
    mons = mons,
    bag = bag,
    stats = stats,
    actors = actors,
    catalog = catalog,
    care = care,
    phone = phone,
    events = events,
    draws = draws,
    state = state,
    factory = factory,
  }
end

local function gift(world, overrides)
  local request = CatalogFixture.normalRequest(overrides or { species = "CHIKORITA", level = 5 })
  local mon = world.factory:createNormal(request)
  Assert.isTrue(world.mons:addMon(mon), "the fixture gift joins the party")
  return world.mons:partyCount() - 1
end

function T.deposit_copies_the_parent_and_transfers_custody_once()
  local world = fixture()
  local slot = gift(world, { species = "CHIKORITA", level = 5 })
  local staged = world.mons:partyMon(slot)
  staged.mood = 40
  staged.condition.currentHp = 1
  staged.condition.effects = { { key = "poison", version = 1, state = {} } }
  staged.capsule = { id = 4, seals = { { x = 1, y = 2, graphic = 3 } } }
  local preparation = assert(world.mons:preparePartyChanges(world.mons:partyRevision(), { { slot = slot, mon = staged } }))
  preparation.publish()
  local before = world.mons:partyMon(slot)
  local derived = world.mons:derive(before)

  world.service:deposit(slot)

  Assert.equal(world.mons:partyCount(), 0, "the deposit compacts the live party")
  Assert.equal(world.state:count(), 1)
  local stored = assert(world.state:mon(0))
  Assert.equal(stored.species, "CHIKORITA")
  Assert.equal(stored.mood, 0, "the stored parent takes the source mood")
  Assert.equal(stored.condition.currentHp, derived.maxHp, "the stored parent keeps boxed full health")
  Assert.equal(#stored.condition.effects, 0, "the stored parent keeps no party status")
  Assert.equal(stored.capsule.id, 0, "the stored parent keeps no ball capsule")
  Assert.equal(#stored.capsule.seals, 0)
  Assert.equal(stored.experience, before.experience, "the deposit snapshots the stored experience")
  Assert.equal(world.state:steps(0), 0, "a fresh deposit starts with no stored steps")
  Assert.equal(world.stats:daycareDeposits(), 1, "the deposit counts once")
end

function T.deposit_keeps_the_authored_mail_and_rejects_a_full_day_care()
  local world = fixture()
  local slot = gift(world, { species = "TOTODILE", level = 5 })
  gift(world, { species = "CHIKORITA", level = 5 })
  world.service:deposit(slot)
  world.service:deposit(0)
  Assert.equal(world.state:count(), 2)
  Assert.equal(world.stats:daycareDeposits(), 2)
  local third = gift(world, { species = "EEVEE", level = 5 })
  Assert.throws(function()
    world.service:deposit(third)
  end, "a third parent is refused by the state owner")
  Assert.equal(world.state:count(), 2, "the refusal publishes nothing")
  Assert.equal(world.mons:partyCount(), 1, "the refused parent stays in the party")
end

function T.growth_and_price_reads_never_mutate()
  local world = fixture()
  local slot = gift(world, { species = "CHIKORITA", level = 5 })
  local experience = world.mons:partyMon(slot).experience
  world.service:deposit(slot)
  local revision = world.state:revision()
  local growth = world.service:growth(0)
  Assert.equal(growth.growth, 0, "a fresh parent has grown no level")
  Assert.equal(growth.nickname, "CHIKORITA")
  Assert.equal(growth.bufferedGrowth, "0  ", "the source three-digit left-aligned growth buffer")
  local cost = world.service:withdrawCost(0)
  Assert.equal(cost.price, 100, "the source price is (growth + 1) * 100")
  Assert.equal(cost.bufferedPrice, "100  ", "the source five-digit left-aligned price buffer")
  local stats = assert(world.service:monStats(0))
  Assert.equal(stats.nickname, "CHIKORITA")
  Assert.equal(stats.level, "5  ")
  Assert.equal(world.service:state(), DaycareState.STATE_ONE_MON)
  Assert.equal(world.service:tailMon().species, 152)
  Assert.deepEqual(world.service:storedNicknames(), { [0] = "CHIKORITA", [2] = "RED" })
  Assert.equal(world.state:revision(), revision, "queries never advance custody")
  Assert.equal(world.state:steps(0), 0)
  Assert.equal(world.state:mon(0).experience, experience)
  local empty = world.service:growth(1)
  Assert.equal(empty.growth, 0, "an empty slot answers zero growth")
  Assert.isNil(empty.nickname, "the growth command skips its buffers on an empty slot")
  local emptyWorld = fixture()
  local emptyTail = emptyWorld.service:tailMon()
  Assert.equal(emptyTail.species, 0, "an empty Day Care has no tail species")
  Assert.equal(emptyTail.nickname, "", "the tail command writes the source empty nickname buffer")
  local emptyStats = assert(emptyWorld.service:monStats(0))
  Assert.equal(emptyStats.nickname, "", "the stats command writes the source empty nickname")
  Assert.equal(emptyStats.level, "1  ", "the zero box mon reads level one on the default curve")
  Assert.equal(emptyStats.gender, "", "the stats command writes the genderless symbol")
  local emptyCost = emptyWorld.service:withdrawCost(0)
  Assert.equal(emptyCost.price, 100, "the source price command still computes from a zero-growth empty mon")
  Assert.equal(emptyCost.bufferedPrice, "100  ")
  Assert.equal(emptyCost.nickname, "")
end

function T.withdrawal_restores_the_parent_and_learns_crossed_levels()
  local world = fixture()
  local slot = gift(world, { species = "CHIKORITA", level = 5 })
  -- A full move set of authored identities; the next level offers RAZOR_LEAF.
  local extras = { "TACKLE", "GROWL", "CUT", "TOXIC" }
  for index, key in ipairs(extras) do
    world.mons:setMove(slot, index - 1, key)
  end
  local staged = world.mons:partyMon(slot)
  staged.moves[2].pp = 1
  staged.moves[2].ppUps = 2
  staged.condition.currentHp = 1
  staged.condition.effects = { { key = "poison", version = 1, state = {} } }
  staged.capsule = { id = 6, seals = {} }
  local prepared = assert(world.mons:preparePartyChanges(world.mons:partyRevision(), { { slot = slot, mon = staged } }))
  prepared.publish()
  world.service:deposit(slot)

  local curve = world.catalog:growthCurve(world.catalog:species("CHIKORITA").growthCurve)
  local span = Experience.expFor(curve, 6) - Experience.expFor(curve, 5)
  for _ = 1, span do
    world.service:noteCommittedStep()
  end
  Assert.equal(world.state:steps(0), span, "the feed counts one step per committed step")

  local withdrawn = world.service:withdraw(0)
  Assert.equal(withdrawn.species, 152, "the source species identity answers the caller")
  Assert.equal(world.state:count(), 0, "the withdrawal removes the parent")
  Assert.equal(world.mons:partyCount(), 1)
  local mon = world.mons:partyMon(0)
  Assert.equal(Experience.level(curve, mon.experience), 6, "the stored steps cross one level")
  Assert.equal(mon.condition.currentHp, world.mons:derive(mon).maxHp, "derived full health returns")
  Assert.equal(#mon.condition.effects, 0, "no status condition returns")
  Assert.equal(mon.capsule.id, 0, "no ball capsule returns")
  Assert.equal(#mon.moves, 4, "the full move set stays full")
  Assert.equal(mon.moves[1].move, "GROWL", "the full set drops its first move")
  Assert.equal(mon.moves[2].move, "CUT")
  Assert.equal(mon.moves[3].move, "TOXIC")
  Assert.equal(mon.moves[4].move, "RAZOR_LEAF", "the crossed-level move is appended")
  Assert.equal(mon.moves[1].pp, 1, "the retained move keeps its power points")
  Assert.equal(mon.moves[1].ppUps, 2, "the retained move keeps its power-point ups")
  Assert.equal(mon.moves[4].pp, world.catalog:move("RAZOR_LEAF").basePp)
  Assert.equal(mon.moves[4].ppUps, 0)
  Assert.equal(world.stats:daycareDeposits(), 1, "the withdrawal is not a new deposit")
end

function T.withdrawal_keeps_a_level_100_parent_at_its_ceiling()
  local world = fixture()
  local slot = gift(world, { species = "CHIKORITA", level = 100 })
  local experience = world.mons:partyMon(slot).experience
  world.service:deposit(slot)
  world.service:noteCommittedStep()
  world.service:noteCommittedStep()
  world.service:withdraw(0)
  local mon = world.mons:partyMon(0)
  Assert.equal(mon.experience, experience, "a parent at the ceiling never gains stored steps")
end

function T.withdrawal_appends_a_free_move_when_the_set_has_room()
  local world = fixture()
  local slot = gift(world, { species = "CHIKORITA", level = 5 })
  for index, key in ipairs({ "TACKLE", "GROWL", "CUT" }) do
    world.mons:setMove(slot, index - 1, key)
  end
  world.service:deposit(slot)
  local curve = world.catalog:growthCurve(world.catalog:species("CHIKORITA").growthCurve)
  local span = Experience.expFor(curve, 6) - Experience.expFor(curve, 5)
  for _ = 1, span do
    world.service:noteCommittedStep()
  end
  world.service:withdraw(0)
  local mon = world.mons:partyMon(0)
  Assert.equal(#mon.moves, 4, "a free slot appends instead of dropping a move")
  Assert.equal(mon.moves[1].move, "TACKLE")
  Assert.equal(mon.moves[2].move, "GROWL")
  Assert.equal(mon.moves[3].move, "CUT")
  Assert.equal(mon.moves[4].move, "RAZOR_LEAF")
end

function T.committed_steps_reach_only_occupied_parents()
  local world = fixture()
  world.service:noteCommittedStep()
  Assert.equal(world.state:count(), 0, "an empty Day Care holds no parent")
  Assert.equal(world.state:eggCycleCounter(), 1, "the source cycle counter advances on every processed step")
  local slot = gift(world, { species = "CHIKORITA", level = 5 })
  gift(world, { species = "TOTODILE", level = 5 })
  world.service:deposit(slot)
  world.service:deposit(0)
  for _ = 1, 3 do
    world.service:noteCommittedStep()
  end
  Assert.deepEqual({ world.state:steps(0), world.state:steps(1) }, { 3, 3 }, "every parent counts each step once")
end

function T.sanitize_answers_the_source_sentinel_and_returns_a_held_orb()
  local world = fixture()
  local slot = gift(world, { species = "EEVEE", level = 5, heldItem = "ITEM_112" })
  Assert.equal(world.bag:quantity("ITEM_112"), 0)
  Assert.equal(world.service:sanitizeMon(0xFF), 0, "the source sentinel answers zero")
  Assert.equal(world.mons:partyMon(slot).heldItem, "ITEM_112", "the sentinel never touches a mon")
  Assert.equal(world.service:sanitizeMon(slot), 0)
  Assert.equal(world.mons:partyMon(slot).heldItem, "NONE", "the held orb leaves the parent")
  Assert.equal(world.bag:quantity("ITEM_112"), 1, "the orb lands in the Bag")
end

-- A refusing Bag owner for the source's one failure branch: the real inventory
-- cannot be filled past its pocket capacity with the fixture's item set, so the
-- refusal is injected at the Bag boundary (the collaborator whose answer this
-- branch reads) while every other call reaches the real service.
---@param bag table<string, unknown> the live Bag service
---@return table<string, unknown>
local function refusingBag(bag)
  local double = {
    catalog = function()
      return bag:catalog()
    end,
    revision = function()
      return bag:revision()
    end,
    quantity = function(_, item)
      return bag:quantity(item)
    end,
    hasSpace = function()
      return false
    end,
    prepareInventoryChanges = function()
      return nil, "bag_full"
    end,
  }
  return double
end

function T.sanitize_leaves_the_parent_and_bag_unchanged_when_the_bag_refuses()
  local world = fixture()
  local slot = gift(world, { species = "EEVEE", level = 5, heldItem = "ITEM_112" })
  local service = world.makeService(refusingBag(world.bag))
  local before = world.mons:partyMon(slot)
  local revision = world.mons:partyRevision()
  local bagRevision = world.bag:revision()
  Assert.equal(service:sanitizeMon(slot), 255, "a refused Orb answers the source failure")
  Assert.deepEqual(world.mons:partyMon(slot), before, "the parent stays unchanged")
  Assert.equal(world.mons:partyRevision(), revision, "no party publication happened")
  Assert.equal(world.bag:revision(), bagRevision, "no bag publication happened")
end

function T.yard_objects_are_installed_per_occupied_slot_and_cleared_when_empty()
  local world = fixture()
  world.service:updateYardObjects()
  Assert.deepEqual(world.actors.cleared, { 250, 251 }, "an empty Day Care clears both reserved objects")
  Assert.equal(#world.actors.installed, 0)
  local slot = gift(world, { species = "CHIKORITA", level = 5 })
  world.service:deposit(slot)
  world.actors.cleared = {}
  world.service:updateYardObjects()
  Assert.equal(#world.actors.installed, 1, "one parent repaints one reserved object")
  local spec = world.actors.installed[1]
  Assert.equal(spec.numericId, 250)
  Assert.equal(spec.fieldX, 8)
  Assert.equal(spec.fieldZ, 5)
  Assert.equal(spec.facing, "south", "the source direction 1 is south")
  Assert.equal(spec.movementType, "look_north_south_east", "the source movement selector 11")
  Assert.equal(spec.sprite, world.catalog:followerSelection(world.state:mon(0)), "the catalog's own follower selection")
  Assert.equal(spec.visualId, world.catalog:followerSelection(world.state:mon(0)).visualId)
  Assert.deepEqual(world.actors.cleared, { 251 }, "the empty second slot clears its object")
end

-- Stages one live party record through the canonical party publication, so the
-- deposit copies the edited identity.
---@param world table
---@param slot integer
---@param change fun(mon: table)
local function stageMon(world, slot, change)
  local mon = world.mons:partyMon(slot)
  change(mon)
  local prepared = assert(world.mons:preparePartyChanges(world.mons:partyRevision(), { { slot = slot, mon = mon } }))
  prepared.publish()
end

---@param ratio integer
---@param gender string
---@return integer
local function personalityFor(ratio, gender)
  for candidate = 0, 800 do
    if Personality.gender(ratio, candidate) == gender then
      return candidate
    end
  end
  error("no personality resolves " .. gender, 0)
end

-- Deposits one gender-staged pair of the named species.
---@param world table
---@param first { species: string, gender: string, trainerId: integer?, moves: string[]?, ivs: table? }
---@param second { species: string, gender: string, trainerId: integer?, moves: string[]?, ivs: table? }
local function depositPair(world, first, second)
  for _, spec in ipairs({ first, second }) do
    local slot = gift(world, { species = spec.species, level = 20 })
    stageMon(world, slot, function(mon)
      local ratio = world.catalog:species(spec.species).genderRatio
      mon.personality = personalityFor(ratio, spec.gender)
      if spec.trainerId ~= nil then
        mon.origin.trainerId = spec.trainerId
      end
      if spec.moves ~= nil then
        local moves = {}
        for index, key in ipairs(spec.moves) do
          moves[index] = { move = key, pp = world.catalog:move(key).basePp, ppUps = 0 }
        end
        mon.moves = moves
      end
      if spec.ivs ~= nil then
        mon.ivs = spec.ivs
      end
      mon.condition = { currentHp = world.mons:derive(mon).maxHp, effects = {} }
    end)
    world.service:deposit(slot)
  end
end

function T.compatibility_categories_come_from_the_stored_parents()
  local world = fixture()
  depositPair(world, { species = "CHIKORITA", gender = "female" }, { species = "CHIKORITA", gender = "male" })
  Assert.equal(world.service:compatibility(), 50, "the same species and one trainer identity is medium")
  Assert.equal(world.service:compatibilityCategory(), 1, "medium compatibility reports one")

  local other = fixture()
  depositPair(other, { species = "CHIKORITA", gender = "female" }, {
    species = "CHIKORITA",
    gender = "male",
    trainerId = CatalogFixture.profile().trainerId + 1,
  })
  Assert.equal(other.service:compatibility(), 70, "the same species across trainer identities is maximum")
  Assert.equal(other.service:compatibilityCategory(), 0, "maximum compatibility reports zero")

  local low = fixture()
  depositPair(low, { species = "CHIKORITA", gender = "female" }, { species = "TOTODILE", gender = "male" })
  Assert.equal(low.service:compatibilityCategory(), 2, "different species and one identity is low")

  local none = fixture()
  depositPair(none, { species = "CHIKORITA", gender = "female" }, { species = "PICHU", gender = "male" })
  Assert.equal(none.service:compatibilityCategory(), 3, "an undiscovered partner is incompatible")
end

function T.a_step_check_stores_only_the_pending_identity()
  local world = fixture()
  depositPair(world, { species = "CHIKORITA", gender = "female" }, { species = "CHIKORITA", gender = "male" })
  for _ = 1, 254 do
    world.service:noteCommittedStep()
  end
  Assert.equal(world.state:steps(0), 254, "each committed step advances the first parent")
  Assert.equal(world.state:pendingEggPid(), 0, "no check runs before the source step")
  Assert.equal(world.draws.lcCalls, 0, "no draw precedes the source step")
  Assert.equal(world.mons:partyCount(), 0, "no Egg exists before the check")

  world.service:noteCommittedStep()
  Assert.equal(world.state:steps(0), 255, "the check lands on the 255th stored step")
  Assert.equal(world.draws.lcCalls, 1, "the check draws exactly one compatibility value")
  Assert.equal(world.state:pendingEggPid(), 0x12345678, "a successful check stores the pending personality")
  Assert.equal(world.mons:partyCount(), 0, "the check builds no finished Egg")
  Assert.equal(world.state:count(), 2, "the check keeps both parents in care")
  Assert.deepEqual(
    world.phone.raised,
    { { key = "gear.trigger.5", active = true } },
    "a successful check raises the durable Day-Care call"
  )
  Assert.deepEqual(
    world.phone.hurried,
    { "gear.trigger.5" },
    "a successful check hurries the call like the source ringSoon"
  )
  Assert.isTrue(world.service:hasEgg(), "the pending identity answers the source egg query")
  Assert.equal(world.state:eggCycleCounter(), 0, "the 255th counter value completes its own cycle")
end

-- FieldSystem_TryTriggerDaycareEggCall: an unregistered Day-Care Man never
-- gets the trigger, and once his first egg call happened a declined
-- subscription silences later eggs while an accepted one keeps them.
function T.the_egg_call_follows_registration_and_the_egg_call_subscription()
  local function eggCheck(world)
    depositPair(world, { species = "CHIKORITA", gender = "female" }, { species = "CHIKORITA", gender = "male" })
    for _ = 1, 255 do
      world.service:noteCommittedStep()
    end
    Assert.equal(world.state:pendingEggPid(), 0x12345678, "the step check produced an egg")
  end

  local unregistered = fixture()
  unregistered.phone.registered = {}
  eggCheck(unregistered)
  Assert.equal(#unregistered.phone.raised, 0, "an unregistered Day-Care Man is never called for")
  Assert.equal(#unregistered.phone.hurried, 0, "an unregistered Day-Care Man hurries nothing")

  local declined = fixture()
  declined.events.flags[EGG_CALL_TRIGGERED_FLAG] = true
  eggCheck(declined)
  Assert.equal(#declined.phone.raised, 0, "a declined egg-call subscription silences later eggs")

  local subscribed = fixture()
  subscribed.events.flags[EGG_CALL_TRIGGERED_FLAG] = true
  subscribed.events.flags[EGG_CALL_SUBSCRIBED_FLAG] = true
  eggCheck(subscribed)
  Assert.deepEqual(
    subscribed.phone.raised,
    { { key = "gear.trigger.5", active = true } },
    "an accepted egg-call subscription keeps calling"
  )
end

function T.a_failed_check_stores_nothing_and_still_draws_once()
  local world = fixture()
  depositPair(world, { species = "CHIKORITA", gender = "female" }, { species = "TOTODILE", gender = "male" })
  world.draws.values = { 0xFFFF }
  for _ = 1, 255 do
    world.service:noteCommittedStep()
  end
  Assert.equal(world.draws.lcCalls, 1, "an incompatible roll still draws its value")
  Assert.equal(world.state:pendingEggPid(), 0, "a failed roll stores no identity")
  Assert.equal(#world.phone.raised, 0, "a failed roll raises no call")
end

-- A party member carrying flame body doubles every completed cycle's
-- decrement end to end (GetEggCyclesToSubtract through the committed
-- step feed). The fixture catalog knows no flame-body species, so this
-- leg builds its world on a copy whose Eevee carries only flame body.
function T.a_flame_body_party_member_doubles_the_egg_decrement()
  local MonCatalog = require("libs.mons.src.MonCatalog")
  local root = CatalogFixture.buildAssetRoot()
  root.abilities.FLAME_BODY = { nativeId = 49, name = "Flame Body", description = "Flame Body" }
  root.species.EEVEE.forms[0].abilities = { "FLAME_BODY" }
  root.species.EEVEE.forms[0].abilitySlots = { "FLAME_BODY", "NONE" }
  local world = fixture(MonCatalog.new(root, ItemFixture.makeCatalog()))
  local bearer = gift(world, { species = "EEVEE", level = 5 })
  Assert.equal(world.mons:partyMon(bearer).ability, "FLAME_BODY", "the bearer carries flame body")
  Assert.isTrue(world.mons:giveEgg({ species = "PICHU", locationOffset = 14 }), "the party takes one Egg")
  stageMon(world, bearer + 1, function(mon)
    mon.friendship = 9
  end)
  for _ = 1, 255 do
    world.service:noteCommittedStep()
  end
  Assert.equal(world.state:eggCycleCounter(), 0, "the full cycle completes and resets")
  Assert.equal(world.mons:partyMon(bearer + 1).friendship, 7, "the completed cycle sheds two with a flame body bearer")
end

function T.the_cycle_counter_follows_the_source_date()
  local world = fixture()
  depositPair(world, { species = "CHIKORITA", gender = "female" }, { species = "CHIKORITA", gender = "male" })
  Assert.isTrue(world.mons:giveEgg({ species = "PICHU", locationOffset = 14 }), "the party takes one Egg")
  Assert.isTrue(world.mons:giveEgg({ species = "PICHU", locationOffset = 14 }), "the party takes a second Egg")
  for slot = 0, 1 do
    stageMon(world, slot, function(mon)
      mon.friendship = 9
    end)
  end
  world.service:noteCommittedStep()
  Assert.equal(world.state:eggCycleCounter(), 1, "an ordinary date keeps counting toward its threshold")
  for _ = 2, 255 do
    world.service:noteCommittedStep()
  end
  Assert.equal(world.state:eggCycleCounter(), 0, "the full cycle completes and resets")
  Assert.equal(world.mons:partyMon(0).friendship, 8, "a completed cycle decrements the party Egg")
  Assert.equal(world.mons:partyMon(1).friendship, 8, "every party Egg loses the same decrement")
end

-- The cycle that hatches an earlier Egg: HandleDaycareStep stops on the first
-- Egg already at zero, then Party_GetMonToHatch picks the first zero-friendship
-- Egg of the post-decrement party, so an Egg this very cycle brought to zero
-- hatches instead of the one that triggered the walk.
function T.the_completed_cycle_hatches_the_first_zero_friendship_egg()
  local world = fixture()
  Assert.isTrue(world.mons:giveEgg({ species = "PICHU", locationOffset = 14 }), "the party takes its first Egg")
  Assert.isTrue(world.mons:giveEgg({ species = "PICHU", locationOffset = 14 }), "the party takes its second Egg")
  Assert.isTrue(world.mons:giveEgg({ species = "PICHU", locationOffset = 14 }), "the party takes its third Egg")
  stageMon(world, 0, function(mon)
    mon.friendship = 1
  end)
  stageMon(world, 1, function(mon)
    mon.friendship = 0
  end)
  stageMon(world, 2, function(mon)
    mon.friendship = 2
  end)
  for _ = 1, 255 do
    world.service:noteCommittedStep()
  end
  local hatch = assert(world.service:activeHatch(), "the completed cycle requests one hatch")
  Assert.equal(hatch.slot, 0, "the Egg this cycle brought to zero hatches, as the source selects it")
  Assert.equal(hatch.subject.species, "PICHU", "the subject is the selected Egg's own record")
  Assert.isFalse(world.mons:partyMon(0).isEgg == true, "the selected Egg publishes as its hatched record")
  Assert.equal(world.mons:partyMon(1).friendship, 0, "the triggering Egg stays at zero")
  Assert.equal(world.mons:partyMon(2).friendship, 2, "the walk stops before later Eggs, exactly like the source")
  world.service:finishHatch()
  world.service:releaseHatch()
end

-- A cycle whose last decrement reaches zero without an already-zero Egg
-- requests no hatch: only an Egg already waiting triggers the source walk.
function T.hatched_subject_keys_its_species_by_catalog_key_not_display_name()
  local MonCatalog = require("libs.mons.src.MonCatalog")
  local root = CatalogFixture.buildAssetRoot()
  root.species.PICHU.name = "PICHUX"
  local catalog = MonCatalog.new(root, CatalogFixture.makeItemCatalog())
  local world = fixture(catalog)
  Assert.isTrue(world.mons:giveEgg({ species = "PICHU", locationOffset = 14 }), "the party takes one Egg")
  stageMon(world, 0, function(mon)
    mon.friendship = 0
  end)
  for _ = 1, 255 do
    world.service:noteCommittedStep()
  end
  local hatch = assert(world.service:activeHatch(), "the zero-friendship Egg requests its hatch")
  Assert.equal(hatch.subject.species, "PICHU", "the subject preserves its native species identity")
  Assert.equal(hatch.subject.speciesKey, "PICHU", "the generated identity stays the catalog key")
  Assert.equal(hatch.subject.speciesName, "PICHUX", "the display name survives separately")
  world.service:finishHatch()
  world.service:releaseHatch()
end

function T.a_cycle_that_only_reaches_zero_requests_no_hatch()
  local world = fixture()
  Assert.isTrue(world.mons:giveEgg({ species = "PICHU", locationOffset = 14 }), "the party takes its first Egg")
  Assert.isTrue(world.mons:giveEgg({ species = "PICHU", locationOffset = 14 }), "the party takes its second Egg")
  stageMon(world, 0, function(mon)
    mon.friendship = 1
  end)
  stageMon(world, 1, function(mon)
    mon.friendship = 2
  end)
  for _ = 1, 255 do
    world.service:noteCommittedStep()
  end
  Assert.isNil(world.service:activeHatch(), "no Egg was waiting, so the source hatches nothing")
  Assert.equal(world.mons:partyMon(0).friendship, 0, "the decrement still reaches the first Egg")
  Assert.equal(world.mons:partyMon(1).friendship, 1, "every visited Egg loses the decrement before the walk ends")
end

function T.egg_collection_appends_the_resolved_egg_and_clears_the_identity()
  local world = fixture()
  depositPair(world, {
    species = "CHIKORITA",
    gender = "female",
    moves = { "GROWL", "RAZOR_LEAF", "SYNTHESIS" },
    ivs = { hp = 31, attack = 31, defense = 31, speed = 31, specialAttack = 31, specialDefense = 31 },
  }, {
    species = "CHIKORITA",
    gender = "male",
    moves = { "TACKLE", "TOXIC", "SYNTHESIS" },
    ivs = { hp = 0, attack = 0, defense = 0, speed = 0, specialAttack = 0, specialDefense = 0 },
  })
  for _ = 1, 255 do
    world.service:noteCommittedStep()
  end
  local pending = world.state:pendingEggPid()
  Assert.isTrue(pending ~= 0, "the source step produced an identity")
  local drawnBefore = world.draws.lcCalls
  local generatorBefore = world.mons:capture().rng.calls

  Assert.isTrue(world.service:receiveEgg(), "the party takes the generated Egg")
  Assert.equal(world.mons:partyCount(), 1, "the collection appends one mon")
  local mon = world.mons:partyMon(0)
  Assert.isTrue(mon.isEgg == true, "the appended record is an unhatched Egg")
  Assert.equal(mon.experience, 0, "the Egg enters at level one")
  Assert.equal(mon.species, "CHIKORITA", "the offspring resolves through the care tables")
  Assert.equal(mon.personality, pending, "the stored identity becomes the Egg's own personality")
  Assert.equal(mon.heldItem, "NONE", "a generated Egg holds nothing")
  Assert.equal(world.state:pendingEggPid(), 0, "the collection clears the pending identity")
  Assert.equal(world.state:eggCycleCounter(), 0, "the collection clears the cycle progress with it")
  Assert.equal(world.state:count(), 2, "the collection keeps both parents in care")
  Assert.equal(
    world.draws.lcCalls,
    drawnBefore,
    "the collection spends no step-check draw"
  )
  Assert.equal(
    world.mons:capture().rng.calls - generatorBefore,
    8,
    "the collection draws the two initial values, three stat indices, and their parent choices"
  )
  local inherited = 0
  for _, key in ipairs({ "hp", "attack", "defense", "speed", "specialAttack", "specialDefense" }) do
    if mon.ivs[key] == 31 or mon.ivs[key] == 0 then
      inherited = inherited + 1
    end
  end
  Assert.equal(inherited, 3, "exactly three distinct individual values are inherited")
  Assert.equal(mon.moves[1].move, "TACKLE", "the level-one default opens the inherited move set")
  Assert.equal(mon.moves[2].move, "GROWL", "the second level-one default follows")
  Assert.equal(mon.moves[3].move, "TOXIC", "the father's compatible machine comes next")
  Assert.equal(mon.moves[4].move, "SYNTHESIS", "the shared learn-up move closes the set")
  Assert.isFalse(world.service:hasEgg(), "no identity waits after the collection")
end

function T.egg_collection_refuses_a_full_party_and_duplicate_configuration()
  local world = fixture()
  depositPair(world, { species = "CHIKORITA", gender = "female" }, { species = "CHIKORITA", gender = "male" })
  for _ = 1, 255 do
    world.service:noteCommittedStep()
  end
  for _ = 1, Party.MAX do
    Assert.isTrue(world.mons:giveMon({ species = "CHIKORITA", level = 5, form = 0, heldItem = "NONE" }))
  end
  local drawnBefore = world.draws.lcCalls
  Assert.isFalse(world.service:receiveEgg(), "a full party takes no egg")
  Assert.equal(world.draws.lcCalls, drawnBefore, "a refused collection draws nothing")
  Assert.equal(world.mons:partyCount(), Party.MAX, "the full party stays as it was")
  Assert.isTrue(world.state:pendingEggPid() ~= 0, "the refusal keeps the pending identity")
end

function T.egg_reset_clears_the_identity_and_progress_together()
  local world = fixture()
  depositPair(world, { species = "CHIKORITA", gender = "female" }, { species = "CHIKORITA", gender = "male" })
  for _ = 1, 255 do
    world.service:noteCommittedStep()
  end
  Assert.isTrue(world.state:pendingEggPid() ~= 0, "the source step produced an identity")
  world.service:resetEgg()
  Assert.equal(world.state:pendingEggPid(), 0, "the source reset clears the identity")
  Assert.equal(world.state:eggCycleCounter(), 0, "the source reset clears the cycle progress")
  Assert.equal(world.state:count(), 2, "the reset keeps both parents")
  Assert.isFalse(world.service:hasEgg(), "nothing waits after the reset")
end

function T.service_capture_publishes_only_settled_custody()
  local world = fixture()
  local slot = gift(world, { species = "CHIKORITA", level = 5 })
  world.service:deposit(slot)
  local captured = world.service:capture()
  Assert.equal(captured.schema, DaycareState.SCHEMA)
  Assert.equal(#captured.slots, 1)
  Assert.equal(captured.pendingEggPid, 0)
  Assert.equal(captured.eggCycleCounter, 0)
  Assert.equal(world.service:savedState():count(), 1)
end

function T.deposit_loses_the_row_and_withdrawal_starts_at_zero()
  local world = fixture()
  Assert.isTrue(
    type(world.mons.partyAprijuice) == "function",
    "party juice rows are missing: HgssMonService.partyAprijuice(slot0) must return the occupied slot row"
  )
  local first = gift(world, { species = "CHIKORITA", level = 5 })
  local second = gift(world, { species = "TOTODILE", level = 5 })
  local keeper = { power = 81, stamina = 82, skill = 83, jump = 84, speed = 85 }
  local departing = { power = -91, stamina = -92, skill = -93, jump = -94, speed = -95 }
  local seeding = assert(world.mons:preparePartyBatch(world.mons:partyRevision(), {
    { slot = first, mon = world.mons:partyMon(first), aprijuice = departing },
    { slot = second, mon = world.mons:partyMon(second), aprijuice = keeper },
  }, {}))
  seeding.publish()

  world.service:deposit(first)
  Assert.equal(world.mons:partyCount(), 1, "the deposit compacts the party")
  Assert.deepEqual(
    world.mons:partyAprijuice(0),
    keeper,
    "the remaining occupant keeps its row after the deposit"
  )

  world.service:withdraw(0)
  Assert.equal(world.mons:partyCount(), 2)
  Assert.deepEqual(world.mons:partyAprijuice(0), keeper, "withdrawal preserves the resident row")
  Assert.deepEqual(
    world.mons:partyAprijuice(1),
    { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
    "a withdrawn parent re-enters the party at zero"
  )
end

function T.the_togepi_gift_records_the_fixed_mr_pokemon_receipt_location()
  local world = fixture(CatalogFixture.makeTogepiCatalog())
  Assert.isTrue(world.service:giveTogepiEgg(), "the original gift enters an empty party")
  local egg = world.mons:partyMon(0)
  Assert.isTrue(egg.isEgg, "the gift is an unhatched egg")
  Assert.equal(egg.egg.location, 2013, "SetEggStats receives METLOC_MR_POKEMON regardless of the field map")
end

function T.the_hatch_receipt_applies_source_strategy_six_ownership_and_egg_migration()
  local world = fixture()
  Assert.isTrue(world.mons:giveEgg({ species = "PICHU", locationOffset = 14 }), "the fixture stages an egg")
  -- Turn the staged egg into a foreign-OT record whose pre-hatch meeting
  -- record carries a location and date, so strategy 6 has something to
  -- migrate into the egg receipt fields.
  local staged = world.mons:partyMon(0)
  staged.origin.trainerId = 4321
  staged.origin.trainerName = "SILVER"
  staged.origin.trainerGender = 1
  staged.egg = { location = 2014, date = { year = 2020, month = 12, day = 31 } }
  staged.met = { location = 7, date = { year = 2020, month = 1, day = 1 }, level = 0, terrain = 0 }
  staged.friendship = 0
  local rev = world.mons:partyRevision()
  local prep = assert(world.mons:preparePartyChanges(rev, { { slot = 0, mon = staged } }))
  prep.publish()

  for _ = 1, 255 do
    world.service:noteCommittedStep()
  end
  local hatch = assert(world.service:activeHatch(), "the zero-friendship egg starts its hatch claim")
  Assert.equal(hatch.slot, 0)
  world.service:finishHatch()
  local mon = world.mons:partyMon(0)
  local profile = CatalogFixture.profile()
  Assert.equal(mon.origin.trainerId, profile.trainerId, "strategy 6 rewrites the hatching player's OT id")
  Assert.equal(mon.origin.trainerName, profile.name, "strategy 6 rewrites the hatching player's OT name")
  Assert.equal(mon.origin.trainerGender, profile.gender, "strategy 6 rewrites the hatching player's OT gender")
  Assert.equal(mon.egg.location, 7, "a foreign egg's pre-hatch met location becomes its egg location")
  Assert.deepEqual(
    mon.egg.date,
    { year = 2020, month = 1, day = 1 },
    "a foreign egg's pre-hatch met date becomes its egg date"
  )
  Assert.equal(mon.met.location, 7, "the new meeting record uses the current map section")
  Assert.deepEqual(mon.met.date, CatalogFixture.metDate(), "the new meeting record uses the current date")
  world.service:releaseHatch()
end


function T.deposit_clears_authored_mail_when_the_item_is_not_mail()
  local world = fixture()
  local slot = gift(world, { species = "TOTODILE", level = 5 })
  stageMon(world, slot, function(mon)
    mon.mail = {
      schema = "g4-mail-v2",
      type = 0,
      author = { trainerId = CatalogFixture.profile().trainerId, name = "RED", gender = 0, language = 2, game = 7 },
      icons = { false, false, false },
      lines = { false, false, false },
    }
  end)
  world.service:deposit(slot)
  local stored = assert(world.state:mon(0))
  Assert.deepEqual(stored.mail, {}, "BoxMonIsHoldingMail gates the stored DaycareMail extras")
end

function T.sanitize_ignores_unsupported_alternate_forms_without_a_revision()
  local world = fixture()
  local slot = gift(world, { species = "EEVEE", level = 5, form = 1 })
  local before = world.mons:partyRevision()
  Assert.equal(world.service:sanitizeMon(slot), 0)
  Assert.equal(world.mons:partyRevision(), before, "the source switch leaves unsupported forms untouched")
  Assert.equal(world.mons:partyMon(slot).form, 1, "the unsupported form stays on the parent")
end

return { tests = T }
