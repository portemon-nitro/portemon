-- Script runtime coverage for battle launch and result: the launch node
-- resolves its details and blocks on the battle task, while the result
-- node answers from the injected host's latest committed outcome. A
-- missing host is an attributed fault; an unrecorded battle reads back
-- not-won instead of a guessed victory.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local Runtime = require("libs.script.src.Runtime")
local RuntimeValues = require("libs.hgss.src.script.RuntimeValues")

local T = {}

local function runWith(services)
  local created = {}
  return {
    run = {
      instance = { scriptId = "test.battle", mode = "foreground", locals = {}, textArgs = {} },
      node = { nodeId = "n1" },
      tick = 1,
      input = {},
      services = services,
      semantics = RuntimeValues,
      scheduler = {
        createTask = function(_, taskType, spec, _, _, _)
          created[#created + 1] = { taskType = taskType, spec = spec }
          return #created
        end,
      },
    },
    created = created,
  }
end

local function worldWith(vars)
  return {
    vars = vars or {},
    getVar = function(self, id)
      return self.vars[id]
    end,
    setVar = function(self, id, value)
      self.vars[id] = value
    end,
  }
end

local function var(id)
  return { value = "var", id = id }
end

function T.launch_blocks_on_the_battle_task_with_resolved_details()
  local world = worldWith({ [7] = 25 })
  local fixture = runWith({ world = world, battle = {} })
  local outcome = Runtime.executeNode({
    op = "battle_launch",
    kind = "trainer",
    details = { trainer = var(7), args = { 1 } },
    result = var(9),
  }, fixture.run)
  Assert.equal(outcome, Runtime.OUTCOME_BLOCK)
  Assert.equal(#fixture.created, 1)
  Assert.equal(fixture.created[1].taskType, "battle")
  Assert.equal(fixture.created[1].spec.kind, "trainer")
  Assert.equal(fixture.created[1].spec.details.trainer, 25, "variable references evaluate before the host")
  Assert.equal(fixture.created[1].spec.details.args[1], 1, "plain data rides through untouched")
end

function T.launch_without_a_host_is_an_attributed_fault()
  local fixture = runWith({ world = worldWith({}) })
  local err = Assert.throws(function()
    Runtime.executeNode({ op = "battle_launch", kind = "wild", details = {} }, fixture.run)
  end)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "SCRIPT_SERVICE_MISSING")
end

function T.result_reads_the_host_latest_outcome()
  local host = {
    lastBattleResult = function()
      return { result = "win", sourceResult = 1 }
    end,
  }
  local world = worldWith({})
  local fixture = runWith({ world = world, battle = host })
  local outcome = Runtime.executeNode({ op = "battle_result", result = var(3) }, fixture.run)
  Assert.equal(outcome, Runtime.OUTCOME_CONTINUE)
  Assert.equal(world.vars[3], 1, "a won battle reads back won")
end

function T.result_maps_contexts_and_unrecorded_battles_conservatively()
  local world = worldWith({})
  local host = {
    lastBattleResult = function()
      return { result = "draw", sourceResult = 0, nativeOutcome = 3 }
    end,
  }
  local fixture = runWith({ world = world, battle = host })
  Runtime.executeNode({ op = "battle_result", result = var(3) }, fixture.run)
  Assert.equal(world.vars[3], 0, "a drawn battle never reads back won")
  Runtime.executeNode({ op = "battle_result", result = var(4), context = "static_wild_won_or_caught" }, fixture.run)
  Assert.equal(world.vars[4], 1, "the static won-or-caught check answers 1 for a draw")

  local caughtHost = {
    lastBattleResult = function()
      return { result = "capture", sourceResult = 1, nativeOutcome = 4 }
    end,
  }
  local caughtFixture = runWith({ world = world, battle = caughtHost })
  Runtime.executeNode(
    { op = "battle_result", result = var(5), context = "static_wild_won_or_caught" },
    caughtFixture.run
  )
  Assert.equal(world.vars[5], 0, "the static won-or-caught check answers 0 for a capture")

  local emptyHost = {
    lastBattleResult = function()
      return nil
    end,
  }
  local emptyFixture = runWith({ world = world, battle = emptyHost })
  Runtime.executeNode({ op = "battle_result", result = var(6) }, emptyFixture.run)
  Assert.equal(world.vars[6], 0, "an unrecorded battle reads back not-won")
end

-- The source's own native outcome query (ScrCmd_CheckBattleWon →
-- battle_setup.c::IsBattleResultWin): loss and draw read not-won, every other
-- native outcome - win, capture and either fleeing side - reads won, and the
-- command yields one tick after the write (the source returns TRUE).
function T.native_won_query_reads_the_source_polarity()
  local cases = {
    { nativeOutcome = 0, expected = 1, label = "an unrecorded native outcome" },
    { nativeOutcome = 1, expected = 1, label = "a win" },
    { nativeOutcome = 2, expected = 0, label = "a loss" },
    { nativeOutcome = 3, expected = 0, label = "a draw" },
    { nativeOutcome = 4, expected = 1, label = "a capture" },
    { nativeOutcome = 5, expected = 1, label = "the player's flight" },
    { nativeOutcome = 6, expected = 1, label = "the foe's flight" },
  }
  for index, case in ipairs(cases) do
    local world = worldWith({})
    local host = {
      lastBattleResult = function()
        return { result = "flee", sourceResult = 0, nativeOutcome = case.nativeOutcome }
      end,
    }
    local fixture = runWith({ world = world, battle = host })
    local outcome = Runtime.executeNode({
      op = "battle_result",
      context = "native_won",
      result = var(index),
    }, fixture.run)
    Assert.equal(outcome, Runtime.OUTCOME_YIELD_TICK, case.label .. " yields the source tick")
    Assert.equal(world.vars[index], case.expected, case.label .. " reads the source polarity")
  end
end

-- The generic read keeps its own contract: a flight is not a generic win even
-- though the native query reports it as a source success.
function T.the_generic_read_keeps_its_generic_contract()
  local world = worldWith({})
  local host = {
    lastBattleResult = function()
      return { result = "flee", sourceResult = 0, nativeOutcome = 5 }
    end,
  }
  local fixture = runWith({ world = world, battle = host })
  local outcome = Runtime.executeNode({ op = "battle_result", result = var(3) }, fixture.run)
  Assert.equal(outcome, Runtime.OUTCOME_CONTINUE, "the generic read stays in its own tick")
  Assert.equal(world.vars[3], 0, "the generic read never counts a flight as a win")
end

-- ScrCmd_StaticWildWonOrCaughtCheck (221): one output variable and the raw
-- trailing byte that selects the read. The byte selects the battle-result
-- variable only when it is 1; otherwise the query reads the committed raw
-- outcome word. It answers 0 for a win or a capture and 1 for every other raw
-- word, then yields one tick.
function T.static_won_or_caught_matrix_reads_its_own_word_and_tick()
  local cases = {
    { native = 0, expected = 1, label = "no outcome" },
    { native = 1, expected = 0, label = "a win" },
    { native = 2, expected = 1, label = "a loss" },
    { native = 3, expected = 1, label = "a draw" },
    { native = 4, expected = 0, label = "a capture" },
    { native = 5, expected = 1, label = "the player's flight" },
    { native = 6, expected = 1, label = "the foe's flight" },
  }
  for index, case in ipairs(cases) do
    local world = worldWith({})
    local host = {
      lastBattleResult = function()
        return { result = "flee", sourceResult = 0, nativeOutcome = case.native }
      end,
    }
    local fixture = runWith({ world = world, battle = host })
    local outcome = Runtime.executeNode({
      op = "battle_result",
      context = "static_wild_won_or_caught",
      result = var(index),
    }, fixture.run)
    Assert.equal(outcome, Runtime.OUTCOME_YIELD_TICK, case.label .. " yields one source tick")
    Assert.equal(world.vars[index], case.expected, case.label .. " reads its own polarity")
  end
end

-- The raw byte selects the battle-result variable: when it is 1 the query
-- reads VAR_BATTLE_RESULT and ignores the committed word; any other byte keeps
-- reading the committed raw outcome. VAR_BATTLE_RESULT is the source variable
-- the battle setup publishes (32781).
function T.static_won_or_caught_uses_the_result_variable_only_for_its_raw_byte()
  local function readWith(outcome, useResultVariable)
    local world = worldWith({ VAR_BATTLE_RESULT = outcome })
    local host = {
      lastBattleResult = function()
        return { result = "win", sourceResult = 1, nativeOutcome = 1 }
      end,
    }
    local fixture = runWith({ world = world, battle = host })
    local node = {
      op = "battle_result",
      context = "static_wild_won_or_caught",
      result = var(1),
      useResultVariable = useResultVariable,
    }
    local result = Runtime.executeNode(node, fixture.run)
    return result, world.vars[1]
  end
  local tickWithVariable, withVariable = readWith(2, true)
  Assert.equal(tickWithVariable, Runtime.OUTCOME_YIELD_TICK, "the result-variable read yields one tick")
  Assert.equal(withVariable, 1, "a lost result variable answers 1 even when the committed word is a win")
  local tickWithWord, withWord = readWith(4, false)
  Assert.equal(tickWithWord, Runtime.OUTCOME_YIELD_TICK, "the committed-word read yields one tick")
  Assert.equal(withWord, 0, "the committed capture word answers 0 when the result variable says loss")
end

-- ScrCmd_LatiCaughtCheck (588): one output; 0 only for the committed capture
-- word, 1 for every other word, then one source tick.
function T.lati_caught_check_answers_zero_only_for_the_capture_word()
  for native = 0, 6 do
    local world = worldWith({})
    local host = {
      lastBattleResult = function()
        return { result = "flee", sourceResult = 0, nativeOutcome = native }
      end,
    }
    local fixture = runWith({ world = world, battle = host })
    local outcome = Runtime.executeNode({
      op = "battle_result",
      context = "latis_caught",
      result = var(1),
    }, fixture.run)
    Assert.equal(outcome, Runtime.OUTCOME_YIELD_TICK, "the Lati caught check yields one source tick")
    Assert.equal(world.vars[1], native == 4 and 0 or 1, "raw word " .. native .. " reads its own answer")
  end
end

-- ScrCmd_GetStaticEncounterOutcome (683): the committed raw word itself, then
-- one source tick. An unrecorded battle reads the zero-initialized word.
function T.static_encounter_outcome_reads_the_committed_raw_word()
  for native = 0, 6 do
    local world = worldWith({})
    local host = {
      lastBattleResult = function()
        return { result = "flee", sourceResult = 0, nativeOutcome = native }
      end,
    }
    local fixture = runWith({ world = world, battle = host })
    local outcome = Runtime.executeNode({
      op = "battle_result",
      context = "static_encounter_outcome",
      result = var(1),
    }, fixture.run)
    Assert.equal(outcome, Runtime.OUTCOME_YIELD_TICK, "the raw outcome query yields one source tick")
    Assert.equal(world.vars[1], native, "raw word " .. native .. " answers itself")
  end
  local world = worldWith({})
  local unrecorded = runWith({ world = world, battle = { lastBattleResult = function() end } })
  Runtime.executeNode({ op = "battle_result", context = "static_encounter_outcome", result = var(1) }, unrecorded.run)
  Assert.equal(world.vars[1], 0, "an unrecorded battle reads the zero-initialized raw word")
end

-- Every query writes its output only from a committed result: a launch that
-- has not published yet answers the zero-initialized word, and the exact query
-- that reads it never publishes a guessed branch.
function T.queries_stay_unpublished_until_the_battle_commits()
  local world = worldWith({})
  local published = nil
  local host = {
    lastBattleResult = function()
      return published
    end,
  }
  local fixture = runWith({ world = world, battle = host })
  Runtime.executeNode({ op = "battle_result", context = "native_won", result = var(1) }, fixture.run)
  Assert.equal(world.vars[1], 1, "an unrecorded battle reads the zero-initialized native word as won")
  published = { result = "loss", sourceResult = 0, nativeOutcome = 2 }
  Runtime.executeNode({ op = "battle_result", context = "native_won", result = var(1) }, fixture.run)
  Assert.equal(world.vars[1], 0, "the committed loss publishes not-won on the same variable")
end

function T.result_without_a_host_is_an_attributed_fault()
  local fixture = runWith({ world = worldWith({}) })
  local err = Assert.throws(function()
    Runtime.executeNode({ op = "battle_result", result = var(3) }, fixture.run)
  end)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "SCRIPT_SERVICE_MISSING")
end

-- A committed receipt without its required native outcome is a contract
-- failure, not a legitimate zero: it faults instead of reading as success.
-- No receipt at all still honors the native zero-initialized word.
function T.a_malformed_committed_receipt_faults_instead_of_reading_zero()
  local world = worldWith({})
  local malformed = runWith({
    world = world,
    battle = {
      lastBattleResult = function()
        return { result = "win", sourceResult = 1 }
      end,
    },
  })
  local err = Assert.throws(function()
    Runtime.executeNode({ op = "battle_result", context = "native_won", result = var(1) }, malformed.run)
  end)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "SCRIPT_INVALID_REFERENCE")
  local invalidVar = runWith({
    world = worldWith({ VAR_BATTLE_RESULT = 9 }),
    battle = {
      lastBattleResult = function()
        return { result = "win", sourceResult = 1, nativeOutcome = 1 }
      end,
    },
  })
  local varErr = Assert.throws(function()
    Runtime.executeNode({
      op = "battle_result",
      context = "static_wild_won_or_caught",
      result = var(1),
      useResultVariable = true,
    }, invalidVar.run)
  end)
  Assert.isTrue(Errors.is(varErr))
  Assert.equal(varErr.code, "SCRIPT_INVALID_REFERENCE")
end

-- Only the selected authority faults: a malformed committed receipt never
-- faults a variable-selected query whose variable is valid.
function T.a_malformed_receipt_never_faults_a_variable_selected_query()
  local world = worldWith({ VAR_BATTLE_RESULT = 2 })
  local fixture = runWith({
    world = world,
    battle = {
      lastBattleResult = function()
        return { result = "win", sourceResult = 1 }
      end,
    },
  })
  local outcome = Runtime.executeNode({
    op = "battle_result",
    context = "static_wild_won_or_caught",
    result = var(1),
    useResultVariable = true,
  }, fixture.run)
  Assert.equal(outcome, Runtime.OUTCOME_YIELD_TICK, "the variable-selected query yields one tick")
  Assert.equal(world.vars[1], 1, "a lost result variable answers 1 despite the malformed receipt")
end

-- The interpreter dispatches to its injected battle semantics instead of
-- applying HGSS words itself: a stub collaborator answers its own code and
-- tick decision.
function T.battle_result_dispatches_to_the_injected_semantics()
  local world = worldWith({})
  local seen = {}
  local stub = {
    evaluateBattleResult = function(node, latest, _)
      seen.node = node
      seen.latest = latest
      return 7, true
    end,
    writeRef = RuntimeValues.writeRef,
  }
  local receipt = { result = "win", nativeOutcome = 1 }
  local run = {
    instance = { scriptId = "test.battle", mode = "foreground", locals = {}, textArgs = {} },
    node = { nodeId = "n1" },
    tick = 1,
    input = {},
    services = { world = world, battle = { lastBattleResult = function()
      return receipt
    end } },
    semantics = stub,
  }
  local outcome = Runtime.executeNode({
    op = "battle_result",
    context = "native_won",
    result = var(1),
  }, run)
  Assert.equal(seen.latest, receipt, "the injected semantics receives the committed receipt")
  Assert.equal(seen.node.context, "native_won", "the injected semantics receives the requested context")
  Assert.equal(world.vars[1], 7, "the interpreter writes back the injected answer")
  Assert.equal(outcome, Runtime.OUTCOME_YIELD_TICK, "the interpreter honors the injected tick decision")
end

-- A missing battle semantics collaborator is a composition error, never a
-- silent HGSS guess.
function T.battle_result_without_semantics_is_a_composition_error()
  local world = worldWith({})
  local run = {
    instance = { scriptId = "test.battle", mode = "foreground", locals = {}, textArgs = {} },
    node = { nodeId = "n1" },
    tick = 1,
    input = {},
    services = { world = world, battle = { lastBattleResult = function()
      return nil
    end } },
    semantics = {},
  }
  local err = Assert.throws(function()
    Runtime.executeNode({ op = "battle_result", result = var(1) }, run)
  end)
  Assert.isTrue(Errors.is(err))
  Assert.equal(err.code, "SCRIPT_SERVICE_MISSING")
end

return { tests = T }
