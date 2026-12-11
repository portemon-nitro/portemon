-- Event scoring and course aggregation: every event converts the raw
-- source metric (frames, counts, fixed-point distance, rank) through its
-- own formula with the source clamp, raw scores stay distinct from the
-- points they earn, rounds are accepted once in course order, and the
-- course total is the challenge bonus, the ceremony awards and the event
-- points capped at the source maximum. Results submitted here are
-- source-shaped semantic outcomes; no event simulation is implied.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")

local T = {}

local loadCourseOk, PokeathlonCourse = pcall(require, "libs.hgss.src.field.PokeathlonCourse")

local COURSES = {
  [0] = { 0, 1, 6 },
  [1] = { 3, 2, 9 },
  [2] = { 8, 9, 1 },
  [3] = { 7, 6, 3 },
  [4] = { 5, 4, 0 },
}

local function courseModule()
  Assert.isTrue(
    loadCourseOk and PokeathlonCourse ~= nil,
    "a solo course owner exists at libs.hgss.src.field.PokeathlonCourse scoring rounds and aggregating totals"
  )
  return PokeathlonCourse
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

local function expectRefused(fn, message)
  local ok, first, second = pcall(fn)
  if ok and not isRefusal(first, second) then
    Assert.isTrue(false, message)
  end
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
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xC0020001):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0xC0020002, catalog)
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

local function newCourse(service, courseId, npcBase)
  local Course = courseModule()
  local teams = makeTeams(npcBase or 5)
  return callOk(function()
    return Course.new({
      mons = service,
      courseId = courseId,
      selectedSlots = { 0, 1, 2 },
      dayOfMonth = 13,
      stream = zeroStream(),
      teams = teams,
      supreme = false,
    })
  end, "a course admits for scoring")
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

local function submit(course, eventId, scores, counters, instructions)
  return callOk(function()
    return course:acceptRoundResult(eventId, {
      scores = scores,
      counters = counters or zeroCounters(),
      instructions = instructions or 0,
    })
  end, "the source-shaped round result for event " .. eventId .. " is accepted")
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

local function normalizeList(value)
  Assert.isTrue(type(value) == "table", "published course facts read as a list")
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

local function finalResult(course)
  Assert.isTrue(type(course.result) == "function", "a completed course exposes its final result")
  return callOk(function()
    return course:result()
  end, "the completed course result is available")
end

local function roundEntries(result)
  local raw = fieldOf(result, { "rounds", "roundResults", "events", "entries" })
  Assert.isTrue(type(raw) == "table", "the course result carries one entry per round")
  return normalizeList(raw)
end

local function roundFor(result, eventId)
  for _, entry in ipairs(roundEntries(result)) do
    if fieldOf(entry, { "eventId", "event", "id" }) == eventId then
      return entry
    end
  end
  Assert.isTrue(false, "the course result carries event " .. eventId)
end

local function scoresOf(entry)
  local scores = fieldOf(entry, { "scores", "rawScores", "raw", "metrics" })
  Assert.isTrue(type(scores) == "table", "each round keeps the raw source scores")
  return normalizeList(scores)
end

local function pointsOf(entry)
  local points = fieldOf(entry, { "points", "eventPoints", "scorePoints" })
  Assert.isTrue(type(points) == "table", "each round carries the converted event points")
  return normalizeList(points)
end

local function ranksOf(entry)
  local ranks = fieldOf(entry, { "ranks", "placements", "places" })
  if type(ranks) ~= "table" then
    return nil
  end
  return normalizeList(ranks)
end

local function completeCourse(service, courseId, scoresByEvent, npcBase, countersByEvent)
  local course = newCourse(service, courseId, npcBase)
  for _, eventId in ipairs(COURSES[courseId]) do
    local counters = countersByEvent and countersByEvent[eventId] or nil
    submit(course, eventId, scoresByEvent[eventId], counters)
  end
  return finalResult(course)
end

local function playerTotalOf(result)
  local total = fieldOf(result, { "totalPoints", "total", "playerTotal", "points" })
  Assert.isTrue(type(total) == "number", "the course result carries the player's source total")
  return total
end

local function playerRankOf(result)
  local rank = fieldOf(result, { "rank", "place", "playerRank", "playerPlace" })
  Assert.isTrue(type(rank) == "number", "the course result carries the player's rank")
  return rank
end

local function playerWonOf(result)
  local won = fieldOf(result, { "wonCourse", "won", "isWinner", "winner" })
  if type(won) == "number" then
    return won == 0 or won == 1
  end
  Assert.isTrue(type(won) == "boolean", "the course result carries whether the player won")
  return won
end

local function teamTotalsOf(result)
  local totals = fieldOf(result, { "totals", "participantTotals", "teamPoints", "totalsByParticipant" })
  if type(totals) ~= "table" then
    return nil
  end
  return normalizeList(totals)
end

-- One independent vector per event: the raw scores in participant order
-- (player first) and the points the source conversion awards. The hurdle
-- vector also proves lower times rank first.
local EVENT_VECTORS = {
  [0] = { scores = { 3000, 3450, 6900, 1725 }, points = { 115, 100, 50, 200 } },
  [1] = { scores = { 10, 20, 5, 67 }, points = { 30, 60, 15, 200 } },
  [2] = { scores = { 30, 10, 40, 0 }, points = { 90, 30, 120, 0 } },
  [3] = { scores = { 80, 250, 0, 79 }, points = { 80, 200, 0, 79 } },
  [4] = { scores = { 0, 25, 75, 10000 }, points = { 30, 110, 132, 149 } },
  [5] = { scores = { 350, 7, 700, 3 }, points = { 100, 2, 200, 0 } },
  [6] = { scores = { 12288, 1024, 20480, 512 }, points = { 120, 10, 200, 5 } },
  [7] = { scores = { 70, 1, 3, 133 }, points = { 105, 1, 4, 199 } },
  [8] = { scores = { 30, 55, 0, 10 }, points = { 90, 165, 0, 30 } },
  [9] = { scores = { 3, 2, 1, 0 }, points = { 115, 90, 75, 60 } },
}

local COURSE_FOR_EVENT = { [0] = 0, [1] = 0, [2] = 1, [3] = 1, [4] = 4, [5] = 4, [6] = 0, [7] = 3, [8] = 2, [9] = 1 }

function T.every_event_converts_its_raw_scores_with_its_source_formula()
  local service = makeService()
  for eventId = 0, 9 do
    local courseId = COURSE_FOR_EVENT[eventId]
    local scoresByEvent = {}
    for _, roundEvent in ipairs(COURSES[courseId]) do
      scoresByEvent[roundEvent] = { 10, 10, 10, 10 }
    end
    scoresByEvent[eventId] = EVENT_VECTORS[eventId].scores
    local result = completeCourse(service, courseId, scoresByEvent, 5)
    local entry = roundFor(result, eventId)
    Assert.deepEqual(scoresOf(entry), EVENT_VECTORS[eventId].scores, "event " .. eventId .. " keeps its raw scores")
    Assert.deepEqual(
      pointsOf(entry),
      EVENT_VECTORS[eventId].points,
      "event " .. eventId .. " converts raw scores with its source formula and clamp"
    )
    if eventId == 0 then
      local ranks = ranksOf(entry)
      if ranks ~= nil then
        Assert.deepEqual(ranks, { 1, 2, 3, 0 }, "the fastest hurdle time ranks first")
      end
    end
  end
end

-- Goal Roll pays by rank: tied leaders share the lower of their places.
function T.goal_roll_ties_share_the_lower_rank_points()
  local service = makeService()
  local result = completeCourse(service, 1, {
    [3] = { 10, 10, 10, 10 },
    [2] = { 10, 10, 10, 10 },
    [9] = { 2, 2, 1, 0 },
  }, 5)
  Assert.deepEqual(
    pointsOf(roundFor(result, 9)),
    { 90, 90, 75, 60 },
    "tied Goal Roll leaders receive the second-place rank points plus their score bonus"
  )
end

-- With identical raw scores and no counter facts beyond zeroes, every mon
-- earns the no-miss and points-leader awards, and only the base
-- performance separates the teams: the fixture party bases sum to 45
-- points of challenge deductions against the opposing bases at 75.
function T.course_total_adds_challenge_bonus_and_ceremony_awards()
  local service = makeService()
  local result = completeCourse(service, 0, {
    [0] = { 10, 10, 10, 10 },
    [1] = { 10, 10, 10, 10 },
    [6] = { 10, 10, 10, 10 },
  }, 5)
  -- Event points per team: hurdle cap 200, pennant 30, relay 0.
  Assert.equal(playerTotalOf(result), 335, "the player total is event points plus challenge bonus plus ceremony awards")
  Assert.equal(playerRankOf(result), 0, "the higher challenge bonus puts the player first on identical event scores")
  Assert.isTrue(playerWonOf(result), "the higher total wins the course")
  local totals = teamTotalsOf(result)
  if totals ~= nil then
    Assert.equal(totals[2], 320, "a stronger-base opposing team earns no challenge bonus")
    Assert.equal(totals[3], 320, "every stronger-base opposing team totals alike")
    Assert.equal(totals[4], 320, "every stronger-base opposing team totals alike")
  end
end

-- A dead heat produces exactly one winner through the source drawing of
-- lots, and the player's won and rank fields agree with that outcome.
function T.a_tied_course_has_exactly_one_winner()
  local service = makeService()
  local result = completeCourse(service, 0, {
    [0] = { 10, 10, 10, 10 },
    [1] = { 10, 10, 10, 10 },
    [6] = { 10, 10, 10, 10 },
  }, 3)
  Assert.equal(playerTotalOf(result), 335, "identical teams share the identical source total")
  Assert.equal(playerWonOf(result), playerRankOf(result) == 0, "the player win flag and rank agree after the tie draw")
  local totals = teamTotalsOf(result)
  if totals ~= nil then
    for seat = 2, 4 do
      Assert.equal(totals[seat], 335, "every tied team keeps the same total")
    end
  end
end

-- Rounds arrive once and in course order. Duplicates, a later round first,
-- a foreign event, and malformed metrics are refused without disturbing
-- the rounds already accepted; cancelling ends the course with no result.
function T.rounds_are_accepted_once_in_order_and_malformed_results_are_refused()
  local service = makeService()
  local course = newCourse(service, 0, 5)
  expectRefused(function()
    return course:result()
  end, "an empty course has no final result")
  expectRefused(function()
    submit(course, 1, { 10, 10, 10, 10 })
  end, "the second round cannot arrive before the first")
  submit(course, 0, { 3000, 3450, 6900, 1725 })
  expectRefused(function()
    submit(course, 0, { 10, 10, 10, 10 })
  end, "a round is accepted exactly once")
  expectRefused(function()
    submit(course, 3, { 10, 10, 10, 10 })
  end, "an event outside this course is refused")
  expectRefused(function()
    submit(course, 1, { 10, 10, 10 })
  end, "a result short of the four participants is refused")
  expectRefused(function()
    submit(course, 1, { 10, 10, 10, 1.5 })
  end, "a fractional raw score is refused")
  expectRefused(function()
    submit(course, 1, { 10, 10, 10, -1 })
  end, "a negative raw score is refused")
  expectRefused(function()
    return course:result()
  end, "a partial course has no final result")
  submit(course, 1, { 10, 20, 5, 67 })
  submit(course, 6, { 12288, 1024, 20480, 512 })
  local result = finalResult(course)
  Assert.deepEqual(
    pointsOf(roundFor(result, 0)),
    { 115, 100, 50, 200 },
    "refusals never disturb the accepted first round"
  )
  Assert.deepEqual(
    pointsOf(roundFor(result, 1)),
    { 30, 60, 15, 200 },
    "the accepted second round scores after the refusals"
  )
  expectRefused(function()
    submit(course, 6, { 10, 10, 10, 10 })
  end, "no round is accepted after completion")

  local cancelled = newCourse(service, 0, 5)
  submit(cancelled, 0, { 3000, 3450, 6900, 1725 })
  if type(cancelled.cancel) == "function" then
    callOk(function()
      return cancelled:cancel()
    end, "an unfinished course can be cancelled")
  else
    Assert.isTrue(false, "the course owner cancels an unfinished course")
  end
  expectRefused(function()
    submit(cancelled, 1, { 10, 10, 10, 10 })
  end, "a cancelled course accepts no further rounds")
  expectRefused(function()
    return cancelled:result()
  end, "a cancelled course yields no completion and no reward basis")
end

-- Raw metrics are source-width values: a relay distance past the recorded
-- width is refused rather than wrapped or clamped into a score.
function T.out_of_width_raw_scores_are_refused()
  local service = makeService()
  local course = newCourse(service, 0, 5)
  submit(course, 0, { 3000, 3450, 6900, 1725 })
  submit(course, 1, { 10, 10, 10, 10 })
  expectRefused(function()
    submit(course, 6, { 65536, 1024, 2048, 512 })
  end, "a raw score past the source record width is refused")
  submit(course, 6, { 12288, 1024, 20480, 512 })
  Assert.isTrue(type(finalResult(course)) == "table", "the course still completes with the valid result")
end

return { tests = T }
