-- Solo course settlement: one completed course publishes its
-- achievements, athlete points and milestone flags exactly once through
-- the real save and wallet owners. A win medals each winning species,
-- records only strictly better course totals, updates the event top
-- lists, bests and statistics, and raises the source milestone flags as
-- their predicates become true; a loss still pays its points without
-- medals or a course record. Stale preparations and a live shop session
-- refuse without partial publication.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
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

local COURSES = {
  [0] = { 0, 1, 6 },
  [1] = { 3, 2, 9 },
  [2] = { 8, 9, 1 },
  [3] = { 7, 6, 3 },
  [4] = { 5, 4, 0 },
}

local FLAG_ALL_COURSE_RECORDS = 239
local FLAG_ALL_MEDALS_FOR_SPECIES = 240
local FLAG_ALL_EVENT_TARGETS = 241

local function courseModule()
  Assert.isTrue(
    loadCourseOk and PokeathlonCourse ~= nil,
    "a solo course owner exists at libs.hgss.src.field.PokeathlonCourse producing settled results"
  )
  return PokeathlonCourse
end

local function saveModule()
  Assert.isTrue(
    loadSaveOk and PokeathlonSave ~= nil,
    "an achievements owner exists at libs.hgss.src.save.PokeathlonSave holding medals, records, statistics and settlement"
  )
  return PokeathlonSave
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
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xC0030001):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0xC0030002, catalog)
  for _, species in ipairs({ "CHIKORITA", "TOTODILE", "EEVEE" }) do
    local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = 9 }))
    Assert.isTrue(service:addMon(mon), "fixture mon joins the party")
  end
  return service
end

local SPECIES_POOL = { "CHIKORITA", "TOTODILE", "EEVEE", "PICHU", "SHEDINJA" }

local function makeTeams(baseValue)
  local teams = {}
  for member = 0, 99 do
    local bounds, base = {}, {}
    for _, stat in ipairs({ "power", "stamina", "skill", "jump", "speed" }) do
      bounds[stat] = { base = baseValue, min = 0, max = 9 }
      base[stat] = baseValue
    end
    teams[member] = {
      species = {
        SPECIES_POOL[member % 5 + 1],
        SPECIES_POOL[(member + 1) % 5 + 1],
        SPECIES_POOL[(member + 2) % 5 + 1],
      },
      form = 0,
      base = base,
      performance = bounds,
    }
  end
  return teams
end

local function zeroCounters()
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
  return counters
end

---@param service table
---@param courseId integer
---@param scoresByEvent table<integer, integer[]>
---@param countersByEvent table<integer, table>|nil
---@param instructionsByEvent table<integer, integer>|nil
---@return table result the completed course result
local function completedResult(service, courseId, scoresByEvent, countersByEvent, instructionsByEvent)
  local Course = courseModule()
  local teams = makeTeams(5)
  local course = callOk(function()
    return Course.new({
      mons = service,
      courseId = courseId,
      selectedSlots = { 0, 1, 2 },
      dayOfMonth = 13,
      stream = zeroStream(),
      teams = teams,
      supreme = false,
    })
  end, "a course admits for settlement")
  for _, eventId in ipairs(COURSES[courseId]) do
    local counters = countersByEvent and countersByEvent[eventId] or zeroCounters()
    local instructions = instructionsByEvent and instructionsByEvent[eventId] or 0
    callOk(function()
      return course:acceptRoundResult(eventId, {
        scores = scoresByEvent[eventId],
        counters = counters,
        instructions = instructions,
      })
    end, "round result accepted for event " .. eventId)
  end
  return callOk(function()
    return course:result()
  end, "the completed course result settles")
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
  local service = MartService.new({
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
  return service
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

local function captureOf(save)
  Assert.isTrue(type(save.capture) == "function", "the achievements owner captures its bucket")
  return save:capture()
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

local function resultTotalOf(result)
  local total = fieldOf(result, { "totalPoints", "total", "playerTotal", "points", "award" })
  Assert.isTrue(type(total) == "number", "the course result carries its source total")
  return total
end

local function publishPrep(preparation)
  if type(preparation) ~= "table" or type(preparation.publish) ~= "function" then
    return false
  end
  local ok, published = pcall(preparation.publish)
  return ok and published ~= false
end

-- Settle through the staged preparation: the achievements candidate and
-- the wallet candidate are both prepared and current-checked before
-- either publishes, then the milestone flag writes apply.
local function settle(save, mart, flags, result)
  local prep = callOk(function()
    return save:prepareSettlement(result)
  end, "the completed result stages a settlement")
  Assert.isTrue(type(prep) == "table", "settlement staging returns a preparation")
  Assert.isTrue(
    type(mart.prepareAthletePointsAward) == "function",
    "the wallet stages an award through MartService:prepareAthletePointsAward"
  )
  local amount = resultTotalOf(result)
  local award = callOk(function()
    return mart:prepareAthletePointsAward(amount)
  end, "the wallet stages the course award")
  Assert.isTrue(type(award) == "table", "the wallet award staging returns a preparation")
  if type(prep.isCurrent) == "function" then
    Assert.isTrue(prep:isCurrent(), "the settlement preparation is current before publication")
  end
  if type(award.isCurrent) == "function" then
    Assert.isTrue(award:isCurrent(), "the wallet preparation is current before publication")
  end
  Assert.isTrue(publishPrep(prep), "the achievements publish exactly once")
  Assert.isTrue(publishPrep(award), "the wallet award publishes exactly once")
  local writes = fieldOf(prep, { "flagWrites", "flags", "milestoneFlags", "flagIds" })
  if type(writes) == "table" then
    for _, write in ipairs(writes) do
      local flagId = type(write) == "table" and fieldOf(write, { "flag", "flagId", "id" }) or write
      if type(flagId) == "number" then
        flags:setFlag(flagId)
      end
    end
  end
  return prep, award
end

local function settleIfPossible(save, mart, flags, result)
  local ok, prep, award = pcall(settle, save, mart, flags, result)
  return ok, prep, award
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

local function medalFor(save, bucket, speciesKey, courseId)
  for _, name in ipairs({ "hasMedal", "monHasMedal", "medalFor", "speciesHasMedal" }) do
    if type(save[name]) == "function" then
      local ok, value = pcall(function()
        return save[name](save, speciesKey, courseId)
      end)
      if ok and type(value) == "boolean" then
        return value
      end
    end
  end
  local medals = fieldOf(bucket, { "medals", "speciesMedals", "monMedals", "medalsBySpecies" })
  local held = type(medals) == "table" and (medals[speciesKey] or medals[speciesKey:lower()]) or nil
  if type(held) == "number" then
    return math.floor(held / (2 ^ courseId)) % 2 == 1
  end
  if type(held) == "boolean" then
    return held
  end
  if type(held) == "table" then
    if held[courseId] == true or held[tostring(courseId)] == true then
      return true
    end
    for _, entry in ipairs(held) do
      if entry == courseId then
        return true
      end
      local courseNames = { "speed", "power", "skill", "stamina", "jump" }
      if type(entry) == "string" and entry:lower():find(courseNames[courseId + 1], 1, true) then
        return true
      end
      if type(entry) == "table" and fieldOf(entry, { "courseId", "course", "id" }) == courseId then
        return true
      end
    end
  end
  return false
end

local function courseRecordOf(bucket, courseId)
  local records = bucketList(bucket, { "courseRecords", "bestRecords", "records", "courses" })
  local record = atId(records, courseId)
  if record == nil and type(bucket.courseRecords) == "table" then
    record = bucket.courseRecords[courseId] or bucket.courseRecords[courseId + 1]
  end
  return record
end

local function eventRecordOf(bucket, eventId)
  local records = bucketList(bucket, { "eventRecords", "recordsSolo", "soloEventRecords", "events" })
  local record = atId(records, eventId)
  if record ~= nil then
    return record
  end
  if type(bucket.eventRecords) == "table" then
    return bucket.eventRecords[eventId] or bucket.eventRecords[eventId + 1]
  end
  return nil
end

local function topEntriesOf(record)
  local entries = fieldOf(record, { "entries", "top", "ranking", "topFive" })
  if type(entries) ~= "table" then
    return {}
  end
  local out = {}
  for index, entry in ipairs(entries) do
    out[index] = entry
  end
  return out
end

local function entryScoreOf(entry)
  return fieldOf(entry, { "score", "rawScore", "value" })
end

local function entrySpeciesOf(entry)
  local team = fieldOf(entry, { "team", "mons", "species" })
  if type(team) ~= "table" then
    return {}
  end
  local nativeByKey = { CHIKORITA = 152, TOTODILE = 158, EEVEE = 133, PICHU = 172, SHEDINJA = 292 }
  local out = {}
  for seat = 1, 3 do
    local item = team[seat]
    if type(item) == "table" then
      out[seat] = item.species or item.key
    elseif type(item) == "number" then
      if item > 1023 then
        local nativeId = item % 1024
        for key, id in pairs(nativeByKey) do
          if id == nativeId then
            out[seat] = key
          end
        end
        out[seat] = out[seat] or nativeId
      else
        out[seat] = item
      end
    else
      out[seat] = item
    end
  end
  return out
end

local function normalizeSpeciesList(values)
  local nativeByKey = { CHIKORITA = 152, TOTODILE = 158, EEVEE = 133, PICHU = 172, SHEDINJA = 292 }
  local out = {}
  for index, value in ipairs(values) do
    out[index] = nativeByKey[value] or value
  end
  return out
end

local function statsOf(bucket)
  local stats = fieldOf(bucket, { "statistics", "stats" })
  Assert.isTrue(type(stats) == "table", "the achievements bucket carries the source statistics")
  return stats
end

local function statOf(bucket, name)
  return statsOf(bucket)[name]
end

local function bestPointsOf(bucket, eventId)
  local bests = fieldOf(bucket, { "eventBestPoints", "soloEventBestPoints", "bestPoints" })
  Assert.isTrue(type(bests) == "table", "the achievements bucket carries per-event best points")
  return bests[eventId] or bests[eventId + 1]
end

local function statuesOf(bucket)
  local statues = fieldOf(bucket, { "friendshipStatues", "statues", "friendshipRoomStatues" })
  if type(statues) ~= "table" then
    return {}
  end
  local out = {}
  for index, statue in ipairs(statues) do
    out[index] = { species = statue.species, form = statue.form, gender = statue.gender }
  end
  return out
end

local PLAYER_SPECIES = { "CHIKORITA", "TOTODILE", "EEVEE" }

-- The winning Speed course from the scoring contract: event points
-- 115/90/200, challenge bonus 15, ceremony awards 60 (three no-miss, one
-- points leader, one effort prize for the first mon) for a 480 total.
local function winningSpeedService()
  return makeService()
end

local function winningSpeedCounters()
  local counters = zeroCounters()
  counters[1][1].jumps = 3
  counters[1][1].points = 5
  return counters
end

local function winningSpeedResult(service)
  return completedResult(service, 0, {
    [0] = { 3000, 3450, 6900, 1725 },
    [1] = { 30, 10, 20, 0 },
    [6] = { 20480, 12288, 10240, 0 },
  }, { [0] = winningSpeedCounters() }, { [0] = 2 })
end

function T.winning_settlement_pays_once_and_updates_every_achievement_kind()
  saveModule()
  courseModule()
  local service = winningSpeedService()
  local save = newSave()
  local mart = makeMart(1000)
  local flags = FieldEventState.new()
  local result = winningSpeedResult(service)
  Assert.equal(resultTotalOf(result), 480, "the winning course total follows the source aggregation")

  settle(save, mart, flags, result)
  Assert.equal(mart:athletePoints(), 1480, "the existing wallet is credited the source total once")
  Assert.equal(mart:capture().athletePoints, 1480, "the shop-facing capture reads the credited balance")

  local bucket = captureOf(save)
  for _, species in ipairs(PLAYER_SPECIES) do
    Assert.isTrue(medalFor(save, bucket, species, 0), "a win medals species " .. species .. " for the course")
  end
  Assert.isFalse(medalFor(save, bucket, "PICHU", 0), "species outside the winning team gains no medal")

  local record = courseRecordOf(bucket, 0)
  Assert.isTrue(type(record) == "table", "the winning course writes its course record")
  Assert.equal(fieldOf(record, { "totalPoints", "total" }), 480, "the course record keeps the source total")
  local roundPoints = fieldOf(record, { "roundPoints", "rounds", "points" })
  Assert.deepEqual(roundPoints, { 115, 90, 200 }, "the course record keeps the player's round points in order")
  local team = fieldOf(record, { "team", "mons", "species" })
  Assert.isTrue(type(team) == "table", "the course record keeps the winning team")
  for seat, species in ipairs(PLAYER_SPECIES) do
    local mon = service:partyMon(seat - 1)
    local kept = team[seat]
    if type(kept) == "table" then
      Assert.equal(
        kept.species == species or kept.species == normalizeSpeciesList({ species })[1],
        true,
        "record mon " .. seat .. " is the winning species"
      )
      Assert.equal(kept.personality, mon.personality, "record mon " .. seat .. " keeps its personality")
      Assert.equal(kept.form, mon.form or 0, "record mon " .. seat .. " keeps its form")
    end
  end

  local expectedTop = { [0] = 3000, [1] = 30, [6] = 20480 }
  for eventId, score in pairs(expectedTop) do
    local eventRecord = eventRecordOf(bucket, eventId)
    Assert.isTrue(type(eventRecord) == "table", "event " .. eventId .. " gains a solo record")
    Assert.equal(
      fieldOf(eventRecord, { "timesPlayed", "plays", "times" }),
      1,
      "event " .. eventId .. " counts the play"
    )
    local top = topEntriesOf(eventRecord)
    Assert.equal(entryScoreOf(top[1]), score, "event " .. eventId .. " ranks the raw score first")
    Assert.deepEqual(
      normalizeSpeciesList(entrySpeciesOf(top[1])),
      normalizeSpeciesList(PLAYER_SPECIES),
      "event " .. eventId .. " keeps the player's team"
    )
    Assert.equal(
      bestPointsOf(bucket, eventId),
      ({ [0] = 115, [1] = 90, [6] = 200 })[eventId],
      "event " .. eventId .. " best points follow the new best"
    )
  end

  Assert.equal(statOf(bucket, "coursesJoined"), 1, "the course counts as joined")
  Assert.equal(statOf(bucket, "courseFirstPlaces"), 1, "the win counts as a first place")
  Assert.equal(statOf(bucket, "courseLastPlaces"), 0, "the win is no last place")
  local firstPlaces = statsOf(bucket).eventFirstPlaces
  Assert.isTrue(type(firstPlaces) == "table", "the statistics carry first places by event")
  local firstBase = firstPlaces[0] ~= nil and 0 or 1
  Assert.equal(firstPlaces[firstBase + 0], 0, "the lost hurdle round is no first place")
  Assert.equal(firstPlaces[firstBase + 1], 1, "the pennant win counts for its event")
  Assert.equal(firstPlaces[firstBase + 6], 1, "the relay win counts for its event")
  Assert.equal(statOf(bucket, "eventLastPlaces"), 0, "no round ends last for the player")
  Assert.equal(statOf(bucket, "monInstructions"), 2, "instructions accumulate into the statistics")
  Assert.equal(statOf(bucket, "monJumps"), 3, "mon counters accumulate into the statistics")
  Assert.equal(statOf(bucket, "monPointsEarned"), 5, "mon points accumulate into the statistics")
  Assert.equal(statOf(bucket, "bonusesEarned"), 5, "the ceremony award count accumulates")

  local statues = statuesOf(bucket)
  Assert.equal(#statues, 3, "a win updates the three friendship statues")
  for seat, species in ipairs(PLAYER_SPECIES) do
    local mon = service:partyMon(seat - 1)
    Assert.isTrue(
      statues[seat].species == species or statues[seat].species == normalizeSpeciesList({ species })[1],
      "statue " .. seat .. " is the winning species"
    )
    Assert.equal(statues[seat].form, mon.form or 0, "statue " .. seat .. " keeps its form")
    Assert.equal(statues[seat].gender, mon.gender, "statue " .. seat .. " keeps its gender")
  end

  Assert.isFalse(flags:isFlagSet(FLAG_ALL_COURSE_RECORDS), "one course record raises no all-records flag")
  Assert.isFalse(flags:isFlagSet(FLAG_ALL_MEDALS_FOR_SPECIES), "one medal per species raises no all-medals flag")
  Assert.isFalse(flags:isFlagSet(FLAG_ALL_EVENT_TARGETS), "three events raise no all-targets flag")

  local settledBucket = captureOf(save)
  settleIfPossible(save, mart, flags, result)
  Assert.equal(mart:athletePoints(), 1480, "repeating a completion never credits the wallet twice")
  Assert.deepEqual(captureOf(save), settledBucket, "repeating a completion never rewrites the achievements")
end

function T.losing_settlement_pays_points_without_medal_or_course_record()
  local service = makeService()
  local save = newSave()
  local mart = makeMart(0)
  local flags = FieldEventState.new()
  local result = completedResult(service, 0, {
    [0] = { 6900, 1725, 3000, 3450 },
    [1] = { 0, 30, 20, 10 },
    [6] = { 0, 20480, 12288, 10240 },
  })
  local total = resultTotalOf(result)
  Assert.isTrue(total > 0, "a losing course still earns its source points")
  settle(save, mart, flags, result)
  Assert.equal(mart:athletePoints(), total, "the wallet receives the losing total exactly once")

  local bucket = captureOf(save)
  for _, species in ipairs(PLAYER_SPECIES) do
    Assert.isFalse(medalFor(save, bucket, species, 0), "a loss medals no species")
  end
  local record = courseRecordOf(bucket, 0)
  local recordTotal = type(record) == "table" and fieldOf(record, { "totalPoints", "total" }) or nil
  Assert.isTrue(recordTotal == nil or recordTotal == 0, "a loss writes no course record")
  Assert.equal(
    fieldOf(eventRecordOf(bucket, 0), { "timesPlayed", "plays", "times" }),
    1,
    "a loss still counts the event play"
  )
  Assert.equal(statOf(bucket, "coursesJoined"), 1, "a loss still counts the course")
  Assert.equal(statOf(bucket, "courseFirstPlaces"), 0, "a loss is no first place")
  Assert.equal(statOf(bucket, "courseLastPlaces"), 1, "the fewest-points team counts as last")
  Assert.equal(
    #statuesOf(bucket) == 0 or statuesOf(bucket)[1].species == nil,
    true,
    "a loss sets no friendship statues"
  )
  Assert.isFalse(flags:isFlagSet(FLAG_ALL_COURSE_RECORDS), "a loss raises no milestone flag")
end

function T.equal_totals_keep_the_record_and_wallet_caps_saturate()
  local service = winningSpeedService()
  local save = newSave()
  local mart = makeMart(99990)
  local flags = FieldEventState.new()
  settle(save, mart, flags, winningSpeedResult(service))
  Assert.equal(mart:athletePoints(), 99999, "the wallet credit saturates at the source cap")
  local firstRecord = courseRecordOf(captureOf(save), 0)
  Assert.deepEqual(
    fieldOf(firstRecord, { "roundPoints", "rounds", "points" }),
    { 115, 90, 200 },
    "the first record keeps its rounds"
  )

  local second = completedResult(service, 0, {
    [0] = { 3450, 6900, 1725, 3000 },
    [1] = { 45, 0, 10, 20 },
    [6] = { 14336, 0, 10240, 12288 },
  })
  Assert.equal(resultTotalOf(second), 480, "the second course reaches the same source total")
  settle(save, mart, flags, second)
  local bucket = captureOf(save)
  local record = courseRecordOf(bucket, 0)
  Assert.deepEqual(
    fieldOf(record, { "roundPoints", "rounds", "points" }),
    { 115, 90, 200 },
    "a merely equal total never replaces the course record"
  )
  local hurdleTop = topEntriesOf(eventRecordOf(bucket, 0))
  Assert.equal(entryScoreOf(hurdleTop[1]), 3000, "the faster hurdle time still ranks first")
  Assert.equal(entryScoreOf(hurdleTop[2]), 3450, "the slower hurdle time ranks second")
  Assert.equal(
    fieldOf(eventRecordOf(bucket, 1), { "timesPlayed", "plays", "times" }),
    2,
    "the second course counts its event plays"
  )
  Assert.equal(bestPointsOf(bucket, 1), 135, "a better pennant score replaces its best points")
end

-- Settling every solo course with the same winning team, at scores past
-- every event target, raises each milestone flag only when its predicate
-- closes: the fifth course record, a species holding all five medals, and
-- every event target beaten.
function T.milestone_flags_rise_only_when_their_predicates_close()
  local service = makeService()
  local save = newSave()
  local mart = makeMart(0)
  local flags = FieldEventState.new()
  local winningScores = {
    [0] = { [0] = { 1725, 3450, 6900, 3000 }, [1] = { 45, 10, 0, 20 }, [6] = { 20480, 12288, 10240, 0 } },
    [1] = { [3] = { 90, 10, 0, 40 }, [2] = { 50, 10, 0, 20 }, [9] = { 4, 0, 1, 2 } },
    [2] = { [8] = { 31, 0, 10, 20 }, [9] = { 4, 0, 1, 2 }, [1] = { 45, 10, 0, 20 } },
    [3] = { [7] = { 100, 10, 0, 40 }, [6] = { 20480, 12288, 10240, 0 }, [3] = { 90, 10, 0, 40 } },
    [4] = { [5] = { 700, 7, 3, 350 }, [4] = { 75, 0, 25, 40 }, [0] = { 1725, 3450, 6900, 3000 } },
  }
  for courseId = 0, 3 do
    settle(save, mart, flags, completedResult(service, courseId, winningScores[courseId]))
    Assert.isFalse(flags:isFlagSet(FLAG_ALL_MEDALS_FOR_SPECIES), "four medals raise no all-medals flag")
    Assert.isFalse(flags:isFlagSet(FLAG_ALL_COURSE_RECORDS), "four course records raise no all-records flag")
  end
  settle(save, mart, flags, completedResult(service, 4, winningScores[4]))
  Assert.isTrue(flags:isFlagSet(FLAG_ALL_MEDALS_FOR_SPECIES), "a species with all five medals raises its flag")
  Assert.isTrue(flags:isFlagSet(FLAG_ALL_COURSE_RECORDS), "all five course records raise their flag")
  Assert.isTrue(flags:isFlagSet(FLAG_ALL_EVENT_TARGETS), "beating every event target raises its flag")
end

-- A capped wallet is a valid settlement, but a stale preparation and a
-- live shop session publish nothing: no points, records or flags move.
function T.stale_preparation_and_active_shop_refuse_without_partial_publication()
  local service = makeService()
  local save = newSave()
  local mart = makeMart(1000)
  local flags = FieldEventState.new()
  local result = winningSpeedResult(service)
  local total = resultTotalOf(result)

  local prep = callOk(function()
    return save:prepareSettlement(result)
  end, "the result stages before going stale")
  local other = completedResult(service, 0, {
    [0] = { 6900, 1725, 3000, 3450 },
    [1] = { 0, 30, 20, 10 },
    [6] = { 0, 20480, 12288, 10240 },
  })
  settle(save, mart, flags, other)
  local balanceAfterOther = mart:athletePoints()
  local bucketAfterOther = captureOf(save)
  if type(prep.isCurrent) == "function" then
    Assert.isFalse(prep:isCurrent(), "the superseded preparation is no longer current")
  end
  publishPrep(prep)
  Assert.deepEqual(captureOf(save), bucketAfterOther, "a stale publication changes no achievements")
  Assert.equal(mart:athletePoints(), balanceAfterOther, "a stale publication changes no points")

  local award = callOk(function()
    return mart:prepareAthletePointsAward(total)
  end, "the wallet stages an award before going stale")
  Assert.isTrue(mart:giveAthletePoints(10), "a direct grant moves the wallet and its revision")
  if type(award.isCurrent) == "function" then
    Assert.isFalse(award:isCurrent(), "the wallet preparation goes stale when the balance moves")
  end
  publishPrep(award)
  Assert.equal(mart:athletePoints(), balanceAfterOther + 10, "a stale award publication credits nothing more")

  local session = mart:openBuy({
    key = "athlete-settlement-stock",
    currency = "athlete_points",
    presentationKind = "athlete_items",
    quantityMode = "single",
    bonusPolicy = "none",
    entries = {
      {
        key = "fresh-water",
        displayItemKey = "POTION",
        description = { kind = "item" },
        unitPrice = 50,
        destination = { kind = "bag", key = "POTION" },
      },
    },
  })
  Assert.isTrue(session ~= nil, "a real shop session opens for the refusal")
  local refused = mart:prepareAthletePointsAward(total)
  Assert.isTrue(
    refused == nil or refused == false or (type(refused) == "table" and refused.ok == false),
    "an active shop session refuses the staged award"
  )
  Assert.equal(mart:athletePoints(), balanceAfterOther + 10, "the refused award leaves the quoted balance alone")
  if type(session.close) == "function" then
    session:close()
  end
end

return { tests = T }
