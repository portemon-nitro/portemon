-- Solo course admission: the five source courses open with their exact
-- ordered events, the selected party members are snapshotted once through
-- the shared daily performance calculation with their custody rows, the
-- opposing teams are the source teams the fixed draw order selects, and
-- admission never writes the live party. Team facts below are synthetic
-- records in the compiled shape: one hundred team rows keyed by their
-- zero-based member index, each naming three species and the form's base
-- performance by stat.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local PokeathlonPerformance = require("libs.mons.src.gen4.PokeathlonPerformance")

local T = {}

local loadCourseOk, PokeathlonCourse = pcall(require, "libs.hgss.src.field.PokeathlonCourse")

local COURSES = {
  [0] = { 0, 1, 6 },
  [1] = { 3, 2, 9 },
  [2] = { 8, 9, 1 },
  [3] = { 7, 6, 3 },
  [4] = { 5, 4, 0 },
}

local EVENT_NAMES = {
  hurdle_dash = 0,
  pennant_capture = 1,
  circle_push = 2,
  block_smash = 3,
  disc_catch = 4,
  lamp_jump = 5,
  relay_run = 6,
  ring_drop = 7,
  snow_throw = 8,
  goal_roll = 9,
}

local SPECIES_POOL = { "CHIKORITA", "TOTODILE", "EEVEE", "PICHU", "SHEDINJA" }

local function courseModule()
  Assert.isTrue(
    loadCourseOk and PokeathlonCourse ~= nil,
    "a solo course owner exists at libs.hgss.src.field.PokeathlonCourse admitting courses and freezing participants"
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
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xC0010001):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0xC0010002, catalog)
  for _, species in ipairs({ "CHIKORITA", "TOTODILE", "EEVEE" }) do
    local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = 9 }))
    Assert.isTrue(service:addMon(mon), "fixture mon joins the party")
  end
  local rows = {
    { power = 5, stamina = -3, skill = 2, jump = 0, speed = 7 },
    { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
    { power = -2, stamina = 4, skill = -1, jump = 3, speed = 1 },
  }
  local updates = {}
  for slot0, juice in ipairs(rows) do
    updates[#updates + 1] = { slot = slot0 - 1, mon = service:partyMon(slot0 - 1), aprijuice = juice }
  end
  local preparation = assert(service:preparePartyBatch(service:partyRevision(), updates, {}))
  preparation.publish()
  return service, rows
end

local function participantSpecies(course)
  local out = {}
  for index, participant in ipairs(course:participants()) do
    out[index] = participant.species
  end
  return out
end

local function makeTeams(baseValue)
  local bounds = {}
  for _, stat in ipairs({ "power", "stamina", "skill", "jump", "speed" }) do
    bounds[stat] = { base = baseValue, min = 0, max = 9 }
  end
  local teams = {}
  for member = 0, 99 do
    local base = {}
    for stat, bound in pairs(bounds) do
      base[stat] = bound.base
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
  return { teams = teams }
end

---@param service table
---@param courseId integer
---@param slots integer[]
---@param stream table
---@param supreme boolean?
---@return table course
local function newCourse(service, courseId, slots, stream, supreme)
  local Course = courseModule()
  local teams = makeTeams(5)
  return callOk(function()
    return Course.new({
      mons = service,
      courseId = courseId,
      selectedSlots = slots,
      dayOfMonth = 13,
      stream = stream,
      teams = teams,
      supreme = supreme == true,
    })
  end, "a course admits with its source inputs")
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
  Assert.isTrue(type(value) == "table", "course facts publish as a list")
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

local function eventIdOf(value)
  if type(value) == "number" then
    return value
  end
  if type(value) == "table" then
    return eventIdOf(fieldOf(value, { "eventId", "event", "id" }))
  end
  if type(value) == "string" then
    return EVENT_NAMES[value]
  end
  return nil
end

local function eventsOf(course)
  local raw = nil
  if type(course.events) == "function" then
    raw = course:events()
  elseif type(course.eventIds) == "function" then
    raw = course:eventIds()
  elseif type(course.courseEvents) == "function" then
    raw = course:courseEvents()
  else
    raw = fieldOf(course, { "events", "eventIds", "roundEvents", "eventSequence" })
  end
  Assert.isTrue(type(raw) == "table", "the course publishes its ordered events")
  local ids = {}
  for index, entry in ipairs(normalizeList(raw)) do
    ids[index] = assert(eventIdOf(entry), "each published event names its source id")
  end
  return ids
end

local function participantsOf(course)
  local raw = nil
  if type(course.participants) == "function" then
    raw = course:participants()
  elseif type(course.teams) == "function" then
    raw = course:teams()
  else
    raw = fieldOf(course, { "participants", "teams", "participantList" })
  end
  Assert.isTrue(type(raw) == "table", "the course publishes its four participants")
  return normalizeList(raw)
end

local function speciesTripleOf(participant)
  local species = fieldOf(participant, { "species", "speciesKeys" })
  if type(species) == "table" then
    local triple = {}
    for index = 1, 3 do
      local entry = species[index]
      if type(entry) == "table" then
        triple[index] = entry.species or entry.key
      else
        triple[index] = entry
      end
    end
    return triple
  end
  local mons = fieldOf(participant, { "mons", "members", "team" })
  Assert.isTrue(type(mons) == "table", "each participant names three mons")
  local triple = {}
  for index, mon in ipairs(normalizeList(mons)) do
    if index > 3 then
      break
    end
    triple[index] = type(mon) == "table" and (mon.species or mon.key) or mon
  end
  return triple
end

local function playerMonsOf(participant)
  local mons = fieldOf(participant, { "mons", "members", "selectedMons", "team" })
  if type(mons) ~= "table" then
    return nil
  end
  return normalizeList(mons)
end

local function starsOf(performance)
  Assert.isTrue(type(performance) == "table", "each participant carries performance by stat")
  local stars = {}
  for _, stat in ipairs({ "power", "stamina", "skill", "jump", "speed" }) do
    local entry = performance[stat]
    Assert.isTrue(entry ~= nil, "performance covers stat " .. stat)
    if type(entry) == "table" then
      stars[stat] = entry.stars
    else
      stars[stat] = entry
    end
  end
  return stars
end

local function partySnapshot(service)
  local rows, mons = {}, {}
  for slot0 = 0, 2 do
    mons[#mons + 1] = service:partyMon(slot0)
    rows[#rows + 1] = service:partyAprijuice(slot0)
  end
  return { revision = service:partyRevision(), mons = mons, rows = rows }
end

-- Every solo course opens with its source event sequence, the player's
-- three selected slots in selection order with the shared daily stars for
-- the admission day and their custody rows, and the three opposing teams
-- the fixed draws select from that course's pool. Selection order is not
-- party order here: slots {2, 0, 1} stay in that order.
function T.all_courses_admit_exact_sequences_and_selected_participants()
  courseModule()
  local service, rows = makeService()
  local before = partySnapshot(service)
  local catalog = service:catalog()
  -- Zero draws take pool seats 0, 4, then 3 under the source swap-remove.
  local expectedMembers = { 0, 4, 3 }
  for courseId = 0, 4 do
    local course = newCourse(service, courseId, { 2, 0, 1 }, zeroStream())
    Assert.deepEqual(eventsOf(course), COURSES[courseId], "course " .. courseId .. " opens with its source events")

    local participants = participantsOf(course)
    Assert.equal(#participants, 4, "a solo course fields the player and three opposing teams")
    local player = participants[1]
    Assert.deepEqual(
      speciesTripleOf(player),
      { "EEVEE", "CHIKORITA", "TOTODILE" },
      "the selected slots keep their selection order"
    )
    local mons = playerMonsOf(player)
    if mons ~= nil then
      for position, slot0 in ipairs({ 2, 0, 1 }) do
        Assert.equal(
          fieldOf(mons[position], { "slot", "slot0", "partySlot", "index" }),
          slot0,
          "selected mon " .. position .. " records its party slot"
        )
      end
    end
    for position, slot0 in ipairs({ 2, 0, 1 }) do
      local mon = service:partyMon(slot0)
      local bounds = catalog:form(mon.species, mon.form or 0).performance
      local expected = PokeathlonPerformance.calculate(mon, 13, rows[slot0 + 1], bounds)
      local performance = fieldOf(player, { "performance", "stats", "calculated" })
      if performance == nil and mons ~= nil then
        performance = fieldOf(mons[position], { "performance", "stats", "calculated" })
      end
      Assert.isTrue(type(performance) == "table", "the selected mon carries its performance snapshot")
      local wanted = {}
      for stat, entry in pairs(expected) do
        wanted[stat] = entry.stars
      end
      Assert.deepEqual(
        starsOf(performance),
        wanted,
        "selected mon " .. position .. " stars follow the one daily calculation"
      )
    end

    local teams = makeTeams(5)
    local seen = {}
    for seat = 2, 4 do
      local member = expectedMembers[seat - 1] + courseId * 5
      Assert.deepEqual(
        speciesTripleOf(participants[seat]),
        teams.teams[member].species,
        "opposing seat " .. seat .. " is the source team the draws select for course " .. courseId
      )
      seen[member] = true
      local teamId = fieldOf(participants[seat], { "npcTeam", "teamId", "team", "memberIndex", "member" })
      if type(teamId) == "number" then
        Assert.isTrue(
          teamId == member or teamId == member + 1,
          "opposing seat " .. seat .. " records the selected source team"
        )
      end
    end
    local distinct = 0
    for _ in pairs(seen) do
      distinct = distinct + 1
    end
    Assert.equal(distinct, 3, "the three opposing teams are distinct source teams")
  end
  Assert.deepEqual(partySnapshot(service), before, "course admission never writes the live party, rows or revision")
end

-- Supreme courses draw the opposing teams from the hard pool instead.
function T.supreme_courses_draw_hard_teams()
  local service = makeService()
  local course = newCourse(service, 0, { 0, 1, 2 }, zeroStream(), true)
  local participants = participantsOf(course)
  local teams = makeTeams(5)
  for seat, member in ipairs({ 50, 54, 53 }) do
    Assert.deepEqual(
      speciesTripleOf(participants[seat + 1]),
      teams.teams[member].species,
      "a supreme course fields the hard source team in seat " .. seat
    )
  end

  -- The hard offset adds to the course-relative pool: a supreme course
  -- two draws its own five hard teams (60-based), not Speed's pool.
  local courseTwo = newCourse(service, 2, { 0, 1, 2 }, zeroStream(), true)
  local participantsTwo = participantsOf(courseTwo)
  for seat, member in ipairs({ 60, 64, 63 }) do
    Assert.deepEqual(
      speciesTripleOf(participantsTwo[seat + 1]),
      teams.teams[member].species,
      "a supreme course two fields its own hard pool in seat " .. seat
    )
  end
end

-- Illegal selections are refused before any snapshot exists: repeated
-- slots, an unoccupied slot, a short selection, and a link course number
-- in the solo owner. The party is untouched by every refusal.
function T.illegal_selections_are_refused_without_touching_the_party()
  courseModule()
  local service = makeService()
  local before = partySnapshot(service)
  expectRefused(function()
    return newCourse(service, 0, { 0, 0, 1 }, zeroStream())
  end, "a repeated party slot is refused")
  expectRefused(function()
    return newCourse(service, 0, { 0, 1, 5 }, zeroStream())
  end, "an unoccupied party slot is refused")
  expectRefused(function()
    return newCourse(service, 0, { 0, 1 }, zeroStream())
  end, "a selection short of three mons is refused")
  expectRefused(function()
    return newCourse(service, 5, { 0, 1, 2 }, zeroStream())
  end, "a link course is refused by the solo course owner")
  expectRefused(function()
    return newCourse(service, 0, { 0, 1, 2, 2 }, zeroStream())
  end, "a selection past three mons is refused")
  Assert.deepEqual(partySnapshot(service), before, "refused selections leave the party exactly as it was")
end

-- The participant snapshot is frozen at admission: later party edits and
-- mutation of a published view do not reach the course.
function T.participant_snapshot_is_frozen_at_admission()
  local service = makeService()
  local course = newCourse(service, 0, { 0, 1, 2 }, zeroStream())
  local participants = participantsOf(course)
  local speciesBefore = speciesTripleOf(participants[1])
  local performanceBefore = fieldOf(participants[1], { "performance", "stats", "calculated" })
  local starsBefore = type(performanceBefore) == "table" and starsOf(performanceBefore) or nil

  local replacement = service:partyMon(0)
  local preparation = assert(service:preparePartyBatch(service:partyRevision(), {
    { slot = 0, mon = replacement, aprijuice = { power = 20, stamina = 20, skill = 20, jump = 20, speed = 20 } },
  }, {}))
  preparation.publish()

  local later = participantsOf(course)
  Assert.deepEqual(speciesTripleOf(later[1]), speciesBefore, "later party edits never reach the admitted team")
  if starsBefore ~= nil then
    Assert.deepEqual(
      starsOf(fieldOf(later[1], { "performance", "stats", "calculated" })),
      starsBefore,
      "later custody edits never reach the frozen performance"
    )
  end
  local view = participantsOf(course)
  if type(view[1]) == "table" then
    view[1].species = { "SHEDINJA", "SHEDINJA", "SHEDINJA" }
  end
  Assert.deepEqual(
    speciesTripleOf(participantsOf(course)[1]),
    speciesBefore,
    "mutating a published participant view never reaches the course"
  )
end

return { tests = T }
