-- Contest battle receipts and settlement: a caught bug enters contest
-- custody detached, never the live party or boxes, until the restored
-- party is published once at the end; the held candidate changes only by
-- an explicit choice, terminal receipts route to judging rather than any
-- ordinary loss recovery, and finishing restores the original roster with
-- the used lead at its original slot beside every untouched occupant.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssBattleCommitter = require("libs.hgss.src.battle.HgssBattleCommitter")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")

local T = {}

local loadOk, BugContest = pcall(require, "libs.hgss.src.field.BugContest")

local function contestModule()
  Assert.isTrue(
    loadOk and BugContest ~= nil,
    "a bug contest session owner exists at libs.hgss.src.field.BugContest to receive battle receipts and settle custody"
  )
  return BugContest
end

local function juiceRow(power, stamina, skill, jump, speed)
  return { power = power, stamina = stamina, skill = skill, jump = jump, speed = speed }
end

local function zeroRow()
  return juiceRow(0, 0, 0, 0, 0)
end

local function queueStream(values)
  local stream = { count = 0, values = values, index = 1 }
  local function draw(label)
    Assert.isTrue(type(label) == "string" and label ~= "", "every contest draw carries a non-empty label")
    stream.count = stream.count + 1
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

local function contestDraws(extra)
  local values = {}
  for id = 0, 4 do
    values[#values + 1] = id
    values[#values + 1] = 0
    values[#values + 1] = 1
  end
  for _, value in ipairs(extra or {}) do
    values[#values + 1] = value
  end
  return values
end

local function encounterData()
  local sets = {}
  for set = 0, 3 do
    sets[set] = {}
    for position = 1, 10 do
      sets[set][position] = {
        species = "EEVEE",
        minLevel = 5,
        maxLevel = 12,
        lvlmin = 5,
        lvlmax = 12,
        rate = 100,
        weight = 100,
        score = 40,
      }
    end
  end
  sets[0][1] =
    { species = "PICHU", minLevel = 5, maxLevel = 12, lvlmin = 5, lvlmax = 12, rate = 30, weight = 30, score = 10 }
  return { sets = sets }
end

local function opponentData()
  local opponents = {}
  for id = 0, 9 do
    opponents[id] = {}
    for _ = 1, 8 do
      opponents[id][#opponents[id] + 1] = {
        species = "CHIKORITA",
        score = 10 * (id + 1),
        randmod = 1,
        national = false,
        day = 7,
      }
    end
  end
  return { opponents = opponents }
end

local function makeService()
  local catalog = CatalogFixture.makeCatalog()
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xB1600101):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  return service, CatalogFixture.makeFactory(0xB1600102, catalog), catalog
end

local function addMon(service, factory, species, level, nickname)
  local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = level or 9 }))
  if nickname ~= nil then
    mon.nickname = nickname
  end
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
  if isRefusal(first, second) and type(first) ~= "table" then
    Assert.isTrue(false, message)
  end
  return first, second
end

local function publishIfStaged(result)
  if type(result) == "table" and type(result.publish) == "function" and type(result.isCurrent) == "function" then
    result.publish()
    return true
  end
  return false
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

local function newSession(service, stream)
  local Contest = contestModule()
  return Contest.new({
    mons = service,
    encounterData = encounterData(),
    opponentData = opponentData(),
    stream = stream,
    weekday = 2,
    nationalDex = false,
  })
end

local function beginSession(service, stream)
  local session = newSession(service, stream)
  local result = callOk(function()
    return session:begin(service:partyRevision(), service:boxRevision())
  end, "beginning the contest succeeds")
  publishIfStaged(result)
  return session, sessionIdOf(result)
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

local function choiceIdOf(result)
  Assert.isTrue(type(result) == "table", "a candidate choice publishes its record")
  local choiceId = result.choiceId or result.id
  Assert.isTrue(choiceId ~= nil, "a candidate choice carries its identity")
  return choiceId
end

local function candidateOf(result)
  local candidate = result.new or result.candidate or result.caught or result.newMon
  Assert.isTrue(type(candidate) == "table", "a candidate choice carries the newly caught mon")
  return candidate
end

local function previousOf(result)
  return result.previous or result.previousCandidate or result.held or result.old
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

local function caughtMon(factory, species, level, nickname)
  local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = level }))
  mon.nickname = nickname
  return mon
end

local function partySnapshot(service)
  local snapshot = {}
  for slot0 = 0, service:partyCount() - 1 do
    snapshot[#snapshot + 1] = { mon = service:partyMon(slot0), row = service:partyAprijuice(slot0) }
  end
  return snapshot
end

local function boxContainsPersonality(service, personality)
  for box = 0, service:boxCount() - 1 do
    for slot = 0, 29 do
      local mon = service:boxMon(box, slot)
      if mon ~= nil and mon.personality == personality then
        return box, slot
      end
    end
  end
  return nil
end

local function partyContainsPersonality(service, personality)
  for slot0 = 0, service:partyCount() - 1 do
    if service:partyMon(slot0).personality == personality then
      return slot0
    end
  end
  return nil
end

local function judgeResultOf(session)
  return callOk(function()
    return session:judge()
  end, "judging with no held catch succeeds")
end

local function damagedLead(service, hpDrop)
  local lead = service:partyMon(0)
  lead.condition.currentHp = math.max(1, lead.condition.currentHp - (hpDrop or 3))
  return lead
end

-- A capture through the real battle committer in contest mode spends one
-- ball and holds the candidate detached: no party or box insertion, a
-- replay spends nothing again, and the choice between an earlier and a
-- later catch is the explicit choice supplied, never the higher level.
function T.capture_receipts_hold_the_candidate_until_an_explicit_choice()
  local service, factory = makeService()
  addMon(service, factory, "CHIKORITA", 9, "LEADMON")
  addMon(service, factory, "EEVEE", 8, "SECOND")
  local leadRow = juiceRow(21, 22, 23, 24, 25)
  seedRows(service, { leadRow, juiceRow(-31, -32, -33, -34, -35) })
  local session, sessionId = beginSession(service, queueStream(contestDraws()))
  Assert.equal(service:partyCount(), 1, "registration leaves only the lead in the live party")

  local weak = caughtMon(factory, "PICHU", 5, "WEAKBUG")
  local usedLead = damagedLead(service, 4)
  local commitReceipt = receiptFor(service, sessionId, "contest-catch-1", weak, usedLead, 19)
  Assert.isTrue(commitReceipt.committed == true, "the contest battle publishes through the committer")
  Assert.isTrue(
    commitReceipt.placements == nil or #commitReceipt.placements == 0,
    "a contest capture receives no ordinary party or box placement"
  )
  Assert.isNil(
    partyContainsPersonality(service, weak.personality),
    "the caught candidate is not inserted into the party"
  )
  Assert.isNil(boxContainsPersonality(service, weak.personality), "the caught candidate is not inserted into a box")

  local receipt = commitReceipt
  local applied = callOk(function()
    return session:applyBattleReceipt(receipt)
  end, "applying the first capture receipt succeeds")
  Assert.equal(normalizedKind(applied), "choice", "a first catch yields a candidate choice")
  Assert.deepEqual(candidateOf(applied), weak, "the choice carries the caught candidate detached")
  Assert.isNil(previousOf(applied), "a first catch has no previous candidate")
  Assert.equal(session:sportBalls(), 19, "one capture receipt spends exactly one sport ball")
  Assert.deepEqual(service:partyMon(0), usedLead, "the used lead update lands in the reduced party")
  Assert.deepEqual(service:partyAprijuice(0), leadRow, "the lead update preserves its juice row")

  expectRefused(function()
    return session:applyBattleReceipt(receipt)
  end, "replaying a consumed capture receipt is refused")
  Assert.equal(session:sportBalls(), 19, "a replayed receipt spends no second ball")
  Assert.equal(service:partyCount(), 1, "a replayed receipt inserts nothing")

  local firstChoice = choiceIdOf(applied)
  expectRefused(function()
    return session:resolveCandidate(firstChoice, "keep_previous")
  end, "keeping a previous candidate that does not exist is refused")
  Assert.equal(session:sportBalls(), 19, "a refused choice spends nothing")
  callOk(function()
    return session:resolveCandidate(firstChoice, "keep_new")
  end, "keeping the first catch is accepted")
  Assert.isNil(
    partyContainsPersonality(service, weak.personality),
    "resolving the choice still grants no party insertion"
  )
  Assert.isNil(boxContainsPersonality(service, weak.personality), "resolving the choice still grants no box insertion")
  expectRefused(function()
    return session:resolveCandidate(firstChoice, "keep_new")
  end, "a consumed choice cannot resolve twice")

  local strong = caughtMon(factory, "EEVEE", 14, "STRONGBUG")
  local leadAfterSecond = damagedLead(service, 2)
  local secondApplied = callOk(function()
    return session:applyBattleReceipt(receiptFor(service, sessionId, "contest-catch-2", strong, leadAfterSecond, 18))
  end, "applying the second capture receipt succeeds")
  Assert.equal(normalizedKind(secondApplied), "choice", "a second catch yields a candidate choice")
  Assert.deepEqual(
    candidateOf(secondApplied),
    strong,
    "the second choice carries the stronger catch as the new candidate"
  )
  Assert.deepEqual(
    previousOf(secondApplied),
    weak,
    "the second choice carries the held catch as the previous candidate"
  )
  Assert.equal(session:sportBalls(), 18, "the second capture receipt spends one more ball")
  callOk(function()
    return session:resolveCandidate(choiceIdOf(secondApplied), "keep_previous")
  end, "explicitly keeping the weaker previous catch is accepted")
  Assert.isNil(
    partyContainsPersonality(service, weak.personality),
    "the kept previous catch stays out of the party until finishing"
  )
  Assert.isNil(partyContainsPersonality(service, strong.personality), "the refused new catch is not inserted either")

  local finished = callOk(function()
    return session:judge()
  end, "judging after explicit choices succeeds")
  Assert.isTrue(type(finished) == "table", "judging publishes its result")
  local fin = callOk(function()
    return session:finish(service:partyRevision(), service:boxRevision())
  end, "finishing the contest succeeds")
  publishIfStaged(fin)
  Assert.equal(service:partyCount(), 3, "finishing restores the original two mons and appends the kept catch")
  Assert.equal(
    service:partyMon(2).personality,
    weak.personality,
    "the explicitly kept previous catch is the one granted"
  )
  Assert.deepEqual(service:partyAprijuice(2), zeroRow(), "the granted catch starts at a zero row")
end

-- Terminal receipts: a lost battle and a final ball both end the contest
-- for judging, never through ordinary loss recovery, and slot spend stays
-- exactly once per consumed receipt.
function T.terminal_receipts_end_the_contest_for_judging_without_ordinary_recovery()
  local service, factory = makeService()
  addMon(service, factory, "CHIKORITA", 9, "LEADMON")
  addMon(service, factory, "EEVEE", 8, "SECOND")
  local session, sessionId = beginSession(service, queueStream(contestDraws()))
  local faintedLead = service:partyMon(0)
  faintedLead.condition.currentHp = 0
  local lost = callOk(function()
    return session:applyBattleReceipt(receiptFor(service, sessionId, "contest-loss-1", nil, faintedLead, 19, "loss"))
  end, "applying a lost battle receipt succeeds")
  Assert.equal(normalizedKind(lost), "end", "losing the contest battle ends the contest for judging")
  Assert.equal(service:partyCount(), 1, "a lost contest battle triggers no ordinary return or party change")
  Assert.equal(session:sportBalls(), 19, "the lost battle receipt spends its ball once")
  expectRefused(function()
    return session:applyBattleReceipt(receiptFor(service, sessionId, "contest-loss-1", nil, faintedLead, 19, "loss"))
  end, "replaying the terminal receipt is refused")
  Assert.equal(session:sportBalls(), 19, "the replayed terminal receipt spends nothing")
  local result = callOk(function()
    return session:judge()
  end, "judging after a lost battle succeeds")
  Assert.isTrue(type(result) == "table", "judging after a loss publishes its result")

  local finalService, finalFactory = makeService()
  addMon(finalService, finalFactory, "CHIKORITA", 9, "LEADMON")
  local finalSession, finalSessionId = beginSession(finalService, queueStream(contestDraws()))
  local finalCatch = caughtMon(finalFactory, "PICHU", 6, "LASTBUG")
  local finalLead = damagedLead(finalService, 1)
  local finalApplied = callOk(function()
    return finalSession:applyBattleReceipt(
      receiptFor(finalService, finalSessionId, "contest-final-1", finalCatch, finalLead, 0)
    )
  end, "applying the final-ball capture succeeds")
  Assert.equal(normalizedKind(finalApplied), "choice", "a final-ball catch still yields its candidate choice")
  Assert.equal(finalSession:sportBalls(), 0, "the final-ball receipt spends the last ball")
  callOk(function()
    return finalSession:resolveCandidate(choiceIdOf(finalApplied), "keep_new")
  end, "keeping the final-ball catch succeeds")
  expectRefused(function()
    return finalSession:applyBattleReceipt(
      receiptFor(finalService, finalSessionId, "contest-after-final", finalCatch, finalLead, 0)
    )
  end, "no further receipt lands after the final ball ends the contest")
  Assert.equal(finalSession:sportBalls(), 0, "the refused extra receipt spends nothing")

  local missService, missFactory = makeService()
  addMon(missService, missFactory, "CHIKORITA", 9, "LEADMON")
  local missSession, missSessionId = beginSession(missService, queueStream(contestDraws()))
  local missLead = damagedLead(missService, 1)
  local missed = callOk(function()
    return missSession:applyBattleReceipt(
      receiptFor(missService, missSessionId, "contest-final-miss", nil, missLead, 0, "win")
    )
  end, "applying the final-ball miss succeeds")
  Assert.equal(normalizedKind(missed), "end", "a final ball without a catch ends the contest")
  Assert.equal(missSession:sportBalls(), 0, "the final miss spends the last ball")
  Assert.equal(missService:partyCount(), 1, "the final miss inserts no candidate")
  local missResult = judgeResultOf(missSession)
  Assert.isTrue(missResult ~= nil, "judging after the final miss succeeds")
end

-- Finishing restores every untouched occupant and row exactly, writes the
-- used lead back at its original slot with its battle state, and grants
-- the resolved catch once; stale and repeated finishes publish nothing,
-- and the restored roster survives a save round trip.
function T.finish_restores_the_original_roster_with_the_used_lead_and_one_catch()
  local service, factory = makeService()
  addMon(service, factory, "CHIKORITA", 9, "FAINTED")
  local egg = factory:createScriptEgg({
    species = "PICHU",
    profile = CatalogFixture.profile(),
    location = 2014,
    date = { year = 2009, month = 9, day = 13 },
  })
  Assert.isTrue(service:addMon(egg), "the egg joins the original party")
  addMon(service, factory, "TOTODILE", 11, "ORIGLEAD")
  addMon(service, factory, "EEVEE", 8, "LASTMON")
  local rows = {
    juiceRow(11, 12, 13, 14, 15),
    juiceRow(-21, -22, -23, -24, -25),
    juiceRow(31, 32, 33, 34, 35),
    juiceRow(-41, -42, -43, -44, -45),
  }
  seedRows(service, rows)
  local fainted = service:partyMon(0)
  fainted.condition.currentHp = 0
  local faintPrep = assert(service:preparePartyBatch(service:partyRevision(), { { slot = 0, mon = fainted } }, {}))
  faintPrep.publish()
  local original = partySnapshot(service)

  local session, sessionId = beginSession(service, queueStream(contestDraws()))
  local usedLead = damagedLead(service, 6)
  usedLead.heldItem = "SITRUS_BERRY"
  local caught = caughtMon(factory, "PICHU", 7, "KEPTBUG")
  local applied = callOk(function()
    return session:applyBattleReceipt(receiptFor(service, sessionId, "restore-catch-1", caught, usedLead, 19))
  end, "applying the catch receipt before restore succeeds")
  callOk(function()
    return session:resolveCandidate(choiceIdOf(applied), "keep_new")
  end, "keeping the catch before restore succeeds")

  local reducedRevision = service:partyRevision()
  expectRefused(function()
    return session:finish(reducedRevision + 1, service:boxRevision())
  end, "finishing under a stale revision is refused")
  Assert.equal(service:partyCount(), 1, "a stale finish leaves the reduced party untouched")
  Assert.deepEqual(service:partyMon(0), usedLead, "a stale finish loses no lead state")

  callOk(function()
    return session:judge()
  end, "judging before restore succeeds")
  local fin = callOk(function()
    return session:finish(service:partyRevision(), service:boxRevision())
  end, "finishing succeeds at current revisions")
  publishIfStaged(fin)

  Assert.equal(service:partyCount(), 5, "restore brings back the original four and appends the catch")
  Assert.deepEqual(service:partyMon(0), original[1].mon, "the fainted occupant returns exactly as backed up")
  Assert.deepEqual(service:partyAprijuice(0), rows[1], "the fainted occupant row returns exactly")
  Assert.deepEqual(service:partyMon(1), original[2].mon, "the egg returns exactly as backed up")
  Assert.deepEqual(service:partyAprijuice(1), rows[2], "the egg occupant row returns exactly")
  Assert.deepEqual(service:partyMon(2), usedLead, "the used lead returns at its original slot with its battle state")
  Assert.deepEqual(service:partyAprijuice(2), rows[3], "the used lead keeps its original row at its original slot")
  Assert.deepEqual(service:partyMon(3), original[4].mon, "the trailing occupant returns exactly as backed up")
  Assert.deepEqual(service:partyAprijuice(3), rows[4], "the trailing occupant row returns exactly")
  Assert.deepEqual(service:partyMon(4), caught, "the kept catch is appended once with its caught record")
  Assert.deepEqual(service:partyAprijuice(4), zeroRow(), "the appended catch starts at a zero row")

  local restoredRevision = service:partyRevision()
  expectRefused(function()
    return session:finish(service:partyRevision(), service:boxRevision())
  end, "a repeated finish is refused")
  Assert.equal(service:partyRevision(), restoredRevision, "a repeated finish publishes nothing")
  Assert.equal(service:partyCount(), 5, "a repeated finish grants no second catch")

  local restored = HgssMonService.new({
    catalog = CatalogFixture.makeCatalog(),
    bucket = service:capture(),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  Assert.deepEqual(
    partySnapshot(restored),
    partySnapshot(service),
    "the restored roster and rows survive a save round trip"
  )
end

-- With a full original party the kept catch goes to the first empty box
-- slot, scanning from the active box, while the restored party stays full.
function T.finish_places_the_catch_in_the_first_empty_box_when_the_party_is_full()
  local service, factory = makeService()
  local species = { "CHIKORITA", "TOTODILE", "EEVEE", "PICHU", "SHEDINJA", "CHIKORITA" }
  for index, key in ipairs(species) do
    addMon(service, factory, key, 9, "MON" .. index)
  end
  local filler = caughtMon(factory, "EEVEE", 5, "BOXEDFIRST")
  local fillerPrep = assert(service:preparePcChanges({
    partyRevision = service:partyRevision(),
    boxRevision = service:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = filler } } }))
  fillerPrep.publish()

  local session, sessionId = beginSession(service, queueStream(contestDraws()))
  local usedLead = damagedLead(service, 2)
  local caught = caughtMon(factory, "PICHU", 6, "BOXKEPT")
  local applied = callOk(function()
    return session:applyBattleReceipt(receiptFor(service, sessionId, "box-catch-1", caught, usedLead, 19))
  end, "applying the catch for a full party succeeds")
  callOk(function()
    return session:resolveCandidate(choiceIdOf(applied), "keep_new")
  end, "keeping the catch for a full party succeeds")
  callOk(function()
    return session:judge()
  end, "judging the full-party contest succeeds")
  local fin = callOk(function()
    return session:finish(service:partyRevision(), service:boxRevision())
  end, "finishing into a box succeeds")
  publishIfStaged(fin)

  Assert.equal(service:partyCount(), 6, "the full original party is restored without the catch")
  Assert.isNil(partyContainsPersonality(service, caught.personality), "the catch does not displace a party occupant")
  local box, slot = boxContainsPersonality(service, caught.personality)
  Assert.equal(box, 0, "the catch lands in the active box")
  Assert.equal(slot, 1, "the catch takes the first empty slot after the occupied opener")
  Assert.deepEqual(service:boxMon(0, 1), caught, "the boxed catch keeps its caught record")
end

-- With no party room and no empty box slot, finishing refuses and the
-- reduced party stays exactly as it was: the catch is never dropped.
function T.finish_refuses_when_no_storage_can_hold_the_catch()
  local service, factory = makeService()
  local species = { "CHIKORITA", "TOTODILE", "EEVEE", "PICHU", "SHEDINJA", "CHIKORITA" }
  for index, key in ipairs(species) do
    addMon(service, factory, key, 9, "MON" .. index)
  end
  local filler = caughtMon(factory, "EEVEE", 5, "FILLER")
  local filling = {}
  for box = 0, service:boxCount() - 1 do
    for slot = 0, 29 do
      filling[#filling + 1] = { box = box, slot = slot, mon = filler }
    end
  end
  local fillPrep = assert(service:preparePcChanges({
    partyRevision = service:partyRevision(),
    boxRevision = service:boxRevision(),
  }, { boxUpdates = filling }))
  fillPrep.publish()

  local session, sessionId = beginSession(service, queueStream(contestDraws()))
  local usedLead = damagedLead(service, 2)
  local caught = caughtMon(factory, "PICHU", 6, "NOWHERE")
  local applied = callOk(function()
    return session:applyBattleReceipt(receiptFor(service, sessionId, "full-catch-1", caught, usedLead, 19))
  end, "applying the catch with full storage succeeds")
  callOk(function()
    return session:resolveCandidate(choiceIdOf(applied), "keep_new")
  end, "keeping the catch with full storage succeeds")
  callOk(function()
    return session:judge()
  end, "judging with full storage succeeds")
  local reduced = service:capture()
  expectRefused(function()
    return session:finish(service:partyRevision(), service:boxRevision())
  end, "finishing with nowhere to hold the catch is refused")
  Assert.deepEqual(service:capture(), reduced, "the refused finish leaves the reduced party untouched")
  Assert.isNil(partyContainsPersonality(service, caught.personality), "the refused catch enters no party slot")
  Assert.isNil(boxContainsPersonality(service, caught.personality), "the refused catch overwrites no box slot")
  Assert.isTrue(type(session.heldMon) == "function", "the session still publishes its held catch after the refusal")
  Assert.deepEqual(session:heldMon(), caught, "the refused finish loses no held catch")
end

-- The held snapshot is detached custody: mutating a published snapshot
-- never reaches the record finishing grants exactly once.
function T.held_snapshot_mutation_never_reaches_the_granted_catch()
  local service, factory = makeService()
  addMon(service, factory, "CHIKORITA", 9, "LEADMON")
  local session, sessionId = beginSession(service, queueStream(contestDraws()))
  local usedLead = damagedLead(service, 2)
  local caught = caughtMon(factory, "PICHU", 6, "KEPTBUG")
  local applied = callOk(function()
    return session:applyBattleReceipt(receiptFor(service, sessionId, "held-detach-1", caught, usedLead, 19))
  end, "applying the catch succeeds")
  callOk(function()
    return session:resolveCandidate(choiceIdOf(applied), "keep_new")
  end, "keeping the catch succeeds")
  Assert.isTrue(type(session.heldMon) == "function", "the session publishes its held catch detached")
  local snapshot = session:heldMon()
  snapshot.species = "EEVEE"
  snapshot.nickname = "FORGED"
  snapshot.condition.currentHp = 1
  Assert.deepEqual(session:heldMon(), caught, "the session record survives snapshot mutation")
  callOk(function()
    return session:judge()
  end, "judging the detached custody contest succeeds")
  callOk(function()
    return session:finish(service:partyRevision(), service:boxRevision())
  end, "finishing grants the untouched catch")
  Assert.deepEqual(service:partyMon(1), caught, "the granted catch is the committed record, not the mutation")
end

-- Cancellation restores the backed-up roster with the used lead state and
-- grants nothing; timing expiry ends the session the same way through the
-- normal finish; and no save capture can describe the reduced party while
-- a contest session is active.
function T.cancel_and_timeout_restore_safely_and_saves_block_during_the_session()
  local service, factory = makeService()
  addMon(service, factory, "CHIKORITA", 9, "FIRST")
  addMon(service, factory, "TOTODILE", 10, "LEADORIG")
  addMon(service, factory, "EEVEE", 8, "THIRD")
  local rows = { juiceRow(51, 52, 53, 54, 55), juiceRow(-61, -62, -63, -64, -65), juiceRow(71, 72, 73, 74, 75) }
  seedRows(service, rows)
  local original = partySnapshot(service)

  local session, sessionId = beginSession(service, queueStream(contestDraws()))
  local usedLead = damagedLead(service, 5)

  local SaveCoordinator = require("game.hgss.src.field.FieldSaveCoordinator")
  local function saveGateRefuses(activeSession)
    local runtime = {
      bugContest = activeSession,
      bugContestSession = activeSession,
      contest = activeSession,
      battleCoordinator = {
        activeBattle = function(_)
          return nil
        end,
        hasLaunch = function(_)
          return false
        end,
      },
      session = {
        player = { motion = "idle" },
        transition = nil,
        mapEntryController = {
          isActive = function(_)
            return false
          end,
        },
      },
    }
    local coordinator = SaveCoordinator.new(runtime)
    local record, reason = coordinator:capture(false)
    Assert.isNil(record, "no save capture describes the reduced contest party")
    Assert.isTrue(
      type(reason) == "string" and reason:lower():find("contest", 1, true) ~= nil,
      "the save refusal names the active contest: " .. tostring(reason)
    )
  end
  saveGateRefuses(session)

  local leadApplied = callOk(function()
    return session:applyBattleReceipt(receiptFor(service, sessionId, "cancel-progress-1", nil, usedLead, 19, "win"))
  end, "applying ordinary contest progress succeeds")
  Assert.equal(normalizedKind(leadApplied), "continue", "an uneventful battle continues the contest")
  Assert.deepEqual(service:partyMon(0), usedLead, "contest progress lands on the live lead")

  local cancelled = callOk(function()
    return session:cancel()
  end, "cancelling the contest succeeds")
  publishIfStaged(cancelled)
  Assert.deepEqual(partySnapshot(service), {
    { mon = usedLead, row = rows[1] },
    original[2],
    original[3],
  }, "cancellation restores the backed-up roster with the used lead at its original slot")
  expectRefused(function()
    return session:judge()
  end, "a cancelled contest cannot be judged")
  expectRefused(function()
    return session:cancel()
  end, "a cancelled contest cannot cancel twice")

  local timedService, timedFactory = makeService()
  addMon(timedService, timedFactory, "CHIKORITA", 9, "FIRST")
  addMon(timedService, timedFactory, "TOTODILE", 10, "TIMEDLEAD")
  seedRows(timedService, { juiceRow(81, 82, 83, 84, 85), juiceRow(-91, -92, -93, -94, -95) })
  local timedOriginal = partySnapshot(timedService)
  local timedSession, timedSessionId = beginSession(timedService, queueStream(contestDraws()))
  local timedLead = damagedLead(timedService, 3)
  callOk(function()
    return timedSession:applyBattleReceipt(
      receiptFor(timedService, timedSessionId, "timeout-progress-1", nil, timedLead, 18, "win")
    )
  end, "applying progress before expiry succeeds")
  local expired = callOk(function()
    return timedSession:advanceMinutes(20)
  end, "advancing to expiry succeeds")
  Assert.equal(normalizedKind(expired), "end", "expiry ends the contest for judging")
  callOk(function()
    return timedSession:judge()
  end, "judging after expiry succeeds")
  local fin = callOk(function()
    return timedSession:finish(timedService:partyRevision(), timedService:boxRevision())
  end, "finishing after expiry succeeds")
  publishIfStaged(fin)
  Assert.deepEqual(partySnapshot(timedService), {
    { mon = timedLead, row = timedOriginal[1].row },
    timedOriginal[2],
  }, "expiry finish restores the roster with the used lead and grants no catch")
end

return { tests = T }
