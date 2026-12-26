-- Captures preserve the target's identity while recording the thrown Ball
-- on an owned caught record, spend exactly one Ball, and leave placement to
-- the later committer. Illegal throws fail at their proper stage with no
-- draws spent, no stock moved, and no state changed, while an explicitly
-- permitted custom policy takes the same path.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")

local T = {}

---@param behavior string missing owner under test
---@return table the loaded catch calculator
local function captureOwner(behavior)
  return SessionFixture.requirePresent("libs.battle.src.gen4.Capture", behavior)
end

---@param behavior string missing owner under test
---@return table the loaded capture environment owner
local function contextOwner(behavior)
  return SessionFixture.requirePresent("libs.battle.src.gen4.CaptureContext", behavior)
end

---@param behavior string missing owner under test
---@return table the loaded special-capture owner
local function formatsOwner(behavior)
  return SessionFixture.requirePresent("libs.battle.src.gen4.formats.CaptureFormats", behavior)
end

---@param behavior string missing owner under test
---@return table the loaded battle item planner
local function itemUseOwner(behavior)
  return SessionFixture.requirePresent("libs.battle.src.gen4.ItemUse", behavior)
end

---@param behavior string missing owner under test
---@return table the loaded terminal-result owner
local function outcomeOwner(behavior)
  return SessionFixture.requirePresent("libs.battle.src.gen4.OutcomePolicy", behavior)
end

---@param values integer[] scripted draw results in consumption order
---@return table stream double with draw accounting
local function scriptedStream(values)
  local used = 0
  return {
    nextU16 = function(self, label, cause)
      assert(self ~= nil, "draws arrive through the stream")
      assert(type(label) == "string" and label ~= "", "shake draws name their call site")
      assert(type(cause) == "table", "shake draws carry their semantic cause")
      used = used + 1
      return values[used] or 0
    end,
    capture = function()
      return { used = used }
    end,
  }
end

---@param overrides table<string, unknown>|nil field replacements for this target
---@return table wild target facts with full health and no status
local function targetFacts(overrides)
  local facts = {
    catchRate = 45,
    maxHp = 100,
    hp = 100,
    status = "healthy",
    species = "PIKACHU",
    types = { "electric" },
    level = 20,
    weight = 60,
    baseSpeed = 90,
    gender = "male",
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      facts[key] = value
    end
  end
  return facts
end

---@param overrides table<string, unknown>|nil field replacements for this encounter
---@return table open wild encounter environment on the first turn
local function wildEnv(overrides)
  local env = {
    mode = "wild",
    turns = 0,
    pokedexCaught = false,
    attackerLevel = 20,
    attackerSpecies = "PIDGEY",
    attackerGender = "female",
    method = "land",
    fished = false,
    timeOfDay = "day",
    inCave = false,
    backdrop = "field",
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      env[key] = value
    end
  end
  return env
end

---@param seed integer fixed generator state for the wild mon
---@return table real persistent mon record owned by the mon domain
local function wildMon(seed)
  return SessionFixture.makeMon(seed)
end

---@param mon table persistent mon record held by the target slot
---@param ball string ball key under test
---@param balls integer units on the shared stack under test
---@return table battle-owned execution state holding the target
local function wildBattle(mon, ball, balls)
  local quantities = {}
  quantities[ball] = balls
  return {
    mode = "wild",
    battleKind = "wild",
    inventories = { party = { quantities = quantities, revision = 0 } },
    ledger = {},
    round = 1,
    environment = {},
    combatants = {
      [1] = { hp = 30, maxHp = 30 },
      [2] = { mon = mon, hp = 1, maxHp = 100, activation = 5 },
    },
  }
end

---@param ball string ball key under test
---@param targetOverrides table<string, unknown>|nil staged target fact replacements
---@return table throw attempt at the live target slot carrying its staged session facts
local function wildAttempt(ball, targetOverrides)
  return {
    actor = 1,
    inventoryId = "party",
    ball = ball,
    target = { combatant = 2, activation = 5 },
    sessionTarget = targetFacts(targetOverrides),
    sessionAttacker = { level = 20, species = "PIDGEY", gender = "female" },
  }
end

---@param err unknown raised value under test
---@return string the typed failure code it carries
local function failureCode(err)
  Assert.isTrue(type(err) == "table", "failures arrive as typed errors")
  local coded = err --[[@as table<string, unknown>]]
  Assert.isTrue(type(coded.code) == "string", "failures name their code")
  return coded.code --[[@as string]]
end

-- The capture owner exposes validation, calculation, and execution while
-- the environment owner exposes validation and per-ball staging.
function T.capture_exposes_validation_calculation_and_execution()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  Assert.isTrue(type(Capture.validate) == "function", "attempts validate before anything is spent")
  Assert.isTrue(type(Capture.calculate) == "function", "throws calculate exact odds and shakes")
  Assert.isTrue(type(Capture.execute) == "function", "throws execute through one owned path")
  local Context = contextOwner("typed capture environments own the facts each ball reads")
  Assert.isTrue(type(Context.validate) == "function", "environments validate at their owner")
  Assert.isTrue(type(Context.forBall) == "function", "environments stage exactly the facts each ball reads")
  local Formats = formatsOwner("capture-only and special mechanics own their mode policies")
  Assert.isTrue(type(Formats.register) == "function", "special capture mechanics bind through registration")
end

-- The caught record keeps the target's generated identity and facts, but
-- owns the actual Ball provenance. The source record remains unchanged.
function T.caught_identity_survives_bit_for_bit()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local Context = contextOwner("typed capture environments own the facts each ball reads")
  local mon = wildMon(11)
  local context = Context.forBall("MASTER_BALL", targetFacts(), wildEnv())
  local battle = wildBattle(mon, "MASTER_BALL", 1)
  local stream = scriptedStream({ 0, 0, 0 })
  local outcome = Capture.execute(wildAttempt("MASTER_BALL"), battle, stream)
  Assert.isTrue(outcome.result.success, "the guaranteed throw lands")
  Assert.equal(outcome.result.ball, "MASTER_BALL", "the result names its ball")
  Assert.equal(outcome.result.shakes, 3, "the guaranteed throw reports full shakes")
  Assert.equal(outcome.result.target, 2, "the result names its combatant")
  Assert.equal(outcome.result.mon.species, mon.species, "the species survives")
  Assert.equal(outcome.result.mon.level, mon.level, "the level survives")
  Assert.equal(outcome.result.mon.personality, mon.personality, "the personality survives")
  Assert.deepEqual(outcome.result.mon.ivs, mon.ivs, "the IVs survive")
  Assert.equal(outcome.result.mon.experience, mon.experience, "the experience survives")
  Assert.equal(outcome.result.mon.origin.ball, "MASTER_BALL", "the caught record records the thrown Ball")
  Assert.equal(mon.origin.ball, "POKE_BALL", "the target keeps its neutral source Ball")
  Assert.deepEqual(outcome.result.source, mon.origin, "the source origin remains unchanged")
  Assert.isFalse(outcome.result.mon == mon, "the caught record is owned separately")
  Assert.isFalse(outcome.result.mon.origin == mon.origin, "the caught origin is owned separately")
  Assert.isFalse(outcome.result.mon.ivs == mon.ivs, "nested mutable identity data is copied")
  Assert.deepEqual(stream:capture(), { used = 4 }, "the Master throw spends its four shake checks")
end

-- A caught mon enters with the health it was captured at: the owned
-- caught record syncs its condition to the live battle HP instead of
-- the full-health source record, which stays untouched.
function T.caught_mon_carries_its_capture_time_health()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local mon = wildMon(11)
  local fullHp = mon.condition.currentHp
  assert(fullHp > 1, "the source record starts above the capture health")
  local battle = wildBattle(mon, "MASTER_BALL", 1)
  battle.combatants[2].hp = 1
  local outcome = Capture.execute(wildAttempt("MASTER_BALL"), battle, scriptedStream({ 0, 0, 0 }))
  Assert.isTrue(outcome.result.success, "the guaranteed throw lands")
  Assert.equal(outcome.result.mon.condition.currentHp, 1, "the caught mon keeps its capture-time health")
  Assert.equal(mon.condition.currentHp, fullHp, "the source record keeps its own health")
end

-- Every native Ball identity survives success, and Friend Ball applies its
-- fixed friendship consequence only to the owned caught record.
function T.success_records_each_thrown_ball_and_friendship()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local balls = {
    "FAST_BALL",
    "LEVEL_BALL",
    "LURE_BALL",
    "HEAVY_BALL",
    "LOVE_BALL",
    "FRIEND_BALL",
    "MOON_BALL",
    "GREAT_BALL",
  }
  for _, ball in ipairs(balls) do
    local mon = wildMon(101)
    mon.friendship = 70
    local battle = wildBattle(mon, ball, 1)
    local attempt = wildAttempt(ball, { hp = 1 })
    local outcome = Capture.execute(attempt, battle, scriptedStream({ 0, 0, 0 }))
    Assert.isTrue(outcome.result.success, ball .. " succeeds on the guaranteed target")
    Assert.equal(outcome.result.ball, ball, ball .. " is named by the result")
    Assert.equal(outcome.result.mon.origin.ball, ball, ball .. " is recorded on the caught mon")
    Assert.equal(mon.origin.ball, "POKE_BALL", ball .. " leaves target provenance unchanged")
    Assert.equal(battle.inventories.party.quantities[ball], 0, ball .. " spends exactly one unit")
    Assert.equal(#battle.ledger, 1, ball .. " writes one consumption record")
    Assert.equal(battle.ledger[1].delta, -1, ball .. " records one consumed unit")
    Assert.equal(
      outcome.result.mon.friendship,
      ball == "FRIEND_BALL" and 200 or 70,
      ball .. " applies only its native friendship consequence"
    )
    Assert.equal(mon.friendship, 70, ball .. " leaves target friendship unchanged")
  end
end

-- Friend Ball sets success friendship to 200 for both ends of the source
-- range, while a successful ordinary Ball preserves its target's value.
function T.friend_ball_success_sets_friendship_without_changing_target()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  for _, friendship in ipairs({ 0, 255, 70 }) do
    local ball = friendship == 70 and "GREAT_BALL" or "FRIEND_BALL"
    local mon = wildMon(102)
    mon.friendship = friendship
    local battle = wildBattle(mon, ball, 1)
    local attempt = wildAttempt(ball, { hp = 1 })
    local outcome = Capture.execute(attempt, battle, scriptedStream({ 0, 0, 0 }))
    Assert.isTrue(outcome.result.success, ball .. " succeeds deterministically")
    Assert.equal(
      outcome.result.mon.friendship,
      ball == "FRIEND_BALL" and 200 or 70,
      ball .. " sets or preserves caught friendship"
    )
    Assert.equal(mon.friendship, friendship, ball .. " leaves target friendship unchanged")
  end
end

-- A failed Friend Ball throw consumes its Ball but never edits the target or
-- returns a changed caught record, and the failed shake uses the same draw.
function T.failed_friend_ball_throw_preserves_target_and_capture_law()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local mon = wildMon(103)
  mon.friendship = 27
  local battle = wildBattle(mon, "FRIEND_BALL", 1)
  local stream = scriptedStream({ 65535 })
  local outcome = Capture.execute(wildAttempt("FRIEND_BALL"), battle, stream)
  Assert.isFalse(outcome.result.success, "the hostile shake tape breaks free")
  Assert.equal(outcome.result.mon, mon, "a failed throw returns the unchanged target")
  Assert.equal(mon.origin.ball, "POKE_BALL", "failure leaves target provenance unchanged")
  Assert.equal(mon.friendship, 27, "failure leaves target friendship unchanged")
  Assert.equal(battle.inventories.party.quantities.FRIEND_BALL, 0, "the failed throw still consumes one Ball")
  Assert.equal(#battle.ledger, 1, "the failed throw still records one consumption")
  Assert.deepEqual(stream:capture(), { used = 1 }, "failure uses the existing first-shake draw only")
end

-- A landed throw claims no placement: the result carries no stored or
-- retained flag even with a full party, so success never pretends the mon
-- reached storage.
function T.success_claims_no_placement_even_with_a_full_party()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local Context = contextOwner("typed capture environments own the facts each ball reads")
  local mon = wildMon(23)
  local context = Context.forBall("MASTER_BALL", targetFacts(), wildEnv())
  assert(context ~= nil, "the throw context builds")
  local battle = wildBattle(mon, "MASTER_BALL", 1)
  battle.party = { capacity = 6, members = { 11, 12, 13, 14, 15, 16 } }
  local outcome = Capture.execute(wildAttempt("MASTER_BALL"), battle, scriptedStream({ 0, 0, 0 }))
  Assert.isTrue(outcome.result.success, "a full party never blocks the throw itself")
  Assert.isNil(outcome.result.retained, "success never claims retention")
  Assert.isNil(outcome.result.stored, "success never claims storage")
  Assert.isNil(outcome.result.placed, "success never claims placement")
end

-- The ball leaves exactly once: one unit leaves the shared stack, one
-- delta enters the ledger, and a second throw from the emptied stack is
-- refused instead of spending again.
function T.the_ball_leaves_exactly_once()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local Context = contextOwner("typed capture environments own the facts each ball reads")
  local mon = wildMon(37)
  local context = Context.forBall("MASTER_BALL", targetFacts(), wildEnv())
  assert(context ~= nil, "the throw context builds")
  local battle = wildBattle(mon, "MASTER_BALL", 1)
  local outcome = Capture.execute(wildAttempt("MASTER_BALL"), battle, scriptedStream({ 0, 0, 0 }))
  Assert.isTrue(outcome.result.success, "the guaranteed throw lands")
  Assert.equal(battle.inventories.party.quantities.MASTER_BALL, 0, "the throw spends its ball")
  Assert.equal(#battle.ledger, 1, "the throw records exactly one consumption")
  Assert.equal(battle.ledger[1].delta, -1, "the ledger records the single unit")
  Assert.equal(battle.ledger[1].item, "MASTER_BALL", "the ledger names the spent ball")
  local quiet = scriptedStream({ 0, 0, 0 })
  local ok, err = pcall(Capture.execute, wildAttempt("MASTER_BALL"), battle, quiet)
  Assert.isFalse(ok, "the emptied stack throws nothing more")
  failureCode(err)
  Assert.deepEqual(quiet:capture(), { used = 0 }, "a refused throw spends no draw")
end

-- Events tell the throw in order: the ball first, one entry per shake, and
-- a final outcome matching success, with no experience posted anywhere.
-- The conditional balls read their encounter facts from the battle's
-- launch environment and live round: across the whole draw range the
-- boosted battle never catches less, and somewhere catches what the plain
-- one lets escape.
function T.conditional_balls_read_the_launch_environment_and_round()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local species = wildMon(41).species
  local function caught(ball, draw, environment, round)
    local battle = wildBattle(wildMon(41), ball, 1)
    battle.environment = environment
    battle.round = round
    local stream = scriptedStream({ draw, draw, draw, draw })
    return Capture.execute(wildAttempt(ball), battle, stream).result.success
  end
  local cases = {
    { ball = "LURE_BALL", boosted = { { fished = true }, 1 }, plain = { { fished = false }, 1 } },
    { ball = "QUICK_BALL", boosted = { {}, 1 }, plain = { {}, 2 } },
    { ball = "TIMER_BALL", boosted = { {}, 31 }, plain = { {}, 1 } },
    {
      ball = "REPEAT_BALL",
      boosted = { { caughtSpecies = { [species] = true } }, 1 },
      plain = { { caughtSpecies = {} }, 1 },
    },
    { ball = "DUSK_BALL", boosted = { { timeOfDay = "night" }, 1 }, plain = { { timeOfDay = "day" }, 1 } },
    { ball = "DUSK_BALL", boosted = { { terrain = "cave" }, 1 }, plain = { { terrain = "plain" }, 1 } },
    { ball = "DIVE_BALL", boosted = { { terrain = "water" }, 1 }, plain = { { terrain = "plain" }, 1 } },
  }
  for _, case in ipairs(cases) do
    local helped = false
    for draw = 0, 65535, 257 do
      local boosted = caught(case.ball, draw, case.boosted[1], case.boosted[2])
      local plain = caught(case.ball, draw, case.plain[1], case.plain[2])
      Assert.isTrue(boosted or not plain, case.ball .. " never catches less when boosted")
      helped = helped or (boosted and not plain)
    end
    Assert.isTrue(helped, case.ball .. " reads its boosting fact")
  end
end

function T.events_tell_throw_shakes_and_outcome_in_order()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local Context = contextOwner("typed capture environments own the facts each ball reads")
  local landed = Context.forBall("POKE_BALL", targetFacts({ hp = 1 }), wildEnv())
  assert(landed ~= nil, "the landed context builds")
  local won =
    Capture.execute(wildAttempt("POKE_BALL"), wildBattle(wildMon(41), "POKE_BALL", 1), scriptedStream({ 0, 0, 0 }))
  Assert.isTrue(won.result.success, "the kind tape lands the catch")
  local kinds = {}
  for _, event in ipairs(won.events) do
    kinds[#kinds + 1] = event.kind
  end
  Assert.deepEqual(
    kinds,
    { "throw", "shake", "shake", "shake", "caught" },
    "success tells throw, shakes, and catch in order"
  )
  Assert.equal(won.events[1].ball, "POKE_BALL", "the throw event names its ball")
  Assert.equal(won.events[5].shakes, 3, "the catch event reports full shakes")
  local missed = Context.forBall("POKE_BALL", targetFacts({ hp = 1 }), wildEnv())
  assert(missed ~= nil, "the missed context builds")
  local lost =
    Capture.execute(wildAttempt("POKE_BALL"), wildBattle(wildMon(43), "POKE_BALL", 1), scriptedStream({ 65535 }))
  Assert.isFalse(lost.result.success, "the hostile draw breaks out")
  local missKinds = {}
  for _, event in ipairs(lost.events) do
    missKinds[#missKinds + 1] = event.kind
  end
  Assert.deepEqual(missKinds, { "throw", "broke_free" }, "failure tells throw and breakout in order")
  for _, outcome in ipairs({ won, lost }) do
    for _, event in ipairs(outcome.events) do
      Assert.isNil(event.experience, "captures post no experience")
      Assert.isNil(event.expAwarded, "captures award no experience")
    end
  end
end

-- A throw without staged session facts refuses as a composition defect
-- instead of guessing a species rate: validation and execution fail with
-- a missing fact, no draw is spent, and the shared stack is untouched.
function T.throws_without_staged_session_facts_refuse_without_mutation()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local mon = wildMon(97)
  local battle = wildBattle(mon, "POKE_BALL", 1)
  local attempt = { actor = 1, inventoryId = "party", ball = "POKE_BALL", target = { combatant = 2, activation = 5 } }
  local stream = scriptedStream({ 0, 0, 0 })
  local ok, err = pcall(Capture.validate, attempt, battle)
  Assert.isFalse(ok, "an unstaged throw never validates")
  Assert.equal(failureCode(err), "missing_fact", "an unstaged throw names its missing facts")
  local settled, settleErr = pcall(Capture.execute, attempt, battle, stream)
  Assert.isFalse(settled, "an unstaged throw never executes")
  Assert.equal(failureCode(settleErr), "missing_fact", "execution names the same missing facts")
  Assert.deepEqual(stream:capture(), { used = 0 }, "an unstaged throw spends no draw")
  Assert.equal(battle.inventories.party.quantities.POKE_BALL, 1, "an unstaged throw spends no ball")
  Assert.deepEqual(battle.ledger, {}, "an unstaged throw records no consumption")
end

-- Trainer targets are refused without cost: validation fails, no draw is
-- spent, and the shared stack is untouched.
function T.trainer_targets_are_refused_without_cost()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local attempt = wildAttempt("ULTRA_BALL")
  local battle = wildBattle(wildMon(53), "ULTRA_BALL", 4)
  battle.battleKind = "trainer"
  battle.combatants[2].ownedByTrainer = true
  local stream = scriptedStream({ 0, 0, 0 })
  local ok, err = pcall(Capture.validate, attempt, battle)
  Assert.isFalse(ok, "a trainer target never validates")
  failureCode(err)
  local settled, settleErr = pcall(Capture.execute, attempt, battle, stream)
  Assert.isFalse(settled, "a trainer target never executes")
  failureCode(settleErr)
  Assert.deepEqual(stream:capture(), { used = 0 }, "a refused trainer throw spends no draw")
  Assert.equal(battle.inventories.party.quantities.ULTRA_BALL, 4, "a refused trainer throw spends no ball")
  Assert.deepEqual(battle.ledger, {}, "a refused trainer throw records no consumption")
end

-- Stale entry tokens cannot be caught: a token that no longer holds the
-- slot fails without spending draws or stock.
function T.stale_entry_tokens_cannot_be_caught()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local attempt = { actor = 1, inventoryId = "party", ball = "GREAT_BALL", target = { combatant = 2, activation = 4 } }
  local battle = wildBattle(wildMon(59), "GREAT_BALL", 2)
  local stream = scriptedStream({ 0, 0, 0 })
  local ok, err = pcall(Capture.execute, attempt, battle, stream)
  Assert.isFalse(ok, "a stale token never executes")
  failureCode(err)
  Assert.deepEqual(stream:capture(), { used = 0 }, "a stale token spends no draw")
  Assert.equal(battle.inventories.party.quantities.GREAT_BALL, 2, "a stale token spends no ball")
end

-- Empty stacks throw nothing: the attempt fails with no draws spent and no
-- ledger entry written.
function T.empty_stacks_throw_nothing()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local battle = wildBattle(wildMon(61), "POKE_BALL", 0)
  local stream = scriptedStream({ 0, 0, 0 })
  local ok, err = pcall(Capture.execute, wildAttempt("POKE_BALL"), battle, stream)
  Assert.isFalse(ok, "an empty stack never executes")
  failureCode(err)
  Assert.deepEqual(stream:capture(), { used = 0 }, "an empty stack spends no draw")
  Assert.deepEqual(battle.ledger, {}, "an empty stack records no consumption")
end

-- Unknown balls throw nothing: the attempt fails before staging odds with
-- no draws spent and no stock moved.
function T.unknown_balls_throw_nothing()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local attempt = wildAttempt("GOLD_BALL")
  local battle = wildBattle(wildMon(67), "GOLD_BALL", 3)
  local stream = scriptedStream({ 0, 0, 0 })
  local ok, err = pcall(Capture.execute, attempt, battle, stream)
  Assert.isFalse(ok, "an unknown ball never executes")
  failureCode(err)
  Assert.deepEqual(stream:capture(), { used = 0 }, "an unknown ball spends no draw")
  Assert.equal(battle.inventories.party.quantities.GOLD_BALL, 3, "an unknown ball spends no stock")
end

-- Fainted targets are not catchable: a slot at zero health fails without
-- spending draws or stock.
function T.fainted_targets_are_not_catchable()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local battle = wildBattle(wildMon(71), "POKE_BALL", 2)
  battle.combatants[2].hp = 0
  local stream = scriptedStream({ 0, 0, 0 })
  local ok, err = pcall(Capture.execute, wildAttempt("POKE_BALL"), battle, stream)
  Assert.isFalse(ok, "a fainted target never executes")
  failureCode(err)
  Assert.deepEqual(stream:capture(), { used = 0 }, "a fainted target spends no draw")
  Assert.equal(battle.inventories.party.quantities.POKE_BALL, 2, "a fainted target spends no ball")
end

-- An explicitly permitted custom policy takes the same path: a registered
-- custom mode that allows trainer targets lands the catch, spends one
-- ball, and keeps the caught identity intact.
function T.permitted_trainer_captures_use_the_same_path()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local Context = contextOwner("typed capture environments own the facts each ball reads")
  local Formats = formatsOwner("capture-only and special mechanics own their mode policies")
  local registry = Formats.register({
    { mode = "custom:mentor", trainerCapture = true, actions = { "throw_ball", "run" } },
  })
  local custom = Formats.policyFor(registry, "custom:mentor")
  Assert.isTrue(custom.trainerCapture, "the custom policy permits trainer targets")
  local mon = wildMon(73)
  local context = Context.forBall("MASTER_BALL", targetFacts(), wildEnv({ mode = "custom:mentor" }))
  assert(context ~= nil, "the custom context builds")
  local attempt = wildAttempt("MASTER_BALL")
  local battle = wildBattle(mon, "MASTER_BALL", 1)
  battle.battleKind = "trainer"
  battle.mode = "custom:mentor"
  battle.combatants[2].ownedByTrainer = true
  local outcome = Capture.execute(attempt, battle, scriptedStream({ 0, 0, 0 }))
  Assert.isTrue(outcome.result.success, "the permitted custom throw lands")
  Assert.equal(outcome.result.mon.personality, mon.personality, "the custom path keeps the caught identity")
  Assert.equal(battle.inventories.party.quantities.MASTER_BALL, 0, "the custom path spends its ball once")
end

-- A kept combatant ends the wild battle as a capture: the terminal result
-- names capture and echoes the kept combatant instead of naming a winner.
function T.kept_combatants_end_the_battle_as_capture()
  local Outcome = outcomeOwner("the terminal result selector owns result gates")
  local result = Outcome.evaluate({
    sides = {
      { id = 1, standing = 1, fled = false },
      { id = 2, standing = 1, fled = false },
    },
    pendingReplacements = 0,
    captured = { 2 },
  })
  Assert.notNil(result, "a kept combatant names its result")
  Assert.equal(result.reason, "capture", "a kept combatant selects capture, never victory")
  Assert.deepEqual(result.captured, { 2 }, "the result echoes the kept combatant")
end

-- Bag throws delegate to the capture path: planning a ball names capture
-- effects rather than healing, and execution spends one unit while
-- returning the capture outcome.
function T.bag_throws_delegate_to_the_capture_path()
  local ItemUse = itemUseOwner("the bag owns throw-ball delegation to the capture path")
  local view = {
    inventories = { party = { quantities = { POKE_BALL = 1 }, revision = 0 } },
    outstanding = {},
    combatants = { [1] = { hp = 10, maxHp = 30 } },
  }
  local choice = { inventoryId = "party", item = "POKE_BALL", target = { kind = "combatant", combatant = 1 } }
  local plan = ItemUse.plan(choice, view)
  Assert.isNil(plan.failureReason, "the ball choice plans")
  Assert.isTrue(type(plan.effectOperations) == "table", "the ball plan lists its effects")
  Assert.isTrue(#plan.effectOperations >= 1, "the ball plan carries capture work")
  Assert.equal(plan.effectOperations[1].kind, "capture", "the ball plan names capture effects")
  local battle = {
    inventories = { party = { quantities = { POKE_BALL = 1 }, revision = 0 } },
    ledger = {},
    round = 1,
    environment = {},
    combatants = { [1] = { hp = 10, maxHp = 30 } },
  }
  local outcome = ItemUse.execute(plan, battle)
  Assert.equal(battle.inventories.party.quantities.POKE_BALL, 0, "the bag throw spends its ball")
  Assert.notNil(outcome.result, "the bag throw returns the capture outcome")
end

-- A landed throw needs every shake check: with the first three draws kind,
-- a kind fourth draw reports three visible shakes and lands the catch,
-- while a hostile fourth draw still reports three visible shakes but breaks
-- free. Both tapes spend exactly four draws.
function T.fourth_shake_check_decides_the_catch_after_three_visible_shakes()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local Context = contextOwner("typed capture environments own the facts each ball reads")
  local attempt = { actor = 1, inventoryId = "party", ball = "POKE_BALL", target = { combatant = 2 } }
  local landedStream = scriptedStream({ 0, 0, 0, 0 })
  local landed =
    Capture.calculate(attempt, Context.forBall("POKE_BALL", targetFacts({ hp = 1 }), wildEnv()), landedStream)
  Assert.isTrue(landed.success, "four kind draws land the catch")
  Assert.equal(landed.shakes, 3, "a landed catch never reports a fourth shake")
  Assert.deepEqual(landedStream:capture(), { used = 4 }, "a landed catch spends all four checks")
  local missedStream = scriptedStream({ 0, 0, 0, 65535 })
  local missed =
    Capture.calculate(attempt, Context.forBall("POKE_BALL", targetFacts({ hp = 1 }), wildEnv()), missedStream)
  Assert.isFalse(missed.success, "a hostile fourth draw breaks free")
  Assert.equal(missed.shakes, 3, "a fourth-check breakout still reports three shakes")
  Assert.deepEqual(missedStream:capture(), { used = 4 }, "a fourth-check breakout spends all four checks")
end

-- Canonical persistent conditions reshape the modified rate (C02):
-- sleep and freeze double it, while burn, paralysis, poison, and bad
-- poison (toxic) add half with integer truncation. The fact carries the
-- canonical condition key; legacy vocabulary maps onto the same law.
function T.canonical_conditions_reshape_capture_odds()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local Context = contextOwner("typed capture environments own the facts each ball reads")
  local attempt = { actor = 1, inventoryId = "party", ball = "POKE_BALL", target = { combatant = 2 } }
  local function oddsFor(status, hp)
    local context = Context.forBall("POKE_BALL", targetFacts({ catchRate = 100, hp = hp, status = status }), wildEnv())
    return Capture.calculate(attempt, context, scriptedStream({ 0, 0, 0, 0 })).odds
  end
  Assert.equal(oddsFor("healthy", 100), 33, "a healthy full-health target stages its plain odds")
  Assert.equal(oddsFor("sleep", 100), 66, "sleep doubles the modified rate")
  Assert.equal(oddsFor("freeze", 100), 66, "freeze doubles the modified rate")
  Assert.equal(oddsFor("burn", 100), 49, "burn adds half with truncation")
  Assert.equal(oddsFor("paralysis", 100), 49, "paralysis adds half with truncation")
  Assert.equal(oddsFor("poison", 100), 49, "poison adds half with truncation")
  Assert.equal(oddsFor("toxic", 100), 49, "bad poison adds half with truncation")
  Assert.equal(oddsFor("asleep", 100), 66, "legacy sleep vocabulary doubles")
  Assert.equal(oddsFor("sleep", 1), 198, "sleep doubles damaged odds")
  Assert.equal(oddsFor("burn", 1), 148, "burn truncates damaged odds")
end

-- Level and Love bonuses stage on the rate before the neutral multiplier:
-- an eightfold bonus on rate 45 clamps to 255, so both balls stage the same
-- odds as a flat 255 rate while a mismatched Love pairing stages no bonus.
function T.apricorn_rate_bonuses_clamp_before_the_neutral_multiplier()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local Context = contextOwner("typed capture environments own the facts each ball reads")
  local levelAttempt = { actor = 1, inventoryId = "party", ball = "LEVEL_BALL", target = { combatant = 2 } }
  local level = Capture.calculate(
    levelAttempt,
    Context.forBall("LEVEL_BALL", targetFacts({ level = 5 }), wildEnv({ attackerLevel = 40 })),
    scriptedStream({ 0, 0, 0, 0 })
  )
  Assert.equal(level.odds, 85, "the eightfold level bonus clamps rate 45 to 255")
  local loveAttempt = { actor = 1, inventoryId = "party", ball = "LOVE_BALL", target = { combatant = 2 } }
  local love = Capture.calculate(
    loveAttempt,
    Context.forBall(
      "LOVE_BALL",
      targetFacts({ species = "PIKACHU", gender = "male" }),
      wildEnv({ attackerSpecies = "PIKACHU", attackerGender = "female" })
    ),
    scriptedStream({ 0, 0, 0, 0 })
  )
  Assert.equal(love.odds, 85, "the love bonus clamps rate 45 to 255")
  local cold = Capture.calculate(
    loveAttempt,
    Context.forBall(
      "LOVE_BALL",
      targetFacts({ species = "PIKACHU", gender = "male" }),
      wildEnv({ attackerSpecies = "PIKACHU", attackerGender = "male" })
    ),
    scriptedStream({ 0, 0, 0, 0 })
  )
  Assert.equal(cold.odds, 15, "a mismatched love pairing stages no bonus")
end

-- Level bonuses compare floored halves and quarters of the attacker level:
-- attacker 5 against target 2 doubles, attacker 4 against target 2 doubles,
-- attacker 8 against target 2 quadruples, and an attacker at or below the
-- target stages no bonus.
function T.level_bonus_odd_attacker_levels_use_integer_floors()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local Context = contextOwner("typed capture environments own the facts each ball reads")
  local attempt = { actor = 1, inventoryId = "party", ball = "LEVEL_BALL", target = { combatant = 2 } }
  local function oddsFor(attackerLevel, targetLevel)
    local context =
      Context.forBall("LEVEL_BALL", targetFacts({ level = targetLevel }), wildEnv({ attackerLevel = attackerLevel }))
    return Capture.calculate(attempt, context, scriptedStream({ 0, 0, 0, 0 })).odds
  end
  Assert.equal(oddsFor(5, 2), 30, "attacker 5 against target 2 doubles")
  Assert.equal(oddsFor(4, 2), 30, "attacker 4 against target 2 doubles")
  Assert.equal(oddsFor(8, 2), 60, "attacker 8 against target 2 quadruples")
  Assert.equal(oddsFor(2, 5), 15, "an attacker at or below the target stages no bonus")
end

-- Safari balls read the staged catch stage: the same target stages low odds
-- at stage 0, neutral odds at stage 6, and high odds at stage 12, while an
-- already staged throw never moves when its source environment changes.
function T.safari_balls_read_the_staged_catch_stage()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local Context = contextOwner("typed capture environments own the facts each ball reads")
  local attempt = { actor = 1, ball = "SAFARI_BALL", target = { combatant = 2 } }
  local function oddsAt(stage)
    local context =
      Context.forBall("SAFARI_BALL", targetFacts(), wildEnv({ mode = "safari", safariCatchRateStage = stage }))
    return Capture.calculate(attempt, context, scriptedStream({ 0, 0, 0, 0 })).odds
  end
  Assert.equal(oddsAt(0), 5, "stage 0 stages the low rate")
  Assert.equal(oddsAt(6), 22, "stage 6 stages the neutral rate")
  Assert.equal(oddsAt(12), 90, "stage 12 stages the high rate")
  -- Safari sits in the standard-ball branch, so the 255 clamp never
  -- applies before its 1.5x multiplier: a rate-255 target at maximum
  -- stage stages 510 odds and catches automatically.
  local overflow = Context.forBall(
    "SAFARI_BALL",
    targetFacts({ catchRate = 255 }),
    wildEnv({ mode = "safari", safariCatchRateStage = 12 })
  )
  local overflowStream = scriptedStream({ 0, 0, 0, 0 })
  local overflowed =
    Capture.calculate({ actor = 1, ball = "SAFARI_BALL", target = { combatant = 2 } }, overflow, overflowStream)
  Assert.equal(overflowed.odds, 510, "the unstaged safari rate crosses 255")
  Assert.isTrue(overflowed.success, "the crossed safari rate catches automatically")
  Assert.deepEqual(overflowStream:capture(), { used = 0 }, "the automatic catch spends no draw")
  local env = wildEnv({ mode = "safari", safariCatchRateStage = 6 })
  local staged = Context.forBall("SAFARI_BALL", targetFacts(), env)
  env.safariCatchRateStage = 12
  Assert.equal(staged.env.safariCatchRateStage, 6, "the staged throw snapshots its stage")
end

-- Early shake failures exit with matching shakes and draws: a hostile
-- first, second, or third check reports zero, one, or two shakes while
-- spending exactly one draw more than the reported shakes.
function T.early_shake_failures_exit_with_matching_shakes_and_draws()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local Context = contextOwner("typed capture environments own the facts each ball reads")
  local attempt = { actor = 1, inventoryId = "party", ball = "POKE_BALL", target = { combatant = 2 } }
  local cases = {
    { tape = { 65535 }, shakes = 0, used = 1 },
    { tape = { 0, 65535 }, shakes = 1, used = 2 },
    { tape = { 0, 0, 65535 }, shakes = 2, used = 3 },
  }
  for _, case in ipairs(cases) do
    local stream = scriptedStream(case.tape)
    local result = Capture.calculate(attempt, Context.forBall("POKE_BALL", targetFacts({ hp = 1 }), wildEnv()), stream)
    Assert.isFalse(result.success, "a hostile check breaks free")
    Assert.equal(result.shakes, case.shakes, "the breakout reports its landed checks")
    Assert.deepEqual(stream:capture(), { used = case.used }, "the breakout spends one draw per check")
  end
end

-- A thrown ball spends its stock once despite four checks: a landed
-- four-check catch leaves zero units and exactly one ledger entry.
function T.a_thrown_ball_spends_its_stock_once_despite_four_checks()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local mon = wildMon(83)
  local battle = wildBattle(mon, "POKE_BALL", 1)
  battle.combatants[2].hp = 1
  battle.combatants[2].maxHp = 100
  local outcome = Capture.execute(wildAttempt("POKE_BALL"), battle, scriptedStream({ 0, 0, 0, 0 }))
  Assert.isTrue(outcome.result.success, "the kind tape lands the catch")
  Assert.equal(outcome.result.shakes, 3, "the landed catch reports three shakes")
  Assert.equal(battle.inventories.party.quantities.POKE_BALL, 0, "the throw spends its ball")
  Assert.equal(#battle.ledger, 1, "the throw records exactly one consumption")
end

-- Safari throws without a staged stage fail before spend or draw: a safari
-- battle missing its format state, or carrying a stage outside 0..12,
-- refuses the throw with the counter and the stream untouched.
function T.safari_throws_without_a_staged_stage_fail_before_spend_or_draw()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local attempt = { actor = 1, ball = "SAFARI_BALL", target = { combatant = 2 } }
  local function safariBattle(formatState)
    return {
      mode = "safari",
      safariBalls = 2,
      formatState = formatState,
      inventories = { party = { quantities = {} } },
      ledger = {},
      round = 1,
      environment = {},
      combatants = { [2] = { mon = { species = "PIKACHU" }, hp = 100, maxHp = 100 } },
    }
  end
  for _, formatState in ipairs({ {}, { safariCatchRateStage = 13, safariRunAttempts = 6 } }) do
    local battle = safariBattle(formatState)
    local stream = scriptedStream({ 0, 0, 0, 0 })
    local ok, err = pcall(Capture.execute, attempt, battle, stream)
    Assert.isFalse(ok, "an unstaged safari throw never executes")
    Assert.isTrue(type(err) == "table" and type(err.code) == "string", "an unstaged throw names its failure")
    Assert.deepEqual(stream:capture(), { used = 0 }, "an unstaged throw spends no draw")
    Assert.equal(battle.safariBalls, 2, "an unstaged throw spends no counter")
    Assert.deepEqual(battle.ledger, {}, "an unstaged throw records no consumption")
  end
end

-- Safari balls name their missing stage instead of guessing: staging
-- without the native stage facts fails, while a staged stage validates.
function T.safari_balls_name_their_missing_stage()
  local Context = contextOwner("typed capture environments own the facts each ball reads")
  local ok, err = pcall(Context.forBall, "SAFARI_BALL", targetFacts(), wildEnv({ mode = "safari" }))
  Assert.isFalse(ok, "a stageless safari throw never stages")
  Assert.isTrue(type(err) == "table" and type(err.code) == "string", "a stageless throw names its failure")
  local staged = Context.forBall("SAFARI_BALL", targetFacts(), wildEnv({ mode = "safari", safariCatchRateStage = 6 }))
  Assert.isTrue(Context.validate(staged), "a staged safari throw validates")
end

-- Retail tutorial throws always catch with no stock spend
-- (battle_controller_player.c ~1755 skips Bag_TakeItem under
-- TRAINER|TUTORIAL, battle_command.c:7185 returns BALL_SHAKE_MAX under
-- TUTORIAL): the lesson succeeds without spending its shake draws or
-- its ball.
function T.tutorial_throws_always_catch_without_stock_or_draws()
  local Capture = captureOwner("throwing, calculating, and settling own captures")
  local mon = wildMon(37)
  local battle = wildBattle(mon, "POKE_BALL", 1)
  battle.tutorial = true
  local stream = scriptedStream({ 0, 0, 0, 0 })
  local outcome = Capture.execute(wildAttempt("POKE_BALL"), battle, stream)
  Assert.isTrue(outcome.result.success, "the lesson throw lands")
  Assert.equal(outcome.result.shakes, Capture.MAX_SHAKES, "the lesson shakes its max")
  Assert.equal(battle.inventories.party.quantities.POKE_BALL, 1, "the lesson spends no ball")
  Assert.deepEqual(battle.ledger, {}, "the lesson ledgers no consumption")
  Assert.deepEqual(stream:capture(), { used = 0 }, "the lesson spends no shake draw")
end

return { tests = T }
