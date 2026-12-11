-- Lower-level owner contracts under the course, scoring, settlement and
-- staged Athlete Point award at the wallet cap and its amount bounds,
-- settlement against a full ranking list, the course record replacing
-- only on a strictly greater total, single computation of a course
-- result, and malformed counter and bucket shapes refused by their
-- owners.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local ItemCatalog = require("libs.items.src.ItemCatalog")
local ItemFixture = require("libs.items.tests.item_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MartSave = require("libs.hgss.src.save.MartSave")
local MartService = require("libs.hgss.src.items.MartService")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local PokeathlonCourse = require("libs.hgss.src.field.PokeathlonCourse")
local PokeathlonSave = require("libs.hgss.src.save.PokeathlonSave")
local BagSave = require("libs.hgss.src.save.BagSave")

local T = {}

local COURSES = {
  [0] = { 0, 1, 6 },
  [1] = { 3, 2, 9 },
  [2] = { 8, 9, 1 },
  [3] = { 7, 6, 3 },
  [4] = { 5, 4, 0 },
}

local function countingStream()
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
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xC0050001):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0xC0050002, catalog)
  for _, species in ipairs({ "CHIKORITA", "TOTODILE", "EEVEE" }) do
    local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = 9 }))
    Assert.isTrue(service:addMon(mon), "fixture mon joins the party")
  end
  return service
end

local SPECIES_POOL = { "CHIKORITA", "TOTODILE", "EEVEE", "PICHU", "SHEDINJA" }

local function makeTeams()
  local teams = {}
  for member = 0, 99 do
    local bounds, base = {}, {}
    for _, stat in ipairs({ "power", "stamina", "skill", "jump", "speed" }) do
      bounds[stat] = { base = 5, min = 0, max = 9 }
      base[stat] = 5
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

local function completedResult(service, courseId, scoresByEvent, countersByEvent)
  local course = PokeathlonCourse.new({
    mons = service,
    courseId = courseId,
    selectedSlots = { 0, 1, 2 },
    dayOfMonth = 13,
    stream = countingStream(),
    teams = makeTeams(),
    supreme = false,
  })
  for _, eventId in ipairs(COURSES[courseId]) do
    course:acceptRoundResult(eventId, {
      scores = scoresByEvent[eventId],
      counters = (countersByEvent and countersByEvent[eventId]) or zeroCounters(),
      instructions = 0,
    })
  end
  return course:result()
end

local function settle(save, result)
  local prep = assert(save:prepareSettlement(result))
  Assert.isTrue(prep.publish(), "the settlement publishes")
  return prep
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

-- A valid award staged at the wallet cap credits nothing, reports no
-- change, and still publishes; amounts outside the source width refuse.
function T.award_at_cap_stages_unchanged_and_publishes()
  local mart = makeMart(99999)
  local award = assert(mart:prepareAthletePointsAward(480))
  Assert.equal(award.credited, 0, "nothing credits past the cap")
  Assert.isFalse(award.changed, "a capped award reports no change")
  Assert.isTrue(award.isCurrent(), "the capped staging is current")
  Assert.isTrue(award.publish(), "the capped staging publishes")
  Assert.equal(mart:athletePoints(), 99999, "the balance stays at the cap")
  Assert.isFalse(award.publish(), "publication is single-use")

  Assert.isFalse(
    pcall(function()
      return mart:prepareAthletePointsAward(-1)
    end),
    "a negative award amount is refused"
  )
  Assert.isFalse(
    pcall(function()
      return mart:prepareAthletePointsAward(65536)
    end),
    "an award past the source width is refused"
  )
  Assert.isFalse(
    pcall(function()
      return mart:prepareAthletePointsAward(1.5)
    end),
    "a fractional award amount is refused"
  )
end

-- A partial credit at the cap reports exactly the credited remainder.
function T.award_partially_credits_up_to_the_cap()
  local mart = makeMart(99990)
  local award = assert(mart:prepareAthletePointsAward(480))
  Assert.equal(award.credited, 9, "only the headroom credits")
  Assert.isTrue(award.changed, "a partial credit changes the balance")
  Assert.isTrue(award.publish(), "the award publishes")
  Assert.equal(mart:athletePoints(), 99999, "the balance saturates at the cap")
end

-- The course result computes once: repeated reads return the same totals
-- without drawing again, and a completed course cannot cancel.
function T.completed_result_computes_once_and_cannot_cancel()
  local service = makeService()
  local stream = countingStream()
  local course = PokeathlonCourse.new({
    mons = service,
    courseId = 0,
    selectedSlots = { 0, 1, 2 },
    dayOfMonth = 13,
    stream = stream,
    teams = makeTeams(),
    supreme = false,
  })
  course:acceptRoundResult(0, { scores = { 10, 10, 10, 10 }, counters = zeroCounters(), instructions = 0 })
  course:acceptRoundResult(1, { scores = { 10, 10, 10, 10 }, counters = zeroCounters(), instructions = 0 })
  course:acceptRoundResult(6, { scores = { 10, 10, 10, 10 }, counters = zeroCounters(), instructions = 0 })
  local first = course:result()
  local drawsAfterFirst = stream.count
  local second = course:result()
  Assert.equal(second.totalPoints, first.totalPoints, "repeated reads keep the same total")
  Assert.equal(stream.count, drawsAfterFirst, "repeated reads draw nothing more")
  Assert.isFalse(
    pcall(function()
      return course:cancel()
    end),
    "a completed course cannot cancel"
  )
end

-- Fractional and negative counter facts are refused without disturbing
-- the accepted rounds, like malformed raw scores.
function T.malformed_counters_are_refused_without_disturbing_rounds()
  local service = makeService()
  local course = PokeathlonCourse.new({
    mons = service,
    courseId = 0,
    selectedSlots = { 0, 1, 2 },
    dayOfMonth = 13,
    stream = countingStream(),
    teams = makeTeams(),
    supreme = false,
  })
  course:acceptRoundResult(0, { scores = { 3000, 3000, 3000, 3000 }, counters = zeroCounters(), instructions = 0 })
  local bad = zeroCounters()
  bad[1][1].jumps = 1.5
  Assert.isFalse(
    pcall(function()
      return course:acceptRoundResult(1, { scores = { 10, 10, 10, 10 }, counters = bad, instructions = 0 })
    end),
    "a fractional counter is refused"
  )
  local negative = zeroCounters()
  negative[2][3].falls = -1
  Assert.isFalse(
    pcall(function()
      return course:acceptRoundResult(1, { scores = { 10, 10, 10, 10 }, counters = negative, instructions = 0 })
    end),
    "a negative counter is refused"
  )
  course:acceptRoundResult(1, { scores = { 10, 10, 10, 10 }, counters = zeroCounters(), instructions = 0 })
  course:acceptRoundResult(6, { scores = { 10, 10, 10, 10 }, counters = zeroCounters(), instructions = 0 })
  Assert.isTrue(type(course:result()) == "table", "the course completes after the refusals")
end

-- A full top-five list keeps only the five best raw scores in source
-- order: a sixth-place score never enters, and a better one evicts the
-- last entry and bubbles to its rank.
function T.full_top_five_evicts_the_weakest_entry()
  local service = makeService()
  local save = PokeathlonSave.new()
  local pennantScores = { 10, 20, 30, 40, 50 }
  for index, pennant in ipairs(pennantScores) do
    settle(
      save,
      completedResult(service, 0, {
        [0] = { 3000, 3000, 3000, 3000 },
        [1] = { pennant, 0, 0, 0 },
        [6] = { 0, 0, 0, 0 },
      })
    )
    local entries = save:capture().eventRecords[1].entries
    Assert.equal(entries[1].score, pennant, "the newest best pennant score ranks first at play " .. index)
  end
  settle(
    save,
    completedResult(service, 0, {
      [0] = { 3000, 3000, 3000, 3000 },
      [1] = { 5, 0, 0, 0 },
      [6] = { 0, 0, 0, 0 },
    })
  )
  local bucket = save:capture()
  local entries = bucket.eventRecords[1].entries
  local scores = {}
  for index = 1, 5 do
    scores[index] = entries[index].score
  end
  Assert.deepEqual(scores, { 50, 40, 30, 20, 10 }, "a sixth-place score never enters the full list")
  Assert.equal(bucket.eventRecords[1].timesPlayed, 6, "every play counts")

  settle(
    save,
    completedResult(service, 0, {
      [0] = { 3000, 3000, 3000, 3000 },
      [1] = { 45, 0, 0, 0 },
      [6] = { 0, 0, 0, 0 },
    })
  )
  local nextScores = {}
  for index, entry in ipairs(save:capture().eventRecords[1].entries) do
    nextScores[index] = entry.score
  end
  Assert.deepEqual(nextScores, { 50, 45, 40, 30, 20 }, "a better score evicts the weakest entry")
end

-- A strictly greater winning total replaces the course record; an equal
-- score for best points does not replace the standing best.
function T.strictly_greater_total_replaces_the_course_record()
  local service = makeService()
  local save = PokeathlonSave.new()
  settle(
    save,
    completedResult(service, 0, {
      [0] = { 1725, 3000, 3450, 6900 },
      [1] = { 30, 10, 0, 20 },
      [6] = { 12288, 10240, 0, 20480 },
    })
  )
  local first = save:capture().courseRecords[0]
  Assert.isTrue(first.totalPoints > 0, "the win writes a course record")
  settle(
    save,
    completedResult(service, 0, {
      [0] = { 1725, 3000, 3450, 6900 },
      [1] = { 45, 10, 0, 20 },
      [6] = { 20480, 10240, 0, 12288 },
    })
  )
  local bucket = save:capture()
  local second = bucket.courseRecords[0]
  Assert.isTrue(second.totalPoints > first.totalPoints, "the greater total replaces the record")
  Assert.deepEqual(second.roundPoints, { 200, 135, 200 }, "the replacement keeps its own round points")
  Assert.equal(bucket.eventBestPoints[1], 135, "the better pennant score replaces its best points")
end

-- Malformed buckets beyond the frozen schema and statistic cases are
-- rejected by the owner rather than repaired.
function T.malformed_bucket_shapes_are_rejected()
  local function rejected(mutate, message)
    local bucket = PokeathlonSave.initial()
    mutate(bucket)
    local ok, canonical = pcall(PokeathlonSave.validate, bucket)
    Assert.isTrue(not ok or canonical == nil, message)
  end
  rejected(function(bucket)
    bucket.extraField = true
  end, "an unknown bucket field is rejected")
  rejected(function(bucket)
    bucket.eventBestPoints[1] = 201
  end, "a best-points value past the event cap is rejected")
  rejected(function(bucket)
    bucket.medals = { EEVEE = 32 }
  end, "a medal mask past five courses is rejected")
  rejected(function(bucket)
    bucket.courseRecords[0].team[1].species = "EEVEE"
  end, "an empty course record carrying a team is rejected")
  rejected(function(bucket)
    bucket.eventRecords[3].entries[2].team = { "EEVEE" }
  end, "a short event record team is rejected")
  rejected(function(bucket)
    bucket.statistics.eventFirstPlaces[4] = -2
  end, "a negative per-event statistic is rejected")
end

-- A settlement staging refuses a result that is not a completed course
-- result instead of publishing partial achievements.
function T.malformed_result_is_refused_by_the_saver()
  local save = PokeathlonSave.new()
  Assert.isFalse(
    pcall(function()
      return save:prepareSettlement({ courseId = 0 })
    end),
    "an incomplete result is refused"
  )
  Assert.isFalse(
    pcall(function()
      return save:prepareSettlement(nil)
    end),
    "a missing result is refused"
  )
  Assert.deepEqual(save:capture(), PokeathlonSave.initial(), "refusals write nothing")
end

return { tests = T }
