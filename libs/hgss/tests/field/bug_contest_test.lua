-- Bug-catching contest registration and judging: entry reduces the live
-- party to the first able mon with its juice row while the original roster
-- stays backed up, opponents and encounter sets follow the source tables
-- and draw order, and judging scores the held candidate from its slot base,
-- level, individual values and health with the source tie order and prizes.
-- The encounter and opponent records below are synthetic stand-ins in the
-- compiled catalog shape: ten-slot sets keyed by source set number, and ten
-- opponent candidate lists of eight records each.

local Assert = require("tests.support.Assert")
local HgssBattleCommitter = require("libs.hgss.src.battle.HgssBattleCommitter")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")

local T = {}

local loadOk, BugContest = pcall(require, "libs.hgss.src.field.BugContest")

local function contestModule()
  Assert.isTrue(
    loadOk and BugContest ~= nil,
    "a bug contest session owner exists at libs.hgss.src.field.BugContest to register, hold candidates, judge and restore"
  )
  return BugContest
end

local function juiceRow(power, stamina, skill, jump, speed)
  return { power = power, stamina = stamina, skill = skill, jump = jump, speed = speed }
end

local function queueStream(values)
  local stream = { count = 0, labels = {}, values = values, index = 1 }
  local function draw(label)
    Assert.isTrue(type(label) == "string" and label ~= "", "every contest draw carries a non-empty label")
    stream.count = stream.count + 1
    stream.labels[stream.count] = label
    local value = stream.values[stream.index]
    Assert.isTrue(value ~= nil, "the scripted contest draw stream is not exhausted")
    stream.index = stream.index + 1
    return value
  end
  function stream.nextU16(a, b)
    if a == stream then
      return draw(b)
    end
    return draw(a)
  end
  return stream
end

local function slot(species, minLevel, maxLevel, rate, score)
  return {
    species = species,
    minLevel = minLevel,
    maxLevel = maxLevel,
    lvlmin = minLevel,
    lvlmax = maxLevel,
    rate = rate,
    weight = rate,
    score = score,
  }
end

local function judgedSlot()
  return slot("EEVEE", 5, 12, 30, 40)
end

-- Four source encounter sets; each set opens with a different species so a
-- wrong set selection is visible in the first returned slot.
local function encounterData()
  local sets = {}
  sets[0] = { judgedSlot(), slot("CHIKORITA", 4, 6, 70, 10) }
  sets[1] = { slot("TOTODILE", 5, 9, 30, 21), judgedSlot() }
  sets[2] = { slot("PICHU", 6, 10, 30, 22), judgedSlot() }
  sets[3] = { slot("SHEDINJA", 7, 11, 30, 23), judgedSlot() }
  for set = 0, 3 do
    for position = #sets[set] + 1, 10 do
      sets[set][position] = slot("CHIKORITA", 4, 6, 100, 5)
    end
  end
  return { sets = sets }
end

local function opponentRecord(species, score, randmod, national, day)
  return { species = species, score = score, randmod = randmod, national = national == true, day = day }
end

-- Opponent candidate lists: opponent three mixes national-dex, weekday and
-- any-day records so eligibility filtering changes its list; the rest are
-- uniform with per-opponent base scores.
local function opponentData(overrides)
  local opponents = {}
  for id = 0, 9 do
    opponents[id] = {}
    for _ = 1, 8 do
      opponents[id][#opponents[id] + 1] = opponentRecord("CHIKORITA", 10 + id * 10, 4, false, 7)
    end
  end
  opponents[3] = {
    opponentRecord("EEVEE", 100, 10, true, 7),
    opponentRecord("EEVEE", 200, 10, false, 0),
    opponentRecord("EEVEE", 50, 10, false, 2),
    opponentRecord("TOTODILE", 60, 10, false, 7),
    opponentRecord("PICHU", 300, 10, false, 4),
    opponentRecord("CHIKORITA", 70, 10, false, 7),
    opponentRecord("PICHU", 90, 10, true, 2),
    opponentRecord("PICHU", 80, 10, false, 2),
  }
  if overrides ~= nil then
    for id, records in pairs(overrides) do
      opponents[id] = records
    end
  end
  return { opponents = opponents }
end

local function uniformOpponents(baseScores)
  local opponents = {}
  for id = 0, 9 do
    opponents[id] = {}
    local base = baseScores[id + 1] or 0
    for _ = 1, 8 do
      opponents[id][#opponents[id] + 1] = opponentRecord("CHIKORITA", base, 1, false, 7)
    end
  end
  return { opponents = opponents }
end

local function makeService(factory)
  local catalog = CatalogFixture.makeCatalog()
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xB1600001):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  return service, factory or CatalogFixture.makeFactory(0xB1600002, catalog), catalog
end

local function addMon(service, factory, species, level)
  local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = level or 9 }))
  Assert.isTrue(service:addMon(mon), "fixture mon joins the party")
  return mon
end

local function seedRows(service, rows)
  local updates = {}
  for slot0, juice in ipairs(rows) do
    updates[#updates + 1] = { slot = slot0 - 1, mon = service:partyMon(slot0 - 1), aprijuice = juice }
  end
  local preparation = assert(service:preparePartyBatch(service:partyRevision(), updates, {}))
  preparation.publish()
end

local function faint(service, slot0)
  local mon = service:partyMon(slot0)
  mon.condition.currentHp = 0
  local preparation = assert(service:preparePartyBatch(service:partyRevision(), { { slot = slot0, mon = mon } }, {}))
  preparation.publish()
end

local function newContest(service, stream, extra)
  local Contest = contestModule()
  local args = {
    mons = service,
    encounterData = encounterData(),
    opponentData = opponentData(),
    stream = stream,
    weekday = 2,
    nationalDex = false,
  }
  for key, value in pairs(extra or {}) do
    args[key] = value
  end
  return Contest.new(args)
end

local function isRefusal(first, second)
  if first == false or first == nil then
    return true
  end
  if type(first) == "table" and (first.ok == false or first.accepted == false or first.refused == true) then
    return true
  end
  if type(second) == "string" and type(first) ~= "table" then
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

local function sessionIdOf(beginResult)
  if type(beginResult) == "number" or type(beginResult) == "string" then
    return beginResult
  end
  Assert.isTrue(type(beginResult) == "table", "begin publishes a detached session identity")
  local identity = beginResult.sessionId or beginResult.id or beginResult.session
  Assert.isTrue(identity ~= nil, "begin publishes a session identity")
  return identity
end

local function beginOk(session, service)
  local result = callOk(function()
    return session:begin(service:partyRevision(), service:boxRevision())
  end, "beginning a contest with a live lead succeeds")
  return sessionIdOf(result), result
end

local function fieldOf(record, names)
  for _, name in ipairs(names) do
    if record[name] ~= nil then
      return record[name]
    end
  end
  return nil
end

local function slotsOf(session)
  local raw = session:encounterSlots()
  Assert.isTrue(type(raw) == "table", "the session publishes its encounter slots as value data")
  local slots = {}
  for index, entry in ipairs(raw) do
    Assert.isTrue(type(entry) == "table", "each encounter slot is a value record")
    slots[index] = {
      species = fieldOf(entry, { "species", "speciesKey" }),
      minLevel = fieldOf(entry, { "minLevel", "lvlmin", "levelMin", "min" }),
      maxLevel = fieldOf(entry, { "maxLevel", "lvlmax", "levelMax", "max" }),
      rate = fieldOf(entry, { "rate", "weight" }),
      score = fieldOf(entry, { "score", "baseScore" }),
    }
  end
  return slots
end

local function findContestants(value, depth, seen)
  if type(value) ~= "table" or depth > 4 or seen[value] then
    return nil
  end
  seen[value] = true
  if #value == 5 then
    local matched = true
    for _, entry in ipairs(value) do
      if type(entry) ~= "table" or fieldOf(entry, { "score", "baseScore" }) == nil then
        matched = false
        break
      end
    end
    if matched then
      return value
    end
  end
  for key, child in pairs(value) do
    if key ~= "stream" and type(child) == "table" then
      local found = findContestants(child, depth + 1, seen)
      if found ~= nil then
        return found
      end
    end
  end
  return nil
end

local function contestantsOf(session, beginResult)
  local found = nil
  if type(session.contestants) == "function" then
    found = session:contestants()
  elseif type(session.opponents) == "function" then
    found = session:opponents()
  end
  found = found or findContestants(beginResult, 0, {})
  found = found or findContestants(session, 0, {})
  Assert.isTrue(found ~= nil, "the session exposes its five chosen opponents with scores")
  local contestants = {}
  for index, entry in ipairs(found) do
    contestants[index] = {
      id = fieldOf(entry, { "id", "contestantId", "opponentId" }),
      species = fieldOf(entry, { "species", "speciesKey" }) or (type(entry.data) == "table" and entry.data.species),
      score = fieldOf(entry, { "score", "baseScore" }),
    }
  end
  return contestants
end

local function normalizedKind(result)
  if type(result) ~= "table" then
    return result
  end
  local raw = result.kind or result.outcome or result.state or result.result
  if type(raw) ~= "string" then
    return nil
  end
  local lowered = raw:lower()
  if lowered:find("choice", 1, true) or lowered:find("candidate", 1, true) or lowered:find("swap", 1, true) then
    return "choice"
  end
  if
    lowered:find("end", 1, true)
    or lowered:find("judg", 1, true)
    or lowered:find("timeout", 1, true)
    or lowered:find("time_up", 1, true)
    or lowered:find("finish", 1, true)
  then
    return "end"
  end
  if lowered:find("continue", 1, true) or lowered:find("playing", 1, true) then
    return "continue"
  end
  return lowered
end

-- Registration on a Tuesday without the national dex: opponents are drawn in
-- source order with duplicate rejection, eligibility filtering and the
-- signed score offset, the encounter set is the premade-dex set, and the
-- live party reduces to the first able mon carrying its own row.
function T.registration_reduces_to_the_first_able_lead_with_source_opponents_and_slots()
  local service, factory = makeService()
  addMon(service, factory, "CHIKORITA", 9)
  local egg = factory:createScriptEgg({
    species = "PICHU",
    profile = CatalogFixture.profile(),
    location = 2014,
    date = { year = 2009, month = 9, day = 13 },
  })
  Assert.isTrue(service:addMon(egg), "the egg joins the party before the lead")
  addMon(service, factory, "TOTODILE", 11)
  addMon(service, factory, "EEVEE", 8)
  local rows = {
    juiceRow(11, 12, 13, 14, 15),
    juiceRow(-21, -22, -23, -24, -25),
    juiceRow(31, 32, 33, 34, 35),
    juiceRow(-41, -42, -43, -44, -45),
  }
  seedRows(service, rows)
  faint(service, 0)
  local leadBefore = service:partyMon(2)

  -- Draw order per opponent: identity, eligible pick, signed score offset.
  -- The second identity draw repeats the first and must be rejected and
  -- redrawn. Opponent three is the mixed list: without the national dex
  -- and on Tuesday its eligible records are the Tuesday and any-day
  -- non-national ones, so pick index 5 % 4 = 1 selects the TOTODILE record
  -- and offset 13 % 20 - 10 = 3 moves its 60 to 63.
  local stream = queueStream({
    3,
    5,
    13, -- opponent id 3, pick, offset
    3,
    0,
    0,
    4, -- duplicate id rejected, then id 0, pick, offset
    1,
    0,
    4,
    2,
    0,
    4,
    4,
    0,
    4,
  })
  local session = newContest(service, stream)
  local sessionId, beginResult = beginOk(session, service)
  Assert.isTrue(sessionId ~= nil, "begin returns the session identity")

  Assert.equal(service:partyCount(), 1, "registration leaves only the contest lead in the live party")
  Assert.deepEqual(service:partyMon(0), leadBefore, "the live lead is the first able mon, not the fainted or egg slot")
  Assert.deepEqual(service:partyAprijuice(0), rows[3], "the live lead carries its own juice row into the contest")
  Assert.equal(session:sportBalls(), 20, "the contest opens with twenty sport balls")
  Assert.equal(session:timeLeft(), 20, "the contest opens with twenty minutes showing")
  Assert.equal(stream.count, 16, "opponent registration consumes the identity, pick and offset draws in source order")

  local contestants = contestantsOf(session, beginResult)
  Assert.equal(#contestants, 5, "five opponents join the contest")
  local seen = {}
  for _, contestant in ipairs(contestants) do
    Assert.isTrue(type(contestant.id) == "number", "each opponent carries a contestant identity")
    Assert.isFalse(seen[contestant.id] == true, "opponent identities are distinct")
    seen[contestant.id] = true
  end
  Assert.deepEqual(
    { contestants[1].id, contestants[2].id, contestants[3].id, contestants[4].id, contestants[5].id },
    { 3, 0, 1, 2, 4 },
    "opponent identities follow the rejected-duplicate draw order"
  )
  Assert.equal(contestants[1].species, "TOTODILE", "eligibility filtering picks the any-day record for opponent three")
  Assert.equal(contestants[1].score, 63, "the opponent score carries the signed offset draw")
  Assert.equal(contestants[2].score, 10, "the second opponent keeps its base score at a zero offset")
  Assert.equal(contestants[5].score, 50, "the last opponent keeps its own base score")

  local slots = slotsOf(session)
  Assert.equal(#slots, 10, "the encounter set carries ten slots")
  Assert.equal(
    slots[1].species,
    "EEVEE",
    "without the national dex the premade encounter set applies on any contest day"
  )
  Assert.equal(slots[1].score, 40, "the first slot carries its source base score")
  Assert.equal(slots[1].minLevel, 5, "the first slot carries its source minimum level")
  Assert.equal(slots[1].maxLevel, 12, "the first slot carries its source maximum level")

  Assert.equal(session:timeLeft(), 20, "no contest time has passed yet")
  local firstAdvance = callOk(function()
    return session:advanceMinutes(1)
  end, "advancing the contest clock by one minute is accepted")
  Assert.equal(normalizedKind(firstAdvance), "continue", "one elapsed minute does not end the contest")
  Assert.equal(session:timeLeft(), 19, "time showing drops with elapsed minutes")
  callOk(function()
    return session:advanceMinutes(18)
  end, "advancing the contest clock to nineteen minutes is accepted")
  Assert.equal(session:timeLeft(), 1, "nineteen elapsed minutes show the final minute")
  local timeoutAdvance = callOk(function()
    return session:advanceMinutes(1)
  end, "advancing the contest clock to twenty minutes is accepted")
  Assert.equal(normalizedKind(timeoutAdvance), "end", "twenty elapsed minutes end the contest")
  Assert.equal(session:timeLeft(), 1, "the displayed time never drops below one minute")
  callOk(function()
    return session:advanceMinutes(5)
  end, "advancing past the limit stays on the ended contest")
  Assert.equal(session:timeLeft(), 1, "time showing stays at the one-minute floor after expiry")
  Assert.equal(stream.count, 16, "clock queries and advances draw nothing")
end

-- With the national dex the encounter set follows the contest weekday:
-- Tuesday, Thursday and Saturday select successive source sets.
function T.national_dex_encounter_sets_follow_the_contest_weekday()
  local cases = {
    { weekday = 2, species = "TOTODILE" },
    { weekday = 4, species = "PICHU" },
    { weekday = 6, species = "SHEDINJA" },
  }
  for _, case in ipairs(cases) do
    local service, factory = makeService()
    addMon(service, factory, "CHIKORITA", 9)
    local stream = queueStream({ 0, 0, 4, 1, 0, 4, 2, 0, 4, 3, 0, 4, 4, 0, 4 })
    local session = newContest(service, stream, { weekday = case.weekday, nationalDex = true })
    beginOk(session, service)
    local slots = slotsOf(session)
    Assert.equal(#slots, 10, "each national-dex set carries ten slots")
    Assert.equal(slots[1].species, case.species, "weekday " .. case.weekday .. " selects its source encounter set")
  end
end

-- Registration refuses a non-contest weekday, a party with no able lead and
-- a stale party revision, each time leaving the live roster untouched.
function T.registration_refusals_leave_the_live_roster_untouched()
  local function untouchedService()
    local service, factory = makeService()
    addMon(service, factory, "CHIKORITA", 9)
    addMon(service, factory, "EEVEE", 8)
    seedRows(service, { juiceRow(1, 2, 3, 4, 5), juiceRow(-5, -4, -3, -2, -1) })
    return service
  end

  local mondayService = untouchedService()
  local mondayBefore = mondayService:capture()
  local mondayStream = queueStream({ 0, 0, 4, 1, 0, 4, 2, 0, 4, 3, 0, 4, 4, 0, 4 })
  expectRefused(function()
    local session = newContest(mondayService, mondayStream, { weekday = 1 })
    return session:begin(mondayService:partyRevision(), mondayService:boxRevision())
  end, "registration on a non-contest weekday is refused")
  Assert.deepEqual(mondayService:capture(), mondayBefore, "a weekday refusal publishes no roster change")

  local faintedService, faintedFactory = makeService()
  addMon(faintedService, faintedFactory, "CHIKORITA", 9)
  local egg = faintedFactory:createScriptEgg({
    species = "PICHU",
    profile = CatalogFixture.profile(),
    location = 2014,
    date = { year = 2009, month = 9, day = 13 },
  })
  Assert.isTrue(faintedService:addMon(egg), "the egg joins the leadless party")
  faint(faintedService, 0)
  local faintedBefore = faintedService:capture()
  local faintedStream = queueStream({ 0, 0, 4, 1, 0, 4, 2, 0, 4, 3, 0, 4, 4, 0, 4 })
  expectRefused(function()
    local session = newContest(faintedService, faintedStream)
    return session:begin(faintedService:partyRevision(), faintedService:boxRevision())
  end, "registration without an able lead is refused")
  Assert.deepEqual(faintedService:capture(), faintedBefore, "a lead refusal publishes no roster change")

  local staleService = untouchedService()
  local staleBefore = staleService:capture()
  local staleStream = queueStream({ 0, 0, 4, 1, 0, 4, 2, 0, 4, 3, 0, 4, 4, 0, 4 })
  local staleSession = newContest(staleService, staleStream)
  expectRefused(function()
    return staleSession:begin(staleService:partyRevision() + 1, staleService:boxRevision())
  end, "registration under a stale party revision is refused")
  Assert.deepEqual(staleService:capture(), staleBefore, "a stale registration publishes nothing")
end

local function candidateMon(factory, service, level, ivs, healthy)
  local mon = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = level }))
  mon.ivs = ivs
  local maxHp = service:derive(mon).maxHp
  if healthy == true then
    mon.condition.currentHp = maxHp
  elseif type(healthy) == "number" then
    mon.condition.currentHp = healthy
  else
    mon.condition.currentHp = math.max(1, math.floor(maxHp / 3))
  end
  return mon
end

-- The source judging terms, transcribed independently: slot base score,
-- truncated level share of the slot maximum, truncated individual-value
-- share of six times thirty-one, and truncated health share.
local function expectedPlayerScore(service, mon)
  local facts = service:derive(mon)
  local ivTotal = mon.ivs.hp
    + mon.ivs.attack
    + mon.ivs.defense
    + mon.ivs.speed
    + mon.ivs.specialAttack
    + mon.ivs.specialDefense
  return 40
    + math.floor(facts.level * 100 / 12)
    + math.floor(ivTotal * 100 / 186)
    + math.floor(mon.condition.currentHp * 100 / facts.maxHp)
end

-- Builds a genuine contest receipt through the real committer: the
-- used-lead party update publishes there, one capture attempt spends
-- one ball, and the session consumes the committed receipt as-is.
local function receiptFor(service, sessionId, launchId, caughtMon, leadMon, remaining, resultKind, modeOverride)
  local mode = modeOverride or "contest"
  local prepared = HgssBattleCommitter.prepare({
    outcome = {
      id = launchId,
      result = resultKind or (caughtMon ~= nil and "capture" or "win"),
      captureContext = { mode = mode, sessionId = sessionId, ballsRemaining = remaining },
    },
    partyOwner = service,
    partyUpdates = { { slot = 0, mon = leadMon } },
    captures = { { captureId = launchId, success = caughtMon ~= nil and mode == "contest", mon = caughtMon } },
  })
  return HgssBattleCommitter.commit(prepared)
end

local function judgedSession(service, factory, npcScores, extraDraws, mon)
  local streamValues = {}
  for id = 0, 4 do
    streamValues[#streamValues + 1] = id
    streamValues[#streamValues + 1] = 0
    streamValues[#streamValues + 1] = 1
  end
  for _, value in ipairs(extraDraws or {}) do
    streamValues[#streamValues + 1] = value
  end
  local stream = queueStream(streamValues)
  local session = newContest(service, stream, { opponentData = uniformOpponents(npcScores) })
  local sessionId = beginOk(session, service)
  local lead = service:partyMon(0)
  local applied = callOk(function()
    return session:applyBattleReceipt(receiptFor(service, sessionId, "judge-launch-1", mon, lead, 19))
  end, "the caught candidate receipt is accepted for judging")
  Assert.equal(normalizedKind(applied), "choice", "a first catch yields a candidate choice")
  local choiceId = applied.choiceId or applied.id
  Assert.isTrue(choiceId ~= nil, "the candidate choice carries its identity")
  callOk(function()
    return session:resolveCandidate(choiceId, "keep_new")
  end, "keeping the first catch is accepted")
  return session, stream
end

local function judgeResultOf(result)
  Assert.isTrue(type(result) == "table", "judging publishes a result record")
  return {
    placement = fieldOf(result, { "placement", "place" }),
    prize = fieldOf(result, { "prizeKey", "prize", "prizeItem", "prize_key" }),
    species = fieldOf(result, { "speciesKey", "species" }),
    ranking = result.ranking,
  }
end

local function placementNumber(raw)
  if type(raw) == "number" then
    return raw
  end
  if raw == "first" then
    return 0
  end
  if raw == "second" then
    return 1
  end
  if raw == "third" then
    return 2
  end
  return nil
end

-- Judging: a full tie goes to the player through the later-equal-wins scan,
-- one opponent ahead places second, two ahead place third with its prize,
-- and three or more ahead leave consolation. No catch scores zero.
function T.judging_places_ties_and_prizes_by_the_source_scores()
  local function freshService()
    local service, factory = makeService()
    addMon(service, factory, "TOTODILE", 11)
    return service, factory
  end

  -- Full tie at the truncated mid-range score: base 40, level share
  -- floor(700/12) = 58, individual share floor(10000/186) = 53, health
  -- share from one third of maximum health.
  local tieService, tieFactory = freshService()
  local tieMon = candidateMon(tieFactory, tieService, 7, {
    hp = 31,
    attack = 31,
    defense = 31,
    speed = 7,
    specialAttack = 0,
    specialDefense = 0,
  })
  local tieScore = expectedPlayerScore(tieService, tieMon)
  local tieSession, tieStream = judgedSession(
    tieService,
    tieFactory,
    { tieScore, tieScore, tieScore, tieScore, tieScore },
    {},
    tieMon
  )
  local tieResult = judgeResultOf(callOk(function()
    return tieSession:judge()
  end, "judging a tied contest succeeds"))
  Assert.equal(
    placementNumber(tieResult.placement),
    0,
    "a full tie places the player first through the later-equal scan"
  )
  Assert.equal(tieResult.prize, "SUN_STONE", "first place without the national dex wins the sun stone without a draw")
  Assert.equal(tieResult.species, "EEVEE", "the judged result names the held candidate species")
  Assert.equal(tieStream.count, 15, "judging outside first place with the national dex draws nothing")
  Assert.equal(tieSession:sportBalls(), 19, "judging spends no sport balls")

  -- Minimum candidate: level share floor(100/12) = 8, no individual share,
  -- health share from a single hit point, against one opponent one point up.
  local lowService, lowFactory = freshService()
  local lowMon = candidateMon(lowFactory, lowService, 1, {
    hp = 0,
    attack = 0,
    defense = 0,
    speed = 0,
    specialAttack = 0,
    specialDefense = 0,
  }, 1)
  local lowScore = expectedPlayerScore(lowService, lowMon)
  local lowSession = judgedSession(
    lowService,
    lowFactory,
    { lowScore + 1, lowScore - 5, lowScore - 5, lowScore - 5, lowScore - 5 },
    {},
    lowMon
  )
  local lowResult = judgeResultOf(callOk(function()
    return lowSession:judge()
  end, "judging the minimum candidate succeeds"))
  Assert.equal(placementNumber(lowResult.placement), 1, "one opponent ahead places the player second")
  Assert.equal(lowResult.prize, "EVERSTONE", "second place wins the everstone")

  -- Maximum candidate: every share is complete, against two opponents ahead.
  local highService, highFactory = freshService()
  local highMon = candidateMon(highFactory, highService, 12, {
    hp = 31,
    attack = 31,
    defense = 31,
    speed = 31,
    specialAttack = 31,
    specialDefense = 31,
  }, true)
  local highScore = expectedPlayerScore(highService, highMon)
  Assert.equal(highScore, 340, "the maximum candidate totals base, level, individual and health shares")
  local highSession = judgedSession(
    highService,
    highFactory,
    { highScore + 2, highScore + 1, highScore - 1, highScore - 1, highScore - 1 },
    {},
    highMon
  )
  local highResult = judgeResultOf(callOk(function()
    return highSession:judge()
  end, "judging the maximum candidate succeeds"))
  Assert.equal(placementNumber(highResult.placement), 2, "two opponents ahead place the player third")
  Assert.equal(highResult.prize, "SITRUS_BERRY", "third place wins the sitrus berry")
  Assert.equal(highResult.species, "EEVEE", "the third-place result names the held candidate species")
end

-- Consolation: three opponents ahead of even the maximum candidate, and a
-- contest with no catch at all, both pay the consolation prize; the
-- no-catch result names no species. First place with the national dex draws
-- once for its stone and commits to that single judging.
function T.judging_consolation_no_catch_and_national_dex_prize_follow_the_source_rules()
  local function freshService()
    local service, factory = makeService()
    addMon(service, factory, "TOTODILE", 11)
    return service, factory
  end

  local service, factory = freshService()
  local mon = candidateMon(factory, service, 12, {
    hp = 31,
    attack = 31,
    defense = 31,
    speed = 31,
    specialAttack = 31,
    specialDefense = 31,
  }, true)
  local score = expectedPlayerScore(service, mon)
  local session = judgedSession(service, factory, { score + 3, score + 2, score + 1, score - 1, score - 1 }, {}, mon)
  local result = judgeResultOf(callOk(function()
    return session:judge()
  end, "judging into consolation succeeds"))
  Assert.equal(placementNumber(result.placement), 3, "three opponents ahead leave the player in consolation")
  Assert.equal(result.prize, "SHED_SHELL", "consolation wins the shed shell")
  Assert.equal(result.species, "EEVEE", "the consolation result still names the held candidate species")

  local emptyService, _ = freshService()
  local emptyStream = queueStream({ 0, 0, 1, 1, 0, 1, 2, 0, 1, 3, 0, 1, 4, 0, 1 })
  local emptySession = newContest(emptyService, emptyStream, {
    opponentData = uniformOpponents({ 50, 40, 30, 20, 10 }),
  })
  beginOk(emptySession, emptyService)
  local emptyResult = judgeResultOf(callOk(function()
    return emptySession:judge()
  end, "judging a contest with no catch succeeds"))
  Assert.equal(placementNumber(emptyResult.placement), 3, "no catch scores zero and places in consolation")
  Assert.equal(emptyResult.prize, "SHED_SHELL", "no catch still wins the consolation prize")
  Assert.isTrue(
    emptyResult.species == nil or emptyResult.species == 0 or emptyResult.species == "NONE",
    "no catch names no judged species"
  )

  local dexService, dexFactory = freshService()
  local dexMon = candidateMon(dexFactory, dexService, 7, {
    hp = 31,
    attack = 31,
    defense = 31,
    speed = 7,
    specialAttack = 0,
    specialDefense = 0,
  })
  local dexScore = expectedPlayerScore(dexService, dexMon)
  local dexStreamValues = {}
  for id = 0, 4 do
    dexStreamValues[#dexStreamValues + 1] = id
    dexStreamValues[#dexStreamValues + 1] = 0
    dexStreamValues[#dexStreamValues + 1] = 1
  end
  dexStreamValues[#dexStreamValues + 1] = 9
  local dexStream = queueStream(dexStreamValues)
  local dexSession = newContest(dexService, dexStream, {
    nationalDex = true,
    opponentData = uniformOpponents({ dexScore - 1, dexScore - 1, dexScore - 1, dexScore - 1, dexScore - 1 }),
  })
  local dexSessionId = beginOk(dexSession, dexService)
  local dexLead = dexService:partyMon(0)
  local dexApplied = callOk(function()
    return dexSession:applyBattleReceipt(receiptFor(dexService, dexSessionId, "dex-launch-1", dexMon, dexLead, 19))
  end, "the national-dex candidate receipt is accepted")
  Assert.equal(normalizedKind(dexApplied), "choice", "the national-dex catch yields a candidate choice")
  callOk(function()
    return dexSession:resolveCandidate(dexApplied.choiceId or dexApplied.id, "keep_new")
  end, "keeping the national-dex catch succeeds")
  local dexResult = judgeResultOf(callOk(function()
    return dexSession:judge()
  end, "judging the national-dex contest succeeds"))
  Assert.equal(placementNumber(dexResult.placement), 0, "outscoring every opponent places the player first")
  Assert.equal(dexResult.prize, "OVAL_STONE", "a prize draw of nine selects the last shiny-stone family prize")
  Assert.equal(dexStream.count, 16, "first place with the national dex spends exactly one prize draw")
  expectRefused(function()
    return dexSession:judge()
  end, "a contest is judged exactly once")
  Assert.equal(dexStream.count, 16, "rejudging draws nothing and rolls no new prize")
end

local function copyValueOf(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for key, item in pairs(value) do
    out[key] = copyValueOf(item)
  end
  return out
end

-- Judged winners publish detached placement records by zero-based rank
-- and the held catch renames only under its judged session and
-- personality, by the native ten-glyph nickname rule, before finishing
-- grants the renamed record.
function T.judged_winners_are_detached_and_the_held_catch_renames_before_finishing()
  local service, factory = makeService()
  addMon(service, factory, "TOTODILE", 11)
  local mon = candidateMon(factory, service, 7, {
    hp = 31,
    attack = 31,
    defense = 31,
    speed = 7,
    specialAttack = 0,
    specialDefense = 0,
  })
  local score = expectedPlayerScore(service, mon)
  local session = judgedSession(service, factory, { score + 10, score - 1, score - 2, score - 3, score - 4 }, {}, mon)
  Assert.isTrue(type(session.winner) == "function", "the session publishes its judged winners by rank")
  Assert.isTrue(type(session.renameHeld) == "function", "the session renames its judged held catch")
  Assert.isTrue(type(session.heldMon) == "function", "the session publishes its held catch")
  Assert.isTrue(type(session.originalPartyCount) == "function", "the session publishes its original party count")
  Assert.equal(session:originalPartyCount(), 1, "the judged session remembers its original party")
  expectRefused(function()
    return session:winner(0)
  end, "winners publish only after judging")
  local heldBeforeJudge = session:heldMon()
  expectRefused(function()
    return session:renameHeld(session:sessionId(), heldBeforeJudge.personality, "EARLY")
  end, "renaming waits for judging")
  Assert.deepEqual(session:heldMon(), heldBeforeJudge, "the refused early rename changes nothing")

  local result = judgeResultOf(callOk(function()
    return session:judge()
  end, "judging the rename contest succeeds"))
  Assert.equal(placementNumber(result.placement), 1, "one opponent ahead places the player second")

  local first = session:winner(0)
  Assert.isFalse(first.isPlayer, "rank zero names the winning opponent")
  Assert.equal(first.id, 0, "rank zero carries the opponent source identity")
  Assert.equal(first.species, "CHIKORITA", "rank zero carries the opponent species")
  Assert.equal(first.score, score + 10, "rank zero carries the opponent score")
  local secondPlace = session:winner(1)
  Assert.isTrue(secondPlace.isPlayer, "rank one names the player")
  Assert.isNil(secondPlace.id, "the player winner carries no opponent identity")
  Assert.equal(secondPlace.species, "EEVEE", "rank one carries the held species")
  Assert.equal(secondPlace.score, score, "rank one carries the player score")
  local third = session:winner(2)
  Assert.isFalse(third.isPlayer, "rank two names the next opponent")
  Assert.equal(third.id, 1, "rank two carries the next opponent identity")
  Assert.equal(third.score, score - 1, "rank two carries the next opponent score")
  expectRefused(function()
    return session:winner(3)
  end, "only the three placed ranks publish winners")
  secondPlace.species = "MUTATED"
  secondPlace.score = -1
  Assert.equal(session:winner(1).species, "EEVEE", "mutating a winner record never reaches the session")
  Assert.equal(session:winner(1).score, score, "the player winner score survives caller mutation")

  local held = session:heldMon()
  Assert.deepEqual(held, mon, "the held snapshot is the caught record before renaming")
  expectRefused(function()
    return session:renameHeld("another-session", held.personality, "BUGGY")
  end, "renaming under another session is refused")
  expectRefused(function()
    return session:renameHeld(session:sessionId(), held.personality + 1, "BUGGY")
  end, "renaming another personality is refused")
  expectRefused(function()
    return session:renameHeld(session:sessionId(), held.personality, "ABCDEFGHIJK")
  end, "a nickname over ten glyphs is refused")
  Assert.deepEqual(session:heldMon(), held, "the refused renames change no held field")

  session:renameHeld(session:sessionId(), held.personality, "BUGGY")
  local renamed = session:heldMon()
  Assert.equal(renamed.nickname, "BUGGY", "the held catch carries the new nickname")
  local expected = copyValueOf(held)
  expected.nickname = "BUGGY"
  Assert.deepEqual(renamed, expected, "renaming retains every other held field")
  session:renameHeld(session:sessionId(), held.personality, "")
  Assert.isNil(session:heldMon().nickname, "an empty rename restores the unnamed record")
  session:renameHeld(session:sessionId(), held.personality, "BUGGY")

  callOk(function()
    return session:finish(service:partyRevision(), service:boxRevision())
  end, "finishing after the rename succeeds")
  Assert.equal(service:partyCount(), 2, "finishing restores the original mon and grants the catch")
  Assert.equal(service:partyMon(1).nickname, "BUGGY", "the granted catch carries the chosen nickname")
  Assert.equal(service:partyMon(1).personality, held.personality, "the granted catch is the held catch")
  Assert.isNil(session:heldMon(), "no catch is held after finishing")
  expectRefused(function()
    return session:renameHeld(session:sessionId(), held.personality, "LATE")
  end, "renaming after finishing is refused")
end

return { tests = T }
