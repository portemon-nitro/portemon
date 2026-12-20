-- DerivedAssetContract is the single consumer-visible identity of derived
-- assets crossing the romdump boundary. Verify cache modules consume its
-- constants so producers and consumers cannot drift apart.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local BattleDataSchema = require("libs.assets.src.battle.BattleDataSchema")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local AudioBank = require("libs.assets.src.audio.AudioBank")
local AudioCache = require("libs.assets.src.audio.AudioCache")
local AudioSample = require("libs.assets.src.audio.AudioSample")
local AudioSequence = require("libs.assets.src.audio.AudioSequence")
local CollisionGridAsset = require("libs.assets.src.field.CollisionGridAsset")
local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
local FieldCameraCache = require("libs.assets.src.field.FieldCameraCache")
local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local FieldWeatherCache = require("libs.assets.src.field.FieldWeatherCache")
local NewGameInitCache = require("libs.assets.src.newgame.NewGameInitCache")
local FieldEmoteAssetCache = require("libs.assets.src.field.FieldEmoteAssetCache")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local ScriptCache = require("libs.assets.src.ScriptCache")
local MonCache = require("libs.assets.src.MonCache")
local ItemCache = require("libs.assets.src.ItemCache")
local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
local BagCache = require("libs.assets.src.BagCache")
local PartyCache = require("libs.assets.src.PartyCache")
local PokegearCache = require("libs.assets.src.PokegearCache")
local PokedexCache = require("libs.assets.src.PokedexCache")
local SummaryCache = require("libs.assets.src.SummaryCache")
local SummaryAssetSchema = require("libs.assets.src.SummaryAssetSchema")
local StarterChoiceAssetCache = require("libs.assets.src.StarterChoiceAssetCache")
local FieldMoveCutInBannerAssetCache = require("libs.assets.src.field.FieldMoveCutInBannerAssetCache")
local ModelAsset = require("libs.assets.src.model.ModelAsset")

local T = {}

function T.cache_modules_consume_the_contract_constants()
  Assert.equal(MapAssetCache.FORMAT, DerivedAssetContract.map.cacheFormat)
  Assert.equal(MapAssetCache.SCENE_SCHEMA, DerivedAssetContract.map.sceneSchema)
  Assert.equal(MapAssetCache.TERRAIN_SCHEMA, DerivedAssetContract.map.terrainSchema)
  Assert.equal(ModelAsset.SCHEMA, DerivedAssetContract.model.schema)
  Assert.equal(CollisionGridAsset.VERSION, DerivedAssetContract.map.collisionVersion)
  Assert.equal(FieldActorCache.FORMAT, DerivedAssetContract.fieldActors.cacheFormat)
  Assert.equal(FieldActorCache.SCHEMA, DerivedAssetContract.fieldActors.schema)
  Assert.equal(FieldActorCache.INDEX_SCHEMA, DerivedAssetContract.fieldActors.indexSchema)
  Assert.equal(FieldCameraCache.FORMAT, DerivedAssetContract.fieldCamera.cacheFormat)
  Assert.equal(FieldCameraCache.SCHEMA, DerivedAssetContract.fieldCamera.schema)
  Assert.equal(FieldMapDataCache.FORMAT, DerivedAssetContract.fieldMapData.cacheFormat)
  Assert.equal(FieldMapDataCache.FIELD_SCHEMA, DerivedAssetContract.fieldMapData.fieldSchema)
  Assert.equal(FieldMapDataCache.SPAWN_INDEX_SCHEMA, DerivedAssetContract.fieldMapData.spawnIndexSchema)
  Assert.equal(FieldMessageCache.FORMAT, DerivedAssetContract.messages.cacheFormat)
  Assert.equal(FieldMessageCache.SCHEMA, DerivedAssetContract.messages.schema)
  Assert.equal(FieldMessageCache.INDEX_SCHEMA, DerivedAssetContract.messages.indexSchema)
  Assert.equal(FieldFontCache.FORMAT, DerivedAssetContract.font.cacheFormat)
  Assert.equal(FieldFontCache.SCHEMA, DerivedAssetContract.font.schema)
  Assert.equal(ScriptCache.FORMAT, DerivedAssetContract.scripts.cacheFormat)
  Assert.equal(ScriptCache.INDEX_SCHEMA, DerivedAssetContract.scripts.indexSchema)
  Assert.equal(ScriptCache.MEMBER_SCHEMA, DerivedAssetContract.scripts.memberSchema)
  Assert.equal(FieldUiAssetCache.FORMAT, DerivedAssetContract.fieldUi.cacheFormat)
  Assert.equal(FieldUiAssetCache.SCHEMA, DerivedAssetContract.fieldUi.schema)
  Assert.equal(AudioCache.FORMAT, DerivedAssetContract.audio.cacheFormat)
  Assert.equal(AudioCache.INDEX_SCHEMA, DerivedAssetContract.audio.indexSchema)
  Assert.equal(AudioCache.SEQUENCE_SCHEMA, DerivedAssetContract.audio.sequenceSchema)
  Assert.equal(AudioCache.BANK_SCHEMA, DerivedAssetContract.audio.bankSchema)
  Assert.equal(AudioCache.SAMPLE_SCHEMA, DerivedAssetContract.audio.sampleSchema)
  Assert.equal(AudioSequence.SCHEMA, DerivedAssetContract.audio.sequenceSchema)
  Assert.equal(AudioBank.SCHEMA, DerivedAssetContract.audio.bankSchema)
  Assert.equal(AudioSample.SCHEMA, DerivedAssetContract.audio.sampleSchema)
  Assert.equal(FieldWeatherCache.FORMAT, DerivedAssetContract.fieldWeather.cacheFormat)
  Assert.equal(FieldWeatherCache.SCHEMA, DerivedAssetContract.fieldWeather.schema)
  Assert.equal(NewGameInitCache.FORMAT, DerivedAssetContract.newGameInit.cacheFormat)
  Assert.equal(NewGameInitCache.SCHEMA, DerivedAssetContract.newGameInit.schema)
  Assert.equal(FieldEmoteAssetCache.FORMAT, DerivedAssetContract.fieldEmotes.cacheFormat)
  Assert.equal(FieldEmoteAssetCache.SCHEMA, DerivedAssetContract.fieldEmotes.schema)
  Assert.equal(FieldEffectAssetCache.FORMAT, DerivedAssetContract.fieldEffects.cacheFormat)
  Assert.equal(MonCache.FORMAT, DerivedAssetContract.mons.cacheFormat)
  Assert.equal(MonCache.CATALOG_SCHEMA, DerivedAssetContract.mons.catalogSchema)
  Assert.equal(MonCache.INDEX_SCHEMA, DerivedAssetContract.mons.indexSchema)
  Assert.equal(MonCache.ICON_MANIFEST_SCHEMA, DerivedAssetContract.mons.iconManifestSchema)
  Assert.equal(MonCache.PORTRAIT_MANIFEST_SCHEMA, DerivedAssetContract.mons.portraitManifestSchema)
  Assert.equal(BattleDataCache.BATTLE_DATA_SCHEMA, DerivedAssetContract.battleData.schema)
  Assert.equal(BattleDataCache.TRAINER_SCHEMA, DerivedAssetContract.trainerCatalog.schema)
  Assert.equal(BattleDataCache.ENCOUNTER_SCHEMA, DerivedAssetContract.encounterCatalog.schema)
  Assert.equal(ItemCache.FORMAT, DerivedAssetContract.items.cacheFormat)
  Assert.equal(ItemCache.CATALOG_SCHEMA, DerivedAssetContract.items.catalogSchema)
  Assert.equal(ItemCache.INDEX_SCHEMA, DerivedAssetContract.items.indexSchema)
  Assert.equal(ItemCache.ICON_MANIFEST_SCHEMA, DerivedAssetContract.items.iconManifestSchema)
  Assert.equal(BagCache.FORMAT, DerivedAssetContract.bag.cacheFormat)
  Assert.equal(BagCache.SCHEMA, DerivedAssetContract.bag.schema)
  Assert.equal(PartyCache.FORMAT, DerivedAssetContract.party.cacheFormat)
  Assert.equal(PartyCache.SCHEMA, DerivedAssetContract.party.schema)
  Assert.equal(PokegearCache.FORMAT, DerivedAssetContract.pokegear.cacheFormat)
  Assert.equal(PokegearCache.SCHEMA, DerivedAssetContract.pokegear.schema)
  Assert.equal(PokedexCache.FORMAT, DerivedAssetContract.pokedex.cacheFormat)
  Assert.equal(PokedexCache.CATALOG_SCHEMA, DerivedAssetContract.pokedex.catalogSchema)
  Assert.equal(PokedexCache.SCHEMA, DerivedAssetContract.pokedex.schema)
  Assert.equal(SummaryCache.FORMAT, DerivedAssetContract.summary.cacheFormat)
  Assert.equal(SummaryCache.SCHEMA, DerivedAssetContract.summary.schema)
  Assert.equal(StarterChoiceAssetCache.FORMAT, DerivedAssetContract.starterChoice.cacheFormat)
  Assert.equal(StarterChoiceAssetCache.SCHEMA, DerivedAssetContract.starterChoice.schema)
  Assert.equal(FieldMoveCutInBannerAssetCache.FORMAT, DerivedAssetContract.fieldMoveCutInBanner.cacheFormat)
  Assert.equal(FieldMoveCutInBannerAssetCache.SCHEMA, DerivedAssetContract.fieldMoveCutInBanner.schema)
end

function T.summary_family_carries_the_v4_manifest_schema()
  Assert.equal(
    DerivedAssetContract.summary.cacheFormat,
    "g4-summary-cache-v2",
    "the summary publication roots stay on their cache format"
  )
  Assert.equal(
    DerivedAssetContract.summary.schema,
    "g4-summary-manifest-v4",
    "the summary manifest carries its source-authored schema"
  )
  Assert.equal(
    DerivedAssetContract.mons.catalogSchema,
    "g4-mon-catalog-v8",
    "the mon sibling identity survives the summary schema change"
  )
  Assert.equal(
    DerivedAssetContract.party.schema,
    "g4-party-presentation-v9",
    "the party sibling identity survives the summary schema change"
  )
  Assert.equal(
    DerivedAssetContract.bag.schema,
    "g4-bag-assets-v22",
    "the bag sibling identity survives the summary schema change"
  )
end

function T.party_contract_advertises_the_v6_presentation_schema()
  Assert.equal(DerivedAssetContract.party.cacheFormat, "party-cache-v1")
  Assert.equal(DerivedAssetContract.party.schema, "g4-party-presentation-v9")
end

-- The corrected cursor rasterization invalidates every earlier summary
-- cache: the contract carries the new cache and manifest identities so
-- stale pixels cannot validate or read ready.
function T.corrected_cursor_pixels_invalidate_earlier_summary_caches()
  Assert.equal(
    DerivedAssetContract.summary.cacheFormat,
    "g4-summary-cache-v2",
    "the summary publication roots move past the earlier cursor pixels"
  )
  Assert.equal(
    DerivedAssetContract.summary.schema,
    "g4-summary-manifest-v4",
    "the summary manifest carries the corrected cursor schema"
  )
  Assert.equal(SummaryCache.FORMAT, "g4-summary-cache-v2", "the summary cache reads through the new format")
  Assert.equal(SummaryCache.SCHEMA, "g4-summary-manifest-v4", "the summary cache reads through the new schema")
end

-- Manifests rasterized under the earlier cursor mapping fail the
-- current gate instead of validating beside corrected output.
function T.superseded_cursor_manifests_fail_the_manifest_gate()
  Assert.equal(
    SummaryAssetSchema.SCHEMA,
    "g4-summary-manifest-v4",
    "the manifest gate carries the corrected cursor schema"
  )
  local ok = pcall(SummaryAssetSchema.assertManifest, { schema = "g4-summary-manifest-v3" })
  Assert.isFalse(ok, "a manifest carrying the earlier cursor pixels never validates")
end

local function battleCacheFs()
  return CacheFs.forVersion("heartgold", FakeCache.new())
end

-- Minimal complete activity records for the current published
-- encounter shape: bug-contest sets and opponents, safari areas and
-- objects, and the one hundred pokeathlon teams, each at the
-- smallest schema-valid size.
local function completeActivityRecords()
  local contestSlot = { species = "EEVEE", minLevel = 1, maxLevel = 1, rate = 1, score = 1 }
  local sets = {}
  for set = 0, 3 do
    sets[set] = {}
    for slot = 1, 10 do
      sets[set][slot] = contestSlot
    end
  end
  local opponents = {}
  for opponent = 0, 9 do
    opponents[opponent] = {}
    for position = 1, 8 do
      opponents[opponent][position] = { species = "EEVEE", score = 1, randmod = 1, national = true, day = 0 }
    end
  end
  local safariSlot = { species = "EEVEE", level = 1, minLevel = 1, maxLevel = 1 }
  local function safariMethods(slotsPerBand)
    local methods = {}
    for _, method in ipairs({ "land", "surf", "oldRod", "goodRod", "superRod" }) do
      methods[method] = {}
      for _, time in ipairs({ "morning", "day", "night" }) do
        local slots = {}
        for position = 1, slotsPerBand do
          slots[position] = safariSlot
        end
        methods[method][time] = slots
      end
    end
    return methods
  end
  local areas = {}
  for areaType = 0, 11 do
    areas[areaType] = { base = safariMethods(10), bonus = safariMethods(0) }
  end
  local objects = {}
  for objectId = 0, 23 do
    objects[objectId] = {
      width = 1,
      height = 1,
      objectType = 0,
      placementRequiresSurf = false,
      modelKey = "saf_go01",
    }
  end
  local teams = {}
  for member = 0, 99 do
    teams[member] = { species = { "EEVEE", "EEVEE", "EEVEE" }, form = 0, nameId = 0, msgId = 0 }
  end
  return {
    bugContest = { context = "bug_contest", sets = sets, opponents = opponents },
    safari = { context = "safari", areas = areas, objects = objects },
    pokeathlonTeams = { teams = teams },
  }
end

local function validBattlePayloads()
  local activity = completeActivityRecords()
  return {
    battleData = {
      schema = BattleDataCache.BATTLE_DATA_SCHEMA,
      version = { id = "test" },
      moves = {},
    },
    trainers = {
      schema = BattleDataCache.TRAINER_SCHEMA,
      version = { id = "test" },
      trainers = {},
      nativeMovementByType = { stationary = 0 },
      fieldMessageBank = 728,
    },
    encounters = {
      schema = BattleDataCache.ENCOUNTER_SCHEMA,
      version = { id = "test" },
      tables = {},
      bugContest = activity.bugContest,
      safari = activity.safari,
      pokeathlonTeams = activity.pokeathlonTeams,
    },
  }
end

-- Runtime loads trust the published schema identity instead of rescanning
-- whole catalogs; full structural rejection stays with explicit readiness.
function T.battle_runtime_loads_skip_full_schema_validation()
  local payloads = validBattlePayloads()
  local c = battleCacheFs()
  c:writeLua(BattleDataCache.battleDataPath(), payloads.battleData)
  c:writeLua(BattleDataCache.trainersPath(), payloads.trainers)
  c:writeLua(BattleDataCache.encountersPath(), payloads.encounters)
  local calls = { battleData = 0, trainers = 0, encounters = 0 }
  local originals = {
    assertBattleData = BattleDataSchema.assertBattleData,
    assertTrainerCatalog = BattleDataSchema.assertTrainerCatalog,
    assertEncounterCatalog = BattleDataSchema.assertEncounterCatalog,
  }
  BattleDataSchema.assertBattleData = function(compiled)
    calls.battleData = calls.battleData + 1
    return originals.assertBattleData(compiled)
  end
  BattleDataSchema.assertTrainerCatalog = function(compiled)
    calls.trainers = calls.trainers + 1
    return originals.assertTrainerCatalog(compiled)
  end
  BattleDataSchema.assertEncounterCatalog = function(compiled)
    calls.encounters = calls.encounters + 1
    return originals.assertEncounterCatalog(compiled)
  end
  local ok, err = pcall(function()
    Assert.deepEqual(BattleDataCache.loadBattleData(c), payloads.battleData, "the published move facts load exactly")
    Assert.deepEqual(BattleDataCache.loadTrainers(c), payloads.trainers, "the published trainer catalog loads exactly")
    Assert.deepEqual(
      BattleDataCache.loadEncounters(c),
      payloads.encounters,
      "the published encounter catalog loads exactly"
    )
    Assert.equal(calls.battleData, 0, "an ordinary battle-data load never rescans the catalog")
    Assert.equal(calls.trainers, 0, "an ordinary trainer load never rescans the catalog")
    Assert.equal(calls.encounters, 0, "an ordinary encounter load never rescans the catalog")
  end)
  BattleDataSchema.assertBattleData = originals.assertBattleData
  BattleDataSchema.assertTrainerCatalog = originals.assertTrainerCatalog
  BattleDataSchema.assertEncounterCatalog = originals.assertEncounterCatalog
  if not ok then
    error(err, 0)
  end
  -- A payload carrying the wrong schema identity still fails at first use.
  local foreign = battleCacheFs()
  foreign:writeLua(BattleDataCache.battleDataPath(), {
    schema = "g4-other-v1",
    version = { id = "test" },
    moves = {},
  })
  local foreignOk = pcall(BattleDataCache.loadBattleData, foreign)
  Assert.isFalse(foreignOk, "a battle payload with the wrong schema never loads")
end

-- Explicit readiness still rejects malformed nested records per family,
-- even when the completion marker matches, and accepts valid payloads.
function T.battle_readiness_rejects_malformed_nested_records()
  local sha = string.rep("c", 40)
  local dep = "readiness-fixture"
  local markers = {
    battleData = BattleDataCache.marker(sha, dep),
    trainers = BattleDataCache.trainersMarker(sha, dep),
    encounters = BattleDataCache.encountersMarker(sha, dep),
  }
  local malformed = {
    battleData = {
      schema = BattleDataCache.BATTLE_DATA_SCHEMA,
      version = { id = "test" },
      moves = { BROKEN = {} },
    },
    trainers = {
      schema = BattleDataCache.TRAINER_SCHEMA,
      version = { id = "test" },
      trainers = { [1] = {} },
    },
    encounters = {
      schema = BattleDataCache.ENCOUNTER_SCHEMA,
      version = { id = "test" },
      tables = { [1] = {} },
    },
  }
  local bad = battleCacheFs()
  bad:writeLua(BattleDataCache.battleDataPath(), malformed.battleData)
  bad:write(BattleDataCache.battleDataMarkerPath(), markers.battleData)
  bad:writeLua(BattleDataCache.trainersPath(), malformed.trainers)
  bad:write(BattleDataCache.trainersMarkerPath(), markers.trainers)
  bad:writeLua(BattleDataCache.encountersPath(), malformed.encounters)
  bad:write(BattleDataCache.encountersMarkerPath(), markers.encounters)
  Assert.isFalse(
    BattleDataCache.isBattleDataReady(bad, markers.battleData),
    "malformed nested move facts fail readiness"
  )
  Assert.isFalse(
    BattleDataCache.isTrainersReady(bad, markers.trainers),
    "malformed nested trainer records fail readiness"
  )
  Assert.isFalse(
    BattleDataCache.isEncountersReady(bad, markers.encounters),
    "malformed nested encounter tables fail readiness"
  )
  local payloads = validBattlePayloads()
  local good = battleCacheFs()
  good:writeLua(BattleDataCache.battleDataPath(), payloads.battleData)
  good:write(BattleDataCache.battleDataMarkerPath(), markers.battleData)
  good:writeLua(BattleDataCache.trainersPath(), payloads.trainers)
  good:write(BattleDataCache.trainersMarkerPath(), markers.trainers)
  good:writeLua(BattleDataCache.encountersPath(), payloads.encounters)
  good:write(BattleDataCache.encountersMarkerPath(), markers.encounters)
  Assert.isTrue(
    BattleDataCache.isBattleDataReady(good, markers.battleData),
    "valid move facts with a matching marker stay ready"
  )
  Assert.isTrue(
    BattleDataCache.isTrainersReady(good, markers.trainers),
    "valid trainer records with a matching marker stay ready"
  )
  Assert.isTrue(
    BattleDataCache.isEncountersReady(good, markers.encounters),
    "valid encounter tables with a matching marker stay ready"
  )
  -- A current-marker catalog missing any mandatory activity dataset
  -- is incomplete and fails readiness (forcing a rebuild) instead of
  -- being admitted and then failing field boot on the strict load.
  for _, missingField in ipairs({ "bugContest", "safari", "pokeathlonTeams" }) do
    local incompleteEncounters = {
      schema = BattleDataCache.ENCOUNTER_SCHEMA,
      version = { id = "test" },
      tables = {},
      bugContest = payloads.encounters.bugContest,
      safari = payloads.encounters.safari,
      pokeathlonTeams = payloads.encounters.pokeathlonTeams,
    }
    incompleteEncounters[missingField] = nil
    local incomplete = battleCacheFs()
    incomplete:writeLua(BattleDataCache.encountersPath(), incompleteEncounters)
    incomplete:write(BattleDataCache.encountersMarkerPath(), markers.encounters)
    Assert.isFalse(
      BattleDataCache.isEncountersReady(incomplete, markers.encounters),
      "a catalog without " .. missingField .. " fails readiness even with a matching marker"
    )
  end
  local unmarked = battleCacheFs()
  unmarked:writeLua(BattleDataCache.battleDataPath(), payloads.battleData)
  unmarked:writeLua(BattleDataCache.trainersPath(), payloads.trainers)
  unmarked:writeLua(BattleDataCache.encountersPath(), payloads.encounters)
  Assert.isFalse(
    BattleDataCache.isBattleDataReady(unmarked, markers.battleData),
    "a missing marker is never ready even when the payload exists"
  )
  Assert.isFalse(
    BattleDataCache.isTrainersReady(unmarked, markers.trainers),
    "a missing trainer marker is never ready even when the payload exists"
  )
  Assert.isFalse(
    BattleDataCache.isEncountersReady(unmarked, markers.encounters),
    "a missing encounter marker is never ready even when the payload exists"
  )
  -- Failed readiness stages nothing: the malformed payload is preserved
  -- verbatim for diagnosis.
  Assert.deepEqual(
    bad:loadLua(BattleDataCache.battleDataPath()),
    malformed.battleData,
    "failed readiness preserves the staged payload"
  )
  Assert.equal(
    bad:read(BattleDataCache.battleDataMarkerPath()),
    markers.battleData,
    "failed readiness preserves the staged marker"
  )
end

-- Safari schema rejects unknown area/object/method/time keys and base
-- slot unlock conditions instead of silently ignoring generated drift.
function T.safari_schema_rejects_extra_entries_and_base_conditions()
  Assert.isTrue(
    BattleDataSchema.assertEncounterCatalog(validBattlePayloads().encounters),
    "the valid synthetic encounter catalog passes"
  )
  local function mutated(mutator)
    local payloads = validBattlePayloads()
    mutator(payloads.encounters.safari)
    return pcall(BattleDataSchema.assertEncounterCatalog, payloads.encounters)
  end
  local cases = {
    {
      "extra area",
      function(safari)
        safari.areas[12] = { base = safari.areas[0].base, bonus = safari.areas[0].bonus }
      end,
    },
    {
      "extra object",
      function(safari)
        safari.objects[24] = safari.objects[0]
      end,
    },
    {
      "base slot unlock conditions",
      function(safari)
        safari.areas[0].base.land.morning[1].requires = { { objectType = 1, level = 1 } }
      end,
    },
    {
      "unknown method key",
      function(safari)
        safari.areas[0].base.rock_smash = safari.areas[0].base.land
      end,
    },
    {
      "unknown time key",
      function(safari)
        safari.areas[0].bonus.land.evening = {}
      end,
    },
  }
  for _, case in ipairs(cases) do
    local ok = mutated(case[2])
    Assert.isFalse(ok, "safari schema rejects " .. case[1])
  end
end

function T.opening_scene_contract_carries_the_current_schema_identity()
  Assert.equal(
    DerivedAssetContract.startupOpeningScene.schema,
    "g4-startup-opening-scene-v13",
    "the opening scene contract carries the current native schema"
  )
  Assert.equal(DerivedAssetContract.startupOpeningScene.tickRate, 30, "the opening scenes run at the retail 30 Hz rate")
end

return { tests = T }
