-- Status, stage, recovery, and field move families: conditions that alter
-- combatants or the shared field rather than dealing direct damage. Every
-- member binds its own handler; members without modeled native semantics
-- fail explicitly instead of emitting a successful move result. Curated
-- members carry their source checks beside their bodies: volatile
-- prevention and trapping markers settle through the validated surface,
-- while persistent status and stage projection stay with their owning
-- behavior layers. Source references: src/battle/battle_command.c and
-- src/battle/overlay_12_0224E4FC.c.

local Accuracy = require("libs.battle.src.gen4.Accuracy")
local BattleErrors = require("libs.battle.src.errors")
local BattleRng = require("libs.battle.src.gen4.BattleRng")
local NativeEffectHandlers = require("libs.battle.src.gen4.behaviors.effects.NativeEffectHandlers")
local PresentationFacts = require("libs.battle.src.gen4.PresentationFacts")
local SequenceMoveState = require("libs.battle.src.gen4.SequenceMoveState")
local NativePassiveBridge = require("libs.battle.src.gen4.NativePassiveBridge")
local StatusAdmission = require("libs.battle.src.gen4.behaviors.moves.StatusAdmission")
local StatusReflection = require("libs.battle.src.gen4.behaviors.moves.StatusReflection")
local StatStages = require("libs.battle.src.gen4.StatStages")
local TypeEffectiveness = require("libs.battle.src.gen4.TypeEffectiveness")

---@class ConditionMoves
local ConditionMoves = {}

ConditionMoves.MEMBERS = {
  "ACID_ARMOR",
  "ACUPRESSURE",
  "AGILITY",
  "AMNESIA",
  "AQUA_RING",
  "AROMATHERAPY",
  "ATTRACT",
  "BARRIER",
  "BELLY_DRUM",
  "BLOCK",
  "BULK_UP",
  "CALM_MIND",
  "CAPTIVATE",
  "CHARM",
  "CONFUSE_RAY",
  "COSMIC_POWER",
  "COTTON_SPORE",
  "CURSE",
  "DARK_VOID",
  "DEFEND_ORDER",
  "DEFENSE_CURL",
  "DEFOG",
  "DISABLE",
  "DOUBLE_TEAM",
  "DRAGON_DANCE",
  "ENCORE",
  "FAKE_TEARS",
  "FEATHER_DANCE",
  "FLASH",
  "FLATTER",
  "FOCUS_ENERGY",
  "FORESIGHT",
  "GLARE",
  "GRASS_WHISTLE",
  "GRAVITY",
  "GROWL",
  "GROWTH",
  "HAIL",
  "HARDEN",
  "HAZE",
  "HEALING_WISH",
  "HEAL_BELL",
  "HEAL_BLOCK",
  "HEAL_ORDER",
  "HOWL",
  "HYPNOSIS",
  "IMPRISON",
  "INGRAIN",
  "IRON_DEFENSE",
  "KINESIS",
  "LEECH_SEED",
  "LEER",
  "LIGHT_SCREEN",
  "LOCK_ON",
  "LOVELY_KISS",
  "LUCKY_CHANT",
  "LUNAR_DANCE",
  "MAGNET_RISE",
  "MEAN_LOOK",
  "MEDITATE",
  "MEMENTO",
  "METAL_SOUND",
  "MILK_DRINK",
  "MIND_READER",
  "MINIMIZE",
  "MIRACLE_EYE",
  "MIST",
  "MOONLIGHT",
  "MORNING_SUN",
  "MUD_SPORT",
  "NASTY_PLOT",
  "NIGHTMARE",
  "ODOR_SLEUTH",
  "PAIN_SPLIT",
  "PERISH_SONG",
  "POISON_GAS",
  "POISON_POWDER",
  "PSYCH_UP",
  "RAIN_DANCE",
  "RECOVER",
  "REFLECT",
  "REFRESH",
  "REST",
  "ROCK_POLISH",
  "ROOST",
  "SAFEGUARD",
  "SANDSTORM",
  "SAND_ATTACK",
  "SCARY_FACE",
  "SCREECH",
  "SHARPEN",
  "SING",
  "SLACK_OFF",
  "SLEEP_POWDER",
  "SMOKE_SCREEN",
  "SOFTBOILED",
  "SPIDER_WEB",
  "SPIKES",
  "SPITE",
  "SPLASH",
  "SPORE",
  "STEALTH_ROCK",
  "STRING_SHOT",
  "STUN_SPORE",
  "SUNNY_DAY",
  "SUPERSONIC",
  "SWAGGER",
  "SWEET_KISS",
  "SWEET_SCENT",
  "SWORDS_DANCE",
  "SYNTHESIS",
  "TAILWIND",
  "TAIL_GLOW",
  "TAIL_WHIP",
  "TAUNT",
  "TEETER_DANCE",
  "TELEPORT",
  "THUNDER_WAVE",
  "TICKLE",
  "TORMENT",
  "TOXIC",
  "TOXIC_SPIKES",
  "TRICK_ROOM",
  "WATER_SPORT",
  "WILL_O_WISP",
  "WISH",
  "WITHDRAW",
  "YAWN",
}

---@param frame table<string, unknown> move frame under execution
---@return table<string, unknown> semantic cause carried by writes and events
local function causeFor(frame)
  return { key = frame.executingMove }
end

---@param frame table<string, unknown> move frame under execution
---@return integer user combatant owning the move
local function userOf(frame)
  local actor = frame.actor --[[@as table<string, unknown>]]
  assert(type(actor.combatant) == "number", "conditions read their user combatant")
  return actor.combatant --[[@as integer]]
end

---@param entry unknown target entry under resolution
---@return integer defender combatant receiving the condition
local function targetOf(entry)
  assert(type(entry) == "table", "conditions read their target entries")
  local record = entry --[[@as table<string, unknown>]]
  assert(type(record.combatant) == "number", "conditions target combatants")
  return record.combatant --[[@as integer]]
end

---@param user integer combatant owning the move
---@return table<string, unknown> causal source attributed to the instance
local function moveSource(user)
  return { kind = "move", combatant = user }
end

---@param ctx BattleContext mechanics context under execution
---@param combatant integer combatant owning the entry under the scope
---@return table<string, unknown> active owner scope pinned to the live entry
local function activeScope(ctx, combatant)
  local entry = ctx:entryOf(combatant)
  if entry.activation == nil then
    error(BattleErrors.invalidState("battle-local effects scope to a live entry", { combatant = combatant }))
  end
  return { kind = "active", combatant = combatant, activation = entry.activation }
end

---@param frame table<string, unknown> move frame under execution
---@param role "user"|"foe" ability holder selected from the move facts
---@param defender integer? combatant selecting per-target ability facts
---@return string? ability the holder's ability, when supplied by this execution
local function abilityOf(frame, role, defender)
  local locals = frame.locals --[[@as table<string, unknown>]]
  local abilities = locals.abilities
  local targetFacts = locals.targetFacts
  local perTarget = type(defender) == "number"
      and type(targetFacts) == "table"
      and (targetFacts --[[@as table<integer, unknown>]])[defender]
    or nil
  if
    type(perTarget) == "table" and type((perTarget --[[@as table<string, unknown>]]).abilities) == "table"
  then
    abilities = (perTarget --[[@as table<string, unknown>]]).abilities
  end
  if type(abilities) ~= "table" then
    return nil
  end
  local ability = (abilities --[[@as table<string, unknown>]])[role]
  return type(ability) == "string" and ability or nil
end

---@param holder integer ability holder answering the checkpoint
---@param ability string? ability identity under the checkpoint
---@param timing string passive checkpoint under invocation
---@param facts table<string, unknown> checkpoint facts for the ability
---@return boolean true when the passive explicitly prevents the effect
local function abilityPrevents(_, holder, ability, timing, facts)
  if ability == nil then
    return false
  end
  local outcome = NativePassiveBridge.invokeFacts({ combatant = holder, ability = ability }, timing, facts)
  for _, event in ipairs(outcome.events) do
    if event.prevented == true then
      return true
    end
  end
  return false
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param target integer combatant receiving a stage delta
---@param stat string native stage being changed
---@param delta integer signed stage delta before ability modifiers
---@param method string? stage method, ordinary delta when absent
---@param profile string? stage profile, standard when absent
---@param groupFirst integer? emitted sequence of the group's first change, nil for the group owner
---@return integer? emitted event sequence of the change, nil when capped
local function changeStage(ctx, frame, target, stat, delta, method, profile, groupFirst)
  local attacker = userOf(frame)
  local role = target == attacker and "user" or "foe"
  if delta < 0 and target ~= attacker and abilityOf(frame, "user") ~= "MOLD_BREAKER" then
    local prevented = abilityPrevents(frame, target, abilityOf(frame, "foe"), "modifyStat", {
      statDrop = true,
      stat = stat,
      accuracyDrop = stat == "accuracy",
    })
    if prevented then
      return nil
    end
  end
  local ability = abilityOf(frame, role)
  if ability ~= nil then
    local outcome = NativePassiveBridge.invokeFacts(
      { combatant = target, ability = ability },
      "modifyStat",
      { statStage = true }
    )
    for _, event in ipairs(outcome.events) do
      if event.stages == "doubled" then
        delta = delta * 2
        break
      end
    end
  end
  local entry = ctx:entryOf(target)
  local current = entry.stages --[[@as table<string, integer>]]
  local next = StatStages.change(current[stat] --[[@as integer]], delta)
  if next == current[stat] then
    return nil
  end
  -- Only the first actually changed stat per source group owns the
  -- feedback: a capped first stat never consumes the group's root.
  -- The owner omits its group sequence and the decorator fills it
  -- with the assigned event sequence.
  local user = userOf(frame)
  local facts = {
    operation = {
      kind = "stage-changed",
      subject = { combatant = target, activation = entry.activation },
      source = {
        kind = "move",
        key = frame.executingMove,
        actor = { combatant = user, activation = ctx:entryOf(user).activation },
      },
      stat = stat,
      before = current[stat],
      after = next,
      method = method or "delta",
      profile = profile or "standard",
      feedbackOwner = groupFirst == nil,
    },
  }
  if groupFirst ~= nil then
    (facts.operation --[[@as table<string, unknown>]]).groupFirstSequence = groupFirst
  end
  local result = ctx:changeStage(target, stat, next, causeFor(frame), facts)
  return result.eventSequence
end

---@param ctx BattleContext mechanics context under execution
---@param record table<string, unknown> move frame under execution
---@return table<string, unknown> attacker role with its live entry token
local function conditionActor(ctx, record)
  local user = userOf(record)
  return { combatant = user, activation = ctx:entryOf(user).activation }
end

---@param ctx BattleContext mechanics context under execution
---@param record table<string, unknown> move frame under execution
---@return integer resolved move power behind the execution moment
local function conditionPower(ctx, record)
  local scope = ctx:moveScope()
  if type(scope) == "table" then
    local animated = (scope --[[@as table<string, unknown>]]).animationPower
    if type(animated) == "number" then
      return animated --[[@as integer]]
    end
  end
  local locals = record.locals
  if type(locals) == "table" then
    local facts = (locals --[[@as table<string, unknown>]]).move
    if
      type(facts) == "table" and type((facts --[[@as table<string, unknown>]]).power) == "number"
    then
      return (facts --[[@as table<string, unknown>]]).power --[[@as integer]]
    end
  end
  return 0
end

---@param ctx BattleContext mechanics context under execution
---@param record table<string, unknown> move frame under execution
---@return integer friendship fact behind the execution moment, zero when the frame carries none
local function conditionFriendship(ctx, record)
  local scope = ctx:moveScope()
  if
    type(scope) == "table" and type((scope --[[@as table<string, unknown>]]).friendship) == "number"
  then
    return (scope --[[@as table<string, unknown>]]).friendship --[[@as integer]]
  end
  local locals = record.locals
  if
    type(locals) == "table" and type((locals --[[@as table<string, unknown>]]).friendship) == "number"
  then
    return (locals --[[@as table<string, unknown>]]).friendship --[[@as integer]]
  end
  return 0
end

-- Semantic execution moment behind one reached condition call: the
-- actual source call with its frozen roles, resolved power, and
-- friendship. Failed preconditions return before emitting, so only
-- reached calls mark their primary.
---@param ctx BattleContext mechanics context under execution
---@param record table<string, unknown> move frame under execution
---@param branch string? closed execution branch, default when absent
---@return table<string, unknown> detached execution facts behind the emission
local function conditionExecution(ctx, record, branch)
  local attacker = conditionActor(ctx, record)
  local targets = {} ---@type table<integer, table<string, unknown>>
  for _, entry in ipairs(record.targets) do
    local id = targetOf(entry)
    targets[#targets + 1] = { combatant = id, activation = ctx:entryOf(id).activation }
  end
  local locals = record.locals --[[@as table<string, unknown>?]]
  local defender = PresentationFacts.executionDefender(locals ~= nil and locals.move or nil, attacker, targets)
  local scope = ctx:moveScope()
  if type(scope) == "table" then
    (scope --[[@as table<string, unknown>]]).primaryMomentMarked = true
  end
  local selectedMove = record.executingMove
  if type(record.requestedMove) == "string" and record.requestedMove ~= "" then
    selectedMove = record.requestedMove --[[@as string]]
  end
  return {
    selectedMove = selectedMove,
    executedMove = record.executingMove,
    moment = "use",
    branch = branch or "default",
    attacker = attacker,
    defender = defender,
    targets = targets,
    damage = 0,
    power = conditionPower(ctx, record),
    friendship = conditionFriendship(ctx, record),
  }
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param branch string? closed execution branch, default when absent
---@param operation table<string, unknown>? closed applied operation riding the same call, nil for plain calls
---@return table<string, unknown> the emitted move-used event
local function emitUsed(ctx, frame, branch, operation)
  local record = frame --[[@as table<string, unknown>]]
  local facts = {
    execution = conditionExecution(ctx, record, branch),
  }
  if operation ~= nil then
    facts.operation = operation
  end
  return ctx:emit("move-used", causeFor(record), {
    user = userOf(record),
    targets = #record.targets,
  }, nil, facts)
end

-- Applied confusion operation behind one newly confused defender:
-- the marker insertion owns the feedback, so the same call selects
-- the confusion root after its primary.
---@param ctx BattleContext mechanics context under execution
---@param record table<string, unknown> move frame under execution
---@param defender integer newly confused combatant
---@return table<string, unknown> detached confusion-applied operation
local function confusionOperation(ctx, record, defender)
  local user = userOf(record)
  local defenderEntry = ctx:entryOf(defender)
  local userEntry = ctx:entryOf(user)
  return {
    kind = "confusion-applied",
    subject = { combatant = defender, activation = defenderEntry.activation },
    source = {
      kind = "move",
      key = record.executingMove,
      actor = { combatant = user, activation = userEntry.activation },
    },
  }
end

---@param stream unknown battle stream under the roll
---@return BattleRng the stream once it proves its draw contract
local function checkStream(stream)
  assert(type(stream) == "table", "conditions draw from the battle stream")
  local candidate = stream --[[@as table<string, unknown>]]
  assert(type(candidate.nextU16) == "function", "conditions draw from the battle stream")
  assert(BattleRng.ALGORITHM == "gen4-lcrng", "conditions draw from the native battle stream")
  return stream --[[@as BattleRng]]
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the roll
---@return boolean true when the foe-targeted condition connects
local function foeAccuracy(ctx, frame, defender)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local move = locals.move --[[@as table<string, unknown>?]]
  local accuracy = type(move) == "table" and move.accuracy or nil
  if type(move) ~= "table" or type(accuracy) ~= "number" or accuracy % 1 ~= 0 then
    error(BattleErrors.missingBehavior("foe-targeted condition moves read their compiled accuracy", {
      key = record.executingMove --[[@as string]],
    }))
  end
  local stream = checkStream(record.stream)
  local weather = locals.weather --[[@as string]]
  local weatherSuppressed = locals.weatherSuppressed == true
  if ctx:fieldEffect("raindance") ~= nil then
    weather = "rain"
  elseif ctx:fieldEffect("sunnyday") ~= nil then
    weather = "sun"
  elseif ctx:fieldEffect("sandstorm") ~= nil then
    weather = "sand"
  elseif ctx:fieldEffect("hail") ~= nil then
    weather = "hail"
  end
  if not weatherSuppressed and weather == "sun" and record.executingMove == "THUNDER" then
    accuracy = 50
  end
  local clearWeatherMiss = not weatherSuppressed
    and (
      (weather == "rain" and record.executingMove == "THUNDER")
      or (weather == "hail" and record.executingMove == "BLIZZARD")
    )
  local userStages = ctx:entryOf(userOf(record)).stages --[[@as table<string, integer>]]
  local targetStages = ctx:entryOf(defender).stages --[[@as table<string, integer>]]
  local protected = ctx:hasBattleEffect(defender, "protect") or ctx:hasBattleEffect(defender, "detect")
  local targetFacts = locals.targetFacts
  local perTargetFacts = type(targetFacts) == "table" and (targetFacts --[[@as table<integer, unknown>]])[defender]
    or nil
  local perTargetAbilities = type(perTargetFacts) == "table"
      and (perTargetFacts --[[@as table<string, unknown>]]).abilities
    or nil
  local userAbility, foeAbility
  if type(perTargetAbilities) == "table" then
    userAbility = (perTargetAbilities --[[@as table<string, unknown>]]).user
    foeAbility = (perTargetAbilities --[[@as table<string, unknown>]]).foe
  else
    userAbility = abilityOf(frame, "user")
    foeAbility = abilityOf(frame, "foe")
  end
  local semiInvulnerable = type(perTargetFacts) == "table"
      and (perTargetFacts --[[@as table<string, unknown>]]).semiInvulnerable
    or nil
  local accuracyStage = userStages.accuracy
  local evasionStage = targetStages.evasion
  if
    evasionStage > 0 and (ctx:hasBattleEffect(defender, "foresight") or ctx:hasBattleEffect(defender, "miracleeye"))
  then
    evasionStage = 0
  end
  if userAbility == "SIMPLE" then
    accuracyStage = accuracyStage * 2
  end
  if userAbility == "UNAWARE" then
    evasionStage = 0
  elseif userAbility ~= "MOLD_BREAKER" and foeAbility == "SIMPLE" then
    evasionStage = evasionStage * 2
  end
  if userAbility ~= "MOLD_BREAKER" and foeAbility == "UNAWARE" then
    accuracyStage = 0
  end
  local effectiveAccuracy = accuracy --[[@as integer]]
  if effectiveAccuracy > 0 then
    local effectiveStage = math.max(-6, math.min(6, accuracyStage - evasionStage))
    local ratio = StatStages.multiplier(effectiveStage, "accuracy")
    effectiveAccuracy = math.floor(effectiveAccuracy * ratio.numerator / ratio.denominator)
    if userAbility == "COMPOUNDEYES" then
      effectiveAccuracy = math.floor(effectiveAccuracy * 130 / 100)
    end
    if not weatherSuppressed then
      if userAbility ~= "MOLD_BREAKER" and weather == "sand" and foeAbility == "SAND_VEIL" then
        effectiveAccuracy = math.floor(effectiveAccuracy * 80 / 100)
      elseif userAbility ~= "MOLD_BREAKER" and weather == "hail" and foeAbility == "SNOW_CLOAK" then
        effectiveAccuracy = math.floor(effectiveAccuracy * 80 / 100)
      end
      if weather == "fog" then
        effectiveAccuracy = math.floor(effectiveAccuracy * 6 / 10)
      end
    end
    if userAbility == "HUSTLE" and move.category == "physical" then
      effectiveAccuracy = math.floor(effectiveAccuracy * 80 / 100)
    end
    if
      userAbility ~= "MOLD_BREAKER"
      and foeAbility == "TANGLED_FEET"
      and ctx:hasBattleEffect(defender, "confusion")
    then
      effectiveAccuracy = math.floor(effectiveAccuracy / 2)
    end
    do
      local defenderHeld = ctx:heldItemOf(defender)
      if
        (defenderHeld == "BRIGHTPOWDER" or defenderHeld == "LAX_INCENSE")
        and foeAbility ~= "KLUTZ"
        and not ctx:hasBattleEffect(defender, "embargo")
      then
        effectiveAccuracy = math.floor(effectiveAccuracy * 90 / 100)
      end
      local userHeld = ctx:heldItemOf(userOf(record))
      if userHeld == "WIDE_LENS" and userAbility ~= "KLUTZ" and not ctx:hasBattleEffect(userOf(record), "embargo") then
        effectiveAccuracy = math.floor(effectiveAccuracy * 110 / 100)
      elseif
        userHeld == "ZOOM_LENS"
        and type(perTargetFacts) == "table"
        and type((perTargetFacts --[[@as table<string, unknown>]]).duel) == "table"
        and ((perTargetFacts --[[@as table<string, unknown>]]).duel --[[@as table<string, unknown>]]).foeActed == true
        and userAbility ~= "KLUTZ"
        and not ctx:hasBattleEffect(userOf(record), "embargo")
      then
        effectiveAccuracy = math.floor(effectiveAccuracy * 120 / 100)
      end
      if ctx:takeMicle(userOf(record)) then
        effectiveAccuracy = math.floor(effectiveAccuracy * 120 / 100)
      end
    end
  end
  if locals.gravity == true and effectiveAccuracy > 0 then
    effectiveAccuracy = math.floor(effectiveAccuracy * 10 / 6)
  end
  local forceHit = userAbility == "NO_GUARD" or foeAbility == "NO_GUARD"
  local lockOn = ctx:battleEffectState(defender, "lockon")
  forceHit = forceHit or (type(lockOn) == "table" and lockOn.attacker == userOf(record))
  local skipCheck = accuracy == 0
  local resolution = Accuracy.resolve({
    accuracy = effectiveAccuracy,
    target = { kind = "combatant" },
    cause = causeFor(record),
    protected = protected,
    accuracyStage = 0,
    evasionStage = 0,
    skipCheck = skipCheck,
    tutorial = ctx:isTutorial(),
  }, stream)
  if resolution.kind == "protected" then
    ctx:emit("protected", causeFor(record), { target = defender })
    return false
  end
  if semiInvulnerable ~= nil and semiInvulnerable ~= false and not forceHit then
    ctx:emit("missed", causeFor(record), { target = defender })
    return false
  end
  if clearWeatherMiss or resolution.kind == "hit" or forceHit then
    return true
  end
  ctx:emit("missed", causeFor(record), { target = defender })
  return false
end

---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param holder integer combatant receiving the status
---@param status string major condition applied by the move
local function synchronize(ctx, frame, holder, status)
  local ability = abilityOf(frame, holder == userOf(frame) and "user" or "foe", holder)
  if ability == nil then
    return
  end
  local entry = ctx:entryOf(holder)
  if entry.activation == nil then
    error(BattleErrors.invalidState("status reflection scopes to a live holder", { combatant = holder }))
  end
  local outcome = NativePassiveBridge.invokeFacts(
    { combatant = holder, activation = entry.activation, ability = ability },
    "afterHit",
    { inflictedStatus = status }
  )
  for _, event in ipairs(outcome.events) do
    if type(event.reflected) == "string" then
      local user = userOf(frame)
      local userEntry = ctx:entryOf(user)
      local reflectedStatus = event.reflected --[[@as string]]
      local locals = frame.locals --[[@as table<string, unknown>]]
      local typesByCombatant = locals.defenderTypes --[[@as table<integer, string[]>?]]
      local recipientTypes = type(typesByCombatant) == "table" and typesByCombatant[user] or locals.attackerTypes
      local recipientAbility = abilityOf(frame, "user")
      StatusReflection.apply(ctx, {
        holder = holder,
        recipient = user,
        status = reflectedStatus,
        ability = recipientAbility,
        types = recipientTypes or {},
        weather = locals.weatherSuppressed == true and "none" or locals.weather,
        safeguard = ctx:sideEffect(userEntry.side, "safeguard") ~= nil,
        uproar = false,
        cause = causeFor(frame),
      })
    end
  end
end

---@class StageSpec
---@field target "user"|"foe"
---@field changes table<integer, table<integer, unknown>> stat/delta pairs under the move
---@field mark string? native volatile marker rooted beside the stages

-- Common native stage families: self-raised boosts skip the accuracy
-- roll while foe-targeted drops roll compiled accuracy through staged
-- checkpoints. Deltas stay source-defined per move; clamping stays with
-- the stage owner.
local STAGE_MOVES = {
  SWORDS_DANCE = { target = "user", changes = { { "attack", 2 } } },
  HOWL = { target = "user", changes = { { "attack", 1 } } },
  MEDITATE = { target = "user", changes = { { "attack", 1 } } },
  SHARPEN = { target = "user", changes = { { "attack", 1 } } },
  GROWL = { target = "foe", changes = { { "attack", -1 } } },
  CHARM = { target = "foe", changes = { { "attack", -2 } } },
  FEATHER_DANCE = { target = "foe", changes = { { "attack", -2 } } },
  TICKLE = { target = "foe", changes = { { "attack", -1 }, { "defense", -1 } } },
  HARDEN = { target = "user", changes = { { "defense", 1 } } },
  WITHDRAW = { target = "user", changes = { { "defense", 1 } } },
  DEFENSE_CURL = { target = "user", changes = { { "defense", 1 } } },
  IRON_DEFENSE = { target = "user", changes = { { "defense", 2 } } },
  ACID_ARMOR = { target = "user", changes = { { "defense", 2 } } },
  BARRIER = { target = "user", changes = { { "defense", 2 } } },
  LEER = { target = "foe", changes = { { "defense", -1 } } },
  TAIL_WHIP = { target = "foe", changes = { { "defense", -1 } } },
  SCREECH = { target = "foe", changes = { { "defense", -2 } } },
  AGILITY = { target = "user", changes = { { "speed", 2 } } },
  ROCK_POLISH = { target = "user", changes = { { "speed", 2 } } },
  STRING_SHOT = { target = "foe", changes = { { "speed", -1 } } },
  COTTON_SPORE = { target = "foe", changes = { { "speed", -1 } } },
  SCARY_FACE = { target = "foe", changes = { { "speed", -2 } } },
  NASTY_PLOT = { target = "user", changes = { { "specialAttack", 2 } } },
  TAIL_GLOW = { target = "user", changes = { { "specialAttack", 2 } } },
  CALM_MIND = { target = "user", changes = { { "specialAttack", 1 }, { "specialDefense", 1 } } },
  AMNESIA = { target = "user", changes = { { "specialDefense", 2 } } },
  FAKE_TEARS = { target = "foe", changes = { { "specialDefense", -2 } } },
  METAL_SOUND = { target = "foe", changes = { { "specialDefense", -2 } } },
  BULK_UP = { target = "user", changes = { { "attack", 1 }, { "defense", 1 } } },
  DRAGON_DANCE = { target = "user", changes = { { "attack", 1 }, { "speed", 1 } } },
  COSMIC_POWER = { target = "user", changes = { { "defense", 1 }, { "specialDefense", 1 } } },
  DEFEND_ORDER = { target = "user", changes = { { "defense", 1 }, { "specialDefense", 1 } } },
  SAND_ATTACK = { target = "foe", changes = { { "accuracy", -1 } } },
  SMOKE_SCREEN = { target = "foe", changes = { { "accuracy", -1 } } },
  FLASH = { target = "foe", changes = { { "accuracy", -1 } } },
  KINESIS = { target = "foe", changes = { { "accuracy", -1 } } },
  DOUBLE_TEAM = { target = "user", changes = { { "evasion", 1 } } },
  MINIMIZE = { target = "user", changes = { { "evasion", 1 } }, mark = "minimize" },
  SWEET_SCENT = { target = "foe", changes = { { "evasion", -1 } } },
  GROWTH = { target = "user", changes = { { "specialAttack", 1 } } },
}

---@param spec StageSpec stage family under the move
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> step handler applying the family
local function makeStage(spec)
  local function stepStage(ctx, frame)
    assert(type(ctx) == "table", "conditions step through the battle context")
    assert(type(frame) == "table", "conditions step from their move frame")
    local record = frame --[[@as table<string, unknown>]]
    local user = userOf(record)
    local target = user
    if spec.target == "foe" then
      target = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
      if not foeAccuracy(ctx, record, target) then
        return { kind = "complete", result = "missed" }
      end
    end
    local moved = false
    local groupFirst = nil ---@type integer?
    for _, change in ipairs(spec.changes) do
      local stat = change[1] --[[@as string]]
      local delta = change[2] --[[@as integer]]
      local sequence = changeStage(ctx, record, target, stat, delta, nil, nil, groupFirst)
      if sequence ~= nil then
        moved = true
        if groupFirst == nil then
          groupFirst = sequence --[[@as integer]]
        end
      end
    end
    if not moved then
      return { kind = "complete", result = "failed" }
    end
    -- Marked stage moves root their native marker beside the stages:
    -- minimizing flags the entry for stomping doubles until it leaves.
    if spec.mark ~= nil then
      ctx:addBattleEffect(
        NativeEffectHandlers.definitionFor(spec.mark --[[@as string]]),
        activeScope(ctx, target),
        moveSource(user),
        { version = 1 }
      )
    end
    emitUsed(ctx, record)
    return { kind = "complete", result = "hit" }
  end
  return stepStage
end

-- Common native major-status moves by applied condition. Sleep carries a
-- stream-drawn duration; toxic starts its counter at zero; every other
-- condition carries no further state. Freeze has no pure-status native
-- setter, so only its gate is wired.
local SLEEP_MOVES = {
  SPORE = true,
  SLEEP_POWDER = true,
  HYPNOSIS = true,
  LOVELY_KISS = true,
  SING = true,
  GRASS_WHISTLE = true,
  DARK_VOID = true,
}

local PARALYSIS_MOVES = {
  THUNDER_WAVE = true,
  GLARE = true,
  STUN_SPORE = true,
}

local POISON_MOVES = {
  POISON_GAS = true,
  POISON_POWDER = true,
  POISONPOWDER = true,
}

-- Poison-status moves that poison-type defenders absorb: the session
-- chart already covers steel immunity through its exact pair, but
-- poison-into-poison is a status immunity, not a chart immunity.
local POISON_ABSORBED = {
  TOXIC = true,
  POISON_GAS = true,
  POISON_POWDER = true,
  POISONPOWDER = true,
}

---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the immunity check
---@return boolean true when the defender absorbs the status move
local function statusImmune(frame, defender)
  local record = frame --[[@as table<string, unknown>]]
  local moveKey = record.executingMove --[[@as string]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local move = locals.move --[[@as table<string, unknown>?]]
  local moveType = type(move) == "table" and move.moveType or nil
  if type(moveType) ~= "string" or moveType == "" then
    error(BattleErrors.missingBehavior("status moves read their compiled move type", { key = moveKey }))
  end
  local defenders = locals.defenderTypes --[[@as table<integer, unknown>?]]
  if type(defenders) ~= "table" then
    error(BattleErrors.missingBehavior("status moves read their semantic defender facts", { key = moveKey }))
  end
  local defenderTypes = (defenders --[[@as table<integer, unknown>]])[defender]
  if type(defenderTypes) ~= "table" then
    error(BattleErrors.missingBehavior("status moves read their semantic defender facts", { key = moveKey }))
  end
  local chart = locals.typeChart
  if
    type(chart) ~= "table" or type((chart --[[@as table<string, unknown>]]).effectiveness) ~= "function"
  then
    error(BattleErrors.missingBehavior("status moves read their session type chart", { key = moveKey }))
  end
  local resolved = TypeEffectiveness.resolve(
    chart --[[@as table<string, unknown>]],
    moveType --[[@as string]],
    defenderTypes --[[@as string[] ]],
    {}
  )
  if resolved.numerator == 0 then
    return true
  end
  if POISON_ABSORBED[moveKey] == true then
    for _, key in
      ipairs(defenderTypes --[[@as string[] ]])
    do
      if key == "poison" then
        return true
      end
    end
  end
  return false
end

local STATUS_ABILITY_KEY = {
  confusion = "confusion",
  infatuation = "infatuation",
}

---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the status gate
---@param status string volatile condition under application
---@return boolean true when a non-ignored ability prevents the condition
local function statusAbilityImmune(frame, defender, status)
  if abilityOf(frame, "user") == "MOLD_BREAKER" then
    return false
  end
  local statusAttempt = STATUS_ABILITY_KEY[status]
  if statusAttempt == nil then
    return false
  end
  local locals = frame.locals --[[@as table<string, unknown>]]
  return abilityPrevents(nil, defender, abilityOf(frame, "foe", defender), "beforeHit", {
    statusAttempt = statusAttempt,
    weather = locals.weatherSuppressed == true and "none" or locals.weather,
  })
end

---@param ctx BattleContext battle context under sleep prevention
---@return boolean true when at least one active combatant is making an Uproar
local function uproarActive(ctx)
  for _, combatant in ipairs(ctx:activeCombatants()) do
    if ctx:hasBattleEffect(combatant, "uproar") then
      return true
    end
  end
  return false
end

---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the sleep prevention
---@param weather string? effective weather behind Leaf Guard
---@return string? preventing ability when the holder's ability rejects sleep
local function sleepAbilityPreventer(frame, defender, weather)
  if abilityOf(frame, "user") == "MOLD_BREAKER" then
    return nil
  end
  local ability = abilityOf(frame, "foe", defender)
  if ability == nil then
    return nil
  end
  if
    abilityPrevents(nil, defender, ability, "beforeHit", {
      statusAttempt = "sleep",
      weather = weather,
    })
  then
    return ability
  end
  return nil
end

---@param status string native major condition under the move
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> step handler applying the condition
local function makeStatus(status)
  local function stepStatus(ctx, frame)
    assert(type(ctx) == "table", "conditions step through the battle context")
    assert(type(frame) == "table", "conditions step from their move frame")
    local record = frame --[[@as table<string, unknown>]]
    local stream = checkStream(record.stream)
    local locals = record.locals --[[@as table<string, unknown>]]
    local typesByCombatant = locals.defenderTypes --[[@as table<integer, string[]>]]
    local weather = (locals.weatherSuppressed == true and "none" or locals.weather) --[[@as string]]
    local applied = false
    local missed = false
    local failureReason = nil ---@type string?
    local failureTarget = nil ---@type integer?
    local failureAbility = nil ---@type string?
    for _, entry in
      ipairs(record.targets --[[@as table<integer, unknown>]])
    do
      local defender = targetOf(entry)
      local sleepPreventer = status == "sleep" and sleepAbilityPreventer(record, defender, weather) or nil
      if not foeAccuracy(ctx, record, defender) then
        missed = true
      elseif sleepPreventer ~= nil then
        failureReason = failureReason or "status-ability"
        failureTarget = failureTarget or defender
        failureAbility = failureAbility or sleepPreventer
      elseif status == "sleep" and ctx:statusOf(defender) == "sleep" then
        failureReason = failureReason or "already-asleep"
        failureTarget = failureTarget or defender
      elseif statusImmune(record, defender) then
        -- Absorbed targets contribute a failure, never a miss draw.
        failureReason = failureReason or "immune"
        failureTarget = failureTarget or defender
      else
        local blocked, blockReason, blockingAbility = StatusAdmission.isBlocked({
          combatant = defender,
          ability = abilityOf(record, "foe", defender),
          types = typesByCombatant[defender],
          status = status,
          source = "move",
          weather = weather,
          safeguard = ctx:sideEffect(ctx:entryOf(defender).side, "safeguard") ~= nil,
          moldBreaker = abilityOf(record, "user") == "MOLD_BREAKER",
          uproar = uproarActive(ctx),
        })
        if blocked then
          if failureReason == nil then
            if blockReason == "ability" then
              failureReason = "status-ability"
              failureAbility = blockingAbility
            elseif blockReason == "safeguard" then
              failureReason = "safeguard"
            elseif blockReason == "uproar" and status == "sleep" then
              failureReason = ctx:hasBattleEffect(defender, "uproar") and "sleep-uproar-self" or "sleep-uproar-other"
            elseif blockReason == "type" or blockReason == "weather" then
              failureReason = "immune"
            end
            failureTarget = defender
          end
        elseif ctx:hasBattleEffect(defender, "substitute") then
        -- A marked substitute absorbs the condition outright.
        else
          local state = StatusAdmission.freshState(status, stream, causeFor(record))
          local defenderEntry = ctx:entryOf(defender)
          local userEntry = ctx:entryOf(userOf(record))
          local statusFacts = {
            operation = {
              kind = "status-applied",
              subject = { combatant = defender, activation = defenderEntry.activation },
              source = {
                kind = "move",
                key = record.executingMove,
                actor = { combatant = userOf(record), activation = userEntry.activation },
              },
              condition = status,
              application = "standard",
            },
          }
          if ctx:applyStatus(defender, status, state, causeFor(record), statusFacts) then
            applied = true
            synchronize(ctx, record, defender, status)
          end
        end
      end
    end
    if applied then
      emitUsed(ctx, record)
      return { kind = "complete", result = "hit" }
    end
    if missed then
      return { kind = "complete", result = "missed" }
    end
    return {
      kind = "complete",
      result = "failed",
      failureReason = failureReason,
      failureTarget = failureTarget,
      failureAbility = failureAbility,
    }
  end
  return stepStatus
end

---@param handler fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> shared family body under binding
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> distinct per-move binding over the shared body
local function bind(handler)
  local function stepBound(ctx, frame)
    return handler(ctx, frame)
  end
  return stepBound
end

local function stepCanonical(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  error(BattleErrors.missingBehavior("no native condition semantics are modeled for the source identity", {
    key = record.executingMove --[[@as string]],
  }))
end

-- Splash never connects to anything: the canonical nothing-happens
-- sequence emits its ordered event and completes without damage.
local function stepSplash(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  emitUsed(ctx, frame)
  return { kind = "complete", result = "hit" }
end

-- Pain Split averages the user and defender current health. Both readings
-- travel the validated surface as zero-quantity probes, so no battle
-- state is read around the mutation endpoints. Retail prints the attack
-- message and plays the animation before averaging, so the reached call
-- marks its execution moment first.
local function stepPainSplit(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  emitUsed(ctx, record)
  local userHealth = ctx:damage(user, 0, causeFor(record))
  local foeHealth = ctx:damage(defender, 0, causeFor(record))
  local average = math.floor((userHealth.before + foeHealth.before) / 2)
  if average > userHealth.before then
    ctx:heal(user, average - userHealth.before, causeFor(record))
  elseif average < userHealth.before then
    ctx:damage(user, userHealth.before - average, causeFor(record))
  end
  if average > foeHealth.before then
    ctx:heal(defender, average - foeHealth.before, causeFor(record))
  elseif average < foeHealth.before then
    ctx:damage(defender, foeHealth.before - average, causeFor(record))
  end
  ctx:emit("leveled", causeFor(record), { target = defender, health = average })
  return { kind = "complete", result = "hit" }
end

-- Memento collapses the foe attack and special attack two stages each,
-- then faints the user; the knockout itself settles through faint
-- ownership, so the handler records damage only and never emits the
-- faint. A missed spite costs nothing.
local function stepMemento(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  if not foeAccuracy(ctx, record, defender) then
    return { kind = "complete", result = "missed" }
  end
  local groupFirst = nil ---@type integer?
  for _, stat in ipairs({ "attack", "specialAttack" }) do
    local sequence = changeStage(ctx, record, defender, stat, -2, nil, nil, groupFirst)
    if sequence ~= nil and groupFirst == nil then
      groupFirst = sequence --[[@as integer]]
    end
  end
  emitUsed(ctx, record)
  ctx:damage(userOf(record), 999999, causeFor(record))
  return { kind = "complete", result = "hit" }
end

-- Leech Seed roots the defender: one eighth of maximum health drains
-- every residual pass while the seeder still stands. Re-seeding an
-- already seeded combatant fails.
local function stepLeechSeed(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  if not foeAccuracy(ctx, record, defender) then
    return { kind = "complete", result = "missed" }
  end
  if ctx:hasBattleEffect(defender, "leechseed") then
    return { kind = "complete", result = "failed" }
  end
  -- The drain heals and pictures the seeder's positional slot, not the
  -- seeder mon: retail records the seeder battler ID and the residual
  -- subscript saps into whoever holds that slot when the tick lands
  -- (battle_controller_player.c UMC_STATE_LEECH_SEED). The seeder
  -- position rides the causal source so the tick resolves its current
  -- occupant without touching the victim-scoped instance identity.
  local userEntry = ctx:entryOf(userOf(record))
  assert(type(userEntry.position) == "number", "leech seeds name their seeder position")
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("leechseed"),
    activeScope(ctx, defender),
    { kind = "move", combatant = userOf(record), position = userEntry.position },
    { version = 1 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Curse splits on the user type: ghost users trade half their maximum
-- health for the foe curse (blocked by a marked substitute, refused on
-- an already cursed foe), while living users trade speed for attack and
-- defense through the stage owner.
local function stepCurse(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local attackerTypes = locals.attackerTypes
  if type(attackerTypes) ~= "table" or #attackerTypes == 0 then
    error(BattleErrors.missingBehavior("curse reads its semantic attacker facts", {
      key = record.executingMove --[[@as string]],
    }))
  end
  local user = userOf(record)
  local ghost = false
  for _, key in
    ipairs(attackerTypes --[[@as string[] ]])
  do
    if key == "ghost" then
      ghost = true
    end
  end
  if not ghost then
    -- The speed drop owns a separate group ahead of the grouped
    -- Attack/Defense raises; a capped first change never consumes
    -- its group's feedback.
    local moved = changeStage(ctx, record, user, "speed", -1, nil, nil, nil) ~= nil
    local groupFirst = nil ---@type integer?
    for _, change in ipairs({ { "attack", 1 }, { "defense", 1 } }) do
      local stat = change[1] --[[@as string]]
      local sequence = changeStage(ctx, record, user, stat, change[2] --[[@as integer]], nil, nil, groupFirst)
      if sequence ~= nil then
        moved = true
        if groupFirst == nil then
          groupFirst = sequence --[[@as integer]]
        end
      end
    end
    if not moved then
      return { kind = "complete", result = "failed" }
    end
    emitUsed(ctx, record)
    return { kind = "complete", result = "hit" }
  end
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  if ctx:hasBattleEffect(defender, "substitute") or ctx:hasBattleEffect(defender, "curse") then
    return { kind = "complete", result = "failed" }
  end
  local userEntry = ctx:entryOf(user)
  local ceiling = userEntry.maxHp --[[@as integer]]
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("curse"),
    activeScope(ctx, defender),
    moveSource(user),
    { version = 1 }
  )
  local usedEvent = emitUsed(ctx, record, "ghost")
  local userRole = { combatant = user, activation = userEntry.activation }
  -- The ghost cost follows its owning use: the health event points
  -- backward at the already emitted move event through its owner
  -- link instead of mutating it.
  local health = ctx:damage(user, math.floor(ceiling / 2), causeFor(record))
  ctx:emit("health-cost", causeFor(record), { target = user }, nil, {
    operation = {
      kind = "health-cost",
      subject = userRole,
      source = { kind = "move", key = record.executingMove, actor = userRole },
      reason = "ghost-curse",
      relation = "follows-owner",
      ownerEventSequence = usedEvent.sequence,
      cursed = { combatant = defender, activation = ctx:entryOf(defender).activation },
    },
    healthChanges = {
      {
        combatant = user,
        activation = userEntry.activation,
        before = health.before,
        after = health.after,
        maxHp = ceiling,
        kind = "body",
      },
    },
  })
  return { kind = "complete", result = "hit" }
end

-- Perish Song counts every sampled combatant down from three through
-- the shared countdown; already counted entries keep their own clock.
local function stepPerishSong(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local counted = false
  local candidates = { userOf(record) }
  for _, entry in
    ipairs(record.targets --[[@as table<integer, unknown>]])
  do
    candidates[#candidates + 1] = targetOf(entry)
  end
  for _, combatant in ipairs(candidates) do
    if not ctx:hasBattleEffect(combatant, "perishsong") then
      ctx:addBattleEffect(
        NativeEffectHandlers.definitionFor("perishsong"),
        activeScope(ctx, combatant),
        moveSource(userOf(record)),
        { version = 1, turns = 3 }
      )
      counted = true
    end
  end
  if not counted then
    return { kind = "complete", result = "failed" }
  end
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Wish schedules recovery two turns out on the user position, so the
-- delayed slot outlives its occupant through the position transfer
-- policy. Re-wishing replaces the pending slot.
local function stepWish(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local position = ctx:entryOf(userOf(record)).position
  if position == nil then
    error(BattleErrors.invalidState("delayed recovery scopes to a live position", {}))
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("wish"),
    { kind = "position", position = position },
    moveSource(userOf(record)),
    { version = 1, turns = 2 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Healing Wish and Lunar Dance trade the user's life for recovery on the
-- next allied arrival. Source: subscript_0159_HealingWish.s and
-- subscript_0261_LunarDance.s.
local function stepSacrificeWish(ctx, frame, mode)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local hasLivingReserve = locals.hasLivingReserve
  if type(hasLivingReserve) ~= "boolean" then
    error(BattleErrors.missingBehavior("sacrifice wishes read whether a living reserve can replace the user", {
      key = record.executingMove --[[@as string]],
      fact = "hasLivingReserve",
    }))
  end
  if not hasLivingReserve then
    return { kind = "complete", result = "failed" }
  end
  local user = userOf(record)
  local userEntry = ctx:entryOf(user)
  local side = userEntry.side
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("sacrificewish"),
    { kind = "side", side = side },
    moveSource(user),
    { version = 1, mode = mode }
  )
  -- The sacrifice zeroes the user before the primary: the cost
  -- precedes the use, so it carries no owner link.
  local sacrificeRole = { combatant = user, activation = userEntry.activation }
  local health = ctx:damage(user, 999999, causeFor(record))
  ctx:emit("health-cost", causeFor(record), { target = user }, nil, {
    operation = {
      kind = "health-cost",
      subject = sacrificeRole,
      source = { kind = "move", key = record.executingMove, actor = sacrificeRole },
      reason = mode == "lunar" and "lunar-dance" or "healing-wish",
      relation = "precedes-use",
    },
    healthChanges = {
      {
        combatant = user,
        activation = userEntry.activation,
        before = health.before,
        after = health.after,
        maxHp = userEntry.maxHp,
        kind = "body",
      },
    },
  })
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

local function stepHealingWish(ctx, frame)
  return stepSacrificeWish(ctx, frame, "healing")
end

local function stepLunarDance(ctx, frame)
  return stepSacrificeWish(ctx, frame, "lunar")
end

-- Side screens and mist settle one five-turn instance on the user side;
-- replacement stacking keeps a single live instance per key.
---@param key string battle-local definition identity under the screen
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> step handler raising the screen
local function makeScreen(key)
  local function stepScreen(ctx, frame)
    assert(type(ctx) == "table", "conditions step through the battle context")
    assert(type(frame) == "table", "conditions step from their move frame")
    local record = frame --[[@as table<string, unknown>]]
    ctx:addBattleEffect(
      NativeEffectHandlers.definitionFor(key),
      { kind = "side", side = ctx:entryOf(userOf(record)).side },
      moveSource(userOf(record)),
      { version = 1, turns = 5 }
    )
    emitUsed(ctx, record)
    return { kind = "complete", result = "hit" }
  end
  return stepScreen
end

-- Native weather settles one five-turn field instance; replacement
-- stacking keeps a single live weather system.
---@param key string battle-local definition identity under the weather
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> step handler starting the weather
local function makeWeather(key)
  local function stepWeather(ctx, frame)
    assert(type(ctx) == "table", "conditions step through the battle context")
    assert(type(frame) == "table", "conditions step from their move frame")
    local record = frame --[[@as table<string, unknown>]]
    ctx:addBattleEffect(
      NativeEffectHandlers.definitionFor(key),
      { kind = "field" },
      moveSource(userOf(record)),
      { version = 1, turns = 5 }
    )
    emitUsed(ctx, record)
    return { kind = "complete", result = "hit" }
  end
  return stepWeather
end

-- Aqua Ring roots recovery on the user entry: one sixteenth of maximum
-- health every residual pass until the entry leaves.
local function stepAquaRing(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  if ctx:hasBattleEffect(user, "aquaring") then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("aquaring"),
    activeScope(ctx, user),
    moveSource(user),
    { version = 1 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Flat half-maximum recovery. Full health refuses without effect.
local function stepRecover(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  local entry = ctx:entryOf(user)
  if
    entry.hp --[[@as integer]]
    >= entry.maxHp --[[@as integer]]
  then
    return { kind = "complete", result = "failed" }
  end
  local outcome = ctx:heal(user, math.floor(entry.maxHp --[[@as integer]] / 2), causeFor(record))
  ctx:emit("healed", causeFor(record), { target = user, restored = outcome.after - outcome.before, noBlink = true })
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Roost restores half the battle maximum and removes the user's Flying
-- matchup contribution through the end of this turn.
local function stepRoost(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  local entry = ctx:entryOf(user)
  if
    entry.hp --[[@as integer]]
    >= entry.maxHp --[[@as integer]]
  then
    return { kind = "complete", result = "failed" }
  end
  emitUsed(ctx, record)
  local outcome = ctx:heal(user, math.floor(entry.maxHp --[[@as integer]] / 2), causeFor(record))
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("roost"),
    activeScope(ctx, user),
    moveSource(user),
    { version = 1, turns = 1 }
  )
  ctx:emit("healed", causeFor(record), { target = user, restored = outcome.after - outcome.before, noBlink = true })
  return { kind = "complete", result = "hit" }
end

-- Refresh cures the user major condition through the status owner;
-- a healthy user refuses without effect.
local function stepRefresh(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  local cured = false
  for _, key in ipairs({ "sleep", "poison", "burn", "freeze", "paralysis", "toxic" }) do
    if ctx:cureStatus(user, key, causeFor(record)) then
      cured = true
    end
  end
  if not cured then
    return { kind = "complete", result = "failed" }
  end
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Party-wide chimes cure every roster condition through the status
-- owner; a healthy party refuses without effect.
local function stepHealBell(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local cured = false
  for _, combatant in ipairs(ctx:rosterOf(userOf(record))) do
    for _, key in ipairs({ "sleep", "poison", "burn", "freeze", "paralysis", "toxic" }) do
      if ctx:cureStatus(combatant, key, causeFor(record)) then
        cured = true
      end
    end
  end
  if not cured then
    return { kind = "complete", result = "failed" }
  end
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Psych Up copies the sampled target stages onto the user entry through
-- the stage owner; identical entries refuse without effect.
local function stepPsychUp(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local mine = ctx:entryOf(user).stages --[[@as table<string, integer>]]
  local theirs = ctx:entryOf(defender).stages --[[@as table<string, integer>]]
  local copied = false
  local groupFirst = nil ---@type integer?
  for _, stat in ipairs({ "attack", "defense", "speed", "specialAttack", "specialDefense", "accuracy", "evasion" }) do
    if mine[stat] ~= theirs[stat] then
      local sequence =
        changeStage(ctx, record, user, stat, (theirs[stat] - mine[stat]) --[[@as integer]], "copy", nil, groupFirst)
      if sequence ~= nil then
        copied = true
        if groupFirst == nil then
          groupFirst = sequence --[[@as integer]]
        end
      end
    end
  end
  if not copied then
    return { kind = "complete", result = "failed" }
  end
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Haze resets every active entry to flat stages through the stage
-- owner; a flat field refuses without effect.
local function stepHaze(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local cleared = false
  local groupFirst = nil ---@type integer?
  for _, combatant in ipairs(ctx:activeCombatants()) do
    local stages = ctx:entryOf(combatant).stages --[[@as table<string, integer>]]
    for _, stat in ipairs({ "attack", "defense", "speed", "specialAttack", "specialDefense", "accuracy", "evasion" }) do
      if stages[stat] ~= 0 then
        local sequence =
          changeStage(ctx, record, combatant, stat, -stages[stat] --[[@as integer]], "reset", nil, groupFirst)
        if sequence ~= nil then
          cleared = true
          if groupFirst == nil then
            groupFirst = sequence --[[@as integer]]
          end
        end
      end
    end
  end
  if not cleared then
    return { kind = "complete", result = "failed" }
  end
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Side-state gates shared by the volatile-setting family: safeguard
-- blocks confusion, yawn, and major conditions on the defender side,
-- while mist blocks foe-targeted stage drops. Abilities stay with the
-- passive owners, matching the stage and status families. Source
-- references: the condition subscripts in
-- files/battledata/script/subscript and BtlCmd_ChangeStatStage in
-- src/battle/battle_command.c.
---@param ctx BattleContext mechanics context under execution
---@param defender integer defender combatant under the gate
---@return boolean true when safeguard covers the defender side
local function safeguarded(ctx, defender)
  return ctx:sideEffect(ctx:entryOf(defender).side, "safeguard") ~= nil
end

---@param ctx BattleContext mechanics context under execution
---@param defender integer defender combatant under the gate
---@return boolean true when mist covers the defender side
local function misted(ctx, defender)
  return ctx:sideEffect(ctx:entryOf(defender).side, "mist") ~= nil
end

-- Foe-targeted accuracy that compiled-zero accuracy skips: self and
-- field moves never roll.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the roll
---@return boolean true when the condition connects
local function connects(ctx, frame, defender)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local move = locals.move --[[@as table<string, unknown>?]]
  local accuracy = type(move) == "table" and move.accuracy or nil
  if accuracy == 0 then
    return true
  end
  return foeAccuracy(ctx, record, defender)
end

-- Shared foe-target gate: asserts the step frame, resolves the first
-- target, and refuses the miss through the accuracy gate. Returns the
-- defender when the step connects and nil for the gated miss, so callers
-- keep their single miss branch beside their own effects.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@return integer? defender combatant when the step connects
local function gatedDefender(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  if not connects(ctx, record, defender) then
    return nil
  end
  return defender
end

-- Optional battle facts read without failing: gendered and history
-- moves refuse gracefully when their facts never arrive, matching the
-- no-recorded-move failure instead of crashing the session.
---@param frame table<string, unknown> move frame under execution
---@return table<integer, string>? battle gender facts by combatant identity
local function gendersIn(frame)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local genders = locals.genders
  if type(genders) ~= "table" then
    return nil
  end
  return genders --[[@as table<integer, string>]]
end

---@param frame table<string, unknown> move frame under execution
---@return table<integer, string>? recently executed moves by combatant identity
local function recentMovesIn(frame)
  local record = frame --[[@as table<string, unknown>]]
  local locals = record.locals --[[@as table<string, unknown>]]
  local recent = locals.recentMoves
  if type(recent) ~= "table" then
    return nil
  end
  return recent --[[@as table<integer, string>]]
end

-- Confusion application shared by setters and swaggering moves:
-- already-confused defenders refuse, dolls and safeguard absorb.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant under the volatile
---@return boolean true when confusion landed
local function applyConfusion(ctx, frame, defender)
  if ctx:hasBattleEffect(defender, "confusion") then
    return false
  end
  if ctx:hasBattleEffect(defender, "substitute") then
    return false
  end
  if safeguarded(ctx, defender) then
    return false
  end
  local record = frame --[[@as table<string, unknown>]]
  if statusAbilityImmune(record, defender, "confusion") then
    return false
  end
  local stream = checkStream(record.stream)
  local turns = 2 + (stream:nextU16("confusion_turns", causeFor(record)) % 4)
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("confusion"),
    activeScope(ctx, defender),
    moveSource(userOf(record)),
    { version = 1, turns = turns }
  )
  return true
end

-- Confusion-setting strikes root a two-to-five-turn volatile on a
-- connecting hit and refuse the already confused.
local function stepConfuse(ctx, frame)
  local record = frame --[[@as table<string, unknown>]]
  local defender = gatedDefender(ctx, frame)
  if defender == nil then
    return { kind = "complete", result = "missed" }
  end
  if not applyConfusion(ctx, record, defender) then
    return { kind = "complete", result = "failed" }
  end
  emitUsed(ctx, record, nil, confusionOperation(ctx, record, defender))
  return { kind = "complete", result = "hit" }
end

-- Attract infatuates across genders and refuses same genders, the
-- genderless, and the already infatuated. Substitute never blocks it.
-- Source reference: BtlCmd_TryAttract in src/battle/battle_command.c.
local function stepAttract(ctx, frame)
  local record = frame --[[@as table<string, unknown>]]
  local defender = gatedDefender(ctx, frame)
  if defender == nil then
    return { kind = "complete", result = "missed" }
  end
  local genders = gendersIn(record)
  local userGender = type(genders) == "table" and genders[userOf(record)] or nil
  local foeGender = type(genders) == "table" and genders[defender] or nil
  if
    userGender == nil
    or foeGender == nil
    or userGender == foeGender
    or userGender == "genderless"
    or foeGender == "genderless"
  then
    return { kind = "complete", result = "failed" }
  end
  if ctx:hasBattleEffect(defender, "infatuation") then
    return { kind = "complete", result = "failed" }
  end
  if statusAbilityImmune(record, defender, "infatuation") then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("infatuation"),
    activeScope(ctx, defender),
    moveSource(userOf(record)),
    { version = 1 }
  )
  -- Destiny Knot reciprocates the fresh infatuation onto the user:
  -- the knot holder's item answers the infliction, while Oblivious
  -- and an already-infatuated user still refuse (retail
  -- BattleContext_TryInfatuate RECIPROCATE_INFAT branch).
  if
    ctx:heldItemOf(defender) == "DESTINY_KNOT"
    and abilityOf(frame, "foe") ~= "KLUTZ"
    and not ctx:hasBattleEffect(defender, "embargo")
    and not ctx:hasBattleEffect(userOf(record), "infatuation")
    and not statusAbilityImmune(record, userOf(record), "infatuation")
  then
    ctx:addBattleEffect(
      NativeEffectHandlers.definitionFor("infatuation"),
      activeScope(ctx, userOf(record)),
      { kind = "item", key = "DESTINY_KNOT", combatant = defender },
      { version = 1 }
    )
    ctx:emit("item", causeFor(record), { target = userOf(record), item = "DESTINY_KNOT" })
  end
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Taunt roots a two-to-four-turn volatile and refuses the already
-- taunted. Source reference: the taunt subscript in
-- files/battledata/script/subscript/subscript_0132_TauntStart.s.
local function stepTaunt(ctx, frame)
  local record = frame --[[@as table<string, unknown>]]
  local defender = gatedDefender(ctx, frame)
  if defender == nil then
    return { kind = "complete", result = "missed" }
  end
  if ctx:hasBattleEffect(defender, "taunt") then
    return { kind = "complete", result = "failed" }
  end
  local stream = checkStream(record.stream)
  local turns = 2 + (stream:nextU16("taunt_turns", causeFor(record)) % 3)
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("taunt"),
    activeScope(ctx, defender),
    moveSource(userOf(record)),
    { version = 1, turns = turns }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Heal Block suppresses recovery on the defender for five turns. It
-- refuses a doll and an already blocked target. Source references:
-- effect_script_0236.s and subscript_0173_HealBlockStart.s.
local function stepHealBlock(ctx, frame)
  local record = frame --[[@as table<string, unknown>]]
  local defender = gatedDefender(ctx, frame)
  if defender == nil then
    return { kind = "complete", result = "missed" }
  end
  if ctx:hasBattleEffect(defender, "substitute") or ctx:hasBattleEffect(defender, "healblock") then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("healblock"),
    activeScope(ctx, defender),
    moveSource(userOf(record)),
    { version = 1, turns = 5 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Torment marks until the entry leaves and refuses the already
-- tormented. Source reference: the torment subscript in
-- files/battledata/script/subscript/subscript_0127_TormentStart.s.
local function stepTorment(ctx, frame)
  local record = frame --[[@as table<string, unknown>]]
  local defender = gatedDefender(ctx, frame)
  if defender == nil then
    return { kind = "complete", result = "missed" }
  end
  if ctx:hasBattleEffect(defender, "torment") then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("torment"),
    activeScope(ctx, defender),
    moveSource(userOf(record)),
    { version = 1 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Moves encore can never force, transcribed from IsMoveEncored in
-- src/battle/overlay_12_0224E4FC.c.
local ENCORE_BANNED = {
  TRANSFORM = true,
  MIMIC = true,
  SKETCH = true,
  MIRROR_MOVE = true,
  ENCORE = true,
  STRUGGLE = true,
}

-- Applied Encore operation behind one newly encored defender: the
-- marker insertion owns the feedback naming the move it forced.
---@param ctx BattleContext mechanics context under execution
---@param record table<string, unknown> move frame under execution
---@param defender integer newly encored combatant
---@param recent string forced move identity
---@return table<string, unknown> detached encore-applied operation
local function encoreOperation(ctx, record, defender, recent)
  local user = userOf(record)
  local defenderEntry = ctx:entryOf(defender)
  local userEntry = ctx:entryOf(user)
  return {
    kind = "encore-applied",
    subject = { combatant = defender, activation = defenderEntry.activation },
    source = {
      kind = "move",
      key = record.executingMove,
      actor = { combatant = user, activation = userEntry.activation },
    },
    move = recent,
  }
end

-- Encore forces the recorded last move for three-to-seven turns.
-- Source reference: BtlCmd_TryEncore in src/battle/battle_command.c.
local function stepEncore(ctx, frame)
  local record = frame --[[@as table<string, unknown>]]
  local defender = gatedDefender(ctx, frame)
  if defender == nil then
    return { kind = "complete", result = "missed" }
  end
  local recentMoves = recentMovesIn(record)
  local recent = type(recentMoves) == "table" and recentMoves[defender] or nil
  if type(recent) ~= "string" or recent == "" or ENCORE_BANNED[recent] == true then
    return { kind = "complete", result = "failed" }
  end
  if ctx:hasBattleEffect(defender, "encore") then
    return { kind = "complete", result = "failed" }
  end
  local stream = checkStream(record.stream)
  local turns = 3 + (stream:nextU16("encore_turns", causeFor(record)) % 5)
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("encore"),
    activeScope(ctx, defender),
    moveSource(userOf(record)),
    { version = 1, turns = turns, move = recent }
  )
  emitUsed(ctx, record, nil, encoreOperation(ctx, record, defender, recent))
  return { kind = "complete", result = "hit" }
end

-- Applied Disable operation behind one newly disabled defender: the
-- marker insertion owns the feedback naming the move it took away.
---@param ctx BattleContext mechanics context under execution
---@param record table<string, unknown> move frame under execution
---@param defender integer newly disabled combatant
---@param recent string disabled move identity
---@return table<string, unknown> detached disable-applied operation
local function disableOperation(ctx, record, defender, recent)
  local user = userOf(record)
  local defenderEntry = ctx:entryOf(defender)
  local userEntry = ctx:entryOf(user)
  return {
    kind = "disable-applied",
    subject = { combatant = defender, activation = defenderEntry.activation },
    source = {
      kind = "move",
      key = record.executingMove,
      actor = { combatant = user, activation = userEntry.activation },
    },
    move = recent,
  }
end

-- Disable refuses the recorded last move for three-to-six turns.
-- Source reference: BtlCmd_TryDisable in src/battle/battle_command.c.
local function stepDisable(ctx, frame)
  local record = frame --[[@as table<string, unknown>]]
  local defender = gatedDefender(ctx, frame)
  if defender == nil then
    return { kind = "complete", result = "missed" }
  end
  local recentMoves = recentMovesIn(record)
  local recent = type(recentMoves) == "table" and recentMoves[defender] or nil
  if type(recent) ~= "string" or recent == "" then
    return { kind = "complete", result = "failed" }
  end
  if ctx:hasBattleEffect(defender, "disable") then
    return { kind = "complete", result = "failed" }
  end
  local stream = checkStream(record.stream)
  local turns = 3 + (stream:nextU16("disable_turns", causeFor(record)) % 4)
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("disable"),
    activeScope(ctx, defender),
    moveSource(userOf(record)),
    { version = 1, turns = turns, move = recent }
  )
  emitUsed(ctx, record, nil, disableOperation(ctx, record, defender, recent))
  return { kind = "complete", result = "hit" }
end

-- Rest cures into a two-turn sleep with full recovery and refuses at
-- full health or while already asleep. Source reference: the rest
-- subscript in files/battledata/script/subscript/subscript_0055_Rest.s.
local function stepRest(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  local entry = ctx:entryOf(user)
  local userAbility = abilityOf(record, "user")
  if userAbility == "INSOMNIA" or userAbility == "VITAL_SPIRIT" then
    return {
      kind = "complete",
      result = "failed",
      failureReason = "status-ability",
      failureTarget = user,
      failureAbility = userAbility,
    }
  end
  if ctx:statusOf(user) == "sleep" then
    return { kind = "complete", result = "failed", failureReason = "already-asleep", failureTarget = user }
  end
  if uproarActive(ctx) and userAbility ~= "SOUNDPROOF" then
    return {
      kind = "complete",
      result = "failed",
      failureReason = ctx:hasBattleEffect(user, "uproar") and "sleep-uproar-self" or "sleep-uproar-other",
      failureTarget = user,
    }
  end
  if
    entry.hp --[[@as integer]]
    >= entry.maxHp --[[@as integer]]
  then
    return { kind = "complete", result = "failed", failureReason = "rest-full", failureTarget = user }
  end
  local prior = ctx:statusOf(user)
  if prior ~= nil then
    ctx:cureStatus(user, prior, causeFor(record))
  end
  -- Rest sleeps through its own move program: the application carries
  -- the rest mark so the selector suppresses the extra sleep root.
  local restEntry = ctx:entryOf(user)
  -- subscript_0055_Rest sets STATUS_SLEEP_0|STATUS_SLEEP_1: the wake
  -- check decrements once per attempted action, so the counter value
  -- three leaves two full turns asleep. A cured prior condition selects
  -- the "slept and became healthy!" line over "went to sleep!".
  ctx:applyStatus(user, "sleep", { turns = 3 }, causeFor(record), {
    operation = {
      kind = "status-applied",
      subject = { combatant = user, activation = restEntry.activation },
      source = {
        kind = "move",
        key = record.executingMove,
        actor = { combatant = user, activation = restEntry.activation },
      },
      condition = "sleep",
      application = "rest",
      restCured = prior ~= nil,
    },
  })
  local outcome = ctx:heal(user, entry.maxHp --[[@as integer]], causeFor(record))
  ctx:emit(
    "healed",
    causeFor(record),
    { target = user, restored = outcome.after - outcome.before, noBlink = true },
    nil,
    {
      operation = {
        kind = "hp-restored",
        profile = "rest",
        subject = { combatant = user, activation = restEntry.activation },
        source = {
          kind = "move",
          key = record.executingMove,
          actor = { combatant = user, activation = restEntry.activation },
        },
      },
    }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Dawn healing scales with the field sky: half with no weather, two
-- thirds under harsh sun, one quarter otherwise. Source reference:
-- BtlCmd_WeatherHPRecovery in src/battle/battle_command.c.
local function stepDawnHeal(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  local entry = ctx:entryOf(user)
  local ceiling = entry.maxHp --[[@as integer]]
  if
    entry.hp --[[@as integer]]
    >= ceiling
  then
    return { kind = "complete", result = "failed" }
  end
  local amount = math.floor(ceiling / 2)
  if ctx:fieldEffect("sunnyday") ~= nil then
    amount = math.floor(ceiling * 20 / 30)
  elseif
    ctx:fieldEffect("raindance") ~= nil
    or ctx:fieldEffect("sandstorm") ~= nil
    or ctx:fieldEffect("hail") ~= nil
  then
    amount = math.floor(ceiling / 4)
  end
  local outcome = ctx:heal(user, amount, causeFor(record))
  ctx:emit("healed", causeFor(record), { target = user, restored = outcome.after - outcome.before, noBlink = true })
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Belly Drum maximizes attack for half its maximum health and refuses
-- at maximum attack or at half health and below. Source reference: the
-- belly drum subscript in
-- files/battledata/script/subscript/subscript_0120_BellyDrum.s.
local function stepBellyDrum(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  local entry = ctx:entryOf(user)
  local ceiling = entry.maxHp --[[@as integer]]
  if entry.stages.attack == StatStages.MAX then
    return { kind = "complete", result = "failed" }
  end
  if
    entry.hp --[[@as integer]]
    <= math.floor(ceiling / 2)
  then
    return { kind = "complete", result = "failed" }
  end
  local bellyRole = { combatant = user, activation = entry.activation }
  emitUsed(ctx, record)
  -- The maximized stage owns the group's feedback; the health cost
  -- follows it and points backward through the owner link, so the
  -- timeline presents cost HP before the stat text without mutating
  -- the already emitted stage event.
  local stageResult = ctx:changeStage(user, "attack", StatStages.MAX, causeFor(record), {
    operation = {
      kind = "stage-changed",
      subject = bellyRole,
      source = { kind = "move", key = record.executingMove, actor = bellyRole },
      stat = "attack",
      before = entry.stages.attack,
      after = StatStages.MAX,
      method = "maximize",
      profile = "belly-drum",
      feedbackOwner = true,
    },
  })
  local health = ctx:damage(user, math.floor(ceiling / 2), causeFor(record))
  ctx:emit("health-cost", causeFor(record), { target = user }, nil, {
    operation = {
      kind = "health-cost",
      subject = bellyRole,
      source = { kind = "move", key = record.executingMove, actor = bellyRole },
      reason = "belly-drum",
      relation = "follows-owner",
      ownerEventSequence = stageResult.eventSequence,
    },
    healthChanges = {
      {
        combatant = user,
        activation = entry.activation,
        before = health.before,
        after = health.after,
        maxHp = ceiling,
        kind = "body",
      },
    },
  })
  return { kind = "complete", result = "hit" }
end

-- Acupressure raises a random raisable stat by two and refuses the
-- fully maximized entry. Source reference: BtlCmd_BoostRandomStatBy2
-- in src/battle/battle_command.c.
local STAT_WHEEL = { "attack", "defense", "speed", "specialAttack", "specialDefense", "accuracy", "evasion" }

local function stepAcupressure(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  local current = ctx:entryOf(user).stages --[[@as table<string, integer>]]
  local raisable = {}
  for _, stat in ipairs(STAT_WHEEL) do
    if
      current[stat] --[[@as integer]]
      < StatStages.MAX
    then
      raisable[#raisable + 1] = stat
    end
  end
  if #raisable == 0 then
    return { kind = "complete", result = "failed" }
  end
  local stream = checkStream(record.stream)
  local picked = raisable[(stream:nextU16("acupressure_stat", causeFor(record)) % #raisable) + 1]
  changeStage(ctx, record, user, picked --[[@as string]], 2)
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Lock-On and Mind Reader promise the next strike past accuracy; a
-- marked doll absorbs the aim. Source reference: the lock-on subscript
-- in files/battledata/script/subscript/subscript_0079_LockOn.s.
local function stepLockOn(ctx, frame)
  local record = frame --[[@as table<string, unknown>]]
  local defender = gatedDefender(ctx, frame)
  if defender == nil then
    return { kind = "complete", result = "missed" }
  end
  if ctx:hasBattleEffect(defender, "substitute") then
    return { kind = "complete", result = "failed" }
  end
  local user = userOf(record)
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("lockon"),
    activeScope(ctx, defender),
    moveSource(user),
    { version = 1, attacker = user }
  )
  emitUsed(ctx, record)
  -- The subscript voices the aim line behind the attack message and
  -- animation (msg_0197_00378): the bare marker write carries no event,
  -- so the line needs its own narration-only emission. It owns no
  -- execution facts, so the use keeps the action's single visual.
  ctx:emit("aimed", causeFor(record), { user = user, target = defender })
  return { kind = "complete", result = "hit" }
end

-- Foresight and Odor Sleuth identify the defender unconditionally,
-- dropping ghost immunity for normal and fighting strikes and pinning
-- negative evasion at zero. Source reference: the foresight subscript
-- in files/battledata/script/subscript/subscript_0100_Foresight.s.
local function stepForesight(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local user = userOf(record)
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("foresight"),
    activeScope(ctx, defender),
    moveSource(user),
    { version = 1 }
  )
  emitUsed(ctx, record)
  -- The subscript voices the identification line behind the attack
  -- message (msg_0197_00432): the bare marker write carries no event,
  -- so the line needs its own narration-only emission. It owns no
  -- execution facts, so the use keeps the action's single visual.
  ctx:emit("identified", causeFor(record), { user = user, target = defender })
  return { kind = "complete", result = "hit" }
end

-- Miracle Eye uses a distinct target flag: unlike Foresight it also
-- removes Psychic's immunity against Dark. Source: subscript_0158_MiracleEye.s.
local function stepMiracleEye(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local user = userOf(record)
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("miracleeye"),
    activeScope(ctx, defender),
    moveSource(user),
    { version = 1 }
  )
  emitUsed(ctx, record)
  -- Miracle Eye voices the same identification line as Foresight
  -- (msg_0197_00432) behind its own marker: narration-only, so the use
  -- keeps the action's single visual.
  ctx:emit("identified", causeFor(record), { user = user, target = defender })
  return { kind = "complete", result = "hit" }
end

-- Magnet Rise levitates for five turns and refuses the already rising
-- and the rooted.
local function stepMagnetRise(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  if ctx:hasBattleEffect(user, "magnetrise") or ctx:hasBattleEffect(user, "ingrain") then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("magnetrise"),
    activeScope(ctx, user),
    moveSource(user),
    { version = 1, turns = 5 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Tailwind doubles its side speed window for three turns and refuses
-- the duplicate; lucky chant shields its side for five turns and
-- refuses the duplicate.
local function stepTailwind(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local side = ctx:entryOf(userOf(record)).side
  if ctx:sideEffect(side, "tailwind") ~= nil then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("tailwind"),
    { kind = "side", side = side },
    moveSource(userOf(record)),
    { version = 1, turns = 3 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

local function stepLuckyChant(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local side = ctx:entryOf(userOf(record)).side
  if ctx:sideEffect(side, "luckychant") ~= nil then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("luckychant"),
    { kind = "side", side = side },
    moveSource(userOf(record)),
    { version = 1, turns = 5 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Gravity grounds the field for five turns, dropping rising entries
-- back down, and refuses the duplicate.
local function stepGravity(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  if ctx:fieldEffect("gravity") ~= nil then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("gravity"),
    { kind = "field" },
    moveSource(userOf(record)),
    { version = 1, turns = 5 }
  )
  for _, combatant in ipairs(ctx:activeCombatants()) do
    ctx:removeBattleEffect(combatant, "magnetrise")
    SequenceMoveState.cancelAirborne(ctx, combatant, moveSource(userOf(record)))
  end
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Trick Room twists the dimensions for five turns and untwists on
-- reuse. Source reference: the trick room effect script in
-- files/battledata/script/effect_script/effect_script_0259.s.
local function stepTrickRoom(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  if ctx:fieldEffect("trickroom") ~= nil then
    ctx:removeFieldEffect("trickroom")
    emitUsed(ctx, record)
    return { kind = "complete", result = "hit" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("trickroom"),
    { kind = "field" },
    moveSource(userOf(record)),
    { version = 1, turns = 5 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Sports weaken their type while the user stands and refuse the
-- duplicate.
local function stepSport(key)
  local function stepSported(ctx, frame)
    assert(type(ctx) == "table", "conditions step through the battle context")
    assert(type(frame) == "table", "conditions step from their move frame")
    local record = frame --[[@as table<string, unknown>]]
    local user = userOf(record)
    if ctx:hasBattleEffect(user, key) then
      return { kind = "complete", result = "failed" }
    end
    local entry = ctx:entryOf(user)
    if entry.activation == nil then
      error(BattleErrors.invalidState("battle-local sports scope to a live entry", {}))
    end
    ctx:addBattleEffect(
      NativeEffectHandlers.definitionFor(key),
      { kind = "active", combatant = user, activation = entry.activation },
      moveSource(user),
      { version = 1 }
    )
    emitUsed(ctx, record)
    return { kind = "complete", result = "hit" }
  end
  return stepSported
end

-- Spite cuts four power points from the recorded last move and refuses
-- without one. Source reference: BtlCmd_TrySpite in
-- src/battle/battle_command.c.
local function stepSpite(ctx, frame)
  local record = frame --[[@as table<string, unknown>]]
  local defender = gatedDefender(ctx, frame)
  if defender == nil then
    return { kind = "complete", result = "missed" }
  end
  local recentMoves = recentMovesIn(record)
  local recent = type(recentMoves) == "table" and recentMoves[defender] or nil
  if type(recent) ~= "string" or recent == "" then
    return { kind = "complete", result = "failed" }
  end
  if
    ctx:cutPp(defender, recent --[[@as string]], 4) == 0
  then
    return { kind = "complete", result = "failed" }
  end
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Teleport flees wild singles through the battle-ending switch intent;
-- trainer battles, wild doubles, and trapped users fail like the native
-- TryTeleport gate (files/battledata/script/subscript/subscript_0122_Teleport.s
-- and src/battle/battle_util.c::CantEscape). The reached call marks its
-- execution moment first so the teleport animation plays before departure.
-- Gating stays single-owned here: Shadow Tag is the only trapping ability
-- the move layer can read (foe ability facts); Arena Trap and Magnet Pull
-- need the user's grounded type facts the move layer does not carry, so a
-- trapped-by-ability teleport currently over-succeeds pending that seam.
local function stepTeleport(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  if ctx:trainerBattle() then
    return { kind = "complete", result = "failed" }
  end
  if #ctx:activeCombatants() > 2 then
    return { kind = "complete", result = "failed" }
  end
  if
    ctx:hasBattleEffect(user, "trapped")
    or ctx:hasBattleEffect(user, "bind")
    or ctx:hasBattleEffect(user, "ingrain")
  then
    return { kind = "complete", result = "failed" }
  end
  local foeAbility = abilityOf(frame, "foe")
  if foeAbility == "SHADOW_TAG" and abilityOf(frame, "user") ~= "SHADOW_TAG" then
    return { kind = "complete", result = "failed" }
  end
  emitUsed(ctx, record)
  ctx:emit("switch-intent", causeFor(record), { target = user, mode = "teleport" })
  return { kind = "complete", result = "hit" }
end

-- Captivate drops special attack by two for opposite genders and
-- refuses same genders, the genderless, and dolls.
local function stepCaptivate(ctx, frame)
  local record = frame --[[@as table<string, unknown>]]
  local defender = gatedDefender(ctx, frame)
  if defender == nil then
    return { kind = "complete", result = "missed" }
  end
  local genders = gendersIn(record)
  local userGender = type(genders) == "table" and genders[userOf(record)] or nil
  local foeGender = type(genders) == "table" and genders[defender] or nil
  if
    userGender == nil
    or foeGender == nil
    or userGender == foeGender
    or userGender == "genderless"
    or foeGender == "genderless"
  then
    return { kind = "complete", result = "failed" }
  end
  if ctx:hasBattleEffect(defender, "substitute") then
    return { kind = "complete", result = "failed" }
  end
  if misted(ctx, defender) then
    return { kind = "complete", result = "failed" }
  end
  if not changeStage(ctx, record, defender, "specialAttack", -2) then
    return { kind = "complete", result = "failed" }
  end
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Swagger sharpens attack by two while confusing, flatter sharpens
-- special attack by one while confusing, and teeter dance confuses.
-- Already-maxed attackers skip the climb but still dance; already
-- confused defenders skip the dance but still climb. Source references:
-- the swagger and flatter subscripts in
-- files/battledata/script/subscript.
local function swaggerLike(spec)
  local function stepSwaggerLike(ctx, frame)
    local record = frame --[[@as table<string, unknown>]]
    local defender = gatedDefender(ctx, frame)
    if defender == nil then
      return { kind = "complete", result = "missed" }
    end
    if ctx:hasBattleEffect(defender, "substitute") then
      return { kind = "complete", result = "failed" }
    end
    if misted(ctx, defender) then
      return { kind = "complete", result = "failed" }
    end
    local climbed = nil ---@type integer?
    if spec.stat ~= nil then
      local stat = spec.stat --[[@as string]]
      climbed = changeStage(ctx, record, defender, stat, spec.delta --[[@as integer]])
    end
    -- Spread confusion reaches every sampled target instead of stopping
    -- at the first: an immune partner in the leading slot never vetoes
    -- the confusable foes behind it, so the dance lands whenever any
    -- target can take the confusion. Single-target callers keep their
    -- exact behavior: the loop covers only their one defender.
    local dancedId = nil ---@type integer?
    if applyConfusion(ctx, record, defender) then
      dancedId = defender
    end
    for _, entry in
      ipairs(record.targets --[[@as table<integer, unknown>]])
    do
      local id = targetOf(entry)
      if id ~= defender and applyConfusion(ctx, record, id) then
        dancedId = dancedId or id
      end
    end
    if not climbed and dancedId == nil then
      return { kind = "complete", result = "failed" }
    end
    local swaggerOperation = nil ---@type table<string, unknown>?
    if dancedId ~= nil then
      swaggerOperation = confusionOperation(ctx, record, dancedId)
    end
    emitUsed(ctx, record, nil, swaggerOperation)
    return { kind = "complete", result = "hit" }
  end
  return stepSwaggerLike
end

-- Focus energy sharpens later strikes until the entry leaves and
-- refuses the already focused.
local function stepFocusEnergy(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  if ctx:hasBattleEffect(user, "focusenergy") then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("focusenergy"),
    activeScope(ctx, user),
    moveSource(user),
    { version = 1 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Ingrain roots healing on the user while holding it down.
local function stepIngrain(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  if ctx:hasBattleEffect(user, "ingrain") or ctx:hasBattleEffect(user, "trapped") then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("ingrain"),
    activeScope(ctx, user),
    moveSource(user),
    { version = 1 }
  )
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("trapped"),
    activeScope(ctx, user),
    moveSource(user),
    { version = 1 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Yawn drowses healthy, unshielded defenders; the drowsiness counts
-- defender end-of-turn passes down to sleep through the residual timing.
local function stepYawn(ctx, frame)
  local record = frame --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local locals = record.locals --[[@as table<string, unknown>]]
  local weather = (locals.weatherSuppressed == true and "none" or locals.weather) --[[@as string]]
  -- subscript_0141_Yawn orders its checks: ability immunity first, then
  -- Substitute, Uproar (Soundproof bypasses), existing status, Safeguard,
  -- and only then the miss/semi-invulnerable gate and TryYawn.
  local preventer = sleepAbilityPreventer(record, defender, weather)
  if preventer ~= nil then
    return {
      kind = "complete",
      result = "failed",
      failureReason = "yawn-ineffective",
      failureTarget = defender,
      failureAbility = preventer,
    }
  end
  if ctx:hasBattleEffect(defender, "substitute") then
    return { kind = "complete", result = "failed" }
  end
  if uproarActive(ctx) and abilityOf(record, "foe", defender) ~= "SOUNDPROOF" then
    return { kind = "complete", result = "failed" }
  end
  if ctx:statusOf(defender) ~= nil then
    return { kind = "complete", result = "failed" }
  end
  if safeguarded(ctx, defender) then
    return { kind = "complete", result = "failed", failureReason = "safeguard", failureTarget = defender }
  end
  if not connects(ctx, record, defender) then
    return { kind = "complete", result = "missed" }
  end
  if ctx:hasBattleEffect(defender, "yawn") then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("yawn"),
    activeScope(ctx, defender),
    moveSource(userOf(record)),
    { version = 1, turns = 2 }
  )
  emitUsed(ctx, record)
  ctx:emit("yawn", causeFor(record), { target = defender })
  return { kind = "complete", result = "hit" }
end

-- Hazard layers settle on the foe side: spikes stack to three,
-- toxic spikes stack to two, and stealth rock settles once. Duplicates
-- refuse. Source references: BtlCmd_TrySpikes, BtlCmd_TryToxicSpikes,
-- and BtlCmd_CheckStealthRock in src/battle/battle_command.c.
---@param ctx BattleContext mechanics context under execution
---@param frame table<string, unknown> move frame under execution
---@param defender integer defender combatant addressing the foe side
---@param key string hazard definition identity under the layers
---@param limit integer maximum layers on the side
---@return boolean true when another layer settled
local function layHazard(ctx, frame, defender, key, limit)
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  local side = ctx:entryOf(defender).side
  if side == ctx:entryOf(user).side then
    error(BattleErrors.invalidState("hazards settle on the foe side", {}))
  end
  local standing = ctx:sideEffect(side, key)
  local layers = 0
  if standing ~= nil then
    layers = (standing --[[@as table<string, unknown>]])
      .state --[[@as table<string, unknown>]]
      .layers --[[@as integer]]
  end
  if layers >= limit then
    return false
  end
  if standing ~= nil then
    ctx:removeBattleEffect(defender, key)
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor(key),
    { kind = "side", side = side },
    moveSource(user),
    { version = 1, layers = layers + 1 }
  )
  return true
end

local function stepSpikes(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  if not layHazard(ctx, record, defender, "spikes", 3) then
    return { kind = "complete", result = "failed" }
  end
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

local function stepToxicSpikes(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  if not layHazard(ctx, record, defender, "toxicspikes", 2) then
    return { kind = "complete", result = "failed" }
  end
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

local function stepStealthRock(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  local side = ctx:entryOf(defender).side
  if side == ctx:entryOf(user).side then
    error(BattleErrors.invalidState("hazards settle on the foe side", {}))
  end
  if ctx:sideEffect(side, "stealthrock") ~= nil then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("stealthrock"),
    { kind = "side", side = side },
    moveSource(user),
    { version = 1 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Defog lowers the defender's evasion and clears conditions from that
-- combatant's side. Source: subscript_0171_Defog.s.
local DEFOG_SIDE_EFFECTS = {
  "reflect",
  "lightscreen",
  "mist",
  "safeguard",
  "spikes",
  "toxicspikes",
  "stealthrock",
}

local function stepDefog(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local defender = targetOf((record.targets --[[@as table<integer, unknown>]])[1])
  if not foeAccuracy(ctx, record, defender) then
    return { kind = "complete", result = "missed" }
  end
  local entry = ctx:entryOf(defender)
  local changed = changeStage(ctx, record, defender, "evasion", -1) ~= nil
  for _, key in ipairs(DEFOG_SIDE_EFFECTS) do
    if ctx:sideEffect(entry.side, key) ~= nil then
      ctx:removeBattleEffect(defender, key)
      changed = true
    end
  end
  if ctx:fieldEffect("fog") ~= nil then
    ctx:removeFieldEffect("fog")
    changed = true
  end
  if not changed then
    return { kind = "complete", result = "failed" }
  end
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- TryImprison succeeds only when an active opposing battler shares a move
-- with the user, then marks the user for the opposing move gate.
-- Source: BtlCmd_TryImprison in src/battle/battle_command.c.
local function stepImprison(ctx, frame)
  assert(type(ctx) == "table", "conditions step through the battle context")
  assert(type(frame) == "table", "conditions step from their move frame")
  local record = frame --[[@as table<string, unknown>]]
  local user = userOf(record)
  if ctx:hasBattleEffect(user, "imprison") then
    return { kind = "complete", result = "failed" }
  end
  local locals = record.locals --[[@as table<string, unknown>]]
  local userMoves = locals.userMoves --[[@as string[] ]]
  local targetMoves = locals.targetMoves --[[@as table<integer, string[]> ]]
  local userMoveSet = {}
  for _, move in ipairs(userMoves) do
    userMoveSet[move] = true
  end
  local shared = false
  for _, moves in pairs(targetMoves) do
    for _, move in ipairs(moves) do
      if userMoveSet[move] then
        shared = true
        break
      end
    end
    if shared then
      break
    end
  end
  if not shared then
    return { kind = "complete", result = "failed" }
  end
  local sealedMoves = {} ---@type string[]
  for _, move in ipairs(userMoves) do
    sealedMoves[#sealedMoves + 1] = move
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("imprison"),
    activeScope(ctx, user),
    moveSource(user),
    { version = 1, moves = sealedMoves }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Trapping moves hold the defender while refusing ghosts through the
-- chart, dolls, and the already trapped. Source reference: the mean
-- look subscript in
-- files/battledata/script/subscript/subscript_0086_MeanLook.s.
local function stepTrapHold(ctx, frame)
  local record = frame --[[@as table<string, unknown>]]
  local defender = gatedDefender(ctx, frame)
  if defender == nil then
    return { kind = "complete", result = "missed" }
  end
  if statusImmune(record, defender) then
    return { kind = "complete", result = "failed" }
  end
  if ctx:hasBattleEffect(defender, "substitute") then
    return { kind = "complete", result = "failed" }
  end
  if ctx:hasBattleEffect(defender, "trapped") or ctx:hasBattleEffect(defender, "bind") then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("trapped"),
    activeScope(ctx, defender),
    moveSource(userOf(record)),
    { version = 1 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Nightmare roots quarter-maximum residual damage on sleeping
-- defenders behind a doll check.
local function stepNightmare(ctx, frame)
  local record = frame --[[@as table<string, unknown>]]
  local defender = gatedDefender(ctx, frame)
  if defender == nil then
    return { kind = "complete", result = "missed" }
  end
  if ctx:statusOf(defender) ~= "sleep" then
    return { kind = "complete", result = "failed" }
  end
  if ctx:hasBattleEffect(defender, "substitute") then
    return { kind = "complete", result = "failed" }
  end
  if ctx:hasBattleEffect(defender, "nightmare") then
    return { kind = "complete", result = "failed" }
  end
  ctx:addBattleEffect(
    NativeEffectHandlers.definitionFor("nightmare"),
    activeScope(ctx, defender),
    moveSource(userOf(record)),
    { version = 1, turns = 1 }
  )
  emitUsed(ctx, record)
  return { kind = "complete", result = "hit" }
end

-- Closed condition bindings: one definition per bound move, assembled in
-- the same precedence the long selection chain used. A step entry names
-- its shared body; a build entry produces a fresh configured handler per
-- move, so aliases share behavior but never wrapper identity. The table
-- rejects duplicate authored identities instead of replacing them, and
-- registration wraps a fresh handler for each member in member order.
---@class ConditionBinding
---@field step fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> | nil shared body under a fresh wrapper
---@field build (fun(): fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown>) | nil factory producing a fresh handler per move

---@type table<string, ConditionBinding>
local BINDINGS = {}

---@param key string condition move identity under definition
---@param entry ConditionBinding binding definition for the move
local function define(key, entry)
  assert(type(key) == "string" and key ~= "", "condition bindings carry their move identity")
  assert(type(entry) == "table", "condition bindings carry their definition")
  if BINDINGS[key] ~= nil then
    error(BattleErrors.invalidState("condition bindings carry each move identity once", { key = key }))
  end
  BINDINGS[key] = entry
end

---@param screen string screen identity under the move
---@return ConditionBinding binding definition producing a fresh screen handler per move
local function screenBinding(screen)
  local function buildScreen()
    return makeScreen(screen)
  end
  return { build = buildScreen }
end

---@param sky string weather identity under the move
---@return ConditionBinding binding definition producing a fresh weather handler per move
local function weatherBinding(sky)
  local function buildSky()
    return makeWeather(sky)
  end
  return { build = buildSky }
end

---@param status string major condition under the move
---@return ConditionBinding binding definition producing a fresh status handler per move
local function statusBinding(status)
  local function buildStatus()
    return makeStatus(status)
  end
  return { build = buildStatus }
end

---@param spec StageSpec stage family under the move
---@return ConditionBinding binding definition producing a fresh stage handler per move
local function stageBinding(spec)
  local function buildStage()
    return makeStage(spec)
  end
  return { build = buildStage }
end

---@param arena string sport identity under the move
---@return ConditionBinding binding definition producing a fresh sport handler per move
local function sportBinding(arena)
  local function buildSport()
    return stepSport(arena)
  end
  return { build = buildSport }
end

---@param spec table<string, unknown> confusion shape under the move
---@return ConditionBinding binding definition producing a fresh confusion handler per move
local function swaggerBinding(spec)
  local function buildSwagger()
    return swaggerLike(spec)
  end
  return { build = buildSwagger }
end

define("SPLASH", { step = stepSplash })
define("PAIN_SPLIT", { step = stepPainSplit })
define("MEMENTO", { step = stepMemento })
define("WISH", { step = stepWish })
define("HEALING_WISH", { step = stepHealingWish })
define("LUNAR_DANCE", { step = stepLunarDance })
define("ROOST", { step = stepRoost })
define("PERISH_SONG", { step = stepPerishSong })
define("LEECH_SEED", { step = stepLeechSeed })
define("CURSE", { step = stepCurse })
define("AQUA_RING", { step = stepAquaRing })
define("REFLECT", screenBinding("reflect"))
define("LIGHT_SCREEN", screenBinding("lightscreen"))
define("SAFEGUARD", screenBinding("safeguard"))
define("MIST", screenBinding("mist"))
define("RAIN_DANCE", weatherBinding("raindance"))
define("SUNNY_DAY", weatherBinding("sunnyday"))
define("SANDSTORM", weatherBinding("sandstorm"))
define("HAIL", weatherBinding("hail"))
define("RECOVER", { step = stepRecover })
define("SOFTBOILED", { step = stepRecover })
define("MILK_DRINK", { step = stepRecover })
define("SLACK_OFF", { step = stepRecover })
define("HEAL_ORDER", { step = stepRecover })
define("REFRESH", { step = stepRefresh })
define("HEAL_BELL", { step = stepHealBell })
define("AROMATHERAPY", { step = stepHealBell })
define("PSYCH_UP", { step = stepPsychUp })
define("HAZE", { step = stepHaze })

for key, spec in pairs(STAGE_MOVES) do
  local stageKey = key
  local stageSpec = spec
  define(stageKey, stageBinding(stageSpec))
end

for key in pairs(SLEEP_MOVES) do
  define(key, statusBinding("sleep"))
end

for key in pairs(PARALYSIS_MOVES) do
  define(key, statusBinding("paralysis"))
end

for key in pairs(POISON_MOVES) do
  define(key, statusBinding("poison"))
end

define("TOXIC", statusBinding("toxic"))
define("WILL_O_WISP", statusBinding("burn"))
define("CONFUSE_RAY", { step = stepConfuse })
define("SUPERSONIC", { step = stepConfuse })
define("SWEET_KISS", { step = stepConfuse })
define("ATTRACT", { step = stepAttract })
define("TAUNT", { step = stepTaunt })
define("HEAL_BLOCK", { step = stepHealBlock })
define("TORMENT", { step = stepTorment })
define("ENCORE", { step = stepEncore })
define("DISABLE", { step = stepDisable })
define("YAWN", { step = stepYawn })
define("NIGHTMARE", { step = stepNightmare })
define("SPIKES", { step = stepSpikes })
define("TOXIC_SPIKES", { step = stepToxicSpikes })
define("STEALTH_ROCK", { step = stepStealthRock })
define("DEFOG", { step = stepDefog })
define("IMPRISON", { step = stepImprison })
define("MEAN_LOOK", { step = stepTrapHold })
define("BLOCK", { step = stepTrapHold })
define("SPIDER_WEB", { step = stepTrapHold })
define("REST", { step = stepRest })
define("MOONLIGHT", { step = stepDawnHeal })
define("MORNING_SUN", { step = stepDawnHeal })
define("SYNTHESIS", { step = stepDawnHeal })
define("BELLY_DRUM", { step = stepBellyDrum })
define("ACUPRESSURE", { step = stepAcupressure })
define("LOCK_ON", { step = stepLockOn })
define("MIND_READER", { step = stepLockOn })
define("FORESIGHT", { step = stepForesight })
define("MIRACLE_EYE", { step = stepMiracleEye })
define("ODOR_SLEUTH", { step = stepForesight })
define("MAGNET_RISE", { step = stepMagnetRise })
define("TAILWIND", { step = stepTailwind })
define("LUCKY_CHANT", { step = stepLuckyChant })
define("GRAVITY", { step = stepGravity })
define("TRICK_ROOM", { step = stepTrickRoom })
define("MUD_SPORT", sportBinding("mudsport"))
define("WATER_SPORT", sportBinding("watersport"))
define("SPITE", { step = stepSpite })
define("TELEPORT", { step = stepTeleport })
define("CAPTIVATE", { step = stepCaptivate })
define("SWAGGER", swaggerBinding({ stat = "attack", delta = 2 }))
define("FLATTER", swaggerBinding({ stat = "specialAttack", delta = 1 }))
define("TEETER_DANCE", swaggerBinding({}))
define("FOCUS_ENERGY", { step = stepFocusEnergy })
define("INGRAIN", { step = stepIngrain })

-- Members without an authored binding keep the explicit unmodeled
-- failure; identities outside the family never gain a handler here.
local CANONICAL = {}
for _, key in ipairs(ConditionMoves.MEMBERS) do
  if BINDINGS[key] == nil then
    CANONICAL[key] = true
  end
end

---@param key string condition move identity under binding
---@return fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown> distinct per-move handler for the registry
local function bodyFor(key)
  local entry = BINDINGS[key]
  if entry ~= nil then
    local step = entry.step
    if step ~= nil then
      return bind(step)
    end
    local build = entry.build
    assert(build ~= nil, "condition bindings carry either a step or a factory")
    return bind(build())
  end
  if CANONICAL[key] == true then
    return bind(stepCanonical)
  end
  error(BattleErrors.invalidState("condition bindings admit only their family members", { key = key }))
end

--- Binds the condition family handlers into the owner table.
---@param owned table<string, fun(ctx: BattleContext, frame: table<string, unknown>): table<string, unknown>> handler owner receiving the family bindings
function ConditionMoves.register(owned)
  assert(type(owned) == "table", "condition moves register into their owner table")
  local seen = {}
  for _, key in ipairs(ConditionMoves.MEMBERS) do
    if seen[key] ~= nil then
      error(BattleErrors.invalidState("condition moves register each member once", { key = key }))
    end
    seen[key] = true
    owned[key] = bodyFor(key)
  end
end

return ConditionMoves
