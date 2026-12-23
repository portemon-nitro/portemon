-- Persisted berry pot bucket: exact shape, detached copies, strict
-- rejection of malformed present state, and capture/restore round trips
-- through the live owner with the real Bag and stats owners.

local Assert = require("tests.support.Assert")
local GameSave = require("libs.hgss.src.save.GameSave")
local GameStats = require("libs.hgss.src.mons.GameStats")
local GameStatsSave = require("libs.hgss.src.save.GameStatsSave")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local ItemFixture = require("libs.items.tests.item_fixture")

local T = {}

local function berryPotsSaveModule()
  local ok, module = pcall(require, "libs.hgss.src.save.BerryPotsSave")
  if not ok then
    error("the berry pot save bucket owner is missing", 2)
  end
  return module
end

local function berryPotsModule()
  local ok, module = pcall(require, "libs.hgss.src.field.BerryPots")
  if not ok then
    error("the berry pot domain owner is missing", 2)
  end
  return module
end

local BASE_SECONDS = 63844718400

local function clearedPot(mulchKey, moisture)
  return {
    berryKey = false,
    stage = 0,
    minutesToNextStage = 0,
    drainMinutes = 0,
    yield = 0,
    regrowthCount = 0,
    moisture = moisture or 0,
    health = 0,
    mulchKey = mulchKey or false,
  }
end

local function potRecord(overrides)
  local pot = clearedPot()
  for key, value in pairs(overrides) do
    pot[key] = value
  end
  return pot
end

local function initialRecord()
  return {
    schema = "hgss-berry-pots-v1",
    stateVersion = 1,
    lastRtcSeconds = false,
    pots = { clearedPot(), clearedPot(), clearedPot(), clearedPot() },
  }
end

-- A shape-valid record with an initialized reference and mixed pots. Keys
-- are resolved through the synthetic catalog exactly as production does.
local function mixedRecord(catalog)
  local cheri = catalog:itemKeyByNativeId(149)
  local pomeg = catalog:itemKeyByNativeId(169)
  local growthMulch = catalog:itemKeyByNativeId(95)
  local gooeyMulch = catalog:itemKeyByNativeId(98)
  return {
    schema = "hgss-berry-pots-v1",
    stateVersion = 1,
    lastRtcSeconds = BASE_SECONDS,
    pots = {
      potRecord({
        berryKey = cheri,
        stage = 1,
        minutesToNextStage = 135,
        drainMinutes = 30,
        moisture = 85,
        health = 5,
        mulchKey = growthMulch,
      }),
      clearedPot(gooeyMulch, 100),
      potRecord({
        berryKey = pomeg,
        stage = 5,
        minutesToNextStage = 480,
        drainMinutes = 12,
        yield = 10,
        regrowthCount = 3,
        moisture = 30,
        health = 5,
      }),
      clearedPot(),
    },
  }
end

local function deepCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local copy = {}
  for key, child in pairs(value) do
    copy[key] = deepCopy(child)
  end
  return copy
end

-- Bucket normalization may raise a structured error or report one beside a
-- nil result, following the neighboring save owners; both are rejection.
local function normalizeRejected(record)
  local ok, result = pcall(berryPotsSaveModule().normalize, record)
  if ok then
    Assert.isNil(result, "malformed bucket normalizes to no record")
  end
end

local function normalizeAccepted(record)
  local ok, result = pcall(berryPotsSaveModule().normalize, record)
  Assert.isTrue(ok, "valid bucket normalizes: " .. tostring(result))
  Assert.notNil(result)
  return result
end

function T.initial_bucket_is_four_cleared_pots_without_a_reference()
  local initial = berryPotsSaveModule().initial()
  Assert.deepEqual(initial, initialRecord())
  Assert.isFalse(initial.pots[1] == initial.pots[2], "cleared pots never share one table")
  initial.pots[1].moisture = 100
  Assert.equal(initial.pots[2].moisture, 0, "editing one cleared pot leaves its siblings alone")
  local again = berryPotsSaveModule().initial()
  Assert.deepEqual(again, initialRecord(), "each initial call builds fresh pots")
end

function T.normalize_detaches_the_bucket_in_both_directions()
  local catalog = ItemFixture.makeCatalog()
  local source = mixedRecord(catalog)
  local normalized = normalizeAccepted(source)
  Assert.deepEqual(normalized, source)
  source.pots[1].moisture = 1
  source.pots[3].yield = 2
  Assert.equal(normalized.pots[1].moisture, 85, "later edits to the source never reach the normalized copy")
  Assert.equal(normalized.pots[3].yield, 10)
  normalized.pots[1].stage = 5
  Assert.equal(source.pots[1].stage, 1, "edits to the copy never reach the source")
end

function T.normalize_rejects_malformed_present_buckets()
  local catalog = ItemFixture.makeCatalog()
  local cases = {
    function(record)
      record.schema = "hgss-berry-pots-v2"
    end,
    function(record)
      record.stateVersion = 2
    end,
    function(record)
      record.extra = true
    end,
    function(record)
      record.pots = nil
    end,
    function(record)
      record.pots = { record.pots[1], record.pots[2], record.pots[3] }
    end,
    function(record)
      record.pots[5] = clearedPot()
    end,
    function(record)
      record.pots[2] = nil
    end,
    function(record)
      record.pots[1].extra = true
    end,
    function(record)
      record.pots[1].health = nil
    end,
    function(record)
      record.pots[1].minutesToNextStage = 1.5
    end,
    function(record)
      record.pots[1].minutesToNextStage = 0
    end,
    function(record)
      record.pots[1].minutesToNextStage = 8641
    end,
    function(record)
      record.pots[1].drainMinutes = 60
    end,
    function(record)
      record.pots[1].moisture = 101
    end,
    function(record)
      record.pots[1].moisture = -1
    end,
    function(record)
      record.pots[1].health = 6
    end,
    function(record)
      record.pots[1].yield = 3
    end,
    function(record)
      record.pots[1].regrowthCount = 1
    end,
    function(record)
      record.pots[1].stage = 6
    end,
    function(record)
      record.pots[1].berryKey = false
    end,
    function(record)
      record.pots[4].berryKey = record.pots[1].berryKey
    end,
    function(record)
      record.pots[4].minutesToNextStage = 10
    end,
    function(record)
      record.pots[4].moisture = 100
      record.pots[4].health = 1
    end,
    function(record)
      record.pots[3].yield = 1
    end,
    function(record)
      record.pots[3].yield = 16
    end,
    function(record)
      record.pots[3].regrowthCount = 10
    end,
    function(record)
      record.pots[1].mulchKey = 95
    end,
    function(record)
      record.pots[1].berryKey = 149
    end,
    function(record)
      record.lastRtcSeconds = -1
    end,
    function(record)
      record.lastRtcSeconds = 1.5
    end,
    function(record)
      record.lastRtcSeconds = nil
    end,
  }
  for index, damage in ipairs(cases) do
    local record = mixedRecord(catalog)
    damage(record)
    normalizeRejected(record)
    Assert.equal(index > 0, true, "case " .. index .. " ran")
  end
  normalizeRejected("not a record")
  normalizeRejected(nil)
end

function T.uninitialized_reference_only_admits_entirely_cleared_pots()
  local catalog = ItemFixture.makeCatalog()
  local untouched = mixedRecord(catalog)
  untouched.pots = { clearedPot(), clearedPot(), clearedPot(), clearedPot() }
  untouched.lastRtcSeconds = false
  Assert.deepEqual(normalizeAccepted(untouched), untouched)

  local watered = deepCopy(untouched)
  watered.pots[2].moisture = 100
  normalizeRejected(watered)

  local mulched = deepCopy(untouched)
  mulched.pots[3].mulchKey = catalog:itemKeyByNativeId(97)
  normalizeRejected(mulched)
end

function T.gooey_mulch_admits_the_longer_regrowth_range()
  local catalog = ItemFixture.makeCatalog()
  local record = mixedRecord(catalog)
  record.pots[3].regrowthCount = 14
  record.pots[3].mulchKey = catalog:itemKeyByNativeId(98)
  Assert.deepEqual(normalizeAccepted(record), record, "Gooey pots may carry fourteen regrowths")
  record.pots[3].regrowthCount = 15
  normalizeRejected(record)
end

function T.capture_and_restore_round_trip_every_field_without_sampling_time()
  local catalog = ItemFixture.makeCatalog()
  local record = mixedRecord(catalog)
  local bag = HgssBagService.new({ catalog = catalog })
  local stats = GameStats.new({ species = { CHIKORITA = true } })
  local pots = berryPotsModule().new(deepCopy(record), bag, stats)
  local captured = pots:capture()
  Assert.deepEqual(captured, record, "capture republishes the restored record exactly")

  captured.pots[1].stage = 5
  captured.pots[2].moisture = 0
  Assert.deepEqual(pots:capture(), record, "editing a capture never reaches the live pots")

  local restored = berryPotsModule().new(
    pots:capture(),
    HgssBagService.new({ catalog = catalog }),
    GameStats.new({ species = { CHIKORITA = true } })
  )
  Assert.deepEqual(restored:capture(), record, "a second lifetime restores the same nine fields and reference")
  Assert.equal(restored:capture().lastRtcSeconds, BASE_SECONDS, "restore samples no clock")
end

function T.construction_rejects_keys_outside_the_catalog_membership()
  local catalog = ItemFixture.makeCatalog()
  local bag = HgssBagService.new({ catalog = catalog })
  local function stats()
    return GameStats.new({ species = { CHIKORITA = true } })
  end
  local cheri = catalog:itemKeyByNativeId(149)
  local rootFossil = catalog:itemKeyByNativeId(99)

  local unknownBerry = mixedRecord(catalog)
  unknownBerry.pots[1].berryKey = "NOT_A_BERRY"
  Assert.notNil(normalizeAccepted(unknownBerry), "shape alone admits any berry key string")
  Assert.throws(function()
    berryPotsModule().new(unknownBerry, bag, stats())
  end, "construction resolves berry membership through the catalog")

  local fossilBerry = mixedRecord(catalog)
  fossilBerry.pots[1].berryKey = rootFossil
  Assert.throws(function()
    berryPotsModule().new(fossilBerry, bag, stats())
  end, "a non-berry item never plants")

  local berryMulch = mixedRecord(catalog)
  berryMulch.pots[2].mulchKey = cheri
  Assert.throws(function()
    berryPotsModule().new(berryMulch, bag, stats())
  end, "a berry never mulches")

  local fossilMulch = mixedRecord(catalog)
  fossilMulch.pots[2].mulchKey = rootFossil
  Assert.throws(function()
    berryPotsModule().new(fossilMulch, bag, stats())
  end, "a non-mulch item never mulches")

  Assert.throws(function()
    berryPotsModule().new(nil, bag, stats())
  end, "a missing current bucket never restores as empty pots")
end

function T.stats_bucket_round_trips_the_planted_count()
  local bucket = GameStatsSave.initial()
  bucket.uniqueCaught = { "CHIKORITA" }
  bucket.uniqueTotal = 1
  bucket.score = 40
  bucket.berriesPlanted = 13
  local owner = GameStats.restore(bucket, { species = { CHIKORITA = true } })
  Assert.equal(owner:bucket().berriesPlanted, 13)
  Assert.equal(owner:berriesPlanted(), 13)
  Assert.equal(owner:score(), 40, "the planted count rides beside the preserved score")
  local restored = GameStats.restore(owner:bucket(), { species = { CHIKORITA = true } })
  Assert.equal(restored:bucket().berriesPlanted, 13, "the planted count survives a second restore")
end

function T.current_envelope_carries_the_bucket_through_normalization()
  local catalog = ItemFixture.makeCatalog()
  local record = {
    schema = GameSave.SCHEMA,
    saveId = "save-00000001",
    versionId = "heartgold",
    berryPots = mixedRecord(catalog),
  }
  local normalized = assert(GameSave.normalize(record))
  Assert.equal(normalized.schema, GameSave.SCHEMA)
  Assert.deepEqual(normalized.berryPots, record.berryPots, "the envelope preserves the pot bucket")
end

return { tests = T }
