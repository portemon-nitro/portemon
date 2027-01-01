-- Unit coverage for the private event-time playback facts: route
-- selection for every emitted kind, suppression flags, deterministic
-- visual seeds without stream draws, actor/target resolution against
-- live entries, move pair and phase facts, turn-global hit ordinals,
-- and mechanics invariance across decorated runs. Pure projections run
-- over small synthetic states; transcript comparisons run the real
-- native session with fixed seeds.

local Assert = require("tests.support.Assert")
local PresentationFacts = require("libs.battle.src.gen4.PresentationFacts")
local SessionFixture = require("libs.battle.tests.session_fixture")

local T = {}

---@return table<string, unknown> minimal live state with two entered combatants on opposing sides
local function twoUpState()
  return {
    turnStrikeOrdinal = 0,
    sequence = 0,
    combatants = {
      [1] = { participant = 1, hp = 20, maxHp = 25, active = { position = 1, activation = 7 } },
      [2] = { participant = 2, hp = 18, maxHp = 22, active = { position = 2, activation = 9 } },
    },
    participants = {
      [1] = { side = 1, controller = "alpha" },
      [2] = { side = 2, controller = "beta" },
    },
  }
end

---@param kind string event kind under emission
---@param cause table<string, unknown> semantic cause under emission
---@param payload table<string, unknown> event payload under emission
---@param sequence integer sequence ordinal under emission
---@return table<string, unknown> bare event as the emitters build it before decoration
local function bareEvent(kind, cause, payload, sequence)
  return {
    sequence = sequence,
    kind = kind,
    cause = cause,
    audience = "public",
    payload = payload,
    observation = {
      hp = { [1] = 20, [2] = 18 },
      combatants = {
        [1] = { participant = 1, position = 1, activation = 7, hp = 20, maxHp = 25, side = 1 },
        [2] = { participant = 2, position = 2, activation = 9, hp = 18, maxHp = 22, side = 2 },
      },
    },
  }
end

-- No kind carries route authority: decorated events expose identities
-- and the frozen context, while root selection reads only the
-- producer's semantic facts. Unknown kinds keep their honest
-- identity instead of vanishing.
function T.no_kind_carries_route_authority()
  local kinds = {
    "move-used",
    "struck",
    "missed",
    "protected",
    "charged",
    "delayed",
    "substitute-broke",
    "healed",
    "tick",
    "faint",
    "transformed",
    "status",
    "stage",
    "status-gate",
    "switch",
    "item",
    "exp",
    "destiny-bond",
    "grudge",
    "mystery-kind",
  }
  local state = twoUpState()
  for _, kind in ipairs(kinds) do
    local event = bareEvent(kind, { key = "TACKLE" }, { target = 2 }, 90)
    PresentationFacts.decorate(state, event, nil)
    Assert.isNil(event.flowKey, "no kind writes a flow route: " .. kind)
    Assert.isNil(event.effectKey, "no kind writes an effect route: " .. kind)
    Assert.isNil(event.suppression, "no kind writes suppression flags: " .. kind)
    Assert.isTrue(type(event.presentation) == "table", "every kind freezes its context: " .. kind)
  end
end

-- Occurrence-derived seeds never enter animation facts: visual
-- variation flows only from the screen-owned battle visual stream and
-- the boot SPL stream, never from event identity arithmetic.
function T.no_occurrence_derived_seed_enters_animation_facts()
  local state = twoUpState()
  for _, sequence in ipairs({ 1, 2 }) do
    local event = bareEvent("struck", { key = "TACKLE" }, { target = 2, hitIndex = 1, damage = 4 }, sequence)
    PresentationFacts.decorate(state, event, nil)
    Assert.isNil(event.visualSeed, "sequence " .. sequence .. " decorates with no visual seed")
  end
  local seeded = bareEvent("struck", { key = "TACKLE" }, { target = 2, hitIndex = 1, damage = 4 }, 7)
  seeded.visualSeed = 4242
  PresentationFacts.decorate(state, seeded, nil)
  Assert.isNil(seeded.visualSeed, "a carried seed is stripped before it can reach animation cues")
end

-- Move-route selections name the executed move; other kinds select no route.
function T.move_routes_name_the_executed_move()
  -- Route authority moved with the facts: the selector reads
  -- event.presentation execution records, never a kind table here.
  -- This name stays reserved for the execution-identity contract
  -- below: selected and executed identities travel apart.
  local state = twoUpState()
  local scope = {
    actor = { combatant = 1, activation = 7 },
    targets = { { combatant = 2 } },
    requestedMove = "TAIL_WHIP",
    executingMove = "TAIL_WHIP",
  }
  local event = bareEvent("move-used", { key = "TAIL_WHIP" }, { user = 1, targets = 1 }, 31)
  PresentationFacts.decorate(state, event, scope)
  Assert.equal(event.move.selected, "TAIL_WHIP", "uses keep their selected identity")
  Assert.equal(event.move.executed, "TAIL_WHIP", "uses keep their executed identity")
end

-- Decoration names the true user and recipient from the executing
-- scope, keeps the requested and executed move pair apart, and stamps
-- the charge phase on charging turns.
function T.decoration_names_the_true_user_and_move_pair()
  local state = twoUpState()
  local scope = {
    actor = { combatant = 1, activation = 7 },
    targets = { { combatant = 2 } },
    requestedMove = "METRONOME",
    executingMove = "TACKLE",
  }
  local event = bareEvent("struck", { key = "TACKLE" }, { target = 2, hitIndex = 1, damage = 4 }, 11)
  PresentationFacts.decorate(state, event, scope)
  Assert.equal(#event.actors, 1, "the strike names its single user")
  Assert.equal(event.actors[1].combatant, 1, "the user is the true attacker, never a nearby battler")
  Assert.equal(event.actors[1].activation, 7, "the user carries its stable entry token")
  Assert.equal(event.actors[1].side, 1, "the user carries its side")
  Assert.equal(#event.targets, 1, "the strike names its single recipient")
  Assert.equal(event.targets[1].combatant, 2, "the recipient is the true target")
  Assert.equal(event.move.selected, "METRONOME", "the selected identity survives beside the execution")
  Assert.equal(event.move.executed, "TACKLE", "the executed identity never collapses into the selection")
  Assert.equal(event.move.phase, "direct", "ordinary strikes carry the direct phase")
  Assert.isNil(event.flowKey, "strikes select no kind-derived route")
  Assert.isNil(event.effectKey, "strikes route only through producer facts")
  Assert.isNil(event.visualSeed, "strikes carry no occurrence-derived visual seed")
  Assert.equal(#event.checkpoints, 2, "strikes keep every ordered display checkpoint")
  Assert.equal(event.checkpoints[1].hp, 20, "checkpoints keep displayed health in combatant order")
  Assert.equal(event.checkpoints[1].maxHp, 25, "checkpoints keep the health ceiling")
  local charged = bareEvent("charged", { key = "SOLAR_BEAM" }, { target = 1 }, 12)
  PresentationFacts.decorate(state, charged, scope)
  Assert.equal(charged.move.executed, "SOLAR_BEAM", "a stale scope never lends its move to another execution")
  Assert.equal(charged.move.phase, "charge", "charging turns carry their phase")
end

-- A stale scope from an earlier strike never lends its user to another
-- move: causes select their own scope by execution identity.
function T.stale_scopes_never_lend_their_user()
  local state = twoUpState()
  local scope = {
    actor = { combatant = 1, activation = 7 },
    targets = { { combatant = 2 } },
    requestedMove = "TACKLE",
    executingMove = "TACKLE",
  }
  local event = bareEvent("struck", { key = "EMBER" }, { target = 2, hitIndex = 1, damage = 4 }, 13)
  PresentationFacts.decorate(state, event, scope)
  Assert.equal(event.move.selected, "EMBER", "the selection follows the ordering cause")
  Assert.equal(event.move.executed, "EMBER", "the execution follows the ordering cause")
end

-- Sequence ordinals are local to their move, while the payload preserves
-- the native target hit index and the actual sequence total.
function T.multi_hit_occurrences_keep_sequence_local_ordinals_and_totals()
  local state = twoUpState()
  local scope = {
    actor = { combatant = 1, activation = 7 },
    targets = { { combatant = 2 } },
    requestedMove = "BULLET_SEED",
    executingMove = "BULLET_SEED",
  }
  local ordinals = {}
  for index = 1, 3 do
    local event = bareEvent("struck", { key = "BULLET_SEED" }, {
      target = 2,
      hitIndex = 1,
      damage = 1,
      sequenceHitIndex = index,
      sequenceHitTotal = 3,
    }, 20 + index)
    PresentationFacts.decorate(state, event, scope)
    ordinals[#ordinals + 1] = event.move.hitOrdinal
    Assert.equal(event.move.hitCount, 3, "each hit names the full local sequence length")
    Assert.equal(event.payload.hitIndex, 1, "the native target index stays untouched")
  end
  Assert.deepEqual(ordinals, { 1, 2, 3 }, "occurrences increase without gaps in source order")

  local nextSequence = bareEvent(
    "struck",
    { key = "BULLET_SEED" },
    { target = 2, hitIndex = 1, damage = 1, sequenceHitIndex = 1, sequenceHitTotal = 2 },
    24
  )
  PresentationFacts.decorate(state, nextSequence, scope)
  Assert.equal(nextSequence.move.hitOrdinal, 1, "the next action starts its local ordinal again")
  Assert.equal(nextSequence.move.hitCount, 2, "the next action owns its own total")
end

-- Replacements name their arrival as the actor and their departure as
-- the target, carrying the departure token the cause still knows.
function T.replacements_name_arrival_and_departure_apart()
  local state = twoUpState()
  state.combatants[2] = { participant = 2, hp = 0, maxHp = 22, active = nil }
  state.combatants[4] = { participant = 2, hp = 20, maxHp = 20, active = { position = 2, activation = 11 } }
  local event = bareEvent(
    "switch",
    { kind = "faint", combatant = 2, activation = 9 },
    { position = 2, from = 2, to = 4 },
    30
  )
  PresentationFacts.decorate(state, event, nil)
  Assert.equal(#event.actors, 1, "the replacement names its arrival")
  Assert.equal(event.actors[1].combatant, 4, "the arrival is the incoming battler")
  Assert.equal(event.actors[1].activation, 11, "the arrival carries its own entry token")
  Assert.equal(#event.targets, 1, "the replacement names its departure")
  Assert.equal(event.targets[1].combatant, 2, "the departure is the prior occupant")
  Assert.equal(event.targets[1].activation, 9, "the departure keeps the token the cause still knows")
  Assert.isNil(event.flowKey, "replacements select no kind-derived route")
end

-- A resolved variable power snapshots onto the playback move fact only
-- for its own execution: the pinned scope value rides beside the move
-- pair, scopes without a resolved value omit the fact, a stale scope
-- never lends its value to another execution, and malformed values fail
-- loudly instead of publishing a guess.
function T.resolved_power_snapshots_only_for_its_own_execution()
  local state = twoUpState()
  local scope = {
    actor = { combatant = 1, activation = 7 },
    targets = { { combatant = 2 } },
    requestedMove = "MAGNITUDE",
    executingMove = "MAGNITUDE",
    animationPower = 90,
  }
  local event = bareEvent("struck", { key = "MAGNITUDE" }, { target = 2, hitIndex = 1, damage = 4 }, 14)
  PresentationFacts.decorate(state, event, scope)
  Assert.equal(event.move.power, 90, "the resolved value rides beside the move pair")
  scope.animationPower = 10
  Assert.equal(event.move.power, 90, "later scope edits never rewrite the emitted fact")
  local plain = bareEvent("struck", { key = "TACKLE" }, { target = 2, hitIndex = 1, damage = 4 }, 15)
  PresentationFacts.decorate(state, plain, {
    actor = { combatant = 1, activation = 7 },
    targets = { { combatant = 2 } },
    requestedMove = "TACKLE",
    executingMove = "TACKLE",
  })
  Assert.isNil(plain.move.power, "scopes without a resolved value omit the fact")
  local stale = bareEvent("struck", { key = "EMBER" }, { target = 2, hitIndex = 1, damage = 4 }, 16)
  PresentationFacts.decorate(state, stale, scope)
  Assert.isNil(stale.move.power, "a stale scope never lends its value to another execution")
  for _, bad in ipairs({ 1.5, -1, 65536, "90" }) do
    local broken = bareEvent("struck", { key = "MAGNITUDE" }, { target = 2, hitIndex = 1, damage = 4 }, 17)
    local tainted = {
      actor = { combatant = 1, activation = 7 },
      targets = { { combatant = 2 } },
      requestedMove = "MAGNITUDE",
      executingMove = "MAGNITUDE",
      animationPower = bad,
    }
    Assert.throws(function()
      PresentationFacts.decorate(state, broken, tainted)
    end, "a malformed resolved value fails loudly: " .. tostring(bad))
  end
end

-- Move-ordered causes carry their typed kind while lifecycle causes keep
-- theirs; decoration never rewrites an existing kind.
function T.move_causes_carry_their_typed_kind()
  local state = twoUpState()
  local struck = bareEvent("struck", { key = "TACKLE" }, { target = 2, hitIndex = 1, damage = 4 }, 40)
  PresentationFacts.decorate(state, struck, nil)
  Assert.equal(struck.cause.kind, "move", "move-ordered causes name their kind")
  Assert.equal(struck.cause.key, "TACKLE", "the move identity stays beside its kind")
  local gated = bareEvent("status-gate", { kind = "status-gate", combatant = 1 }, { combatant = 1, key = "sleep" }, 41)
  PresentationFacts.decorate(state, gated, nil)
  Assert.equal(gated.cause.kind, "status-gate", "lifecycle causes keep their kind")
  Assert.equal(#gated.actors, 1, "gate events name their gated battler")
  Assert.equal(gated.actors[1].combatant, 1, "the gated battler is the true subject")
end

-- Identical seeds replay identical mechanics with projection on: event
-- kinds, sequences, payloads, and terminal captures match exactly, so
-- reading facts never moves health, order, or randomness.
function T.identical_seeds_replay_identical_mechanics_with_projection()
  local function executorOwner()
    return SessionFixture.requirePresent(
      "libs.battle.src.gen4.HgssSessionExecutor",
      "the private native lifecycle owns sessions"
    )
  end
  local function content(formats)
    local ContentBuilder = require("libs.content.src.ContentBuilder")
    local BattleBehaviorBuilder = require("libs.battle.src.BattleBehaviorBuilder")
    local BattleContent = require("libs.battle.src.BattleContent")
    local NativeTypeChart = require("libs.battle.src.gen4.NativeTypeChart")
    local Executor = executorOwner()
    local builder = ContentBuilder.new()
    NativeTypeChart.install(builder, "native-facts-twins")
    local behaviors = BattleBehaviorBuilder.new()
    behaviors:registerRuleset(
      Executor.RULESET,
      { key = Executor.RULESET, chart = Executor.RULESET },
      "native-facts-twins"
    )
    for _, key in ipairs(formats) do
      behaviors:registerFormat(key, { key = key }, "native-facts-twins")
    end
    return BattleContent.new(builder:freeze(), behaviors:freeze())
  end
  local function combatant(id, seed)
    local entry = SessionFixture.combatant(id, seed)
    entry.mon.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
    return entry
  end
  local function factsFor(seeds)
    local CatalogFixture = require("libs.mons.tests.catalog_fixture")
    local catalog = CatalogFixture.makeCatalog()
    local facts = {
      TACKLE = catalog:move("TACKLE"),
      STRUGGLE = { power = 50, accuracy = 100, category = "physical", moveType = "normal", priority = 0 },
    }
    return facts
  end
  local function speciesFor(seeds)
    local CatalogFixture = require("libs.mons.tests.catalog_fixture")
    local catalog = CatalogFixture.makeCatalog()
    local facts = {}
    for _, seed in ipairs(seeds) do
      local mon = seed.mon
      local record = catalog:species(mon.species)
      local bucket = facts[mon.species]
      if bucket == nil then
        bucket = {}
        facts[mon.species] = bucket
      end
      local form = catalog:form(mon.species, mon.form)
      local types = {}
      for _, key in ipairs(form.types) do
        types[#types + 1] = key
      end
      bucket[mon.form] = {
        baseStats = form.baseStats,
        growthCurve = catalog:growthCurve(record.growthCurve),
        types = types,
        levelUpMoves = form.levelUpMoves,
        baseExpYield = record.baseExpYield,
        evYield = record.evYield,
        genderRatio = record.genderRatio,
      }
    end
    return facts
  end
  local function runTwin()
    local Executor = executorOwner()
    local alpha = { combatant(1, 11) }
    local beta = { combatant(2, 23) }
    local seeds = { alpha[1], beta[1] }
    local session = Executor.new({
      ruleset = Executor.RULESET,
      format = "test:native-facts-twins",
      sides = { SessionFixture.side(1, { 1 }), SessionFixture.side(2, { 2 }) },
      participants = {
        SessionFixture.participant(1, 1, "alpha", alpha),
        SessionFixture.participant(2, 2, "beta", beta),
      },
      positions = {
        SessionFixture.position(1, 1, { 1 }, alpha[1].id),
        SessionFixture.position(2, 2, { 2 }, beta[1].id),
      },
      inventories = {},
      environment = { weather = "none" },
      random = { seed = 0x1BADB002 },
      formatState = {},
      moveFacts = factsFor(seeds),
      speciesFacts = speciesFor(seeds),
    }, content({ "test:native-facts-twins" }))
    local frame = SessionFixture.driveUntilSettled(session)
    local function requestFor(waiting, controller)
      for _, request in ipairs(waiting.request.requests) do
        if request.controller == controller then
          return request
        end
      end
      error("no request for " .. controller)
    end
    local alphaRequest = requestFor(frame, "alpha")
    local betaRequest = requestFor(frame, "beta")
    local alphaActor = assert(alphaRequest.actors[1])
    local betaActor = assert(betaRequest.actors[1])
    session:submit(SessionFixture.replyFor(alphaRequest, {
      SessionFixture.attackChoice(alphaActor, 0, SessionFixture.positionTarget(2)),
    }))
    session:submit(SessionFixture.replyFor(betaRequest, {
      SessionFixture.attackChoice(betaActor, 0, SessionFixture.positionTarget(1)),
    }))
    local turn = session:advance(1024)
    local snapshot = session:capture()
    session:dispose()
    return { events = turn.events, capture = snapshot }
  end
  local first = runTwin()
  local second = runTwin()
  local function mechanicsOf(events)
    local out = {}
    for _, event in ipairs(events) do
      out[#out + 1] = {
        sequence = event.sequence,
        kind = event.kind,
        cause = event.cause,
        payload = event.payload,
      }
    end
    return out
  end
  Assert.deepEqual(
    mechanicsOf(first.events),
    mechanicsOf(second.events),
    "one seed replays one mechanics transcript beside its facts"
  )
  Assert.deepEqual(first.capture, second.capture, "one seed replays one terminal state beside its facts")
end

-- BattleSystem_GetMoveTarget binds user, user-side, and field ranges to
-- the attacker, so a foe's field move animates on the foe even though
-- the player slot leads its recipients.
function T.self_and_field_ranges_animate_on_their_attacker()
  local player = { combatant = 1, activation = 1 }
  local foe = { combatant = 2, activation = 2 }
  for _, range in ipairs({ 16, 32, 64 }) do
    Assert.equal(
      PresentationFacts.executionDefender({ range = range }, foe, { player, foe }),
      foe,
      "range " .. range .. " animates on its attacker"
    )
  end
  Assert.equal(
    PresentationFacts.executionDefender({ range = 8 }, foe, { player, foe }),
    player,
    "spread ranges animate on their first recipient"
  )
  Assert.equal(PresentationFacts.executionDefender(nil, foe, {}), foe, "range-less recipients fall back to the user")
end

-- Suppressed weather zeroes the whole field condition: rain plus
-- Gravity under suppression freezes no field conditions and weather
-- none, exactly like the source zeroed condition value.
function T.suppressed_weather_zeroes_every_field_condition()
  local state = twoUpState()
  state.effectBag = {
    capture = function()
      return {
        { key = "raindance", scope = { kind = "field" } },
        { key = "gravity", scope = { kind = "field" } },
      }
    end,
  }
  local event = bareEvent("struck", { key = "TACKLE" }, { target = 2 }, 51)
  PresentationFacts.decorate(state, event, {
    requestedMove = "TACKLE",
    executingMove = "TACKLE",
    weather = "rain",
    weatherSuppressed = true,
  })
  local context = event.presentation.context
  Assert.isTrue(context.noFieldConditions, "suppressed rain plus gravity leaves no field conditions")
  Assert.equal(context.effectiveWeather, "none", "suppressed weather freezes as none")
end

-- An active Uproar counts as a field condition even though it rides
-- an active scope: with no weather up it still selects the other
-- weather arm.
function T.active_uproar_counts_as_a_field_condition()
  local state = twoUpState()
  state.effectBag = {
    capture = function()
      return {
        { key = "uproar", scope = { kind = "active", combatant = 1, activation = 7 } },
      }
    end,
  }
  local event = bareEvent("struck", { key = "TACKLE" }, { target = 2 }, 52)
  PresentationFacts.decorate(state, event, nil)
  Assert.isFalse(event.presentation.context.noFieldConditions, "active uproar leaves a field condition standing")
end

return { tests = T }
