-- Voluntary switching runs live effectiveness, not chart multiplication:
-- a Scrappy-less Normal ride stays neutral (not immune) into Ghost, a
-- suppressed trapper never holds, and neutral replies exclude live
-- immunities. Source: trainer_ai.c AI_HasSuperEffectiveMove and the
-- CalcTypeEffectivenessFlags reserve scans; battle_util.c StruggleCheck.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")
local F = require("libs.battle.tests.trainer_acceptance_fixture")

local T = {}

---@param hold table<string, unknown> holder combatant seed
---@param reserve table<string, unknown> reserve combatant seed
---@param foe table<string, unknown> foe combatant seed
---@return table live native session waiting on its opening decisions
local function switchScenario(hold, reserve, foe)
  local contracts = SessionFixture.sessionContracts()
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(
    pack,
    { hold, reserve },
    { foe },
    { "TACKLE", "QUICK_ATTACK", "WATER_GUN", "GROWL", "TAIL_WHIP" },
    {
      passes = { "ai_pass_0", "ai_pass_1" },
    }
  )
  return F.waitingSession(contracts, scenario)
end

-- Scrappy turns chart-immunity into neutrality: a Scrappy holder with two
-- damaging Normal rides into Ghost never opens the ineffective branch,
-- so no ineffective-branch draws fire and the holder attacks. Without
-- the live gate the chart-only path would open the branch and spend the
-- neutral coin.
function T.scrappy_neutral_is_not_ineffective()
  local holder = F.testMon(11, 23, "EEVEE", 20, {
    ability = "SCRAPPY",
    moves = { "TACKLE", "QUICK_ATTACK", "GROWL", "TAIL_WHIP" },
  })
  local reserve = F.testMon(12, 24, "TOTODILE", 20, { ability = "TORRENT", moves = { "WATER_GUN" } })
  local foe = F.testMon(41, 41, "SHEDINJA", 5, { ability = "WONDER_GUARD", moves = { "TACKLE" } })
  local session = switchScenario(holder, reserve, foe)
  local request = F.openRequest(session, "trainer:1")
  local reply = session:answerTrainer(request)
  -- The holder attacks instead of exchanging: Scrappy makes Normal
  -- neutral into Ghost, so neither the wonder-guard nor the ineffective
  -- branch can open.
  Assert.equal(reply.choices[1].kind, "attack", "the Scrappy holder attacks into Ghost")
  local draws = 0
  for _, entry in ipairs(session:_live().rng._trace) do
    if entry.label == "switch_ineffective_roll" then
      draws = draws + 1
    end
  end
  Assert.equal(draws, 0, "the chart-only path would have spent the neutral coin")
  session:dispose()
end



-- A suppressed trapper never holds: with Shadow Tag live the holder
-- cannot leave, while Gastro Acid on the trapper releases the exchange
-- and the ineffective branch spends its coin. The valid nil from the
-- effective read never revives through the roster ability.
function T.suppressed_trapper_releases_the_exchange()
  local holder = F.testMon(11, 23, "EEVEE", 20, {
    ability = "RUN_AWAY",
    moves = { "TACKLE", "QUICK_ATTACK", "GROWL", "TAIL_WHIP" },
  })
  local reserve = F.testMon(12, 24, "TOTODILE", 20, { ability = "TORRENT", moves = { "WATER_GUN" } })
  local foe = F.testMon(41, 41, "SHEDINJA", 5, { ability = "SHADOW_TAG", moves = { "TACKLE" } })
  local contracts = SessionFixture.sessionContracts()
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(
    pack,
    { holder, reserve },
    { foe },
    { "TACKLE", "QUICK_ATTACK", "WATER_GUN", "GROWL", "TAIL_WHIP" },
    {
      passes = { "ai_pass_0", "ai_pass_1" },
    }
  )
  local session = F.waitingSession(contracts, scenario)
  local live = session:_live()
  local request = F.openRequest(session, "trainer:1")
  local reply = session:answerTrainer(request)
  Assert.equal(reply.choices[1].kind, "attack", "the live trapper holds the field")
  local held = 0
  for _, entry in ipairs(live.rng._trace) do
    if entry.label == "switch_ineffective_roll" then
      held = held + 1
    end
  end
  Assert.equal(held, 0, "the held holder never reaches the ineffective coin")
  -- Suppress the trapper: Gastro Acid nils the effective ability without
  -- touching the roster record, so the exchange proceeds.
  local BattleContext = require("libs.battle.src.BattleContext")
  local foeEntry = BattleContext.wrap(live):entryOf(foe.id)
  BattleContext.wrap(live):addBattleEffect(
    {
      key = "GASTRO_ACID",
      stateVersion = 1,
      validateState = function(candidate)
        assert(type(candidate) == "table" and candidate.version == 1, "Gastro Acid marker carries its version")
        return { version = 1 }
      end,
      timings = { { timing = "leave", handler = "GASTRO_ACID", orderClass = "affliction" } },
      lifecycle = { stacking = "replace", transfer = "clear", persistent = false },
    },
    { kind = "active", combatant = foe.id, activation = foeEntry.activation },
    { kind = "move", key = "GASTRO_ACID" },
    { version = 1 }
  )
  local request2 = F.openRequest(session, "trainer:1")
  local reply2 = session:answerTrainer(request2)
  Assert.equal(reply2.choices[1].kind, "switch", "the released holder exchanges")
  local released = 0
  for _, entry in ipairs(live.rng._trace) do
    if entry.label == "switch_ineffective_roll" then
      released = released + 1
    end
  end
  Assert.isTrue(released > 0, "the suppressed trapper lets the branch spend its coin")
  session:dispose()
end

-- A live-immune move is never a neutral reply: with Normalize turning
-- the reserve's Water ride Normal into Ghost, the neutral scan skips it
-- and the holder attacks without spending the neutral coin. The
-- chart-only path would have spent the coin and possibly exchanged.
function T.live_immune_moves_leave_the_neutral_scan()
  local holder = F.testMon(11, 23, "EEVEE", 20, {
    ability = "RUN_AWAY",
    moves = { "TACKLE", "QUICK_ATTACK", "GROWL", "TAIL_WHIP" },
  })
  local reserve = F.testMon(12, 24, "TOTODILE", 20, { ability = "NORMALIZE", moves = { "WATER_GUN" } })
  local foe = F.testMon(41, 41, "SHEDINJA", 5, { ability = "WONDER_GUARD", moves = { "TACKLE" } })
  local contracts = SessionFixture.sessionContracts()
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(
    pack,
    { holder, reserve },
    { foe },
    { "TACKLE", "QUICK_ATTACK", "WATER_GUN", "GROWL", "TAIL_WHIP" },
    {
      passes = { "ai_pass_0", "ai_pass_1" },
    }
  )
  local session = F.waitingSession(contracts, scenario)
  local request = F.openRequest(session, "trainer:1")
  local reply = session:answerTrainer(request)
  Assert.equal(reply.choices[1].kind, "attack", "no live reply leaves the holder attacking")
  local live = session:_live()
  local draws = 0
  for _, entry in ipairs(live.rng._trace) do
    if entry.label == "switch_ineffective_roll" then
      draws = draws + 1
    end
  end
  Assert.equal(draws, 0, "the immune neutral candidate spends no coin")
  session:dispose()
end

-- Normalize turns a super-effective attack neutral on the holder
-- side: a Normalized Water ride into Grass never opens the selective
-- hold, so no stay-roll draw fires and the holder attacks. The
-- chart-only path would have spent the stay draw on the alleged
-- super-effective coverage.
function T.normalize_turns_holder_coverage_neutral()
  local holder = F.testMon(11, 23, "TOTODILE", 20, {
    ability = "NORMALIZE",
    moves = { "WATER_GUN", "TACKLE", "GROWL", "TAIL_WHIP" },
  })
  local reserve = F.testMon(12, 24, "TOTODILE", 20, { ability = "TORRENT", moves = { "TACKLE" } })
  local foe = F.testMon(41, 41, "CHIKORITA", 20, { ability = "OVERGROW", moves = { "TACKLE" } })
  local contracts = SessionFixture.sessionContracts()
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(
    pack,
    { holder, reserve },
    { foe },
    { "WATER_GUN", "TACKLE", "GROWL", "TAIL_WHIP" },
    {
      passes = { "ai_pass_0", "ai_pass_1" },
    }
  )
  local session = F.waitingSession(contracts, scenario)
  local request = F.openRequest(session, "trainer:1")
  local reply = session:answerTrainer(request)
  Assert.equal(reply.choices[1].kind, "attack", "the Normalized holder attacks instead of holding")
  local draws = 0
  for _, entry in ipairs(session:_live().rng._trace) do
    if entry.label == "switch_stay_roll" then
      draws = draws + 1
    end
  end
  Assert.equal(draws, 0, "neutralized coverage spends no stay draw")
  session:dispose()
end

-- A trainer that pivots mid-turn answers its switch-intent prompt with
-- an offered reserve: the pivot constrains the live combatant to its
-- switch fragments, so the ordinary attack scoring never answers.
function T.trainer_pivot_answers_its_switch_intent_with_a_reserve()
  local holder = F.testMon(11, 23, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "U_TURN" } })
  local reserve = F.testMon(12, 24, "TOTODILE", 20, { ability = "TORRENT", moves = { "WATER_GUN" } })
  local foe = F.testMon(41, 41, "CHIKORITA", 40, { ability = "OVERGROW", moves = { "GROWL" } })
  local contracts = SessionFixture.sessionContracts()
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(
    pack,
    { holder, reserve },
    { foe },
    { "U_TURN", "WATER_GUN", "GROWL" },
    {
      passes = { "ai_pass_0", "ai_pass_1" },
    }
  )
  local session = F.waitingSession(contracts, scenario)
  local opening = F.openRequest(session, "player")
  local playerChoices = {}
  for _, actor in ipairs(opening.actors) do
    playerChoices[#playerChoices + 1] = SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2))
  end
  local ok, err = session:submit(SessionFixture.replyFor(opening, playerChoices))
  Assert.isTrue(ok, "the player opening is accepted")
  Assert.isNil(err, "the accepted opening has no input error")
  local trainerOpening = F.openRequest(session, "trainer:1")
  local trainerReply = session:answerTrainer(trainerOpening)
  local okTrainer, errTrainer = session:submit(trainerReply)
  Assert.isTrue(okTrainer, "the trainer opening is accepted")
  Assert.isNil(errTrainer, "the accepted trainer opening has no input error")
  local frame = SessionFixture.driveUntilSettled(session)
  Assert.equal(frame.status, "waiting", "the trainer pivot pauses for its switch intent")
  local pivot = nil
  for _, request in ipairs(frame.request.requests) do
    if request.controller == "trainer:1" then
      pivot = request
    end
  end
  Assert.notNil(pivot, "the trainer pivot pauses for its switch intent")
  local reply = session:answerTrainer(pivot)
  Assert.equal(reply.choices[1].kind, "switch", "the pivot answers with a replacement")
  local okPivot, errPivot = session:submit(reply)
  Assert.isTrue(okPivot, "the pivot replacement is accepted")
  Assert.isNil(errPivot, "the accepted pivot replacement has no input error")
  session:dispose()
end

return { tests = T }
