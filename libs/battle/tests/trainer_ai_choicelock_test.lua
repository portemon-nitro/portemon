-- Activation-scoped Choice locks: the independently stored moveNoChoice is
-- set only under the native update gates, survives snapshot restore,
-- clears on switch-out and item loss, and refuses other moves at action
-- admission while the AI mask agrees. Source:
-- battle_controller_player.c UpdateMoveHistory/UpdateTargetMoveHistory,
-- battle_util.c StruggleCheck.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")
local F = require("libs.battle.tests.trainer_acceptance_fixture")

local T = {}

local CHOICE_BAND_FACTS = {
  heldBehavior = { key = "held", params = { nativeId = 999, holdEffect = 55, modifier = 0 } },
}

---@param moves string[] move keys for the holder
---@param heldItem string? held item key
---@param ability string? battle ability key
---@return table holder combatant seed
local function holderWith(moves, heldItem, ability)
  local seed = F.testMon(11, 23, "EEVEE", 20, { ability = ability or "RUN_AWAY", moves = moves })
  if heldItem ~= nil then
    seed.mon.heldItem = heldItem
  end
  return seed
end

---@param contracts table session owners under test driving
---@param holder table holder combatant seed
---@param reserve table? benched reserve seed
---@return table live native session waiting on its opening decisions
local function choiceScenario(contracts, holder, reserve)
  -- The L20 foe survives several turns of L20-holder strikes so lock
  -- lifecycle tests can play multiple turns without ending the battle.
  local foe = F.testMon(41, 41, "TOTODILE", 20, { ability = "TORRENT", moves = { "TACKLE" } })
  local trainerMons = { holder }
  if reserve ~= nil then
    trainerMons[#trainerMons + 1] = reserve
  end
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(
    pack,
    trainerMons,
    { foe },
    { "TACKLE", "GROWL", "TAIL_WHIP", "SAND_ATTACK", "U_TURN", "SLEEP_TALK" },
    {
      passes = {},
      itemFacts = { CHOICE_BAND = CHOICE_BAND_FACTS },
    }
  )
  return F.waitingSession(contracts, scenario)
end

---@param session table live native session under inspection
---@param controller string controller owning the request
---@return table the open request for the controller
local function openFor(session, controller)
  return F.openRequest(session, controller)
end

---@param request table open decision request under inspection
---@param combatant integer actor combatant identity
---@return table? the actor entry for the combatant
local function actorFor(request, combatant)
  for _, actor in ipairs(request.actors) do
    if actor.combatant == combatant then
      return actor
    end
  end
  return nil
end

---@param session table live native session under inspection
---@param request table open decision request under choice
---@param combatant integer actor combatant identity
---@param moveSlot integer zero-based move slot under submission
---@return table attack choice payload
local function attackAt(session, request, combatant, moveSlot)
  local actor = actorFor(request, combatant)
  Assert.notNil(actor, "the actor addresses the locked holder")
  return {
    actor = { combatant = actor.combatant, activation = actor.activation },
    kind = "attack",
    payload = {
      moveSlot = moveSlot,
      target = { kind = "position", position = 1 },
    },
  }
end

-- A Choice holder executing its own selected move locks to it: after one
-- served Tackle, the next decision enables only the locked slot for both
-- the interface mask and the AI answer.
function T.choice_execution_locks_the_selected_move()
  local contracts = SessionFixture.sessionContracts()
  local holder = holderWith({ "TACKLE", "GROWL", "TAIL_WHIP", "SAND_ATTACK" }, "CHOICE_BAND")
  local session = choiceScenario(contracts, holder, nil)
  local first = openFor(session, "trainer:1")
  local tackle = attackAt(session, first, 11, 0)
  local foeReq = openFor(session, "player")
  local foeActor = foeReq.actors[1]
  local ok, err = session:submit(SessionFixture.replyFor(first, { tackle }))
  Assert.isTrue(ok, "the opening Tackle submits: " .. tostring(err))
  local okFoe, foeErr = session:submit(
    SessionFixture.replyFor(
      foeReq,
      {
        { actor = foeActor, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 2 } } },
      }
    )
  )
  Assert.isTrue(okFoe, "the foe reply submits: " .. tostring(foeErr))
  session:advance(512)
  local live = session:_live()
  Assert.equal(live.choiceLocks[live.combatants[11].active.activation], "TACKLE", "execution stores the lock")
  local second = openFor(session, "trainer:1")
  -- The interface mask rides the decision options, not the answer.
  local enabled = {}
  do
    local options = session:decisionOptions(second.requestId)
    for _, entry in ipairs(options.actors) do
      if entry.combatant == 11 then
        for _, option in ipairs(entry.choices) do
          if option.role == "move" and option.enabled == true then
            enabled[#enabled + 1] = option.choice.payload.moveSlot
          end
        end
      end
    end
  end
  Assert.deepEqual(enabled, { 0 }, "only the locked slot stays enabled")
  session:dispose()
end

-- A snapshot taken while locked restores locked: answering from the
-- restored capture keeps the holder on its move with identical RNG.
function T.choice_lock_survives_snapshot_restore()
  local contracts = SessionFixture.sessionContracts()
  local Executor = F.sessionOwner()
  local holder = holderWith({ "TACKLE", "GROWL", "TAIL_WHIP", "SAND_ATTACK" }, "CHOICE_BAND")
  local session = choiceScenario(contracts, holder, nil)
  local first = openFor(session, "trainer:1")
  local ok, err = session:submit(SessionFixture.replyFor(first, { attackAt(session, first, 11, 0) }))
  Assert.isTrue(ok, "the opening Tackle submits: " .. tostring(err))
  local foeReq = openFor(session, "player")
  local foeActor = foeReq.actors[1]
  local okFoe = session:submit(
    SessionFixture.replyFor(
      foeReq,
      {
        { actor = foeActor, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 2 } } },
      }
    )
  )
  Assert.isTrue(okFoe, "the foe reply submits")
  session:advance(512)
  local captured = session:capture()
  local second = openFor(session, "trainer:1")
  local before = session:answerTrainer(second)
  session:dispose()
  local revived = Executor.restore(captured, F.trainerContent())
  local reopened = F.openRequest(revived, "trainer:1")
  local after = revived:answerTrainer(reopened)
  Assert.deepEqual(after, before, "the restored session answers identically while locked")
  revived:dispose()
end

-- Switching out and back in frees the holder: a new entry owns a fresh
-- activation with no lock, so every usable slot re-enables.
function T.choice_lock_clears_on_switch_out_and_in()
  local contracts = SessionFixture.sessionContracts()
  local holder = holderWith({ "TACKLE", "GROWL", "TAIL_WHIP", "SAND_ATTACK" }, "CHOICE_BAND")
  local reserve = F.testMon(12, 24, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local session = choiceScenario(contracts, holder, reserve)
  local first = openFor(session, "trainer:1")
  Assert.isTrue(session:submit(SessionFixture.replyFor(first, { attackAt(session, first, 11, 0) })), "Tackle submits")
  local foeReq = openFor(session, "player")
  local foeActor = foeReq.actors[1]
  session:submit(
    SessionFixture.replyFor(
      foeReq,
      {
        { actor = foeActor, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 2 } } },
      }
    )
  )
  session:advance(512)
  -- Switch to the reserve.
  local switchBatch = openFor(session, "trainer:1")
  local actor = actorFor(switchBatch, 11)
  Assert.notNil(actor, "the holder addresses the switch batch")
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(switchBatch, {
      {
        actor = { combatant = actor.combatant, activation = actor.activation },
        kind = "switch",
        payload = { replacement = 12 },
      },
    })),
    "the exchange submits"
  )
  local foeSwitch = openFor(session, "player")
  local foeSwitchActor = foeSwitch.actors[1]
  session:submit(SessionFixture.replyFor(foeSwitch, {
    {
      actor = foeSwitchActor,
      kind = "attack",
      payload = { moveSlot = 0, target = { kind = "position", position = 2 } },
    },
  }))
  session:advance(512)
  -- Switch back to the holder.
  local backBatch = openFor(session, "trainer:1")
  local backActor = actorFor(backBatch, 12)
  Assert.notNil(backActor, "the reserve addresses the return batch")
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(backBatch, {
      {
        actor = { combatant = backActor.combatant, activation = backActor.activation },
        kind = "switch",
        payload = { replacement = 11 },
      },
    })),
    "the return submits"
  )
  local foeBack = openFor(session, "player")
  local foeBackActor = foeBack.actors[1]
  session:submit(SessionFixture.replyFor(foeBack, {
    {
      actor = foeBackActor,
      kind = "attack",
      payload = { moveSlot = 0, target = { kind = "position", position = 2 } },
    },
  }))
  session:advance(512)
  local again = openFor(session, "trainer:1")
  local enabled = {}
  do
    local options = session:decisionOptions(again.requestId)
    for _, entry in ipairs(options.actors) do
      if entry.combatant == 11 then
        for _, option in ipairs(entry.choices) do
          if option.role == "move" and option.enabled == true then
            enabled[#enabled + 1] = option.choice.payload.moveSlot
          end
        end
      end
    end
  end
  table.sort(enabled)
  Assert.deepEqual(enabled, { 0, 1, 2, 3 }, "the re-entered holder chooses freely")
  session:dispose()
end

-- Action admission refuses any other move while locked, naming the
-- Choice gate instead of spending the turn.
function T.choice_lock_admission_refuses_other_moves()
  local contracts = SessionFixture.sessionContracts()
  local holder = holderWith({ "TACKLE", "GROWL", "TAIL_WHIP", "SAND_ATTACK" }, "CHOICE_BAND")
  local session = choiceScenario(contracts, holder, nil)
  local first = openFor(session, "trainer:1")
  Assert.isTrue(session:submit(SessionFixture.replyFor(first, { attackAt(session, first, 11, 0) })), "Tackle submits")
  local foeReq = openFor(session, "player")
  local foeActor = foeReq.actors[1]
  session:submit(
    SessionFixture.replyFor(
      foeReq,
      {
        { actor = foeActor, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 2 } } },
      }
    )
  )
  session:advance(512)
  local second = openFor(session, "trainer:1")
  local ok, err = session:submit(SessionFixture.replyFor(second, { attackAt(session, second, 11, 1) }))
  Assert.isFalse(ok, "a different locked move refuses")
  Assert.isTrue(string.find(tostring(err), "choice", 1, true) ~= nil, "the refusal names Choice: " .. tostring(err))
  session:dispose()
end

-- Losing the Choice item unlocks the holder: with no effective Choice
-- holding, the next decision enables every usable slot.
function T.choice_lock_clears_when_the_item_is_lost()
  local contracts = SessionFixture.sessionContracts()
  local holder = holderWith({ "TACKLE", "GROWL", "TAIL_WHIP", "SAND_ATTACK" }, "CHOICE_BAND")
  local session = choiceScenario(contracts, holder, nil)
  local first = openFor(session, "trainer:1")
  Assert.isTrue(session:submit(SessionFixture.replyFor(first, { attackAt(session, first, 11, 0) })), "Tackle submits")
  local foeReq = openFor(session, "player")
  local foeActor = foeReq.actors[1]
  session:submit(
    SessionFixture.replyFor(
      foeReq,
      {
        { actor = foeActor, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 2 } } },
      }
    )
  )
  session:advance(512)
  -- The holder loses its item (Knock Off equivalent): the stored lock no
  -- longer binds once the effective holding leaves Choice.
  session:_live().combatants[11].mon.heldItem = "NONE"
  local second = openFor(session, "trainer:1")
  -- The interface mask rides the decision options, not the answer.
  local enabled = {}
  do
    local options = session:decisionOptions(second.requestId)
    for _, entry in ipairs(options.actors) do
      if entry.combatant == 11 then
        for _, option in ipairs(entry.choices) do
          if option.role == "move" and option.enabled == true then
            enabled[#enabled + 1] = option.choice.payload.moveSlot
          end
        end
      end
    end
  end
  table.sort(enabled)
  Assert.deepEqual(enabled, { 0, 1, 2, 3 }, "item loss frees every usable slot")
  session:dispose()
end

-- Struggle never relocks: with every slot spent, the exhausted holder
-- struggles while the stored lock is retained, not replaced.
function T.struggle_never_relocks_the_choice()
  local contracts = SessionFixture.sessionContracts()
  local holder = holderWith({ "TACKLE", "GROWL", "TAIL_WHIP", "SAND_ATTACK" }, "CHOICE_BAND")
  local session = choiceScenario(contracts, holder, nil)
  local first = openFor(session, "trainer:1")
  Assert.isTrue(session:submit(SessionFixture.replyFor(first, { attackAt(session, first, 11, 0) })), "Tackle submits")
  local foeReq = openFor(session, "player")
  local foeActor = foeReq.actors[1]
  session:submit(
    SessionFixture.replyFor(
      foeReq,
      {
        { actor = foeActor, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 2 } } },
      }
    )
  )
  session:advance(512)
  -- Spend every slot: the holder can only struggle next.
  local live = session:_live()
  for _, entry in ipairs(live.combatants[11].mon.moves) do
    entry.pp = 0
  end
  local second = openFor(session, "trainer:1")
  local actor = actorFor(second, 11)
  Assert.notNil(actor, "the holder addresses the struggle batch")
  local ok, err = session:submit(SessionFixture.replyFor(second, {
    {
      actor = { combatant = actor.combatant, activation = actor.activation },
      kind = "attack",
      payload = { moveSlot = 0, target = { kind = "position", position = 1 } },
    },
  }))
  Assert.isTrue(ok, "Struggle submits while locked: " .. tostring(err))
  session:advance(512)
  live = session:_live()
  local token = live.combatants[11].active.activation
  Assert.equal(live.choiceLocks[token], "TACKLE", "Struggle retains the stored lock")
  session:dispose()
end

-- A successful pivot never relocks: U-turn damage with a living reserve
-- stages a switch, and the pivot activation carries no lock.
function T.successful_pivot_never_relocks_the_choice()
  local contracts = SessionFixture.sessionContracts()
  local holder = holderWith({ "U_TURN", "TACKLE", "GROWL", "TAIL_WHIP" }, "CHOICE_BAND")
  local reserve = F.testMon(12, 24, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local session = choiceScenario(contracts, holder, reserve)
  local first = openFor(session, "trainer:1")
  Assert.isTrue(session:submit(SessionFixture.replyFor(first, { attackAt(session, first, 11, 0) })), "U-turn submits")
  local foeReq = openFor(session, "player")
  local foeActor = foeReq.actors[1]
  session:submit(
    SessionFixture.replyFor(
      foeReq,
      {
        { actor = foeActor, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 2 } } },
      }
    )
  )
  session:advance(512)
  -- The pivot stages a replacement batch for the trainer.
  local pending = session:_live().pending
  Assert.notNil(pending, "the hit stages follow-up work")
  local batch = F.openRequest(session, "trainer:1")
  local pivotActor = nil
  for _, actor in ipairs(batch.actors) do
    if actor.combatant == 11 then
      pivotActor = actor
    end
  end
  Assert.notNil(pivotActor, "the pivot user answers the switch intent")
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(batch, {
      {
        actor = { combatant = pivotActor.combatant, activation = pivotActor.activation },
        kind = "switch",
        payload = { replacement = 12 },
      },
    })),
    "the pivot replacement submits"
  )
  session:advance(512)
  local live = session:_live()
  Assert.isNil(live.choiceLocks[pivotActor.activation], "the pivot activation carries no lock")
  local again = openFor(session, "trainer:1")
  local enabled = {}
  do
    local options = session:decisionOptions(again.requestId)
    for _, entry in ipairs(options.actors) do
      if entry.combatant == 12 then
        for _, option in ipairs(entry.choices) do
          if option.role == "move" and option.enabled == true then
            enabled[#enabled + 1] = option.choice.payload.moveSlot
          end
        end
      end
    end
  end
  Assert.deepEqual(enabled, { 0 }, "the newcomer answers with its own usable slot")
  session:dispose()
end

-- A called move still locks the selected move: the sleeping holder
-- selects Sleep Talk, the called strike executes another move, and
-- the lock stores the selected Sleep Talk like every other selection.
function T.choice_lock_stores_the_selected_called_move()
  local contracts = SessionFixture.sessionContracts()
  local holder = holderWith({ "SLEEP_TALK", "TACKLE", "GROWL" }, "CHOICE_BAND")
  local holderMon = holder.mon --[[@as table<string, unknown>]]
  local holderCondition = holderMon.condition --[[@as table<string, unknown>]]
  holderCondition.effects = { { key = "sleep", version = 1, state = { turns = 3 } } }
  local foe = F.testMon(41, 41, "TOTODILE", 20, { ability = "TORRENT", moves = { "TACKLE" } })
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(
    pack,
    { holder },
    { foe },
    { "TACKLE", "GROWL", "SLEEP_TALK" },
    { passes = {}, itemFacts = { CHOICE_BAND = CHOICE_BAND_FACTS } }
  )
  -- Sleep Talk's banned-effect reference set resolves through the same
  -- facts table; stub each reference off the candidates' effect.
  for _, key in ipairs({
    "BIDE",
    "RAZOR_WIND",
    "SKY_ATTACK",
    "SKULL_BASH",
    "SOLAR_BEAM",
    "FLY",
    "DIVE",
    "DIG",
    "BOUNCE",
    "SHADOW_FORCE",
  }) do
    scenario.moveFacts[key] = { power = 0, accuracy = 100, category = "status", moveType = "normal", effect = 9999 }
  end
  local session = F.waitingSession(contracts, scenario)
  local first = openFor(session, "trainer:1")
  local ok, err = session:submit(SessionFixture.replyFor(first, { attackAt(session, first, 11, 0) }))
  Assert.isTrue(ok, "the Sleep Talk selection submits: " .. tostring(err))
  local foeReq = openFor(session, "player")
  local foeActor = foeReq.actors[1]
  local okFoe, foeErr = session:submit(
    SessionFixture.replyFor(
      foeReq,
      {
        { actor = foeActor, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 2 } } },
      }
    )
  )
  Assert.isTrue(okFoe, "the foe reply submits: " .. tostring(foeErr))
  session:advance(512)
  local live = session:_live()
  Assert.equal(
    live.choiceLocks[live.combatants[11].active.activation],
    "SLEEP_TALK",
    "the lock stores the selected calling move, not the called strike"
  )
  session:dispose()
end

return { tests = T }
