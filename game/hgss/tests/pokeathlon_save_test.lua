-- Achievements persistence: the current envelope advances with only the
-- new achievements bucket added, every prior balance and bucket intact,
-- the empty bucket is the source empty state, settled state round-trips
-- through strict validation, the source statistic queries and fan-count
-- adjustment follow their native ids and clamps, malformed current state
-- is rejected rather than reset, and the interactive course launch stays
-- unadmitted in the script catalog.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local GameSave = require("libs.hgss.src.save.GameSave")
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

local loadCourseOk, PokeathlonCourse = pcall(require, "libs.hgss.src.field.PokeathlonCourse")
local loadSaveOk, PokeathlonSave = pcall(require, "libs.hgss.src.save.PokeathlonSave")

local function saveModule()
  Assert.isTrue(
    loadSaveOk and PokeathlonSave ~= nil,
    "an achievements owner exists at libs.hgss.src.save.PokeathlonSave owning the persisted bucket"
  )
  return PokeathlonSave
end

local function fieldOf(record, names)
  if type(record) ~= "table" then
    return nil
  end
  for _, name in ipairs(names) do
    if record[name] ~= nil then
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

local function isRefusal(first, second)
  if first == false or first == nil then
    return true
  end
  if type(first) == "table" and (first.ok == false or first.accepted == false or first.refused == true) then
    return true
  end
  return false
end

local function callOk(fn, message)
  local ok, first, second = pcall(fn)
  Assert.isTrue(ok, message .. ": " .. tostring(first))
  Assert.isFalse(isRefusal(first, second) and type(first) ~= "table", message)
  return first, second
end

-- A populated v22 record: coins, athlete points, apricorn stock and the
-- safari bucket all carry state worth preserving verbatim.
local function v22Record()
  local v21 = {
    schema = "g4-game-save-v21",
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
    mart = (function()
      local mart = MartSave.empty()
      mart.schema = "g4-mart-save-v3"
      mart.apricornBallStock = { FAST_BALL = 3 }
      mart.athletePoints = 99
      return mart
    end)(),
  }
  return GameSave.migrateV21(v21)
end

local function newSave(bucket)
  local Save = saveModule()
  local owner = nil
  if type(Save.new) == "function" then
    local ok, built = pcall(Save.new, bucket)
    if ok and type(built) == "table" and type(built.capture) == "function" then
      owner = built
    end
  end
  if owner == nil and type(Save.restore) == "function" then
    local ok, built = pcall(Save.restore, bucket)
    if ok and type(built) == "table" and type(built.capture) == "function" then
      owner = built
    end
  end
  if owner == nil and bucket == nil and type(Save.initial) == "function" then
    local ok, built = pcall(Save.initial)
    if ok and type(built) == "table" and type(built.capture) == "function" then
      owner = built
    end
  end
  Assert.isTrue(owner ~= nil, "the achievements owner restores from a saved bucket")
  return owner
end

local function bucketList(bucket, names)
  local value = fieldOf(bucket, names)
  if type(value) ~= "table" then
    return nil
  end
  local out = {}
  if value[0] ~= nil then
    for index = 0, #value do
      out[#out + 1] = value[index]
    end
    return out
  end
  for index, entry in ipairs(value) do
    out[index] = entry
  end
  return out
end

local function atId(list, nativeId)
  if type(list) ~= "table" then
    return nil
  end
  if list[0] == nil then
    return list[nativeId + 1]
  end
  return list[nativeId]
end

local function assertEmptyBucket(bucket)
  Assert.isTrue(type(bucket) == "table", "the migrated record adds the achievements bucket")
  Assert.equal(bucket.schema, "g4-pokeathlon-v1", "the achievements bucket carries its schema")
  local records = bucketList(bucket, { "courseRecords", "bestRecords", "records", "courses" })
  Assert.isTrue(type(records) == "table" and #records == 5, "the bucket opens with five course records")
  for courseId = 0, 4 do
    local record = atId(records, courseId)
    Assert.isTrue(type(record) == "table", "course record " .. courseId .. " exists empty")
    local total = fieldOf(record, { "totalPoints", "total", "score" })
    Assert.isTrue(total == nil or total == 0, "course record " .. courseId .. " opens with no total")
  end
  local events = bucketList(bucket, { "eventRecords", "recordsSolo", "soloEventRecords", "events" })
  Assert.isTrue(type(events) == "table" and #events == 10, "the bucket opens with ten event records")
  for eventId = 0, 9 do
    local record = atId(events, eventId)
    Assert.isTrue(type(record) == "table", "event record " .. eventId .. " exists empty")
    local entries = fieldOf(record, { "entries", "top", "ranking", "topFive" })
    if type(entries) == "table" then
      for _, entry in ipairs(entries) do
        local score = fieldOf(entry, { "score", "rawScore", "value" })
        Assert.isTrue(
          score == nil or score == 65535,
          "event record " .. eventId .. " opens with the no-record sentinel"
        )
      end
    end
    local plays = fieldOf(record, { "timesPlayed", "plays", "times" })
    Assert.isTrue(plays == nil or plays == 0, "event record " .. eventId .. " opens unplayed")
  end
  local stats = fieldOf(bucket, { "statistics", "stats" })
  Assert.isTrue(type(stats) == "table", "the bucket opens with the source statistics")
  for _, name in ipairs({
    "playTime",
    "coursesJoined",
    "courseFirstPlaces",
    "courseLastPlaces",
    "bonusesEarned",
    "monInstructions",
    "monFailures",
    "monJumps",
    "monPointsEarned",
    "monTackles",
    "monFalls",
    "monDashes",
    "monSwitches",
    "monSelfImpedes",
    "linkCoursesJoined",
    "linkCourseFirstPlaces",
    "linkCourseLastPlaces",
    "eventLastPlaces",
    "fanCount",
  }) do
    Assert.equal(stats[name], 0, "statistic " .. name .. " opens at zero")
  end
  Assert.isTrue(type(stats.eventFirstPlaces) == "table", "the statistics open with per-event first places")
  for index = 0, 9 do
    local key = stats.eventFirstPlaces[0] ~= nil and index or index + 1
    Assert.equal(stats.eventFirstPlaces[key], 0, "event first places open at zero")
  end
end

-- The migration step into the new schema exists, adds only the
-- achievements bucket in its source empty state, and leaves every prior
-- bucket, balance and identity untouched.
function T.v22_record_migrates_with_only_the_achievements_bucket_added()
  local input = v22Record()
  Assert.equal(input.schema, "g4-game-save-v22", "the fixture is the current predecessor envelope")
  Assert.isTrue(
    type(GameSave.migrateV22) == "function",
    "a v22-to-v23 migration step exists adding the achievements bucket"
  )
  Assert.equal(GameSave.SCHEMA, "g4-game-save-v23", "the current save schema advances exactly once")

  local before = deepCopy(input)
  local migrated = GameSave.migrateV22(input)
  Assert.equal(migrated.schema, "g4-game-save-v23", "the migrated record carries the new schema")
  Assert.deepEqual(input, before, "migration never mutates the source record")
  Assert.isNil(input.pokeathlon, "the source record gains no achievements bucket")
  Assert.equal(migrated.saveId, input.saveId, "the save identity survives migration")
  Assert.equal(migrated.versionId, input.versionId, "the game identity survives migration")
  Assert.deepEqual(migrated.playerData, input.playerData, "profile, coins and options survive migration")
  Assert.deepEqual(migrated.mart, input.mart, "athlete points, stock and mixer state survive migration")
  Assert.equal(migrated.mart.athletePoints, 99, "the athlete balance survives migration")
  Assert.deepEqual(migrated.mons, input.mons, "the roster bucket survives migration")
  Assert.deepEqual(migrated.bag, input.bag, "the bag bucket survives migration")
  Assert.deepEqual(migrated.world, input.world, "world flags survive migration")
  Assert.deepEqual(migrated.safari, input.safari, "the safari bucket survives migration")

  assertEmptyBucket(migrated.pokeathlon)
  local Save = saveModule()
  if type(Save.validate) == "function" then
    Assert.deepEqual(Save.validate(migrated.pokeathlon), migrated.pokeathlon, "the migrated bucket validates to itself")
  end
  Assert.notNil(GameSave.normalize(migrated), "the migrated record normalizes under the new schema")
  local normalized = assert(GameSave.normalize(input))
  Assert.equal(normalized.schema, "g4-game-save-v23", "normalization chains the predecessor envelope forward")
  Assert.deepEqual(normalized.pokeathlon, migrated.pokeathlon, "normalization installs the same empty achievements")
  Assert.deepEqual(normalized.safari, input.safari, "normalization keeps the safari bucket")
end

local function zeroStream()
  local stream = { count = 0 }
  local function draw()
    stream.count = stream.count + 1
    return 0
  end
  stream.nextU16 = function(_, _)
    return draw()
  end
  return stream
end

local function makeService()
  local catalog = CatalogFixture.makeCatalog()
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xC0040001):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0xC0040002, catalog)
  for _, species in ipairs({ "CHIKORITA", "TOTODILE", "EEVEE" }) do
    local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = 9 }))
    Assert.isTrue(service:addMon(mon), "fixture mon joins the party")
  end
  return service
end

local function makeMart(balance)
  local root = ItemFixture.buildAssetRoot()
  local itemCatalog = ItemCatalog.new(root)
  local bag = HgssBagService.new({ catalog = itemCatalog, bag = BagSave.empty() })
  local cards = {}
  for index = 0, 26 do
    cards["CARD_" .. index] = { itemKey = "ITEM_" .. (index + 30), ownershipIndex = index }
  end
  local bucket = MartSave.empty()
  bucket.athletePoints = balance
  return MartService.new({
    profile = { money = 1000, badges = {}, nationalDex = false },
    bag = bag,
    itemCatalog = itemCatalog,
    catalog = {
      cards = cards,
      apricorns = {
        RED_APRICORN = "red",
        BLUE_APRICORN = "blue",
        YELLOW_APRICORN = "yellow",
        GREEN_APRICORN = "green",
        PINK_APRICORN = "pink",
        WHITE_APRICORN = "white",
        BLACK_APRICORN = "black",
      },
      seals = { SEAL_A = { displayItemKey = "ITEM_0", description = "A" } },
    },
    bucket = bucket,
  })
end

local function winningResult(service)
  Assert.isTrue(loadCourseOk and PokeathlonCourse ~= nil, "a solo course owner produces a result to settle")
  local pool = { "CHIKORITA", "TOTODILE", "EEVEE", "PICHU", "SHEDINJA" }
  local teams = {}
  for member = 0, 99 do
    local bounds, base = {}, {}
    for _, stat in ipairs({ "power", "stamina", "skill", "jump", "speed" }) do
      bounds[stat] = { base = 5, min = 0, max = 9 }
      base[stat] = 5
    end
    teams[member] = {
      species = { pool[member % 5 + 1], pool[(member + 1) % 5 + 1], pool[(member + 2) % 5 + 1] },
      form = 0,
      base = base,
      performance = bounds,
    }
  end
  local course = callOk(function()
    return PokeathlonCourse.new({
      mons = service,
      courseId = 0,
      selectedSlots = { 0, 1, 2 },
      dayOfMonth = 13,
      stream = zeroStream(),
      teams = teams,
      supreme = false,
    })
  end, "a course admits to settle into the bucket")
  local counters = {}
  for participant = 1, 4 do
    counters[participant] = {}
    for mon = 1, 3 do
      counters[participant][mon] = {
        failures = 0,
        jumps = 0,
        points = 0,
        tackles = 0,
        falls = 0,
        dashes = 0,
        switches = 0,
        selfImpedes = 0,
      }
    end
  end
  counters[1][1].jumps = 3
  counters[1][1].points = 5
  local emptyCounters = {}
  for participant = 1, 4 do
    emptyCounters[participant] = {}
    for mon = 1, 3 do
      emptyCounters[participant][mon] = {
        failures = 0,
        jumps = 0,
        points = 0,
        tackles = 0,
        falls = 0,
        dashes = 0,
        switches = 0,
        selfImpedes = 0,
      }
    end
  end
  for _, round in ipairs({
    { eventId = 0, scores = { 3000, 3450, 6900, 1725 } },
    { eventId = 1, scores = { 30, 10, 20, 0 } },
    { eventId = 6, scores = { 20480, 12288, 10240, 0 } },
  }) do
    callOk(function()
      return course:acceptRoundResult(round.eventId, {
        scores = round.scores,
        counters = round.eventId == 0 and counters or emptyCounters,
        instructions = round.eventId == 0 and 2 or 0,
      })
    end, "round accepted for the saved settlement")
  end
  return callOk(function()
    return course:result()
  end, "the course completes for the saved settlement")
end

local function publishPrep(preparation)
  if type(preparation) ~= "table" or type(preparation.publish) ~= "function" then
    return false
  end
  local ok, published = pcall(preparation.publish)
  return ok and published ~= false
end

local function settleWinning(save, mart, flags, result)
  local prep = callOk(function()
    return save:prepareSettlement(result)
  end, "the result stages into the achievements owner")
  local total = fieldOf(result, { "totalPoints", "total", "playerTotal", "points", "award" })
  Assert.isTrue(type(total) == "number", "the result carries its total")
  local award = callOk(function()
    return mart:prepareAthletePointsAward(total)
  end, "the wallet stages the award")
  Assert.isTrue(publishPrep(prep), "the achievements publish")
  Assert.isTrue(publishPrep(award), "the award publishes")
  local writes = fieldOf(prep, { "flagWrites", "flags", "milestoneFlags", "flagIds" })
  if type(writes) == "table" then
    for _, write in ipairs(writes) do
      local flagId = type(write) == "table" and fieldOf(write, { "flag", "flagId", "id" }) or write
      if type(flagId) == "number" then
        flags:setFlag(flagId)
      end
    end
  end
end

local function statQuery(save, statId)
  for _, name in ipairs({ "stat", "statistic", "getStat", "queryStat", "readStat", "pokeathlonStat" }) do
    if type(save[name]) == "function" then
      local ok, value = pcall(function()
        return save[name](save, statId)
      end)
      if ok and type(value) == "number" then
        return value
      end
      Assert.isTrue(ok, "the statistic query for id " .. statId .. " runs: " .. tostring(value))
    end
  end
  Assert.isTrue(false, "the achievements owner answers source statistic queries by native id")
end

local function adjustFanCount(save, amount, subtract)
  for _, name in ipairs({ "adjustFanCount" }) do
    if type(save[name]) == "function" then
      return callOk(function()
        return save[name](save, amount, subtract)
      end, "the fan count adjusts by the source amount")
    end
  end
  if type(save.addFanCount) == "function" and subtract == false then
    return callOk(function()
      return save:addFanCount(amount)
    end, "the fan count adjusts by the source amount")
  end
  if type(save.subtractFanCount) == "function" and subtract == true then
    return callOk(function()
      return save:subtractFanCount(amount)
    end, "the fan count adjusts by the source amount")
  end
  Assert.isTrue(false, "the achievements owner adjusts the fan count the source way")
end

-- Settled state survives a capture, strict validation and a restore, and
-- the statistic ids answer exactly as the source command maps them,
-- clamped to the source result width.
function T.settled_state_round_trips_and_statistic_queries_follow_source_ids()
  saveModule()
  local service = makeService()
  local save = newSave()
  local mart = makeMart(0)
  local flags = FieldEventState.new()
  settleWinning(save, mart, flags, winningResult(service))

  local captured = save:capture()
  local Save = saveModule()
  if type(Save.validate) == "function" then
    Assert.deepEqual(Save.validate(captured), captured, "the captured bucket validates to itself")
  end
  local restored = newSave(deepCopy(captured))
  Assert.deepEqual(restored:capture(), captured, "the restored owner captures the same bucket")
  local statsBucket = fieldOf(captured, { "statistics", "stats" })
  Assert.isTrue(type(statsBucket) == "table", "the captured bucket carries its statistics")
  statsBucket.coursesJoined = 70000
  restored = newSave(captured)

  local restoredStats = fieldOf(restored:capture(), { "statistics", "stats" })
  Assert.isTrue(type(restoredStats) == "table", "the restored bucket carries its statistics")
  local firstPlaces = restoredStats.eventFirstPlaces
  local base = firstPlaces[0] ~= nil and 0 or 1
  local expected = {
    [0] = 0,
    [1] = 1,
    [6] = 1,
    [10] = 1,
    [11] = 0,
    [12] = 65535,
    [13] = 2,
    [14] = 3,
    [15] = 0,
    [16] = 0,
    [17] = 0,
    [18] = 0,
    [99] = 0,
  }
  for statId, wanted in pairs(expected) do
    Assert.equal(statQuery(restored, statId), wanted, "statistic id " .. statId .. " answers its source value")
  end

  adjustFanCount(restored, 5, false)
  Assert.equal(statQuery(restored, 11), 5, "the fan count rises by the adjusted amount")
  adjustFanCount(restored, 2, true)
  Assert.equal(statQuery(restored, 11), 3, "the fan count falls by the adjusted amount")
  adjustFanCount(restored, 65535, false)
  Assert.equal(statQuery(restored, 11), 65535, "the fan count saturates at the source width")
  adjustFanCount(restored, 65535, true)
  Assert.equal(statQuery(restored, 11), 0, "the fan count floors at zero")
end

-- Malformed current state is rejected by the bucket owner instead of
-- being repaired into plausible achievements.
function T.malformed_achievements_bucket_is_rejected_not_reset()
  local Save = saveModule()
  Assert.isTrue(type(GameSave.migrateV22) == "function", "a v22-to-v23 migration step exists for the malformed cases")
  local migrated = GameSave.migrateV22(v22Record())
  local function rejected(mutate, message)
    local bucket = deepCopy(migrated.pokeathlon)
    mutate(bucket)
    local refused = false
    if type(Save.validate) == "function" then
      local ok, canonical = pcall(Save.validate, bucket)
      refused = (not ok) or canonical == nil
    end
    if not refused then
      local ok, owner = pcall(function()
        return newSave(deepCopy(bucket))
      end)
      refused = (not ok) or owner == nil
      if ok and owner ~= nil then
        local _, captured = pcall(function()
          return owner:capture()
        end)
        refused = captured == nil
      end
    end
    Assert.isTrue(refused == true, message)
  end
  rejected(function(bucket)
    bucket.schema = "g4-pokeathlon-v99"
  end, "a bucket with a foreign schema is rejected")
  rejected(function(bucket)
    local stats = fieldOf(bucket, { "statistics", "stats" })
    Assert.isTrue(type(stats) == "table", "the bucket carries its statistics")
    stats.coursesJoined = -1
  end, "a negative statistic is rejected")
  rejected(function(bucket)
    local stats = fieldOf(bucket, { "statistics", "stats" })
    Assert.isTrue(type(stats) == "table", "the bucket carries its statistics")
    stats.fanCount = 1.5
  end, "a fractional statistic is rejected")
end

-- The interactive course and its records presentation are not admitted:
-- the launch commands stay unadmitted in the script catalog rather than
-- succeeding without the application behind them.
function T.course_launch_commands_stay_unadmitted()
  local ScriptCommands = require("romdump.src.catalog.hgss.script_commands")
  local byOpcode = ScriptCommands.byOpcode or ScriptCommands
  for _, opcode in ipairs({ 611, 712, 743, 744 }) do
    local entry = byOpcode[opcode]
    Assert.isTrue(
      entry == nil or entry.disposition ~= "supported",
      "opcode " .. opcode .. " is not admitted without its application"
    )
  end
end

return { tests = T }
