-- GameSave version migration tests: each pure version step copies without
-- mutating its source, adds only its own newly owned state, and keeps every
-- other bucket intact. Direct current validation accepts only the current
-- schema and still rejects unknown schemas.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local GameSave = require("libs.hgss.src.save.GameSave")
local BagSave = require("libs.hgss.src.save.BagSave")

local FashionCaseState = require("libs.hgss.src.save.FashionCaseState")
local Mailbox = require("libs.hgss.src.save.Mailbox")
local MartSave = require("libs.hgss.src.save.MartSave")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")
local EncounterSave = require("libs.hgss.src.save.EncounterSave")
local PokedexSave = require("libs.hgss.src.save.PokedexSave")

local T = {}

local function legacyScriptsBucket()
  return {
    schema = "g4-script-save-v1",
    registryFingerprint = "legacy-registry",
    taskFingerprint = "legacy-tasks",
    capturedAtSimulationTick = 0,
    nextEnvironmentId = 0,
    nextInstanceId = 0,
    nextTaskId = 0,
    environments = {},
    instances = {},
    tasks = {},
  }
end

local function v3record(overrides)
  local value = {
    schema = "g4-game-save-v3",
    saveId = "save-00000001",
    versionId = "heartgold",
    playTimeSeconds = 0,
    mapId = 60,
    fieldX = 684,
    fieldZ = 393,
    worldY = 0,
    surfaceId = 0,
    terrainDependencyHash = "terrain-heartgold",
    facing = "south",
    playerData = {
      profile = { name = "GOLD", gender = 0, trainerId = 0, money = 3000 },
      options = { textFrame = 0, textSpeed = "mid" },
    },
    world = { flags = {}, variables = {}, objects = {}, rng = {} },
    scripts = legacyScriptsBucket(),
    auxiliaryUi = {},
    audio = {},
    mons = {
      schema = "g4-mons-save-v1",
      catalogFingerprint = "legacy-catalog",
      rng = { state = 7, calls = 0 },
      party = { max = 6, mons = {} },
    },
    bag = BagSave.empty(),
  }
  for key, replacement in pairs(overrides or {}) do
    rawset(value, key, replacement)
  end
  return value
end

local function v4record(overrides)
  local value = v3record(overrides)
  value.schema = "g4-game-save-v4"
  value.playerData.profile.badges = 0
  value.fieldTravel = { lastHealSpawn = "SPAWN_NEW_BARK" }
  value.encounters = EncounterSave.initial()
  value.pokedex = PokedexSave.initial()
  return value
end

local function currentRecord(overrides)
  local value = v4record(overrides)
  return GameSave.migrateV6(GameSave.migrateV5(GameSave.migrateV4(value)))
end

-- Master-era v5: v4 state plus the national Dex flag and mart state, with
-- no fashion-case state. Historical fixtures use this exact shape.
local function v5record(overrides)
  local value = v4record(overrides)
  value.schema = GameSave.LEGACY_V5_SCHEMA
  value.playerData.profile.nationalDex = false
  value.mart = MartSave.empty()
  return value
end

local function emptyV2Mart()
  local mart = MartSave.empty()
  mart.schema = "g4-mart-save-v2"
  mart.aprijuice = nil
  return mart
end

local function returnsCode(code, fn)
  local valid, err = fn()
  Assert.isNil(valid)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, code)
end

local function deepCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, child in pairs(value) do
    result[key] = deepCopy(child)
  end
  return result
end

-- The supported schema history, pinned independently of GameSave's own
-- registry: removing a registry entry must fail here rather than quietly
-- shrinking the coverage with it. Each step is the public migration named
-- for its predecessor schema.
local HISTORICAL_SCHEMAS = {
  "g4-game-save-v3",
  "g4-game-save-v4",
  "g4-game-save-v5",
  "g4-game-save-v6",
  "g4-game-save-v7",
  "g4-game-save-v8",
  "g4-game-save-v9",
  "g4-game-save-v10",
  "g4-game-save-v11",
  "g4-game-save-v12",
  "g4-game-save-v13",
  "g4-game-save-v14",
  "g4-game-save-v15",
  "g4-game-save-v16",
  "g4-game-save-v17",
  "g4-game-save-v18",
  "g4-game-save-v19",
  "g4-game-save-v20",
  "g4-game-save-v21",
  "g4-game-save-v22",
  "g4-game-save-v23",
  "g4-game-save-v24",
}
local MIGRATION_STEPS = {
  { name = "migrateV3", migrate = GameSave.migrateV3 },
  { name = "migrateV4", migrate = GameSave.migrateV4 },
  { name = "migrateV5", migrate = GameSave.migrateV5 },
  { name = "migrateV6", migrate = GameSave.migrateV6 },
  { name = "migrateV7", migrate = GameSave.migrateV7 },
  { name = "migrateV8", migrate = GameSave.migrateV8 },
  { name = "migrateV9", migrate = GameSave.migrateV9 },
  { name = "migrateV10", migrate = GameSave.migrateV10 },
  { name = "migrateV11", migrate = GameSave.migrateV11 },
  { name = "migrateV12", migrate = GameSave.migrateV12 },
  { name = "migrateV13", migrate = GameSave.migrateV13 },
  { name = "migrateV14", migrate = GameSave.migrateV14 },
  { name = "migrateV15", migrate = GameSave.migrateV15 },
  { name = "migrateV16", migrate = GameSave.migrateV16 },
  { name = "migrateV17", migrate = GameSave.migrateV17 },
  { name = "migrateV18", migrate = GameSave.migrateV18 },
  { name = "migrateV19", migrate = GameSave.migrateV19 },
  { name = "migrateV20", migrate = GameSave.migrateV20 },
  { name = "migrateV21", migrate = GameSave.migrateV21 },
  { name = "migrateV22", migrate = GameSave.migrateV22 },
  { name = "migrateV23", migrate = GameSave.migrateV23 },
  { name = "migrateV24", migrate = GameSave.migrateV24 },
}

-- One representative valid record per supported schema, built by walking
-- the chain from a v3 fixture so each entry keeps the shape its own
-- release wrote.
local function historicalFixtures()
  Assert.equal(GameSave.SCHEMA, "g4-game-save-v25", "the pinned current schema")
  Assert.equal(#MIGRATION_STEPS, #HISTORICAL_SCHEMAS, "one migration step per historical schema")
  local fixtures = { v3record() }
  for _, step in ipairs(MIGRATION_STEPS) do
    fixtures[#fixtures + 1] = step.migrate(fixtures[#fixtures])
    local schema = HISTORICAL_SCHEMAS[#fixtures - 1]
    if schema ~= nil then
      Assert.equal(fixtures[#fixtures - 1].schema, schema, step.name .. " starts from its predecessor")
    end
  end
  Assert.equal(fixtures[#fixtures].schema, GameSave.SCHEMA, "the fixture chain reaches the current schema")
  return fixtures
end

local function supportedSchemas()
  local schemas = {}
  for _, schema in ipairs(HISTORICAL_SCHEMAS) do
    schemas[#schemas + 1] = schema
  end
  schemas[#schemas + 1] = GameSave.SCHEMA
  return schemas
end

function T.migration_copies_without_mutating_and_initializes_new_state()
  local input = v3record()
  local migrated = GameSave.migrateV3(input)
  Assert.equal(migrated.schema, "g4-game-save-v4")
  Assert.equal(migrated.playerData.profile.badges, 0)
  Assert.deepEqual(migrated.fieldTravel, { lastHealSpawn = "SPAWN_NEW_BARK" })
  Assert.equal(migrated.mapId, 60)
  Assert.equal(migrated.saveId, "save-00000001")
  -- The input is untouched: same schema, no badges, no travel record.
  Assert.equal(input.schema, "g4-game-save-v3")
  Assert.isNil(input.playerData.profile.badges)
  Assert.isNil(input.fieldTravel)
end

function T.migration_preserves_party_bag_leaves_world_and_rng()
  local input = v3record({
    world = { flags = { [10] = true }, variables = {}, objects = {}, rng = { seed = 7 } },
    mons = { fingerprint = "mon-fp" },
  })
  local migrated = GameSave.migrateV3(input)
  Assert.deepEqual(migrated.world, input.world)
  Assert.deepEqual(migrated.mons, input.mons)
  Assert.deepEqual(migrated.bag, input.bag)
end

function T.current_envelope_normalizes_while_old_schemas_migrate_first()
  local current = GameSave.migrateV6(GameSave.migrateV5(v5record()))
  Assert.notNil(GameSave.normalize(current))
  -- Nested buckets travel to their owning domains untouched: a missing
  -- travel record still normalizes, and field restore reports the failure
  -- when it actually needs the state.
  local withoutTravel = currentRecord()
  withoutTravel.fieldTravel = nil
  Assert.notNil(GameSave.normalize(withoutTravel))
  -- Historical records never normalize directly as current: they advance
  -- only through the migration boundary.
  returnsCode("GAME_SAVE_SCHEMA_UNSUPPORTED", function()
    local value = v3record()
    value.schema = "g4-game-save-v2"
    return GameSave.normalize(value)
  end)
  local migratedV3 = assert(GameSave.normalize(v3record()))
  Assert.equal(migratedV3.schema, GameSave.SCHEMA)
  local migratedV5 = assert(GameSave.normalize(v5record()))
  Assert.equal(migratedV5.schema, GameSave.SCHEMA)
end

function T.current_envelope_keeps_legacy_mart_until_its_owner_upgrades_it()
  local input = currentRecord()
  local legacyMart = MartSave.empty()
  legacyMart.schema = "g4-mart-save-v1"
  legacyMart.apricornDayOrdinal = nil
  legacyMart.apricornHarvestedMask = nil
  legacyMart.apricorns.RED_APRICORN = 3
  legacyMart.dailyPurchasedMask = 0x20
  legacyMart.sealCase.loose.SEAL_A = 1
  input.mart = legacyMart

  local normalized = assert(GameSave.normalize(input))
  Assert.equal(normalized.schema, GameSave.SCHEMA, "the top-level save remains at its current version")
  Assert.equal(normalized.mart.schema, "g4-mart-save-v3", "the v20 step carries the legacy mart to the current shape")
  Assert.deepEqual(normalized.mart.aprijuice, {
    queue = {},
    flavors = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
    mildness = 0,
    servings = 0,
    mixState = 0,
    mixProgress = 0,
    ageRemainder = 0,
  }, "the migrated mart starts with an empty mixer record")
  Assert.equal(normalized.mart.apricorns.RED_APRICORN, 3, "legacy stock survives the envelope migration")
  Assert.equal(normalized.mart.dailyPurchasedMask, 0x20, "legacy purchase state survives")
  Assert.equal(normalized.mart.sealCase.loose.SEAL_A, 1, "legacy seals survive")

  local upgraded = assert(MartSave.migrateV1(legacyMart, {
    cards = {},
    apricorns = { RED_APRICORN = true },
    seals = { SEAL_A = true },
  }))
  Assert.equal(upgraded.schema, "g4-mart-save-v2")
  Assert.equal(upgraded.apricorns.RED_APRICORN, 3)
  Assert.equal(upgraded.dailyPurchasedMask, 0x20)
  Assert.equal(upgraded.sealCase.loose.SEAL_A, 1)
  Assert.equal(upgraded.apricornHarvestedMask, 0)
  Assert.isNil(upgraded.kurtOrder)
  Assert.equal(normalized.schema, GameSave.SCHEMA)
  Assert.equal(input.mart.schema, "g4-mart-save-v1", "the loaded envelope is never mutated")
end

function T.v4_migration_adds_only_national_dex_and_mart_state()
  local source = v4record()
  source.schema = "g4-game-save-v4"
  source.scripts = {
    registryFingerprint = "pre-update-registry",
    taskFingerprint = "pre-update-tasks",

    nextTaskId = 7,
    environments = {},
    instances = {},
    tasks = {},
  }
  local sourceScripts = {}
  for key, value in pairs(source.scripts) do
    sourceScripts[key] = value
  end
  local migrated = GameSave.migrateV4(source)
  Assert.equal(migrated.schema, "g4-game-save-v5")
  Assert.equal(migrated.playerData.profile.nationalDex, false)
  local expectedMart = MartSave.empty()
  expectedMart.schema = "g4-mart-save-v2"
  expectedMart.aprijuice = nil
  Assert.deepEqual(migrated.mart, expectedMart)
  Assert.isNil(migrated.fashionCase, "the master advancement carries no fashion-case state")
  Assert.isNil(source.fashionCase)
  Assert.isNil(source.mart)
  Assert.isNil(source.playerData.profile.nationalDex)
  Assert.equal(source.schema, "g4-game-save-v4")
  Assert.deepEqual(migrated.world, source.world)
  Assert.deepEqual(migrated.bag, source.bag)
  Assert.deepEqual(migrated.scripts, sourceScripts)
  Assert.equal(source.scripts.registryFingerprint, "pre-update-registry")
  Assert.equal(source.scripts.taskFingerprint, "pre-update-tasks")
  Assert.equal(source.schema, "g4-game-save-v4")
end

function T.v4_migration_rejects_a_bucket_that_did_not_exist_in_v4()
  local source = v4record()
  source.schema = "g4-game-save-v4"
  source.fashionCase = { unexpected = true }
  local err = Assert.throws(function()
    GameSave.migrateV4(source)
  end)
  Assert.isTrue(Errors.is(err))
  Assert.equal(source.schema, "g4-game-save-v4")
end

function T.migrated_records_carry_their_travel_state_to_the_owning_domain()
  local migrated = GameSave.migrateV6(GameSave.migrateV5(GameSave.migrateV4(GameSave.migrateV3(v3record()))))
  local normalized = assert(GameSave.normalize(migrated))
  Assert.deepEqual(normalized.fieldTravel, { lastHealSpawn = "SPAWN_NEW_BARK" })
end

function T.v4_migration_adds_only_the_declared_state_and_does_not_mutate_input()
  local input = v4record({
    world = { flags = { [10] = true }, variables = {}, objects = {}, rng = { seed = 17 } },
    mons = { fingerprint = "mon-fp", members = { "preserved" } },
  })
  input.bag.pockets.medicine[1] = { item = "POTION", quantity = 4 }
  input.bag.registered = { "BICYCLE" }
  local beforeWorld, beforeMons, beforeBag = input.world, input.mons, input.bag

  local migrated = GameSave.migrateV4(input)
  Assert.equal(migrated.schema, "g4-game-save-v5")
  Assert.equal(migrated.playerData.profile.nationalDex, false)
  Assert.deepEqual(migrated.mart, emptyV2Mart())
  Assert.deepEqual(migrated.world, beforeWorld)
  Assert.deepEqual(migrated.mons, beforeMons)
  Assert.deepEqual(migrated.bag, beforeBag)
  Assert.equal(input.schema, "g4-game-save-v4")
  Assert.isNil(input.playerData.profile.nationalDex)
  Assert.isNil(input.mart)
end

function T.v3_migrates_through_v4_v5_and_both_v6_layout_steps()
  local first = GameSave.migrateV3(v3record())
  Assert.equal(first.schema, "g4-game-save-v4", "v3 migration remains an explicit intermediate step")
  local v5 = GameSave.migrateV4(first)
  Assert.equal(v5.schema, GameSave.LEGACY_V5_SCHEMA)
  local v6 = GameSave.migrateV5(v5)
  Assert.equal(v6.schema, GameSave.LEGACY_V6_SCHEMA)
  local v7 = GameSave.migrateV6(v6)
  Assert.equal(v7.schema, GameSave.LEGACY_V7_SCHEMA, "v6 reconciliation remains an explicit intermediate step")
  local v8 = GameSave.migrateV7(v7)
  Assert.equal(v8.schema, GameSave.LEGACY_V8_SCHEMA, "v7 layout cleanup remains an explicit intermediate step")
  local current = GameSave.migrateV8(v8)
  Assert.equal(current.schema, GameSave.LEGACY_V9_SCHEMA)
  Assert.equal(current.playerData.profile.nationalDex, false)
  Assert.equal(current.playerData.profile.runningShoes, false)
  Assert.equal(current.playerData.profile.runningShoesLock, false)
  Assert.deepEqual(current.mart, emptyV2Mart())
  Assert.notNil(current.pokegear, "the companion bucket arrives through the v8 step")
end

function T.malformed_nested_economy_is_not_repaired_by_normalization()
  local malformed = GameSave.migrateV6(GameSave.migrateV5(v5record()))
  malformed.mart.dailyPurchasedMask = 4096
  -- The envelope boundary trusts nested state: the tampered record
  -- normalizes untouched, and the mart owner still rejects it locally.
  local normalized = assert(GameSave.normalize(malformed))
  Assert.equal(normalized.schema, GameSave.SCHEMA)
  Assert.equal(normalized.mart.dailyPurchasedMask, 4096)
  local canonical, err = MartSave.validate(malformed.mart, { cards = {}, apricorns = {}, seals = {} })
  Assert.isNil(canonical)
  Assert.isTrue(Errors.is(err))
  Assert.equal(malformed.mart.dailyPurchasedMask, 4096)
end

function T.future_schemas_reject_while_known_envelopes_stay_listable()
  -- The future schema derives from the current one so the rejection pin
  -- survives normal version bumps instead of becoming the next current.
  local futureSchema = GameSave.SCHEMA .. "-future"
  returnsCode("GAME_SAVE_SCHEMA_UNSUPPORTED", function()
    local value = currentRecord()
    value.schema = futureSchema
    return GameSave.normalize(value)
  end)
  local envelope, envelopeErr = GameSave.metadata({
    schema = futureSchema,
    saveId = "save-00000001",
    versionId = "heartgold",
    playTimeSeconds = 0,
    playerData = { profile = { name = "GOLD" } },
  })
  Assert.isNil(envelope)
  Assert.isTrue(Errors.is(envelopeErr))
  Assert.equal(envelopeErr.code, "GAME_SAVE_SCHEMA_UNSUPPORTED")
  local historicalV6 = assert(GameSave.metadata({
    schema = GameSave.LEGACY_V6_SCHEMA,
    saveId = "save-00000002",
    versionId = "heartgold",
    playTimeSeconds = 0,
    playerData = { profile = { name = "GOLD" } },
  }))
  Assert.equal(historicalV6.versionId, "heartgold")
  local historical = assert(GameSave.metadata({
    schema = "g4-game-save-v5",
    saveId = "save-00000001",
    versionId = "heartgold",
    playTimeSeconds = 0,
    playerData = { profile = { name = "GOLD" } },
  }))
  Assert.equal(historical.versionId, "heartgold")
end

function T.master_records_advance_with_fashion_case_and_current_mons_state()
  Assert.isTrue(type(GameSave.migrateV5) == "function", "master records advance through a dedicated migration step")
  local source = v5record({ world = { flags = { [10] = true }, variables = {}, objects = {}, rng = { seed = 7 } } })
  local migrated = GameSave.migrateV5(source)
  Assert.notNil(migrated)
  Assert.equal(migrated.schema, "g4-game-save-v6")
  Assert.deepEqual(migrated.fashionCase, FashionCaseState.empty())
  Assert.equal(migrated.playerData.profile.nationalDex, false)
  Assert.deepEqual(migrated.mart, MartSave.empty())
  Assert.deepEqual(migrated.world, source.world)
  Assert.equal(migrated.mons.schema, "g4-mons-save-v3")
  Assert.deepEqual(migrated.bag, source.bag)
  -- The source stays a master record: same schema, no fashion-case state.
  Assert.equal(source.schema, "g4-game-save-v5")
  Assert.isNil(source.fashionCase)
  -- A record already carrying fashion-case state is not a legitimate
  -- master input: migration rejects it instead of blessing it as current.
  local inconsistent = v5record()
  inconsistent.fashionCase = FashionCaseState.empty()
  local err = Assert.throws(function()
    GameSave.migrateV5(inconsistent)
  end)

  Assert.isTrue(Errors.is(err))
  Assert.notNil(inconsistent.fashionCase, "rejection leaves the inconsistent source untouched")
end

function T.migrate_v6_reconciles_the_two_published_bucket_groups()
  Assert.isTrue(type(GameSave.migrateV6) == "function", "v6 has an explicit reconciliation step")
  local master = GameSave.migrateV5(v5record())
  master.schema = "g4-game-save-v6"
  master.mailbox = nil
  master.photoAlbum = nil
  master.fashionCase.counts[1] = 1
  local masterFashionCase = GameSave.migrateV6(master)
  Assert.equal(masterFashionCase.schema, GameSave.LEGACY_V7_SCHEMA)
  Assert.deepEqual(masterFashionCase.fashionCase, master.fashionCase)
  Assert.deepEqual(masterFashionCase.mailbox, Mailbox.new():capture())
  Assert.deepEqual(masterFashionCase.photoAlbum, PhotoAlbum.new():capture())
  Assert.equal(master.schema, "g4-game-save-v6")
  Assert.isNil(master.mailbox)
  Assert.equal(master.fashionCase.counts[1], 1)

  local pc = GameSave.migrateV6(GameSave.migrateV5(v5record()))
  pc.schema = "g4-game-save-v6"
  pc.fashionCase = nil
  local pcMailbox, pcPhotoAlbum = pc.mailbox, pc.photoAlbum
  local pcFeatures = GameSave.migrateV6(pc)
  Assert.equal(pcFeatures.schema, GameSave.LEGACY_V7_SCHEMA)
  Assert.deepEqual(pcFeatures.mailbox, pcMailbox)
  Assert.deepEqual(pcFeatures.photoAlbum, pcPhotoAlbum)
  Assert.deepEqual(pcFeatures.fashionCase, FashionCaseState.empty())
  Assert.equal(pc.schema, "g4-game-save-v6")
  Assert.isNil(pc.fashionCase)
  Assert.deepEqual(pc.mailbox, pcMailbox)
  Assert.deepEqual(pc.photoAlbum, pcPhotoAlbum)
end

function T.unrelated_extension_metadata_survives_legacy_migration_steps()
  local legacy = GameSave.migrateV5(v5record())
  legacy.modState = { marker = "kept" }
  local reconciled = GameSave.migrateV6(legacy)
  Assert.equal(reconciled.schema, GameSave.LEGACY_V7_SCHEMA)
  Assert.deepEqual(reconciled.modState, { marker = "kept" })
  Assert.deepEqual(reconciled.fashionCase, FashionCaseState.empty())

  local predecessor = GameSave.migrateV6(GameSave.migrateV5(v5record()))
  predecessor.modState = { marker = "kept" }
  local migrated = GameSave.migrateV7(predecessor)
  Assert.equal(migrated.schema, GameSave.LEGACY_V8_SCHEMA)
  Assert.deepEqual(migrated.modState, { marker = "kept" })
  local latest = GameSave.migrateV8(migrated)
  Assert.equal(latest.schema, GameSave.LEGACY_V9_SCHEMA)
  Assert.deepEqual(latest.modState, { marker = "kept" }, "the v8 step preserves unrelated top-level state")
  Assert.notNil(latest.pokegear, "the v8 step adds the companion bucket")
  -- The same legacy payload normalizes end-to-end with its extension intact.
  local normalized = assert(GameSave.normalize(predecessor))
  Assert.equal(normalized.schema, GameSave.SCHEMA)
  Assert.deepEqual(normalized.modState, { marker = "kept" })
end

function T.migrate_v6_rejects_incomplete_and_mixed_bucket_groups()
  local malformed = GameSave.migrateV6(GameSave.migrateV5(v5record()))
  malformed.schema = "g4-game-save-v6"
  local cases = {
    function(_) end,
    function(value)
      value.photoAlbum = nil
    end,
    function(value)
      value.mailbox = nil
    end,
    function(value)
      value.fashionCase = nil
      value.mailbox = nil
      value.photoAlbum = nil
    end,
  }
  for _, damage in ipairs(cases) do
    local candidate = {}
    for key, value in pairs(malformed) do
      candidate[key] = value
    end
    damage(candidate)
    local err = Assert.throws(function()
      GameSave.migrateV6(candidate)
    end)
    Assert.isTrue(Errors.is(err))
    Assert.equal(candidate.schema, "g4-game-save-v6")
  end
  local extended = GameSave.migrateV5(v5record())
  extended.unrecognized = true
  local reconciled = GameSave.migrateV6(extended)
  Assert.equal(reconciled.schema, GameSave.LEGACY_V7_SCHEMA)
  Assert.isTrue(reconciled.unrecognized, "unrelated top-level state survives migration")
end

function T.migrate_v7_advances_nested_buckets_and_drops_fingerprints_without_a_quiescence_gate()
  local S = require("gen4.script")
  local Registry = require("libs.script.src.Registry")
  local Composition = require("libs.script.src.Composition")
  local TaskRegistry = require("libs.script.src.TaskRegistry")
  local Scheduler = require("libs.script.src.Scheduler")
  local ScriptSave = require("libs.script.src.ScriptSave")
  local WaitTicksTask = require("libs.script.src.tasks.WaitTicksTask")
  local FakeServices = require("tests.support.script.FakeServices")
  local services = FakeServices.new()
  local registry = Registry.new()
  local composition = Composition.new(registry)
  local taskRegistry = TaskRegistry.new()
  taskRegistry:register("wait_ticks", 1, WaitTicksTask)
  local scheduler = Scheduler.new({
    semantics = require("libs.hgss.src.script.RuntimeValues"),
    services = services,
    taskRegistry = taskRegistry,
    resolveComposition = function(id)
      return composition:effective(id)
    end,
  })
  local resource = S.script({
    api = 1,
    id = "test.migrate_live",
    steps = {
      S.waitTicks({ ticks = 5 }),
      S.setVar({ variable = "VAR_MIGRATED", value = 1 }),
      S.stop(),
    },
  })
  registry:installBase(resource.id, resource, "generated")
  scheduler:createForeground(assert(composition:effective(resource.id)), nil, 100)
  scheduler:step(100, nil)
  local live = ScriptSave.capture(scheduler, 100)
  Assert.isTrue(#live.tasks >= 1, "the v7 fixture carries a live continuation")
  local predecessor = {}
  for key, value in pairs(live) do
    predecessor[key] = value
  end
  predecessor.schema = "g4-script-save-v1"
  predecessor.registryFingerprint = "stale-registry"
  predecessor.taskFingerprint = "stale-tasks"

  local Lcrng = require("libs.mons.src.gen4.Lcrng")
  local Party = require("libs.mons.src.Party")
  local Boxes = require("libs.mons.src.Boxes")
  local v7 = v5record({
    world = { flags = { [10] = true }, variables = {}, objects = {}, rng = { seed = 7 } },
  })
  v7.schema = GameSave.LEGACY_V7_SCHEMA
  v7.fashionCase = FashionCaseState.empty()
  v7.mailbox = Mailbox.new():capture()
  v7.photoAlbum = PhotoAlbum.new():capture()
  local v2Party = Party.new():capture()
  v2Party.aprijuiceBySlot = nil
  v7.mons = {
    schema = "g4-mons-save-v2",
    catalogFingerprint = "stale-catalog",
    rng = Lcrng.new(0x22222222):capture(),
    party = v2Party,
    boxes = Boxes.new():capture(),
  }
  v7.scripts = predecessor

  local migrated = GameSave.migrateV7(v7)
  Assert.equal(migrated.schema, GameSave.LEGACY_V8_SCHEMA)
  Assert.equal(migrated.mons.schema, "g4-mons-save-v3")
  Assert.isNil(migrated.mons.catalogFingerprint)
  Assert.equal(migrated.scripts.schema, "g4-script-save-v2")
  Assert.isNil(migrated.scripts.registryFingerprint)
  Assert.isNil(migrated.scripts.taskFingerprint)
  Assert.deepEqual(migrated.scripts.tasks, live.tasks, "the live continuation tasks survive migration exactly")
  Assert.deepEqual(migrated.scripts.instances, live.instances)
  Assert.deepEqual(migrated.world, v7.world, "unrelated top-level state is preserved")
  Assert.deepEqual(migrated.bag, v7.bag)
  Assert.equal(v7.schema, GameSave.LEGACY_V7_SCHEMA, "migration leaves its input untouched")

  -- The normalization boundary performs the same migration automatically,
  -- and the migrated continuation restores concretely without any
  -- quiescent rebinding step.
  local normalized = assert(GameSave.normalize(v7))
  Assert.equal(normalized.schema, GameSave.SCHEMA)
  local resumed = Scheduler.new({
    semantics = require("libs.hgss.src.script.RuntimeValues"),
    services = services,
    taskRegistry = taskRegistry,
    resolveComposition = function(id)
      return composition:effective(id)
    end,
  })
  ScriptSave.restore(normalized.scripts, resumed, 0)
  for tick = 1, 8 do
    resumed:step(tick, nil)
  end
  Assert.equal(services.world:getVar("VAR_MIGRATED"), 1, "the migrated continuation runs to completion")
end

-- v8 profiles predate the running-shoes flag: the step initializes it to
-- false (no key item is invented), copies without mutating its input, and
-- normalization applies it automatically.
function T.v8_migrates_to_v9_with_running_shoes_unset()
  local v8 = GameSave.migrateV7(GameSave.migrateV6(GameSave.migrateV5(v5record())))
  Assert.equal(v8.schema, GameSave.LEGACY_V8_SCHEMA)
  Assert.isNil(v8.playerData.profile.runningShoes)
  local migrated = GameSave.migrateV8(v8)
  Assert.equal(migrated.schema, GameSave.LEGACY_V9_SCHEMA)
  Assert.equal(migrated.playerData.profile.runningShoes, false)
  Assert.equal(migrated.playerData.profile.runningShoesLock, false)
  Assert.deepEqual(migrated.world, v8.world, "unrelated top-level state is preserved")
  Assert.isNil(v8.playerData.profile.runningShoes, "migration leaves its input untouched")
  Assert.equal(v8.schema, GameSave.LEGACY_V8_SCHEMA)
  local normalized = assert(GameSave.normalize(v8))
  Assert.equal(normalized.schema, GameSave.SCHEMA)
  Assert.equal(normalized.playerData.profile.runningShoes, false)
end

function T.version_advancement_keeps_each_historical_meaning()
  local v4 = GameSave.migrateV3(v3record())
  Assert.equal(v4.schema, "g4-game-save-v4")
  local v5 = GameSave.migrateV4(v4)
  Assert.equal(v5.schema, "g4-game-save-v5")
  Assert.equal(v5.playerData.profile.nationalDex, false)
  Assert.deepEqual(v5.mart, emptyV2Mart())
  Assert.isNil(v5.fashionCase, "the master advancement carries no fashion-case state")
  Assert.equal(v4.schema, "g4-game-save-v4")
  Assert.isNil(v4.playerData.profile.nationalDex)
  Assert.isNil(v4.mart)
end

-- The v8 step carries every existing bucket untouched and adds only the
-- companion bucket: empty contact history, the base card, deterministic
-- identity seeds, and the radio bit solely under acquisition evidence.
local function v8record(overrides)
  local value = {
    schema = GameSave.LEGACY_V8_SCHEMA,
    saveId = "save-00000009",
    versionId = "heartgold",
    playTimeSeconds = 42,
    -- A real v8 profile carries the retail badge mask forward from v4;
    -- the v10 step converts it to the open set.
    playerData = { profile = { name = "GOLD", trainerId = 0, badges = 0 } },
    world = { flags = {}, variables = {} },
    party = { members = {} },
    bag = { items = {} },
    box = { boxes = {} },
    encounters = EncounterSave.initial(),
    mons = {
      schema = "g4-mons-save-v3",
      rng = { state = 7, calls = 0 },
      party = { max = 6, mons = {} },
      boxes = {},
    },
    mart = (function()
      local mart = MartSave.empty()
      mart.schema = "g4-mart-save-v2"
      mart.aprijuice = nil
      return mart
    end)(),
  }
  for key, replacement in pairs(overrides or {}) do
    rawset(value, key, replacement)
  end
  return value
end

local function companionRefs()
  return {
    catalog = {
      contacts = { { key = "custom.elm" } },
      locations = { { key = "custom.new-bark" } },
    },
  }
end

-- The v9 step only adds the rival name the profile now carries: every other
-- field and bucket passes through untouched, and the source is not mutated.
function T.v9_migration_adds_only_the_default_rival_name()
  local PlayerData = require("libs.hgss.src.save.PlayerData")
  local source = v8record({ schema = GameSave.LEGACY_V9_SCHEMA })
  source.playerData.profile.runningShoes = true
  source.playerData.profile.runningShoesLock = false
  local migrated = GameSave.migrateV9(source)
  Assert.equal(migrated.schema, GameSave.LEGACY_V10_SCHEMA, "the v9 step advances the envelope")
  Assert.equal(source.schema, GameSave.LEGACY_V9_SCHEMA, "migration leaves its input untouched")
  Assert.isNil(source.playerData.profile.rivalName, "migration never mutates its source record")
  Assert.equal(migrated.playerData.profile.rivalName, PlayerData.DEFAULT_RIVAL_NAME)
  Assert.equal(migrated.playerData.profile.name, "GOLD")
  Assert.equal(migrated.playerData.profile.runningShoes, true)
  Assert.deepEqual(migrated.world, source.world, "migration preserves world state exactly")
  Assert.deepEqual(migrated.party, source.party, "migration preserves the party exactly")
  local normalized = assert(GameSave.normalize(v8record()))
  Assert.equal(normalized.schema, GameSave.SCHEMA, "normalization chains v8 through the rival-name step")
  Assert.equal(normalized.playerData.profile.rivalName, PlayerData.DEFAULT_RIVAL_NAME)
  local _, err = GameSave.normalize(v8record({ schema = GameSave.LEGACY_V9_SCHEMA, playerData = {} }))
  Assert.equal(err and err.code, "GAME_SAVE_BUCKET_INVALID", "a v9 save without a profile is not repaired")
end

-- The v10 step converts the retail mask to the open badge set: every set
-- bit becomes its canonical retail key in native order, every other field
-- and bucket passes through untouched, and the source is not mutated.
local function v10record(overrides)
  local value = v8record(overrides)
  value.schema = GameSave.LEGACY_V10_SCHEMA
  value.playerData = {
    profile = {
      name = "GOLD",
      gender = 0,
      trainerId = 1,
      money = 3000,
      badges = 0,
      nationalDex = false,
      runningShoes = false,
      runningShoesLock = false,
      rivalName = "Silver",
    },
    options = { textFrame = 0, textSpeed = "mid", battleStyle = "shift" },
  }
  for key, replacement in pairs(overrides or {}) do
    rawset(value, key, replacement)
  end
  return value
end

function T.v10_migration_converts_the_mask_to_retail_keys()
  local source = v10record()
  -- Bits 0 (zephyr), 3 (fog), and 15 (earth), in native order.
  source.playerData.profile.badges = 2 ^ 0 + 2 ^ 3 + 2 ^ 15
  local migrated = GameSave.migrateV10(source)
  Assert.equal(migrated.schema, GameSave.LEGACY_V11_SCHEMA, "the v10 step advances the envelope")
  Assert.equal(source.schema, GameSave.LEGACY_V10_SCHEMA, "migration leaves its input untouched")
  Assert.equal(source.playerData.profile.badges, 2 ^ 0 + 2 ^ 3 + 2 ^ 15, "migration never mutates its source mask")
  Assert.deepEqual(
    migrated.playerData.profile.badges,
    { zephyr = true, fog = true, earth = true },
    "every set bit becomes its canonical retail key"
  )
  Assert.equal(migrated.playerData.profile.name, "GOLD")
  Assert.deepEqual(migrated.world, source.world, "migration preserves world state exactly")
  local empty = GameSave.migrateV10(v10record())
  Assert.deepEqual(empty.playerData.profile.badges, {}, "a badge-less mask migrates to the empty set")
  local full = v10record()
  full.playerData.profile.badges = 0xFFFF
  local migratedFull = GameSave.migrateV10(full)
  local count = 0
  for _ in pairs(migratedFull.playerData.profile.badges) do
    count = count + 1
  end
  Assert.equal(count, 16, "a full mask migrates to all sixteen retail keys")
  local normalized = assert(GameSave.normalize(v10record()))
  Assert.equal(normalized.schema, GameSave.SCHEMA, "normalization chains v10 through the badge-set step")
  Assert.deepEqual(normalized.playerData.profile.badges, {}, "normalization converts the v10 mask")
end

-- The v11 step adds only the SysInfo mystery-gift bucket: v11 records
-- predate the durable flag, so they initialize it inactive while every
-- other field and bucket passes through untouched.
function T.v11_migration_adds_only_the_sys_info_bucket()
  local SysInfoState = require("libs.hgss.src.save.SysInfoState")
  local source = GameSave.migrateV10(v10record())
  Assert.equal(source.schema, GameSave.LEGACY_V11_SCHEMA)
  Assert.isNil(source.sysInfo, "v11 records carry no sysInfo state")
  local migrated = GameSave.migrateV11(source)
  Assert.equal(migrated.schema, GameSave.LEGACY_V12_SCHEMA, "the v11 step advances the envelope")
  Assert.equal(source.schema, GameSave.LEGACY_V11_SCHEMA, "migration leaves its input untouched")
  Assert.isNil(source.sysInfo, "migration never mutates its source record")
  Assert.deepEqual(migrated.sysInfo, SysInfoState.empty(), "v11 saves initialize the flag inactive")
  Assert.deepEqual(migrated.world, source.world, "migration preserves world state exactly")
  Assert.deepEqual(
    migrated.playerData.profile.badges,
    source.playerData.profile.badges,
    "migration preserves the converted badge set"
  )
  local normalized = assert(GameSave.normalize(v10record()))
  Assert.equal(normalized.schema, GameSave.SCHEMA, "normalization chains v10 through the sysInfo step")
  Assert.deepEqual(normalized.sysInfo, SysInfoState.empty(), "normalization installs the sysInfo bucket")
end

-- The v12 step adds only the field-poison step counter: v12 records predate
-- the overworld poison cadence, so they initialize it on phase zero while
-- every other field and bucket passes through untouched. Pre-poison saves
-- resume without shifting the damage cadence.
function T.v12_migration_adds_only_the_poison_counter()
  local FieldPoisonSave = require("libs.hgss.src.save.FieldPoisonSave")
  local source = GameSave.migrateV11(GameSave.migrateV10(v10record()))
  Assert.equal(source.schema, GameSave.LEGACY_V12_SCHEMA)
  Assert.isNil(source.fieldPoison, "v12 records carry no poison counter")
  local migrated = GameSave.migrateV12(source)
  Assert.equal(migrated.schema, GameSave.LEGACY_V13_SCHEMA, "the v12 step advances the envelope")
  Assert.equal(source.schema, GameSave.LEGACY_V12_SCHEMA, "migration leaves its input untouched")
  Assert.isNil(source.fieldPoison, "migration never mutates its source record")
  Assert.deepEqual(migrated.fieldPoison, FieldPoisonSave.initial(), "v12 saves initialize the counter on phase zero")
  Assert.deepEqual(migrated.sysInfo, source.sysInfo, "migration preserves the sysInfo bucket")
  Assert.deepEqual(migrated.world, source.world, "migration preserves world state exactly")
  Assert.deepEqual(
    migrated.playerData.profile.badges,
    source.playerData.profile.badges,
    "migration preserves the converted badge set"
  )
  local normalized = assert(GameSave.normalize(source))
  Assert.equal(normalized.schema, GameSave.SCHEMA, "normalization chains v12 through the poison step")
  Assert.deepEqual(normalized.fieldPoison, FieldPoisonSave.initial(), "normalization installs the poison bucket")
end

function T.v10_migration_rejects_malformed_profiles_and_masks()
  for _, mask in ipairs({ -1, 0x10000, 1.5, "3", true, nil }) do
    local source = v10record()
    source.playerData.profile.badges = mask
    local _, err = pcall(GameSave.migrateV10, source)
    Assert.isTrue(Errors.is(err), "mask " .. tostring(mask) .. " is not repaired")
    Assert.equal(err.code, "GAME_SAVE_BUCKET_INVALID")
  end
  local _, err = pcall(GameSave.migrateV10, v10record({ playerData = {} }))
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "GAME_SAVE_BUCKET_INVALID", "a v10 save without a profile is not repaired")
end

function T.v8_migration_adds_only_the_companion_bucket()
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local source = v8record()
  local migrated = GameSave.migrateV8(source)
  Assert.equal(migrated.schema, GameSave.LEGACY_V9_SCHEMA, "the v8 step advances the envelope")
  Assert.equal(source.schema, GameSave.LEGACY_V8_SCHEMA, "migration leaves its input untouched")
  Assert.isNil(source.pokegear, "migration never mutates its source record")
  local expectedProfile = { runningShoes = false, runningShoesLock = false }
  for key, value in pairs(source.playerData.profile) do
    expectedProfile[key] = value
  end
  local expectedPlayerData = { profile = expectedProfile }
  for key, value in pairs(source.playerData) do
    expectedPlayerData[key] = expectedPlayerData[key] or value
  end
  Assert.deepEqual(
    migrated.playerData,
    expectedPlayerData,
    "migration preserves the player bucket and adds the running shoe defaults"
  )
  Assert.deepEqual(migrated.world, source.world, "migration preserves world flags and variables exactly")
  Assert.deepEqual(migrated.party, source.party, "migration preserves the party exactly")
  Assert.deepEqual(migrated.bag, source.bag, "migration preserves the bag exactly")
  Assert.deepEqual(migrated.box, source.box, "migration preserves stored monsters exactly")
  Assert.deepEqual(migrated.encounters, source.encounters, "migration preserves encounter records exactly")
  Assert.notNil(migrated.pokegear, "migration creates the companion bucket")
  local gear = PokegearState.restore(migrated.pokegear, companionRefs())
  Assert.deepEqual(gear:readPhone().contactOrder, {}, "migration invents no contact history")
  Assert.isNil(migrated.pokegear.registeredCards.map, "migration grants no map card without evidence")
  Assert.isNil(migrated.pokegear.registeredCards.radio, "migration grants no radio card without evidence")
  Assert.deepEqual(
    GameSave.migrateV8(source).pokegear,
    migrated.pokegear,
    "migration derives companion seeds from saved identity alone"
  )
  local other = v8record({ saveId = "save-00000010" })
  Assert.isTrue(
    GameSave.migrateV8(other).pokegear.calendar.dailyGroupSeed ~= migrated.pokegear.calendar.dailyGroupSeed,
    "distinct save identities seed distinct daily identities"
  )
end

function T.v8_migration_reconstructs_only_the_proven_radio_card()
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local source = v8record({ world = { flags = { [138] = true }, variables = {} } })
  local migrated = GameSave.migrateV8(source)
  Assert.equal(migrated.schema, GameSave.LEGACY_V9_SCHEMA)
  Assert.isTrue(migrated.pokegear.registeredCards.radio == true, "the radio acquisition flag proves the radio card")
  Assert.isTrue(migrated.pokegear.registeredCards.phone == true, "the base companion card stays acquired")
  Assert.isNil(migrated.pokegear.registeredCards.map, "no flag proves a map card")
  local gear = PokegearState.restore(migrated.pokegear, companionRefs())
  Assert.deepEqual(gear:readPhone().contactOrder, {}, "proven cards still invent no contact history")
  local normalized = assert(GameSave.normalize(v8record()))
  Assert.equal(normalized.schema, GameSave.SCHEMA, "normalization chains v8 through the companion step")
  Assert.notNil(normalized.pokegear, "normalized v8 records carry the companion bucket")
end

-- The v13 step adds the two closed buckets a settled gym mechanism owns: the
-- single active union starts inactive and the follower inhibit bit starts
-- clear. Every other field and bucket passes through untouched, no badge or
-- story flag is inferred, and the source record is not mutated.
function T.v13_migration_adds_only_the_gym_union_and_follower_inhibit()
  local GymMechanismState = require("libs.hgss.src.field.GymMechanismState")
  local FollowingMonState = require("libs.hgss.src.save.FollowingMonState")
  local source = GameSave.migrateV12(GameSave.migrateV11(GameSave.migrateV10(v10record())))
  Assert.equal(source.schema, GameSave.LEGACY_V13_SCHEMA)
  Assert.isNil(source.gymmick, "v13 records carry no gym union")
  Assert.isNil(source.followingMon, "v13 records carry no follower inhibit bucket")
  local migrated = GameSave.migrateV13(source)
  Assert.equal(migrated.schema, GameSave.LEGACY_V14_SCHEMA, "the v13 step advances the envelope to its own successor")
  Assert.equal(source.schema, GameSave.LEGACY_V13_SCHEMA, "migration leaves its input untouched")
  Assert.isNil(source.gymmick, "migration never mutates its source record")
  Assert.deepEqual(migrated.gymmick, {
    schema = GymMechanismState.SCHEMA,
    kind = "none",
    data = {},
  }, "a pre-gym save starts with no active mechanism")
  Assert.deepEqual(migrated.followingMon, {
    schema = FollowingMonState.SCHEMA,
    inhibited = false,
  }, "a pre-gym save keeps the follower visible")
  Assert.deepEqual(migrated.fieldPoison, source.fieldPoison, "migration preserves the poison counter")
  Assert.deepEqual(migrated.world, source.world, "migration preserves world state exactly")
  Assert.deepEqual(migrated.playerData.profile.badges, source.playerData.profile.badges)
  local normalized = assert(GameSave.normalize(source))
  Assert.equal(normalized.schema, GameSave.SCHEMA, "normalization chains v13 through the gym step")
  Assert.deepEqual(normalized.gymmick, migrated.gymmick, "normalization installs the gym union")
  local asNew = GameSave.migrateV13(v10record({ schema = GameSave.LEGACY_V13_SCHEMA }))
  Assert.deepEqual(asNew.gymmick, migrated.gymmick, "the step is pure and idempotent in its own defaults")
  -- The successor step is envelope-only: the encounter bucket keeps whatever
  -- its own owner stored, so no roamer metadata is invented here.
  local encounters = { schema = "hgss-encounter-v2", stateVersion = 2, steps = 4, repelSteps = 1, swarm = false }
  local successor = {}
  for key, value in pairs(migrated) do
    successor[key] = value
  end
  successor.encounters = encounters
  local envelope = GameSave.migrateV14(successor)
  Assert.equal(envelope.schema, GameSave.LEGACY_V15_SCHEMA, "the v14 step advances the envelope to its own successor")
  Assert.deepEqual(envelope.encounters, encounters, "the v14 step leaves the encounter bucket to its own owner")
  Assert.deepEqual(envelope.gymmick, migrated.gymmick, "the v14 step preserves the settled gym union")
  local hallOfFameEnvelope = GameSave.migrateV15(envelope)
  Assert.equal(
    hallOfFameEnvelope.schema,
    GameSave.LEGACY_V16_SCHEMA,
    "the v15 step advances the envelope to its own successor"
  )
  Assert.isNil(hallOfFameEnvelope.daycare, "the v15 step leaves the Day Care to its own step")
  local current = GameSave.migrateV16(hallOfFameEnvelope)
  Assert.equal(current.schema, GameSave.LEGACY_V17_SCHEMA, "the v16 step advances the envelope to its own successor")
  Assert.deepEqual(current.encounters, encounters, "the v16 chain leaves the encounter bucket to its own owner")
  Assert.deepEqual(current.gymmick, migrated.gymmick, "the v16 chain preserves the settled gym union")
end

-- The v15 step adds the recorded-clear history and nothing else: the bucket
-- starts empty and every earlier owner passes through, including the roamer
-- and gym buckets the previous slices introduced. A predecessor that already
-- carries the bucket is malformed, never silently re-migrated.
function T.v15_migration_adds_only_the_current_hall_of_fame_history()
  local HallOfFameState = require("libs.hgss.src.save.HallOfFameState")
  local GymMechanismState = require("libs.hgss.src.field.GymMechanismState")
  local encounters = { schema = "hgss-encounter-v2", stateVersion = 2, steps = 7, repelSteps = 2, swarm = true }
  local source = GameSave.migrateV14({
    schema = GameSave.LEGACY_V14_SCHEMA,
    saveId = "save-00000001",
    versionId = "soulsilver",
    playTimeSeconds = 0,
    mapId = 1,
    fieldX = 0,
    fieldZ = 0,
    worldY = 0,
    surfaceId = 0,
    terrainDependencyHash = "hash",
    facing = "south",
    playerData = { profile = { name = "GOLD", trainerId = 0, badges = {} } },
    world = { flags = {}, variables = {} },
    scripts = { schema = "g4-script-v3" },
    auxiliaryUi = {},
    audio = {},
    mons = { schema = "g4-mons-v3" },
    bag = {},
    sysInfo = { schema = "hgss-sys-info-v1", mysteryGiftActive = true },
    gameStats = {
      schema = "hgss-stats-v2",
      stateVersion = 2,
      uniqueCaught = {},
      uniqueTotal = 0,
      score = 0,
      mailWritten = 0,
    },
    gymmick = GymMechanismState.restore(nil):capture(),
    followingMon = { schema = "hgss-following-mon-v1", inhibited = false },
    encounters = encounters,
  })
  Assert.isNil(source.hallOfFame, "v15 records carry no recorded-clear history")
  local migrated = GameSave.migrateV15(source)
  Assert.equal(migrated.schema, GameSave.LEGACY_V16_SCHEMA, "the v15 step advances the envelope to its own successor")
  Assert.equal(source.schema, GameSave.LEGACY_V15_SCHEMA, "migration leaves its input untouched")
  Assert.isNil(source.hallOfFame, "migration never mutates its source record")
  Assert.deepEqual(migrated.hallOfFame, {
    schema = HallOfFameState.SCHEMA,
    stateVersion = HallOfFameState.STATE_VERSION,
    total = 0,
    records = {},
  }, "a pre-ending save starts with no recorded clear")
  Assert.deepEqual(migrated.encounters, encounters, "migration keeps the compiled roamer state")
  Assert.deepEqual(migrated.gymmick, source.gymmick, "migration keeps the settled gym union")
  Assert.equal(migrated.sysInfo.schema, "hgss-sys-info-v1", "the nested system-info bucket stays for its own owner")
  Assert.equal(migrated.gameStats.stateVersion, 2, "the nested stats bucket stays for its own owner")
  local ok = pcall(GameSave.migrateV15, GameSave.migrateV15(source))
  Assert.isFalse(ok, "a v15 record that already carries the history is rejected")
  local normalized = assert(GameSave.normalize(source))
  Assert.equal(normalized.schema, GameSave.SCHEMA, "normalization chains v15 through the history and Day Care steps")
  Assert.deepEqual(normalized.hallOfFame, migrated.hallOfFame, "normalization installs the empty history")
  Assert.deepEqual(
    normalized.daycare,
    { schema = "hgss-daycare-v1", slots = {}, pendingEggPid = 0, eggCycleCounter = 0 },
    "normalization installs the empty Day Care"
  )
end

-- A current v14 record keeps whatever a settled ride wrote: normalization is
-- envelope-only and never resets the union to its initial kind.
function T.a_current_record_keeps_its_settled_gym_union()
  local record =
    GameSave.migrateV14(GameSave.migrateV13(GameSave.migrateV12(GameSave.migrateV11(GameSave.migrateV10(v10record())))))
  record.gymmick = { schema = "hgss-gymmick-v1", kind = "violet", data = { raised = true } }
  record.followingMon = { schema = "hgss-following-mon-v1", inhibited = true }
  local normalized = assert(GameSave.normalize(record))
  Assert.deepEqual(normalized.gymmick, record.gymmick, "the settled ride survives normalization")
  Assert.deepEqual(normalized.followingMon, record.followingMon)
end

-- The v16 step adds the empty Day Care and nothing else: no parent, pending
-- egg, cycle progress, or gift identity is invented, the earlier Hall of Fame
-- and roamer state survive, and the nested statistics bucket advances with the
-- envelope. A predecessor that already carries the bucket is malformed.
function T.v16_migration_adds_only_the_empty_day_care()
  local DaycareState = require("libs.hgss.src.save.DaycareState")
  local GameStatsSave = require("libs.hgss.src.save.GameStatsSave")
  local HallOfFameState = require("libs.hgss.src.save.HallOfFameState")
  local encounters = { schema = "hgss-encounter-v2", stateVersion = 2, steps = 9, repelSteps = 1, swarm = false }
  local source = GameSave.migrateV15(GameSave.migrateV14({
    schema = GameSave.LEGACY_V14_SCHEMA,
    saveId = "save-00000001",
    versionId = "soulsilver",
    playTimeSeconds = 0,
    mapId = 331,
    fieldX = 3,
    fieldZ = 7,
    worldY = 0,
    surfaceId = 0,
    terrainDependencyHash = "hash",
    facing = "north",
    playerData = { profile = { name = "GOLD", trainerId = 0, badges = {} } },
    world = { flags = {}, variables = {} },
    scripts = { schema = "g4-script-v3" },
    auxiliaryUi = {},
    audio = {},
    mons = { schema = "g4-mons-v3" },
    bag = {},
    sysInfo = { schema = "hgss-sys-info-v1", mysteryGiftActive = false },
    gameStats = {
      schema = "hgss-stats-v3",
      stateVersion = 3,
      uniqueCaught = {},
      uniqueTotal = 0,
      score = 0,
      mailWritten = 0,
      stepsBiked = 0,
    },
    gymmick = { schema = "hgss-gymmick-v1", kind = "none", data = {} },
    followingMon = { schema = "hgss-following-mon-v1", inhibited = true },
    encounters = encounters,
  }))
  assert(source.schema == GameSave.LEGACY_V16_SCHEMA, "the fixture reaches the v16 envelope")
  Assert.isNil(source.daycare, "a v16 record carries no Day Care bucket")
  local migrated = GameSave.migrateV16(source)
  Assert.equal(migrated.schema, GameSave.LEGACY_V17_SCHEMA, "the v16 step advances the envelope to v17")
  Assert.equal(source.schema, GameSave.LEGACY_V16_SCHEMA, "migration leaves its input untouched")
  Assert.isNil(source.daycare, "migration never mutates its source record")
  Assert.deepEqual(migrated.daycare, DaycareState.initial(), "a pre-custody save starts with an empty Day Care")
  Assert.isNil(migrated.daycare.gift, "migration invents no gift identity")
  Assert.deepEqual(migrated.encounters, encounters, "migration keeps the compiled roamer state")
  Assert.deepEqual(migrated.followingMon, source.followingMon, "migration keeps the follower inhibit state")
  Assert.deepEqual(migrated.hallOfFame, HallOfFameState.empty():capture(), "migration keeps the recorded history")
  Assert.equal(migrated.gameStats.schema, GameStatsSave.SCHEMA, "the nested stats bucket advances with the envelope")
  Assert.equal(migrated.gameStats.daycareDeposits, 0, "no deposit count is invented")
  Assert.equal(migrated.gameStats.eggsHatched, 0, "no hatch count is invented")
  Assert.equal(migrated.gameStats.leagueWins, 0, "a v3 bucket predates the League-win total")
  Assert.equal(migrated.gameStats.score, 0, "the score survives the care step")
  Assert.isFalse(
    pcall(GameSave.migrateV16, GameSave.migrateV16(source)),
    "a v16 record that carries a Day Care is rejected"
  )
  local normalized = assert(GameSave.normalize(source))
  Assert.equal(normalized.schema, GameSave.SCHEMA, "normalization chains v16 through every later step")
  Assert.deepEqual(normalized.daycare, migrated.daycare, "normalization installs the empty Day Care")
end

-- The v17 step adds only the empty Battle Point wallet and advances the
-- nested statistics bucket to its point counters. No point, spend, or
-- Frontier challenge record is invented, and every other bucket is copied.
function T.v17_migration_adds_only_the_empty_battle_point_wallet()
  local BattlePointsState = require("libs.hgss.src.save.BattlePointsState")
  local GameStatsSave = require("libs.hgss.src.save.GameStatsSave")
  local source = GameSave.migrateV16(GameSave.migrateV15(GameSave.migrateV14({
    schema = GameSave.LEGACY_V14_SCHEMA,
    saveId = "save-00000001",
    versionId = "soulsilver",
    playTimeSeconds = 0,
    mapId = 331,
    fieldX = 3,
    fieldZ = 7,
    worldY = 0,
    surfaceId = 0,
    terrainDependencyHash = "hash",
    facing = "north",
    playerData = { profile = { name = "GOLD", trainerId = 0, badges = {} } },
    world = { flags = {}, variables = {} },
    scripts = { schema = "g4-script-v3" },
    auxiliaryUi = {},
    audio = {},
    mons = { schema = "g4-mons-v3" },
    bag = {},
    sysInfo = { schema = "hgss-sys-info-v1", mysteryGiftActive = false },
    gameStats = {
      schema = "hgss-stats-v4",
      stateVersion = 4,
      uniqueCaught = {},
      uniqueTotal = 0,
      score = 0,
      mailWritten = 0,
      stepsBiked = 0,
      leagueWins = 3,
    },
    gymmick = { schema = "hgss-gymmick-v1", kind = "none", data = {} },
    followingMon = { schema = "hgss-following-mon-v1", inhibited = true },
    encounters = { schema = "hgss-encounter-v2", stateVersion = 2, steps = 9, repelSteps = 1, swarm = false },
  })))
  assert(source.schema == GameSave.LEGACY_V17_SCHEMA, "the fixture reaches the v17 envelope")
  Assert.isNil(source.battlePoints, "a v17 record carries no Battle Point wallet")
  -- A v17 save on disk carries the Day Care statistics bucket that release
  -- wrote: real deposit and hatch totals, and no Battle Point counters.
  source.gameStats = {
    schema = GameStatsSave.V5_SCHEMA,
    stateVersion = GameStatsSave.V5_STATE_VERSION,
    uniqueCaught = {},
    uniqueTotal = 0,
    score = 0,
    mailWritten = 0,
    stepsBiked = 0,
    leagueWins = 3,
    daycareDeposits = 2,
    eggsHatched = 1,
  }

  local walletStep = GameSave.migrateV17(source)
  Assert.equal(walletStep.schema, GameSave.LEGACY_V18_SCHEMA, "the v17 step advances the envelope to the v18 schema")
  local migrated = GameSave.migrateV18(walletStep)
  Assert.equal(migrated.schema, GameSave.LEGACY_V19_SCHEMA, "the v18 step advances the envelope to the v19 schema")
  Assert.equal(source.schema, GameSave.LEGACY_V17_SCHEMA, "migration leaves its input untouched")
  Assert.isNil(source.playerData.profile.coins, "migration never mutates its source profile")
  Assert.equal(migrated.playerData.profile.coins, 0, "the v18 step initializes the empty coin balance")
  Assert.isNil(source.battlePoints, "migration never mutates its source record")
  Assert.deepEqual(migrated.battlePoints, { schema = "hgss-battle-points-v1", balance = 0 }, "the wallet starts empty")
  Assert.deepEqual(migrated.battlePoints, BattlePointsState.new():capture(), "the wallet comes from its own owner")
  Assert.isNil(migrated.frontier, "migration invents no Frontier challenge record")
  Assert.equal(migrated.gameStats.schema, GameStatsSave.SCHEMA, "the nested stats bucket advances with the envelope")
  Assert.equal(migrated.gameStats.battlePointsReceived, 0, "migration invents no received point")
  Assert.equal(migrated.gameStats.battlePointsSpent, 0, "migration invents no spent point")
  Assert.equal(migrated.gameStats.leagueWins, 3, "the League-win total survives the wallet step")
  Assert.equal(migrated.gameStats.daycareDeposits, 2, "the Day Care deposit total survives the wallet step")
  Assert.equal(migrated.gameStats.eggsHatched, 1, "the hatch total survives the wallet step")
  Assert.deepEqual(migrated.encounters, source.encounters, "migration keeps the encounter state")
  Assert.deepEqual(migrated.daycare, source.daycare, "migration keeps the Day Care custody")
  Assert.isFalse(
    pcall(GameSave.migrateV17, GameSave.migrateV17(source)),
    "a v17 record that already carries a wallet is rejected"
  )
  local normalized = assert(GameSave.normalize(source))
  Assert.equal(normalized.schema, GameSave.SCHEMA, "normalization chains v17 through the wallet step")
  Assert.deepEqual(normalized.battlePoints, migrated.battlePoints, "normalization installs the empty wallet")
  local FieldFriendshipSave = require("libs.hgss.src.save.FieldFriendshipSave")
  Assert.deepEqual(
    normalized.fieldFriendship,
    FieldFriendshipSave.initial(),
    "normalization chains v17 through the friendship step"
  )
end

-- Pure v19 -> v20 conversion. Only the walking-friendship counter delta
-- is applied: v19 records predate the retail 128-step whole-party
-- friendship tick, so the step initializes it on phase zero. Every other
-- top-level field and nested bucket passes through copied; a predecessor
-- that already carries a friendship counter is malformed, not migrated.
function T.v19_migration_adds_only_the_friendship_counter()
  local FieldFriendshipSave = require("libs.hgss.src.save.FieldFriendshipSave")
  local source = GameSave.migrateV18(
    GameSave.migrateV17(
      GameSave.migrateV16(
        GameSave.migrateV15(
          GameSave.migrateV14(
            GameSave.migrateV13(GameSave.migrateV12(GameSave.migrateV11(GameSave.migrateV10(v10record()))))
          )
        )
      )
    )
  )
  Assert.equal(source.schema, GameSave.LEGACY_V19_SCHEMA, "the fixture reaches the v19 envelope")
  Assert.isNil(source.fieldFriendship, "a v19 record carries no friendship counter")
  local migrated = GameSave.migrateV19(source)
  Assert.equal(migrated.schema, "g4-game-save-v20", "the v19 step advances the envelope to its successor")
  Assert.equal(source.schema, GameSave.LEGACY_V19_SCHEMA, "migration leaves its input untouched")
  Assert.isNil(source.fieldFriendship, "migration never mutates its source record")
  Assert.deepEqual(
    migrated.fieldFriendship,
    FieldFriendshipSave.initial(),
    "v19 saves initialize the counter on phase zero"
  )
  Assert.deepEqual(migrated.daycare, source.daycare, "migration preserves the Day Care custody")
  Assert.deepEqual(migrated.encounters, source.encounters, "migration keeps the encounter state")
  Assert.isFalse(
    pcall(GameSave.migrateV19, GameSave.migrateV19(source)),
    "a v19 record that already carries a friendship counter is rejected"
  )
  local normalized = assert(GameSave.normalize(source))
  Assert.equal(normalized.schema, GameSave.SCHEMA, "normalization chains v19 through the friendship step")
  Assert.deepEqual(
    normalized.fieldFriendship,
    FieldFriendshipSave.initial(),
    "normalization installs the friendship bucket"
  )
end

-- A current record keeps whatever settled friendship phase it stores:
-- normalization is envelope-only and never resets the saved counter.
function T.a_current_record_keeps_its_settled_friendship_phase()
  local record = GameSave.migrateV19(
    GameSave.migrateV18(
      GameSave.migrateV17(
        GameSave.migrateV16(
          GameSave.migrateV15(
            GameSave.migrateV14(
              GameSave.migrateV13(GameSave.migrateV12(GameSave.migrateV11(GameSave.migrateV10(v10record()))))
            )
          )
        )
      )
    )
  )
  record.fieldFriendship = { schema = "hgss-field-friendship-v1", steps = 96 }
  local normalized = assert(GameSave.normalize(record))
  Assert.deepEqual(
    normalized.fieldFriendship,
    { schema = "hgss-field-friendship-v1", steps = 96 },
    "the stored phase survives"
  )
end

-- A current record keeps whatever settled balance it stores: normalization is
-- envelope-only and never resets the saved wallet.
function T.a_current_record_keeps_its_settled_battle_points()
  local record = assert(
    GameSave.normalize(
      GameSave.migrateV17(
        GameSave.migrateV16(
          GameSave.migrateV15(
            GameSave.migrateV14(
              GameSave.migrateV13(GameSave.migrateV12(GameSave.migrateV11(GameSave.migrateV10(v10record()))))
            )
          )
        )
      )
    )
  )
  record.battlePoints = { schema = "hgss-battle-points-v1", balance = 168 }
  local normalized = assert(GameSave.normalize(record))
  Assert.deepEqual(
    normalized.battlePoints,
    { schema = "hgss-battle-points-v1", balance = 168 },
    "the stored balance survives"
  )
  -- The envelope normalizes a present wallet untouched: its own owner refuses a
  -- balance outside the source range at restore time instead of clamping it.
  local BattlePointsState = require("libs.hgss.src.save.BattlePointsState")
  Assert.throws(function()
    return BattlePointsState.restore({ schema = "hgss-battle-points-v1", balance = 10000 })
  end, "a stored balance outside the source range is refused by its owner")
end

-- A current record keeps whatever settled Day Care custody it stores:
-- normalization is envelope-only and never resets the stored parents.
function T.a_current_record_keeps_its_settled_day_care()
  local DaycareState = require("libs.hgss.src.save.DaycareState")
  local record = assert(
    GameSave.normalize(
      GameSave.migrateV16(
        GameSave.migrateV15(
          GameSave.migrateV14(
            GameSave.migrateV13(GameSave.migrateV12(GameSave.migrateV11(GameSave.migrateV10(v10record()))))
          )
        )
      )
    )
  )
  local bucket = DaycareState.initial()
  bucket.slots[1] = {
    mon = {
      schema = "g4-mon-v2",
      species = "TYPHLOSION",
      condition = { currentHp = 1, effects = {} },
      capsule = { id = 0, seals = {} },
    },
    steps = 128,
  }
  record.daycare = bucket
  local normalized = assert(GameSave.normalize(record))
  Assert.deepEqual(normalized.daycare, bucket, "the stored custody survives normalization")
end

-- Every supported schema -- current included -- is enumerated by the
-- read-only metadata boundary and migrates to the current schema through
-- normalization, without either boundary mutating its input.
function T.every_supported_schema_is_listed_and_migrates_to_current()
  local fixtures = historicalFixtures()
  local schemas = supportedSchemas()
  Assert.equal(#fixtures, #schemas, "one fixture per supported schema")
  for index, schema in ipairs(schemas) do
    local fixture = fixtures[index]
    Assert.equal(fixture.schema, schema, "fixture " .. index .. " carries its pinned schema")
    local before = deepCopy(fixture)
    local envelope = assert(GameSave.metadata(fixture))
    Assert.equal(envelope.saveId, fixture.saveId, schema .. " lists its save id")
    Assert.equal(envelope.versionId, fixture.versionId, schema .. " lists its version")
    Assert.equal(envelope.playerData.profile.name, "GOLD", schema .. " lists its profile name")
    Assert.deepEqual(fixture, before, "metadata never mutates a " .. schema .. " record")
    local normalized = assert(GameSave.normalize(fixture))
    Assert.equal(normalized.schema, GameSave.SCHEMA, schema .. " migrates to the current schema")
    Assert.equal(normalized.saveId, before.saveId, schema .. " keeps its save identity")
    Assert.equal(normalized.versionId, before.versionId, schema .. " keeps its version")
    Assert.deepEqual(normalized.world, before.world, schema .. " keeps its world state")
    Assert.deepEqual(fixture, before, "normalization never mutates a " .. schema .. " record")
  end
end

function T.every_migration_advances_to_its_expected_successor()
  local fixtures = historicalFixtures()
  local schemas = supportedSchemas()
  for index, step in ipairs(MIGRATION_STEPS) do
    local source = fixtures[index]
    local before = deepCopy(source)
    local migrated = step.migrate(source)
    Assert.equal(migrated.schema, schemas[index + 1], step.name .. " advances to its expected successor")
    Assert.isTrue(migrated ~= source, step.name .. " returns a new record")
    Assert.deepEqual(source, before, step.name .. " leaves its input untouched")
  end
end

-- Schemas outside the supported history -- deliberately unsupported older
-- envelopes, unknown names, and futures past the current schema -- stay
-- rejected at both boundaries.
function T.unsupported_unknown_and_future_schemas_stay_rejected()
  local function envelopeFor(schema)
    return {
      schema = schema,
      saveId = "save-00000001",
      versionId = "heartgold",
      playTimeSeconds = 0,
      playerData = { profile = { name = "GOLD" } },
    }
  end
  for _, schema in ipairs({ "g4-game-save-v2", "g4-game-save-v1", "g4-field-save-v3", "not-a-save", "" }) do
    returnsCode("GAME_SAVE_SCHEMA_UNSUPPORTED", function()
      return GameSave.metadata(envelopeFor(schema))
    end)
    returnsCode("GAME_SAVE_SCHEMA_UNSUPPORTED", function()
      return GameSave.normalize(envelopeFor(schema))
    end)
  end
  local future = GameSave.SCHEMA .. "-future"
  returnsCode("GAME_SAVE_SCHEMA_UNSUPPORTED", function()
    return GameSave.metadata(envelopeFor(future))
  end)
  returnsCode("GAME_SAVE_SCHEMA_UNSUPPORTED", function()
    return GameSave.normalize(envelopeFor(future))
  end)
  local missing = envelopeFor(nil)
  returnsCode("GAME_SAVE_SCHEMA_UNSUPPORTED", function()
    return GameSave.metadata(missing)
  end)
  returnsCode("GAME_SAVE_SCHEMA_UNSUPPORTED", function()
    return GameSave.normalize(missing)
  end)
end

-- Metadata enumeration is read-only recognition: it must not run any
-- migration, whatever schema it lists.
function T.metadata_never_invokes_migrations()
  local fixtures = historicalFixtures()
  local originals = {}
  local calls = 0
  for _, step in ipairs(MIGRATION_STEPS) do
    originals[step.name] = GameSave[step.name]
    GameSave[step.name] = function()
      calls = calls + 1
      error("metadata invoked " .. step.name, 0)
    end
  end
  local ok, failure = pcall(function()
    for index, fixture in ipairs(fixtures) do
      local before = deepCopy(fixture)
      Assert.notNil(GameSave.metadata(fixture), "fixture " .. index .. " lists without migrating")
      Assert.deepEqual(fixture, before, "metadata leaves fixture " .. index .. " untouched")
    end
  end)
  for _, step in ipairs(MIGRATION_STEPS) do
    GameSave[step.name] = originals[step.name]
  end
  if not ok then
    error(failure, 0)
  end
  Assert.equal(calls, 0, "no migration ran during metadata enumeration")
  Assert.equal(GameSave.migrateV19, originals.migrateV19, "migration functions are restored")
end

-- Normalization runs each necessary migration exactly once, in registry
-- order, and no migration at all for a current record.
function T.normalize_dispatches_each_migration_once_in_order()
  local fixtures = historicalFixtures()
  local function recordingDispatch(run)
    local originals, calls = {}, {}
    for _, step in ipairs(MIGRATION_STEPS) do
      originals[step.name] = GameSave[step.name]
      GameSave[step.name] = function(record)
        calls[#calls + 1] = step.name
        return originals[step.name](record)
      end
    end
    local ok, failure = pcall(run)
    for _, step in ipairs(MIGRATION_STEPS) do
      GameSave[step.name] = originals[step.name]
    end
    if not ok then
      error(failure, 0)
    end
    return calls
  end
  local function names(from, to)
    local expected = {}
    for index = from, to do
      expected[#expected + 1] = MIGRATION_STEPS[index].name
    end
    return expected
  end
  Assert.deepEqual(
    recordingDispatch(function()
      Assert.equal(assert(GameSave.normalize(fixtures[1])).schema, GameSave.SCHEMA)
    end),
    names(1, #MIGRATION_STEPS),
    "a v3 record runs every migration once, in order"
  )
  Assert.deepEqual(
    recordingDispatch(function()
      Assert.equal(assert(GameSave.normalize(fixtures[#HISTORICAL_SCHEMAS - 5])).schema, GameSave.SCHEMA)
    end),
    { "migrateV19", "migrateV20", "migrateV21", "migrateV22", "migrateV23", "migrateV24" },
    "a v19 record runs the friendship, custody, safari, achievements and berry pot migrations"
  )
  Assert.deepEqual(
    recordingDispatch(function()
      Assert.equal(assert(GameSave.normalize(fixtures[#fixtures])).schema, GameSave.SCHEMA)
    end),
    {},
    "a current record runs no migration"
  )
end

-- A migration that does not produce its expected successor is a broken
-- chain, never a silent skip or a loop: normalization reports it.
function T.normalize_rejects_a_migration_that_misses_its_successor()
  local fixtures = historicalFixtures()
  local v19 = fixtures[#HISTORICAL_SCHEMAS - 5]
  local original = GameSave.migrateV19
  local function withBrokenMigration(replacement)
    GameSave.migrateV19 = replacement
    local ok, normalized, err = pcall(GameSave.normalize, deepCopy(v19))
    GameSave.migrateV19 = original
    if not ok then
      error(normalized, 0)
    end
    return normalized, err
  end
  local normalized, err = withBrokenMigration(function(record)
    local broken = deepCopy(record)
    return broken
  end)
  Assert.isNil(normalized)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "GAME_SAVE_INVALID", "a step that stays behind is rejected, not looped")
  normalized, err = withBrokenMigration(function()
    return "not a record"
  end)
  Assert.isNil(normalized)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "GAME_SAVE_INVALID", "a step that returns no record is rejected")
  Assert.equal(assert(GameSave.normalize(v19)).schema, GameSave.SCHEMA, "the restored migration works again")
end

-- A genuine v19 payload keeps its friendship values and unrelated state
-- through enumeration, loading, and the step that initializes the walking
-- counter; the initialized counter then persists across save/load cycles.
function T.v19_payload_migrates_and_its_friendship_counter_persists()
  local FieldFriendshipSave = require("libs.hgss.src.save.FieldFriendshipSave")
  local fixtures = historicalFixtures()
  local v19 = deepCopy(fixtures[#HISTORICAL_SCHEMAS - 5])
  v19.playerData.profile.coins = 12
  v19.playerData.profile.money = 7777
  v19.mons = {
    schema = "g4-mons-save-v3",
    party = { mons = { { species = "EEVEE", friendship = 77, mood = 3 } } },
  }
  local before = deepCopy(v19)
  local envelope = assert(GameSave.metadata(v19))
  Assert.equal(envelope.saveId, v19.saveId, "the v19 payload enumerates for the main menu")
  Assert.deepEqual(v19, before, "enumeration leaves the v19 payload untouched")
  local migrated = assert(GameSave.normalize(v19))
  Assert.equal(migrated.schema, GameSave.SCHEMA)
  Assert.deepEqual(migrated.fieldFriendship, FieldFriendshipSave.initial(), "the counter initializes on phase zero")
  Assert.equal(migrated.playerData.profile.coins, 12, "the v19 coin balance survives")
  Assert.equal(migrated.playerData.profile.money, 7777, "unrelated profile state survives")
  Assert.equal(migrated.mons.party.mons[1].friendship, 77, "existing friendship values survive")
  Assert.deepEqual(migrated.world, before.world, "unrelated world state survives")
  Assert.deepEqual(v19, before, "migration leaves the v19 payload untouched")
  migrated.fieldFriendship.steps = 37
  local saved = assert(GameSave.normalize(migrated))
  local reloaded = assert(GameSave.normalize(deepCopy(saved)))
  Assert.deepEqual(
    reloaded.fieldFriendship,
    { schema = FieldFriendshipSave.SCHEMA, steps = 37 },
    "the initialized counter persists across save/load cycles"
  )
  Assert.equal(reloaded.mons.party.mons[1].friendship, 77, "friendship values persist after reload")
end

local function emptyJuiceRecord()
  return {
    queue = {},
    flavors = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
    mildness = 0,
    servings = 0,
    mixState = 0,
    mixProgress = 0,
    ageRemainder = 0,
  }
end

local function populatedPartyBucket()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local Lcrng = require("libs.mons.src.gen4.Lcrng")
  local MonsSave = require("libs.mons.src.MonsSave")
  local Party = require("libs.mons.src.Party")
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(0xB0210001, catalog)
  local party = Party.new()
  Assert.isTrue(party:add(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  Assert.isTrue(party:add(factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE" }))))
  return MonsSave.capture(party:capture(), Lcrng.new(0xB0210002):capture()), catalog
end

local function v20Record(monsBucket, martBucket)
  return {
    schema = "g4-game-save-v20",
    saveId = "save-00000021",
    versionId = "heartgold",
    playTimeSeconds = 99,
    playerData = { profile = { name = "GOLD", coins = 4321, money = 777 } },
    world = { flags = { [10] = true }, variables = {}, objects = {}, rng = { seed = 5 } },
    mons = monsBucket,
    mart = martBucket,
  }
end

function T.v20_migration_adds_zero_rows_and_empty_juice_without_other_loss()
  Assert.isTrue(
    type(GameSave.migrateV20) == "function",
    "the v20 step is missing: GameSave.migrateV20 must advance the envelope adding party rows and juice"
  )
  local monsBucket = populatedPartyBucket()
  local martBucket = MartSave.empty()
  martBucket.schema = "g4-mart-save-v2"
  martBucket.apricorns.RED_APRICORN = 3
  martBucket.athletePoints = 250
  local source = v20Record(monsBucket, martBucket)
  local before = deepCopy(source)

  local migrated = GameSave.migrateV20(source)
  Assert.equal(migrated.schema, "g4-game-save-v21", "the v20 step advances to its own successor")
  Assert.equal(migrated.saveId, "save-00000021", "save identity survives")
  Assert.equal(migrated.playerData.profile.coins, 4321)
  Assert.equal(migrated.playerData.profile.money, 777)
  Assert.deepEqual(migrated.world, before.world, "unrelated world state survives")
  Assert.equal(migrated.mons.schema, "g4-mons-save-v4")
  Assert.deepEqual(migrated.mons.party.mons, before.mons.party.mons, "party records survive untouched")
  Assert.deepEqual(migrated.mons.party.aprijuiceBySlot, {
    { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
    { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
  }, "each existing occupant gains exactly one zero row")
  Assert.equal(migrated.mart.schema, "g4-mart-save-v3")
  Assert.deepEqual(migrated.mart.aprijuice, emptyJuiceRecord(), "migrated saves start with an empty juice record")
  Assert.equal(migrated.mart.apricorns.RED_APRICORN, 3, "apricorn stock survives")
  Assert.equal(migrated.mart.athletePoints, 250, "athlete points survive")
  Assert.deepEqual(source, before, "migration leaves its source record untouched")
end

function T.v20_migration_carries_a_legacy_v1_mart_bucket_through_v2_to_v3()
  Assert.isTrue(type(GameSave.migrateV20) == "function", "the v20 step must upgrade nested mart state")
  local martBucket = MartSave.empty()
  martBucket.schema = "g4-mart-save-v1"
  martBucket.apricornDayOrdinal = nil
  martBucket.apricornHarvestedMask = nil
  martBucket.apricorns.RED_APRICORN = 9
  martBucket.athletePoints = 42
  martBucket.dailyPurchasedMask = 0x20
  local source = v20Record(populatedPartyBucket(), martBucket)

  local migrated = GameSave.migrateV20(source)
  Assert.equal(migrated.mart.schema, "g4-mart-save-v3", "a v1 mart bucket reaches the current mart schema")
  Assert.equal(migrated.mart.apricorns.RED_APRICORN, 9, "legacy stock survives both steps")
  Assert.equal(migrated.mart.athletePoints, 42)
  Assert.equal(migrated.mart.dailyPurchasedMask, 0x20)
  Assert.deepEqual(migrated.mart.aprijuice, emptyJuiceRecord())
  Assert.equal(source.mart.schema, "g4-mart-save-v1", "the source bucket is never relabelled in place")
end

function T.historical_steps_pin_their_successors_and_the_chain_reaches_the_current_schema()
  local record = v3record()
  for index = 1, #MIGRATION_STEPS - 6 do
    record = MIGRATION_STEPS[index].migrate(record)
  end
  Assert.equal(record.schema, "g4-game-save-v19", "the walked chain reaches the v19 envelope")
  local v20 = GameSave.migrateV19(deepCopy(record))
  Assert.equal(
    v20.schema,
    "g4-game-save-v20",
    "the v19 step keeps its historical successor instead of the moving current"
  )

  local normalized = assert(GameSave.normalize(record))
  Assert.equal(normalized.schema, "g4-game-save-v25", "normalization carries v19 records to the current envelope")
  Assert.equal(normalized.safari.schema, "g4-safari-zone-v1", "normalization seeds the safari bucket")
  Assert.equal(normalized.mons.schema, "g4-mons-save-v4")
  Assert.equal(normalized.mart.schema, "g4-mart-save-v3")
  Assert.deepEqual(normalized.mart.aprijuice, emptyJuiceRecord())
end

function T.current_v21_rows_and_juice_round_trip_and_malformed_rows_are_refused()
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local MonsSave = require("libs.mons.src.MonsSave")
  local bucket, catalog = populatedPartyBucket()
  local nonzero = { power = 40, stamina = -20, skill = 15, jump = 3, speed = -7 }
  local zero = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 }
  bucket.schema = "g4-mons-save-v4"
  bucket.party.aprijuiceBySlot = { nonzero, zero }
  local context = CatalogFixture.domainContext(catalog)

  local validOk, validErr = pcall(MonsSave.validate, bucket, context)
  Assert.isTrue(validOk, "a current v4 bucket with rows validates: " .. tostring(validErr))
  local restored = MonsSave.restore(bucket, context)
  Assert.isTrue(type(restored.party.aprijuice) == "function", "a restored party owns its juice rows")
  Assert.deepEqual(restored.party:aprijuice(0), nonzero, "nonzero live rows survive restore")
  Assert.deepEqual(restored.party:aprijuice(1), zero)

  local missingKey = deepCopy(bucket)
  missingKey.party.aprijuiceBySlot[1].speed = nil
  Assert.throws(function()
    MonsSave.validate(missingKey, context)
  end, "a row missing a signed stat is refused")
  local outOfRange = deepCopy(bucket)
  outOfRange.party.aprijuiceBySlot[1].power = 128
  Assert.throws(function()
    MonsSave.validate(outOfRange, context)
  end, "a row outside the signed byte range is refused")
  local sparse = deepCopy(bucket)
  sparse.party.aprijuiceBySlot = { [2] = zero }
  Assert.throws(function()
    MonsSave.validate(sparse, context)
  end, "a sparse row array is refused")
  local short = deepCopy(bucket)
  short.party.aprijuiceBySlot = { zero }
  Assert.throws(function()
    MonsSave.validate(short, context)
  end, "rows must cover every occupant")

  local juice = {
    queue = { "RED_APRICORN" },
    flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
    mildness = 7,
    servings = 2,
    mixState = 2,
    mixProgress = 40,
    ageRemainder = 30,
  }
  local martBucket = MartSave.empty()
  martBucket.schema = "g4-mart-save-v3"
  martBucket.aprijuice = juice
  martBucket.apricorns.RED_APRICORN = 3
  local canonical = assert(MartSave.validate(martBucket, {
    cards = {},
    apricorns = { RED_APRICORN = true },
    seals = {},
  }))
  Assert.deepEqual(canonical.aprijuice, juice, "nonzero juice survives current validation")

  local record = v3record()
  for _, step in ipairs(MIGRATION_STEPS) do
    record = step.migrate(record)
  end
  record.schema = "g4-game-save-v21"
  record.safari = nil
  record.pokeathlon = nil
  record.berryPots = nil
  record.battleFrontier = nil
  record.mons = bucket
  record.mart = martBucket
  local normalized = assert(GameSave.normalize(record), "a v21 envelope normalizes into the current schema")
  Assert.equal(normalized.schema, "g4-game-save-v25")
  Assert.deepEqual(normalized.mons.party.aprijuiceBySlot, { nonzero, zero }, "live rows survive the envelope")
  Assert.deepEqual(normalized.mart.aprijuice, juice, "live juice survives the envelope")
  Assert.equal(normalized.mart.apricorns.RED_APRICORN, 3)
end

local function clearedPotRecord()
  return {
    berryKey = false,
    stage = 0,
    minutesToNextStage = 0,
    drainMinutes = 0,
    yield = 0,
    regrowthCount = 0,
    moisture = 0,
    health = 0,
    mulchKey = false,
  }
end

local function initialPotBucket()
  return {
    schema = "hgss-berry-pots-v1",
    stateVersion = 1,
    lastRtcSeconds = false,
    pots = { clearedPotRecord(), clearedPotRecord(), clearedPotRecord(), clearedPotRecord() },
  }
end

local function walkedRecord(steps)
  local record = v3record()
  for index = 1, steps do
    record = MIGRATION_STEPS[index].migrate(record)
  end
  return record
end

-- The v22 step keeps its historical successor instead of the moving current,
-- and the v23 step adds only the untouched pot bucket: every other field
-- and bucket passes through copied and the source is never mutated. A
-- predecessor that already carries a pot bucket is malformed.
function T.v23_migration_adds_only_the_untouched_pot_bucket()
  local v22 = walkedRecord(#MIGRATION_STEPS - 3)
  Assert.equal(v22.schema, "g4-game-save-v22", "the walked chain reaches the v22 envelope")
  local v23 = GameSave.migrateV22(v22)
  Assert.equal(v23.schema, "g4-game-save-v23", "the v22 step keeps its historical successor")
  Assert.isFalse(v23.schema == GameSave.SCHEMA, "the v22 successor is not the moving current schema")
  Assert.isNil(v23.berryPots, "v23 records carry no pot bucket yet")

  v23.world = { flags = { [10] = true }, variables = { [3] = 9 }, objects = {}, rng = { seed = 7 } }
  local migrated = GameSave.migrateV23(v23)
  Assert.equal(migrated.schema, "g4-game-save-v24", "the v23 step advances the envelope to its successor")
  Assert.equal(GameSave.LEGACY_V23_SCHEMA, "g4-game-save-v23", "the predecessor schema is named explicitly")
  Assert.equal(v23.schema, "g4-game-save-v23", "migration leaves its input untouched")
  Assert.isNil(v23.berryPots, "migration never mutates its source record")
  Assert.deepEqual(migrated.berryPots, initialPotBucket(), "a pre-pot save starts with untouched pots")
  Assert.deepEqual(migrated.world, v23.world, "migration preserves world state exactly")
  Assert.deepEqual(migrated.bag, v23.bag, "migration preserves the bag exactly")
  Assert.deepEqual(migrated.pokeathlon, v23.pokeathlon, "migration preserves the achievements bucket")
  Assert.deepEqual(migrated.safari, v23.safari, "migration preserves the safari bucket")

  local normalized = assert(GameSave.normalize(v23))
  Assert.equal(normalized.schema, "g4-game-save-v25", "normalization chains v23 through the pot and Frontier steps")
  Assert.deepEqual(normalized.berryPots, initialPotBucket(), "normalization installs untouched pots")

  local carried = deepCopy(v23)
  carried.berryPots = initialPotBucket()
  local err = Assert.throws(function()
    GameSave.migrateV23(carried)
  end)
  Assert.isTrue(Errors.is(err), "a v23 record carrying a pot bucket is malformed, not re-migrated")
end

-- The v24 step adds only the untouched Battle Frontier record bucket: every
-- earlier field and bucket passes through copied, and a predecessor that
-- already carries the bucket is malformed.
function T.v24_migration_adds_only_the_untouched_battle_frontier_records()
  local BattleFrontierRecords = require("libs.hgss.src.save.BattleFrontierRecords")
  local v23 = walkedRecord(#MIGRATION_STEPS - 2)
  Assert.equal(v23.schema, "g4-game-save-v23", "the walked chain reaches the v23 envelope")
  local v24 = GameSave.migrateV23(v23)
  Assert.equal(v24.schema, "g4-game-save-v24", "the v23 step advances to the v24 envelope")
  Assert.isNil(v24.battleFrontier, "v24 records carry no Frontier bucket yet")
  local migrated = GameSave.migrateV24(v24)
  Assert.equal(migrated.schema, GameSave.SCHEMA, "the v24 step advances to the current envelope")
  Assert.equal(v24.schema, GameSave.LEGACY_V24_SCHEMA, "migration leaves the v24 input untouched")
  Assert.isNil(v24.battleFrontier, "migration never mutates its source record")
  Assert.deepEqual(migrated.battleFrontier, BattleFrontierRecords.new():bucket(), "the bucket starts empty")
  Assert.deepEqual(migrated.world, v24.world, "migration preserves world state")
  Assert.deepEqual(migrated.bag, v24.bag, "migration preserves the bag")
  Assert.deepEqual(migrated.berryPots, v24.berryPots, "migration preserves berry pots")
  local carried = deepCopy(v24)
  carried.battleFrontier = BattleFrontierRecords.new():bucket()
  Assert.throws(function()
    GameSave.migrateV24(carried)
  end, "a v24 record carrying a Frontier bucket is malformed")
end

return { tests = T }
