-- Solo Pokeathlon course rules: the five source courses with their fixed
-- event order, one frozen participant snapshot per course (the player's
-- selected party members through the shared daily performance calculation
-- and their custody rows, plus the three opposing source teams the draw
-- order selects), one accepted semantic round result per event in course
-- order, and the source conversion of raw metrics to event points with
-- competition ranking, challenge bonus, ceremony awards, drawing lots for
-- a tied first place, and capped totals. Event simulation itself stays
-- with the later applications: this owner only accepts the source-shaped
-- metrics a finished event reports and never invents a result.
-- Source: src/pokeathlon/pokeathlon_course_flow.c (course events,
-- participant and NPC team loading, round results),
-- src/pokeathlon/pokeathlon_event_points.c and
-- src/pokeathlon/pokeathlon_event_rank_points.c (point conversion),
-- src/pokeathlon/pokeathlon_course_scores.c (score-list ranking), and
-- src/pokeathlon/pokeathlon_course_ceremony.c (challenge bonus, awards,
-- drawing lots) in the retail decompilation. Pure domain module: no love
-- dependency, no live party writes.

local Errors = require("libs.errors.src.Errors")
local Personality = require("libs.mons.src.gen4.Personality")
local PokeathlonPerformance = require("libs.mons.src.gen4.PokeathlonPerformance")

---@class PokeathlonCourse
---@field private _mons table<string, unknown>
---@field private _stream unknown
---@field private _courseId integer
---@field private _events integer[]
---@field private _participants table<string, unknown>[]
---@field private _challengeBonus integer[]
---@field private _rounds table<string, unknown>[]
---@field private _counters table<string, unknown>
---@field private _instructions integer
---@field private _cancelled boolean
---@field private _result table<string, unknown>?
---@field private _settled boolean
---@field private _settlementPrep table<string, unknown>?
---@field private _runId string
---@field private _roundTokens table<integer, table<string, unknown>>
local PokeathlonCourse = {}
PokeathlonCourse.__index = PokeathlonCourse

-- The five solo courses in source order, each with its three events in
-- source order (gPokeathlonCourseEventIds solo rows).
local COURSE_EVENTS = {
  [0] = { 0, 1, 6 },
  [1] = { 3, 2, 9 },
  [2] = { 8, 9, 1 },
  [3] = { 7, 6, 3 },
  [4] = { 5, 4, 0 },
}

local PARTICIPANT_COUNT = 4
local TEAM_SIZE = 3
local POINTS_CAP = 999
local EVENT_POINTS_CAP = 200
local RECORD_SCORE_MAX = 0xFFFF
-- POKEATHLON_NO_RECORD: the reserved empty-record sentinel. It names
-- "no record yet" in saved rankings and is never a legal progress
-- score a finished event reports (native IsNewRecord asserts against
-- it), so admission refuses it for every participant.
local NO_RECORD_SCORE = 0xFFFF

local NEXT_RUN_ID = 0
local COUNTER_CAP = 9999
local NPC_TEAMS_PER_COURSE = 5
local NPC_TEAMS_HARD_START = 50

-- The per-mon counter kinds a finished event reports, in source counter
-- order (failed, jumped, points, hit, fell down, dashed, switched,
-- self-impeded).
local COUNTER_FIELDS = {
  "failures",
  "jumps",
  "points",
  "tackles",
  "falls",
  "dashes",
  "switches",
  "selfImpedes",
}

-- The effort-prize kinds in source cycle order: jumped, hit, failed,
-- dashed, each naming the counter it reads.
local EFFORT_KINDS = { "jumps", "tackles", "failures", "dashes" }

---@param code string
---@param message string
---@param context table<string, unknown>?
local function fail(code, message, context)
  Errors.raise(code, message, context or {})
end

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value % 1 == 0
end

---@generic T
---@param value T
---@return T
local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for key, item in pairs(value) do
    out[key] = copyValue(item)
  end
  return out
end

---@param stream unknown
---@param label string
---@return integer
local function drawFrom(stream, label)
  assert(type(stream) == "table" and type(stream.nextU16) == "function", "course draws consult the labeled stream")
  local draw = stream.nextU16
  local value = draw(stream, label, { kind = "pokeathlon" })
  if not isInteger(value) or value < 0 then
    fail("POKEATHLON_COURSE_INVALID", "course draws return unsigned integers", { label = label })
  end
  return value --[[@as integer]]
end

-- Native NPC gender setup: fixed male/female/genderless ratios map
-- directly and every mixed ratio reads male, because the source copies
-- personality zero and switches only on the fixed ratios.
---@param ratio integer
---@return integer gender code in the script-boundary values (0 male, 1 female, 2 genderless)
local function genderCodeFor(ratio)
  if ratio == 254 then
    return 1
  elseif ratio == 255 then
    return 2
  end
  return 0
end

---@param points number
---@return integer
local function clampEventPoints(points)
  local truncated = math.floor(points)
  if truncated > EVENT_POINTS_CAP then
    return EVENT_POINTS_CAP
  end
  if truncated < 0 then
    return 0
  end
  return truncated
end

-- Competition ranks over the raw scores: a participant's rank counts the
-- strictly better scores, tied participants share one rank, and the
-- hurdle dash (event 0) ranks lower times first.
---@param scores integer[]
---@param eventId integer
---@return integer[] ranks indexed by participant
local function ranksForScores(scores, eventId)
  local ranks = {}
  for participant = 1, PARTICIPANT_COUNT do
    local better = 0
    for other = 1, PARTICIPANT_COUNT do
      if other ~= participant then
        if eventId == 0 then
          if scores[other] < scores[participant] then
            better = better + 1
          end
        elseif scores[other] > scores[participant] then
          better = better + 1
        end
      end
    end
    ranks[participant] = better
  end
  return ranks
end

-- The source point conversion of one raw score for events 0..8. Goal Roll
-- (event 9) pays by rank instead and never reaches this table.
---@param score integer
---@return integer
local function hurdleDashPoints(score)
  if score == 0 then
    return EVENT_POINTS_CAP
  end
  return clampEventPoints(11500.0 / (score / 30.0))
end

---@param score integer
---@return integer
local function pennantCapturePoints(score)
  return clampEventPoints(score * 3)
end

---@param score integer
---@return integer
local function circlePushPoints(score)
  return clampEventPoints(score * 3)
end

---@param score integer
---@return integer
local function blockSmashPoints(score)
  return clampEventPoints(score)
end

---@param score integer
---@return integer
local function discCatchPoints(score)
  return clampEventPoints(150.0 - 120.0 / (1.0 + score * 0.08))
end

---@param score integer
---@return integer
local function lampJumpPoints(score)
  return clampEventPoints(score / 3.5)
end

---@param score integer
---@return integer
local function relayRunPoints(score)
  return clampEventPoints((score / 1024.0) * 10.0)
end

---@param score integer
---@return integer
local function ringDropPoints(score)
  return clampEventPoints(score * 1.5)
end

---@param score integer
---@return integer
local function snowThrowPoints(score)
  return clampEventPoints(score * 3)
end

local EVENT_POINTS = {
  [0] = hurdleDashPoints,
  [1] = pennantCapturePoints,
  [2] = circlePushPoints,
  [3] = blockSmashPoints,
  [4] = discCatchPoints,
  [5] = lampJumpPoints,
  [6] = relayRunPoints,
  [7] = ringDropPoints,
  [8] = snowThrowPoints,
}

-- Goal Roll rank points in source order; a tied group reads the table at
-- the lowest of its places, and every point of raw score adds five.
local GOAL_ROLL_RANK_POINTS = { 100, 80, 70, 60 }

---@param eventId integer
---@param scores integer[]
---@param ranks integer[]
---@return integer[] points indexed by participant
local function pointsForScores(eventId, scores, ranks)
  local points = {}
  if eventId == 9 then
    for participant = 1, PARTICIPANT_COUNT do
      local tied = 0
      for other = 1, PARTICIPANT_COUNT do
        if other ~= participant and ranks[other] == ranks[participant] then
          tied = tied + 1
        end
      end
      local tableIndex = ranks[participant] + tied + 1
      if tableIndex > #GOAL_ROLL_RANK_POINTS then
        tableIndex = #GOAL_ROLL_RANK_POINTS
      end
      points[participant] = clampEventPoints(GOAL_ROLL_RANK_POINTS[tableIndex] + scores[participant] * 5)
    end
    return points
  end
  local convert = EVENT_POINTS[eventId]
  assert(convert ~= nil, "event points cover events 0..8")
  for participant = 1, PARTICIPANT_COUNT do
    points[participant] = convert(scores[participant])
  end
  return points
end

---@return table<string, integer>
local function zeroCounterRow()
  local row = {}
  for _, field in ipairs(COUNTER_FIELDS) do
    row[field] = 0
  end
  return row
end

---@return table<string, unknown>
local function zeroCounters()
  local counters = {}
  for participant = 1, PARTICIPANT_COUNT do
    counters[participant] = {}
    for monIndex = 1, TEAM_SIZE do
      counters[participant][monIndex] = zeroCounterRow()
    end
  end
  return counters
end

-- A round result carries the complete counter matrix the event
-- producer reports: four participants, three mons each, every source
-- counter present. A legitimate zero is a present zero; a missing
-- field is missing producer data and refuses without mutation.
---@param raw unknown
---@param what string
---@return table<string, unknown> normalized dense counters
local function normalizeCounters(raw, what)
  local counters = zeroCounters()
  if type(raw) ~= "table" then
    fail("POKEATHLON_COURSE_INVALID", what .. " counters arrive as records", {})
  end
  assert(type(raw) == "table", "counters read as records")
  for participant = 1, PARTICIPANT_COUNT do
    local participantCounters = raw[participant]
    if type(participantCounters) ~= "table" then
      fail("POKEATHLON_COURSE_INVALID", what .. " counters arrive as records", {})
    end
    assert(type(participantCounters) == "table", "participant counters read as records")
    for monIndex = 1, TEAM_SIZE do
      local record = participantCounters[monIndex]
      if type(record) ~= "table" then
        fail("POKEATHLON_COURSE_INVALID", what .. " counters arrive as records", {})
      end
      assert(type(record) == "table", "mon counters read as records")
      for _, field in ipairs(COUNTER_FIELDS) do
        local value = record[field]
        if not isInteger(value) or value < 0 or value > COUNTER_CAP then
          fail("POKEATHLON_COURSE_INVALID", what .. " carries an invalid " .. field .. " counter", {})
        end
        counters[participant][monIndex][field] = value --[[@as integer]]
      end
    end
  end
  return counters
end

-- The one canonical compiled shape: the team compiler emits a single
-- { teams = ... } record keyed by zero-based member index. No alias
-- negotiation at admission.
---@param raw unknown
---@return table<integer, unknown> the team table keyed by zero-based member
local function teamTableOf(raw)
  assert(type(raw) == "table", "course teams arrive as a table")
  local record = raw --[[@as table<string, unknown>]]
  if type(record.teams) ~= "table" then
    fail("POKEATHLON_COURSE_INVALID", "course teams arrive in the compiled shape", {})
  end
  return record.teams --[[@as table<integer, unknown>]]
end

---@param teams table<integer, unknown>
---@param member integer zero-based member index
---@return table<string, unknown>
local function teamAt(teams, member)
  local record = teams[member]
  if type(record) ~= "table" then
    fail("POKEATHLON_COURSE_INVALID", "course teams miss member " .. member, { member = member })
  end
  assert(type(record) == "table", "course team records read as tables")
  return record --[[@as table<string, unknown>]]
end

---@param record table<string, unknown>
---@param member integer
---@return string[] three species keys
local function speciesOf(record, member)
  local species = record.species
  if type(species) ~= "table" or #species ~= TEAM_SIZE then
    fail("POKEATHLON_COURSE_INVALID", "course team " .. member .. " names three species", { member = member })
  end
  assert(type(species) == "table", "team species read as a list")
  local out = {}
  for seat = 1, TEAM_SIZE do
    local key = species[seat]
    if type(key) ~= "string" or key == "" then
      fail("POKEATHLON_COURSE_INVALID", "course team " .. member .. " names three species", { member = member })
    end
    out[seat] = key --[[@as string]]
  end
  return out
end

---@param args table<string, unknown>
---@return table<string, unknown> the mon service
local function monServiceOf(args)
  local mons = args.mons
  assert(type(mons) == "table", "a course requires the mon service")
  local service = mons --[[@as table<string, unknown>]]
  for _, method in ipairs({ "partyCount", "partyMon", "partyAprijuice", "monGender", "catalog" }) do
    assert(type(service[method]) == "function", "a course requires the mon service " .. method)
  end
  return service
end

-- Admits one solo course: freezes the selected party members with their
-- custody rows and daily performance, then draws the three opposing
-- source teams from the course pool (the hard pool for a supreme course)
-- with the swap-remove draw the source uses. Admission writes nothing to
-- the live party; an illegal selection draws nothing.
---@param args { mons: table<string, unknown>, courseId: integer, selectedSlots: integer[], dayOfMonth: integer, stream: unknown, teams: table<string, unknown>, supreme: boolean? }
---@return PokeathlonCourse
function PokeathlonCourse.new(args)
  assert(type(args) == "table", "a course requires its admission facts")
  local mons = monServiceOf(args)
  local courseId = args.courseId
  if
    not isInteger(courseId) or COURSE_EVENTS[
      courseId --[[@as integer]]
    ] == nil
  then
    fail("POKEATHLON_COURSE_INVALID", "a solo course names one of the five solo courses", {
      courseId = courseId,
    })
  end
  local soloCourseId = courseId --[[@as integer]]
  local slots = args.selectedSlots
  local day = args.dayOfMonth
  if not isInteger(day) or day < 1 or day > 31 then
    fail("POKEATHLON_COURSE_INVALID", "a course admission reads one calendar day", { day = day })
  end
  local admissionDay = day --[[@as integer]]
  assert(
    type(args.stream) == "table" and type(args.stream.nextU16) == "function",
    "a course requires its source draw stream"
  )
  local teamsRaw = args.teams
  if type(teamsRaw) ~= "table" then
    fail("POKEATHLON_COURSE_INVALID", "a course requires the compiled opposing teams", {})
  end
  local teams = teamTableOf(teamsRaw --[[@as table<string, unknown>]])
  local supreme = args.supreme == true
  local catalog = mons.catalog(mons) --[[@as table<string, unknown>]]

  if type(slots) ~= "table" or #slots ~= TEAM_SIZE then
    fail("POKEATHLON_COURSE_INVALID", "a solo course selects exactly three party members", {})
  end
  assert(type(slots) == "table", "selected slots read as a list")
  local partyCount = mons.partyCount(mons) --[[@as integer]]
  local seenSlots = {}
  local playerMons = {}
  local playerSpecies = {}
  for position = 1, TEAM_SIZE do
    local slot0 = slots[position]
    if not isInteger(slot0) or slot0 < 0 or slot0 >= partyCount or seenSlots[slot0] == true then
      fail("POKEATHLON_COURSE_INVALID", "a solo course selects three distinct occupied party slots", {
        slot = slot0,
      })
    end
    seenSlots[
      slot0 --[[@as integer]]
    ] = true
    local slot0Integer = slot0 --[[@as integer]]
    local mon = copyValue(mons.partyMon(mons, slot0Integer)) --[[@as table<string, unknown>]]
    if mon.isEgg == true then
      fail("POKEATHLON_COURSE_INVALID", "an egg cannot enter a solo course", { slot = slot0Integer })
    end
    local mods = copyValue(mons.partyAprijuice(mons, slot0Integer)) --[[@as table<string, integer>]]
    local form = mon.form
    if form == nil then
      form = 0
    end
    local formRecord = catalog.form(catalog, mon.species, form) --[[@as table<string, unknown>]]
    local bounds = formRecord.performance --[[@as table<string, { base: integer, min: integer, max: integer }>]]
    local performance = PokeathlonPerformance.calculate(mon, admissionDay, mods, bounds)
    local genderCode = mons.monGender(mons, slot0Integer)
    local isShiny = false
    if type(mon.origin) == "table" and type(mon.origin.trainerId) == "number" then
      isShiny = Personality.shiny(mon.origin.trainerId, mon.personality)
    end
    local base = {}
    for _, stat in ipairs(PokeathlonPerformance.STAT_ORDER) do
      base[stat] = performance[stat].base
    end
    playerMons[position] = {
      slot = slot0Integer,
      species = mon.species,
      form = form,
      personality = mon.personality,
      genderCode = genderCode,
      isShiny = isShiny,
      performance = performance,
      aprijuice = mods,
      base = base,
    }
    playerSpecies[position] = mon.species
  end

  -- Opposing teams: the source swap-remove draw over the five-team pool
  -- for this course, offset into the hard pool for a supreme course.
  local stream = args.stream
  local pool = {}
  for offset = 0, NPC_TEAMS_PER_COURSE - 1 do
    pool[offset + 1] = offset
  end
  local poolStart = soloCourseId * NPC_TEAMS_PER_COURSE + (supreme and NPC_TEAMS_HARD_START or 0)
  local opponents = {}
  local remaining = NPC_TEAMS_PER_COURSE
  for _ = 1, PARTICIPANT_COUNT - 1 do
    local at = drawFrom(stream, "pokeathlon:npc_team") % remaining + 1
    local offset = pool[at]
    pool[at] = pool[remaining]
    remaining = remaining - 1
    local member = poolStart + offset
    local record = teamAt(teams, member)
    local species = speciesOf(record, member)
    if record.form ~= 0 then
      fail("POKEATHLON_COURSE_INVALID", "course teams field form zero", { member = member })
    end
    local npcMons = {}
    for seat = 1, TEAM_SIZE do
      local speciesKey = species[seat]
      -- Native NPC setup copies the compiled form performance bytes
      -- directly: no daily player projection, no date or nature
      -- adjustment. The canonical form facts carry those bytes as each
      -- stat's base, so stars read the base at modifier zero.
      local formRecord = catalog.form(catalog, speciesKey, 0)
      local bounds = formRecord.performance
      assert(type(bounds) == "table", "npc form facts carry performance")
      local performance = {}
      local base = {}
      for _, stat in ipairs(PokeathlonPerformance.STAT_ORDER) do
        local statBounds = bounds[stat]
        assert(type(statBounds) == "table", "npc form facts carry stat " .. stat)
        local statRecord = statBounds --[[@as table<string, unknown>]]
        base[stat] = statRecord.base
        performance[stat] = {
          base = statRecord.base,
          min = statRecord.min,
          stars = statRecord.base,
          max = statRecord.max,
          modifier = 0,
        }
      end
      local speciesRecord = catalog.species(catalog, speciesKey) --[[@as table<string, unknown>]]
      npcMons[seat] = {
        species = speciesKey,
        form = 0,
        personality = 0,
        genderCode = genderCodeFor(speciesRecord.genderRatio),
        isShiny = false,
        performance = performance,
        aprijuice = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
        base = base,
      }
    end
    opponents[#opponents + 1] = {
      species = species,
      mons = npcMons,
      npcTeam = member + 1,
      memberIndex = member,
    }
  end

  local participants = { { species = playerSpecies, mons = playerMons } }
  for _, opponent in ipairs(opponents) do
    participants[#participants + 1] = opponent
  end
  -- Challenge bonus per team: 75 minus the summed base performance of
  -- the team's three Pokemon, every stat counting one past its base,
  -- clamped into 0..75.
  local challengeBonus = {}
  for participant = 1, PARTICIPANT_COUNT do
    local bonus = 75
    local teamMons = participants[participant].mons --[[@as table]]
    for _, snapshot in ipairs(teamMons) do
      local base = snapshot.base --[[@as table<string, integer>]]
      for _, stat in ipairs(PokeathlonPerformance.STAT_ORDER) do
        bonus = bonus - (base[stat] + 1)
      end
    end
    if bonus > 75 then
      bonus = 75
    elseif bonus < 0 then
      bonus = 0
    end
    challengeBonus[participant] = bonus
  end

  NEXT_RUN_ID = NEXT_RUN_ID + 1
  return setmetatable({
    _runId = "pokeathlon-run#" .. NEXT_RUN_ID,
    _roundTokens = {},
    _settlementPrep = nil,
    _mons = mons,
    _stream = stream,
    _courseId = soloCourseId,
    _events = copyValue(COURSE_EVENTS[soloCourseId]),
    _participants = participants,
    _challengeBonus = challengeBonus,
    _rounds = {},
    _counters = zeroCounters(),
    _instructions = 0,
    _cancelled = false,
    _settled = false,
    _result = nil,
  }, PokeathlonCourse)
end

---@return integer[] the course events in source order
function PokeathlonCourse:events()
  return copyValue(self._events)
end

---@return table<string, unknown>[] detached participant snapshots in source order
function PokeathlonCourse:participants()
  return copyValue(self._participants)
end

-- The opaque per-round admission token a finished event result must
-- carry by identity: one token is issued per round of this exact
-- course instance, and only that issued table admits its round.
-- Course type and species seats ride along as presentation facts;
-- they are not the identity proof, so a previous run of the same
-- course with the same teams can never spend this run's token.
---@return table<string, unknown> the issued admission token for the next round
function PokeathlonCourse:admission()
  local roundIndex = #self._rounds
  local token = self._roundTokens[roundIndex + 1]
  if token ~= nil then
    return token
  end
  local participants = {}
  for index, participant in ipairs(self._participants) do
    participants[index] = copyValue(participant.species)
  end
  token = {
    runId = self._runId,
    courseId = self._courseId,
    roundIndex = roundIndex,
    eventId = self._events[roundIndex + 1],
    participants = participants,
  }
  self._roundTokens[roundIndex + 1] = token
  return token
end

---@return boolean true once every round has been accepted
function PokeathlonCourse:isComplete()
  return #self._rounds == #self._events
end

-- Accepts the one semantic result for the expected next event: four raw
-- source-width scores in participant order, the per-mon counters of every
-- participant, and the instruction count. Points and ranks derive here;
-- a refused result changes nothing.
---@param eventId integer
---@param result { admission: table<string, unknown>, courseId: integer, roundIndex: integer, participants: string[][], scores: integer[], counters: table<string, unknown>, instructions: integer }
---@return table<string, unknown>
function PokeathlonCourse:acceptRoundResult(eventId, result)
  if self._cancelled then
    fail("POKEATHLON_COURSE_INVALID", "a cancelled course accepts no rounds", {})
  end
  if #self._rounds >= #self._events then
    fail("POKEATHLON_COURSE_INVALID", "a completed course accepts no further rounds", {})
  end
  local expected = self._events[#self._rounds + 1]
  if not isInteger(eventId) or eventId ~= expected then
    fail("POKEATHLON_COURSE_INVALID", "rounds arrive once in course order", { eventId = eventId, expected = expected })
  end
  if type(result) ~= "table" then
    fail("POKEATHLON_COURSE_INVALID", "a round result carries its source scores", {})
  end
  assert(type(result) == "table", "round results read as records")
  -- Round admission binds the result to this course instance by the
  -- exact token admission issued for the expected round. A token
  -- from another run (even the same course type with the same
  -- species teams), a replayed earlier round, or a hand-built
  -- lookalike refuses before anything mutates.
  if result.admission ~= self:admission() then
    fail("POKEATHLON_COURSE_INVALID", "a round result carries this run's admission token", {
      eventId = eventId,
    })
  end
  local scores = result.scores
  if type(scores) ~= "table" or #scores ~= PARTICIPANT_COUNT then
    fail("POKEATHLON_COURSE_INVALID", "a round result carries one raw score per participant", {})
  end
  assert(type(scores) == "table", "round scores read as a list")
  local rawScores = {}
  for participant = 1, PARTICIPANT_COUNT do
    local score = scores[participant]
    if not isInteger(score) or score < 0 or score > RECORD_SCORE_MAX or score == NO_RECORD_SCORE then
      fail(
        "POKEATHLON_COURSE_INVALID",
        "raw scores stay inside the source record width and never carry the no-record sentinel",
        {
          participant = participant,
          score = score,
        }
      )
    end
    rawScores[participant] = score --[[@as integer]]
  end
  local instructions = result.instructions
  if not isInteger(instructions) or instructions < 0 or instructions > COUNTER_CAP then
    fail("POKEATHLON_COURSE_INVALID", "a round result carries a whole instruction count", {})
  end
  local counters = normalizeCounters(result.counters, "round result")

  local ranks = ranksForScores(rawScores, eventId)
  local points = pointsForScores(eventId, rawScores, ranks)
  local worstRank = 0
  for participant = 1, PARTICIPANT_COUNT do
    if ranks[participant] > worstRank then
      worstRank = ranks[participant]
    end
  end
  self._rounds[#self._rounds + 1] = {
    eventId = eventId,
    scores = rawScores,
    points = points,
    ranks = ranks,
    wonRound = ranks[1] == 0,
    lastInRound = ranks[1] == worstRank,
  }
  for participant = 1, PARTICIPANT_COUNT do
    for monIndex = 1, TEAM_SIZE do
      for _, field in ipairs(COUNTER_FIELDS) do
        local nextValue = self._counters[participant][monIndex][field] + counters[participant][monIndex][field]
        if nextValue > COUNTER_CAP then
          nextValue = COUNTER_CAP
        end
        self._counters[participant][monIndex][field] = nextValue
      end
    end
  end
  self._instructions = math.min(COUNTER_CAP, self._instructions + instructions)
  return { accepted = true, eventId = eventId, points = copyValue(points), ranks = copyValue(ranks) }
end

-- The ceremony effort kind: one draw starts the cycle, then the first
-- kind some Pokemon has a nonzero count for wins the prize. Returns nil
-- counter field when no Pokemon has any of the four counts.
---@param counters table<string, unknown>
---@return string?
function PokeathlonCourse:_effortKindField(counters)
  local kind = drawFrom(self._stream, "pokeathlon:effort_prize") % #EFFORT_KINDS
  for _ = 1, #EFFORT_KINDS do
    local field = EFFORT_KINDS[kind + 1]
    local found = false
    for participant = 1, PARTICIPANT_COUNT do
      for monIndex = 1, TEAM_SIZE do
        if counters[participant][monIndex][field] > 0 then
          found = true
          break
        end
      end
      if found then
        break
      end
    end
    if found then
      return field
    end
    kind = (kind + 1) % #EFFORT_KINDS
  end
  return nil
end

-- The completed course result: raw scores beside converted points per
-- round, every team's capped total with its challenge bonus and ceremony
-- awards, the player's place after the drawing lots break a tied first
-- place, and the aggregated counters and award count settlement reads.
-- Computed once; a partial or cancelled course has no result.
---@return table<string, unknown>
function PokeathlonCourse:result()
  if self._result ~= nil then
    return copyValue(self._result --[[@as table<string, unknown>]])
  end
  if self._cancelled then
    fail("POKEATHLON_COURSE_INVALID", "a cancelled course yields no result", {})
  end
  if #self._rounds < #self._events then
    fail("POKEATHLON_COURSE_INVALID", "a partial course has no final result", {})
  end

  local eventPoints = {}
  for participant = 1, PARTICIPANT_COUNT do
    local sum = 0
    for _, round in ipairs(self._rounds) do
      sum = sum + round.points[participant]
    end
    eventPoints[participant] = sum
  end

  local effortField = self:_effortKindField(self._counters)
  local maxPoints = 0
  local maxEffort = 0
  for participant = 1, PARTICIPANT_COUNT do
    for monIndex = 1, TEAM_SIZE do
      local row = self._counters[participant][monIndex]
      if row.points > maxPoints then
        maxPoints = row.points
      end
      if effortField ~= nil and row[effortField] > maxEffort then
        maxEffort = row[effortField]
      end
    end
  end

  local awardPoints = {}
  local awardCounts = {}
  for participant = 1, PARTICIPANT_COUNT do
    local points = 0
    local count = 0
    for monIndex = 1, TEAM_SIZE do
      local row = self._counters[participant][monIndex]
      if row.failures == 0 and row.falls == 0 and row.selfImpedes == 0 then
        points = points + 10
        count = count + 1
      end
      if row.points == maxPoints then
        points = points + 20
        count = count + 1
      end
      if effortField ~= nil and row[effortField] == maxEffort then
        points = points + 10
        count = count + 1
      end
    end
    awardPoints[participant] = points
    awardCounts[participant] = count
  end

  local totals = {}
  for participant = 1, PARTICIPANT_COUNT do
    local total = eventPoints[participant] + self._challengeBonus[participant] + awardPoints[participant]
    if total > POINTS_CAP then
      total = POINTS_CAP
    end
    totals[participant] = total
  end

  local places = {}
  for participant = 1, PARTICIPANT_COUNT do
    local better = 0
    for other = 1, PARTICIPANT_COUNT do
      if other ~= participant and totals[other] > totals[participant] then
        better = better + 1
      end
    end
    places[participant] = better
  end

  -- A tied first place draws lots: one further draw starts the lot
  -- rotation, the highest lot among the tied teams wins, and every other
  -- tied team keeps the shared second place. Totals never move.
  local lotsStart = drawFrom(self._stream, "pokeathlon:drawing_lots") % PARTICIPANT_COUNT
  local tiedFirst = {}
  for participant = 1, PARTICIPANT_COUNT do
    if places[participant] == 0 then
      tiedFirst[#tiedFirst + 1] = participant
    end
  end
  if #tiedFirst > 1 then
    local winner = tiedFirst[1]
    local winningLot = -1
    for _, participant in ipairs(tiedFirst) do
      local lot = (participant - 1 - lotsStart) % PARTICIPANT_COUNT
      if lot > winningLot then
        winningLot = lot
        winner = participant
      end
    end
    for _, participant in ipairs(tiedFirst) do
      places[participant] = participant == winner and 0 or 1
    end
  end

  local fewest = totals[1]
  for participant = 2, PARTICIPANT_COUNT do
    if totals[participant] < fewest then
      fewest = totals[participant]
    end
  end

  local playerTeam = copyValue(self._participants[1].mons)
  local result = {
    courseId = self._courseId,
    rounds = copyValue(self._rounds),
    totals = totals,
    totalPoints = totals[1],
    rank = places[1],
    places = places,
    wonCourse = places[1] == 0,
    lastInCourse = totals[1] == fewest,
    challengeBonus = self._challengeBonus[1],
    challengeBonuses = copyValue(self._challengeBonus),
    awardPoints = awardPoints,
    bonuses = awardCounts[1],
    awardCounts = awardCounts,
    instructions = self._instructions,
    counters = copyValue(self._counters),
    team = playerTeam,
    eventPoints = eventPoints,
  }
  self._result = result
  return copyValue(result)
end

-- The one settlement operation for a completed course: stages the
-- achievements candidate from the course-owned canonical completion,
-- the wallet award, and the milestone flag writes together, then
-- publishes all three exactly once. This course is the only
-- authority that supplies a completion: the private canonical result
-- never leaves the course, detached views callers hold stage nothing,
-- and exactly one settlement ever publishes per course (a stale
-- staging may be replaced and retried until one publishes). Publication
-- checks every child result; flag notifications flush through the
-- flag owner's deferred batch only after wallet, records, and the
-- course's own consumed state are coherent, so a throwing listener
-- cannot strand a half-published settlement or double an award.
---@param saveOwner table<string, unknown>
---@param mart table<string, unknown>
---@param flags table<string, unknown>
---@return table<string, unknown>|nil preparation
function PokeathlonCourse:prepareSettlement(saveOwner, mart, flags)
  if self._settled then
    return nil
  end
  -- Any unconsumed preparation is replaceable: claiming the new
  -- token below invalidates the previous one by identity (its
  -- isCurrent reads this course's current token), so abandoning a
  -- still-current preparation without publishing — or a stale one —
  -- can always restage instead of locking the course forever. Only
  -- a published settlement (settled) refuses new staging.
  assert(
    type(flags) == "table" and type(flags.prepareFlagWrites) == "function",
    "settlement prevalidates its flag owner"
  )
  -- Computing the result fixes the canonical completion privately;
  -- the detached view callers may hold never stages anything.
  local canonical = self:result()
  assert(type(canonical) == "table", "a completed course yields its result")
  assert(self._result ~= nil, "a completed course owns its canonical result")
  assert(type(saveOwner.prepareSettlement) == "function", "settlement stages through the achievements owner")
  -- The achievements owner validates and retains its candidate
  -- privately during preparation, before any sibling owner commits.
  local savePrep = saveOwner:prepareSettlement(self._result)
  assert(type(savePrep) == "table" and type(savePrep.publish) == "function", "achievements stage for publication")
  local savePrepRecord = savePrep --[[@as table<string, unknown>]]
  local flagWrites = savePrepRecord.flagWrites
  assert(type(flagWrites) == "table", "achievements name their milestone flag writes")
  local flagPrep = flags:prepareFlagWrites(flagWrites)
  assert(type(flagPrep) == "table" and type(flagPrep.publish) == "function", "flag writes stage for publication")
  local awardPrep = mart:prepareAthletePointsAward(self._result.totalPoints)
  if awardPrep == nil then
    return nil
  end
  -- One current prepared token per course, claimed only once every
  -- child staged successfully. Replacing a stale token invalidates
  -- the superseded preparation (its isCurrent reads this claim).
  local awardPrepRecord = awardPrep --[[@as table<string, unknown>]]
  local token = {} ---@type table<string, unknown>
  local published = false
  local function isCurrent()
    return not published
      and not self._settled
      and self._settlementPrep == token
      and savePrepRecord.isCurrent() == true
      and awardPrepRecord.isCurrent() == true
      and flagPrep.isCurrent() == true
  end
  local function abandon()
    if self._settlementPrep == token then
      self._settlementPrep = nil
    end
  end
  local function publish()
    if published then
      return false
    end
    if not isCurrent() then
      abandon()
      return false
    end
    -- The wallet publishes first: its live-shop refusal is the one
    -- publication-time refusal left, and it must land (checked)
    -- before any other owner moves. Every child was validated at
    -- preparation and rechecked current above, so the remaining
    -- publications cannot fail.
    if awardPrepRecord.publish() ~= true then
      abandon()
      return false
    end
    published = true
    assert(savePrepRecord.publish() == true, "the validated achievements candidate publishes")
    self._settled = true
    abandon()
    -- Flag writes apply and notify last, through the deferred batch:
    -- wallet, records, and this course are already coherent, so a
    -- listener failure propagates against a committed settlement and
    -- can never re-open it or re-award.
    flagPrep.publish()
    return true
  end
  token = {
    isCurrent = isCurrent,
    publish = publish,
    -- Aggregate change word: the wallet award, the achievements
    -- candidate, or a closed milestone flag each count, so a capped
    -- wallet never reports an unchanged settlement that moved
    -- records and milestones.
    changed = awardPrepRecord.changed == true or savePrepRecord.changed == true or #flagWrites > 0,
    credited = awardPrepRecord.credited,
    flagWrites = copyValue(flagWrites),
  }
  self._settlementPrep = token
  return token
end

-- Cancels an unfinished course: no round lands afterwards and no result
-- or reward basis ever comes out of it.
---@return table<string, unknown>
function PokeathlonCourse:cancel()
  if self._cancelled then
    fail("POKEATHLON_COURSE_INVALID", "a course cancels exactly once", {})
  end
  if #self._rounds >= #self._events then
    fail("POKEATHLON_COURSE_INVALID", "a completed course cannot cancel", {})
  end
  self._cancelled = true
  return { cancelled = true }
end

return PokeathlonCourse
