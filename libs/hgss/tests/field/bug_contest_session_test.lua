-- Bug-contest session guards: receipts naming another session or mode are
-- refused without spending balls or consuming their launch, a pending
-- candidate choice blocks judging and finishing until it resolves by its
-- exact identity, and a session cannot begin or cancel twice. The live
-- session flows these guards protect are covered by the sibling contest
-- suites; this file pins the refusal edges only.

local Assert = require("tests.support.Assert")
local HgssBattleCommitter = require("libs.hgss.src.battle.HgssBattleCommitter")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")

local T = {}

local BugContest = require("libs.hgss.src.field.BugContest")

local function queueStream(values)
  local stream = { values = values, index = 1 }
  function stream:nextU16(label)
    Assert.isTrue(type(label) == "string" and label ~= "", "every contest draw carries a label")
    local value = self.values[self.index]
    Assert.isTrue(value ~= nil, "the scripted contest draw stream is not exhausted")
    self.index = self.index + 1
    return value
  end
  return stream
end

local function slot(species, score)
  return {
    species = species,
    minLevel = 5,
    maxLevel = 12,
    lvlmin = 5,
    lvlmax = 12,
    rate = 100,
    weight = 100,
    score = score,
  }
end

local function encounterData()
  local sets = {}
  for set = 0, 3 do
    sets[set] = {}
    for position = 1, 10 do
      sets[set][position] = slot(position == 1 and "EEVEE" or "CHIKORITA", 40)
    end
  end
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
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xB1600201):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0xB1600202, catalog)
  local lead = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA", level = 9 }))
  Assert.isTrue(service:addMon(lead), "fixture lead joins the party")
  return service, factory, catalog
end

local function newSession(service, stream)
  return BugContest.new({
    mons = service,
    encounterData = encounterData(),
    opponentData = opponentData(),
    stream = stream,
    weekday = 2,
    nationalDex = false,
  })
end

local function contestDraws()
  local values = {}
  for id = 0, 4 do
    values[#values + 1] = id
    values[#values + 1] = 0
    values[#values + 1] = 1
  end
  return values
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

-- Receipts for another session or another mode refuse before any ball is
-- spent or launch consumed, so the genuine receipt still lands afterwards.
function T.receipts_for_another_session_or_mode_spend_nothing()
  local service, factory = makeService()
  local session = newSession(service, queueStream(contestDraws()))
  local begun = session:begin(service:partyRevision(), service:boxRevision())
  local sessionId = begun.sessionId
  local lead = service:partyMon(0)
  local caught = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = 7 }))

  Assert.throws(function()
    return session:applyBattleReceipt(receiptFor(service, "another-session", "guard-1", caught, lead, 19))
  end, "a receipt naming another session is refused")
  Assert.equal(session:sportBalls(), 20, "the refused receipt spends no ball")
  Assert.throws(function()
    return session:applyBattleReceipt(receiptFor(service, sessionId, "guard-1", caught, lead, 19, "win", "safari"))
  end, "a receipt in an ordinary capture mode is refused")
  Assert.equal(session:sportBalls(), 20, "the mode refusal spends no ball")

  local applied = session:applyBattleReceipt(receiptFor(service, sessionId, "guard-1", caught, lead, 19))
  Assert.equal(applied.kind, "candidate_choice", "the genuine receipt still lands after the refusals")
  Assert.equal(session:sportBalls(), 19, "the genuine receipt spends its one ball")
end

-- A pending choice blocks judging and finishing, a wrong choice identity
-- refuses without clearing it, and the exact identity resolves it.
function T.pending_choice_blocks_judging_and_finishing_until_resolved()
  local service, factory = makeService()
  local session = newSession(service, queueStream(contestDraws()))
  local begun = session:begin(service:partyRevision(), service:boxRevision())
  local lead = service:partyMon(0)
  local caught = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = 7 }))
  local applied = session:applyBattleReceipt(receiptFor(service, begun.sessionId, "pending-1", caught, lead, 19))
  Assert.throws(function()
    return session:judge()
  end, "judging waits for the candidate choice")
  Assert.throws(function()
    return session:finish(service:partyRevision(), service:boxRevision())
  end, "finishing waits for judging")
  Assert.throws(function()
    return session:resolveCandidate("not-the-choice", "keep_new")
  end, "a choice naming another pending choice is refused")
  local resolved = session:resolveCandidate(applied.choiceId, "keep_new")
  Assert.equal(resolved.kind, "continue", "resolving the choice continues the contest")
  Assert.isTrue(type(session:judge()) == "table", "judging proceeds once the choice resolves")
end

-- A session begins and cancels exactly once, and cannot cancel before it
-- begins.
function T.session_begins_and_cancels_exactly_once()
  local service = makeService()
  local idle = newSession(service, queueStream(contestDraws()))
  Assert.throws(function()
    return idle:cancel()
  end, "a session that never began cannot cancel")
  Assert.isFalse(idle:isActive(), "an unbegun session owns no field")

  local session = newSession(service, queueStream(contestDraws()))
  session:begin(service:partyRevision(), service:boxRevision())
  Assert.isTrue(session:isActive(), "a begun session owns the reduced party")
  Assert.throws(function()
    return session:begin(service:partyRevision(), service:boxRevision())
  end, "a session begins exactly once")
  session:cancel()
  Assert.isFalse(session:isActive(), "a cancelled session releases the field")
  Assert.equal(service:partyCount(), 1, "cancellation restored the one-mon party")
end

-- A committer-shaped receipt carries its detached candidate and still
-- yields the candidate choice.
function T.committer_candidate_receipts_yield_the_candidate_choice()
  local service, factory = makeService()
  local session = newSession(service, queueStream(contestDraws()))
  local begun = session:begin(service:partyRevision(), service:boxRevision())
  local lead = service:partyMon(0)
  local caught = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = 7 }))
  local applied = session:applyBattleReceipt(receiptFor(service, begun.sessionId, "committer-1", caught, lead, 19))
  Assert.equal(applied.kind, "candidate_choice")
  Assert.deepEqual(applied.new, caught, "the committer candidate is held detached for the choice")
  Assert.equal(session:sportBalls(), 19)
end

return { tests = T }
