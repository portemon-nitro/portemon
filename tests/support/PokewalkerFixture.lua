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
-- in source order, with empty held-item and move slots explicit.
function Fixture.courses()
  local courses = {}
  for courseId = 0, 19 do
    local encounters = {}
    for encounterIndex = 1, 6 do
      encounters[encounterIndex] = {
        species = "BULBASAUR",
        level = 5,
        form = 0,
        gender = "male",
        heldItem = false,
        moves = { "POUND", false, false, false },
        minimumSteps = 0,
        chance = 100,
        fixedFacing = false,
      }
    end
    local items = {}
    for itemIndex = 1, 10 do
      items[itemIndex] = { item = "POTION", minimumSteps = 0, chance = 10 }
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

-- A fake installation step source speaking the snapshot contract. Tests
-- move the total, the status, and the stream identity directly; refresh
-- simply reports readiness, exactly as a settled durable sample would.
function Fixture.fakeSource(total, streamId)
  local source = {
    status = "ready",
    streamId = streamId or "stream-a",
    total = total or 0,
    sampledAt = 1704067200,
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
  return {
    catalog = catalog,
    monCatalog = catalog,
    itemCatalog = itemCatalog,
    charmap = CatalogFixture.CHARMAP,
    language = "english",
  }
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
  local wrapped = { saves = 0, failSave = false }
  function wrapped:load(saveId)
    return store:load(saveId)
  end
  function wrapped:save(record)
    self.saves = self.saves + 1
    if self.failSave then
      error("injected save failure", 0)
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
  local preparation = assert(service:preparePcChanges(
    { partyRevision = service:partyRevision(), boxRevision = service:boxRevision() },
    {
      boxUpdates = {
        { box = 0, slot = 0, mon = copy(boxedMon) },
        { box = 0, slot = 1, mon = copy(secondBoxed) },
        { box = 0, slot = 2, mon = copy(egg) },
      },
    }
  ))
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
