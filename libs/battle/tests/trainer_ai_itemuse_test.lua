-- Trainer no-effect servings reuse the single item transaction: a capped
-- X-item selected on the entry turn consumes one stock unit through the
-- admitted plan, ledgers one delta at the consumption checkpoint, changes
-- no stats, and emits the no-effect marker. Malformed stock or ledger
-- fails before any partial mutation, and resuming at a pending action
-- boundary never double-consumes. Source: battle_controller_opponent
-- trainer item serving with ItemUse plan/execute.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")
local F = require("libs.battle.tests.trainer_acceptance_fixture")

local T = {}

-- A capped X Attack selected on the entry turn serves with no effect:
-- one unit leaves the stock, one ledger delta lands at the consumption
-- checkpoint, stages stay capped, and the event carries the marker.
function T.no_effect_x_serving_consumes_exactly_once()
  local contracts = SessionFixture.sessionContracts()
  local holder = F.testMon(11, 23, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local foe = F.testMon(41, 41, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, { X_ATTACK = 1 })
  local scenario = F.trainerScenario(pack, { holder }, { foe }, { "TACKLE" }, {
    passes = {},
    trainerItems = { "X_ATTACK" },
    itemFacts = { X_ATTACK = F.xAttackFacts() },
  })
  local session = F.waitingSession(contracts, scenario)
  -- Cap the holder on its entry turn: policy still selects the serving,
  -- execution finds no applicable effect.
  session:_live().combatants[holder.id].stages.attack = 6
  local request = F.openRequest(session, "trainer:1")
  local reply = session:answerTrainer(request)
  Assert.equal(reply.choices[1].kind, "item", "the capped X Attack is selected, not skipped for an attack")
  Assert.equal(reply.choices[1].payload.item, "X_ATTACK", "the selected serving names its item")
  local foeReq = F.openRequest(session, "player")
  local foeActor = foeReq.actors[1]
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(request, { reply.choices[1] })),
    "the item reply submits"
  )
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(foeReq, {
      { actor = foeActor, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 2 } } },
    })),
    "the foe reply submits"
  )
  local callsBefore = session:capture().rng.calls
  local done = session:advance(512)
  local live = session:_live()
  Assert.equal(live.inventories["trainer-stock"].quantities.X_ATTACK, 0, "exactly one unit leaves the stock")
  local deltas = 0
  for _, entry in ipairs(live.ledger) do
    if entry.item == "X_ATTACK" then
      deltas = deltas + 1
      Assert.equal(entry.delta, -1, "the ledger carries one consumption delta")
      Assert.notNil(entry.checkpoint, "the delta carries its consumption checkpoint")
    end
  end
  Assert.equal(deltas, 1, "exactly one ledger delta lands")
  Assert.equal(live.combatants[holder.id].stages.attack, 6, "the capped stage never moves")
  local marked = false
  for _, event in ipairs(done.events or {}) do
    if event.kind == "item" and event.payload.noEffect == true then
      marked = true
    end
  end
  Assert.isTrue(marked, "the serving emits its no-effect marker")
  session:dispose()
end

-- Resuming at the sealed pending boundary executes the serving once:
-- restore-then-advance ledgers a single consumption, never two.
function T.pending_item_resume_consumes_once()
  local contracts = SessionFixture.sessionContracts()
  local Executor = F.sessionOwner()
  local holder = F.testMon(11, 23, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local foe = F.testMon(41, 41, "EEVEE", 20, { ability = "RUN_AWAY", moves = { "TACKLE" } })
  local pack = SessionFixture.inventory("trainer-stock", { 2 }, { X_ATTACK = 1 })
  local scenario = F.trainerScenario(pack, { holder }, { foe }, { "TACKLE" }, {
    passes = {},
    trainerItems = { "X_ATTACK" },
    itemFacts = { X_ATTACK = F.xAttackFacts() },
  })
  local session = F.waitingSession(contracts, scenario)
  session:_live().combatants[holder.id].stages.attack = 6
  local request = F.openRequest(session, "trainer:1")
  local reply = session:answerTrainer(request)
  Assert.equal(reply.choices[1].kind, "item", "the capped X Attack is selected")
  local foeReq = F.openRequest(session, "player")
  local foeActor = foeReq.actors[1]
  Assert.isTrue(session:submit(SessionFixture.replyFor(request, { reply.choices[1] })), "the item reply seals")
  Assert.isTrue(
    session:submit(SessionFixture.replyFor(foeReq, {
      { actor = foeActor, kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 2 } } },
    })),
    "the foe reply seals"
  )
  local captured = session:capture()
  session:dispose()
  local revived = Executor.restore(captured, F.trainerContent())
  revived:advance(512)
  local live = revived:_live()
  local deltas = 0
  for _, entry in ipairs(live.ledger) do
    if entry.item == "X_ATTACK" then
      deltas = deltas + 1
    end
  end
  Assert.equal(deltas, 1, "resume executes the serving exactly once")
  Assert.equal(live.inventories["trainer-stock"].quantities.X_ATTACK, 0, "resume spends exactly one unit")
  revived:dispose()
end

-- Malformed stock or ledger fails before any partial mutation: the
-- admitted no-effect plan validates inventory, units, target, and the
-- ledger inside the single execution transaction.
function T.malformed_item_state_fails_before_mutation()
  local ItemUse = F.requirePresent(
    "libs.battle.src.gen4.ItemUse",
    "the item owner stages and executes servings"
  )
  local function viewWith(inventories, combatants, ledger)
    return { inventories = inventories, combatants = combatants, ledger = ledger, outstanding = {} }
  end
  local function planFor(view)
    return ItemUse.plan({
      inventoryId = "stock",
      item = "X_ATTACK",
      target = { kind = "combatant", combatant = 11 },
    }, view, { X_ATTACK = F.xAttackFacts() }, {})
  end
  local holder = { hp = 50, maxHp = 52, active = { activation = 2 }, mon = { moves = {} }, stages = {} }
  -- Unknown inventory fails with stock untouched.
  do
    local battle = { inventories = {}, combatants = { [11] = holder }, ledger = {} }
    local plan = planFor(viewWith(battle.inventories, battle.combatants, battle.ledger))
    Assert.equal(plan.failureReason, "unknown_inventory", "missing stock fails planning")
  end
  -- Empty units fail before mutation.
  do
    local battle =
      { inventories = { stock = { quantities = { X_ATTACK = 0 } } }, combatants = { [11] = holder }, ledger = {} }
    local before = battle.inventories.stock.quantities.X_ATTACK
    local admitted = ItemUse.admitTrainerNoEffect({
      item = "X_ATTACK",
      inventoryId = "stock",
      target = { kind = "combatant", combatant = 11 },
      effectOperations = {},
      consumptionCheckpoint = 1,
      failureReason = "no_effect",
    })
    local ok, err = pcall(ItemUse.execute, admitted, battle, nil)
    Assert.isFalse(ok, "empty stock fails execution: " .. tostring(err))
    Assert.equal(battle.inventories.stock.quantities.X_ATTACK, before, "empty stock never mutates")
    Assert.equal(#battle.ledger, 0, "empty stock ledgers nothing")
  end
  -- A missing ledger fails before the stock moves.
  do
    local battle =
      { inventories = { stock = { quantities = { X_ATTACK = 1 } } }, combatants = { [11] = holder } }
    local admitted = ItemUse.admitTrainerNoEffect({
      item = "X_ATTACK",
      inventoryId = "stock",
      target = { kind = "combatant", combatant = 11 },
      effectOperations = {},
      consumptionCheckpoint = 1,
      failureReason = "no_effect",
    })
    local ok = pcall(ItemUse.execute, admitted, battle, nil)
    Assert.isFalse(ok, "a missing ledger fails execution")
    Assert.equal(battle.inventories.stock.quantities.X_ATTACK, 1, "a missing ledger never spends stock")
  end
end

return { tests = T }
