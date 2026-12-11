-- Owns the persisted solo Pokeathlon achievements bucket: species course
-- medals (a five-bit mask per species, never a property of an individual
-- mon), the five winner-only course records, the ten solo event top-five
-- ranking lists with their play counts and best points, the source
-- statistics, and the three friendship-room statues. One completed course
-- result stages a single revision-checked settlement candidate holding
-- every achievement write plus the milestone flag writes the result
-- closes; publication is single-use. The Athlete Point wallet itself
-- stays with the mart owner. Pure domain module: no love dependency.
-- Source: src/pokeathlon/pokeathlon_course_flow.c (SaveResults and its
-- record, medal, statistic and statue routines),
-- src/pokeathlon/pokeathlon_save.c (medal bits, athlete point saturation),
-- src/pokeathlon/pokeathlon_util_scores.c (event thresholds), and
-- src/field/scrcmd_pokemon_misc.c (statistic query ids and the fan-count
-- adjustment) in the retail decompilation.

local Errors = require("libs.errors.src.Errors")
local GameSaveErrors = require("libs.hgss.src.save.GameSaveErrors")

---@class PokeathlonSave
---@field private _bucket table<string, unknown>
---@field private _revision integer
local PokeathlonSave = {}
PokeathlonSave.__index = PokeathlonSave

PokeathlonSave.SCHEMA = "g4-pokeathlon-v1"

local COURSE_COUNT = 5
local EVENT_COUNT = 10
local TEAM_SIZE = 3
local TOP_ENTRIES = 5
local NO_RECORD_SCORE = 0xFFFF
local POINTS_CAP = 999
local EVENT_POINTS_CAP = 200
local STATISTIC_MAX = 9999999
local U16_MAX = 0xFFFF
local MEDAL_MASK_ALL = 31

-- Source milestone flags, set when their predicates first close.
local FLAG_ALL_COURSE_RECORDS = 239
local FLAG_ALL_MEDALS_FOR_A_SPECIES = 240
local FLAG_ALL_EVENT_TARGETS = 241

-- Per-event record order: event 0 (Hurdle Dash) is lower-is-better, the
-- other nine are higher-is-better.
local LOWER_IS_BETTER = { [0] = true }

-- The score each event's top record must strictly beat for the
-- all-targets milestone, in native event order.
local EVENT_TARGETS = { 3000, 35, 40, 80, 40, 350, 12288, 70, 30, 3 }

-- The scalar statistic fields in source order.
local STATISTIC_FIELDS = {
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
}

-- The per-mon counters a result aggregates into statistics, in source
-- order, each naming its statistic field.
local COUNTER_STATISTICS = {
  { counter = "failures", statistic = "monFailures" },
  { counter = "jumps", statistic = "monJumps" },
  { counter = "points", statistic = "monPointsEarned" },
  { counter = "tackles", statistic = "monTackles" },
  { counter = "falls", statistic = "monFalls" },
  { counter = "dashes", statistic = "monDashes" },
  { counter = "switches", statistic = "monSwitches" },
  { counter = "selfImpedes", statistic = "monSelfImpedes" },
}

---@param message string
local function invalid(message)
  Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, message, { bucket = "pokeathlon" })
end

---@param value unknown
---@param low integer
---@param high integer
---@return boolean
local function integerIn(value, low, high)
  return type(value) == "number" and value % 1 == 0 and value >= low and value <= high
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

---@param left unknown
---@param right unknown
---@return boolean
local function valuesEqual(left, right)
  if type(left) ~= type(right) then
    return false
  end
  if type(left) ~= "table" then
    return left == right
  end
  for key, value in pairs(left) do
    if not valuesEqual(value, right[key]) then
      return false
    end
  end
  for key in pairs(right) do
    if left[key] == nil then
      return false
    end
  end
  return true
end

---@param value unknown
---@param keys table<string, boolean>
---@param what string
local function checkKeys(value, keys, what)
  if type(value) ~= "table" then
    invalid(what .. " must be a record")
  end
  assert(type(value) == "table", "achievements read as records")
  for key in pairs(value) do
    if keys[key] ~= true then
      invalid(what .. " carries an unknown field")
    end
  end
end

---@param value unknown
---@param length integer
---@param what string
---@return table<integer, unknown>
local function checkArray(value, length, what)
  if type(value) ~= "table" or #value ~= length then
    invalid(what .. " must carry exactly " .. length .. " records")
  end
  assert(type(value) == "table", "achievement arrays read as tables")
  local count = 0
  for key in pairs(value) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > length then
      invalid(what .. " must be a dense record array")
    end
    count = count + 1
  end
  if count ~= length then
    invalid(what .. " must be a dense record array")
  end
  return value --[[@as table<integer, unknown>]]
end

---@param value unknown
---@param length integer
---@param what string
---@return table<integer, unknown>
local function checkArray0(value, length, what)
  if type(value) ~= "table" then
    invalid(what .. " must carry exactly " .. length .. " records")
  end
  assert(type(value) == "table", "achievement arrays read as tables")
  local count = 0
  for key in pairs(value) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 0 or key > length - 1 then
      invalid(what .. " must be a dense record array")
    end
    count = count + 1
  end
  if count ~= length then
    invalid(what .. " must carry exactly " .. length .. " records")
  end
  return value --[[@as table<integer, unknown>]]
end

---@param mon unknown
---@param what string
---@return table<string, unknown>
local function validateRecordMon(mon, what)
  checkKeys(mon, { species = true, form = true, genderCode = true, isShiny = true, personality = true }, what)
  assert(type(mon) == "table", "record mons read as records")
  local record = mon --[[@as table<string, unknown>]]
  if type(record.species) ~= "string" then
    invalid(what .. " carries its species key")
  end
  if
    not integerIn(record.form, 0, 31)
    or not integerIn(record.genderCode, 0, 2)
    or not integerIn(record.personality, 0, 4294967295)
    or type(record.isShiny) ~= "boolean"
  then
    invalid(what .. " carries invalid facts")
  end
  return {
    species = record.species,
    form = record.form,
    genderCode = record.genderCode,
    isShiny = record.isShiny,
    personality = record.personality,
  }
end

---@param record unknown
---@return table<string, unknown>
local function validateCourseRecord(record)
  checkKeys(record, { totalPoints = true, roundPoints = true, team = true }, "a course record")
  assert(type(record) == "table", "course records read as records")
  local course = record --[[@as table<string, unknown>]]
  if not integerIn(course.totalPoints, 0, POINTS_CAP) then
    invalid("a course record total is invalid")
  end
  local roundPoints = checkArray(course.roundPoints, TEAM_SIZE, "a course record round points")
  local canonicalRounds = {}
  for index = 1, TEAM_SIZE do
    local points = roundPoints[index]
    if not integerIn(points, 0, POINTS_CAP) then
      invalid("a course record round score is invalid")
    end
    canonicalRounds[index] = points
  end
  local team = checkArray(course.team, TEAM_SIZE, "a course record team")
  local canonicalTeam = {}
  for index = 1, TEAM_SIZE do
    local mon = validateRecordMon(team[index], "a course record mon")
    if course.totalPoints == 0 and mon.species ~= "" then
      invalid("an empty course record carries no team")
    end
    if course.totalPoints ~= 0 and mon.species == "" then
      invalid("a course record team names its species")
    end
    canonicalTeam[index] = mon
  end
  return { totalPoints = course.totalPoints, roundPoints = canonicalRounds, team = canonicalTeam }
end

---@param entry unknown
---@return table<string, unknown>
local function validateEventEntry(entry)
  checkKeys(entry, { score = true, team = true }, "an event record entry")
  assert(type(entry) == "table", "event record entries read as records")
  local record = entry --[[@as table<string, unknown>]]
  if not integerIn(record.score, 0, U16_MAX) then
    invalid("an event record score is invalid")
  end
  local team = checkArray(record.team, TEAM_SIZE, "an event record team")
  local canonicalTeam = {}
  for index = 1, TEAM_SIZE do
    -- Native solo event records persist (form << 10) + species for every
    -- seat, so each entry keeps its form beside its species.
    local mon = team[index]
    checkKeys(mon, { species = true, form = true }, "an event record mon")
    assert(type(mon) == "table", "event record mons read as records")
    local monRecord = mon --[[@as table<string, unknown>]]
    if type(monRecord.species) ~= "string" or not integerIn(monRecord.form, 0, 31) then
      invalid("an event record team names its species and form")
    end
    if record.score == NO_RECORD_SCORE and monRecord.species ~= "" then
      invalid("an empty event record entry carries no team")
    end
    if record.score ~= NO_RECORD_SCORE and monRecord.species == "" then
      invalid("an event record team names its species")
    end
    canonicalTeam[index] = { species = monRecord.species, form = monRecord.form }
  end
  return { score = record.score, team = canonicalTeam }
end

---@param record unknown
---@return table<string, unknown>
local function validateEventRecord(record)
  checkKeys(record, { timesPlayed = true, entries = true }, "an event record")
  assert(type(record) == "table", "event records read as records")
  local event = record --[[@as table<string, unknown>]]
  if not integerIn(event.timesPlayed, 0, STATISTIC_MAX) then
    invalid("an event record play count is invalid")
  end
  local entries = checkArray(event.entries, TOP_ENTRIES, "an event record ranking")
  local canonicalEntries = {}
  for index = 1, TOP_ENTRIES do
    canonicalEntries[index] = validateEventEntry(entries[index])
  end
  return { timesPlayed = event.timesPlayed, entries = canonicalEntries }
end

---@param statistics unknown
---@return table<string, unknown>
local function validateStatistics(statistics)
  checkKeys(statistics, {
    playTime = true,
    coursesJoined = true,
    courseFirstPlaces = true,
    courseLastPlaces = true,
    bonusesEarned = true,
    monInstructions = true,
    monFailures = true,
    monJumps = true,
    monPointsEarned = true,
    monTackles = true,
    monFalls = true,
    monDashes = true,
    monSwitches = true,
    monSelfImpedes = true,
    linkCoursesJoined = true,
    linkCourseFirstPlaces = true,
    linkCourseLastPlaces = true,
    eventFirstPlaces = true,
    eventLastPlaces = true,
    fanCount = true,
  }, "the achievements statistics")
  assert(type(statistics) == "table", "statistics read as records")
  local stats = statistics --[[@as table<string, unknown>]]
  local canonical = {}
  for _, field in ipairs(STATISTIC_FIELDS) do
    local value = stats[field]
    if not integerIn(value, 0, STATISTIC_MAX) then
      invalid("statistic " .. field .. " is invalid")
    end
    canonical[field] = value
  end
  local firstPlaces = checkArray0(stats.eventFirstPlaces, EVENT_COUNT, "per-event first places")
  local canonicalFirsts = {}
  for index = 0, EVENT_COUNT - 1 do
    local value = firstPlaces[index]
    if not integerIn(value, 0, STATISTIC_MAX) then
      invalid("a per-event first-place statistic is invalid")
    end
    canonicalFirsts[index] = value
  end
  canonical.eventFirstPlaces = canonicalFirsts
  return canonical
end

-- Validates one persisted bucket and returns a detached canonical copy.
-- Malformed current state is rejected by this owner, never repaired.
---@param bucket unknown
---@return table<string, unknown>
function PokeathlonSave.validate(bucket)
  checkKeys(bucket, {
    schema = true,
    courseRecords = true,
    eventRecords = true,
    eventBestPoints = true,
    medals = true,
    statistics = true,
    friendshipStatues = true,
  }, "the achievements bucket")
  assert(type(bucket) == "table", "the achievements bucket reads as a record")
  local record = bucket --[[@as table<string, unknown>]]
  if record.schema ~= PokeathlonSave.SCHEMA then
    invalid("the achievements bucket schema is invalid")
  end
  local courseRecords = checkArray0(record.courseRecords, COURSE_COUNT, "course records")
  local canonicalCourses = {}
  for index = 0, COURSE_COUNT - 1 do
    canonicalCourses[index] = validateCourseRecord(courseRecords[index])
  end
  local eventRecords = checkArray0(record.eventRecords, EVENT_COUNT, "event records")
  local canonicalEvents = {}
  for index = 0, EVENT_COUNT - 1 do
    canonicalEvents[index] = validateEventRecord(eventRecords[index])
  end
  local bestPoints = checkArray0(record.eventBestPoints, EVENT_COUNT, "event best points")
  local canonicalBests = {}
  for index = 0, EVENT_COUNT - 1 do
    local value = bestPoints[index]
    if not integerIn(value, 0, EVENT_POINTS_CAP) then
      invalid("an event best-points value is invalid")
    end
    canonicalBests[index] = value
  end
  if type(record.medals) ~= "table" then
    invalid("species medals read as a record")
  end
  assert(type(record.medals) == "table", "medals read as a record")
  local canonicalMedals = {}
  for species, mask in pairs(record.medals) do
    if type(species) ~= "string" or species == "" or not integerIn(mask, 0, MEDAL_MASK_ALL) then
      invalid("a species medal mask is invalid")
    end
    canonicalMedals[species] = mask
  end
  local statues = record.friendshipStatues
  if type(statues) ~= "table" then
    invalid("friendship statues read as a list")
  end
  assert(type(statues) == "table", "statues read as a list")
  local statueCount = #statues
  if statueCount ~= 0 and statueCount ~= TEAM_SIZE then
    invalid("friendship statues carry either no team or a full team")
  end
  local canonicalStatues = {}
  if statueCount == TEAM_SIZE then
    local dense = checkArray(statues, TEAM_SIZE, "friendship statues")
    for index = 1, TEAM_SIZE do
      local statue = dense[index]
      checkKeys(statue, { species = true, form = true, genderCode = true }, "a friendship statue")
      assert(type(statue) == "table", "statues read as records")
      local statueRecord = statue --[[@as table<string, unknown>]]
      if
        type(statueRecord.species) ~= "string"
        or statueRecord.species == ""
        or not integerIn(statueRecord.form, 0, 31)
        or not integerIn(statueRecord.genderCode, 0, 2)
      then
        invalid("a friendship statue carries invalid facts")
      end
      canonicalStatues[index] = {
        species = statueRecord.species,
        form = statueRecord.form,
        genderCode = statueRecord.genderCode,
      }
    end
  end
  return {
    schema = PokeathlonSave.SCHEMA,
    courseRecords = canonicalCourses,
    eventRecords = canonicalEvents,
    eventBestPoints = canonicalBests,
    medals = canonicalMedals,
    statistics = validateStatistics(record.statistics),
    friendshipStatues = canonicalStatues,
  }
end

---@return table<string, unknown>
local function emptyRecordMon()
  return { species = "", form = 0, genderCode = 0, isShiny = false, personality = 0 }
end

-- The native empty achievements: no course record, every event ranking
-- on the no-record sentinel, no medals, and every statistic at zero.
---@return table<string, unknown>
function PokeathlonSave.initial()
  local courseRecords = {}
  for index = 0, COURSE_COUNT - 1 do
    courseRecords[index] = {
      totalPoints = 0,
      roundPoints = { 0, 0, 0 },
      team = { emptyRecordMon(), emptyRecordMon(), emptyRecordMon() },
    }
  end
  local eventRecords = {}
  for index = 0, EVENT_COUNT - 1 do
    local entries = {}
    for _ = 1, TOP_ENTRIES do
      entries[#entries + 1] = {
        score = NO_RECORD_SCORE,
        team = {
          { species = "", form = 0 },
          { species = "", form = 0 },
          { species = "", form = 0 },
        },
      }
    end
    eventRecords[index] = { timesPlayed = 0, entries = entries }
  end
  local bestPoints = {}
  for index = 0, EVENT_COUNT - 1 do
    bestPoints[index] = 0
  end
  local statistics = {}
  for _, field in ipairs(STATISTIC_FIELDS) do
    statistics[field] = 0
  end
  local firstPlaces = {}
  for index = 0, EVENT_COUNT - 1 do
    firstPlaces[index] = 0
  end
  statistics.eventFirstPlaces = firstPlaces
  return {
    schema = PokeathlonSave.SCHEMA,
    courseRecords = courseRecords,
    eventRecords = eventRecords,
    eventBestPoints = bestPoints,
    medals = {},
    statistics = statistics,
    friendshipStatues = {},
  }
end

---@param bucket table<string, unknown>
---@return PokeathlonSave
local function newOwner(bucket)
  return setmetatable({ _bucket = bucket, _revision = 0 }, PokeathlonSave)
end

-- Restores the owner from one persisted bucket, validated by this owner.
---@param bucket table<string, unknown>
---@return PokeathlonSave
function PokeathlonSave.restore(bucket)
  return newOwner(PokeathlonSave.validate(bucket))
end

-- Opens the owner on one persisted bucket. A missing bucket is a
-- malformed current record, never silently empty achievements;
-- initialization lives only in named constructors and migrations.
---@param bucket table<string, unknown>
---@return PokeathlonSave
function PokeathlonSave.new(bucket)
  assert(type(bucket) == "table", "the achievements owner restores from a persisted bucket")
  return newOwner(PokeathlonSave.validate(bucket))
end

---@return table<string, unknown> a detached copy of the persisted bucket
function PokeathlonSave:capture()
  return copyValue(self._bucket)
end

-- Whether one species holds one course's medal.
---@param speciesKey string
---@param courseId integer zero-based solo course id
---@return boolean
function PokeathlonSave:hasMedal(speciesKey, courseId)
  local mask = self._bucket.medals[speciesKey] or 0
  return math.floor(mask / (2 ^ courseId)) % 2 == 1
end

-- The source statistic query behind the native stat command: event first
-- places by event id, then the scalar ids in source order, every answer
-- clamped to the source result width and unknown ids answering zero.
---@param statId integer
---@return integer
function PokeathlonSave:stat(statId)
  assert(type(statId) == "number" and statId % 1 == 0, "a statistic query names a whole id")
  local statistics = self._bucket.statistics --[[@as table<string, unknown>]]
  local value = 0
  if statId >= 0 and statId <= 9 then
    value = statistics.eventFirstPlaces[statId]
  elseif statId == 10 then
    value = statistics.courseFirstPlaces
  elseif statId == 11 then
    value = statistics.fanCount
  elseif statId == 12 then
    value = statistics.coursesJoined
  elseif statId == 13 then
    value = statistics.monInstructions
  elseif statId == 14 then
    value = statistics.monJumps
  elseif statId == 15 then
    value = statistics.monTackles
  elseif statId == 16 then
    value = statistics.monDashes
  elseif statId == 17 then
    value = statistics.monSwitches
  end
  if value > U16_MAX then
    return U16_MAX
  end
  return value --[[@as integer]]
end

-- The fan-count adjustment behind the native adjust command: add or
-- subtract by the source amount, saturating at the source width above
-- and flooring at zero below.
---@param amount integer
---@param subtract boolean?
---@return boolean whether the fan count moved
function PokeathlonSave:adjustFanCount(amount, subtract)
  assert(integerIn(amount, 0, U16_MAX), "a fan-count adjustment carries a source-width amount")
  local statistics = self._bucket.statistics --[[@as table<string, unknown>]]
  local current = statistics.fanCount --[[@as integer]]
  local nextValue
  if subtract == true then
    nextValue = math.max(0, current - amount)
  else
    nextValue = math.min(U16_MAX, current + amount)
  end
  if nextValue ~= current then
    statistics.fanCount = nextValue
    self._revision = self._revision + 1
  end
  return true
end

---@param recordScore integer
---@param score integer
---@param eventId integer
---@return boolean whether score beats the standing record in the event order
local function beatsRecord(recordScore, score, eventId)
  if recordScore == NO_RECORD_SCORE then
    return true
  end
  if LOWER_IS_BETTER[eventId] == true then
    return score < recordScore
  end
  return score > recordScore
end

---@param statistics table<string, unknown>
---@param field string|integer
---@param amount integer
local function addStatistic(statistics, field, amount)
  local current = statistics[field] --[[@as integer]]
  local nextValue = current + amount
  if nextValue > STATISTIC_MAX then
    nextValue = STATISTIC_MAX
  end
  statistics[field] = nextValue
end

---@param bucket table<string, unknown>
---@param result table<string, unknown>
---@return table<string, unknown> the settlement candidate bucket
---@return integer[] milestone flag writes the candidate closes
local function settlementCandidate(bucket, result)
  local candidate = copyValue(bucket)
  local courseId = result.courseId --[[@as integer]]
  local won = result.wonCourse == true
  local playerTeam = result.team --[[@as table]]
  local flagWrites = {}

  if won then
    for _, snapshot in ipairs(playerTeam) do
      local species = snapshot.species --[[@as string]]
      local mask = candidate.medals[species] or 0
      candidate.medals[species] = mask + 2 ^ courseId - (math.floor(mask / (2 ^ courseId)) % 2) * (2 ^ courseId)
    end
    for _, snapshot in ipairs(playerTeam) do
      if candidate.medals[snapshot.species] == MEDAL_MASK_ALL then
        flagWrites[#flagWrites + 1] = FLAG_ALL_MEDALS_FOR_A_SPECIES
        break
      end
    end
  end

  local rounds = result.rounds --[[@as table]]
  local statistics = candidate.statistics --[[@as table<string, unknown>]]

  -- Solo event best points follow the standing top record of each event
  -- before this course's scores enter the rankings.
  for _, round in ipairs(rounds) do
    local eventId = round.eventId --[[@as integer]]
    local standing = candidate.eventRecords[eventId].entries[1].score
    if beatsRecord(standing, round.scores[1], eventId) then
      candidate.eventBestPoints[eventId] = round.points[1]
    end
  end

  if won then
    local record = candidate.courseRecords[courseId]
    local total = result.totalPoints --[[@as integer]]
    if total > record.totalPoints then
      local roundPoints = {}
      local team = {}
      for index, round in ipairs(rounds) do
        roundPoints[index] = math.min(POINTS_CAP, round.points[1])
      end
      for index, snapshot in ipairs(playerTeam) do
        team[index] = {
          species = snapshot.species,
          form = snapshot.form,
          genderCode = snapshot.genderCode,
          isShiny = snapshot.isShiny,
          personality = snapshot.personality,
        }
      end
      candidate.courseRecords[courseId] = {
        totalPoints = math.min(POINTS_CAP, total),
        roundPoints = roundPoints,
        team = team,
      }
    end
    local allRecorded = true
    for courseIndex = 0, COURSE_COUNT - 1 do
      if candidate.courseRecords[courseIndex].totalPoints == 0 then
        allRecorded = false
        break
      end
    end
    if allRecorded then
      flagWrites[#flagWrites + 1] = FLAG_ALL_COURSE_RECORDS
    end
  end

  local playerSpecies = {}
  for index, snapshot in ipairs(playerTeam) do
    playerSpecies[index] = { species = snapshot.species, form = snapshot.form }
  end
  for _, round in ipairs(rounds) do
    local eventId = round.eventId --[[@as integer]]
    local record = candidate.eventRecords[eventId]
    record.timesPlayed = math.min(STATISTIC_MAX, record.timesPlayed + 1)
    local entry = { score = round.scores[1], team = copyValue(playerSpecies) }
    local top = record.entries
    if beatsRecord(top[TOP_ENTRIES].score, entry.score, eventId) then
      top[TOP_ENTRIES] = entry
      local slot = TOP_ENTRIES
      while slot > 1 and beatsRecord(top[slot - 1].score, top[slot].score, eventId) do
        top[slot - 1], top[slot] = top[slot], top[slot - 1]
        slot = slot - 1
      end
    end
  end

  addStatistic(statistics, "coursesJoined", 1)
  if won then
    addStatistic(statistics, "courseFirstPlaces", 1)
    local statues = {}
    for index, snapshot in ipairs(playerTeam) do
      statues[index] = {
        species = snapshot.species,
        form = snapshot.form,
        genderCode = snapshot.genderCode,
      }
    end
    candidate.friendshipStatues = statues
  elseif result.lastInCourse == true then
    addStatistic(statistics, "courseLastPlaces", 1)
  end
  for _, round in ipairs(rounds) do
    local eventId = round.eventId --[[@as integer]]
    if round.wonRound == true then
      addStatistic(statistics.eventFirstPlaces, eventId, 1)
    elseif round.lastInRound == true then
      addStatistic(statistics, "eventLastPlaces", 1)
    end
  end
  local counters = result.counters --[[@as table<string, unknown>]]
  local playerCounters = counters[1] --[[@as table]]
  for _, mapping in ipairs(COUNTER_STATISTICS) do
    local amount = 0
    for monIndex = 1, TEAM_SIZE do
      amount = amount + playerCounters[monIndex][mapping.counter]
    end
    addStatistic(statistics, mapping.statistic, amount)
  end
  addStatistic(statistics, "bonusesEarned", result.bonuses)
  addStatistic(statistics, "monInstructions", result.instructions)

  local allBeaten = true
  for eventId = 0, EVENT_COUNT - 1 do
    local topScore = candidate.eventRecords[eventId].entries[1].score
    if topScore == NO_RECORD_SCORE then
      allBeaten = false
      break
    end
    local target = EVENT_TARGETS[eventId + 1]
    local beaten
    if LOWER_IS_BETTER[eventId] == true then
      beaten = topScore < target
    else
      beaten = topScore > target
    end
    if not beaten then
      allBeaten = false
      break
    end
  end
  if allBeaten then
    flagWrites[#flagWrites + 1] = FLAG_ALL_EVENT_TARGETS
  end

  return PokeathlonSave.validate(candidate), flagWrites
end

---@param result unknown
local function checkResult(result)
  assert(type(result) == "table", "a settlement stages one completed course result")
  local record = result --[[@as table<string, unknown>]]
  assert(integerIn(record.courseId, 0, COURSE_COUNT - 1), "a settlement result names a solo course")
  assert(integerIn(record.totalPoints, 0, POINTS_CAP), "a settlement result carries its source total")
  assert(type(record.rounds) == "table" and #record.rounds == TEAM_SIZE, "a settlement result carries three rounds")
  assert(type(record.team) == "table" and #record.team == TEAM_SIZE, "a settlement result carries its team")
  assert(type(record.counters) == "table", "a settlement result carries its counters")
  assert(integerIn(record.bonuses, 0, 36), "a settlement result carries its award count")
  assert(integerIn(record.instructions, 0, 9999), "a settlement result carries its instructions")
  assert(type(record.wonCourse) == "boolean", "a settlement result carries its win fact")
  assert(type(record.lastInCourse) == "boolean", "a settlement result carries its last-place fact")
end

-- The settlement seam the course owner drives: preparation computes
-- and validates the candidate (medals, course and event records,
-- best points, statistics, statues, milestone flag writes) from the
-- course's own canonical completion and retains it privately, so
-- publication never runs rejecting validation after a sibling owner
-- has committed and callers cannot mutate or forge a candidate. The
-- course owns single-use consumption across owners; this owner owns
-- only the bucket and its revision. `changed` aggregates the whole
-- candidate: the achievements bucket moves, or the candidate closes
-- milestone flags, even when a saturated count stays numerically
-- equal.
---@param result table<string, unknown> the course-owned canonical completion
---@return { isCurrent: fun(): boolean, publish: fun(): boolean, changed: boolean, flagWrites: integer[] } preparation
function PokeathlonSave:prepareSettlement(result)
  checkResult(result)
  local expectedRevision = self._revision
  local candidate, flagWrites = settlementCandidate(self._bucket, result)
  local changed = not valuesEqual(candidate, self._bucket) or #flagWrites > 0
  local published = false
  local function isCurrent()
    return not published and self._revision == expectedRevision
  end
  local function publish()
    if published or self._revision ~= expectedRevision then
      return false
    end
    published = true
    self._bucket = copyValue(candidate)
    self._revision = self._revision + 1
    return true
  end
  return {
    isCurrent = isCurrent,
    publish = publish,
    changed = changed,
    flagWrites = copyValue(flagWrites),
  }
end

return PokeathlonSave
