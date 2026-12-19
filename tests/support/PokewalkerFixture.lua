-- Synthetic walker domain fixture: a real GameSaveStore over an in-memory
-- backend, a real HgssMonService restored from the synthetic mon catalog,
-- story-eligible save records carrying boxed and party mons, a fake
-- installation step source speaking the snapshot contract, and a synthetic
-- semantic course catalog. No ROM data is involved; the store, the mon
-- service, and save normalization all run their production code.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local DisplayContext = require("libs.ui.src.DisplayContext")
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
local PcCache = require("libs.assets.src.PcCache")
local PcPresentationFixture = require("tests.support.PcPresentationFixture")
local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
local CacheFs = require("libs.storage.src.CacheFs")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")

local Fixture = {}

Fixture.PROFILE = { name = "GOLD", gender = 0, trainerId = 0 }
Fixture.DATE = { year = 2009, month = 9, day = 13 }

-- A host display context over one single-surface drawable; measuring
-- names the drawable size explicitly.
function Fixture.displayContext()
  return DisplayContext.new({
    graphics = {
      getDimensions = function()
        return 640, 480
      end,
      getDPIScale = function()
        return 1
      end,
    },
  })
end

-- A companion `measureDisplay` collaborator over a fixed drawable size.
---@param width number
---@param height number
---@return fun(): DisplayMeasurement
function Fixture.measuring(width, height)
  local measurement = Fixture.displayContext():measure(width, height)
  return function()
    return measurement
  end
end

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

-- One synthetic semantic course catalog in the provider shape: courses
-- keyed by stable id 0..26, the first two free, each later ordinary
-- course costing one hundred more received Watts than its predecessor,
-- and the seven event courses grant-only at zero threshold. Every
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
  for courseId = 0, 26 do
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
      requiredWatts = courseId < 2 and 0 or courseId < 20 and (courseId - 1) * 100 or 0,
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

-- Synthetic LCD catalog plumbing: a complete current-schema walker
-- manifest whose fixed rasters, masks, glyphs, and scores are marked
-- patterns any test oracle can recompute by hand. Every raster role
-- carries a position-distinguishing pattern; uniform roles stay
-- uniform so a drawn region is identifiable by its probes.
local function lcdRaster(width, height, pixelAt)
  local out = {}
  for y = 0, height - 1 do
    for x = 0, width - 1 do
      out[#out + 1] = string.char(pixelAt(x, y))
    end
  end
  return { width = width, height = height, pixels = table.concat(out) }
end

Fixture.lcdRaster = lcdRaster

local function filledRaster(width, height, value, markerValue)
  return lcdRaster(width, height, function(x, y)
    if x == 0 and y == 0 and markerValue ~= nil then
      return markerValue
    end
    return value
  end)
end

local function scoreEvent(ticks, frequency, legato)
  return {
    durationNumerator = ticks,
    durationDenominator = 32768,
    periodTicks = frequency > 0 and math.max(1, math.floor(32768 / frequency + 0.5)) or ticks,
    frequency = frequency,
    legato = legato == true,
  }
end

-- The sixteen normalized scores in catalog shape. The five cue scores
-- the Dowsing flow loads carry hand-known tick totals at the 32768 Hz
-- watch clock: a pitched note plus its explicit 321-tick silent
-- separator. Remaining scores carry one short note and separator.
function Fixture.lcdScores()
  local scores = {}
  for scoreId = 0, 15 do
    scores[scoreId] = { events = { scoreEvent(256, 256, false), scoreEvent(321, 0, false) }, repeatFrom = false }
  end
  scores[0] = { events = { scoreEvent(1024, 512, false), scoreEvent(321, 0, false) }, repeatFrom = false }
  scores[1] = { events = { scoreEvent(512, 256, false), scoreEvent(321, 0, false) }, repeatFrom = false }
  scores[2] = { events = { scoreEvent(256, 512, false), scoreEvent(321, 0, false) }, repeatFrom = false }
  scores[4] = { events = { scoreEvent(2048, 128, false), scoreEvent(321, 0, false) }, repeatFrom = false }
  scores[5] = { events = { scoreEvent(3072, 768, false), scoreEvent(321, 0, false) }, repeatFrom = false }
  return scores
end

-- Hand-known tick totals of the fixture cue scores above (note plus
-- separator), so phase-gate tests advance the timeline exactly.
Fixture.SCORE_TICKS = {
  [0] = 1345,
  [1] = 833,
  [2] = 577,
  [3] = 577,
  [4] = 2369,
  [5] = 3393,
  [7] = 577,
  [10] = 577,
  [11] = 577,
  [12] = 577,
  [13] = 577,
  [14] = 577,
  [15] = 577,
}

local function syntheticGlyphs()
  local glyphs = {}
  local charmap = {}
  local function addGlyph(char, code, width, advance)
    charmap[char] = code
    glyphs[tostring(code)] = {
      width = width,
      height = 16,
      advance = advance,
      pixels = lcdRaster(width, 16, function(x, y)
        if x == 0 and y == 0 then
          return 3
        end
        if x == 0 then
          return 2
        end
        if (x + y + code) % 3 == 0 then
          return 1
        end
        return 0
      end).pixels,
    }
  end
  for byte = string.byte("A"), string.byte("Z") do
    addGlyph(string.char(byte), 2000 + byte, 5, 6)
  end
  for byte = string.byte("0"), string.byte("9") do
    addGlyph(string.char(byte), 3000 + byte, 5, 6)
  end
  addGlyph(" ", 32, 3, 3)
  glyphs["32"].pixels = string.rep(string.char(0), 3 * 16)
  local wide = glyphs["2087"]
  glyphs["2087"] = {
    width = 8,
    height = 16,
    advance = 9,
    pixels = lcdRaster(8, 16, function(x, y)
      if x == 0 and y == 0 then
        return 3
      end
      if (x + y) % 2 == 0 then
        return 1
      end
      return 0
    end).pixels,
  }
  assert(wide ~= nil, "the wide glyph replaces its loop record")
  addGlyph("\195\169", 4001, 5, 6)
  return { glyphs = glyphs, charmap = charmap, letterSpacing = 0, lineHeight = 16 }
end

function Fixture.lcdCatalog()
  local rasters = {}
  for digit = 0, 9 do
    rasters["digit." .. digit] = lcdRaster(8, 16, function(x, y)
      if x == 0 and y == 0 then
        return (digit % 3) + 1
      end
      return digit % 4
    end)
  end
  rasters.watts = lcdRaster(16, 16, function(x, y)
    return (x + y) % 4
  end)
  rasters.ball = filledRaster(8, 8, 2, 3)
  rasters.treasure = lcdRaster(8, 8, function(x, y)
    if x == 7 and y == 7 then
      return 2
    end
    if x == 0 and y == 0 then
      return 1
    end
    return 3
  end)
  for _, direction in ipairs({ "up", "down", "left", "right" }) do
    for variant = 0, 2 do
      rasters["cursor." .. direction .. "." .. variant] = filledRaster(8, 8, variant + 1)
    end
  end
  rasters.returnArrow = filledRaster(8, 16, 2, 3)
  rasters.next = lcdRaster(8, 8, function(x, y)
    return (x + 2 * y) % 4
  end)
  rasters.battery = filledRaster(8, 8, 3)
  rasters["menu.radar.label"] = filledRaster(80, 16, 1, 3)
  rasters["menu.dowsing.label"] = filledRaster(80, 16, 2, 3)
  rasters["menu.radar.icon"] = filledRaster(16, 16, 1)
  rasters["menu.dowsing.icon"] = filledRaster(16, 16, 2)
  rasters.grass = lcdRaster(16, 16, function(x, y)
    if x == 0 and y == 0 then
      return 2
    end
    if x == 15 and y == 15 then
      return 3
    end
    return 1
  end)
  rasters.litGrass = lcdRaster(16, 16, function(x, y)
    if x == 0 and y == 0 then
      return 3
    end
    if x == 5 and y == 5 then
      return 1
    end
    return 2
  end)
  rasters.attemptsLabel = filledRaster(32, 16, 1, 3)
  rasters.attemptsSuffix = filledRaster(24, 16, 2, 3)
  rasters.radarGrass = lcdRaster(32, 24, function(x, y)
    if x == 0 and y == 0 then
      return 2
    end
    if x == 31 and (y == 15 or y == 23) then
      return 3
    end
    return 1
  end)
  rasters["bubble.0"] = lcdRaster(16, 16, function(x, y)
    if x == 15 and y == 15 then
      return 2
    end
    return 1
  end)
  rasters["bubble.1"] = lcdRaster(16, 16, function(x, y)
    if x == 15 and y == 15 then
      return 1
    end
    return 2
  end)
  rasters["bubble.2"] = lcdRaster(16, 16, function(x, y)
    if x == 15 and y == 15 then
      return 1
    end
    return 3
  end)
  rasters.revealMarker = filledRaster(16, 16, 3)
  rasters.hitEffect = filledRaster(16, 32, 1)
  rasters.criticalHitEffect = filledRaster(16, 32, 2)
  rasters.cloud = filledRaster(32, 24, 1)
  rasters.hpSegment = filledRaster(8, 8, 2)
  rasters.star = filledRaster(8, 8, 3)
  rasters.battleMenu = filledRaster(96, 32, 1)
  for message = 0, 67 do
    rasters["message." .. message] = lcdRaster(96, 16, function(x, y)
      if x >= 88 and y >= 8 then
        return (x + y) % 4
      end
      if y == 0 and x == 0 then
        return 3
      end
      if y == 1 and x == 1 then
        return message % 4
      end
      if y == 1 and x == 2 then
        return math.floor(message / 4) % 4
      end
      if y == 1 and x == 3 then
        return math.floor(message / 16) % 4
      end
      return 1
    end)
  end
  rasters.confirmationPrompt = filledRaster(80, 16, 1, 3)
  return {
    schema = PokewalkerCache.SCHEMA,
    courses = Fixture.courses(),
    walkerIcons = {
      {
        selector = "TOTODILE/f0",
        frames = {
          { image = "assets/generated/pokewalker/fixture-icon.g4im", width = 2, height = 2, durationTicks = 3 },
        },
      },
    },
    lcd = {
      rasters = rasters,
      masks = {
        ballMask = string.rep(string.char(0), 8),
        nextMask = string.char(0xFF, 0x0F, 0xF0, 0x55, 0xAA, 0x01, 0x80, 0x3C),
      },
      font = syntheticGlyphs(),
    },
    scores = Fixture.lcdScores(),
  }
end

-- One route-motif scene payload in the generated raster encoding:
-- exact catalog shades for the marked index pattern (x*3+y*7) % 4.
local MOTIF_SHADES = { 255, 190, 118, 36 }

function Fixture.sceneBytes()
  local rgba = {}
  for y = 0, 23 do
    for x = 0, 31 do
      local shade = MOTIF_SHADES[(x * 3 + y * 7) % 4 + 1]
      rgba[#rgba + 1] = string.char(shade, shade, shade, 255)
    end
  end
  return RasterImageFormat.encode(32, 24, table.concat(rgba))
end

Fixture.MOTIF_SHADES = MOTIF_SHADES

-- The generated-cache view a composed screen reads its walker catalog
-- and route motifs from: real CacheFs over the in-memory backend,
-- holding the synthetic manifest, provenance, marker, every course
-- scene, the one icon frame, and the synthetic PC manifest the box
-- picker draws with.
function Fixture.walkerCacheFs()
  local backend = FakeCache.new()
  local cacheFs = CacheFs.forVersion("heartgold", backend)
  local manifest = Fixture.lcdCatalog()
  cacheFs:writeLua(PokewalkerCache.manifestPath(), manifest)
  cacheFs:writeLua(
    PokewalkerCache.provenancePath(),
    { cacheFormat = PokewalkerCache.FORMAT, schema = PokewalkerCache.SCHEMA }
  )
  cacheFs:write(PokewalkerCache.markerPath(), PokewalkerCache.marker("synthetic-rom", "synthetic-deps"))
  local scene = Fixture.sceneBytes()
  for courseId = 0, 26 do
    cacheFs:write(manifest.courses[courseId].scene, scene)
  end
  cacheFs:write("assets/generated/pokewalker/fixture-icon.g4im", scene)
  cacheFs:writeLua(PcCache.manifestPath(), PcPresentationFixture.manifest())
  return cacheFs, manifest
end

-- Activity modules under contract, resolved with a named missing-
-- behavior failure rather than a bare require error at suite load.
local function activityModuleOf(path, behavior)
  local ok, module = pcall(require, path)
  Assert.isTrue(ok, behavior .. ": " .. tostring(module))
  return module
end

function Fixture.lcdModule()
  return activityModuleOf(
    "game.hgss.src.pokewalker.PokewalkerLcd",
    "the walker LCD compositor must compose the native indexed frame"
  )
end

function Fixture.scoreModule()
  return activityModuleOf(
    "game.hgss.src.pokewalker.PokewalkerScore",
    "the walker score timeline must model accessory note completion"
  )
end

function Fixture.activityModule()
  return activityModuleOf(
    "game.hgss.src.pokewalker.PokewalkerActivity",
    "the walker activity controller must own one paid Dowsing attempt"
  )
end

-- A recording score output adapter: plain note/stop functions the
-- score timeline drives. The tolerant signatures admit either call
-- shape; failures can be injected by replacing a function.
function Fixture.scoreOutput()
  local recording = { notes = {}, stops = 0 }
  recording.output = {
    note = function(a, b)
      local frequency = type(a) == "table" and b or a
      recording.notes[#recording.notes + 1] = frequency
    end,
    stop = function()
      recording.stops = recording.stops + 1
    end,
  }
  return recording
end

-- Detached native raster inputs one prepared activity borrows: the
-- course motif, the offered item strip, the offered catch strip, and
-- the three carried-slot name strips of each reward kind.
function Fixture.activityVisuals()
  local motif = lcdRaster(32, 24, function(x, y)
    if x == 0 and y == 0 then
      return 3
    end
    return (x * 3 + y * 7) % 4
  end)
  local function strip(width, value)
    return lcdRaster(width, 16, function(x, y)
      if x == 0 and y == 0 then
        return 3
      end
      if x == width - 1 and y == 15 then
        return 1
      end
      return value
    end)
  end
  -- Battle sprite frames: both animation frames share one fill so a
  -- masked-overlap expectation does not depend on the frame parity;
  -- the left/right top markers distinguish mirroring, and the bottom
  -- marker encodes the frame variant. Encounter frames fill 1,
  -- companion frames fill 2.
  local function spriteFrame(fill, variant)
    return lcdRaster(32, 24, function(x, y)
      if x == 0 and y == 0 then
        return 3
      end
      if x == 31 and y == 0 then
        return 2
      end
      if x == 15 and y == 23 then
        return variant == 0 and 3 or 1
      end
      return fill
    end)
  end
  local encounterFrames = {}
  for index = 1, 3 do
    encounterFrames[index] = { spriteFrame(1, 0), spriteFrame(1, 1) }
  end
  local encounterStrips = {}
  for index = 1, 3 do
    encounterStrips[index] = lcdRaster(80, 16, function(x, y)
      if x == 0 and y == 0 then
        return 3
      end
      if x == 79 and y == 15 then
        return 1
      end
      return index
    end)
  end
  return {
    motif = motif,
    itemStrip = strip(96, 2),
    catchStrip = strip(80, 3),
    slotStrips = { strip(96, 1), strip(96, 2), strip(96, 3) },
    catchSlotStrips = { strip(80, 1), strip(80, 2), strip(80, 3) },
    companionFrames = { spriteFrame(2, 0), spriteFrame(2, 1) },
    encounterFrames = encounterFrames,
    companionStrip = lcdRaster(80, 16, function(x, y)
      if x == 0 and y == 0 then
        return 1
      end
      if x == 79 and y == 15 then
        return 2
      end
      return 3
    end),
    encounterStrips = encounterStrips,
  }
end

-- A detached LCD catalog copy carrying one replacement ball mask, for
-- scenarios that must distinguish a masked source blit from drawing
-- the ball over the sprite (the zero-column production mask keeps the
-- destination high plane, so overlap expectations stay computable).
function Fixture.lcdCatalogWithBallMask(mask)
  local catalog = copy(Fixture.lcdCatalog())
  catalog.lcd.masks.ballMask = mask
  return catalog
end

-- One detached paid Radar descriptor in the session outcome shape.
function Fixture.radarDescriptor(overrides)
  local descriptor = Fixture.dowsingDescriptor(overrides)
  descriptor.kind = "radar"
  for key, value in pairs(overrides or {}) do
    descriptor[key] = value
  end
  return descriptor
end

-- One detached paid-attempt descriptor in the session outcome shape.
function Fixture.dowsingDescriptor(overrides)
  local encounters = {}
  for index = 1, 3 do
    encounters[index] = copy(Fixture.courses()[0].encounters[index])
  end
  local descriptor = {
    id = 1,
    kind = "dowsing",
    seed = 1,
    courseId = 0,
    encounters = encounters,
    dailySteps = 100,
    watts = 7,
  }
  for key, value in pairs(overrides or {}) do
    descriptor[key] = value
  end
  return descriptor
end

-- ---------------------------------------------------------------------
-- Radar/battle controller driver over the real session. The oracle is
-- hand-transcribed from the pinned firmware tables: one shared LCG
-- (1664525/1013904223 mod 2^32), construction draws in
-- RadarChooseEncounter/RadarInit order (one shared chance roll, one
-- rounds draw, one active-patch draw), exactly one pre-dispatch draw
-- per poll, one response draw per score-inactive choose-action poll,
-- one capture draw at each capture-check transition, and the two
-- round-setup draws at a reveal-to-select transition. Battle response
-- weights are indexed by row (opening, after-hit, after-critical,
-- after-dodged, after-staredown) with columns for codes 0/1/2; the
-- firmware cumulative test visits code 2, then 1, then 0. Capture
-- thresholds are indexed by remaining opponent HP 1..4. Rolls use the
-- full-width (draw >> 3) % 100 of the u32 generator.

local U32 = require("libs.codec.src.U32")

function Fixture.pwNext(state)
  return U32.add(U32.mul(state, 1664525), 1013904223)
end

Fixture.BATTLE_RESPONSE_WEIGHTS = {
  { 45, 35, 20 },
  { 40, 30, 30 },
  { 50, 40, 10 },
  { 60, 30, 10 },
  { 20, 30, 50 },
}
Fixture.CAPTURE_THRESHOLDS = { 97, 79, 66, 56 }
Fixture.RADAR_RESPONSE_LIMITS = { 64, 48, 32, 24 }
Fixture.RADAR_DELAY_RANGES = { 16, 32, 48 }

local function battleCodeForRoll(row, roll)
  local weights = Fixture.BATTLE_RESPONSE_WEIGHTS[row + 1]
  if roll < weights[3] then
    return 2
  end
  if roll < weights[3] + weights[2] then
    return 1
  end
  return 0
end
Fixture.battleCodeForRoll = battleCodeForRoll

-- Simulates RadarChooseEncounter + RadarInit construction draws over
-- one descriptor. Returns the oracle state after construction plus the
-- chosen one-based encounter index, required rounds, and first active
-- patch, with the initial delay/response counters.
function Fixture.radarConstruction(descriptor)
  local state = descriptor.seed % 4294967296
  local chanceRoll = nil
  local encounterIndex = nil
  if descriptor.bonusEncounter ~= nil then
    local bonus = descriptor.bonusEncounter
    if descriptor.dailySteps >= bonus.minimumSteps then
      local bonusDraw = Fixture.pwNext(state)
      state = bonusDraw
      if bonusDraw % 100 < bonus.chance then
        encounterIndex = 4
      end
    end
  end
  if encounterIndex ~= 4 then
    local chanceDraw = Fixture.pwNext(state)
    state = chanceDraw
    chanceRoll = chanceDraw % 100
    encounterIndex = 3
    for index = 1, 3 do
      local row = descriptor.encounters[index]
      if descriptor.dailySteps >= row.minimumSteps and chanceRoll < row.chance then
        encounterIndex = index
        break
      end
    end
  end
  local roundsDraw = Fixture.pwNext(state)
  state = roundsDraw
  local rounds
  if encounterIndex == 4 then
    rounds = 3 + math.floor(roundsDraw / 8) % 2
  else
    rounds = (4 - encounterIndex) + math.floor(roundsDraw / 8) % 2
  end
  local patchDraw = Fixture.pwNext(state)
  state = patchDraw
  local activePatch = math.floor((patchDraw % 65536) / 32) % 4
  return {
    state = state,
    chanceRoll = chanceRoll or 0,
    encounterIndex = encounterIndex,
    rounds = rounds,
    activePatch = activePatch,
    delay = 5,
    response = Fixture.RADAR_RESPONSE_LIMITS[1],
  }
end

---@param opts { session: table, descriptor: table, catalog: table?, visuals: table? }
function Fixture.newRadarDriver(opts)
  local session = opts.session
  local descriptor = opts.descriptor
  local score = Fixture.scoreModule().new({ scores = Fixture.lcdScores() })
  local active = session:view().active
  local catalog = opts.catalog or Fixture.lcdCatalog()
  local act = Fixture.activityModule().new({
    descriptor = descriptor,
    catalog = catalog,
    visuals = opts.visuals or Fixture.activityVisuals(),
    score = score,
    items = Fixture.copy(active.items),
    catches = Fixture.copy(active.catches),
    apply = function(id, operation)
      return session:applyActivity(id, operation, session:view().revision)
    end,
  })
  local construction = Fixture.radarConstruction(descriptor)
  local driver = {
    session = session,
    descriptor = descriptor,
    score = score,
    act = act,
    oracleState = construction.state,
    chanceRoll = construction.chanceRoll,
    encounterIndex = construction.encounterIndex,
    rounds = construction.rounds,
    activePatch = construction.activePatch,
    delay = construction.delay,
    response = construction.response,
    round = 0,
    polls = 0,
    refreshes = 0,
    lastResponseRoll = nil,
    lastResponseCode = nil,
    lastCaptureRoll = nil,
    lastCapturePass = nil,
  }
  function driver:step(edges)
    local before = self.act:status()
    local scoreWasActive = self.score:active() == true
    -- A frozen refusal boundary consumes no draw, in the oracle
    -- exactly as in the controller.
    if before.error == nil then
      self.oracleState = Fixture.pwNext(self.oracleState)
      self.polls = self.polls + 1
    end
    local status = self.act:step(edges or {})
    if before.phase == "battle_choose" and not scoreWasActive then
      local draw = Fixture.pwNext(self.oracleState)
      self.oracleState = draw
      self.lastResponseRoll = math.floor(draw / 8) % 100
      self.lastResponseCode = battleCodeForRoll(before.responseRow or 0, self.lastResponseRoll)
    end
    if before.phase == "battle_capture_check" and status.phase ~= "battle_capture_check" then
      local draw = Fixture.pwNext(self.oracleState)
      self.oracleState = draw
      self.lastCaptureRoll = math.floor(draw / 8) % 100
      local hp = before.opponentHp or 0
      self.lastCapturePass = hp > 0 and self.lastCaptureRoll < Fixture.CAPTURE_THRESHOLDS[hp]
    end
    if before.phase == "radar_reveal" and status.phase == "radar_select" then
      local delayDraw = Fixture.pwNext(self.oracleState)
      self.oracleState = delayDraw
      local patchDraw = Fixture.pwNext(self.oracleState)
      self.oracleState = patchDraw
      self.round = (before.round or 0) + 1
      self.delay = math.floor(delayDraw / 4) % 256 % Fixture.RADAR_DELAY_RANGES[self.round] + 16
      self.response = Fixture.RADAR_RESPONSE_LIMITS[self.round + 1]
      self.activePatch = math.floor(patchDraw / 32) % 4
    end
    return status
  end
  function driver:refresh()
    self.refreshes = self.refreshes + 1
    return self.act:refresh()
  end
  function driver:advance(ticks)
    return self.act:advance(ticks)
  end
  function driver:advanceScore()
    return self.act:advance(100000)
  end
  function driver:status()
    return self.act:status()
  end
  function driver:navigateTo(target)
    local guard = 0
    while self.act:status().selectedPatch ~= target do
      guard = guard + 1
      Assert.isTrue(guard <= 4, "radar navigation reaches the target patch")
      self:advanceScore()
      self:step({ right = true })
    end
  end
  function driver:confirm()
    self:advanceScore()
    return self:step({ center = true })
  end
  -- Polls with no edges (score advanced first) until the predicate
  -- accepts the status. Bounded, with the bound named in the failure.
  function driver:waitUntil(label, predicate, maxPolls)
    for _ = 1, maxPolls or 400 do
      self:advanceScore()
      local status = self:step({})
      if predicate(status) then
        return status
      end
    end
    error("timed out waiting for " .. label, 2)
  end
  -- Refresh/step pairs until the phase is one of the named set.
  function driver:runToPhase(label, phases, maxIter)
    local wanted = {}
    for _, phase in ipairs(phases) do
      wanted[phase] = true
    end
    if wanted[self.act:status().phase] then
      return self.act:status()
    end
    for _ = 1, maxIter or 400 do
      self:refresh()
      self:advanceScore()
      local status = self:step({})
      if wanted[status.phase] then
        return status
      end
    end
    error("timed out running to " .. label, 2)
  end
  -- Plays every radar round correctly through the oracle active
  -- patches, ending in the battle transition phase.
  function driver:playRadarCorrectly()
    while true do
      Assert.equal(self.act:status().phase, "radar_select", "radar play waits in selection")
      self:navigateTo(self.activePatch)
      self:confirm()
      Assert.equal(self.act:status().phase, "radar_reveal", "the correct patch reveals")
      local status = self:waitUntil("the reveal to resolve", function(s)
        return s.phase == "radar_select" or s.phase == "radar_transition"
      end, 200)
      if status.phase == "radar_transition" then
        return status
      end
    end
  end
  function driver:toBattle()
    if self.act:status().phase ~= "radar_transition" then
      self:playRadarCorrectly()
    end
    return self:runToPhase("battle opening", { "battle_opening" }, 100)
  end
  -- The response code the NEXT score-inactive choose poll will draw.
  function driver:responsePrediction()
    local row = self.act:status().responseRow or 0
    local pre = Fixture.pwNext(self.oracleState)
    local draw = Fixture.pwNext(pre)
    local roll = math.floor(draw / 8) % 100
    return { roll = roll, code = battleCodeForRoll(row, roll) }
  end
  -- Presses the given edges on the first choose poll whose drawn
  -- response code equals the wanted code; earlier polls carry no
  -- input and still consume their response draw, exactly as the
  -- firmware does. Returns the prediction that matched.
  function driver:forceAction(wantedCode, edges)
    for _ = 1, 600 do
      self:advanceScore()
      local prediction = self:responsePrediction()
      if prediction.code == wantedCode then
        local status = self:step(edges)
        Assert.equal(status.responseCode, wantedCode, "the forced poll draws the wanted response code")
        Assert.equal(self.lastResponseRoll, prediction.roll, "the forced poll consumes the predicted draw")
        return prediction
      end
      self:step({})
    end
    error("no choose poll drew response code " .. wantedCode, 2)
  end
  -- The capture roll the NEXT capture-check transition poll will draw
  -- at the status HP.
  function driver:capturePrediction()
    local hp = self.act:status().opponentHp or 0
    local pre = Fixture.pwNext(self.oracleState)
    local draw = Fixture.pwNext(pre)
    local roll = math.floor(draw / 8) % 100
    return {
      roll = roll,
      pass = hp > 0 and roll < Fixture.CAPTURE_THRESHOLDS[hp],
    }
  end
  -- Inserts no-edge polls during the current capture-check phase
  -- (frame below its limit, so each poll spends only the
  -- pre-dispatch draw) until the transition poll predicts the wanted
  -- roll. The caller then refreshes to the limit and polls once.
  function driver:alignCapture(wantedRoll)
    for _ = 1, 6000 do
      local prediction = self:capturePrediction()
      if prediction.roll == wantedRoll then
        return prediction
      end
      local status = self:step({})
      Assert.equal(status.phase, "battle_capture_check", "alignment polls stay below the check limit")
    end
    error("no alignment poll predicted capture roll " .. wantedRoll, 2)
  end
  -- Refreshes to the current phase limit, then polls the transition.
  function driver:finishPhaseFrames(frames)
    for _ = 1, frames do
      self:refresh()
    end
    self:advanceScore()
    return self:step({})
  end
  return driver
end

return Fixture
