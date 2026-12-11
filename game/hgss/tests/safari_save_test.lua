-- Safari persistence and capacity: the v21 envelope advances to the new
-- schema with only the safari bucket added and every prior bucket intact,
-- captured safari state round-trips through its validator, a capture with
-- nowhere to go refuses before publication and closes through the storage
-- script at the domain boundary, and the historical step into v21 stays
-- byte-for-byte the shape it already produced.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local GameSave = require("libs.hgss.src.save.GameSave")
local HgssBattleCommitter = require("libs.hgss.src.battle.HgssBattleCommitter")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")

local T = {}

local loadZoneOk, SafariZone = pcall(require, "libs.hgss.src.field.SafariZone")
local loadSaveOk, SafariZoneSave = pcall(require, "libs.hgss.src.save.SafariZoneSave")

local function zoneModule()
  Assert.isTrue(
    loadZoneOk and SafariZone ~= nil,
    "a safari zone owner exists at libs.hgss.src.field.SafariZone restoring migrated state"
  )
  return SafariZone
end

local function saveModule()
  Assert.isTrue(
    loadSaveOk and SafariZoneSave ~= nil,
    "a safari save owner exists at libs.hgss.src.save.SafariZoneSave validating the persisted bucket"
  )
  return SafariZoneSave
end

local function slot(species, level)
  return { species = species, level = level, minLevel = level, maxLevel = level }
end

local function band(firstSpecies, firstLevel)
  local slots = {}
  local species = { firstSpecies, "TOTODILE", "EEVEE", "SHEDINJA" }
  for index = 1, 10 do
    slots[index] = slot(species[(index - 1) % 4 + 1], firstLevel + index - 1)
  end
  return slots
end

local function encounterData()
  local areas = {}
  for areaType = 0, 11 do
    local area = { base = {}, bonus = {} }
    area.base.land = { morning = band("CHIKORITA", 5), day = band("TOTODILE", 6), night = band("EEVEE", 7) }
    area.base.surf = { morning = band("CHIKORITA", 10), day = band("CHIKORITA", 10), night = band("CHIKORITA", 10) }
    area.base.oldRod = { morning = band("CHIKORITA", 3), day = band("CHIKORITA", 3), night = band("CHIKORITA", 3) }
    area.base.goodRod = { morning = band("TOTODILE", 8), day = band("TOTODILE", 8), night = band("TOTODILE", 8) }
    area.base.superRod = { morning = band("EEVEE", 13), day = band("EEVEE", 13), night = band("EEVEE", 13) }
    areas[areaType] = area
  end
  return { areas = areas }
end

---@param bucket table<string, unknown>
---@return table zone restored from the bucket
local function newZone(bucket)
  local Zone = zoneModule()
  saveModule()
  local args = { saved = bucket, encounterData = encounterData(), objectData = {}, trainerId = 0 }
  if type(Zone.new) == "function" then
    return Zone.new(args)
  end
  Assert.isTrue(type(Zone.restore) == "function", "the safari zone owner constructs from a saved bucket")
  return Zone.restore(bucket, args)
end

local function fieldOf(record, names)
  for _, name in ipairs(names) do
    if type(record) == "table" and record[name] ~= nil then
      return record[name]
    end
  end
  return nil
end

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

-- A populated v20 record: migrated through the existing historical step it
-- is the current predecessor envelope, carrying a coin balance, mixer
-- state in the older mart shape, and a save identity worth preserving.
local function v21Record()
  local v20 = {
    schema = "g4-game-save-v20",
    saveId = "save-00000042",
    versionId = "heartgold",
    playTimeSeconds = 3661,
    mapId = 60,
    fieldX = 100,
    fieldZ = 100,
    facing = "south",
    playerData = {
      profile = { name = "GOLD", gender = 0, trainerId = 42, money = 3000, coins = 777 },
      options = { textFrame = 0, textSpeed = "mid" },
    },
    world = { flags = { [10] = true }, variables = {}, objects = {}, rng = { seed = 7 } },
    scripts = { schema = "g4-script-save-v2", environments = {}, instances = {}, tasks = {} },
    auxiliaryUi = {},
    audio = {},
    mons = MonsSave.capture(Party.new():capture(), Lcrng.new(0x5A17C003):capture()),
    bag = { schema = "hgss-bag-v1", pockets = {}, registered = {} },
    mart = {
      schema = "g4-mart-save-v2",
      apricornBallStock = { FAST_BALL = 3 },
      athletePoints = 99,
    },
  }
  return GameSave.migrateV20(v20)
end

local function layoutTypes(zone)
  local layout = zone:activeLayout()
  local types = {}
  for index, area in ipairs(assert(layout.areas)) do
    types[index] = fieldOf(area, { "areaType", "area", "type", "areaNo" })
  end
  return types
end

-- The migration step into the new schema exists, adds only the safari
-- bucket under its schema, seeds the personal layout from the saved
-- trainer seed, leaves every other bucket and the source record intact,
-- and the current schema name moves exactly once.
function T.v21_record_migrates_with_only_the_safari_bucket_added()
  local input = v21Record()
  Assert.equal(input.schema, "g4-game-save-v21", "the fixture is the current predecessor envelope")
  Assert.isTrue(type(GameSave.migrateV21) == "function", "a v21-to-v22 migration step exists adding the safari bucket")
  Assert.equal(GameSave.SCHEMA, "g4-game-save-v23", "the current save schema advances exactly once")

  local before = deepCopy(input)
  local migrated = GameSave.migrateV21(input)
  Assert.equal(migrated.schema, "g4-game-save-v22", "the migrated record carries the new schema")
  Assert.deepEqual(input, before, "migration never mutates the source record")
  Assert.isNil(input.safari, "the source record gains no safari bucket")
  Assert.equal(migrated.saveId, input.saveId, "the save identity survives migration")
  Assert.equal(migrated.versionId, input.versionId, "the game identity survives migration")
  Assert.deepEqual(migrated.playerData, input.playerData, "profile, coins and options survive migration")
  Assert.deepEqual(migrated.mart, input.mart, "mart balances and mixer state survive migration")
  Assert.deepEqual(migrated.mons, input.mons, "the roster bucket survives migration")
  Assert.deepEqual(migrated.bag, input.bag, "the bag bucket survives migration")
  Assert.deepEqual(migrated.world, input.world, "world flags survive migration")

  local bucket = migrated.safari
  Assert.isTrue(type(bucket) == "table", "migration adds the safari bucket")
  Assert.equal(bucket.schema, "g4-safari-zone-v1", "the migrated bucket carries its schema")
  Assert.deepEqual(saveModule().validate(bucket), bucket, "the migrated bucket validates to itself")
  Assert.deepEqual(
    layoutTypes(newZone(bucket)),
    { 5, 9, 6, 7, 3, 8 },
    "trainer seed forty-two seeds the third source default layout"
  )
  Assert.notNil(GameSave.normalize(migrated), "the migrated record normalizes under the new schema")
end

-- Populated safari state captured from a restored zone validates back to
-- itself and restores identically: ages, unlock facts, objects and the
-- active selector all survive, detached from the captured copy.
function T.safari_state_round_trips_without_losing_other_state()
  Assert.isTrue(type(GameSave.migrateV21) == "function", "a v21-to-v22 migration step exists adding the safari bucket")
  local migrated = GameSave.migrateV21(v21Record())
  local bucket = migrated.safari
  bucket.unlockLevel = 3
  bucket.unlockTime = 1234
  bucket.sets[1].ages[0] = 44
  bucket.sets[1].ages[3] = 7
  bucket.sets[1].areas[3].objects[1] = { id = 12, x = 2, y = 0, z = 3 }

  local zone = newZone(bucket)
  local captured = zone:capture()
  Assert.deepEqual(saveModule().validate(captured), captured, "the captured bucket validates to itself")

  local restoredZone = newZone(saveModule().validate(captured))
  local restored = restoredZone:capture()
  Assert.equal(restored.unlockLevel, 3, "the unlock level survives the round trip")
  Assert.equal(restored.unlockTime, 1234, "the unlock snapshot survives the round trip")
  Assert.equal(restored.activeSet, 0, "the active selector survives the round trip")
  Assert.equal(restored.sets[1].ages[0], 44, "the plains age survives the round trip")
  Assert.equal(restored.sets[1].ages[3], 7, "the peak age survives the round trip")
  Assert.deepEqual(
    restored.sets[1].areas[3].objects,
    { { id = 12, x = 2, y = 0, z = 3 } },
    "the placed bench survives the round trip"
  )

  captured.sets[1].ages[0] = 1
  Assert.equal(restoredZone:capture().sets[1].ages[0], 44, "mutating a captured copy touches no live state")
end

---@return HgssMonService, table mon factory
local function fullService()
  local catalog = CatalogFixture.makeCatalog()
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0x5A17C001):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0x5A17C002, catalog)
  local species = { "CHIKORITA", "TOTODILE", "EEVEE", "PICHU", "SHEDINJA", "CHIKORITA" }
  for _, name in ipairs(species) do
    Assert.isTrue(
      service:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = name }))),
      "fixture mon joins the party"
    )
  end
  local filler = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE" }))
  local filling = {}
  for box = 0, service:boxCount() - 1 do
    for slot0 = 0, 29 do
      filling[#filling + 1] = { box = box, slot = slot0, mon = filler }
    end
  end
  local staged = assert(service:preparePcChanges({
    partyRevision = service:partyRevision(),
    boxRevision = service:boxRevision(),
  }, { boxUpdates = filling }))
  staged.publish()
  return service, factory
end

-- With party and every box full, the shared settlement refuses the safari
-- capture during preparation before publishing anything, and the domain
-- receipt for a full-storage catch closes through the storage script
-- without claiming a placement.
function T.storage_exhaustion_refuses_before_publication_and_closes_as_storage_out()
  local service, factory = fullService()
  local partyRevision = service:partyRevision()
  local boxRevision = service:boxRevision()
  local caught = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = 7 }))
  local ok, err = pcall(function()
    return HgssBattleCommitter.prepare({
      outcome = { id = "safari-storage-full", result = "capture", mode = "safari" },
      mode = "safari",
      partyOwner = service,
      partyUpdates = {},
      captures = { { captureId = "safari-storage-full", success = true, mon = caught } },
    })
  end)
  Assert.isFalse(ok, "a safari capture with nowhere to go refuses during preparation")
  Assert.isTrue(
    type(err) == "string" and err:find("box", 1, true) ~= nil,
    "the refusal names box capacity: " .. tostring(err)
  )
  Assert.equal(service:partyRevision(), partyRevision, "the refusal publishes no party change")
  Assert.equal(service:boxRevision(), boxRevision, "the refusal publishes no box change")

  local zone = newZone(saveModule().initial(0))
  local beginResult = zone:begin(0)
  local visitId = type(beginResult) == "table" and fieldOf(beginResult, { "visitId", "sessionId", "id" }) or beginResult
  Assert.isTrue(visitId ~= nil, "begin publishes a visit identity")
  local decision = zone:acceptBattleReceipt({
    outcomeId = "safari-storage-out",
    visitId = visitId,
    mode = "safari",
    placements = {
      { captureId = "safari-storage-out", retained = true, destination = "party", partySlot = 1, reason = "retained" },
    },
    safariBallsRemaining = 5,
    storageFull = true,
  })
  Assert.isTrue(type(decision) == "table", "the storage-full receipt publishes a continuation decision")
  local script = fieldOf(decision, { "script", "scriptId", "scriptKey", "terminationScript" })
  Assert.isTrue(type(script) == "string", "the storage-full decision names its closing script")
  Assert.equal((script:gsub("^std_", "")), "safari_storage_out", "a full storage closes through the storage-out script")
  Assert.equal(zone:safariBalls(), 5, "the storage-full receipt publishes its ball counter once")
end

-- The historical step into the predecessor schema keeps producing exactly
-- that schema with no safari bucket, so older saves keep their shape.
function T.the_historical_step_still_produces_the_predecessor_shape()
  local input = v21Record()
  Assert.equal(input.schema, "g4-game-save-v21", "the historical step lands on the predecessor schema")
  Assert.isNil(input.safari, "the historical output carries no safari bucket")
  Assert.notNil(GameSave.normalize(input), "the predecessor schema stays supported for old saves")
end

return { tests = T }
