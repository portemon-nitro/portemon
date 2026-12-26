-- Live scoring reads effective battle facts: suppression-aware abilities
-- and holdings shape damage, Recycle projects the consumed string
-- through the item catalog, and Last Resort counts distinct activation
-- moves. Source: battle_util.c CalcMoveDamage ability/item reads and
-- BattleContext_UpdateLastResortMoves.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")
local F = require("libs.battle.tests.trainer_acceptance_fixture")

local T = {}

-- Gastro Acid on the scorer removes Guts: unsuppressed, Guts boosts the
-- burned physical ride past the special rival; suppressed, Burn halves
-- it below the rival and the answer flips. Both runs share one seed.
-- Hand evaluation: outgoing CHIKORITA L20 (atk 14, spa 14, factor 6)
-- vs PICHU L20 (def 11, spdef 19). Tackle: floor(14*35*6/11) = 267;
-- floor(267/50) = 5; +2 = 7; no STAB; neutral 7. Unsuppressed Guts:
-- staged 21; floor(21*35*6/11) = 400; floor(400/50) = 8; +2 = 10.
-- Water Gun: floor(14*40*6/19) = 176; floor(176/50) = 3; +2 = 5;
-- no STAB; neutral 5. Suppressed: staged floor(14/2) = 7;
-- floor(7*35*6/11) = 133; floor(133/50) = 2; +2 = 4 < 5.
function T.gastro_acid_removes_guts_from_scoring()
  local contracts = SessionFixture.sessionContracts()
  local function sessionWith(suppress)
    local holder = F.testMon(11, 23, "CHIKORITA", 20, {
      ability = "GUTS",
      moves = { "TACKLE", "WATER_GUN" },
      burn = true,
    })
    local foe = F.testMon(41, 41, "PICHU", 20, { ability = "STATIC", moves = { "TACKLE" } })
    local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
    local scenario = F.trainerScenario(pack, { holder }, { foe }, { "TACKLE", "WATER_GUN" }, {
      passes = { "ai_pass_0", "ai_pass_1" },
    })
    local session = F.waitingSession(contracts, scenario)
    if suppress then
      local live = session:_live()
      local BattleContext = require("libs.battle.src.BattleContext")
      local entry = BattleContext.wrap(live):entryOf(11)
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
        { kind = "active", combatant = 11, activation = entry.activation },
        { kind = "move", key = "GASTRO_ACID" },
        { version = 1 }
      )
    end
    return session
  end
  local plain = sessionWith(false)
  local plainReply = plain:answerTrainer(F.openRequest(plain, "trainer:1"))
  Assert.equal(plainReply.choices[1].payload.moveSlot, 0, "Guts outscores the special rival")
  plain:dispose()
  local suppressed = sessionWith(true)
  local suppressedReply = suppressed:answerTrainer(F.openRequest(suppressed, "trainer:1"))
  Assert.equal(suppressedReply.choices[1].payload.moveSlot, 1, "suppressed Guts falls below the rival")
  suppressed:dispose()
end

-- Recycle projects the consumed string through the catalog: after a real
-- berry consumption the ledger names the item, leaving clears it, and
-- snapshots preserve it.
function T.recycle_memory_tracks_consumption_and_entry()
  local contracts = SessionFixture.sessionContracts()
  local holder = F.testMon(11, 23, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  holder.mon.condition.currentHp = 30
  holder.mon.heldItem = "SITRUS_BERRY"
  local foe = F.testMon(41, 41, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(pack, { holder }, { foe }, { "TACKLE" }, {
    passes = {},
    itemFacts = {
      SITRUS_BERRY = {
        pocket = "berries",
        partyUse = {
          kind = "medicine",
          cures = { sleep = false, poison = false, burn = false, freeze = false, paralysis = false },
          restore = { kind = "quarter" },
          revive = "none",
          mood = 0,
        },
      },
    },
  })
  local session = F.waitingSession(contracts, scenario)
  local live = session:_live()
  Assert.isNil(live.recycleItems[holder.id], "nothing is recycled before activation")
  local request = F.openRequest(session, "trainer:1")
  local actor = request.actors[1]
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(request, {
      { actor = actor, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 1 } } },
    })),
    "the trainer strike submits"
  )
  local foeReq = F.openRequest(session, "player")
  local foeActor = foeReq.actors[1]
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(foeReq, {
      { actor = foeActor, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 2 } } },
    })),
    "the foe strike submits"
  )
  session:advance(512)
  live = session:_live()
  Assert.equal(live.combatants[holder.id].mon.heldItem, "NONE", "the residual consumes the berry")
  Assert.equal(live.recycleItems[holder.id], "SITRUS_BERRY", "consumption records the string for Recycle")
  local captured = session:capture()
  local Executor = F.sessionOwner()
  local revived = Executor.restore(captured, F.trainerContent())
  Assert.equal(revived:_live().recycleItems[holder.id], "SITRUS_BERRY", "restore preserves the Recycle ledger")
  revived:dispose()
  session:dispose()
end

-- Last Resort counts distinct activation moves: after three distinct
-- strikes the 130-power finisher answers, while a fresh entry with an
-- empty ledger cannot pick it. Source: battle_util.c
-- BattleContext_UpdateLastResortMoves and BtlCmd_TryLastResort.
function T.last_resort_counts_distinct_moves_per_entry()
  local contracts = SessionFixture.sessionContracts()
  local holder = F.testMon(11, 23, "EEVEE", 20, {
    ability = "RUN_AWAY",
    moves = { "TACKLE", "QUICK_ATTACK", "GROWL", "LAST_RESORT" },
  })
  local reserve = F.testMon(12, 24, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local foe = F.testMon(41, 41, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "GROWL" } })
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(
    pack,
    { holder, reserve },
    { foe },
    { "TACKLE", "QUICK_ATTACK", "GROWL", "LAST_RESORT" },
    {
      passes = { "ai_pass_0", "ai_pass_2" },
    }
  )
  local session = F.waitingSession(contracts, scenario)
  local function submitBoth(trainerSlot)
    local trainerReq = F.openRequest(session, "trainer:1")
    local actor = trainerReq.actors[1]
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(trainerReq, {
        {
          actor = actor,
          kind = "attack",
          payload = { moveSlot = trainerSlot, target = { kind = "position", position = 1 } },
        },
      })),
      "the trainer strike submits"
    )
    local foeReq = F.openRequest(session, "player")
    local foeActor = foeReq.actors[1]
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(foeReq, {
        { actor = foeActor, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 2 } } },
      })),
      "the foe growls"
    )
    session:advance(512)
  end
  submitBoth(0)
  submitBoth(1)
  submitBoth(2)
  local live = session:_live()
  local token = live.combatants[11].active.activation
  local ledger = live.usedMoves[token]
  Assert.isTrue(type(ledger) == "table" and #ledger == 3, "three distinct strikes accumulate")
  local fourth = F.openRequest(session, "trainer:1")
  local reply = session:answerTrainer(fourth)
  Assert.equal(reply.choices[1].payload.moveSlot, 3, "the finisher answers once learned")
  -- A fresh entry resets the count: after leaving and returning, the
  -- ledger is empty and Last Resort is no longer picked.
  -- Only the trainer switches in this test; the foe growls on.
  local function submitSwitch(combatant, replacement)
    local batch = F.openRequest(session, "trainer:1")
    local actor = nil
    for _, entry in ipairs(batch.actors) do
      if entry.combatant == combatant then
        actor = entry
      end
    end
    Assert.notNil(actor, "the switcher addresses its batch")
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(batch, {
        { actor = actor, kind = "switch", payload = { replacement = replacement } },
      })),
      "the exchange submits"
    )
    local other = F.openRequest(session, "player")
    local otherActor = other.actors[1]
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(other, {
        {
          actor = otherActor,
          kind = "attack",
          payload = { moveSlot = 0, target = { kind = "position", position = 2 } },
        },
      })),
      "the other side replies"
    )
    session:advance(512)
  end
  submitSwitch(11, 12)
  submitSwitch(12, 11)
  live = session:_live()
  local fresh = live.combatants[11].active.activation
  Assert.isTrue(fresh ~= token, "the return carries a fresh activation")
  Assert.isTrue(live.usedMoves[fresh] == nil or #live.usedMoves[fresh] == 0, "the fresh entry starts unstaged")
  local sixth = F.openRequest(session, "trainer:1")
  local again = session:answerTrainer(sixth)
  Assert.isTrue(again.choices[1].payload.moveSlot ~= 3, "the reset entry cannot pick the finisher")
  session:dispose()
end

return { tests = T }
