-- Damaging strikes with native secondary effects: ordinary strikes deal
-- staged damage, high-critical strikes roll the raised stage, draining
-- strikes restore half the damage dealt, fixed two-hit strikes land twice,
-- and chance-based status, stage, flinch, confusion, and binding
-- secondaries apply through the same immunity, substitute, and
-- fainted-target gates as the primary condition paths. Chance rolls use
-- the compiled effect chance on the labeled battle stream; special
-- strikers (pay day, brick break, knock off, covet, pluck, false swipe,
-- feint, thunder, blizzard, secret power, tri attack, fangs, hammer arm,
-- self-raising strikes, sport-weakened power, focus energy, flame wheel
-- thaw) follow their move-specific source rules beside the shared body.

local Assert = require("tests.support.Assert")
local SessionFixture = require("libs.battle.tests.session_fixture")
local BattleRng = require("libs.battle.src.gen4.BattleRng")
local BattleState = require("libs.battle.src.BattleState")

local T = {}

local FIXED_SEED = 771626189

---@param behavior string missing owner under test
---@return table the loaded damage family owner
local function damageOwner(behavior)
  return SessionFixture.requirePresent("libs.battle.src.gen4.behaviors.moves.DamageMoves", behavior)
end

---@param benched boolean? true to bench one healthy reserve behind each lead
---@return table live battle state with two healthy combatants over real owners
local function liveState(benched)
  local contracts = SessionFixture.sessionContracts()
  local alphaRoster = { SessionFixture.combatant(1, 11) }
  local betaRoster = { SessionFixture.combatant(2, 23) }
  if benched == true then
    alphaRoster[2] = SessionFixture.combatant(3, 31)
    betaRoster[2] = SessionFixture.combatant(4, 43)
  end
  local scenario = SessionFixture.buildScenario({
    sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
    participants = {
      SessionFixture.participant(1, 1, "scripted", alphaRoster),
      SessionFixture.participant(2, 2, "scripted", betaRoster),
    },
    positions = {
      SessionFixture.position(1, 1, { 1 }, 1),
      SessionFixture.position(2, 2, { 2 }, 2),
    },
    inventories = {},
  })
  return contracts.State.create(contracts.Scenario.validate(scenario))
end

---@param state table live battle state under execution
---@return table genuine mechanics context over that state
local function liveContext(state)
  local Context = SessionFixture.requirePresent(
    "libs.battle.src.BattleContext",
    "the validated mutation surface owns mechanics writes"
  )
  return Context.wrap(state)
end

local chartCache = nil

---@return table<string, unknown> session type chart over the complete native matrix
local function chart()
  if chartCache == nil then
    local ContentBuilder = require("libs.content.src.ContentBuilder")
    local BattleBehaviorBuilder = require("libs.battle.src.BattleBehaviorBuilder")
    local NativeTypeChart = require("libs.battle.src.gen4.NativeTypeChart")
    local Executor = require("libs.battle.src.gen4.HgssSessionExecutor")
    local builder = ContentBuilder.new()
    NativeTypeChart.install(builder, "damage-secondary-tests")
    local behaviors = BattleBehaviorBuilder.new()
    behaviors:registerRuleset(
      Executor.RULESET,
      { key = Executor.RULESET, chart = Executor.RULESET },
      "damage-secondary-tests"
    )
    local BattleContent = require("libs.battle.src.BattleContent")
    local content = BattleContent.new(builder:freeze(), behaviors:freeze())
    chartCache = assert(content:typeChart(Executor.RULESET), "the native chart resolves for the secondary probes")
  end
  return chartCache --[[@as table<string, unknown>]]
end

--- Full strike combat facts for the probe: staged stats travel beside
-- their raw values and signed stages so critical selection resolves.
---@param level integer battle level under the probe
---@param attack integer staged attack under the probe
---@param defense integer staged defense under the probe
---@return table<string, integer> combat facts for the probe frame
local function probeCombat(level, attack, defense)
  return {
    level = level,
    attack = attack,
    defense = defense,
    rawAttack = attack,
    rawDefense = defense,
    attackStage = 0,
    defenseStage = 0,
  }
end

---@param moveKey string strike identity under the probe
---@param overrides table<string, unknown>|nil move-fact overrides for the probe
---@return table<string, table<string, unknown>> compiled-shaped facts for the probe
local function moveFacts(moveKey, overrides)
  local facts = {
    power = 40,
    accuracy = 100,
    category = "physical",
    moveType = "normal",
    effectChance = 0,
    flags = { flinchEligible = false },
  }
  for key, value in pairs(overrides or {}) do
    facts[key] = value
  end
  return { [moveKey] = facts }
end

---@param moveKey string strike identity under execution
---@param facts table<string, table<string, unknown>> compiled-shaped move facts
---@param seed integer fixed seed for the probe stream
---@param extra table<string, unknown>|nil extra frame inputs for the probe
---@return table terminal execution step plus observed health and context
local function runStrike(moveKey, facts, seed, extra)
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState()
  local ctx = liveContext(state)
  local beforeUser = ctx:damage(1, 0, { kind = "probe" }).before
  local beforeFoe = ctx:damage(2, 0, { kind = "probe" }).before
  local inputs = {
    actionId = 901,
    actor = { combatant = 1 },
    requestedMove = moveKey,
    executingMove = moveKey,
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = moveKey, pp = 10, ppUps = 0 } },
    moveFacts = facts,
    combat = probeCombat(50, 120, 90),
    burned = false,
    guts = false,
    weather = "none",
    weatherSuppressed = false,
    abilities = { user = "NONE", foe = "NONE" },
    attackerTypes = { "normal" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(seed),
  }
  for key, value in pairs(extra or {}) do
    if key ~= "setup" then
      inputs[key] = value
    end
  end
  if extra ~= nil and type(extra.setup) == "function" then
    extra.setup(ctx)
  end
  local node = Execution.start(inputs)
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  assert(finished.kind == "complete" and finished.frame == nil, "the strike settles")
  return {
    outcome = finished,
    dealt = beforeFoe - ctx:damage(2, 0, { kind = "probe" }).before,
    restored = ctx:damage(1, 0, { kind = "probe" }).before - beforeUser,
    ctx = ctx,
    state = state,
    stream = inputs.stream,
  }
end

-- Ordinary trainer strikes resolve staged damage through the shared
-- striker instead of the missing-behavior fallback.
function T.ordinary_strikes_deal_staged_damage()
  damageOwner("ordinary strikes own their shared striker")
  local probe = runStrike("SCRATCH", moveFacts("SCRATCH", { power = 40 }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "the ordinary strike connects")
  Assert.isTrue(probe.dealt --[[@as integer]] > 0, "the ordinary strike deals staged damage")
end

function T.focus_band_rolls_on_nonlethal_body_damage()
  local stream = BattleRng.new(FIXED_SEED)
  local probe = runStrike("SCRATCH", moveFacts("SCRATCH", { power = 1 }), FIXED_SEED, {
    stream = stream,
    setup = function(ctx)
      ctx:setHeldItem(2, "FOCUS_BAND")
    end,
  })
  Assert.isTrue(probe.dealt > 0, "the body takes ordinary nonlethal damage")
  Assert.equal(stream:capture().calls, 4, "Focus Band consumes its check after the body damage roll")
end

function T.charge_uses_hidden_powers_resolved_electric_type_and_power()
  local facts = moveFacts("HIDDEN_POWER", { power = 30, accuracy = 100, category = "special", moveType = "normal" })
  local ivs = { hp = 1, attack = 1, defense = 1, speed = 1, specialAttack = 0, specialDefense = 1 }
  local plain = runStrike("HIDDEN_POWER", facts, FIXED_SEED, { userIvs = ivs })
  local charged = runStrike("HIDDEN_POWER", facts, FIXED_SEED, { userIvs = ivs, chargeBoost = true })
  Assert.isTrue(charged.dealt > plain.dealt, "Charge doubles Hidden Power after its electric type and power resolve")
  local compiledElectric =
    moveFacts("THUNDERBOLT", { power = 30, accuracy = 100, category = "special", moveType = "electric" })
  local normalized = runStrike("THUNDERBOLT", compiledElectric, FIXED_SEED, {
    abilities = { user = "NORMALIZE", foe = "NONE" },
  })
  local normalizedCharged = runStrike("THUNDERBOLT", compiledElectric, FIXED_SEED, {
    abilities = { user = "NORMALIZE", foe = "NONE" },
    chargeBoost = true,
  })
  Assert.equal(normalizedCharged.dealt, normalized.dealt, "Normalize prevents Charge on an effectively Normal move")
end

function T.flower_gift_follows_held_raw_stat_modifiers()
  local facts = moveFacts("TACKLE", { power = 23, accuracy = 100, category = "physical", moveType = "normal" })
  local rawCombat = {
    level = 50,
    attack = 101,
    defense = 90,
    rawAttack = 101,
    rawDefense = 90,
    attackStage = 0,
    defenseStage = 0,
    partnerAbilities = { user = { "FLOWER_GIFT" }, foe = {} },
  }
  local withModifiers = runStrike("TACKLE", facts, FIXED_SEED, {
    heldItem = "THICK_CLUB",
    userSpecies = "MAROWAK",
    weather = "sun",
    combat = rawCombat,
  })
  local expected = runStrike("TACKLE", facts, FIXED_SEED, {
    combat = {
      level = 50,
      attack = 303,
      defense = 90,
      rawAttack = 303,
      rawDefense = 90,
      attackStage = 0,
      defenseStage = 0,
    },
  })
  Assert.equal(
    withModifiers.dealt,
    expected.dealt,
    "floor(101 * 2 * 1.5) supplies raw Attack 303 at a distinguishing damage boundary"
  )
end

function T.hyper_voice_deals_ordinary_staged_damage()
  damageOwner("ordinary strikes own their shared striker")
  local probe = runStrike("HYPER_VOICE", moveFacts("HYPER_VOICE", { power = 90 }), FIXED_SEED)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "Hyper Voice connects")
  Assert.isTrue(probe.dealt --[[@as integer]] > 0, "Hyper Voice deals staged damage")
end

function T.crush_grip_uses_the_targets_current_health_ratio()
  damageOwner("Crush Grip scales power from current defender health")
  local probe = runStrike("CRUSH_GRIP", moveFacts("CRUSH_GRIP", { power = 1 }), FIXED_SEED)
  Assert.equal((probe.outcome --[[@as table<string, unknown>]]).result, "hit", "Crush Grip connects")
  Assert.isTrue(probe.dealt --[[@as integer]] > 0, "Crush Grip deals scaled damage")
end

function T.psycho_boost_lowers_its_users_special_attack_after_a_hit()
  damageOwner("Psycho Boost owns its guaranteed self stage effect")
  local probe = runStrike("PSYCHO_BOOST", moveFacts("PSYCHO_BOOST", { power = 1, effectChance = 100 }), FIXED_SEED, {
    combat = probeCombat(5, 16, 16),
  })
  Assert.equal((probe.outcome --[[@as table<string, unknown>]]).result, "hit", "Psycho Boost connects")
  Assert.equal(
    probe.ctx:entryOf(1).stages.specialAttack,
    -2,
    "Psycho Boost drops Special Attack two stages (actual "
      .. tostring(probe.ctx:entryOf(1).stages.specialAttack)
      .. ")"
  )
end

function T.smelling_salt_doubles_against_paralysis_and_cures_on_hit()
  damageOwner("Smelling Salt owns its paralysis power and cure rule")
  local normal = runStrike("SMELLING_SALT", moveFacts("SMELLING_SALT", { power = 20 }), FIXED_SEED)
  local paralyzed = runStrike("SMELLING_SALT", moveFacts("SMELLING_SALT", { power = 20 }), FIXED_SEED, {
    setup = function(ctx)
      ctx:applyStatus(2, "paralysis", {}, { kind = "test" })
    end,
  })
  Assert.isTrue(paralyzed.dealt --[[@as integer]] > normal.dealt --[[@as integer]], "paralysis doubles the strike")
  Assert.equal(paralyzed.ctx:statusOf(2), nil, "a successful hit cures paralysis")
end

function T.secret_power_uses_the_native_terrain_secondary_table()
  damageOwner("Secret Power selects its secondary from HGSS battle terrain")
  local grass = runStrike(
    "SECRET_POWER",
    moveFacts("SECRET_POWER", { power = 1, effectChance = 100 }),
    FIXED_SEED,
    { terrain = "grass", combat = probeCombat(5, 16, 16) }
  )
  Assert.equal((grass.outcome --[[@as table<string, unknown>]]).result, "hit", "Secret Power connects")
  Assert.isTrue(grass.dealt --[[@as integer]] > 0, "Secret Power damages the target")
  Assert.equal(
    grass.ctx:statusOf(2),
    "sleep",
    "grass terrain puts the target to sleep (actual " .. tostring(grass.ctx:statusOf(2)) .. ")"
  )

  local water = runStrike(
    "SECRET_POWER",
    moveFacts("SECRET_POWER", { power = 1, effectChance = 100 }),
    FIXED_SEED,
    { terrain = "water", combat = probeCombat(5, 16, 16) }
  )
  Assert.equal(water.ctx:entryOf(2).stages.attack, -1, "water terrain lowers the target's Attack")
end

function T.trump_card_uses_remaining_pp_power_table()
  damageOwner("Trump Card selects its power from remaining PP")
  local spent = runStrike("TRUMP_CARD", moveFacts("TRUMP_CARD", { power = 1 }), FIXED_SEED, {
    moves = { { move = "TRUMP_CARD", pp = 5, ppUps = 0 } },
    combat = probeCombat(5, 16, 16),
  })
  local lowPp = runStrike("TRUMP_CARD", moveFacts("TRUMP_CARD", { power = 1 }), FIXED_SEED, {
    moves = { { move = "TRUMP_CARD", pp = 1, ppUps = 0 } },
    combat = probeCombat(5, 16, 16),
  })
  Assert.isTrue(
    lowPp.dealt --[[@as integer]] > spent.dealt --[[@as integer]],
    "lower remaining PP increases Trump Card power"
  )
end

function T.psywave_uses_the_source_random_level_damage_range()
  damageOwner("Psywave owns its random level-scaled damage range")
  local probe = runStrike("PSYWAVE", moveFacts("PSYWAVE", { power = 1 }), FIXED_SEED, {
    combat = probeCombat(50, 16, 16),
  })
  Assert.equal((probe.outcome --[[@as table<string, unknown>]]).result, "hit", "Psywave connects")
  Assert.isTrue(probe.dealt --[[@as integer]] >= 25, "Psywave deals at least half the user level")
  Assert.isTrue(probe.dealt --[[@as integer]] <= 75, "Psywave deals at most one-and-a-half times the user level")
end

function T.judgment_takes_its_element_from_the_held_plate()
  damageOwner("Judgment resolves a semantic plate type")
  local normal = runStrike("JUDGMENT", moveFacts("JUDGMENT", { power = 40 }), FIXED_SEED, {
    combat = probeCombat(5, 16, 16),
    defenderTypes = { [2] = { "grass" } },
  })
  local plated = runStrike("JUDGMENT", moveFacts("JUDGMENT", { power = 40 }), FIXED_SEED, {
    combat = probeCombat(5, 16, 16),
    heldItem = "FLAME_PLATE",
    defenderTypes = { [2] = { "grass" } },
  })
  Assert.isTrue(
    plated.dealt --[[@as integer]] > normal.dealt --[[@as integer]],
    "the Flame Plate makes Judgment fire type"
  )
end

function T.punishment_scales_with_all_positive_defender_stages()
  damageOwner("Punishment scales from the native seven non-HP stat stages")
  local plain = runStrike("PUNISHMENT", moveFacts("PUNISHMENT", { power = 1, accuracy = 0 }), FIXED_SEED, {
    combat = probeCombat(5, 16, 16),
  })
  local boosted = runStrike("PUNISHMENT", moveFacts("PUNISHMENT", { power = 1, accuracy = 0 }), FIXED_SEED, {
    combat = probeCombat(5, 16, 16),
    setup = function(ctx)
      for _, stat in ipairs({ "attack", "defense", "speed", "specialAttack", "specialDefense", "accuracy", "evasion" }) do
        ctx:changeStage(2, stat, 6, { kind = "test" })
      end
    end,
  })
  Assert.isTrue(
    boosted.dealt --[[@as integer]] > plain.dealt --[[@as integer]],
    "boosts raise Punishment power (plain " .. tostring(plain.dealt) .. ", boosted " .. tostring(boosted.dealt) .. ")"
  )
end

function T.metal_burst_returns_one_and_a_half_times_last_any_damage()
  damageOwner("Metal Burst reads the last damage and attacker")
  local probe = runStrike("METAL_BURST", moveFacts("METAL_BURST", { power = 1 }), FIXED_SEED, {
    duel = {
      foeActed = false,
      foeHurt = false,
      userHurt = true,
      revengeAny = { attacker = 2, amount = 8 },
      followMeTarget = false,
    },
  })
  Assert.equal((probe.outcome --[[@as table<string, unknown>]]).result, "hit", "Metal Burst connects")
  Assert.equal(probe.dealt, 12, "Metal Burst deals 150 percent of the last hit")
  local normalized = runStrike("METAL_BURST", moveFacts("METAL_BURST", { power = 1 }), FIXED_SEED, {
    abilities = { user = "NORMALIZE", foe = "NONE" },
    defenderTypes = { [2] = { "ghost" } },
    duel = {
      foeActed = false,
      foeHurt = false,
      userHurt = true,
      revengeAny = { attacker = 2, amount = 8 },
      followMeTarget = false,
    },
  })
  Assert.equal(normalized.dealt, 0, "Metal Burst preserves the effective Normal immunity against Ghost")
  local empty = runStrike("METAL_BURST", moveFacts("METAL_BURST", { power = 1 }), FIXED_SEED, {
    duel = {
      foeActed = false,
      foeHurt = false,
      userHurt = false,
      revengeAny = false,
      followMeTarget = false,
    },
  })
  Assert.equal(
    (empty.outcome --[[@as table<string, unknown>]]).result,
    "failed",
    "Metal Burst fails without prior damage"
  )
end

function T.sky_uppercut_bypasses_fly_and_bounce_inaccuracy_state()
  damageOwner("Sky Uppercut reads Fly/Bounce semi-invulnerability")
  local targetFacts = { [2] = { semiInvulnerable = "fly" } }
  local ordinary = runStrike("TACKLE", moveFacts("TACKLE", { power = 40 }), FIXED_SEED, {
    targetFacts = targetFacts,
  })
  local probe = runStrike("SKY_UPPERCUT", moveFacts("SKY_UPPERCUT", { power = 40 }), FIXED_SEED, {
    targetFacts = targetFacts,
  })
  Assert.equal(
    (ordinary.outcome --[[@as table<string, unknown>]]).result,
    "missed",
    "ordinary strikes miss a flying target"
  )
  Assert.equal((probe.outcome --[[@as table<string, unknown>]]).result, "hit", "Sky Uppercut hits a flying target")
end

function T.rock_wrecker_recharges_only_after_connecting()
  damageOwner("Rock Wrecker owns its post-hit recharge marker")
  local hit = runStrike("ROCK_WRECKER", moveFacts("ROCK_WRECKER", { power = 40 }), FIXED_SEED)
  Assert.equal((hit.outcome --[[@as table<string, unknown>]]).result, "hit", "Rock Wrecker connects")
  Assert.isTrue(hit.ctx:hasBattleEffect(1, "recharge"), "a connecting Rock Wrecker requires recharge")

  local missed = runStrike("ROCK_WRECKER", moveFacts("ROCK_WRECKER", { power = 40 }), FIXED_SEED, {
    targetFacts = { [2] = { semiInvulnerable = "dig" } },
  })
  Assert.equal((missed.outcome --[[@as table<string, unknown>]]).result, "missed", "Rock Wrecker misses Dig")
  Assert.isFalse(missed.ctx:hasBattleEffect(1, "recharge"), "a miss does not require recharge")
end

function T.bide_starts_its_damage_storage_turn()
  damageOwner("Bide starts a one-turn active storage effect")
  local probe = runStrike("BIDE", moveFacts("BIDE", { power = 1 }), FIXED_SEED)
  Assert.equal((probe.outcome --[[@as table<string, unknown>]]).result, "hit", "Bide starts")
  Assert.isTrue(probe.ctx:hasBattleEffect(1, "bide"), "Bide records its active storage state")
  local uses = 0
  for _, event in
    ipairs(probe.state.outbox --[[@as table<integer, unknown>]])
  do
    local record = event --[[@as table<string, unknown>]]
    local cause = record.cause --[[@as table<string, unknown>]]
    if record.kind == "move-used" and cause.key == "BIDE" then
      uses = uses + 1
    end
  end
  Assert.equal(uses, 1, "Bide emits one successful move-used event")
end

function T.new_flinch_strikes_apply_their_compiled_secondary()
  damageOwner("flinch secondaries own their volatile mark")
  for _, key in ipairs({ "IRON_HEAD", "NEEDLE_ARM", "ROLLING_KICK" }) do
    local probe = runStrike(key, moveFacts(key, { power = 40, effectChance = 100 }), FIXED_SEED, {
      combat = probeCombat(5, 16, 16),
    })
    local outcome = probe.outcome --[[@as table<string, unknown>]]
    Assert.equal(outcome.result, "hit", key .. " connects")
    Assert.isTrue(probe.ctx:hasBattleEffect(2, "flinch"), key .. " applies flinch")
  end
end

function T.new_status_and_stage_secondaries_match_their_native_effects()
  local cases = {
    { key = "POISON_TAIL", status = "poison" },
    { key = "POWDER_SNOW", status = "freeze" },
    { key = "SACRED_FIRE", status = "burn" },
    { key = "LUSTER_PURGE", stat = "specialDefense", delta = -1 },
    { key = "MIST_BALL", stat = "specialAttack", delta = -1 },
    { key = "ROCK_SMASH", stat = "defense", delta = -1 },
    { key = "SEED_FLARE", stat = "specialDefense", delta = -2 },
  }
  for _, case in ipairs(cases) do
    local probe = runStrike(case.key, moveFacts(case.key, { power = 40, effectChance = 100 }), FIXED_SEED, {
      combat = probeCombat(5, 16, 16),
    })
    local outcome = probe.outcome --[[@as table<string, unknown>]]
    Assert.equal(outcome.result, "hit", case.key .. " connects")
    if case.status ~= nil then
      Assert.equal(probe.ctx:statusOf(2), case.status, case.key .. " applies its status")
    else
      Assert.equal(
        probe.ctx:entryOf(2).stages[
          case.stat --[[@as string]]
        ],
        case.delta,
        case.key .. " applies its native stage change"
      )
    end
  end
end

function T.new_volatile_strikes_apply_confusion_and_binding()
  for _, case in ipairs({ { key = "ROCK_CLIMB", volatile = "confusion" }, { key = "MAGMA_STORM", volatile = "bind" } }) do
    local probe = runStrike(case.key, moveFacts(case.key, { power = 40, effectChance = 100 }), FIXED_SEED, {
      combat = probeCombat(5, 16, 16),
    })
    local outcome = probe.outcome --[[@as table<string, unknown>]]
    Assert.equal(outcome.result, "hit", case.key .. " connects")
    Assert.isTrue(probe.ctx:hasBattleEffect(2, case.volatile), case.key .. " applies its volatile")
  end
end

-- High-critical strikes roll the raised native stage: with a stream draw
-- that lands the raised-only remainder window (a multiple of 8 that is
-- not a multiple of 16), the raised strike crits where the ordinary
-- strike on the same stream does not.
function T.high_critical_strikes_roll_the_raised_stage()
  damageOwner("raised strikes own their critical stage")
  local seed = nil
  for candidate = 1, 500 do
    local probe = BattleRng.new(candidate)
    local draw = probe:nextU16("critical_check", { kind = "probe" })
    if draw % 8 == 0 and draw % 16 ~= 0 then
      seed = candidate
      break
    end
  end
  Assert.notNil(seed, "a draw inside the raised-only window exists")
  local weakCombat = { combat = probeCombat(5, 16, 16) }
  local slash = runStrike("SLASH", moveFacts("SLASH", { power = 70 }), seed --[[@as integer]], weakCombat)
  local slashOutcome = slash.outcome --[[@as table<string, unknown>]]
  Assert.equal(slashOutcome.result, "hit", "the raised strike connects")
  local tackle = runStrike("TACKLE", moveFacts("TACKLE", { power = 70 }), seed --[[@as integer]], weakCombat)
  local tackleOutcome = tackle.outcome --[[@as table<string, unknown>]]
  Assert.equal(tackleOutcome.result, "hit", "the ordinary strike connects on the same stream")
  Assert.isTrue(
    slash.dealt --[[@as integer]] > tackle.dealt --[[@as integer]],
    "the raised stage crits where the base stage does not"
  )
end

-- Draining strikes restore half the damage dealt, rounded down.
function T.draining_strikes_restore_half_the_damage_dealt()
  damageOwner("draining strikes own their recovery")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState()
  local ctx = liveContext(state)
  ctx:damage(1, 20, { kind = "probe" })
  local beforeUser = ctx:damage(1, 0, { kind = "probe" }).before
  local beforeFoe = ctx:damage(2, 0, { kind = "probe" }).before
  local facts = moveFacts("MEGA_DRAIN", { power = 40, category = "special", moveType = "grass" })
  local node = Execution.start({
    actionId = 903,
    actor = { combatant = 1 },
    requestedMove = "MEGA_DRAIN",
    executingMove = "MEGA_DRAIN",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "MEGA_DRAIN", pp = 10, ppUps = 0 } },
    moveFacts = facts,
    combat = probeCombat(50, 120, 90),
    burned = false,
    guts = false,
    weather = "none",
    weatherSuppressed = false,
    abilities = { user = "NONE", foe = "NONE" },
    attackerTypes = { "grass" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(FIXED_SEED),
  })
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  Assert.equal(finished.result, "hit", "the draining strike connects")
  local dealt = beforeFoe - ctx:damage(2, 0, { kind = "probe" }).before
  local restored = ctx:damage(1, 0, { kind = "probe" }).before - beforeUser
  Assert.isTrue(dealt > 0, "the draining strike deals damage")
  Assert.equal(restored, math.floor(dealt / 2), "the draining strike restores half the damage dealt")
end

-- Burn secondaries roll the compiled chance: a seed inside the burn
-- window burns, a seed outside it does not, and fire defenders never
-- burn.
function T.burn_secondaries_roll_the_compiled_chance()
  damageOwner("burn secondaries own their chance roll")
  local burnSeed = nil
  for candidate = 1, 500 do
    local probe = BattleRng.new(candidate)
    probe:nextU16("critical_check", { kind = "probe" })
    probe:nextU16("damage_roll", { kind = "probe" })
    probe:nextU16("accuracy_check", { kind = "probe" })
    local draw = probe:nextU16("secondary_effect", { kind = "probe" }) % 100
    if draw < 10 then
      burnSeed = candidate
      break
    end
  end
  Assert.notNil(burnSeed, "a draw inside the burn window exists")
  local probe = runStrike(
    "EMBER",
    moveFacts("EMBER", { power = 40, category = "special", moveType = "fire", effectChance = 10 }),
    burnSeed --[[@as integer]],
    { combat = probeCombat(5, 16, 16) }
  )
  local probeOutcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(probeOutcome.result, "hit", "the burning strike connects")
  local ctx = probe.ctx
  local mon = nil
  do
    local BattleState =
      SessionFixture.requirePresent("libs.battle.src.BattleState", "private battle data owns reference invariants")
    mon = BattleState.combatant(probe.state, 2).mon --[[@as table<string, unknown>]]
  end
  local effects = (mon.condition --[[@as table<string, unknown>]]).effects --[[@as table<integer, unknown>]]
  Assert.equal(#effects, 1, "the burn window applies the burn")
  Assert.equal((effects[1] --[[@as table<string, unknown>]]).key, "burn", "the applied condition is the burn")
end

---@param state table live battle state under inspection
---@param key string volatile identity under the lookup
---@return table<string, unknown>? detached first matching instance
local function findInstance(state, key)
  local bag = state.effectBag --[[@as table<string, unknown>]]
  local capture = bag.capture --[[@as fun(self: table<string, unknown>): table<integer, table<string, unknown>>]]
  for _, record in ipairs(capture(bag)) do
    if
      (record --[[@as table<string, unknown>]]).key == key
    then
      return record --[[@as table<string, unknown>]]
    end
  end
  return nil
end

-- Drops a labeled draw until the value falls under the window.
---@param seed integer starting seed for the hunt
---@param window integer exclusive upper bound for the secondary roll
---@return integer a seed whose secondary roll lands inside the window
local function seedInWindow(seed, window)
  for candidate = seed, seed + 500 do
    local probe = BattleRng.new(candidate)
    probe:nextU16("critical_check", { kind = "probe" })
    probe:nextU16("damage_roll", { kind = "probe" })
    probe:nextU16("accuracy_check", { kind = "probe" })
    if probe:nextU16("secondary_effect", { kind = "probe" }) % 100 < window then
      return candidate
    end
  end
  error("no seed inside the secondary window", 0)
end

-- Stage secondaries move one stage on their compiled chance and stay
-- silent at the clamp: acid drops special defense, while a marked
-- substitute absorbs the drop without failing the strike.
function T.stage_secondaries_move_one_stage_through_the_clamp()
  damageOwner("stage secondaries own their clamped deltas")
  local probe = runStrike(
    "ACID",
    moveFacts("ACID", { power = 40, category = "special", moveType = "poison", effectChance = 10 }),
    seedInWindow(FIXED_SEED, 10),
    { combat = probeCombat(5, 16, 16) }
  )
  local probeOutcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(probeOutcome.result, "hit", "the dropping strike connects")
  local ctx = probe.ctx
  Assert.equal(ctx:entryOf(2).stages.specialDefense, -1, "the drop applies on its chance")
end

-- Flinch secondaries mark before-action presence for the turn.
function T.flinch_secondaries_mark_before_action_presence()
  damageOwner("flinch secondaries own their volatile mark")
  local probe = runStrike(
    "BITE",
    moveFacts("BITE", { power = 60, effectChance = 30 }),
    seedInWindow(FIXED_SEED, 30),
    { combat = probeCombat(5, 16, 16) }
  )
  local probeOutcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(probeOutcome.result, "hit", "the flinching strike connects")
  Assert.isTrue(probe.ctx:hasBattleEffect(2, "flinch"), "the flinch mark lands on the defender")
end

-- Confusion secondaries root a two-to-five-turn volatile.
function T.confusion_secondaries_root_a_counted_volatile()
  damageOwner("confusion secondaries own their countdown")
  local probe = runStrike(
    "DYNAMIC_PUNCH",
    moveFacts("DYNAMIC_PUNCH", { power = 100, accuracy = 100, effectChance = 100 }),
    FIXED_SEED,
    { combat = probeCombat(5, 16, 16) }
  )
  local probeOutcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(probeOutcome.result, "hit", "the confusing strike connects")
  local instance = findInstance(probe.state, "confusion")
  Assert.notNil(instance, "the confusion volatile lands on the defender")
  local turns = (instance --[[@as table<string, unknown>]])
    .state --[[@as table<string, unknown>]]
    .turns
  Assert.isTrue(turns >= 2 and turns <= 5, "the confusion countdown spans two to five turns")
end

-- Binding strikes trap for three plus zero-to-three turns.
function T.binding_strikes_trap_with_a_countdown()
  damageOwner("binding strikes own their trap countdown")
  local probe = runStrike(
    "WRAP",
    moveFacts("WRAP", { power = 15, accuracy = 85, effectChance = 0 }),
    FIXED_SEED,
    { combat = probeCombat(5, 16, 16) }
  )
  local probeOutcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(probeOutcome.result, "hit", "the binding strike connects")
  local instance = findInstance(probe.state, "bind")
  Assert.notNil(instance, "the binding volatile lands on the defender")
  local turns = (instance --[[@as table<string, unknown>]])
    .state --[[@as table<string, unknown>]]
    .turns
  Assert.isTrue(turns >= 3 and turns <= 6, "the binding countdown spans three to six turns")
end

-- Fixed two-hit strikes apply staged damage per hit.
function T.fixed_two_hit_strikes_land_twice()
  damageOwner("fixed multi-hit strikes own their hit count")
  local probe = runStrike(
    "DOUBLE_KICK",
    moveFacts("DOUBLE_KICK", { power = 30, accuracy = 100 }),
    FIXED_SEED,
    { combat = probeCombat(5, 16, 16) }
  )
  local probeOutcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(probeOutcome.result, "hit", "the two-hit strike connects")
  local single = runStrike(
    "TACKLE",
    moveFacts("TACKLE", { power = 30, accuracy = 100 }),
    FIXED_SEED,
    { combat = probeCombat(5, 16, 16) }
  )
  Assert.isTrue(
    probe.dealt --[[@as integer]] >= single.dealt --[[@as integer]],
    "two hits deal at least the single-hit damage"
  )
end

-- False Swipe never takes the last health point.
function T.false_swipe_leaves_one_health()
  damageOwner("false swipe owns its survival cap")
  local probe = runStrike(
    "FALSE_SWIPE",
    moveFacts("FALSE_SWIPE", { power = 40, accuracy = 100 }),
    FIXED_SEED,
    { combat = probeCombat(50, 120, 90) }
  )
  local probeOutcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(probeOutcome.result, "hit", "false swipe connects")
  local left = probe.ctx:damage(2, 0, { kind = "probe" }).before
  Assert.equal(left, 1, "false swipe leaves exactly one health point")
end

-- Pay Day scatters five coins per user level on a connecting strike.
function T.pay_day_scatters_five_coins_per_level()
  damageOwner("pay day owns its scatter")
  local probe = runStrike(
    "PAY_DAY",
    moveFacts("PAY_DAY", { power = 40, accuracy = 100 }),
    FIXED_SEED,
    { combat = probeCombat(12, 30, 30) }
  )
  local probeOutcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(probeOutcome.result, "hit", "pay day connects")
  Assert.equal(probeOutcome.payday, 60, "pay day scatters five coins per level")
end

-- Brick Break drops the defender side screens after landing.
function T.brick_break_drops_the_defender_screens()
  damageOwner("brick break owns its screen removal")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local NativeEffectHandlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for typed battle-local writes"
  )
  local state = liveState()
  local ctx = liveContext(state)
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("reflect"),
    { kind = "side", side = 2 },
    { kind = "move", combatant = 2 },
    { version = 1, turns = 5 }
  )
  Assert.isTrue(ctx:hasBattleEffect(2, "reflect"), "the screen starts raised")
  local facts = moveFacts("BRICK_BREAK", { power = 75, accuracy = 100, category = "physical", moveType = "fighting" })
  local node = Execution.start({
    actionId = 904,
    actor = { combatant = 1 },
    requestedMove = "BRICK_BREAK",
    executingMove = "BRICK_BREAK",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "BRICK_BREAK", pp = 10, ppUps = 0 } },
    moveFacts = facts,
    combat = probeCombat(5, 16, 16),
    burned = false,
    guts = false,
    weather = "none",
    weatherSuppressed = false,
    abilities = { user = "NONE", foe = "NONE" },
    attackerTypes = { "fighting" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(FIXED_SEED),
  })
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  Assert.equal(finished.result, "hit", "brick break connects")
  Assert.isFalse(ctx:hasBattleEffect(2, "reflect"), "brick break drops the screen")
end

-- Brick Break branches its strike moment on the screens standing
-- before the blow: raised screens freeze the broken branch, clear
-- sides keep the default branch, and either way one strike plays.
function T.brick_break_branches_on_the_screens_before_the_blow()
  damageOwner("brick break owns its screen branch")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local NativeEffectHandlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for typed battle-local writes"
  )
  for _, screened in ipairs({ true, false }) do
    local state = liveState()
    local ctx = liveContext(state)
    if screened then
      ctx:addBattleEffect(
        NativeEffectHandlers.definitionFor("lightscreen"),
        { kind = "side", side = 2 },
        { kind = "move", combatant = 2 },
        { version = 1, turns = 5 }
      )
    end
    local facts = moveFacts(
      "BRICK_BREAK",
      { power = 75, accuracy = 100, category = "physical", moveType = "fighting" }
    )
    local node = Execution.start({
      actionId = 904,
      actor = { combatant = 1 },
      requestedMove = "BRICK_BREAK",
      executingMove = "BRICK_BREAK",
      ppOwnerSlot = 0,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "BRICK_BREAK", pp = 10, ppUps = 0 } },
      moveFacts = facts,
      combat = probeCombat(5, 16, 16),
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      abilities = { user = "NONE", foe = "NONE" },
      attackerTypes = { "fighting" },
      defenderTypes = { [2] = { "normal" } },
      typeChart = chart(),
      friendship = 255,
      stream = BattleRng.new(FIXED_SEED),
    })
    for _ = 1, 8 do
      node = Execution.step(ctx, node)
      local record = node --[[@as table<string, unknown>]]
      if record.kind == "complete" and record.frame == nil then
        break
      end
    end
    local finished = node --[[@as table<string, unknown>]]
    Assert.equal(finished.result, "hit", "brick break connects")
    local branches = {}
    for _, event in ipairs(state.outbox) do
      local record = event --[[@as table<string, unknown>]]
      local presentation = record.presentation
      if record.kind == "struck" and type(presentation) == "table" and type(presentation.execution) == "table" then
        branches[#branches + 1] = presentation.execution.branch
      end
    end
    Assert.deepEqual(
      branches,
      screened and { "screens-broken" } or { "default" },
      screened and "raised screens freeze the broken branch" or "clear sides keep the default branch"
    )
  end
end

-- Item-taking strikes record their ordered intent after landing.
function T.item_taking_strikes_record_their_intent()
  damageOwner("item-taking strikes own their intent")
  for _, case in ipairs({
    { move = "KNOCK_OFF", mode = "remove" },
    { move = "COVET", mode = "steal" },
    { move = "PLUCK", mode = "eat" },
    { move = "THIEF", mode = "steal" },
  }) do
    local entry = case --[[@as table<string, string>]]
    local Execution = SessionFixture.requirePresent(
      "libs.battle.src.gen4.MoveExecution",
      "the shared move continuation owns native hit progression"
    )
    local state = liveState()
    local ctx = liveContext(state)
    local heldItem = entry.mode == "eat" and "SITRUS_BERRY" or "LEFTOVERS"
    ctx:setHeldItem(2, heldItem)
    local facts = moveFacts(entry.move, { power = 40, accuracy = 100 })
    local node = Execution.start({
      actionId = 905,
      actor = { combatant = 1 },
      requestedMove = entry.move,
      executingMove = entry.move,
      ppOwnerSlot = 0,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = entry.move, pp = 10, ppUps = 0 } },
      moveFacts = facts,
      itemFacts = {
        LEFTOVERS = { pocket = "items", fling = { effect = 0, power = 10 } },
        SITRUS_BERRY = { pocket = "berries", fling = { effect = 0, power = 10 } },
      },
      itemTransferAllowed = true,
      combat = probeCombat(5, 16, 16),
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      abilities = { user = "NONE", foe = "NONE" },
      attackerTypes = { "normal" },
      defenderTypes = { [2] = { "normal" } },
      typeChart = chart(),
      friendship = 255,
      stream = BattleRng.new(FIXED_SEED),
    })
    local intents = {}
    local intentFacts = {}
    for _ = 1, 8 do
      node = Execution.step(ctx, node)
      local record = node --[[@as table<string, unknown>]]
      if record.kind == "complete" and record.frame == nil then
        break
      end
    end
    local finished = node --[[@as table<string, unknown>]]
    Assert.equal(finished.result, "hit", entry.move .. " connects")
    for _, event in
      ipairs(state.outbox --[[@as table<integer, unknown>]])
    do
      local payload = event --[[@as table<string, unknown>]]
      if payload.kind == "item-intent" then
        intents[#intents + 1] = payload.payload
        intentFacts[#intentFacts + 1] = payload.presentation
      end
    end
    Assert.equal(#intents, 1, entry.move .. " records one item intent")
    Assert.equal((intents[1] --[[@as table<string, unknown>]]).mode, entry.mode, entry.move .. " names its operation")
    local intentExecution = type(intentFacts[1]) == "table" and intentFacts[1].execution or nil
    if entry.mode == "steal" then
      Assert.isTrue(type(intentExecution) == "table", entry.move .. " carries its transfer moment")
      Assert.equal(intentExecution.moment, "transfer-complete", entry.move .. " names the transfer moment")
      Assert.equal(intentExecution.branch, "default", entry.move .. " transfers on the default branch")
      Assert.equal(intentExecution.executedMove, entry.move, entry.move .. " replays its own animation")
      Assert.equal(intentExecution.attacker.combatant, 1, entry.move .. " replays on the thief")
      Assert.equal(intentExecution.defender.combatant, 2, entry.move .. " replays against the victim")
    else
      Assert.isNil(intentExecution, entry.move .. " carries no second animation moment")
    end
  end
end

-- Thunder lands through rain, halves in harsh sun, and paralyzes on
-- its compiled chance; blizzard lands through hail and freezes.
function T.weather_strikes_follow_their_sky_law()
  damageOwner("weather strikes own their accuracy law")
  local NativeEffectHandlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for typed battle-local writes"
  )
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  ---@param moveKey string strike identity under the weather probe
  ---@param facts table<string, table<string, unknown>> compiled-shaped move facts
  ---@param weather string? field definition identity settled before the strike
  ---@return table terminal execution step plus observed health and context
  local function runUnder(moveKey, facts, weather, seed, weatherSuppressed)
    local state = liveState()
    local ctx = liveContext(state)
    if weather ~= nil then
      ctx:addBattleEffect(
        NativeEffectHandlers.definitionFor(weather),
        { kind = "field" },
        { kind = "move", combatant = 1 },
        { version = 1, turns = 5 }
      )
    end
    local inputs = {
      actionId = 907,
      actor = { combatant = 1 },
      requestedMove = moveKey,
      executingMove = moveKey,
      ppOwnerSlot = 0,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = moveKey, pp = 10, ppUps = 0 } },
      moveFacts = facts,
      combat = probeCombat(5, 16, 16),
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = weatherSuppressed == true,
      abilities = { user = "NONE", foe = "NONE" },
      attackerTypes = { "electric" },
      defenderTypes = { [2] = { "normal" } },
      typeChart = chart(),
      friendship = 255,
      stream = BattleRng.new(seed or FIXED_SEED),
    }
    local node = Execution.start(inputs)
    for _ = 1, 8 do
      node = Execution.step(ctx, node)
      local record = node --[[@as table<string, unknown>]]
      if record.kind == "complete" and record.frame == nil then
        break
      end
    end
    local finished = node --[[@as table<string, unknown>]]
    assert(finished.kind == "complete" and finished.frame == nil, "the strike settles")
    return { outcome = finished, ctx = ctx, state = state, stream = inputs.stream }
  end
  local thunderFacts =
    moveFacts("THUNDER", { power = 120, accuracy = 70, category = "special", moveType = "electric", effectChance = 0 })
  local function accuracyDraws(stream)
    local draws = 0
    for _, entry in ipairs(stream._trace) do
      if entry.label == "accuracy_check" then
        draws = draws + 1
      end
    end
    return draws
  end
  local rainy = runUnder("THUNDER", thunderFacts, "raindance")
  local rainyOutcome = rainy.outcome --[[@as table<string, unknown>]]
  Assert.equal(rainyOutcome.result, "hit", "thunder never misses under rain")
  Assert.equal(accuracyDraws(rainy.stream), 1, "rain clears the result after spending the ordinary accuracy draw")
  local suppressedRain = runUnder("THUNDER", thunderFacts, "raindance", 1, true)
  Assert.equal(suppressedRain.outcome.result, "missed", "Cloud Nine suppression restores Thunder's ordinary rain roll")
  local sunny = runUnder("THUNDER", thunderFacts, "sunnyday", 4)
  Assert.equal(sunny.outcome.result, "hit", "sun substitutes 50 accuracy instead of halving the compiled 70")
  local clear = runUnder("THUNDER", thunderFacts, nil)
  local clearOutcome = clear.outcome --[[@as table<string, unknown>]]
  Assert.isTrue(
    clearOutcome.result == "hit" or clearOutcome.result == "missed",
    "thunder rolls its compiled accuracy under a clear sky"
  )
  local blizzardFacts =
    moveFacts("BLIZZARD", { power = 120, accuracy = 70, category = "special", moveType = "ice", effectChance = 0 })
  local hail = runUnder("BLIZZARD", blizzardFacts, "hail")
  local hailOutcome = hail.outcome --[[@as table<string, unknown>]]
  Assert.equal(hailOutcome.result, "hit", "blizzard never misses under hail")
  Assert.equal(accuracyDraws(hail.stream), 1, "hail clears the result after spending the ordinary accuracy draw")
end

-- Fanged strikes roll their condition and their flinch independently:
-- a seed inside both windows applies both.
function T.fanged_strikes_roll_both_effects()
  damageOwner("fanged strikes own their independent rolls")
  local seed = FIXED_SEED
  for candidate = FIXED_SEED, FIXED_SEED + 500 do
    local probe = BattleRng.new(candidate)
    probe:nextU16("critical_check", { kind = "probe" })
    probe:nextU16("damage_roll", { kind = "probe" })
    probe:nextU16("accuracy_check", { kind = "probe" })
    local first = probe:nextU16("secondary_effect", { kind = "probe" }) % 100
    local second = probe:nextU16("secondary_effect", { kind = "probe" }) % 100
    if first < 10 and second < 10 then
      seed = candidate
      break
    end
  end
  local probe = runStrike(
    "FIRE_FANG",
    moveFacts("FIRE_FANG", { power = 65, accuracy = 95, moveType = "fire", effectChance = 10 }),
    seed,
    { combat = probeCombat(5, 16, 16) }
  )
  local probeOutcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(probeOutcome.result, "hit", "the fanged strike connects")
  local BattleState =
    SessionFixture.requirePresent("libs.battle.src.BattleState", "private battle data owns reference invariants")
  local mon = BattleState.combatant(probe.state, 2).mon --[[@as table<string, unknown>]]
  local effects = (mon.condition --[[@as table<string, unknown>]]).effects --[[@as table<integer, unknown>]]
  Assert.equal(#effects, 1, "the in-window seed burns")
  Assert.isTrue(probe.ctx:hasBattleEffect(2, "flinch"), "the in-window seed flinches")
end

-- Tri Attack draws one of burn, freeze, or paralysis on its chance.
function T.tri_attack_draws_one_of_three_conditions()
  damageOwner("tri attack owns its random condition")
  local probe = runStrike(
    "TRI_ATTACK",
    moveFacts(
      "TRI_ATTACK",
      { power = 80, accuracy = 100, category = "special", moveType = "normal", effectChance = 20 }
    ),
    seedInWindow(FIXED_SEED, 20),
    { combat = probeCombat(5, 16, 16) }
  )
  local probeOutcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(probeOutcome.result, "hit", "tri attack connects")
  local BattleState =
    SessionFixture.requirePresent("libs.battle.src.BattleState", "private battle data owns reference invariants")
  local mon = BattleState.combatant(probe.state, 2).mon --[[@as table<string, unknown>]]
  local effects = (mon.condition --[[@as table<string, unknown>]]).effects --[[@as table<integer, unknown>]]
  Assert.equal(#effects, 1, "the in-window seed applies one condition")
  local key = (effects[1] --[[@as table<string, unknown>]]).key
  Assert.isTrue(key == "burn" or key == "freeze" or key == "paralysis", "the condition is one of the trio")
end

-- Hammer Arm drops its own speed while landing.
function T.hammer_arm_drops_its_own_speed()
  damageOwner("self-hindering strikes own their drop")
  local probe = runStrike(
    "HAMMER_ARM",
    moveFacts("HAMMER_ARM", { power = 100, accuracy = 90, category = "physical", moveType = "fighting" }),
    FIXED_SEED,
    { combat = probeCombat(5, 16, 16) }
  )
  local probeOutcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(probeOutcome.result, "hit", "hammer arm connects")
  Assert.equal(probe.ctx:entryOf(1).stages.speed, -1, "hammer arm drops its own speed")
end

-- Self-raising strikes climb on their compiled chance.
function T.self_raising_strikes_climb_on_their_chance()
  damageOwner("self-raising strikes own their climb")
  local probe = runStrike(
    "CHARGE_BEAM",
    moveFacts(
      "CHARGE_BEAM",
      { power = 50, accuracy = 90, category = "special", moveType = "electric", effectChance = 70 }
    ),
    seedInWindow(FIXED_SEED, 70),
    { combat = probeCombat(5, 16, 16) }
  )
  local probeOutcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(probeOutcome.result, "hit", "charge beam connects")
  Assert.equal(probe.ctx:entryOf(1).stages.specialAttack, 1, "charge beam raises special attack")
end

-- Sport markers halve the weakened type power for every entry.
function T.sport_markers_halve_the_weakened_type_power()
  damageOwner("sports own their power halving")
  local NativeEffectHandlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for typed battle-local writes"
  )
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState()
  local ctx = liveContext(state)
  local entry = ctx:entryOf(1)
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("mudsport"),
    { kind = "active", combatant = 1, activation = entry.activation },
    { kind = "move", combatant = 1 },
    { version = 1 }
  )
  local facts = moveFacts("THUNDER_SHOCK", { power = 40, accuracy = 100, category = "special", moveType = "electric" })
  local node = Execution.start({
    actionId = 908,
    actor = { combatant = 1 },
    requestedMove = "THUNDER_SHOCK",
    executingMove = "THUNDER_SHOCK",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "THUNDER_SHOCK", pp = 10, ppUps = 0 } },
    moveFacts = facts,
    combat = probeCombat(5, 16, 16),
    burned = false,
    guts = false,
    weather = "none",
    weatherSuppressed = false,
    abilities = { user = "NONE", foe = "NONE" },
    attackerTypes = { "electric" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(FIXED_SEED),
  })
  local beforeFoe = ctx:damage(2, 0, { kind = "probe" }).before
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  Assert.equal(finished.result, "hit", "the weakened strike connects")
  local dealt = beforeFoe - ctx:damage(2, 0, { kind = "probe" }).before
  local plain = runStrike(
    "THUNDER_SHOCK",
    moveFacts("THUNDER_SHOCK", { power = 40, accuracy = 100, category = "special", moveType = "electric" }),
    FIXED_SEED,
    { combat = probeCombat(5, 16, 16) }
  )
  Assert.isTrue(plain.dealt --[[@as integer]] > dealt, "the sport halves the weakened power")
end

function T.sandstorm_raises_rock_special_defense_before_stages()
  local facts = moveFacts("THUNDERBOLT", {
    power = 40,
    accuracy = 100,
    category = "special",
    moveType = "electric",
  })
  local extra = { defenderTypes = { [2] = { "rock" } } }
  local clear = runStrike("THUNDERBOLT", facts, FIXED_SEED, extra)
  local sand = runStrike("THUNDERBOLT", facts, FIXED_SEED, {
    defenderTypes = extra.defenderTypes,
    weather = "sand",
  })
  local suppressed = runStrike("THUNDERBOLT", facts, FIXED_SEED, {
    defenderTypes = extra.defenderTypes,
    weather = "sand",
    weatherSuppressed = true,
  })
  Assert.isTrue(
    sand.dealt < clear.dealt,
    "sandstorm increases a Rock defender's special defense (" .. clear.dealt .. " vs " .. sand.dealt .. ")"
  )
  Assert.equal(suppressed.dealt, clear.dealt, "Cloud Nine suppression removes the sandstorm defense boost")
end

function T.technician_checks_power_before_sport_halving()
  damageOwner("Technician's power checkpoint precedes type sports")
  local NativeEffectHandlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for typed battle-local writes"
  )
  local function underMudSport(power)
    return runStrike(
      "THUNDER_SHOCK",
      moveFacts("THUNDER_SHOCK", {
        power = power,
        accuracy = 100,
        category = "special",
        moveType = "electric",
      }),
      FIXED_SEED,
      {
        abilities = { user = "TECHNICIAN", foe = "NONE" },
        setup = function(ctx)
          local entry = ctx:entryOf(1)
          ctx:addBattleEffect(
            NativeEffectHandlers.definitionFor("mudsport"),
            { kind = "active", combatant = 1, activation = entry.activation },
            { kind = "move", key = "MUD_SPORT" },
            { version = 1 }
          )
        end,
      }
    )
  end
  local threshold = underMudSport(60)
  local above = underMudSport(61)
  Assert.isTrue(
    threshold.dealt > above.dealt,
    "Technician boosts 60 power before Mud Sport, while 61 power remains unboosted"
  )
end

-- Focus energy raises later strikes by two stages: with a draw in the
-- focused-only remainder window (a multiple of 4 that is not a multiple
-- of 16), the focused strike crits.
function T.focus_energy_raises_later_strikes_by_two_stages()
  damageOwner("focus energy owns its critical stages")
  local NativeEffectHandlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for typed battle-local writes"
  )
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local seed = nil
  for candidate = 1, 2000 do
    local probe = BattleRng.new(candidate)
    local draw = probe:nextU16("critical_check", { kind = "probe" })
    if draw % 4 == 0 and draw % 16 ~= 0 then
      seed = candidate
      break
    end
  end
  Assert.notNil(seed, "a draw inside the focused-only window exists")
  ---@param focused boolean whether the user stands focused
  ---@return integer damage dealt by the focused-or-plain strike
  local function strikeDealt(focused)
    local state = liveState()
    local ctx = liveContext(state)
    if focused then
      local entry = ctx:entryOf(1)
      ctx:addBattleEffect(
        NativeEffectHandlers.definitionFor("focusenergy"),
        { kind = "active", combatant = 1, activation = entry.activation },
        { kind = "move", combatant = 1 },
        { version = 1 }
      )
    end
    local beforeFoe = ctx:damage(2, 0, { kind = "probe" }).before
    local facts = moveFacts("TACKLE", { power = 70, accuracy = 100 })
    local node = Execution.start({
      actionId = 909,
      actor = { combatant = 1 },
      requestedMove = "TACKLE",
      executingMove = "TACKLE",
      ppOwnerSlot = 0,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "TACKLE", pp = 10, ppUps = 0 } },
      moveFacts = facts,
      combat = probeCombat(5, 16, 16),
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      abilities = { user = "NONE", foe = "NONE" },
      attackerTypes = { "normal" },
      defenderTypes = { [2] = { "normal" } },
      typeChart = chart(),
      friendship = 255,
      stream = BattleRng.new(seed --[[@as integer]]),
    })
    for _ = 1, 8 do
      node = Execution.step(ctx, node)
      local record = node --[[@as table<string, unknown>]]
      if record.kind == "complete" and record.frame == nil then
        break
      end
    end
    return beforeFoe - ctx:damage(2, 0, { kind = "probe" }).before
  end
  Assert.isTrue(strikeDealt(true) > strikeDealt(false), "focus energy raises the strike into its window")
end

-- Lucky chant shields its side from critical strikes.
function T.lucky_chant_shields_its_side_from_critical_strikes()
  damageOwner("lucky chant owns its critical shield")
  local NativeEffectHandlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for typed battle-local writes"
  )
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local seed = nil
  for candidate = 1, 500 do
    local probe = BattleRng.new(candidate)
    local draw = probe:nextU16("critical_check", { kind = "probe" })
    if draw % 8 == 0 then
      seed = candidate
      break
    end
  end
  Assert.notNil(seed, "a draw inside the critical window exists")
  local state = liveState()
  local ctx = liveContext(state)
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("luckychant"),
    { kind = "side", side = 2 },
    { kind = "move", combatant = 2 },
    { version = 1, turns = 5 }
  )
  local beforeFoe = ctx:damage(2, 0, { kind = "probe" }).before
  local facts = moveFacts("SLASH", { power = 70, accuracy = 100 })
  local node = Execution.start({
    actionId = 910,
    actor = { combatant = 1 },
    requestedMove = "SLASH",
    executingMove = "SLASH",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "SLASH", pp = 10, ppUps = 0 } },
    moveFacts = facts,
    combat = probeCombat(5, 16, 16),
    burned = false,
    guts = false,
    weather = "none",
    weatherSuppressed = false,
    abilities = { user = "NONE", foe = "NONE" },
    attackerTypes = { "normal" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(seed --[[@as integer]]),
  })
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  Assert.equal(finished.result, "hit", "the shielded strike connects")
  local shielded = beforeFoe - ctx:damage(2, 0, { kind = "probe" }).before
  local plain = runStrike(
    "SLASH",
    moveFacts("SLASH", { power = 70, accuracy = 100 }),
    seed --[[@as integer]],
    { combat = probeCombat(5, 16, 16) }
  )
  Assert.isTrue(plain.dealt --[[@as integer]] > shielded, "the chant shields the raised critical")
end

-- Flame Wheel thaws its frozen user while landing its burn chance.
function T.flame_wheel_thaws_its_frozen_user()
  damageOwner("flame wheel owns its thaw")
  local state = liveState()
  local ctx = liveContext(state)
  ctx:applyStatus(1, "freeze", {}, { kind = "probe" })
  local facts = moveFacts("FLAME_WHEEL", { power = 60, accuracy = 100, moveType = "fire", effectChance = 10 })
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local node = Execution.start({
    actionId = 911,
    actor = { combatant = 1 },
    requestedMove = "FLAME_WHEEL",
    executingMove = "FLAME_WHEEL",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "FLAME_WHEEL", pp = 10, ppUps = 0 } },
    moveFacts = facts,
    combat = probeCombat(5, 16, 16),
    burned = false,
    guts = false,
    weather = "none",
    weatherSuppressed = false,
    abilities = { user = "NONE", foe = "NONE" },
    attackerTypes = { "fire" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(FIXED_SEED),
  })
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  Assert.equal(finished.result, "hit", "flame wheel connects")
  Assert.isNil(ctx:statusOf(1), "flame wheel thaws its frozen user")
end

-- Secondaries respect immunities and substitutes: fire defenders never
-- burn and a standing doll absorbs the follow-up.
function T.secondaries_respect_immunities_and_substitutes()
  damageOwner("secondaries own their gates")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local NativeEffectHandlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for typed battle-local writes"
  )
  ---@param defenderTypes table<integer, string[]> defender types under the probe
  ---@param substitute boolean whether a marked doll stands in
  ---@return boolean true when the burn lands
  local function burnLands(defenderTypes, substitute)
    local state = liveState()
    local ctx = liveContext(state)
    if substitute then
      local entry = ctx:entryOf(2)
      ctx:addBattleEffect(
        NativeEffectHandlers.definitionFor("substitute"),
        { kind = "active", combatant = 2, activation = entry.activation },
        { kind = "move", combatant = 2 },
        -- The doll must survive the strike to prove the standing block:
        -- a broken doll exposes the body to the follow-up by design.
        { version = 1, hp = 500 }
      )
    end
    local facts = moveFacts(
      "FLAMETHROWER",
      { power = 95, accuracy = 100, category = "special", moveType = "fire", effectChance = 100 }
    )
    local node = Execution.start({
      actionId = 912,
      actor = { combatant = 1 },
      requestedMove = "FLAMETHROWER",
      executingMove = "FLAMETHROWER",
      ppOwnerSlot = 0,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "FLAMETHROWER", pp = 10, ppUps = 0 } },
      moveFacts = facts,
      combat = probeCombat(5, 16, 16),
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      abilities = { user = "NONE", foe = "NONE" },
      attackerTypes = { "fire" },
      defenderTypes = defenderTypes,
      typeChart = chart(),
      friendship = 255,
      stream = BattleRng.new(FIXED_SEED),
    })
    for _ = 1, 8 do
      node = Execution.step(ctx, node)
      local record = node --[[@as table<string, unknown>]]
      if record.kind == "complete" and record.frame == nil then
        break
      end
    end
    return ctx:statusOf(2) == "burn"
  end
  Assert.isTrue(burnLands({ [2] = { "normal" } }, false), "the burn lands on a neutral defender")
  Assert.isFalse(burnLands({ [2] = { "fire" } }, false), "fire defenders never burn")
  Assert.isFalse(burnLands({ [2] = { "normal" } }, true), "a marked doll absorbs the burn")
end

function T.landed_ability_admitted_strikes_keep_their_secondaries()
  local bodySlam = runStrike(
    "BODY_SLAM",
    moveFacts("BODY_SLAM", {
      power = 40,
      accuracy = 100,
      category = "physical",
      moveType = "normal",
      effectChance = 100,
    }),
    FIXED_SEED,
    {
      abilities = { user = "SCRAPPY", foe = "NONE" },
      combat = probeCombat(5, 16, 16),
      defenderTypes = { [2] = { "ghost" } },
    }
  )
  Assert.equal(bodySlam.outcome.result, "hit", "Scrappy admits Body Slam against a Ghost")
  Assert.equal(bodySlam.ctx:statusOf(2), "paralysis", "the admitted hit still applies its secondary")

  local thunderbolt = runStrike(
    "THUNDERBOLT",
    moveFacts("THUNDERBOLT", {
      power = 40,
      accuracy = 100,
      category = "special",
      moveType = "electric",
      effectChance = 100,
    }),
    FIXED_SEED,
    {
      abilities = { user = "NORMALIZE", foe = "NONE" },
      combat = probeCombat(5, 16, 16),
      defenderTypes = { [2] = { "ground" } },
    }
  )
  Assert.equal(thunderbolt.outcome.result, "hit", "Normalize admits Thunderbolt against a Ground type")
  Assert.equal(thunderbolt.ctx:statusOf(2), "paralysis", "Normalize's admitted hit keeps Thunderbolt's secondary")
end

function T.poison_fang_checks_immunity_before_applying_bad_poison()
  local probe = runStrike(
    "POISON_FANG",
    moveFacts("POISON_FANG", {
      power = 40,
      accuracy = 100,
      category = "physical",
      moveType = "poison",
      effectChance = 100,
    }),
    FIXED_SEED,
    { abilities = { user = "NONE", foe = "IMMUNITY" }, combat = probeCombat(5, 16, 16) }
  )
  Assert.equal((probe.outcome --[[@as table<string, unknown>]]).result, "hit", "Poison Fang still deals damage")
  Assert.isNil(probe.ctx:statusOf(2), "Immunity rejects the bad-poison secondary before application")
end

function T.live_gravity_and_roost_change_the_landed_type_matchup()
  local function installGravity(ctx)
    local handlers = SessionFixture.requirePresent(
      "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
      "native definitions resolve for typed battle-local writes"
    )
    ctx:addBattleEffect(
      handlers.definitionFor("gravity"),
      { kind = "field" },
      { kind = "move", key = "GRAVITY" },
      { version = 1, turns = 5 }
    )
  end
  local facts = moveFacts("EARTHQUAKE", {
    power = 40,
    accuracy = 100,
    category = "physical",
    moveType = "ground",
  })
  local defenderTypes = { [2] = { "flying" } }
  local ordinary = runStrike("EARTHQUAKE", facts, FIXED_SEED, {
    combat = probeCombat(5, 16, 16),
    defenderTypes = defenderTypes,
  })
  local gravity = runStrike("EARTHQUAKE", facts, FIXED_SEED, {
    combat = probeCombat(5, 16, 16),
    defenderTypes = defenderTypes,
    setup = installGravity,
  })
  Assert.equal(ordinary.outcome.result, "missed", "Flying immunity blocks Earthquake without Gravity")
  Assert.equal(gravity.outcome.result, "hit", "live Gravity removes the Flying immunity")

  local inaccurateFacts = moveFacts("TACKLE", {
    power = 40,
    accuracy = 50,
    category = "physical",
    moveType = "normal",
  })
  local missesWithoutGravity = runStrike("TACKLE", inaccurateFacts, 2, { combat = probeCombat(5, 16, 16) })
  local hitsUnderGravity = runStrike("TACKLE", inaccurateFacts, 2, {
    combat = probeCombat(5, 16, 16),
    setup = installGravity,
  })
  Assert.equal(missesWithoutGravity.outcome.result, "missed", "the chosen ordinary accuracy roll misses")
  Assert.equal(hitsUnderGravity.outcome.result, "hit", "Gravity raises the same live accuracy roll")

  local roost = runStrike("EARTHQUAKE", facts, FIXED_SEED, {
    combat = probeCombat(5, 16, 16),
    defenderTypes = defenderTypes,
    setup = function(ctx)
      local handlers = SessionFixture.requirePresent(
        "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
        "native definitions resolve for typed battle-local writes"
      )
      local entry = ctx:entryOf(2)
      ctx:addBattleEffect(
        handlers.definitionFor("roost"),
        { kind = "active", combatant = 2, activation = entry.activation },
        { kind = "move", key = "ROOST" },
        { version = 1, turns = 1 }
      )
    end,
  })
  Assert.equal(roost.outcome.result, "hit", "Roost removes the Flying matchup for the current turn")
end

function T.target_abilities_control_held_item_grounding()
  local facts = moveFacts("EARTHQUAKE", {
    power = 40,
    accuracy = 100,
    category = "physical",
    moveType = "ground",
  })
  local function strike(targetFacts)
    return runStrike("EARTHQUAKE", facts, FIXED_SEED, {
      combat = probeCombat(5, 16, 16),
      abilities = { user = "NONE", foe = "KLUTZ" },
      targetFacts = targetFacts,
      defenderTypes = { [2] = { "flying" } },
      setup = function(ctx)
        ctx:setHeldItem(2, "IRON_BALL")
      end,
    })
  end
  local legacy = strike(nil)
  local recipient = strike({ [2] = { abilities = { user = "NONE", foe = "NONE" } } })
  Assert.equal(legacy.outcome.result, "missed", "the shared Klutz fact suppresses Iron Ball")
  Assert.equal(recipient.outcome.result, "hit", "the target's own ability facts preserve Iron Ball grounding")
end

-- Feint fails outright without protection to break, and breaks through
-- otherwise.
function T.feint_needs_protection_to_break()
  damageOwner("feint owns its protection gate")
  local refused = runStrike(
    "FEINT",
    moveFacts("FEINT", { power = 50, accuracy = 100 }),
    FIXED_SEED,
    { combat = probeCombat(5, 16, 16) }
  )
  local refusedOutcome = refused.outcome --[[@as table<string, unknown>]]
  Assert.equal(refusedOutcome.result, "failed", "feint fails with no protection to break")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState()
  local ctx = liveContext(state)
  local NativeEffectHandlers = require("libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers")
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("protect"),
    { kind = "active", combatant = 2, activation = 1 },
    { kind = "move", combatant = 2 },
    { version = 1, turns = 1 }
  )
  local facts = moveFacts("FEINT", { power = 50, accuracy = 100 })
  local node = Execution.start({
    actionId = 906,
    actor = { combatant = 1 },
    requestedMove = "FEINT",
    executingMove = "FEINT",
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = "FEINT", pp = 10, ppUps = 0 } },
    moveFacts = facts,
    combat = probeCombat(5, 16, 16),
    burned = false,
    guts = false,
    weather = "none",
    weatherSuppressed = false,
    abilities = { user = "NONE", foe = "NONE" },
    attackerTypes = { "normal" },
    defenderTypes = { [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(FIXED_SEED),
  })
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  Assert.equal(finished.result, "hit", "feint breaks protection and lands")
end

---@param moveKey string strike identity under execution
---@param facts table<string, table<string, unknown>> compiled-shaped move facts
---@param seed integer fixed seed for the probe stream
---@param extra table<string, unknown>|nil extra frame inputs for the probe; `benched` seats one reserve behind each lead instead
---@param setup fun(state: table, ctx: table)|nil battle preparation under the probe
---@return table terminal execution step plus observed health and context
local function runPreparedStrike(moveKey, facts, seed, extra, setup)
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState(extra ~= nil and extra.benched == true)
  local ctx = liveContext(state)
  if setup ~= nil then
    setup(state, ctx)
  end
  local beforeFoe = ctx:damage(2, 0, { kind = "probe" }).before
  local inputs = {
    actionId = 901,
    actor = { combatant = 1 },
    requestedMove = moveKey,
    executingMove = moveKey,
    ppOwnerSlot = 0,
    selectedTarget = SessionFixture.positionTarget(2),
    targets = { { combatant = 2 } },
    moves = { { move = moveKey, pp = 10, ppUps = 0 } },
    moveFacts = facts,
    combat = probeCombat(50, 120, 90),
    burned = false,
    guts = false,
    weather = "none",
    weatherSuppressed = false,
    abilities = { user = "NONE", foe = "NONE" },
    attackerTypes = { "normal" },
    defenderTypes = { [1] = { "normal" }, [2] = { "normal" } },
    typeChart = chart(),
    friendship = 255,
    stream = BattleRng.new(seed),
  }
  for key, value in pairs(extra or {}) do
    if key ~= "benched" then
      inputs[key] = value
    end
  end
  local node = Execution.start(inputs)
  for _ = 1, 8 do
    node = Execution.step(ctx, node)
    local record = node --[[@as table<string, unknown>]]
    if record.kind == "complete" and record.frame == nil then
      break
    end
  end
  local finished = node --[[@as table<string, unknown>]]
  assert(finished.kind == "complete" and finished.frame == nil, "the strike settles")
  return {
    outcome = finished,
    dealt = beforeFoe - ctx:damage(2, 0, { kind = "probe" }).before,
    ctx = ctx,
    state = state,
    stream = inputs.stream,
  }
end

function T.close_combat_self_stages_apply_through_faint_and_shield_dust()
  local facts = moveFacts("CLOSE_COMBAT", {
    power = 100,
    accuracy = 100,
    category = "physical",
    moveType = "fighting",
  })
  local fainting = runPreparedStrike("CLOSE_COMBAT", facts, FIXED_SEED, nil, function(_, ctx)
    ctx:damage(2, ctx:entryOf(2).maxHp - 1, { kind = "probe" })
  end)
  Assert.equal(fainting.ctx:entryOf(1).stages.defense, -1, "Close Combat lowers Defense after knocking out its target")
  Assert.equal(
    fainting.ctx:entryOf(1).stages.specialDefense,
    -1,
    "Close Combat lowers Special Defense after knocking out its target"
  )
  local shieldDust = runPreparedStrike("CLOSE_COMBAT", facts, FIXED_SEED, {
    abilities = { user = "NONE", foe = "SHIELD_DUST" },
  })
  Assert.equal(
    shieldDust.ctx:entryOf(1).stages.defense,
    -1,
    "the target's Shield Dust cannot suppress the user's own stages"
  )
end

function T.protection_acceptance_uses_the_compiled_move_flag()
  local function run(protectable)
    return runPreparedStrike(
      "TACKLE",
      moveFacts("TACKLE", {
        power = 40,
        accuracy = 100,
        flags = { protectable = protectable },
      }),
      FIXED_SEED,
      nil,
      function(_, ctx)
        local handlers = require("libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers")
        ctx:addBattleEffect(
          handlers.definitionFor("protect"),
          { kind = "active", combatant = 2, activation = ctx:entryOf(2).activation },
          { kind = "move", combatant = 2 },
          { version = 1, turns = 1 }
        )
      end
    )
  end
  Assert.equal(run(true).outcome.result, "missed", "protect blocks a compiled protectable strike")
  Assert.equal(run(false).outcome.result, "hit", "a compiled non-protectable strike ignores protect")
end

function T.effect_204_keeps_its_chance_roll_while_close_combat_does_not()
  local closeCombat = runPreparedStrike(
    "CLOSE_COMBAT",
    moveFacts("CLOSE_COMBAT", {
      power = 40,
      accuracy = 100,
      effectChance = 100,
      category = "physical",
      moveType = "fighting",
    }),
    FIXED_SEED
  )
  local overheat = runPreparedStrike(
    "OVERHEAT",
    moveFacts("OVERHEAT", {
      power = 40,
      accuracy = 100,
      effectChance = 100,
      category = "special",
      moveType = "fire",
    }),
    FIXED_SEED
  )
  Assert.equal(closeCombat.ctx:entryOf(1).stages.defense, -1, "the on-hit self effect applies")
  Assert.equal(overheat.ctx:entryOf(1).stages.specialAttack, -2, "the 100-percent side effect applies")
  Assert.equal(
    overheat.stream:capture().calls,
    closeCombat.stream:capture().calls + 1,
    "the probability-flagged effect consumes its source chance draw"
  )
end

function T.drain_precedes_rough_skin_and_zero_hp_damage_keeps_move_success()
  local drainFacts = moveFacts("DRAIN_PUNCH", {
    power = 80,
    accuracy = 100,
    category = "physical",
    moveType = "fighting",
    contact = true,
  })
  local drained = runPreparedStrike("DRAIN_PUNCH", drainFacts, FIXED_SEED, {
    abilities = { user = "NONE", foe = "ROUGH_SKIN" },
  }, function(_, ctx)
    local health = ctx:damage(1, 999999, { kind = "probe" })
    ctx:heal(1, 1 - health.after, { kind = "probe" })
  end)
  local maxHp = drained.ctx:entryOf(1).maxHp
  local expected = math.max(0, 1 + math.max(1, math.floor(drained.dealt / 2)) - math.max(1, math.floor(maxHp / 8)))
  Assert.equal(drained.ctx:damage(1, 0, { kind = "probe" }).after, expected, "drain settles before Rough Skin")

  local lifeOrb = runPreparedStrike(
    "FALSE_SWIPE",
    moveFacts("FALSE_SWIPE", {
      power = 40,
      accuracy = 100,
      category = "physical",
      moveType = "normal",
    }),
    FIXED_SEED,
    { heldItem = "LIFE_ORB" },
    function(_, ctx)
      ctx:setHeldItem(1, "LIFE_ORB")
      local health = ctx:damage(2, 999999, { kind = "probe" })
      ctx:heal(2, 1 - health.after, { kind = "probe" })
    end
  )
  Assert.equal(lifeOrb.dealt, 0, "the one-HP body loses no health")
  Assert.isTrue(lifeOrb.outcome.bodySuccess == true, "the body-hit success flag survives the leave-one clamp")
  Assert.equal(
    lifeOrb.ctx:entryOf(1).maxHp - lifeOrb.ctx:damage(1, 0, { kind = "probe" }).after,
    math.max(1, math.floor(lifeOrb.ctx:entryOf(1).maxHp / 10)),
    "Life Orb uses the successful body-hit flag even when damage is zero"
  )
end

---@param ctx table genuine mechanics context under preparation
---@param defender integer defender combatant receiving the doll
---@param hp integer doll health under the probe
local function seedDoll(ctx, defender, hp)
  local NativeEffects = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for typed battle-local writes"
  )
  local entry = ctx:entryOf(defender)
  ctx:addBattleEffect(
    NativeEffects.definitionFor("substitute"),
    { kind = "active", combatant = defender, activation = entry.activation },
    { kind = "move", combatant = defender },
    { version = 1, hp = hp }
  )
end

function T.broken_substitute_keeps_its_secondary_block_for_the_hit()
  local probe = runPreparedStrike(
    "BODY_SLAM",
    moveFacts("BODY_SLAM", {
      power = 40,
      accuracy = 100,
      category = "physical",
      moveType = "normal",
      effectChance = 100,
    }),
    FIXED_SEED,
    nil,
    function(_, ctx)
      seedDoll(ctx, 2, 1)
    end
  )
  Assert.isFalse(probe.ctx:hasBattleEffect(2, "substitute"), "the hit breaks the doll")
  Assert.equal(probe.ctx:statusOf(2), nil, "the breaking hit cannot paralyze the body")
  Assert.equal(probe.stream:capture().calls, 4, "the blocked secondary consumes its chance draw")
end

function T.false_swipe_damages_the_substitute_without_using_body_health()
  local probe = runPreparedStrike(
    "FALSE_SWIPE",
    moveFacts("FALSE_SWIPE", { power = 40, accuracy = 100, category = "physical", moveType = "normal" }),
    FIXED_SEED,
    nil,
    function(_, ctx)
      local health = ctx:damage(2, 999999, { kind = "probe" })
      ctx:heal(2, 1 - health.after, { kind = "probe" })
      seedDoll(ctx, 2, 100)
    end
  )
  Assert.equal(probe.ctx:damage(2, 0, { kind = "probe" }).before, 1, "the body stays at one HP")
  local substitute = nil
  for _, record in ipairs(probe.state.effectBag:capture()) do
    if record.key == "substitute" then
      substitute = record.state
      break
    end
  end
  Assert.isTrue(probe.ctx:hasBattleEffect(2, "substitute"), "the doll survives")
  Assert.isTrue(
    substitute.hp < 100 and substitute.hp > 0,
    "False Swipe reduces the doll's HP without touching the body"
  )
end

---@param state table live battle state under inspection
---@return boolean true when a break announcement names the defender
local function brokeAnnounced(state)
  for _, event in
    ipairs(state.outbox --[[@as table<integer, unknown>]])
  do
    local record = event --[[@as table<string, unknown>]]
    if record.kind == "substitute-broke" then
      return true
    end
  end
  return false
end

-- Landed strikes bill the doll first: a surviving doll stands with the
-- body untouched, and only a breaking hit removes it — never spilling
-- overkill into health.
function T.landed_strikes_bill_the_doll_before_touching_health()
  damageOwner("doll depletion owns the landed-hit boundary")
  local facts = moveFacts("SONIC_BOOM", { power = 40, accuracy = 100, category = "physical", moveType = "normal" })
  local survived = runPreparedStrike("SONIC_BOOM", facts, FIXED_SEED, nil, function(_, ctx)
    seedDoll(ctx, 2, 25)
  end)
  local survivedOutcome = survived.outcome --[[@as table<string, unknown>]]
  Assert.equal(survivedOutcome.result, "hit", "the absorbed strike still connects")
  Assert.equal(survived.dealt, 0, "the surviving doll shields the body")
  Assert.isTrue(survived.ctx:hasBattleEffect(2, "substitute"), "the surviving doll stands")
  Assert.isFalse(brokeAnnounced(survived.state), "survival announces no break")
  local broke = runPreparedStrike("SONIC_BOOM", facts, FIXED_SEED, nil, function(_, ctx)
    seedDoll(ctx, 2, 20)
  end)
  local brokeOutcome = broke.outcome --[[@as table<string, unknown>]]
  Assert.equal(brokeOutcome.result, "hit", "the breaking strike still connects")
  Assert.equal(broke.dealt, 0, "breaking overkill never spills into health")
  Assert.isFalse(broke.ctx:hasBattleEffect(2, "substitute"), "the broken doll is gone")
  Assert.isTrue(brokeAnnounced(broke.state), "the break is announced")
end

-- Repeated strikes drain the same doll across hits: a second fixed blow
-- breaks what the first merely dented, proving the decremented health
-- persisted on the effect instead of resetting.
function T.repeated_strikes_drain_the_doll_across_hits()
  damageOwner("doll depletion owns the landed-hit boundary")
  local Execution = SessionFixture.requirePresent(
    "libs.battle.src.gen4.MoveExecution",
    "the shared move continuation owns native hit progression"
  )
  local state = liveState()
  local ctx = liveContext(state)
  seedDoll(ctx, 2, 25)
  local beforeFoe = ctx:damage(2, 0, { kind = "probe" }).before
  local facts = moveFacts("SONIC_BOOM", { power = 40, accuracy = 100, category = "physical", moveType = "normal" })
  for _ = 1, 2 do
    local node = Execution.start({
      actionId = 901,
      actor = { combatant = 1 },
      requestedMove = "SONIC_BOOM",
      executingMove = "SONIC_BOOM",
      ppOwnerSlot = 0,
      selectedTarget = SessionFixture.positionTarget(2),
      targets = { { combatant = 2 } },
      moves = { { move = "SONIC_BOOM", pp = 10, ppUps = 0 } },
      moveFacts = facts,
      combat = probeCombat(50, 120, 90),
      burned = false,
      guts = false,
      weather = "none",
      weatherSuppressed = false,
      abilities = { user = "NONE", foe = "NONE" },
      attackerTypes = { "normal" },
      defenderTypes = { [2] = { "normal" } },
      typeChart = chart(),
      friendship = 255,
      stream = BattleRng.new(FIXED_SEED),
    })
    for _ = 1, 8 do
      node = Execution.step(ctx, node)
      local record = node --[[@as table<string, unknown>]]
      if record.kind == "complete" and record.frame == nil then
        break
      end
    end
  end
  Assert.isFalse(ctx:hasBattleEffect(2, "substitute"), "two fixed blows empty the doll")
  Assert.equal(
    ctx:damage(2, 0, { kind = "probe" }).before,
    beforeFoe,
    "the dented-then-broken sequence never touches the body"
  )
end

-- Missed strikes never touch the doll: the accuracy failure settles
-- before any depletion.
function T.missed_strikes_leave_the_doll_untouched()
  damageOwner("doll depletion owns the landed-hit boundary")
  local seed = nil
  for candidate = 1, 500 do
    local probe = BattleRng.new(candidate)
    probe:nextU16("critical_check", { kind = "probe" })
    probe:nextU16("damage_roll", { kind = "probe" })
    if probe:nextU16("accuracy_check", { kind = "probe" }) % 100 >= 30 then
      seed = candidate
      break
    end
  end
  Assert.notNil(seed, "a missing accuracy draw exists")
  local facts = moveFacts("TACKLE", { power = 40, accuracy = 30, category = "physical", moveType = "normal" })
  local probe = runPreparedStrike("TACKLE", facts, seed --[[@as integer]], nil, function(_, ctx)
    seedDoll(ctx, 2, 10)
  end)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "missed", "the strike misses")
  Assert.isTrue(probe.ctx:hasBattleEffect(2, "substitute"), "the missed doll stands untouched")
  Assert.isFalse(brokeAnnounced(probe.state), "the miss announces no break")
end

-- Breaking the doll mid-sequence opens the body: the first fixed hit of
-- a two-hit strike breaks a one-health doll and the second hit lands
-- on health.
function T.breaking_the_doll_mid_sequence_opens_the_body()
  damageOwner("doll depletion owns the landed-hit boundary")
  local facts = moveFacts("BONEMERANG", { power = 25, accuracy = 100, category = "physical", moveType = "ground" })
  local probe = runPreparedStrike("BONEMERANG", facts, FIXED_SEED, nil, function(_, ctx)
    seedDoll(ctx, 2, 1)
  end)
  local outcome = probe.outcome --[[@as table<string, unknown>]]
  Assert.equal(outcome.result, "hit", "the sequence connects")
  Assert.isFalse(probe.ctx:hasBattleEffect(2, "substitute"), "the first hit breaks the doll")
  Assert.isTrue(probe.dealt > 0, "the later hit reaches the opened body")
  Assert.isTrue(brokeAnnounced(probe.state), "the mid-sequence break is announced")
end

-- Small live-strike combat for the barrier probes: level 5, attack 120,
-- defense 90 keeps every dealt total below the fixture defender health,
-- so exact deltas never clip at a faint boundary.
---@return table<string, integer> staged combat facts for the barrier probes
local function smallCombat()
  return {
    level = 5,
    attack = 120,
    defense = 90,
    rawAttack = 120,
    rawDefense = 90,
    attackStage = 0,
    defenseStage = 0,
  }
end

---@param ctx table genuine mechanics context under preparation
---@param key string side barrier under preparation
local function raiseBarrier(ctx, key)
  local NativeEffectHandlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for typed battle-local writes"
  )
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor(key),
    { kind = "side", side = 2 },
    { kind = "move", combatant = 2 },
    { version = 1, turns = 5 }
  )
end

-- A raised physical barrier halves a live physical strike: power 40 at
-- the small combat runs a pre-bonus 4, so the open strike lands 7 after
-- the fixed roll and bonus-type stages while the screened strike chains
-- floor(4/2) = 2 into 4 on the identical stream.
function T.reflect_halves_live_physical_strike_damage()
  damageOwner("barriers own their live damage reduction")
  local open = runPreparedStrike(
    "TACKLE",
    moveFacts("TACKLE", { power = 40, accuracy = 100, category = "physical", moveType = "normal" }),
    FIXED_SEED,
    { combat = smallCombat() },
    nil
  )
  Assert.equal(open.outcome.result, "hit", "the open strike connects")
  Assert.equal(open.dealt, 7, "the open strike deals full staged damage")
  local screened = runPreparedStrike(
    "TACKLE",
    moveFacts("TACKLE", { power = 40, accuracy = 100, category = "physical", moveType = "normal" }),
    FIXED_SEED,
    { combat = smallCombat() },
    function(_, ctx)
      raiseBarrier(ctx, "reflect")
    end
  )
  Assert.equal(screened.outcome.result, "hit", "the screened strike connects")
  Assert.equal(screened.dealt, 4, "the raised barrier halves the live strike")
end

-- A raised special barrier halves a live special strike and spares
-- physical strikes: the screened water strike lands 3 against the open
-- 5 while the physical strike lands 7 with or without the barrier.
function T.light_screen_halves_live_special_strikes_but_spares_physical()
  damageOwner("barriers answer only their matching category")
  local waterFacts = function()
    return moveFacts("WATER_GUN", { power = 40, accuracy = 100, category = "special", moveType = "water" })
  end
  local open = runPreparedStrike("WATER_GUN", waterFacts(), FIXED_SEED, { combat = smallCombat() }, nil)
  Assert.equal(open.outcome.result, "hit", "the open special strike connects")
  Assert.equal(open.dealt, 5, "the open special strike deals full staged damage")
  local screened = runPreparedStrike("WATER_GUN", waterFacts(), FIXED_SEED, { combat = smallCombat() }, function(_, ctx)
    raiseBarrier(ctx, "lightscreen")
  end)
  Assert.equal(screened.outcome.result, "hit", "the screened special strike connects")
  Assert.equal(screened.dealt, 3, "the raised barrier halves the live special strike")
  local physical = runPreparedStrike(
    "TACKLE",
    moveFacts("TACKLE", { power = 40, accuracy = 100, category = "physical", moveType = "normal" }),
    FIXED_SEED,
    { combat = smallCombat() },
    function(_, ctx)
      raiseBarrier(ctx, "lightscreen")
    end
  )
  Assert.equal(physical.outcome.result, "hit", "the physical strike connects through the special barrier")
  Assert.equal(physical.dealt, 7, "the special barrier spares the physical strike")
end

-- Critical hits and barrier-shattering strikes ignore live barriers: the
-- ordinary screened strike is halved to 4, the forced critical lands 16
-- with or without the barrier, and brick break lands its full 18 while
-- dropping both defender barriers.
function T.critical_and_brick_break_strikes_ignore_live_barriers()
  damageOwner("barrier bypasses own their live exceptions")
  local tackleFacts = function()
    return moveFacts("TACKLE", { power = 40, accuracy = 100, category = "physical", moveType = "normal" })
  end
  local ordinary = runPreparedStrike("TACKLE", tackleFacts(), FIXED_SEED, { combat = smallCombat() }, function(_, ctx)
    raiseBarrier(ctx, "reflect")
  end)
  Assert.equal(ordinary.outcome.result, "hit", "the ordinary screened strike connects")
  Assert.equal(ordinary.dealt, 4, "the ordinary screened strike is halved first")
  -- Seed 38 yields a critical draw and a 99% damage roll before
  -- accuracy, so the critical strike lands 16.
  local openCrit = runPreparedStrike("TACKLE", tackleFacts(), 38, { combat = smallCombat() }, nil)
  Assert.equal(openCrit.outcome.result, "hit", "the open critical strike connects")
  Assert.equal(openCrit.dealt, 16, "the open critical strike doubles past staging")
  local screenedCrit = runPreparedStrike("TACKLE", tackleFacts(), 38, { combat = smallCombat() }, function(_, ctx)
    raiseBarrier(ctx, "reflect")
  end)
  Assert.equal(screenedCrit.outcome.result, "hit", "the screened critical strike connects")
  Assert.equal(screenedCrit.dealt, 16, "the critical strike ignores the raised barrier")
  local breaker = runPreparedStrike(
    "BRICK_BREAK",
    moveFacts("BRICK_BREAK", { power = 75, accuracy = 100, category = "physical", moveType = "fighting" }),
    FIXED_SEED,
    { combat = smallCombat() },
    function(_, ctx)
      raiseBarrier(ctx, "reflect")
      raiseBarrier(ctx, "lightscreen")
    end
  )
  Assert.equal(breaker.outcome.result, "hit", "the shattering strike connects")
  Assert.equal(breaker.dealt, 18, "the shattering strike lands its full staged damage")
  Assert.isFalse(breaker.ctx:hasBattleEffect(2, "reflect"), "the shattering strike drops the physical barrier")
  Assert.isFalse(breaker.ctx:hasBattleEffect(2, "lightscreen"), "the shattering strike drops the special barrier")
end

-- Live spread strikes apply the barrier before the spread reduction: the
-- two-target open strike lands 12 while the screened strike chains the
-- halved 2 into the spread floor(2*3072/4096) = 1 per hit for 6 total,
-- so the spread stage reads the screened intermediate on real health.
function T.live_spread_strikes_apply_the_barrier_first()
  damageOwner("barriers precede live spread reduction")
  local tackleFacts = function()
    return moveFacts("TACKLE", { power = 40, accuracy = 100, category = "physical", moveType = "normal" })
  end
  local spreadExtra = function()
    return {
      combat = smallCombat(),
      targets = { { combatant = 2 }, { combatant = 2 } },
    }
  end
  local open = runPreparedStrike("TACKLE", tackleFacts(), FIXED_SEED, spreadExtra(), nil)
  Assert.equal(open.outcome.result, "hit", "the open spread strike connects")
  Assert.equal(open.dealt, 12, "the open spread strike lands both hits")
  local screened = runPreparedStrike("TACKLE", tackleFacts(), FIXED_SEED, spreadExtra(), function(_, ctx)
    raiseBarrier(ctx, "reflect")
  end)
  Assert.equal(screened.outcome.result, "hit", "the screened spread strike connects")
  Assert.equal(screened.dealt, 6, "spread follows the live barrier on both hits")
end

-- A stilled sky spares the live charging grass strike: power 120 at the
-- small combat runs a pre-bonus 12, so the strike lands 7 under
-- answering rain, sand, and hail, 12 when the sky is stilled, and 12
-- under sun and clear skies on the identical charge stream.
function T.suppressed_skies_spare_the_live_charging_grass_strike()
  damageOwner("the sky guard owns the live grass penalty")
  local SequenceMoveState = SessionFixture.requirePresent(
    "libs.battle.src.gen4.SequenceMoveState",
    "Solar Beam damage probes carry its completed charge state"
  )
  local beamFacts = function()
    return moveFacts("SOLAR_BEAM", { power = 120, accuracy = 100, category = "special", moveType = "grass" })
  end
  ---@param weather string active field weather identity under the probe
  ---@param weatherSuppressed boolean whether a live ability stills the sky
  ---@return integer damage dealt by the live charging strike
  local function beamDealt(weather, weatherSuppressed)
    local probe = runPreparedStrike("SOLAR_BEAM", beamFacts(), 11, {
      combat = smallCombat(),
      weather = weather,
      weatherSuppressed = weatherSuppressed,
    }, function(_, ctx)
      SequenceMoveState.update(ctx, 1, { kind = "move", key = "SOLAR_BEAM" }, function(state)
        state.chargeMove = "SOLAR_BEAM"
        return state
      end)
    end)
    Assert.equal(probe.outcome.result, "hit", "the charging grass strike connects under " .. weather)
    return probe.dealt --[[@as integer]]
  end
  for _, weather in ipairs({ "rain", "sand", "hail" }) do
    Assert.equal(beamDealt(weather, false), 7, "the charging grass strike halves under answering " .. weather)
    Assert.equal(beamDealt(weather, true), 12, "the stilled sky spares the charging strike under " .. weather)
  end
  Assert.equal(beamDealt("sun", false), 12, "the charging grass strike holds under sun")
  Assert.equal(beamDealt("none", false), 12, "the charging grass strike holds under clear skies")
end

-- Defender-side held items scale the incoming strike behind the
-- defender species facts: DeepSeaScale doubles Clamperl's special
-- defense, Soul Dew lifts Latias and Latios special defense outside
-- the frontier, and Metal Powder doubles Ditto's defense (retail
-- CalcMoveDamage defender gates in battle_util.c).
function T.defender_held_items_scale_the_incoming_strike()
  damageOwner("defender holdings own their incoming strike scaling")
  local specialFacts = function()
    return moveFacts("THUNDERBOLT", { power = 30, accuracy = 100, category = "special", moveType = "electric" })
  end
  -- The grass defender resists: dealt totals stay under the fixture
  -- defender health so the scaling answers instead of the faint cap.
  local resistedSpecial = { foeSpecies = "CLAMPERL", defenderTypes = { [2] = { "grass" } } }
  local plainSpecial = runPreparedStrike("THUNDERBOLT", specialFacts(), FIXED_SEED, resistedSpecial)
  Assert.equal(plainSpecial.outcome.result, "hit", "the special probe connects")
  local scaledFacts = { foeSpecies = "CLAMPERL", defenderTypes = { [2] = { "grass" } } }
  local scaled = runPreparedStrike("THUNDERBOLT", specialFacts(), FIXED_SEED, scaledFacts, function(_, ctx)
    ctx:setHeldItem(2, "DEEPSEASCALE")
  end)
  Assert.equal(scaled.outcome.result, "hit", "the scaled special probe connects")
  Assert.isTrue(
    scaled.dealt --[[@as integer]] < plainSpecial.dealt --[[@as integer]],
    "deepseascale halves the incoming special strike (plain "
      .. tostring(plainSpecial.dealt)
      .. ", scaled "
      .. tostring(scaled.dealt)
      .. ")"
  )
  local physicalFacts = function()
    return moveFacts("TACKLE", { power = 40, accuracy = 100, category = "physical", moveType = "normal" })
  end
  local resistedPhysical = { foeSpecies = "DITTO", defenderTypes = { [2] = { "rock" } } }
  local plainPhysical = runPreparedStrike("TACKLE", physicalFacts(), FIXED_SEED, resistedPhysical)
  Assert.equal(plainPhysical.outcome.result, "hit", "the physical probe connects")
  local powderedFacts = { foeSpecies = "DITTO", defenderTypes = { [2] = { "rock" } } }
  local powdered = runPreparedStrike("TACKLE", physicalFacts(), FIXED_SEED, powderedFacts, function(_, ctx)
    ctx:setHeldItem(2, "METAL_POWDER")
  end)
  Assert.equal(powdered.outcome.result, "hit", "the powdered physical probe connects")
  Assert.isTrue(
    powdered.dealt --[[@as integer]] < plainPhysical.dealt --[[@as integer]],
    "metal powder halves the incoming physical strike (plain "
      .. tostring(plainPhysical.dealt)
      .. ", powdered "
      .. tostring(powdered.dealt)
      .. ")"
  )
  local dewedFacts = { foeSpecies = "LATIAS", defenderTypes = { [2] = { "grass" } } }
  local dewed = runPreparedStrike("THUNDERBOLT", specialFacts(), FIXED_SEED, dewedFacts, function(_, ctx)
    ctx:setHeldItem(2, "SOUL_DEW")
  end)
  Assert.equal(dewed.outcome.result, "hit", "the dewed special probe connects")
  Assert.isTrue(
    dewed.dealt --[[@as integer]] < plainSpecial.dealt --[[@as integer]],
    "soul dew lifts the defender special defense (plain "
      .. tostring(plainSpecial.dealt)
      .. ", dewed "
      .. tostring(dewed.dealt)
      .. ")"
  )
end

-- Soul Dew stays silent inside the frontier and the origin orb stays
-- silent for a transformed holder: the defender scaling threads the
-- frontier and transform facts beside the species (retail
-- CalcMoveDamage BATTLE_TYPE_FRONTIER and STATUS2_TRANSFORM gates).
function T.defender_scaling_honors_frontier_and_transform()
  damageOwner("defender scaling owns its frontier and transform gates")
  local specialFacts = function()
    return moveFacts("THUNDERBOLT", { power = 30, accuracy = 100, category = "special", moveType = "electric" })
  end
  local plainFacts = { foeSpecies = "LATIAS", defenderTypes = { [2] = { "grass" } } }
  local plain = runPreparedStrike("THUNDERBOLT", specialFacts(), FIXED_SEED, plainFacts)
  local frontierFacts = { foeSpecies = "LATIAS", frontier = true, defenderTypes = { [2] = { "grass" } } }
  local frontierDewed = runPreparedStrike("THUNDERBOLT", specialFacts(), FIXED_SEED, frontierFacts, function(_, ctx)
    ctx:setHeldItem(2, "SOUL_DEW")
  end)
  Assert.equal(frontierDewed.outcome.result, "hit", "the frontier probe connects")
  Assert.equal(
    frontierDewed.dealt,
    plain.dealt,
    "soul dew stays silent inside the frontier (plain "
      .. tostring(plain.dealt)
      .. ", frontier "
      .. tostring(frontierDewed.dealt)
      .. ")"
  )
  local ghostFacts = function()
    return moveFacts("SHADOW_BALL", { power = 20, accuracy = 100, category = "special", moveType = "ghost" })
  end
  local giratinaPlain = runPreparedStrike("SHADOW_BALL", ghostFacts(), FIXED_SEED, {
    userSpecies = "GIRATINA",
    defenderTypes = { [2] = { "fighting" } },
  })
  Assert.equal(giratinaPlain.outcome.result, "hit", "the origin probe connects")
  local transformed = runPreparedStrike("SHADOW_BALL", ghostFacts(), FIXED_SEED, {
    heldItem = "GRISEOUS_ORB",
    userSpecies = "GIRATINA",
    userTransformed = true,
    defenderTypes = { [2] = { "fighting" } },
  })
  Assert.equal(transformed.outcome.result, "hit", "the transformed probe connects")
  Assert.equal(
    transformed.dealt,
    giratinaPlain.dealt,
    "the origin orb stays silent for a transformed holder (plain "
      .. tostring(giratinaPlain.dealt)
      .. ", transformed "
      .. tostring(transformed.dealt)
      .. ")"
  )
  local origin = runPreparedStrike("SHADOW_BALL", ghostFacts(), FIXED_SEED, {
    heldItem = "GRISEOUS_ORB",
    userSpecies = "GIRATINA",
    defenderTypes = { [2] = { "fighting" } },
  })
  Assert.equal(origin.outcome.result, "hit", "the untransformed origin probe connects")
  Assert.isTrue(
    origin.dealt --[[@as integer]] > giratinaPlain.dealt --[[@as integer]],
    "the origin orb boosts an untransformed holder (plain "
      .. tostring(giratinaPlain.dealt)
      .. ", boosted "
      .. tostring(origin.dealt)
      .. ")"
  )
end

-- The metronome item multiplies power by ten plus consecutive turns
-- over ten: the second consecutive use strikes at one hundred ten
-- percent (retail DamageCalcDefault BOOST_REPEATED gate).
function T.metronome_item_scales_with_consecutive_use()
  damageOwner("the metronome item owns its streak multiplier")
  local facts = function()
    return moveFacts("TACKLE", { power = 20, accuracy = 100, category = "physical", moveType = "normal" })
  end
  local first = runPreparedStrike("TACKLE", facts(), FIXED_SEED, { heldItem = "METRONOME", metronomeTurns = 0 })
  Assert.equal(first.outcome.result, "hit", "the opening metronome strike connects")
  local second = runPreparedStrike("TACKLE", facts(), FIXED_SEED, { heldItem = "METRONOME", metronomeTurns = 1 })
  Assert.equal(second.outcome.result, "hit", "the repeated metronome strike connects")
  Assert.isTrue(
    second.dealt --[[@as integer]] > first.dealt --[[@as integer]],
    "the streak boosts the repeated strike (first "
      .. tostring(first.dealt)
      .. ", second "
      .. tostring(second.dealt)
      .. ")"
  )
end

-- Zoom Lens boosts accuracy only when moving after the target: the
-- strike reads the per-target action-done fact behind the boost
-- (retail CheckMoveHit HOLD_EFFECT_CRITRATE_UP_SLOWER gate).
function T.zoom_lens_boosts_accuracy_only_when_moving_last()
  damageOwner("zoom lens owns its moved-last gate")
  local accuracy = 50
  local seed = 2 -- source-order draws 33676, 28355, then accuracy roll 57
  local facts = function()
    return moveFacts("TACKLE", { power = 40, accuracy = accuracy, category = "physical", moveType = "normal" })
  end
  local function duelFor(movedLast)
    return { foeActed = movedLast, foeHurt = false, userHurt = false }
  end
  local first = runPreparedStrike("TACKLE", facts(), seed, { duel = duelFor(false) }, function(_, ctx)
    ctx:setHeldItem(1, "ZOOM_LENS")
  end)
  Assert.equal(first.outcome.result, "missed", "zoom lens misses moving first")
  local last = runPreparedStrike("TACKLE", facts(), seed, { duel = duelFor(true) }, function(_, ctx)
    ctx:setHeldItem(1, "ZOOM_LENS")
  end)
  Assert.equal(last.outcome.result, "hit", "zoom lens connects moving last")
end

-- Big Root lifts draining recovery by thirty percent: the holder
-- recovers thirteen eighths equivalent behind the boost (retail
-- DrainHalfDamageDealt LEECH_BOOST script).
function T.big_root_lifts_draining_recovery()
  damageOwner("big root owns its drain multiplier")
  local facts = function()
    return moveFacts("GIGA_DRAIN", { power = 60, accuracy = 100, category = "special", moveType = "grass" })
  end
  -- The shared probe snapshots health before its setup hook, so these
  -- probes wound the user in setup and compare absolute health after
  -- the strike instead of the snapshot-relative restoration.
  local function wound(ctx)
    ctx:damage(1, 20, { kind = "probe" })
  end
  ---@param probe table finished probe under inspection
  ---@return integer user health after the strike
  local function userHp(probe)
    return probe.ctx:damage(1, 0, { kind = "probe" }).before --[[@as integer]]
  end
  local plain = runStrike("GIGA_DRAIN", facts(), FIXED_SEED, {
    setup = wound,
  })
  Assert.equal(plain.outcome.result, "hit", "the plain drain connects")
  Assert.isTrue(plain.dealt --[[@as integer]] > 0, "the plain drain deals")
  local rooted = runStrike("GIGA_DRAIN", facts(), FIXED_SEED, {
    heldItem = "BIG_ROOT",
    setup = wound,
  })
  Assert.equal(rooted.outcome.result, "hit", "the rooted drain connects")
  Assert.equal(rooted.dealt, plain.dealt, "the root leaves damage alone")
  Assert.isTrue(
    userHp(rooted) > userHp(plain),
    "big root lifts the drain (plain user hp "
      .. tostring(userHp(plain))
      .. ", rooted user hp "
      .. tostring(userHp(rooted))
      .. ")"
  )
end

function T.big_root_modifies_liquid_ooze_before_the_damage_branch()
  damageOwner("drain prices Liquid Ooze after its item modifier")
  local NativeEffects = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native Heal Block definitions resolve for the Liquid Ooze probe"
  )
  local facts = moveFacts("GIGA_DRAIN", { power = 60, accuracy = 100, category = "special", moveType = "grass" })
  local plain = runStrike("GIGA_DRAIN", facts, FIXED_SEED, {
    abilities = { user = "NONE", foe = "LIQUID_OOZE" },
  })
  local rooted = runStrike("GIGA_DRAIN", facts, FIXED_SEED, {
    abilities = { user = "NONE", foe = "LIQUID_OOZE" },
    heldItem = "BIG_ROOT",
  })
  local drained = math.max(1, math.floor(plain.dealt / 2))
  Assert.equal(-plain.restored, drained, "Liquid Ooze applies the ordinary half-damage amount")
  Assert.equal(-rooted.restored, math.floor(drained * 130 / 100), "Big Root also boosts Liquid Ooze damage")

  local healBlocked = runStrike("GIGA_DRAIN", facts, FIXED_SEED, {
    abilities = { user = "NONE", foe = "LIQUID_OOZE" },
    heldItem = "BIG_ROOT",
    setup = function(ctx)
      local entry = ctx:entryOf(1)
      ctx:addBattleEffect(
        NativeEffects.definitionFor("healblock"),
        { kind = "active", combatant = 1, activation = entry.activation },
        { kind = "move", key = "HEAL_BLOCK", combatant = 2 },
        { version = 1, turns = 5 }
      )
    end,
  })
  Assert.equal(
    -healBlocked.restored,
    math.floor(drained * 130 / 100),
    "Heal Block does not suppress Liquid Ooze damage"
  )

  local magicGuard = runStrike("GIGA_DRAIN", facts, FIXED_SEED, {
    abilities = { user = "MAGIC_GUARD", foe = "LIQUID_OOZE" },
    heldItem = "BIG_ROOT",
  })
  Assert.equal(magicGuard.restored, 0, "Magic Guard prevents boosted Liquid Ooze damage")
end

-- Draining a heal-blocked holder restores nothing: the native drain
-- script refuses recovery under Heal Block before paying out (retail
-- DrainHalfDamageDealt heal-block gate).
function T.draining_a_heal_blocked_holder_restores_nothing()
  damageOwner("drain owns its heal-block gate")
  local NativeEffects = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "native definitions resolve for the heal-block probe"
  )
  local facts = function()
    return moveFacts("GIGA_DRAIN", { power = 60, accuracy = 100, category = "special", moveType = "grass" })
  end
  local blocked = runStrike("GIGA_DRAIN", facts(), FIXED_SEED, {
    setup = function(ctx)
      ctx:damage(1, 20, { kind = "probe" })
      local entry = ctx:entryOf(1)
      ctx:addBattleEffect(
        NativeEffects.definitionFor("healblock"),
        { kind = "active", combatant = 1, activation = entry.activation },
        { kind = "move", key = "HEAL_BLOCK", combatant = 2 },
        { version = 1, turns = 5 }
      )
    end,
  })
  Assert.equal(blocked.outcome.result, "hit", "the blocked drain connects")
  Assert.isTrue(blocked.dealt --[[@as integer]] > 0, "the blocked drain still deals damage")
  local ceiling = blocked.ctx:entryOf(1).maxHp --[[@as integer]]
  Assert.equal(blocked.ctx:damage(1, 0, { kind = "probe" }).before, ceiling - 20, "the blocked drain restores nothing")
end

-- Shell Bell stays silent on a full-health holder: the native
-- shell-bell script only answers a hurt attacker (retail
-- CheckItemEffectOnUTurn HP_RESTORE_ON_DMG hurt gate).
function T.shell_bell_stays_silent_on_a_full_health_holder()
  damageOwner("shell bell owns its hurt gate")
  local facts = function()
    return moveFacts("TACKLE", { power = 40, accuracy = 100, category = "physical", moveType = "normal" })
  end
  local probe = runPreparedStrike("TACKLE", facts(), FIXED_SEED, { heldItem = "SHELL_BELL" })
  Assert.equal(probe.outcome.result, "hit", "the ringing strike connects")
  local announced = false
  for _, event in
    ipairs(probe.state.outbox --[[@as table<integer, table<string, unknown>>]])
  do
    local record = event --[[@as table<string, unknown>]]
    if record.kind == "healed" then
      announced = true
    end
  end
  Assert.isFalse(announced, "a full-health holder rings nothing")
end

function T.attacker_damage_items_settle_once_from_total_move_damage()
  local facts = moveFacts("DOUBLE_KICK", { power = 30, accuracy = 100, category = "physical", moveType = "fighting" })
  local plain = runPreparedStrike("DOUBLE_KICK", facts, FIXED_SEED)
  local orb = runPreparedStrike("DOUBLE_KICK", facts, FIXED_SEED, { heldItem = "LIFE_ORB" })
  local recoil = math.max(1, math.floor(orb.ctx:entryOf(1).maxHp / 10))
  Assert.equal(
    plain.ctx:damage(1, 0, { kind = "probe" }).before - orb.ctx:damage(1, 0, { kind = "probe" }).before,
    recoil,
    "Life Orb recoils once after both hits"
  )

  local bell = runPreparedStrike("DOUBLE_KICK", facts, FIXED_SEED, { heldItem = "SHELL_BELL" }, function(_, ctx)
    ctx:damage(1, 20, { kind = "probe" })
  end)
  local expectedHeal = math.floor(bell.dealt / 8)
  Assert.equal(
    bell.ctx:damage(1, 0, { kind = "probe" }).before,
    bell.ctx:entryOf(1).maxHp - 20 + expectedHeal,
    "Shell Bell rounds the total accumulated damage once"
  )
  local doll = runPreparedStrike(
    "TACKLE",
    moveFacts("TACKLE", { power = 30, accuracy = 100, category = "physical", moveType = "normal" }),
    FIXED_SEED,
    { heldItem = "LIFE_ORB" },
    function(_, ctx)
      seedDoll(ctx, 2, 1000)
    end
  )
  Assert.equal(doll.dealt, 0, "the attack only damages the doll")
  Assert.equal(
    doll.ctx:damage(1, 0, { kind = "probe" }).before,
    doll.ctx:entryOf(1).maxHp,
    "a doll-only hit does not set native move success or trigger Life Orb"
  )

  local drainingFacts = moveFacts("GIGA_DRAIN", {
    power = 40,
    accuracy = 100,
    category = "special",
    moveType = "grass",
  })
  local drained = runPreparedStrike("GIGA_DRAIN", drainingFacts, FIXED_SEED, { heldItem = "LIFE_ORB" }, function(_, ctx)
    ctx:damage(1, ctx:entryOf(1).maxHp - 5, { kind = "probe" })
  end)
  Assert.equal(
    drained.ctx:damage(1, 0, { kind = "probe" }).before,
    5 + math.floor(drained.dealt / 2) - math.floor(drained.ctx:entryOf(1).maxHp / 10),
    "drain resolves before Life Orb settlement"
  )
end

function T.shell_bell_minimum_heal_is_one_hp()
  local probe = runPreparedStrike(
    "TACKLE",
    moveFacts("TACKLE", { power = 1, accuracy = 100, category = "physical", moveType = "normal" }),
    FIXED_SEED,
    { heldItem = "SHELL_BELL" },
    function(_, ctx)
      ctx:damage(1, 10, { kind = "probe" })
    end
  )
  Assert.equal(probe.dealt, 1, "the body takes one damage")
  Assert.equal(
    probe.ctx:damage(1, 0, { kind = "probe" }).before,
    probe.ctx:entryOf(1).maxHp - 9,
    "Shell Bell's native division restores at least one HP"
  )
end

function T.contact_recoil_uses_the_damaged_combatants_maximum_hp()
  local facts = moveFacts("TACKLE", {
    power = 40,
    accuracy = 100,
    category = "physical",
    moveType = "normal",
    contact = true,
  })
  local roughSkin = runPreparedStrike("TACKLE", facts, FIXED_SEED, {
    abilities = { user = "NONE", foe = "ROUGH_SKIN" },
  })
  Assert.equal(
    roughSkin.ctx:entryOf(1).maxHp - roughSkin.ctx:damage(1, 0, { kind = "probe" }).before,
    math.max(1, math.floor(roughSkin.ctx:entryOf(1).maxHp / 8)),
    "Rough Skin uses the attacker's maximum HP"
  )
  local aftermath = runPreparedStrike("TACKLE", facts, FIXED_SEED, {
    abilities = { user = "NONE", foe = "AFTERMATH" },
  }, function(_, ctx)
    local health = ctx:damage(2, 999999, { kind = "probe" })
    ctx:heal(2, 1 - health.after, { kind = "probe" })
  end)
  Assert.equal(
    aftermath.ctx:entryOf(1).maxHp - aftermath.ctx:damage(1, 0, { kind = "probe" }).before,
    math.max(1, math.floor(aftermath.ctx:entryOf(1).maxHp / 4)),
    "Aftermath uses the attacker's maximum HP"
  )
end

function T.multi_hit_stops_before_sampling_the_next_hit_after_attacker_faints()
  local probe = runPreparedStrike(
    "DOUBLE_KICK",
    moveFacts("DOUBLE_KICK", {
      power = 30,
      accuracy = 100,
      category = "physical",
      moveType = "fighting",
      contact = true,
    }),
    FIXED_SEED,
    { abilities = { user = "NONE", foe = "ROUGH_SKIN" } },
    function(_, ctx)
      local health = ctx:damage(1, 999999, { kind = "probe" })
      ctx:heal(1, 1 - health.after, { kind = "probe" })
    end
  )
  Assert.equal(probe.ctx:damage(1, 0, { kind = "probe" }).after, 0, "Rough Skin faints the attacker")
  Assert.equal(probe.stream:capture().calls, 3, "the fainted attacker spends no second-hit critical or damage draws")
  local summary = nil
  for _, event in ipairs(probe.state.outbox) do
    if event.kind == "multi-hit" then
      summary = event
    end
  end
  Assert.notNil(summary, "the interrupted multi-hit sequence still reports its connected count")
  Assert.equal(summary.payload.hits, 1, "the interrupted sequence reports the one connected hit")
end

function T.explosion_halves_defense_before_applying_the_defense_stage()
  local function run(moveKey)
    return runPreparedStrike(
      moveKey,
      moveFacts(moveKey, {
        power = 40,
        accuracy = 100,
        category = "physical",
        moveType = "normal",
      }),
      FIXED_SEED,
      {
        combat = {
          level = 50,
          attack = 120,
          defense = 182,
          rawAttack = 120,
          rawDefense = 91,
          attackStage = 0,
          defenseStage = 2,
        },
      }
    )
  end
  local ordinary = run("TACKLE")
  local explosion = run("EXPLOSION")
  Assert.isTrue(
    explosion.dealt > ordinary.dealt,
    "Explosion applies the Gen IV Defense-halving effect ("
      .. tostring(explosion.dealt)
      .. " vs "
      .. tostring(ordinary.dealt)
      .. ")"
  )
end

function T.jump_kick_crash_uses_the_prepared_damage_and_magic_guard()
  local stream = {
    nextU16 = function()
      return 99
    end,
  }
  local facts = moveFacts("JUMP_KICK", {
    power = 100,
    accuracy = 1,
    category = "physical",
    moveType = "fighting",
  })
  local crashed = runPreparedStrike("JUMP_KICK", facts, FIXED_SEED, { stream = stream })
  local backlash = crashed.ctx:entryOf(1).maxHp - crashed.ctx:damage(1, 0, { kind = "probe" }).before
  Assert.isTrue(backlash > 1, "a missed Jump Kick uses half its prepared damage")
  Assert.isTrue(backlash <= math.floor(crashed.ctx:entryOf(2).maxHp / 2), "crash damage caps at half target maximum HP")
  local guarded = runPreparedStrike("JUMP_KICK", facts, FIXED_SEED, {
    stream = stream,
    abilities = { user = "MAGIC_GUARD", foe = "NONE" },
  })
  Assert.equal(
    guarded.ctx:damage(1, 0, { kind = "probe" }).before,
    guarded.ctx:entryOf(1).maxHp,
    "Magic Guard prevents crash damage"
  )
end

function T.crash_damage_preserves_nonzero_minimum_rounding()
  local stream = {
    nextU16 = function()
      return 99
    end,
  }
  local facts = moveFacts("JUMP_KICK", {
    power = 1,
    accuracy = 1,
    category = "physical",
    moveType = "fighting",
  })
  local probe = runPreparedStrike("JUMP_KICK", facts, FIXED_SEED, {
    stream = stream,
    combat = {
      level = 50,
      attack = 1,
      defense = 1000,
      rawAttack = 1,
      rawDefense = 1000,
      attackStage = 0,
      defenseStage = 0,
    },
  })
  local lostHp = probe.ctx:entryOf(1).maxHp - probe.ctx:damage(1, 0, { kind = "probe" }).before
  Assert.equal(lostHp, 1, "a positive pending damage of one keeps one point after halving")
end

function T.semi_invulnerable_hit_flags_match_the_move_effect()
  local strike = function(moveKey, phase)
    return runPreparedStrike(
      moveKey,
      moveFacts(moveKey, {
        power = 40,
        accuracy = 100,
        category = "physical",
        moveType = moveKey == "EARTHQUAKE" and "ground" or "normal",
      }),
      FIXED_SEED,
      {
        targetFacts = { [2] = { semiInvulnerable = phase } },
      }
    )
  end
  local quakeAgainstDig = strike("EARTHQUAKE", "dig")
  local quakeAgainstGrounded = strike("EARTHQUAKE", nil)
  local quakeAgainstFly = strike("EARTHQUAKE", "fly")
  local tackleAgainstDig = strike("TACKLE", "dig")
  Assert.isTrue(quakeAgainstDig.dealt > 0, "Earthquake reaches a Dig target")
  Assert.isTrue(quakeAgainstDig.dealt > quakeAgainstGrounded.dealt, "Earthquake doubles power against Dig")
  Assert.equal(quakeAgainstFly.dealt, 0, "Earthquake cannot reach a flying target")
  Assert.equal(tackleAgainstDig.dealt, 0, "ordinary moves cannot reach a Dig target")
end

-- Jaboca and Rowap answer their matching splits: the physical berry
-- recoils physical hits and the special berry recoils special hits,
-- each spending itself for an eighth of attacker maximum (retail
-- CheckItemEffectOnHit RECOIL branches; the special branch carries no
-- U-turn exclusion, unlike the physical one).
function T.rowap_and_jaboca_answer_their_matching_splits()
  damageOwner("recoil berries own their split gates")
  ---@param probe table finished probe under inspection
  ---@return integer eighth-of-maximum recoil the probe attacker owes
  local function expectedRecoil(probe)
    local ceiling = probe.ctx:entryOf(1).maxHp --[[@as integer]]
    local recoil = math.floor(ceiling / 8)
    if recoil < 1 then
      recoil = 1
    end
    return recoil
  end
  local specialFacts =
    moveFacts("THUNDERBOLT", { power = 30, accuracy = 100, category = "special", moveType = "electric" })
  local rowap = runPreparedStrike("THUNDERBOLT", specialFacts, FIXED_SEED, nil, function(_, ctx)
    ctx:setHeldItem(2, "ROWAP_BERRY")
  end)
  Assert.equal(rowap.outcome.result, "hit", "the special strike connects")
  local plainSpecial = runPreparedStrike("THUNDERBOLT", specialFacts, FIXED_SEED)
  Assert.equal(
    plainSpecial.ctx:damage(1, 0, { kind = "probe" }).before - rowap.ctx:damage(1, 0, { kind = "probe" }).before,
    expectedRecoil(rowap),
    "rowap recoils an eighth"
  )
  Assert.isNil(rowap.ctx:heldItemOf(2), "rowap spends the berry")
  local physicalFacts = moveFacts("TACKLE", { power = 40, accuracy = 100, category = "physical", moveType = "normal" })
  local jaboca = runPreparedStrike("TACKLE", physicalFacts, FIXED_SEED, nil, function(_, ctx)
    ctx:setHeldItem(2, "JABOCA_BERRY")
  end)
  Assert.equal(jaboca.outcome.result, "hit", "the physical strike connects")
  local plainPhysical = runPreparedStrike("TACKLE", physicalFacts, FIXED_SEED)
  Assert.equal(
    plainPhysical.ctx:damage(1, 0, { kind = "probe" }).before - jaboca.ctx:damage(1, 0, { kind = "probe" }).before,
    expectedRecoil(jaboca),
    "jaboca recoils an eighth"
  )
  Assert.isNil(jaboca.ctx:heldItemOf(2), "jaboca spends the berry")
  local crossed = runPreparedStrike("THUNDERBOLT", specialFacts, FIXED_SEED, nil, function(_, ctx)
    ctx:setHeldItem(2, "JABOCA_BERRY")
  end)
  Assert.equal(crossed.outcome.result, "hit", "the crossed strike connects")
  Assert.equal(
    plainSpecial.ctx:damage(1, 0, { kind = "probe" }).before - crossed.ctx:damage(1, 0, { kind = "probe" }).before,
    0,
    "jaboca refuses special hits"
  )
  Assert.equal(crossed.ctx:heldItemOf(2), "JABOCA_BERRY", "the refused berry persists")
end

-- Pivot contact items price pre-switch: Jaboca recoils the U-turn
-- user, Sticky Barb passes to an empty-handed U-turn user, and Life
-- Orb recoils the U-turn user (retail pivot subscript
-- CheckItemEffectOnUTurn branches).
function T.pivot_contact_items_price_before_the_switch()
  damageOwner("pivot strikes own their pre-switch items")
  local facts = function()
    return moveFacts("U_TURN", {
      power = 40,
      accuracy = 100,
      category = "physical",
      moveType = "bug",
      contact = true,
    })
  end
  ---@param probe table finished probe under inspection
  ---@return integer eighth-of-maximum recoil the probe attacker owes
  local function expectedEighth(probe)
    local ceiling = probe.ctx:entryOf(1).maxHp --[[@as integer]]
    local recoil = math.floor(ceiling / 8)
    if recoil < 1 then
      recoil = 1
    end
    return recoil
  end
  local jaboca = runPreparedStrike("U_TURN", facts(), FIXED_SEED, nil, function(_, ctx)
    ctx:setHeldItem(2, "JABOCA_BERRY")
  end)
  Assert.equal(jaboca.outcome.result, "hit", "the pivot strike connects")
  local plain = runPreparedStrike("U_TURN", facts(), FIXED_SEED)
  Assert.equal(
    plain.ctx:damage(1, 0, { kind = "probe" }).before - jaboca.ctx:damage(1, 0, { kind = "probe" }).before,
    expectedEighth(jaboca),
    "jaboca recoils the pivot user"
  )
  Assert.isNil(jaboca.ctx:heldItemOf(2), "jaboca spends itself on the pivot")
  local sticky = runPreparedStrike("U_TURN", facts(), FIXED_SEED, nil, function(_, ctx)
    ctx:setHeldItem(2, "STICKY_BARB")
  end)
  Assert.equal(sticky.outcome.result, "hit", "the barbed pivot connects")
  Assert.equal(sticky.ctx:heldItemOf(1), "STICKY_BARB", "the pivot user takes the barb")
  Assert.isNil(sticky.ctx:heldItemOf(2), "the defender loses the barb")
  local orb = runPreparedStrike("U_TURN", facts(), FIXED_SEED, { heldItem = "LIFE_ORB" })
  Assert.equal(orb.outcome.result, "hit", "the boosted pivot connects")
  local ceiling = orb.ctx:entryOf(1).maxHp --[[@as integer]]
  local expected = math.floor(ceiling / 10)
  if expected < 1 then
    expected = 1
  end
  Assert.equal(
    plain.ctx:damage(1, 0, { kind = "probe" }).before - orb.ctx:damage(1, 0, { kind = "probe" }).before,
    expected,
    "life orb recoils the pivot user"
  )
end

-- King's Rock flinches through the U-turn pivot: the native flinch
-- check (TryItemFlinch) carries no U-turn gate and U-turn sets the
-- flinch move flag, so a low percent roll on the contact pivot still
-- marks the defender (retail battle_controller_player.c:3825).
function T.kings_rock_flinches_through_the_u_turn_pivot()
  damageOwner("u-turn owns its pre-switch flinch roll")
  local facts = moveFacts("U_TURN", {
    power = 10,
    accuracy = 100,
    category = "physical",
    moveType = "bug",
    contact = true,
    flags = { flinchEligible = true },
  })
  local stream = {
    nextU16 = function(_, label, _)
      if label == "kings_rock" then
        return 5
      end
      return 1
    end,
  }
  local probe = runPreparedStrike("U_TURN", facts, FIXED_SEED, {
    heldItem = "KINGS_ROCK",
    stream = stream,
    duel = { foeActed = false, foeHurt = false, userHurt = false },
  })
  Assert.equal(probe.outcome.result, "hit", "the pivot strike connects")
  Assert.isTrue(probe.ctx:hasBattleEffect(2, "flinch"), "the low roll marks the unacted defender through the pivot")
end

function T.kings_rock_rolls_before_eligibility_and_uses_the_native_move_flag()
  local function run(contact, flinchEligible, foeActed, foeAbility)
    local calls = 0
    local stream = {
      nextU16 = function(_, label)
        if label == "kings_rock" then
          calls = calls + 1
          return 0
        end
        return 1
      end,
    }
    local facts = moveFacts("TACKLE", {
      power = 10,
      accuracy = 100,
      category = "physical",
      moveType = "normal",
      contact = contact,
      flags = { flinchEligible = flinchEligible },
    })
    local probe = runPreparedStrike("TACKLE", facts, FIXED_SEED, {
      heldItem = "KINGS_ROCK",
      stream = stream,
      duel = { foeActed = foeActed, foeHurt = false, userHurt = false },
      abilities = { user = "NONE", foe = foeAbility or "NONE" },
    })
    Assert.equal(calls, 1, "every damaging body hit spends the item chance before recipient guards")
    return probe.ctx:hasBattleEffect(2, "flinch")
  end

  Assert.isFalse(run(true, false, false), "contact alone does not enable held-item flinch")
  Assert.isTrue(run(false, true, false), "noncontact moves can enable held-item flinch with native bit 5")
  Assert.isFalse(run(false, true, true), "an already-acted target still consumes the roll but cannot flinch")
  Assert.isFalse(run(false, true, false, "INNER_FOCUS"), "Inner Focus prevents flinch after the item roll")
  Assert.isFalse(run(false, true, false, "SHIELD_DUST"), "Shield Dust prevents flinch after the item roll")
end

function T.synchronize_waits_until_after_the_kings_rock_checkpoint()
  local order = {}
  local stream = {
    nextU16 = function(_, label)
      order[#order + 1] = label
      return 0
    end,
  }
  local facts = moveFacts("TACKLE", {
    power = 1,
    accuracy = 100,
    category = "physical",
    moveType = "normal",
    contact = true,
    flags = { contact = true, flinchEligible = true },
  })
  local probe = runPreparedStrike("TACKLE", facts, FIXED_SEED, {
    abilities = { user = "SYNCHRONIZE", foe = "STATIC" },
    heldItem = "KINGS_ROCK",
    stream = stream,
    duel = { foeActed = false, foeHurt = false, userHurt = false },
  }, function(state, ctx)
    BattleState.combatant(state, 1).mon.ability = "SYNCHRONIZE"
    BattleState.combatant(state, 2).mon.ability = "STATIC"
    local emit = ctx.emit
    ctx.emit = function(self, kind, cause, payload, audience, semantic)
      if kind == "ability" then
        order[#order + 1] = payload.key
      end
      return emit(self, kind, cause, payload, audience, semantic)
    end
  end)
  local staticIndex, kingIndex, synchronizeIndex
  for index, entry in ipairs(order) do
    if entry == "STATIC" then
      staticIndex = index
    elseif entry == "kings_rock" then
      kingIndex = index
    elseif entry == "SYNCHRONIZE" then
      synchronizeIndex = index
    end
  end
  Assert.isTrue(type(staticIndex) == "number", "Static resolves on the landed contact hit")
  Assert.isTrue(type(kingIndex) == "number", "King's Rock checks the hit after contact abilities")
  Assert.isTrue(
    type(synchronizeIndex) == "number",
    "Synchronize applies the reflected status after: " .. table.concat(order, ",")
  )
  Assert.isTrue(staticIndex < kingIndex, "contact ability effects precede King's Rock")
  Assert.isTrue(kingIndex < synchronizeIndex, "Synchronize follows King's Rock at AfterMoveEffects")
  Assert.equal(probe.ctx:statusOf(1), "paralysis", "the attacker receives Static and its reflection")
  Assert.equal(probe.ctx:statusOf(2), "paralysis", "the Synchronize holder receives the reflection")
end

-- Contact abilities answer the U-turn pivot pre-switch: the pivot
-- subscript re-triggers the on-hit ability check before the U-turn
-- flag is set (subscript_0175 TriggerAbilityOnHit), so Static still
-- paralyzes the departing user on a contact pivot.
function T.contact_abilities_answer_the_u_turn_pivot()
  damageOwner("u-turn owns its pre-switch ability check")
  local facts = moveFacts("U_TURN", {
    power = 10,
    accuracy = 100,
    category = "physical",
    moveType = "bug",
    contact = true,
  })
  local stream = {
    nextU16 = function(_, label, _)
      if label == "contact_chance" then
        return 0
      end
      return 1
    end,
  }
  local probe =
    runPreparedStrike("U_TURN", facts, FIXED_SEED, { abilities = { user = "NONE", foe = "STATIC" }, stream = stream })
  Assert.equal(probe.outcome.result, "hit", "the pivot strike connects")
  local sparked = false
  for _, event in
    ipairs(probe.state.outbox --[[@as table<integer, table<string, unknown>>]])
  do
    local record = event --[[@as table<string, unknown>]]
    if record.kind == "ability" then
      local payload = record.payload --[[@as table<string, unknown>]]
      if payload.key == "STATIC" then
        sparked = true
      end
    end
  end
  Assert.isTrue(sparked, "static answers the contact pivot pre-switch")
end

function T.substitute_hits_complete_the_after_move_controller_phases()
  damageOwner("a connected substitute strike reaches its controller checkpoints")
  local NativeEffectHandlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "substitute owns its active health behind the effect bag"
  )
  local phases = {}
  local probe = runPreparedStrike(
    "TACKLE",
    moveFacts("TACKLE", { power = 10, accuracy = 100, category = "physical", moveType = "normal" }),
    FIXED_SEED,
    {
      settleHitCheckpoint = function(_, phase)
        phases[#phases + 1] = phase
      end,
    },
    function(_, ctx)
      local activation = ctx:entryOf(2).activation
      ctx:addBattleEffect(
        NativeEffectHandlers.definitionFor("substitute"),
        { kind = "active", combatant = 2, activation = activation },
        { kind = "move", key = "SUBSTITUTE" },
        { version = 1, hp = 1 }
      )
    end
  )
  Assert.equal(probe.outcome.result, "hit", "the strike is absorbed by the doll")
  Assert.equal(probe.dealt, 0, "the absorbed strike does not damage body health")
  Assert.deepEqual(phases, { "entry", "target_items", "field_sweep" }, "the doll hit reaches every controller phase")
end

function T.contact_status_abilities_skip_the_trigger_roll_for_statused_users()
  local calls = 0
  local stream = {
    nextU16 = function(_, label)
      if label == "contact_chance" then
        calls = calls + 1
      end
      return 0
    end,
  }
  local facts = moveFacts("TACKLE", {
    power = 10,
    accuracy = 100,
    category = "physical",
    moveType = "normal",
    contact = true,
  })
  runPreparedStrike("TACKLE", facts, FIXED_SEED, {
    abilities = { user = "NONE", foe = "STATIC" },
    stream = stream,
  }, function(_, ctx)
    ctx:applyStatus(1, "burn", {}, { kind = "probe" })
  end)
  Assert.equal(calls, 0, "contact status eligibility prevents consuming the ability trigger roll")
end

function T.contact_ability_status_bypasses_safeguard_on_its_recipient()
  local NativeEffectHandlers = SessionFixture.requirePresent(
    "libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers",
    "Safeguard uses the registered side-effect definition"
  )
  local facts = moveFacts("TACKLE", {
    power = 10,
    accuracy = 100,
    category = "physical",
    moveType = "normal",
    contact = true,
  })
  local probe = runPreparedStrike("TACKLE", facts, FIXED_SEED, {
    abilities = { user = "NONE", foe = "STATIC" },
    stream = {
      nextU16 = function()
        return 0
      end,
    },
  }, function(_, ctx)
    local entry = ctx:entryOf(1)
    ctx:addBattleEffect(
      NativeEffectHandlers.definitionFor("safeguard"),
      { kind = "side", side = entry.side },
      { kind = "move", key = "SAFEGUARD" },
      { version = 1, turns = 5 }
    )
  end)
  Assert.equal(probe.ctx:statusOf(1), "paralysis", "Static bypasses the attacker's Safeguard")
  local abilityIndex = nil
  local synchronizeIndex = nil
  for _, event in ipairs(probe.state.outbox) do
    if event.kind == "ability" and event.payload.key == "STATIC" then
      abilityIndex = event.sequence
    elseif event.kind == "ability" and event.payload.key == "SYNCHRONIZE" then
      synchronizeIndex = event.sequence
    end
  end
  Assert.isTrue(type(abilityIndex) == "number", "Static announces its admitted contact condition")
  Assert.isNil(synchronizeIndex, "the unaffected target does not reflect a condition")
end

function T.zero_damage_false_swipe_does_not_trigger_contact_abilities()
  local contactRolls = 0
  local stream = {
    nextU16 = function(_, label)
      if label == "contact_chance" then
        contactRolls = contactRolls + 1
      end
      return 0
    end,
  }
  local facts = moveFacts("FALSE_SWIPE", {
    power = 10,
    accuracy = 100,
    category = "physical",
    moveType = "normal",
    contact = true,
  })
  local probe = runPreparedStrike("FALSE_SWIPE", facts, FIXED_SEED, {
    abilities = { user = "NONE", foe = "STATIC" },
    stream = stream,
  }, function(_, ctx)
    local health = ctx:damage(2, 999999, { kind = "probe" })
    ctx:heal(2, 1 - health.after, { kind = "probe" })
  end)

  Assert.equal(probe.dealt, 0, "False Swipe deals no body damage to a one-HP target")
  Assert.equal(contactRolls, 0, "zero body damage does not consume Static's trigger roll")
  Assert.equal(probe.ctx:statusOf(1), nil, "zero body damage does not paralyze the attacker")
end

-- U-turn strikes for damage before pivoting: the pivot step runs the
-- ordinary striker, then announces the strike-and-leave intent on a
-- landed hit with a standing user (retail pivot subscript).
function T.u_turn_strikes_for_damage_before_pivoting()
  damageOwner("u-turn owns its pivot strike")
  local facts = moveFacts("U_TURN", {
    power = 10,
    accuracy = 100,
    category = "physical",
    moveType = "bug",
    contact = true,
  })
  local probe = runPreparedStrike("U_TURN", facts, FIXED_SEED, { benched = true })
  Assert.equal(probe.outcome.result, "hit", "the pivot strike connects")
  Assert.isTrue(probe.dealt --[[@as integer]] > 0, "u-turn deals striker damage")
  local pivoted = false
  for _, event in
    ipairs(probe.state.outbox --[[@as table<integer, table<string, unknown>>]])
  do
    local record = event --[[@as table<string, unknown>]]
    if record.kind == "switch-intent" then
      pivoted = true
      Assert.equal(
        (record.payload --[[@as table<string, unknown>]]).mode,
        "strike-and-leave",
        "the pivot announces its mode"
      )
    end
  end
  Assert.isTrue(pivoted, "the landed pivot announces its switch")
end

-- subscript_0175_PivotMove gates: felling a defender whose party still
-- stands pivots; felling the defender's last standing mon
-- (CheckBlackOut over BtlCmd_CheckWhiteout's party HP sum), a user
-- with no living reserve (TryReplaceFaintedMon), and a user felled by
-- its own Life Orb backlash all keep the user in place. The gates live
-- in the pivot step beside the ordinary striker, so pre-wounded probes
-- cover them without a session journey.
function T.pivot_strikes_follow_the_whiteout_reserve_and_user_gates()
  damageOwner("u-turn owns its pivot gates")
  local facts = function()
    return moveFacts("U_TURN", {
      power = 10,
      accuracy = 100,
      category = "physical",
      moveType = "bug",
      contact = true,
    })
  end
  ---@param probe table finished probe under inspection
  ---@return boolean true when the probe announced a strike-and-leave intent
  local function pivoted(probe)
    for _, event in
      ipairs(probe.state.outbox --[[@as table<integer, table<string, unknown>>]])
    do
      local record = event --[[@as table<string, unknown>]]
      if record.kind == "switch-intent" then
        return true
      end
    end
    return false
  end
  local function wound(_, ctx)
    local ceiling = ctx:entryOf(2).maxHp --[[@as integer]]
    ctx:damage(2, ceiling - 1, { kind = "probe" })
  end
  local felled = runPreparedStrike("U_TURN", facts(), FIXED_SEED, { benched = true }, wound)
  Assert.equal(felled.outcome.result, "hit", "the felling pivot connects")
  Assert.equal(felled.dealt, 1, "the felling strike deals the last point")
  Assert.isTrue(pivoted(felled), "felling a defender whose party stands still pivots")
  local whiteout = runPreparedStrike("U_TURN", facts(), FIXED_SEED, { benched = true }, function(state, ctx)
    wound(state, ctx)
    BattleState.combatant(state, 4).hp = 0
  end)
  Assert.isFalse(pivoted(whiteout), "felling the defender's last standing mon keeps the user in place")
  local alone = runPreparedStrike("U_TURN", facts(), FIXED_SEED)
  Assert.equal(alone.outcome.result, "hit", "the reserveless pivot connects")
  Assert.isFalse(pivoted(alone), "a user without a living reserve stays in place")
  local ceiling = felled.ctx:entryOf(1).maxHp --[[@as integer]]
  local recoil = math.floor(ceiling / 10)
  if recoil < 1 then
    recoil = 1
  end
  local backlash = runPreparedStrike(
    "U_TURN",
    facts(),
    FIXED_SEED,
    { heldItem = "LIFE_ORB", benched = true },
    function(_, ctx)
      ctx:damage(1, ceiling - recoil, { kind = "probe" })
    end
  )
  Assert.equal(backlash.outcome.result, "hit", "the recoiling pivot connects")
  Assert.equal(backlash.ctx:damage(1, 0, { kind = "probe" }).after, 0, "the backlash fells its user")
  Assert.isTrue(backlash.ctx:damage(2, 0, { kind = "probe" }).after > 0, "the defender survives the recoil leg")
  Assert.isFalse(pivoted(backlash), "the recoil knockout announces no pivot")
end

return { tests = T }
