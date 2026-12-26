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
    lvlmin = 5,
    lvlmax = 12,
    rate = 100,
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

-- The custody contract: a pending candidate choice blocks admission and
-- hunting until it resolves by its stamped identity, every snapshot the
-- session publishes is detached from the stored candidate, and the
-- original party count stays readable while custody is owned.
function T.pending_choice_blocks_admission_and_snapshots_stay_detached()
  local service, factory = makeService()
  local second = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = 8 }))
  Assert.isTrue(service:addMon(second), "the second original party member joins")
  local session = newSession(service, queueStream(contestDraws()))
  Assert.isTrue(type(session.canHunt) == "function", "the session publishes whether the hunt is live")
  Assert.isTrue(type(session.heldMon) == "function", "the session publishes its held catch")
  Assert.isTrue(type(session.pendingChoice) == "function", "the session publishes its pending choice")
  Assert.isTrue(type(session.originalPartyCount) == "function", "the session publishes its original party count")
  Assert.isFalse(session:canHunt(), "an unbegun session cannot hunt")
  Assert.isNil(session:heldMon(), "an unbegun session holds no catch")
  Assert.isNil(session:pendingChoice(), "an unbegun session awaits no choice")
  local begun = session:begin(service:partyRevision(), service:boxRevision())
  Assert.isTrue(session:canHunt(), "a live session with balls remaining can hunt")
  Assert.equal(session:originalPartyCount(), 2, "the session remembers the original party count")
  Assert.isNil(session:heldMon(), "no catch is held before the first capture")
  Assert.equal(session:admitBattle().ballsRemainingBefore, 20, "admission carries the opening counter")

  local lead = service:partyMon(0)
  local caught = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = 7 }))
  local applied = session:applyBattleReceipt(receiptFor(service, begun.sessionId, "custody-1", caught, lead, 19))
  Assert.equal(applied.kind, "candidate_choice")
  Assert.equal(applied.sessionId, begun.sessionId, "the choice receipt is stamped with its session")
  Assert.equal(applied.sportBalls, 19, "the choice receipt carries the remaining counter")
  Assert.isNil(applied.previous, "a first catch has no previous candidate")

  local pending = session:pendingChoice()
  Assert.isTrue(type(pending) == "table", "the pending choice publishes its stamped snapshot")
  Assert.equal(pending.sessionId, begun.sessionId, "the pending snapshot names its session")
  Assert.equal(pending.choiceId, applied.choiceId, "the pending snapshot carries the choice identity")
  Assert.equal(pending.sportBalls, 19, "the pending snapshot carries the remaining counter")
  Assert.deepEqual(pending.new, caught, "the pending snapshot carries the new candidate detached")
  Assert.isNil(pending.previous, "a first-catch pending snapshot has no previous candidate")
  pending.new.species = "MUTATED"
  applied.new.species = "MUTATED"
  Assert.deepEqual(session:pendingChoice().new, caught, "mutating a pending snapshot never reaches the session")
  Assert.deepEqual(session:pendingChoice(), session:pendingChoice(), "reading the pending choice consumes nothing")

  Assert.isFalse(session:canHunt(), "a pending choice stops hunting until it resolves")
  Assert.throws(function()
    return session:admitBattle()
  end, "admission refuses while a candidate choice is pending")
  Assert.equal(session:sportBalls(), 19, "the refused admission spends no ball")

  local resolved = session:resolveCandidate(applied.choiceId, "keep_new")
  Assert.equal(resolved.kind, "continue", "resolving a mid-contest choice continues the hunt")
  Assert.isTrue(session:canHunt(), "hunting resumes once the choice resolves")
  Assert.isNil(session:pendingChoice(), "the resolved choice no longer pends")
  local held = session:heldMon()
  Assert.deepEqual(held, caught, "the held snapshot carries the kept catch detached")
  held.species = "MUTATED"
  held.condition.currentHp = 1
  Assert.deepEqual(session:heldMon(), caught, "mutating the held snapshot never reaches the kept catch")
  Assert.equal(session:admitBattle().ballsRemainingBefore, 19, "admission resumes with the spent counter")
  Assert.equal(session:originalPartyCount(), 2, "the original party count survives the first catch")
end

-- A second catch pends with the held catch as its previous candidate,
-- and keeping the previous preserves that whole original record.
function T.second_pending_choice_carries_the_held_catch_as_previous()
  local service, factory = makeService()
  local session = newSession(service, queueStream(contestDraws()))
  local begun = session:begin(service:partyRevision(), service:boxRevision())
  local lead = service:partyMon(0)
  local first = factory:createNormal(CatalogFixture.normalRequest({ species = "PICHU", level = 5 }))
  local firstApplied = session:applyBattleReceipt(receiptFor(service, begun.sessionId, "choice-1", first, lead, 19))
  session:resolveCandidate(firstApplied.choiceId, "keep_new")
  local second = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = 9 }))
  local secondApplied = session:applyBattleReceipt(receiptFor(service, begun.sessionId, "choice-2", second, lead, 18))
  Assert.deepEqual(secondApplied.previous, first, "the second receipt carries the held catch as previous")
  local pending = session:pendingChoice()
  Assert.deepEqual(pending.previous, first, "the pending snapshot carries the held catch as previous")
  Assert.deepEqual(pending.new, second, "the pending snapshot carries the new catch")
  Assert.equal(pending.sportBalls, 18, "the pending snapshot carries the remaining counter")
  session:resolveCandidate(pending.choiceId, "keep_previous")
  Assert.deepEqual(session:heldMon(), first, "keeping the previous preserves the whole original record")
end

-- Terminal routes keep their reasons distinct: a lost battle, a missed
-- final ball, and the clock each end the contest under their own name,
-- and a final-ball catch resolves to its own terminal reason after the
-- choice instead of ending on the receipt.
function T.terminal_reasons_stay_distinct_including_the_final_ball_catch()
  local function freshSession()
    local service, factory = makeService()
    local session = newSession(service, queueStream(contestDraws()))
    local begun = session:begin(service:partyRevision(), service:boxRevision())
    return service, factory, session, begun.sessionId, service:partyMon(0)
  end

  local lossService, _, lossSession, lossId, lossLead = freshSession()
  local lost = lossSession:applyBattleReceipt(receiptFor(lossService, lossId, "term-loss", nil, lossLead, 19, "loss"))
  Assert.equal(lost.kind, "ended")
  Assert.equal(lost.reason, "loss", "a lost battle ends under the loss reason")
  Assert.isFalse(lossSession:canHunt(), "an ended session cannot hunt")
  Assert.throws(function()
    return lossSession:admitBattle()
  end, "admission refuses once the contest has ended")

  local missService, _, missSession, missId, missLead = freshSession()
  local missed = missSession:applyBattleReceipt(receiptFor(missService, missId, "term-miss", nil, missLead, 0, "win"))
  Assert.equal(missed.kind, "ended")
  Assert.equal(missed.reason, "balls", "a missed final ball ends under the balls reason")

  local _, _, timeSession = freshSession()
  local timed = timeSession:advanceMinutes(20)
  Assert.equal(timed.kind, "ended")
  Assert.equal(timed.reason, "time", "the clock ends the contest under the time reason")

  local finalService, finalFactory, finalSession, finalId, finalLead = freshSession()
  local caught = finalFactory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = 7 }))
  local applied = finalSession:applyBattleReceipt(receiptFor(finalService, finalId, "term-final", caught, finalLead, 0))
  Assert.equal(applied.kind, "candidate_choice", "a final-ball catch still pends its choice")
  Assert.isFalse(finalSession:canHunt(), "hunting stops while the final choice pends")
  Assert.throws(function()
    return finalSession:admitBattle()
  end, "admission refuses while the final choice pends")
  local resolved = finalSession:resolveCandidate(applied.choiceId, "keep_new")
  Assert.equal(resolved.kind, "ended", "resolving the final-ball catch ends the contest")
  Assert.equal(resolved.reason, "final_ball_caught", "the final-ball catch keeps its terminal reason")
  Assert.deepEqual(finalSession:heldMon(), caught, "the final-ball catch stays held for judging")
end

-- Corrupt facts refuse loudly instead of settling plausibly: a held
-- catch outside the contest set faults at judging, advancing an
-- already-ended session stays ended under its preserved reason, an
-- unknown battle result spends nothing, and a fled battle continues
-- the hunt. Invalid compiled records refuse at construction.
function T.corrupt_facts_refuse_instead_of_settling_plausibly()
  local service, factory = makeService()
  local session = newSession(service, queueStream(contestDraws()))
  local begun = session:begin(service:partyRevision(), service:boxRevision())
  local lead = service:partyMon(0)
  local outsider = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE", level = 7 }))
  local applied = session:applyBattleReceipt(receiptFor(service, begun.sessionId, "corrupt-1", outsider, lead, 19))
  session:resolveCandidate(applied.choiceId, "keep_new")
  Assert.throws(function()
    return session:judge()
  end, "a held catch outside the contest set faults at judging instead of scoring zero")

  local lossService = makeService()
  local lossSession = newSession(lossService, queueStream(contestDraws()))
  local lossBegun = lossSession:begin(lossService:partyRevision(), lossService:boxRevision())
  local lost = lossSession:applyBattleReceipt(
    receiptFor(lossService, lossBegun.sessionId, "corrupt-loss", nil, lossService:partyMon(0), 19, "loss")
  )
  Assert.equal(lost.kind, "ended")
  local advanced = lossSession:advanceMinutes(1)
  Assert.equal(advanced.kind, "ended", "advancing an ended session stays ended")
  Assert.equal(advanced.reason, "loss", "the earlier terminal reason is preserved")

  local fledService, _ = makeService()
  local fledSession = newSession(fledService, queueStream(contestDraws()))
  local fledBegun = fledSession:begin(fledService:partyRevision(), fledService:boxRevision())
  Assert.throws(function()
    return fledSession:applyBattleReceipt(
      receiptFor(fledService, fledBegun.sessionId, "corrupt-result", nil, fledService:partyMon(0), 19, "banana")
    )
  end, "an unknown battle result is refused")
  Assert.equal(fledSession:sportBalls(), 20, "the refused result spends no ball")
  local fled = fledSession:applyBattleReceipt(
    receiptFor(fledService, fledBegun.sessionId, "corrupt-result", nil, fledService:partyMon(0), 19, "fled")
  )
  Assert.equal(fled.kind, "continue", "a fled battle continues the hunt like the native restore")
  Assert.equal(fledSession:sportBalls(), 19)

  local badOpponents = opponentData()
  badOpponents.opponents[0][1].score = 1
  badOpponents.opponents[0][1].randmod = 10
  Assert.throws(function()
    return BugContest.new({
      mons = service,
      encounterData = encounterData(),
      opponentData = badOpponents,
      stream = queueStream(contestDraws()),
      weekday = 2,
      nationalDex = false,
    })
  end, "an opponent score below its draw modulus refuses at construction")

  local badSets = encounterData()
  badSets.sets[0][1].lvlmax = 0
  Assert.throws(function()
    return BugContest.new({
      mons = service,
      encounterData = badSets,
      opponentData = opponentData(),
      stream = queueStream(contestDraws()),
      weekday = 2,
      nationalDex = false,
    })
  end, "a zero maximum level refuses at construction")
end

return { tests = T }
