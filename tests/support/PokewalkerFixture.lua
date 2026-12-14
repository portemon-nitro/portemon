-- Synthetic walker domain fixture: a real GameSaveStore over an in-memory
-- backend, a real HgssMonService restored from the synthetic mon catalog,
-- story-eligible save records carrying boxed and party mons, a fake
-- installation step source speaking the snapshot contract, and a synthetic
-- semantic course catalog. No ROM data is involved; the store, the mon
-- service, and save normalization all run their production code.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local Experience = require("libs.mons.src.gen4.Experience")
local FakeCache = require("tests.support.FakeCache")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local GameSaveStore = require("libs.hgss.src.save.GameSaveStore")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local MonFactory = require("libs.mons.src.gen4.MonFactory")
local MonsSave = require("libs.mons.src.MonsSave")
local PublishedSaveFixture = require("tests.support.PublishedSaveFixture")
local SaveFs = require("libs.storage.src.SaveFs")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local PokedexDexFixture = require("libs.hgss.tests.mons.pokedex_dex_fixture")
local PokedexKnowledge = require("libs.hgss.src.mons.PokedexKnowledge")

local Fixture = {}

Fixture.PROFILE = { name = "GOLD", gender = 0, trainerId = 0 }
Fixture.DATE = { year = 2009, month = 9, day = 13 }

local function copy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, item in pairs(value) do
    result[key] = copy(item)
  end
  return result
end

Fixture.copy = copy

-- The walker session/state modules under contract. Resolution failures are
-- reported as the missing domain behavior, never as a bare require error.
function Fixture.sessionModule()
  local ok, module = pcall(require, "game.hgss.src.pokewalker.PokewalkerSession")
  Assert.isTrue(
    ok,
    "the walker session must compose live and offline transfers over the mon service: " .. tostring(module)
  )
  return module
end

function Fixture.stateModule()
  local ok, module = pcall(require, "game.hgss.src.pokewalker.PokewalkerState")
  Assert.isTrue(ok, "the walker state must own the typed save bucket: " .. tostring(module))
  return module
end

-- One synthetic semantic course catalog in the provider shape: ordinary
-- courses keyed by stable id 0..19, the first two free, each later course
-- costing one hundred more received Watts than its predecessor. Every
-- course carries the full encounter, item, and advantage-type records
-- in source order, with empty held-item and move slots explicit. The
-- records name only species, moves, and items the synthetic catalogs
-- resolve, so a retained catch descriptor can become a real admitted
-- mon and a retained item can enter the real Bag service. Each encounter
-- index is distinguishable by species, form, gender, held item, moves,
-- and step threshold, so a selection among the ordered pairs is
-- observable without pinning the provider tables themselves.
function Fixture.courses()
  local encounterTemplates = {
    {
      species = "TOTODILE",
      level = 5,
      form = 0,
      gender = "male",
      heldItem = false,
      moves = { "SCRATCH", "LEER", false, false },
      minimumSteps = 20,
      chance = 50,
      fixedFacing = false,
    },
    {
      species = "PICHU",
      level = 7,
      form = 0,
      gender = "female",
      heldItem = "SITRUS_BERRY",
      moves = { "TACKLE", false, false, false },
      minimumSteps = 40,
      chance = 30,
      fixedFacing = true,
    },
    {
      species = "EEVEE",
      level = 6,
      form = 0,
      gender = "male",
      heldItem = false,
      moves = { "TACKLE", "TAIL_WHIP", false, false },
      minimumSteps = 60,
      chance = 40,
      fixedFacing = false,
    },
    {
      species = "SHEDINJA",
      level = 9,
      form = 0,
      gender = "genderless",
      heldItem = false,
      moves = { "SCRATCH", "HARDEN", false, false },
      minimumSteps = 80,
      chance = 20,
      fixedFacing = true,
    },
    {
      species = "CHIKORITA",
      level = 5,
      form = 0,
      gender = "male",
      heldItem = "SITRUS_BERRY",
      moves = { "TACKLE", "GROWL", "RAZOR_LEAF", false },
      minimumSteps = 100,
      chance = 25,
      fixedFacing = false,
    },
    {
      species = "PICHU",
      level = 8,
      form = 1,
      gender = "female",
      heldItem = false,
      moves = { "VOLT_TACKLE", false, false, false },
      minimumSteps = 120,
      chance = 15,
      fixedFacing = true,
    },
  }
  local itemKeys = {
    "POTION",
    "ETHER",
    "SITRUS_BERRY",
    "CHERI_BERRY",
    "REPEL",
    "HONEY",
    "POKE_BALL",
    "GREAT_BALL",
    "SOOTHE_BELL",
    "SMOKE_BALL",
  }
  local courses = {}
  for courseId = 0, 19 do
    local encounters = {}
    for encounterIndex = 1, 6 do
      encounters[encounterIndex] = copy(encounterTemplates[encounterIndex])
    end
    local items = {}
    for itemIndex = 1, 10 do
      items[itemIndex] = { item = itemKeys[itemIndex], minimumSteps = itemIndex * 10, chance = 10 }
    end
    courses[courseId] = {
      id = courseId,
      name = "Course " .. courseId,
      description = "Synthetic course " .. courseId,
      requiredWatts = courseId < 2 and 0 or (courseId - 1) * 100,
      scene = "scene/" .. courseId,
      encounters = encounters,
      items = items,
      advantageTypes = { "fire", "water", "grass" },
    }
  end
  return courses
end

-- A detached retained-catch record in the persisted carry shape: one
-- full course encounter record plus its stable receipt seed.
function Fixture.catchRecord(encounterIndex, receiptSeed)
  local record = copy(Fixture.courses()[0].encounters[encounterIndex])
  record.receiptSeed = receiptSeed
  return record
end

---@param seconds integer
---@return integer UTC day start containing the instant
function Fixture.dayStartOf(seconds)
  return math.floor(seconds / 86400) * 86400
end

-- A fake installation step source speaking the snapshot contract. Tests
-- move the total, the status, and the stream identity directly; refresh
-- simply reports readiness, exactly as a settled durable sample would.
function Fixture.fakeSource(total, streamId)
  local source = {
    status = "ready",
    streamId = streamId or "stream-a",
    total = total or 0,
    sampledAt = 1704067200,
    dayStart = Fixture.dayStartOf(1704067200),
    daySteps = 0,
    historyGap = false,
    simulated = false,
    generation = 0,
    complete = true,
    pending = false,
    boundaryCancellations = 0,
  }
  function source:snapshot()
    return {
      status = self.status,
      streamId = self.streamId,
      total = self.total,
      sampledAt = self.sampledAt,
      historyGap = self.historyGap,
      simulated = self.simulated,
      generation = self.generation,
      complete = self.complete,
      pending = self.pending or nil,
      dayStart = self.dayStart,
      daySteps = self.daySteps,
    }
  end
  function source:refresh()
    return self.status == "ready"
  end
  -- The single commit-boundary contract: a settled ready source
  -- satisfies synchronously with its frozen snapshot; a pending one
  -- holds the boundary open until a later publication covers it.
  function source:requestCommitBoundary()
    if self.status ~= "ready" then
      return {
        generation = self.generation,
        requestedAt = self.sampledAt,
        failed = true,
        status = self.status,
      }
    end
    if self.pending then
      return {
        generation = self.generation,
        requestedAt = self.sampledAt,
        failed = false,
        status = "ready",
      }
    end
    return {
      generation = self.generation,
      requestedAt = self.sampledAt,
      failed = false,
      status = "ready",
      snapshot = self:snapshot(),
    }
  end
  function source:cancelCommitBoundary()
    self.boundaryCancellations = self.boundaryCancellations + 1
  end
  function source:requestPermission()
    return self.status
  end
  return source
end

function Fixture.context()
  local catalog = CatalogFixture.makeCatalog()
  local itemCatalog = CatalogFixture.makeItemCatalog()
  local pokedexCatalog = PokedexDexFixture.buildPokedexCatalog()
  local dexMonCatalog = PokedexDexFixture.makeCatalog()
  local dexRefs = PokedexDexFixture.refs(dexMonCatalog, pokedexCatalog)
  dexRefs.legacyFlags = {
    dexEnabled = true,
    nationalDex = false,
    enabledInternational = false,
    canDetectForms = false,
  }
  local dateProvider = function()
    return copy(Fixture.DATE)
  end
  return {
    monCatalog = catalog,
    itemCatalog = itemCatalog,
    dexRefs = dexRefs,
    charmap = CatalogFixture.CHARMAP,
    language = "english",
    dateProvider = dateProvider,
  }
end

-- The real Bag service over one record bucket, for staging and for
-- reading quantities back through the production owner.
function Fixture.makeBagService(context, bagBucket)
  return HgssBagService.new({ catalog = context.itemCatalog, bag = copy(bagBucket) })
end

-- The real dex knowledge owner restored over one record bucket with the
-- fixture references the session receipt path consumes.
function Fixture.makeDexKnowledge(context, bucket)
  local refs = {
    species = copy(context.dexRefs.species),
    monCatalog = context.dexRefs.monCatalog,
    pokedexCatalog = copy(context.dexRefs.pokedexCatalog),
    nativeLanguage = context.dexRefs.nativeLanguage,
    legacyFlags = copy(context.dexRefs.legacyFlags),
  }
  return PokedexKnowledge.restore(copy(bucket), refs)
end

function Fixture.bagQuantity(context, record, itemKey)
  return Fixture.makeBagService(context, record.bag):quantity(itemKey)
end

function Fixture.dexCaught(context, record, species)
  return Fixture.makeDexKnowledge(context, record.pokedex):isCaught(species)
end

function Fixture.levelOf(catalog, mon)
  local curve = catalog:growthCurve(catalog:species(mon.species).growthCurve)
  return Experience.level(curve, mon.experience)
end

function Fixture.expFor(catalog, species, level)
  local curve = catalog:growthCurve(catalog:species(species).growthCurve)
  return Experience.expFor(curve, level)
end

-- Each created mon draws from its own generator seed so distinct fixture
-- mons are distinct individuals (personality is the identity the walker
-- tests count), while creation stays fully deterministic.
local createdMonCount = 0

local function nextMonSeed()
  createdMonCount = createdMonCount + 1
  return 0x1234 + createdMonCount
end

local function makeMon(catalog, species, level, nickname, experience)
  local factory = MonFactory.new(CatalogFixture.factoryArgs(nextMonSeed(), catalog))
  local mon = factory:createNormal({
    species = species,
    level = level,
    form = 0,
    profile = Fixture.PROFILE,
    ball = "POKE_BALL",
    location = 7,
    terrain = 4,
    date = Fixture.DATE,
  })
  if nickname ~= nil then
    mon.nickname = nickname
  end
  if experience ~= nil then
    mon.experience = experience
  end
  return mon
end

Fixture.makeMon = makeMon

function Fixture.makeEgg(catalog, species)
  local factory = MonFactory.new(CatalogFixture.factoryArgs(nextMonSeed(), catalog))
  return factory:createScriptEgg({
    species = species,
    profile = Fixture.PROFILE,
    location = 7,
    date = Fixture.DATE,
  })
end

function Fixture.makeMonService(context, bucket)
  return HgssMonService.new({
    catalog = context.monCatalog,
    bucket = bucket,
    profile = Fixture.PROFILE,
    game = "heartgold",
    language = "english",
    charmap = context.charmap,
  })
end

-- A counting, optionally failing store facade over the real store. Every
-- call delegates to GameSaveStore itself; the facade only injects the one
-- write failure the transaction tests exercise.
local function wrapStore(store)
  local wrapped = { saves = 0, failSave = false, failSaveFalse = false }
  function wrapped:load(saveId)
    return store:load(saveId)
  end
  function wrapped:save(record)
    self.saves = self.saves + 1
    if self.failSave then
      error("injected save failure", 0)
    end
    if self.failSaveFalse then
      return false
    end
    return store:save(record)
  end
  function wrapped:publishFirst(record)
    return store:publishFirst(record)
  end
  return wrapped
end

-- One published, story-eligible save: a party mon, three boxed mons in box
-- zero (two departures candidates and one egg), an unrelated extension
-- field the walker bucket must never disturb, and no walker bucket yet.
---@param options { total: integer?, streamId: string?, nearLevel: boolean?, level100: boolean? }?
function Fixture.newWorld(options)
  options = options or {}
  local backend = FakeCache.new()
  local saveFs = SaveFs.global(backend)
  local store = GameSaveStore.new(saveFs)
  local context = Fixture.context()
  local catalog = context.monCatalog

  local partyMon = makeMon(catalog, "TOTODILE", 5, "SPLASH")
  local boxedMon
  if options.level100 then
    boxedMon = makeMon(catalog, "CHIKORITA", 100, "LEAF")
  elseif options.nearLevel then
    local experience = Fixture.expFor(catalog, "CHIKORITA", 5) + 40
    boxedMon = makeMon(catalog, "CHIKORITA", 5, "LEAF", experience)
  else
    boxedMon = makeMon(catalog, "CHIKORITA", 5, "LEAF")
  end
  local secondBoxed = makeMon(catalog, "EEVEE", 5, "VEE")
  local egg = Fixture.makeEgg(catalog, "CHIKORITA")

  local service = Fixture.makeMonService(context, MonsSave.empty(7))
  service:addMon(copy(partyMon))
  local preparation =
    assert(service:preparePcChanges({ partyRevision = service:partyRevision(), boxRevision = service:boxRevision() }, {
      boxUpdates = {
        { box = 0, slot = 0, mon = copy(boxedMon) },
        { box = 0, slot = 1, mon = copy(secondBoxed) },
        { box = 0, slot = 2, mon = copy(egg) },
      },
    }))
  preparation.publish()

  local saveId = store:reserve()
  local record = PublishedSaveFixture.new(saveId, "heartgold")
  record.world.flags[FieldScriptSymbols.flagsByName.FLAG_GOT_POKEDEX] = true
  record.world.variables[FieldScriptSymbols.variablesByName.VAR_SCENE_ELMS_LAB] = 4
  record.mons = service:capture()
  record.extensionProbe = { schema = "probe-v1", note = "preserve" }
  store:publishFirst(record)

  local world = {
    backend = backend,
    saveFs = saveFs,
    store = store,
    wrappedStore = wrapStore(store),
    saveId = saveId,
    context = context,
    catalog = catalog,
    courses = Fixture.courses(),
    source = Fixture.fakeSource(options.total or 0, options.streamId),
    partyMon = copy(partyMon),
    boxedMon = copy(boxedMon),
    secondBoxed = copy(secondBoxed),
    egg = copy(egg),
  }
  function world:reload()
    local loaded, err = store:load(saveId)
    assert(loaded ~= nil, err and err.message or "save reload failed")
    return loaded
  end
  function world:openOffline(overrides)
    local opts = {
      store = self.wrappedStore,
      saveId = self.saveId,
      context = self.context,
      stepSource = self.source,
      courses = self.courses,
    }
    for key, value in pairs(overrides or {}) do
      opts[key] = value
    end
    return Fixture.sessionModule().openOffline(opts)
  end
  world.record = world:reload()
  return world
end

-- Paid-activity plumbing over the session surface: the descriptor and
-- the actual lost-Watt count ride the standard outcome, and the helpers
-- read them from the outcome's record field so a refusal can never be
-- mistaken for a started attempt.
function Fixture.beginActivity(session, kind, expectedRevision)
  Assert.isTrue(
    type(session.beginActivity) == "function",
    "the walker session must begin paid activities through its session API"
  )
  return session:beginActivity(kind, expectedRevision)
end

function Fixture.applyActivity(session, id, operation, expectedRevision)
  Assert.isTrue(
    type(session.applyActivity) == "function",
    "the walker session must apply paid-activity transitions through its session API"
  )
  return session:applyActivity(id, operation, expectedRevision)
end

function Fixture.activityDescriptor(outcome)
  Assert.isTrue(outcome.ok, "the paid activity starts: " .. tostring(outcome.reason))
  local descriptor = outcome.result or outcome.activity or outcome.descriptor
  Assert.notNil(descriptor, "a started paid activity returns its immutable descriptor")
  return descriptor
end

function Fixture.lostWatts(outcome)
  Assert.isTrue(outcome.ok, "the activity loss applies: " .. tostring(outcome.reason))
  local result = outcome.result or outcome
  local lost = result.lostWatts or result.lost or result.actualLost
  Assert.notNil(lost, "a loss transition returns the actual Watts lost")
  return lost
end

function Fixture.receiveGifts(session, expectedRevision, opts)
  Assert.isTrue(
    type(session.receiveGifts) == "function",
    "the walker session must receive retained gifts without ending the stroll"
  )
  return session:receiveGifts(expectedRevision, opts)
end

-- Stages retained rewards directly on the away stroll of one world
-- record through the store, the same durable bucket a played activity
-- persists. The session is closed or not yet opened by the caller.
function Fixture.stageRewards(world, rewards)
  local record = world:reload()
  Assert.notNil(record.pokewalker and record.pokewalker.active, "reward staging needs an away companion")
  local active = record.pokewalker.active
  if rewards.watts ~= nil then
    active.watts = rewards.watts
  end
  if rewards.items ~= nil then
    active.items = copy(rewards.items)
  end
  if rewards.catches ~= nil then
    active.catches = copy(rewards.catches)
  end
  if rewards.encounters ~= nil then
    active.encounters = copy(rewards.encounters)
  end
  world.store:save(record)
  return world:reload()
end

-- Fills every slot of one box in a record with detached copies of a mon.
function Fixture.fillBox(record, box, mon)
  local boxes = record.mons.boxes.boxes[box + 1]
  for slot = 1, #boxes.slots do
    boxes.slots[slot] = copy(mon)
  end
end

function Fixture.fillAllBoxes(record, mon)
  for box = 0, #record.mons.boxes.boxes - 1 do
    Fixture.fillBox(record, box, mon)
  end
end

return Fixture
