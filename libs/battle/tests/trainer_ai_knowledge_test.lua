-- Learned ability/item knowledge flows only through semantic reveal
-- sites: ability-message display, ability-variable mutation (Trace),
-- item-message display, and held-item activation/consumption. The
-- generic event hook is gone; every trainer except the owner's own
-- participant learns, including same-side allies read by opcode 65.
-- Source: battle_command.c BattlerSetItem/BattlerSetAbility message
-- paths, battle_controller_player.c UpdateMoveHistory.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")
local F = require("libs.battle.tests.trainer_acceptance_fixture")

local T = {}

local function spyStream(seed)
  local BattleRng = require("libs.battle.src.gen4.BattleRng")
  local inner = BattleRng.new(seed)
  local labels = {}
  local stream = {}
  function stream:nextU16(label, cause)
    labels[#labels + 1] = label
    return inner:nextU16(label, cause)
  end
  function stream:capture()
    return inner:capture()
  end
  function stream:labels()
    return labels
  end
  return stream
end

---@param live table<string, unknown> live battle state under memory inspection
---@param controller string trainer controller owning the memory
---@return table<string, unknown> controller memory entry
local function memoryOf(live, controller)
  local memory = live.trainerAi --[[@as table<string, unknown>]]
  return (memory.controllers --[[@as table<string, unknown>]])[controller] --[[@as table<string, unknown>]]
end

-- A two-ability foe stays unknown until its message shows: without any
-- reveal the loader keeps the guessing path, while a Trace reveal at
-- entry records the copied ability and later answers spend no guess.
function T.ability_reveal_removes_the_guessing_path()
  local contracts = SessionFixture.sessionContracts()
  local function build(trainerAbility, seed)
    local holder = F.testMon(11, 23, "EEVEE", 20, { ability = trainerAbility, moves = { "TACKLE" } })
    local foe = F.testMon(41, 41, "EEVEE", 5, { ability = "RUN_AWAY", moves = { "TACKLE" } })
    local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
    local scenario = F.trainerScenario(pack, { holder }, { foe }, { "TACKLE" }, {
      passes = { "ai_pass_0", "ai_pass_1" },
      seed = seed,
    })
    return scenario, holder, foe
  end
  local scenarioN, _, foeN = build("RUN_AWAY", F.NATIVE_SEED)
  local naive = F.waitingSession(contracts, scenarioN)
  local liveN = naive:_live()
  Assert.isNil(memoryOf(liveN, "trainer:1").knownAbilities[foeN.id], "unrevealed ability stays unknown")
  naive:dispose()
  local scenarioT, _, foeT = build("TRACE", F.NATIVE_SEED)
  local traced = F.waitingSession(contracts, scenarioT)
  local liveT = traced:_live()
  Assert.equal(
    memoryOf(liveT, "trainer:1").knownAbilities[foeT.id],
    "RUN_AWAY",
    "the entry Trace reveal records the copied ability for every other trainer"
  )
  traced:dispose()
end

-- A consumed berry reveals its holder: after Sitrus activates at the
-- residual checkpoint the trainer memory names the item, while a
-- holder that never activates stays unknown.
function T.consumed_berry_reveals_its_holder()
  local contracts = SessionFixture.sessionContracts()
  local holder = F.testMon(11, 23, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local foe = F.testMon(41, 41, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  -- Above half at opening so the berry stays unactivated until the
  -- trainer strike drops the holder into pinch range.
  foe.mon.condition.currentHp = 30
  foe.mon.heldItem = "SITRUS_BERRY"
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(pack, { holder }, { foe }, { "TACKLE" }, {
    passes = { "ai_pass_0", "ai_pass_1" },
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
  Assert.isNil(
    memoryOf(session:_live(), "trainer:1").knownItems[foe.id],
    "the unactivated berry stays unknown"
  )
  local opening = F.openRequest(session, "trainer:1")
  local foeReq = F.openRequest(session, "player")
  local opener = opening.actors[1]
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(opening, {
      {
        actor = opener,
        kind = "attack",
        payload = { moveSlot = 0, target = { kind = "position", position = 1 } },
      },
    })),
    "the trainer strike submits"
  )
  local foeActor = foeReq.actors[1]
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(foeReq, {
      {
        actor = foeActor,
        kind = "attack",
        payload = { moveSlot = 0, target = { kind = "position", position = 2 } },
      },
    })),
    "the foe strike submits"
  )
  session:advance(512)
  local live = session:_live()
  Assert.equal(live.combatants[foe.id].mon.heldItem, "NONE", "the residual consumes the berry")
  Assert.equal(
    memoryOf(live, "trainer:1").knownItems[foe.id],
    "SITRUS_BERRY",
    "consumption reveals the item to the opposing trainer"
  )
  session:dispose()
end



-- Same-side allies learn too: when the second trainer's holder consumes
-- its berry, the first trainer's memory records it even though both
-- holders stand on one side. Opcode 65 reads learned items for any
-- non-attacker, so same-side observation must not be lost.
function T.ally_consumption_reaches_same_side_trainers()
  local contracts = SessionFixture.sessionContracts()
  local Executor = F.sessionOwner()
  local lead = F.testMon(11, 23, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local mate = F.testMon(12, 24, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  mate.mon.condition.currentHp = 30
  mate.mon.heldItem = "SITRUS_BERRY"
  local foeA = F.testMon(41, 41, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local foeB = F.testMon(42, 42, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local first = SessionFixture.participant(2, 2, "trainer:1", { lead })
  first.context = { aiPasses = {} }
  local secondP = SessionFixture.participant(3, 2, "trainer:2", { mate })
  secondP.context = { aiPasses = {} }
  local scenario = {
    ruleset = Executor.RULESET,
    format = "double",
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2, 3 }) },
    participants = {
      SessionFixture.participant(1, 1, "player", { foeA, foeB }),
      first,
      secondP,
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, foeA.id),
      SessionFixture.position(2, 1, { 1 }, foeB.id),
      SessionFixture.position(3, 2, { 2 }, lead.id),
      SessionFixture.position(4, 2, { 3 }, mate.id),
    },
    inventories = {},
    environment = { weather = "none" },
    random = { seed = F.NATIVE_SEED },
    formatState = {},
    moveFacts = F.moveFacts({ "TACKLE" }),
    speciesFacts = F.speciesFacts({ lead, mate, foeA, foeB }),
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
  }
  local session = F.waitingSession(contracts, scenario)
  local frame = SessionFixture.driveUntilSettled(session)
  for _, request in ipairs(frame.request.requests) do
    local choices = {}
    for _, actor in ipairs(request.actors) do
      local target = { kind = "position", position = 1 }
      if actor.combatant == 41 or actor.combatant == 42 then
        target = { kind = "position", position = 4 }
      end
      choices[#choices + 1] = {
        actor = actor,
        kind = "attack",
        payload = { moveSlot = 0, target = target },
      }
    end
    local ok, err = session:submit(SessionFixture.replyFor(request, choices))
    Assert.isTrue(ok, "the opening replies submit: " .. tostring(err))
  end
  session:advance(1024)
  local live = session:_live()
  Assert.equal(live.combatants[mate.id].mon.heldItem, "NONE", "the ally berry is consumed")
  Assert.equal(
    memoryOf(live, "trainer:1").knownItems[mate.id],
    "SITRUS_BERRY",
    "the same-side ally consumption reaches the first trainer"
  )
  session:dispose()
end

-- Entry resets learned knowledge and snapshots preserve it: after the
-- foe's berry is revealed, leaving and re-entering clears the memory,
-- while a capture taken while known restores it intact.
function T.entry_reset_clears_and_snapshot_preserves_item_knowledge()
  local contracts = SessionFixture.sessionContracts()
  local Executor = F.sessionOwner()
  local holder = F.testMon(11, 23, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local foe = F.testMon(41, 41, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  foe.mon.condition.currentHp = 30
  foe.mon.heldItem = "SITRUS_BERRY"
  local reserve = F.testMon(43, 43, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(pack, { holder }, { foe, reserve }, { "TACKLE" }, {
    passes = { "ai_pass_0", "ai_pass_1" },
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
  local function submitTurn()
    local trainerReq = F.openRequest(session, "trainer:1")
    local opener = trainerReq.actors[1]
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(trainerReq, {
        { actor = opener, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 1 } } },
      })),
      "the trainer strike submits"
    )
    local foeReq = F.openRequest(session, "player")
    local foeActor = foeReq.actors[1]
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(foeReq, {
        {
          actor = foeActor,
          kind = "attack",
          payload = { moveSlot = 0, target = { kind = "position", position = 2 } },
        },
      })),
      "the foe strike submits"
    )
    session:advance(512)
  end
  submitTurn()
  local live = session:_live()
  Assert.equal(
    memoryOf(live, "trainer:1").knownItems[foe.id],
    "SITRUS_BERRY",
    "consumption reveals the item first"
  )
  -- A capture taken while known restores the knowledge intact.
  local captured = session:capture()
  local revived = Executor.restore(captured, F.trainerContent())
  Assert.equal(
    memoryOf(revived:_live(), "trainer:1").knownItems[foe.id],
    "SITRUS_BERRY",
    "restore preserves learned items"
  )
  revived:dispose()
  -- Leaving and re-entering clears the memory for the fresh entry.
  local function submitSwitch(combatant, replacement)
    -- Only the foe side ever switches in this test.
    local batch = F.openRequest(session, "player")
    local actor = nil
    for _, entry in ipairs(batch.actors) do
      if entry.combatant == combatant then
        actor = entry
      end
    end
    Assert.notNil(actor, "the actor addresses its batch")
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(batch, {
        { actor = actor, kind = "switch", payload = { replacement = replacement } },
      })),
      "the exchange submits"
    )
    local other = F.openRequest(session, "trainer:1")
    local otherActor = other.actors[1]
    -- Only the foe side ever switches in this test, so the other side
    -- is always the trainer answering into position 1.
    local target = { kind = "position", position = 1 }
    local okOther, errOther = session:submit(SessionFixture.replyFor(other, {
      { actor = otherActor, kind = "attack", payload = { moveSlot = 0, target = target } },
    }))
    Assert.isTrue(okOther, "the other side replies: " .. tostring(errOther))
    session:advance(512)
  end
  submitSwitch(foe.id, reserve.id)
  submitSwitch(reserve.id, foe.id)
  live = session:_live()
  Assert.isNil(
    memoryOf(live, "trainer:1").knownItems[foe.id],
    "re-entry clears the learned item"
  )
  session:dispose()
end

-- A failed strike teaches nothing: the foe's second-turn Fake Out
-- fails at execution, so the trainer memory never records it, while
-- the successful opening Tackle is learned on the first turn.
function T.failed_strikes_teach_no_moves()
  local contracts = SessionFixture.sessionContracts()
  local holder = F.testMon(11, 23, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local foe = F.testMon(41, 41, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE", "FAKE_OUT" } })
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, {})
  local scenario = F.trainerScenario(pack, { holder }, { foe }, { "TACKLE", "FAKE_OUT" }, { passes = {} })
  local session = F.waitingSession(contracts, scenario)
  local function playTurn(foeSlot)
    local opening = F.openRequest(session, "trainer:1")
    local opener = opening.actors[1]
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(opening, {
        {
          actor = opener,
          kind = "attack",
          payload = { moveSlot = 0, target = { kind = "position", position = 1 } },
        },
      })),
      "the trainer strike submits"
    )
    local foeReq = F.openRequest(session, "player")
    local foeActor = foeReq.actors[1]
    Assert.isTrue(
      session:submit(SessionFixture.replyFor(foeReq, {
        {
          actor = foeActor,
          kind = "attack",
          payload = { moveSlot = foeSlot, target = { kind = "position", position = 2 } },
        },
      })),
      "the foe reply submits"
    )
    session:advance(512)
  end
  playTurn(0) -- Tackle succeeds and is learned.
  playTurn(1) -- Fake Out fails off its first turn and teaches nothing.
  local known = memoryOf(session:_live(), "trainer:1").knownMoves[foe.id] or {}
  local learned = {}
  for _, key in ipairs(known) do
    learned[key] = true
  end
  Assert.isTrue(learned.TACKLE == true, "the successful strike is learned")
  Assert.isTrue(learned.FAKE_OUT ~= true, "the failed strike records no move knowledge")
  session:dispose()
end

return { tests = T }
