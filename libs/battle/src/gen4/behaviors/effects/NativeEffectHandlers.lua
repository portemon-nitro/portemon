-- Native battle-local effect handlers for the HGSS session lifecycle.
-- This module is the single registration owner binding the native volatile
-- and field definitions to their executable timing-specific handlers. It
-- exists because the session dispatches residual, entry, and before-action
-- work through the shared finite dispatch, which resolves handlers per
-- definition key: without one cohesive table the executor would scatter
-- native HP math across move modules. Definitions stay owned by their
-- declaring modules; only the handler implementations live here. Nearest
-- analogue: `libs/battle/src/gen4/behaviors/NativePassives.lua`, which
-- groups the native ability/item handlers into one executable table. No new
-- effect class, dispatcher, timing, or mod-facing surface is added.
--
-- Handler contract: every handler receives its live instance and the
-- pass context, mutates `context.health` in place, persists countdowns
-- through `instance.state`, and returns its events. Facts the pass cannot
-- derive (maximum health, semantic types, position occupancy, combat
-- stats, entry sides, the session chart, entrant grounding) arrive
-- through the per-pass facts the executor builds, so handlers close over
-- them instead of reading battle state. The pass context carries what
-- only the invocation knows: the pending strike identity and power for
-- before-action gates, a major-condition writer for drowsy and toxic
-- arrivals, and a hazard clearer for poison absorption. Before-action
-- handlers that deny the action record the denial on `context.blockedBy`;
-- the executor reads that flag after the pass instead of inferring it
-- from event presence, and handlers stay silent once an earlier verdict
-- denied the action so one pass emits at most one gate verdict. Countdown ticks that
-- change nothing emit no event; removal of the expired instance belongs
-- to the session sweep after a completed pass. Source references:
-- src/battle/battle_command.c action-gate, switch-in, and end-of-turn
-- effect order and the overlay countdown semantics the definitions pin.
--
-- Event vocabulary, all deterministic in handler order:
--   tick   { key, combatant, amount }      positive damage dealt
--   healed { key, combatant, restored }    recovery applied
--   expire { key, combatant|side|position } countdown reached zero
-- Countdown ticks that change nothing emit no event; removal of the
-- expired instance belongs to the session sweep after a completed pass.

local Damage = require("libs.battle.src.gen4.Damage")
local FieldEffects = require("libs.battle.src.gen4.behaviors.effects.FieldEffects")
local VolatileEffects = require("libs.battle.src.gen4.behaviors.effects.VolatileEffects")
local BattleErrors = require("libs.battle.src.errors")
local TypeEffectiveness = require("libs.battle.src.gen4.TypeEffectiveness")
local BattleContext = require("libs.battle.src.BattleContext")
local NativePassiveBridge = require("libs.battle.src.gen4.NativePassiveBridge")
local BattleState = require("libs.battle.src.BattleState")
local StatStages = require("libs.battle.src.gen4.StatStages")

-- Narrow trainer-knowledge observation at semantic reveal sites (native
-- BattlerSetAbility/BattlerSetItem via message display and ability-variable
-- mutation): direct calls, never silenced, never heuristic. Unknown stays
-- unknown until one of these sites fires.
local function noteAbility(state, combatantId, abilityKey)
  if type(combatantId) ~= "number" or type(abilityKey) ~= "string" or abilityKey == "" then
    return
  end
  local TrainerAi = require("libs.battle.src.gen4.TrainerAi")
  TrainerAi.observeAbility(state, combatantId, abilityKey)
end

local function noteItem(state, combatantId, itemKey)
  if type(combatantId) ~= "number" or type(itemKey) ~= "string" or itemKey == "" or itemKey == "NONE" then
    return
  end
  local TrainerAi = require("libs.battle.src.gen4.TrainerAi")
  TrainerAi.observeItem(state, combatantId, itemKey)
end
---@class NativeEffectHandlers
local NativeEffectHandlers = {}

---@param state table<string, unknown> live battle state under the ability timing
---@param timing string ability timing under invocation
---@param target integer combatant owning the ability
---@param pending table<string, unknown>? pending strike facts
---@param stats table<integer, table<string, integer>>? sampled entry stats
---@param moveFacts table<string, table<string, unknown>>? immutable native move facts
---@param chart table<string, unknown>? session type chart
---@param types table<integer, string[]>? active combatant types
---@param entryOrder integer[]? one sampled full-battler speed order
---@param traceDonor integer? raw-ability donor selected by the phase owner
---@param grounded boolean? whether the anticipation holder is grounded
---@param magnetRise boolean? whether Magnet Rise suppresses ground-move type flags
---@return string? blocking ability key
---@return string? entry flag consumed by an admitted ability transition
function NativeEffectHandlers.applyPassiveTiming(
  state,
  timing,
  target,
  pending,
  stats,
  moveFacts,
  chart,
  types,
  entryOrder,
  traceDonor,
  grounded,
  magnetRise
)
  local foes = {} ---@type integer[]
  local bridge = NativePassiveBridge.wrap(state)
  if timing == "entry" then
    local targetSide =
      BattleState.participant(state, BattleState.combatant(state, target).participant --[[@as integer]]).side
    for _, positionId in
      ipairs(state.positionOrder --[[@as table<integer, integer>]])
    do
      local occupant = BattleState.position(state, positionId).occupant
      if occupant ~= nil then
        local candidate = BattleState.combatant(state, occupant --[[@as integer]])
        if
          candidate.hp > 0
          and BattleState.participant(state, candidate.participant --[[@as integer]]).side ~= targetSide
        then
          foes[#foes + 1] = occupant --[[@as integer]]
        end
      end
    end
    local ability = bridge:abilityOf(target)
    if entryOrder ~= nil then
      local rank = {} ---@type table<integer, integer>
      for index, combatantId in ipairs(entryOrder) do
        rank[combatantId] = index
      end
      if ability == "INTIMIDATE" then
        table.sort(foes, function(left, right)
          return (rank[left] or math.huge) < (rank[right] or math.huge)
        end)
      end
    end
  end
  local outcome = NativePassiveBridge.wrap(state):invoke(timing, target, {
    timing = timing,
    actionCheck = timing == "beforeAction",
    foes = foes,
    explosion = type(pending) == "table"
      and (
        (pending --[[@as table<string, unknown>]]).move == "SELF_DESTRUCT"
        or (pending --[[@as table<string, unknown>]]).move == "EXPLOSION"
      ),
  })
  local consumedFlag = nil ---@type string?
  local copiedTrace = false
  for _, answer in ipairs(outcome.events) do
    if timing == "entry" and answer.key == "SLOW_START" then
      consumedFlag = "slowStart"
      break
    elseif timing == "entry" and answer.key == "SLOW_START_END" then
      consumedFlag = "slowStartEnded"
      break
    end
  end
  local context = BattleContext.wrap(state)
  for _, event in ipairs(outcome.events) do
    local answer = event --[[@as table<string, unknown>]]
    local suppressTrigger = false
    if
      timing ~= "entry" and (answer.key == "MOLD_BREAKER" or answer.key == "PRESSURE" or answer.key == "SLOW_START")
    then
      suppressTrigger = true
    end
    if timing == "entry" and type(answer.weather) == "string" then
      local weatherKeys = { rain = "raindance", sun = "sunnyday", sand = "sandstorm", hail = "hail" }
      local weatherKey = weatherKeys[answer.weather]
      if weatherKey ~= nil then
        local current = context:fieldEffect(weatherKey)
        local permanent = type(current) == "table"
          and type(current.source) == "table"
          and (current.source --[[@as table<string, unknown>]]).kind == "innate"
        if permanent then
          suppressTrigger = true
        else
          for _, key in pairs(weatherKeys) do
            context:removeFieldEffect(key)
          end
          context:addBattleEffect(
            NativeEffectHandlers.definitionFor(weatherKey),
            { kind = "field" },
            { kind = "innate", combatant = target },
            { version = 1, turns = 0 }
          )
        end
      end
    end
    if timing == "entry" and answer.key == "INTIMIDATE" then
      context:emit("ability", { kind = "ability", key = answer.key, combatant = target }, answer)
      noteAbility(state, target, answer.key)
      bridge = NativePassiveBridge.wrap(state)
      for _, foe in ipairs(foes) do
        local ability = bridge:abilityOf(foe)
        local foeEntry = context:entryOf(foe)
        local stages = foeEntry.stages --[[@as table<string, integer>]]
        local hasSubstitute = context:hasBattleEffect(foe, "substitute")
        local hasMist = context:sideEffect(foeEntry.side, "mist") ~= nil
        local abilityBlocks = ability == "CLEAR_BODY" or ability == "HYPER_CUTTER" or ability == "WHITE_SMOKE"
        if not hasSubstitute and not hasMist and not abilityBlocks then
          local entry = foeEntry
          local amount = 1
          if stages.attack > StatStages.MIN then
            local after = stages.attack - amount
            if after < StatStages.MIN then
              after = StatStages.MIN
            end
            local intimidator = context:entryOf(target)
            context:changeStage(foe, "attack", after, {
              kind = "ability",
              key = "INTIMIDATE",
              combatant = target,
            }, {
              operation = {
                kind = "stage-changed",
                subject = { combatant = foe, activation = entry.activation },
                source = {
                  kind = "ability",
                  key = "INTIMIDATE",
                  actor = { combatant = target, activation = intimidator.activation },
                },
                stat = "attack",
                before = stages.attack,
                after = after,
                method = "delta",
                profile = "standard",
                feedbackOwner = true,
              },
            })
          end
        elseif not hasSubstitute then
          local blockedByAbility = not hasMist and abilityBlocks
          context:emit("ability", {
            kind = "ability",
            key = blockedByAbility and "INTIMIDATE_BLOCKED_ABILITY" or "INTIMIDATE_BLOCKED_MIST",
            combatant = foe,
          }, {
            key = blockedByAbility and "INTIMIDATE_BLOCKED_ABILITY" or "INTIMIDATE_BLOCKED_MIST",
            combatant = foe,
            source = target,
            ability = ability,
          })
          if blockedByAbility and type(ability) == "string" then
            noteAbility(state, foe, ability)
          end
        end
      end
    end
    if timing == "entry" and answer.key == "TRACE" then
      local holder = BattleState.combatant(state, target)
      local holderMon = holder.mon --[[@as table<string, unknown>]]
      local holderActivation = (holder.active --[[@as table<string, unknown>]]).activation
      if traceDonor ~= nil and holderMon.heldItem ~= "GRISEOUS_ORB" then
        local copied = bridge:battleAbilityOf(traceDonor)
        assert(type(copied) == "string", "Trace selects a donor with a raw battle ability")
        local function validateTraceState(candidate)
          assert(type(candidate) == "table" and type(candidate.ability) == "string", "Trace state carries its ability")
          return { version = 1, ability = candidate.ability }
        end
        local definition = {
          key = "traceability",
          stateVersion = 1,
          validateState = validateTraceState,
          timings = { { timing = "beforeAction", handler = "traceability", orderClass = "affliction" } },
          lifecycle = { stacking = "replace", transfer = "clear" },
        }
        context:addBattleEffect(
          definition,
          { kind = "active", combatant = target, activation = holderActivation },
          { kind = "innate", combatant = target },
          { version = 1, ability = copied }
        )
        context:emit("ability", { kind = "ability", key = "TRACE", combatant = target }, {
          key = "TRACE",
          copiedAbility = copied,
          combatant = target,
          target = traceDonor,
        })
        noteAbility(state, target, copied)
        noteAbility(state, traceDonor, copied)
        copiedTrace = true
      end
    elseif timing == "entry" and answer.key == "FRISK" then
      local itemFoes = {} ---@type table<integer, { target: integer, item: string }>
      for _, foe in ipairs(foes) do
        local heldItem = (BattleState.combatant(state, foe).mon --[[@as table<string, unknown>]]).heldItem
        if type(heldItem) == "string" and heldItem ~= "NONE" and heldItem ~= "" then
          itemFoes[#itemFoes + 1] = { target = foe, item = heldItem }
        end
      end
      if #itemFoes > 0 then
        local selected = 1
        if #itemFoes > 1 then
          local random = state.rng --[[@as table<string, unknown>]]
          assert(type(random.nextU16) == "function", "Frisk draws from the battle stream")
          local draw = (
            random.nextU16 --[[@as fun(self: table<string, unknown>, label: string, cause: table<string, unknown>): integer]]
          )(random, "frisk", { combatant = target })
          selected = (draw % #itemFoes) + 1
        end
        local revealed = itemFoes[selected]
        context:emit("ability", { kind = "ability", key = "FRISK", combatant = target }, {
          key = "FRISK",
          combatant = target,
          target = revealed.target,
          item = revealed.item,
        })
        noteAbility(state, target, "FRISK")
        noteItem(state, revealed.target, revealed.item)
      end
    elseif timing == "entry" and answer.key == "DOWNLOAD" and type(stats) == "table" then
      local defense, specialDefense = 0, 0
      for _, foe in ipairs(foes) do
        if not context:hasBattleEffect(foe, "substitute") then
          local foeStats = stats[foe]
          if type(foeStats) == "table" then
            defense = defense + foeStats.defense
            specialDefense = specialDefense + foeStats.specialDefense
          end
        end
      end
      if defense + specialDefense > 0 then
        local stat = defense >= specialDefense and "specialAttack" or "attack"
        local stages = context:entryOf(target).stages --[[@as table<string, integer>]]
        if stages[stat] < StatStages.MAX then
          local amount = 1
          local after = stages[stat] + amount
          if after > StatStages.MAX then
            after = StatStages.MAX
          end
          local downloader = context:entryOf(target)
          context:changeStage(target, stat, after, { kind = "ability", key = "DOWNLOAD", combatant = target }, {
            operation = {
              kind = "stage-changed",
              subject = { combatant = target, activation = downloader.activation },
              source = {
                kind = "ability",
                key = "DOWNLOAD",
                actor = { combatant = target, activation = downloader.activation },
              },
              stat = stat,
              before = stages[stat],
              after = after,
              method = "delta",
              profile = "standard",
              feedbackOwner = true,
            },
          })
        end
      end
    end
    if timing == "entry" and (answer.key == "ANTICIPATION" or answer.key == "FOREWARN") then
      local selectedMove = nil
      local selectedPower = 0
      local threatens = false
      for _, foe in ipairs(foes) do
        local foeMon = BattleState.combatant(state, foe).mon --[[@as table<string, unknown>]]
        local foeMoves = foeMon.moves --[[@as table<integer, table<string, unknown>>]]
        for slotIndex = 1, 4 do
          local slot = foeMoves[slotIndex]
          local moveName = type(slot) == "table" and slot.move or nil
          local move = type(moveFacts) == "table" and type(moveName) == "string" and moveFacts[moveName] or nil
          local moveRecord = type(move) == "table" and move or nil
          if moveRecord ~= nil or answer.key == "FOREWARN" then
            local power = moveRecord ~= nil and moveRecord.power or nil
            local effect = moveRecord ~= nil and moveRecord.effect or nil
            if answer.key == "ANTICIPATION" and type(power) == "number" then
              local fixedEffects = {
                fixed_damage = true,
                damage_40 = true,
                level_damage = true,
                random_damage = true,
                counter = true,
                mirror_coat = true,
                metal_burst = true,
              }
              local oneHitKo = effect == "one_hit_ko"
                or effect == "ohko"
                or (moveRecord ~= nil and moveRecord.oneHitKo == true)
              local moveType = moveRecord ~= nil and moveRecord.moveType or nil
              if bridge:abilityOf(foe) == "NORMALIZE" then
                moveType = "normal"
              end
              local effectiveness = nil
              if type(moveType) == "string" and type(chart) == "table" and type(types) == "table" then
                local foresight = context:hasBattleEffect(target, "foresight")
                local miracleEye = context:hasBattleEffect(target, "miracleeye")
                local moldBreaker = bridge:abilityOf(foe) == "MOLD_BREAKER"
                local levitate = not moldBreaker and bridge:abilityOf(target) == "LEVITATE"
                local defenderTypes = types[target] or {}
                if moveType == "ground" and magnetRise == true and bridge:effectiveHeldItem(target) ~= "IRON_BALL" then
                  effectiveness = { numerator = 1, denominator = 1, immune = false }
                else
                  if moveType == "ground" and grounded == true then
                    local groundedTypes = {}
                    for _, defenderType in ipairs(defenderTypes) do
                      if defenderType ~= "flying" then
                        groundedTypes[#groundedTypes + 1] = defenderType
                      end
                    end
                    defenderTypes = groundedTypes
                  end
                  effectiveness = TypeEffectiveness.resolve(chart, moveType, defenderTypes, {
                    psychicDarkImmunityBypassed = miracleEye,
                    normalGhostImmunityBypassed = foresight or bridge:abilityOf(foe) == "SCRAPPY",
                    fightingGhostImmunityBypassed = foresight or bridge:abilityOf(foe) == "SCRAPPY",
                    abilityImmunity = levitate and moveType == "ground",
                    airborne = grounded ~= true,
                  })
                end
              end
              local holderLevel = type(stats) == "table" and type(stats[target]) == "table" and stats[target].level
                or nil
              local foeStats = type(stats) == "table" and stats[foe] or nil
              local foeLevel = type(foeStats) == "table" and foeStats.level or nil
              if
                oneHitKo
                and type(holderLevel) == "number"
                and type(foeLevel) == "number"
                and holderLevel <= foeLevel
                and effectiveness ~= nil
                and not effectiveness.immune
              then
                threatens = true
              elseif
                power > 0
                and not fixedEffects[
                  effect --[[@as string?]] or ""
                ]
                and moveRecord ~= nil
                and moveRecord.fixedDamage ~= true
                and effectiveness ~= nil
              then
                if effectiveness.numerator > effectiveness.denominator then
                  threatens = true
                end
              end
            elseif answer.key == "FOREWARN" then
              local score = type(power) == "number" and power or 0
              if power == 1 then
                score = (
                  effect == "one_hit_ko"
                  or effect == "ohko"
                  or (moveRecord ~= nil and moveRecord.oneHitKo == true)
                )
                    and 150
                  or (effect == "counter" or effect == "mirror_coat" or effect == "metal_burst") and 120
                  or 80
              end
              if score > selectedPower then
                selectedPower = score
                selectedMove = moveName
              elseif score == selectedPower then
                local random = state.rng --[[@as table<string, unknown>]]
                assert(type(random.nextU16) == "function", "Forewarn ties draw from the battle stream")
                if random.nextU16(random, "forewarn", { combatant = target }) % 2 == 1 then
                  selectedMove = moveName
                end
              end
            end
          end
        end
      end
      if answer.key == "FOREWARN" and selectedPower == 0 then
        local candidates = {} ---@type table<integer, { combatant: integer, moves: table<integer, table<string, unknown>> }>
        for _, foe in ipairs(foes) do
          local foeMon = BattleState.combatant(state, foe).mon --[[@as table<string, unknown>]]
          local moves = foeMon.moves --[[@as table<integer, table<string, unknown>>]]
          if #moves > 0 then
            candidates[#candidates + 1] = { combatant = foe, moves = moves }
          end
        end
        if #candidates > 0 then
          local candidate = candidates[1]
          local positionOrder = state.positionOrder --[[@as integer[] ]]
          if #positionOrder > 2 then
            local random = state.rng --[[@as table<string, unknown>]]
            assert(type(random.nextU16) == "function", "Forewarn doubles fallback draws from the battle stream")
            local foeDraw = random.nextU16(random, "forewarn_target", { combatant = target })
            candidate = candidates[(foeDraw % #candidates) + 1]
          end
          local random = state.rng --[[@as table<string, unknown>]]
          assert(type(random.nextU16) == "function", "Forewarn move fallback draws from the battle stream")
          local moveDraw = random.nextU16(random, "forewarn_move", { combatant = target, foe = candidate.combatant })
          selectedMove = candidate.moves[(moveDraw % #candidate.moves) + 1].move --[[@as string]]
        end
      end
      if answer.key == "ANTICIPATION" then
        if threatens then
          context:emit("ability", { kind = "ability", key = answer.key, combatant = target }, answer)
          noteAbility(state, target, answer.key)
        end
      elseif selectedMove ~= nil then
        context:emit("ability", { kind = "ability", key = answer.key, combatant = target }, {
          key = answer.key,
          combatant = target,
          move = selectedMove,
        })
        noteAbility(state, target, answer.key)
      end
    end
    if
      answer.kind == "trigger"
      and not suppressTrigger
      and not (timing == "entry" and answer.key == "INTIMIDATE")
      and answer.key ~= "TRACE"
      and answer.key ~= "FRISK"
      and answer.key ~= "ANTICIPATION"
      and answer.key ~= "FOREWARN"
    then
      local facts = nil
      if type(answer.weather) == "string" and answer.weather ~= "none" then
        local active = context:entryOf(target)
        facts = {
          operation = {
            kind = "weather-started",
            subject = { combatant = target, activation = active.activation },
            source = {
              kind = "ability",
              key = answer.key,
              actor = { combatant = target, activation = active.activation },
            },
            weather = answer.weather,
            origin = "entry-ability",
          },
        }
      end
      context:emit("ability", { kind = "ability", key = answer.key, combatant = target }, answer, nil, facts)
      noteAbility(state, target, answer.key)
    end
    if answer.loafing == true or answer.prevented == true then
      return answer.key --[[@as string]]
    end
  end
  if copiedTrace then
    consumedFlag = "trace"
  end
  return nil, consumedFlag
end

---@param state table<string, unknown> battle state after a move spends PP
---@param context table<string, unknown> battle context publishing the prevention
---@param user integer executing combatant
---@return boolean true when a living Damp holder prevented the effect
function NativeEffectHandlers.preventExplosion(state, context, user)
  local bridge = NativePassiveBridge.wrap(state)
  local userAbility = bridge:abilityOf(user)
  for _, combatantId in
    ipairs(state.combatantOrder --[[@as integer[] ]])
  do
    local holder = BattleState.combatant(state, combatantId)
    if holder.active ~= nil and holder.hp > 0 then
      if userAbility ~= "MOLD_BREAKER" then
        local outcome = bridge:invoke("beforeAction", combatantId, { actionCheck = true, explosion = true })
        for _, event in ipairs(outcome.events) do
          local answer = event --[[@as table<string, unknown>]]
          if answer.key == "DAMP" and answer.prevented == true then
            context:emit("ability", { kind = "ability", key = "DAMP", combatant = combatantId }, answer)
            noteAbility(state, combatantId, "DAMP")
            return true
          end
        end
      end
    end
  end
  return false
end

---@param state table<string, unknown> live battle state under PP accounting
---@param user integer combatant using the move
---@param targets integer[] distinct targeted combatants
---@return integer extra PP charged by Pressure
function NativeEffectHandlers.pressureCost(state, user, targets)
  local bridge = NativePassiveBridge.wrap(state)
  local seen = {} ---@type table<integer, boolean>
  local extra = 0
  for _, target in ipairs(targets) do
    if not seen[target] then
      seen[target] = true
      local outcome = bridge:invoke("beforeAction", target, { moveUse = { user = user, targets = { target } } })
      for _, event in ipairs(outcome.events) do
        if
          (event --[[@as table<string, unknown>]]).extraPp == 1
        then
          extra = extra + 1
        end
      end
    end
  end
  return extra
end

---@param state table<string, unknown> live battle state under the sleep gate
---@param combatantId integer holder under the sleep gate
---@return boolean true when Early Bird halves this holder's sleep duration
function NativeEffectHandlers.earlyBird(state, combatantId)
  return NativePassiveBridge.wrap(state):abilityOf(combatantId) == "EARLY_BIRD"
end

---@class NativeTimingFacts
---@field maxHp table<integer, integer> battle maximum health per combatant
---@field types table<integer, string[]> semantic types per combatant
---@field occupants table<integer, integer> active combatant per position
---@field stats table<integer, table<string, integer>>? live level and battle stats per combatant
---@field entryTurns table<integer, integer>? turn each active combatant entered its current position
---@field nativeTurn integer? battle turn represented by this pass
---@field sides table<integer, integer>? owning side per combatant
---@field entrant integer? combatant entering the field under an entry pass
---@field grounded boolean? true when spikes-family layers price the entrant
---@field chart table<string, unknown>? session chart view resolving effectiveness
---@field slept table<integer, boolean>? sleeping combatants under nightmare watch
---@field sleeping table<integer, boolean>? active sleeping combatants under Uproar
---@field soundproof table<integer, boolean>? active Soundproof answers under Uproar
---@field magicGuard table<integer, boolean>? active Magic Guard holders
---@field abilities table<integer, string>? active effective abilities
---@field weather string? effective field weather under the pass
---@field weatherSuppressed boolean? true when Cloud Nine or Air Lock suppresses weather
---@field bigRoot table<integer, boolean>? active Big Root holders lifting drain and recovery
---@field healBlocked table<integer, boolean>? active Heal Block holders refusing recovery

---@type table<string, table<string, unknown>>? native definitions by key, captured once
local cachedDefinitions = nil

--- Captures the native volatile and field definitions through their
--- existing registration surface. The sink only records the definition
--- records; nothing is frozen, published, or mutated.
---@return table<string, table<string, unknown>> native definitions by key
local function nativeDefinitions()
  if cachedDefinitions ~= nil then
    return cachedDefinitions
  end
  local captured = {}
  local function captureNativeEffect(_, key, definition, _)
    assert(type(key) == "string" and key ~= "", "native definitions carry their key")
    assert(type(definition) == "table", "native definitions travel as records")
    captured[key] = definition
  end
  local sink = {
    registerEffect = captureNativeEffect,
  }
  VolatileEffects.register(sink, "native-effect-handlers")
  FieldEffects.register(sink, "native-effect-handlers")
  cachedDefinitions = captured
  return captured
end

--- Resolves one native definition for typed battle-local writes. Unknown
--- keys fail explicitly so callers never store an undeclared condition.
---@param key string definition identity under resolution
---@return table<string, unknown> the native definition record
function NativeEffectHandlers.definitionFor(key)
  assert(type(key) == "string" and key ~= "", "typed writes name their definition")
  local definition = nativeDefinitions()[key]
  if definition == nil then
    error(BattleErrors.missingBehavior("no native effect definition is declared for the key", { key = key }))
  end
  return definition
end

---@param facts NativeTimingFacts per-pass battle facts under the handlers
---@param combatant integer combatant identity under the tick
---@return integer battle maximum health for the combatant
local function maxHpOf(facts, combatant)
  local ceiling = facts.maxHp[combatant]
  if type(ceiling) ~= "number" or ceiling % 1 ~= 0 or ceiling < 1 then
    error(BattleErrors.invalidState("residual ticks read battle maximum health", { combatant = combatant }))
  end
  return ceiling --[[@as integer]]
end

---@param facts NativeTimingFacts per-pass battle facts under the handlers
---@param combatant integer combatant identity under the tick
---@return string[] semantic types for the combatant
local function typesOf(facts, combatant)
  local types = facts.types[combatant]
  if type(types) ~= "table" or #types == 0 then
    error(BattleErrors.invalidState("residual ticks read semantic type facts", { combatant = combatant }))
  end
  return types --[[@as string[] ]]
end

---@param health table<integer, integer> battle-local health under the pass
---@param combatant integer combatant identity under inspection
---@return integer current pass health for the combatant
local function healthOf(health, combatant)
  local hp = health[combatant]
  if type(hp) ~= "number" or hp % 1 ~= 0 then
    error(BattleErrors.invalidState("residual ticks read battle-local health", { combatant = combatant }))
  end
  return hp --[[@as integer]]
end

---@param instance table<string, unknown> live instance under the countdown
---@return integer remaining turns after this tick
local function countDown(instance)
  local state = instance.state --[[@as table<string, unknown>]]
  if type(state) ~= "table" then
    error(BattleErrors.invalidState("countdowns tick a state record", { key = instance.key }))
  end
  if
    type(state.turns) ~= "number" or state.turns --[[@as integer]]
      % 1 ~= 0
  then
    error(BattleErrors.invalidState("countdowns tick an integer turn counter", { key = instance.key }))
  end
  local remaining = state.turns --[[@as integer]] - 1
  state.turns = remaining
  return remaining
end

---@param instance table<string, unknown> live instance under expiry
---@return table<string, unknown> expiry event echoing the instance owner
local function expireEvent(instance)
  local scope = instance.scope --[[@as table<string, unknown>]]
  local event = { kind = "expire", key = instance.key }
  for _, field in ipairs({ "combatant", "side", "position" }) do
    if scope[field] ~= nil then
      event[field] = scope[field]
    end
  end
  return event
end

---@param facts NativeTimingFacts per-pass battle facts under the handlers
---@param health table<integer, integer> battle-local health under the pass
---@param combatant integer combatant identity receiving damage
---@param divisor integer maximum-health divisor for the tick
---@return integer damage dealt after application
local function dealFraction(facts, health, combatant, divisor)
  local damage = math.floor(maxHpOf(facts, combatant) / divisor)
  if damage < 1 then
    damage = 1
  end
  health[combatant] = healthOf(health, combatant) - damage
  return damage
end

---@param types string[] semantic types under inspection
---@param immune table<string, boolean> types unaffected by the weather
---@return boolean true when the weather spares the combatant
local function weatherImmune(types, immune)
  for _, key in ipairs(types) do
    if immune[key] == true then
      return true
    end
  end
  return false
end

---@param health table<integer, integer> battle-local health under the pass
---@param combatant integer combatant identity under inspection
---@return boolean true when the combatant holds a live entry this pass
local function anchored(health, combatant)
  -- Dormant carry-policy instances outlive their entry while benched;
  -- they stay silent until re-anchored instead of ticking dead health.
  return type(health[combatant]) == "number" and health[combatant] --[[@as integer]] > 0
end

---@param facts NativeTimingFacts per-pass battle facts under the handlers
---@param immune table<string, boolean> types unaffected by the weather
---@param key string weather identity under the damage
---@return fun(instance: table<string, unknown>, context: table<string, unknown>): table<string, unknown>[] handler damaging every exposed combatant in speed order
local function makeWeather(facts, immune, key)
  local function tickWeather(_, context)
    local health = context.health --[[@as table<integer, integer>]]
    if facts.weatherSuppressed == true then
      return {}
    end
    local speeds = context.speeds --[[@as table<integer, integer>?]]
    local order = {}
    for combatant in pairs(health) do
      order[#order + 1] = combatant
    end
    table.sort(order, function(left, right)
      local leftSpeed = 0
      local rightSpeed = 0
      if type(speeds) == "table" then
        if type(speeds[left]) == "number" then
          leftSpeed = speeds[left]
        end
        if type(speeds[right]) == "number" then
          rightSpeed = speeds[right]
        end
      end
      if leftSpeed ~= rightSpeed then
        return leftSpeed > rightSpeed
      end
      return left < right
    end)
    local events = {}
    for _, combatant in ipairs(order) do
      local magicGuard = facts.magicGuard
      local protected = type(magicGuard) == "table"
        and (magicGuard --[[@as table<integer, boolean>]])[combatant] == true
      if healthOf(health, combatant) > 0 and not protected and not weatherImmune(typesOf(facts, combatant), immune) then
        local damage = dealFraction(facts, health, combatant, 16)
        events[#events + 1] = { kind = "tick", key = key, combatant = combatant, amount = damage }
      end
    end
    return events
  end
  return tickWeather
end

-- Countdown-only families tick their timer and expire without health
-- effects; the session sweep removes the zeroed instance after its
-- final pass.
local function makeExpiry()
  local function tickExpiry(instance, _)
    if countDown(instance) > 0 then
      return nil
    end
    return expireEvent(instance)
  end
  return tickExpiry
end

---@param facts NativeTimingFacts per-pass battle facts under the handlers
local function checkBaseFacts(facts)
  assert(type(facts) == "table", "native handlers read their per-pass facts")
  assert(type(facts.maxHp) == "table", "native handlers read battle maximum health")
  assert(type(facts.types) == "table", "native handlers read semantic type facts")
  assert(type(facts.occupants) == "table", "native handlers read position occupancy")
end

---@param instance table<string, unknown> live instance under inspection
---@return integer combatant identity owning the instance scope
local function scopeCombatant(instance)
  local scope = instance.scope --[[@as table<string, unknown>]]
  if type(scope) ~= "table" or type(scope.combatant) ~= "number" then
    error(BattleErrors.invalidState("combatant-scoped handlers read their owner", { key = instance.key }))
  end
  return scope.combatant --[[@as integer]]
end

---@param instance table<string, unknown> live instance under inspection
---@return integer side identity owning the instance scope
local function scopeSide(instance)
  local scope = instance.scope --[[@as table<string, unknown>]]
  if type(scope) ~= "table" or type(scope.side) ~= "number" then
    error(BattleErrors.invalidState("side-scoped handlers read their owner", { key = instance.key }))
  end
  return scope.side --[[@as integer]]
end

---@param facts NativeTimingFacts per-pass battle facts under the handlers
---@param combatant integer combatant identity under inspection
---@return table<string, integer> live level and battle stats for the combatant
local function statsOf(facts, combatant)
  local stats = facts.stats --[[@as table<integer, table<string, integer>>?]]
  if type(stats) ~= "table" then
    error(BattleErrors.invalidState("action handlers read live battle stats", { combatant = combatant }))
  end
  local owned = stats[combatant]
  if type(owned) ~= "table" then
    error(BattleErrors.invalidState("action handlers read live battle stats", { combatant = combatant }))
  end
  for _, field in ipairs({ "level", "attack", "defense" }) do
    if
      type(owned[field]) ~= "number" or owned[field] --[[@as integer]]
        % 1 ~= 0
    then
      error(BattleErrors.invalidState("action handlers read live battle stats", { combatant = combatant }))
    end
  end
  return owned --[[@as table<string, integer>]]
end

---@param context table<string, unknown> pass context carrying the battle stream
---@return table<string, unknown> labeled battle stream for rolled ticks
local function checkBattleStream(context)
  local stream = context.stream --[[@as table<string, unknown>?]]
  if type(stream) ~= "table" or type(stream.nextU16) ~= "function" then
    error(BattleErrors.invalidState("rolled handlers draw from the battle stream", {}))
  end
  return stream --[[@as table<string, unknown>]]
end

-- Confusion strikes itself half the time as a 40-power typeless physical
-- hit of its own Attack against its own Defense. The 50% check draws one
-- labeled battle-stream draw before any damage roll, in source order.
local CONFUSION_POWER = 40
local CONFUSION_HIT_THRESHOLD = 32768

--- Builds the executable native handlers for one residual pass. Only keys
--- with reachable native setters are bound; a collected instance without
--- a handler fails loudly through the dispatch owner instead of ticking
--- silently.
---@param facts NativeTimingFacts per-pass battle facts under the handlers
---@return table<string, fun(instance: table<string, unknown>, context: table<string, unknown>): unknown> handlers by definition key
local function buildResidualHandlers(facts)
  checkBaseFacts(facts)
  local handlers = {}

  ---@param instance table<string, unknown> live leech-seed instance under the tick
  ---@param context table<string, unknown> residual pass context under mutation
  ---@return unknown tick event, or nil when the victim holds no live entry
  local function leechseed(instance, context)
    local health = context.health --[[@as table<integer, integer>]]
    local victim = instance
      .scope --[[@as table<string, unknown>]]
      .combatant --[[@as integer]]
    if not anchored(health, victim) then
      return nil
    end
    local magicGuard = facts.magicGuard
    if
      type(magicGuard) == "table" and (magicGuard --[[@as table<integer, boolean>]])[victim] == true
    then
      return nil
    end
    -- The seeder and what its sapped health became ride the tick for the
    -- seeder-to-victim residual animation (subscript_0069_LeechSeed).
    -- Retail saps into the seeder's positional slot: the drain runs only
    -- while that slot holds a living mon, and the occupant is pictured
    -- and healed even after the seeder itself left the field. Resolve
    -- and validate the occupant before any health mutates; without one
    -- there is no drain, exactly like the native hp gate.
    local sourcePosition = type(instance.source) == "table"
        and (instance.source --[[@as table<string, unknown>]]).position
      or nil
    local occupant = type(sourcePosition) == "number" and facts.occupants[
      sourcePosition --[[@as integer]]
    ] or nil
    if type(occupant) ~= "number" or type(health[occupant]) ~= "number" or health[occupant] <= 0 then
      return nil
    end
    local damage = dealFraction(facts, health, victim, 8)
    local transfer = "none"
    do
      local abilities = facts.abilities
      if type(abilities) == "table" and abilities[victim] == "LIQUID_OOZE" then
        magicGuard = facts.magicGuard
        if type(magicGuard) ~= "table" or magicGuard[occupant] ~= true then
          health[occupant] = health[occupant] - damage
          return {
            {
              kind = "tick",
              key = "leechseed",
              combatant = victim,
              amount = damage,
              seeder = occupant,
              transfer = "liquid-ooze",
            },
            { kind = "tick", key = "liquid-ooze", combatant = occupant, amount = damage },
          }
        end
      else
        -- Big Root lifts the sapped recovery thirty percent while Heal
        -- Block refuses it; the victim still pays (retail LeechSeed
        -- LEECH_BOOST and heal-block gates).
        local healBlocked = facts.healBlocked
        transfer = "none"
        if type(healBlocked) ~= "table" or healBlocked[occupant] ~= true then
          transfer = "heal"
          local ceiling = maxHpOf(facts, occupant)
          local missing = ceiling - healthOf(health, occupant)
          if missing > 0 then
            local bigRoot = facts.bigRoot
            local restored = damage
            if type(bigRoot) == "table" and bigRoot[occupant] == true then
              restored = math.floor(damage * 130 / 100)
            end
            if restored > missing then
              restored = missing
            end
            health[occupant] = healthOf(health, occupant) + restored
          end
        end
      end
    end
    return {
      kind = "tick",
      key = "leechseed",
      combatant = victim,
      amount = damage,
      seeder = occupant,
      transfer = transfer,
    }
  end
  handlers.leechseed = leechseed

  ---@param instance table<string, unknown> live curse instance under the tick
  ---@param context table<string, unknown> residual pass context under mutation
  ---@return unknown tick event, or nil when the victim holds no live entry
  local function curse(instance, context)
    local health = context.health --[[@as table<integer, integer>]]
    local victim = instance
      .scope --[[@as table<string, unknown>]]
      .combatant --[[@as integer]]
    if not anchored(health, victim) then
      return nil
    end
    local magicGuard = facts.magicGuard
    if
      type(magicGuard) == "table" and (magicGuard --[[@as table<integer, boolean>]])[victim] == true
    then
      return nil
    end
    local damage = dealFraction(facts, health, victim, 4)
    return { kind = "tick", key = "curse", combatant = victim, amount = damage }
  end
  handlers.curse = curse

  ---@param instance table<string, unknown> live aqua-ring instance under the tick
  ---@param context table<string, unknown> residual pass context under mutation
  ---@return unknown healing event, or nil when nothing is restored
  local function aquaring(instance, context)
    local health = context.health --[[@as table<integer, integer>]]
    local combatant = instance
      .scope --[[@as table<string, unknown>]]
      .combatant --[[@as integer]]
    if not anchored(health, combatant) then
      return nil
    end
    -- Big Root lifts the ring recovery thirty percent (retail
    -- AquaRingHeal LEECH_BOOST gate).
    local ceiling = maxHpOf(facts, combatant)
    local missing = ceiling - healthOf(health, combatant)
    if missing <= 0 then
      return nil
    end
    local restored = math.floor(ceiling / 16)
    local bigRoot = facts.bigRoot
    if type(bigRoot) == "table" and bigRoot[combatant] == true then
      restored = math.floor(restored * 130 / 100)
    end
    if restored < 1 then
      return nil
    end
    if restored > missing then
      restored = missing
    end
    health[combatant] = healthOf(health, combatant) + restored
    return { kind = "healed", key = "aquaring", combatant = combatant, restored = restored }
  end
  handlers.aquaring = aquaring

  ---@param instance table<string, unknown> live perish-song instance under the countdown
  ---@param context table<string, unknown> residual pass context under mutation
  ---@return unknown expiry event, or nil when the countdown keeps running
  local function perishsong(instance, context)
    local health = context.health --[[@as table<integer, integer>]]
    local combatant = instance
      .scope --[[@as table<string, unknown>]]
      .combatant --[[@as integer]]
    if not anchored(health, combatant) then
      return nil
    end
    if countDown(instance) > 0 then
      return nil
    end
    health[combatant] = 0
    return expireEvent(instance)
  end
  handlers.perishsong = perishsong

  ---@param instance table<string, unknown> live wish instance under the countdown
  ---@param context table<string, unknown> residual pass context under mutation
  ---@return unknown expiry and healing events, or nil while the countdown keeps running
  local function wish(instance, context)
    local health = context.health --[[@as table<integer, integer>]]
    if countDown(instance) > 0 then
      return nil
    end
    -- The sapped slot resolves like leech seed: the wish lands on
    -- whoever holds the wished position when the countdown ends
    -- (subscript_0136_WishHeal heals MSG_TEMP, the slot occupant).
    local occupant = facts.occupants[
      instance
        .scope --[[@as table<string, unknown>]]
        .position --[[@as integer]]
    ]
    if type(occupant) ~= "number" or type(health[occupant]) ~= "number" or health[occupant] <= 0 then
      return nil
    end
    -- Heal Block refuses the incoming wish (retail WishHeal gate).
    local healBlocked = facts.healBlocked
    if type(healBlocked) == "table" and healBlocked[occupant] == true then
      return {
        { kind = "expire", key = "wish", combatant = occupant, outcome = "blocked" },
      }
    end
    local ceiling = maxHpOf(facts, occupant --[[@as integer]])
    local missing = ceiling - health[occupant]
    if missing <= 0 then
      return {
        { kind = "expire", key = "wish", combatant = occupant, outcome = "full" },
      }
    end
    local restored = math.floor(ceiling / 2)
    if restored < 1 then
      restored = 1
    end
    if restored > missing then
      restored = missing
    end
    health[occupant] = health[occupant] + restored
    -- The heal lands before its coming-true line, like the subscript's
    -- animation and HP update ahead of its message. The landed heal
    -- reports through the residual operation below; the expire only
    -- selects the coming-true narration.
    return {
      { kind = "healed", key = "wish", combatant = occupant, restored = restored },
      { kind = "expire", key = "wish", combatant = occupant, outcome = "healed" },
    }
  end
  handlers.wish = wish

  handlers.sandstorm = makeWeather(facts, { rock = true, ground = true, steel = true }, "sandstorm")
  handlers.hail = makeWeather(facts, { ice = true }, "hail")

  -- Ingrain restores one sixteenth of maximum health like aqua ring.
  ---@param instance table<string, unknown> live ingrain instance under the tick
  ---@param context table<string, unknown> residual pass context under mutation
  ---@return unknown healing event, or nil when nothing is restored
  local function ingrain(instance, context)
    local health = context.health --[[@as table<integer, integer>]]
    local combatant = instance
      .scope --[[@as table<string, unknown>]]
      .combatant --[[@as integer]]
    if not anchored(health, combatant) then
      return nil
    end
    -- Big Root lifts the root recovery thirty percent (retail
    -- IngrainHeal LEECH_BOOST gate).
    local ceiling = maxHpOf(facts, combatant)
    local missing = ceiling - healthOf(health, combatant)
    if missing <= 0 then
      return nil
    end
    local restored = math.floor(ceiling / 16)
    local bigRoot = facts.bigRoot
    if type(bigRoot) == "table" and bigRoot[combatant] == true then
      restored = math.floor(restored * 130 / 100)
    end
    if restored < 1 then
      return nil
    end
    if restored > missing then
      restored = missing
    end
    health[combatant] = healthOf(health, combatant) + restored
    return { kind = "healed", key = "ingrain", combatant = combatant, restored = restored }
  end
  handlers.ingrain = ingrain

  -- Nightmare drains one quarter of maximum health from sleeping
  -- victims; waking zeroes the countdown so the sweep drops it. Sleep
  -- facts arrive per pass beside the health map because the residual
  -- context carries no mon records.
  local slept = facts.slept
  if type(slept) ~= "table" then
    slept = {}
  end
  ---@param instance table<string, unknown> live nightmare instance under the tick
  ---@param context table<string, unknown> residual pass context under mutation
  ---@return unknown tick event, expiry event, or nil when the victim holds no live entry
  local function nightmare(instance, context)
    local health = context.health --[[@as table<integer, integer>]]
    local victim = instance
      .scope --[[@as table<string, unknown>]]
      .combatant --[[@as integer]]
    if not anchored(health, victim) then
      return nil
    end
    local magicGuard = facts.magicGuard
    if
      type(magicGuard) == "table" and (magicGuard --[[@as table<integer, boolean>]])[victim] == true
    then
      return nil
    end
    if
      (slept --[[@as table<integer, boolean>]])[victim] ~= true
    then
      instance
        .state --[[@as table<string, unknown>]]
        .turns = 0
      return expireEvent(instance)
    end
    local damage = math.floor(maxHpOf(facts, victim) / 4)
    health[victim] = healthOf(health, victim) - damage
    instance
      .state --[[@as table<string, unknown>]]
      .turns = 1
    return { kind = "tick", key = "nightmare", combatant = victim, amount = damage }
  end
  handlers.nightmare = nightmare

  -- Binding counts down first: bound turns drain one sixteenth of
  -- maximum health, and the zeroed countdown releases silently through
  -- the session sweep after its expiry event.
  ---@param instance table<string, unknown> live binding instance under the tick
  ---@param context table<string, unknown> residual pass context under mutation
  ---@return unknown tick event, expiry event, or nil when the victim holds no live entry
  local function bind(instance, context)
    local health = context.health --[[@as table<integer, integer>]]
    local victim = instance
      .scope --[[@as table<string, unknown>]]
      .combatant --[[@as integer]]
    if not anchored(health, victim) then
      return nil
    end
    if countDown(instance) <= 0 then
      -- The release names the binding move (subscript_0060_BindEnd).
      local released = expireEvent(instance)
      released.move = (instance.state --[[@as table<string, unknown>]]).move
      return released
    end
    local magicGuard = facts.magicGuard
    if
      type(magicGuard) == "table" and (magicGuard --[[@as table<integer, boolean>]])[victim] == true
    then
      return nil
    end
    local damage = math.floor(maxHpOf(facts, victim) / 16)
    health[victim] = healthOf(health, victim) - damage
    local state = instance.state --[[@as table<string, unknown>]]
    return { kind = "tick", key = "bind", combatant = victim, amount = damage, bindingMove = state.move }
  end
  handlers.bind = bind

  -- Flinch marks expire silently: the native mark only ever gates the
  -- current turn, so the countdown drops it without an event.
  ---@param instance table<string, unknown> live flinch mark under the tick
  ---@return unknown silence; the countdown drops the mark
  local function flinch(instance, _)
    countDown(instance)
    return nil
  end
  handlers.flinch = flinch

  -- Drowsiness counts end-of-turn passes (UMC_STATE_YAWN): the first
  -- pass spends 2 -> 1 silently and the second triggers FallAsleep
  -- (subscript_0018). Ability, status, and Uproar checks precede the
  -- duration draw; only an admitted sleep samples 2..5 and writes the
  -- status owner, returning a canonical status event for the executor.
  ---@param instance table<string, unknown> live drowsiness instance under the tick
  ---@param context table<string, unknown> residual pass context under mutation
  ---@return unknown status request, refusal, or silence while drowsy
  local function yawn(instance, context)
    local combatant = scopeCombatant(instance)
    local health = context.health --[[@as table<integer, integer>]]
    if not anchored(health, combatant) then
      return nil
    end
    if countDown(instance) > 0 then
      return nil
    end
    local abilities = facts.abilities
    local ability = type(abilities) == "table" and abilities[combatant] or nil
    local weather = facts.weather or "none"
    if type(ability) == "string" and ability ~= "" and ability ~= "NONE" then
      local outcome = NativePassiveBridge.invokeFacts({ combatant = combatant, ability = ability }, "beforeHit", {
        statusAttempt = "sleep",
        weather = weather,
      })
      for _, answer in ipairs(outcome.events) do
        if answer.prevented == true then
          return { kind = "sleep-refusal", reason = "status-ability", combatant = combatant, ability = ability }
        end
      end
    end
    local statusOf = context.statusOf --[[@as fun(combatant: integer): string?]]
    assert(type(statusOf) == "function", "deferred sleep reads the status owner")
    local status = statusOf(combatant)
    if status == "sleep" then
      return { kind = "sleep-refusal", reason = "already-asleep", combatant = combatant }
    end
    if status ~= nil then
      return nil
    end
    local uproarKind = context.uproarKind --[[@as fun(combatant: integer): string?]]
    assert(type(uproarKind) == "function", "deferred sleep reads live Uproar presence")
    local uproar = uproarKind(combatant)
    if uproar ~= nil and ability ~= "SOUNDPROOF" then
      return {
        kind = "sleep-refusal",
        reason = uproar == "self" and "sleep-uproar-self" or "sleep-uproar-other",
        combatant = combatant,
      }
    end
    local applyStatus = context.applyStatus --[[@as fun(combatant: integer, key: string, state: table<string, unknown>): boolean]]
    assert(type(applyStatus) == "function", "drowsy sleep writes through the status owner")
    local stream = checkBattleStream(context)
    -- subscript_0018_FallAsleep draws Random 3, 2 for the new sleep
    -- counter: two through five before the per-action decrement.
    local turns = 2 + (stream.nextU16(stream, "sleep_turns", { kind = "yawn", combatant = combatant }) % 4)
    if not applyStatus(combatant, "sleep", { turns = turns }) then
      return nil
    end
    return { kind = "status", key = "sleep", combatant = combatant, sourceKey = "yawn" }
  end
  handlers.yawn = yawn

  for _, key in ipairs({
    "raindance",
    "sunnyday",
    "reflect",
    "lightscreen",
    "safeguard",
    "mist",
    "gravity",
    "trickroom",
    "tailwind",
    "luckychant",
    "followme",
    "magiccoat",
    "snatch",
    "protect",
    "roost",
    "detect",
    "endure",
    "destinybond",
    "grudge",
    "rage",
    "embargo",
    "healblock",
    "magnetrise",
    "charge",
  }) do
    local expire = makeExpiry()
    if key == "raindance" or key == "sunnyday" then
      local function expireWeatherUnlessInnate(instance, context)
        local source = instance.source
        if type(source) == "table" and source.kind == "innate" then
          return nil
        end
        return expire(instance, context)
      end
      handlers[key] = expireWeatherUnlessInnate
    else
      handlers[key] = expire
    end
  end

  -- Uproar wakes each active sleeper that lacks Soundproof before it
  -- spends a turn. A wake pass pauses the countdown; a clear pass ticks
  -- and expires through the normal post-pass sweep. Source:
  -- UMC_STATE_UPROAR in src/battle/battle_controller_player.c.
  local sleeping = facts.sleeping --[[@as table<integer, boolean>?]] or {}
  local soundproof = facts.soundproof --[[@as table<integer, boolean>?]] or {}
  ---@param instance table<string, unknown> live Uproar instance under residual timing
  ---@param context table<string, unknown> residual pass context carrying wake
  ---@return unknown nil when sleepers wake; otherwise the normal expiry result
  local function uproar(instance, context)
    local health = context.health --[[@as table<integer, integer>]]
    local candidates = {}
    for combatant, asleep in pairs(sleeping) do
      if asleep == true and health[combatant] ~= nil and healthOf(health, combatant) > 0 then
        candidates[#candidates + 1] = combatant
      end
    end
    table.sort(candidates)
    local wake = context.wake --[[@as fun(combatant: integer, source: integer): boolean?]]
    local source = scopeCombatant(instance)
    local woke = false
    for _, combatant in ipairs(candidates) do
      if soundproof[combatant] ~= true then
        if type(wake) ~= "function" then
          error(BattleErrors.invalidState("Uproar residuals wake sleepers through the status owner", {}))
        end
        if wake(combatant, source) == true then
          sleeping[combatant] = false
          woke = true
        end
      end
    end
    if woke then
      return nil
    end
    if countDown(instance) > 0 then
      return nil
    end
    return expireEvent(instance)
  end
  handlers.uproar = uproar

  ---@param _ table<string, unknown> inactive Rage residual marker
  ---@return nil Rage has no residual effect
  local function rage(_)
    return nil
  end
  handlers.rage = rage

  ---@param instance table<string, unknown> queued delayed strike at its residual slot
  ---@param context table<string, unknown> residual pass context under mutation
  ---@return unknown impact event, expiry event, or nil while the countdown continues
  local function futuresight(instance, context)
    local scope = instance.scope --[[@as table<string, unknown>]]
    local position = scope.position
    if type(position) ~= "number" then
      error(BattleErrors.invalidState("delayed strikes bind a target position", {}))
    end
    local occupant = facts.occupants[
      position --[[@as integer]]
    ]
    local state = instance.state --[[@as table<string, unknown>]]
    local nativeTurn = facts.nativeTurn
    local entryTurns = facts.entryTurns
    if type(nativeTurn) ~= "number" or type(entryTurns) ~= "table" then
      error(BattleErrors.invalidState("delayed strikes read the current entry turn", {}))
    end
    if
      type(occupant) == "number"
      and nativeTurn > state.turn --[[@as integer]]
      and entryTurns[occupant] == nativeTurn
    then
      return nil
    end
    if countDown(instance) > 0 then
      return nil
    end
    if type(occupant) ~= "number" then
      return expireEvent(instance)
    end
    local health = context.health --[[@as table<integer, integer>]]
    local before = health[occupant]
    if type(before) ~= "number" or before < 1 then
      return expireEvent(instance)
    end
    local amount = state.damage --[[@as integer]]
    local dealt = math.min(before, amount)
    health[occupant] = before - dealt
    return {
      kind = "struck",
      cause = {
        kind = "move",
        key = state.move --[[@as string]],
        combatant = state.attacker --[[@as integer]],
        activation = state.activation --[[@as integer]],
      },
      user = state.attacker,
      target = occupant,
      hitIndex = 1,
      damage = dealt,
      calculated = amount,
      delayed = true,
    }
  end
  handlers.futuresight = futuresight

  return handlers
end

-- Field and side conditions outlive every entry, so the entry pass only
-- affirms their presence: durations keep ticking at turn end and never
-- lose a turn to a switch-in.
---@return fun(instance: table<string, unknown>, context: table<string, unknown>): unknown handler affirming presence
local function affirmEntry()
  local function affirm(_, _)
    return nil
  end
  return affirm
end

--- Reads the standing hazard layer count from the side instance itself:
--- layers settle onto the side record when the hazard is laid, so the
--- entry pass prices its own instance without a second projected count.
---@param instance table<string, unknown> live hazard instance under the entry
---@return integer standing layers on the side
local function hazardLayers(instance)
  local state = instance.state --[[@as table<string, unknown>]]
  if
    type(state) ~= "table"
    or type(state.layers) ~= "number"
    or state.layers --[[@as integer]]
      % 1 ~= 0
    or state.layers --[[@as integer]]
      < 1
  then
    error(BattleErrors.invalidState("hazard handlers read their standing layer count", { key = instance.key }))
  end
  return state.layers --[[@as integer]]
end

--- Builds the executable native handlers for one entry pass. Hazards
--- strike only the entrant on their own side with source-derived
--- fractions; every other supported entry binding affirms presence.
---@param facts NativeTimingFacts per-pass battle facts under the handlers
---@return table<string, fun(instance: table<string, unknown>, context: table<string, unknown>): unknown> handlers by definition key
local function buildEntryHandlers(facts)
  checkBaseFacts(facts)
  assert(type(facts.sides) == "table", "entry handlers read the owning side per combatant")
  assert(type(facts.entrant) == "number", "entry handlers name their entrant")
  if type(facts.chart) ~= "table" then
    error(BattleErrors.invalidState("entry hazards read the session chart", {}))
  end
  local handlers = {}

  ---@param instance table<string, unknown> live hazard instance under the entry
  ---@param context table<string, unknown> entry pass context under mutation
  ---@return unknown tick event, or nil when the hazard spares the entrant
  local function stealthrock(instance, context)
    local entrant = facts.entrant --[[@as integer]]
    local magicGuard = facts.magicGuard
    if
      type(magicGuard) == "table" and (magicGuard --[[@as table<integer, boolean>]])[entrant] == true
    then
      return nil
    end
    local sides = facts.sides --[[@as table<integer, integer>]]
    if sides[entrant] ~= scopeSide(instance) then
      return nil
    end
    local resolved =
      TypeEffectiveness.resolve(facts.chart --[[@as table<string, unknown>]], "rock", typesOf(facts, entrant), {})
    if resolved.immune then
      return nil
    end
    local health = context.health --[[@as table<integer, integer>]]
    local hp = healthOf(health, entrant)
    if hp <= 0 then
      return nil
    end
    local damage = math.floor(maxHpOf(facts, entrant) * resolved.numerator / (8 * resolved.denominator))
    if damage < 1 then
      damage = 1
    end
    health[entrant] = hp - damage
    return { kind = "tick", key = instance.key, combatant = entrant, amount = damage }
  end
  handlers.stealthrock = stealthrock

  -- Spikes price grounded arrivals by standing layers: one layer costs
  -- one eighth of battle maximum health, two cost one sixth, and three
  -- cost one fourth. Levitation (flying types, magnet rise) avoids the
  -- layers while gravity holds every arrival down. Source references:
  -- BtlCmd_CheckSpikes in src/battle/battle_command.c and the hazards
  -- check subscript in files/battledata/script/subscript.
  ---@param instance table<string, unknown> live spikes instance under the entry
  ---@param context table<string, unknown> entry pass context under mutation
  ---@return unknown hazard event, or nil when the layers spare the entrant
  local function spikes(instance, context)
    local entrant = facts.entrant --[[@as integer]]
    local magicGuard = facts.magicGuard
    if
      type(magicGuard) == "table" and (magicGuard --[[@as table<integer, boolean>]])[entrant] == true
    then
      return nil
    end
    local sides = facts.sides --[[@as table<integer, integer>]]
    if sides[entrant] ~= scopeSide(instance) then
      return nil
    end
    if facts.grounded ~= true then
      return nil
    end
    local health = context.health --[[@as table<integer, integer>]]
    if healthOf(health, entrant) <= 0 then
      return nil
    end
    local layers = hazardLayers(instance)
    local divisor = 8
    if layers >= 3 then
      divisor = 4
    elseif layers >= 2 then
      divisor = 6
    end
    local damage = math.floor(maxHpOf(facts, entrant) / divisor)
    health[entrant] = healthOf(health, entrant) - damage
    if
      health[entrant] --[[@as integer]]
      < 0
    then
      health[entrant] = 0
    end
    return { kind = "hazard", key = "spikes", combatant = entrant, amount = damage }
  end
  handlers.spikes = spikes

  -- Toxic spikes poison grounded arrivals (badly at two layers) instead
  -- of dealing damage: a grounded poison arrival absorbs the layers
  -- through the hazard clearer, and steel arrivals shrug them off.
  -- Source references: BtlCmd_CheckToxicSpikes in
  -- src/battle/battle_command.c and the hazards check subscript in
  -- files/battledata/script/subscript.
  ---@param instance table<string, unknown> live toxic spikes instance under the arrival
  ---@param context table<string, unknown> entry pass context under mutation
  ---@return unknown hazard or absorb event, or nil when the layers spare the entrant
  local function toxicspikes(instance, context)
    local entrant = facts.entrant --[[@as integer]]
    local sides = facts.sides --[[@as table<integer, integer>]]
    if sides[entrant] ~= scopeSide(instance) then
      return nil
    end
    if facts.grounded ~= true then
      return nil
    end
    local magicGuard = facts.magicGuard
    if type(magicGuard) == "table" and magicGuard[entrant] == true then
      return nil
    end
    for _, defenderType in ipairs(typesOf(facts, entrant)) do
      if defenderType == "poison" then
        local clearHazard = context.clearHazard --[[@as fun(): boolean?]]
        assert(type(clearHazard) == "function", "poison arrivals absorb their toxic layers")
        clearHazard()
        return { kind = "absorb", key = "toxicspikes", combatant = entrant }
      end
      if defenderType == "steel" then
        return nil
      end
    end
    local health = context.health --[[@as table<integer, integer>]]
    if healthOf(health, entrant) <= 0 then
      return nil
    end
    local applyStatus = context.applyStatus --[[@as fun(combatant: integer, key: string, state: table<string, unknown>): boolean]]
    assert(type(applyStatus) == "function", "toxic layers write through the status owner")
    if hazardLayers(instance) >= 2 then
      applyStatus(entrant, "toxic", { counter = 0 })
    else
      applyStatus(entrant, "poison", {})
    end
    return { kind = "hazard", key = "toxicspikes", combatant = entrant }
  end
  handlers.toxicspikes = toxicspikes

  for _, key in ipairs({
    "reflect",
    "lightscreen",
    "safeguard",
    "mist",
    "raindance",
    "sunnyday",
    "sandstorm",
    "hail",
    "gravity",
    "fog",
    "trickroom",
    "sacrificewish",
  }) do
    handlers[key] = affirmEntry()
  end

  return handlers
end

--- Builds the executable native handlers for one before-action pass.
--- Flinch denies the action outright; confusion counts down when its
--- owner acts, snaps out at zero, and otherwise risks the self-hit;
--- infatuation gates on a fair draw; encore, disable, and taunt count
--- down around their selection constraints; torment preserves silently
--- for the selection owner; drowsiness counts down to sleep.
---@param facts NativeTimingFacts per-pass battle facts under the handlers
---@return table<string, fun(instance: table<string, unknown>, context: table<string, unknown>): unknown> handlers by definition key
local function buildBeforeActionHandlers(facts)
  checkBaseFacts(facts)
  local handlers = {}

  -- Trace overrides are read by the passive bridge; their binding exists
  -- only to keep the entry-scoped state inside the typed effect bag.
  ---@return nil no event is emitted
  local function traceability()
    return nil
  end
  handlers.traceability = traceability

  ---@param instance table<string, unknown> live flinch marker under the gate
  ---@param context table<string, unknown> before-action pass context under mutation
  ---@return unknown block event consuming the one-turn marker
  local function flinch(instance, context)
    local combatant = scopeCombatant(instance)
    local health = context.health --[[@as table<integer, integer>]]
    if not anchored(health, combatant) then
      return nil
    end
    countDown(instance)
    context.blockedBy = instance.key
    return { kind = "blocked", key = instance.key, combatant = combatant }
  end
  handlers.flinch = flinch

  ---@param instance table<string, unknown> live recharge marker under the gate
  ---@param context table<string, unknown> before-action pass context under mutation
  ---@return unknown block event consuming the marker
  local function recharge(instance, context)
    if context.blockedBy ~= nil then
      return nil
    end
    local combatant = scopeCombatant(instance)
    local health = context.health --[[@as table<integer, integer>]]
    if not anchored(health, combatant) then
      return nil
    end
    countDown(instance)
    context.blockedBy = instance.key
    return { kind = "blocked", key = instance.key, combatant = combatant }
  end
  handlers.recharge = recharge

  ---@return nil the executor resolves Bide after persistent status gates
  local function bide(_, _)
    return nil
  end
  handlers.bide = bide

  ---@param instance table<string, unknown> live confusion instance under the gate
  ---@param context table<string, unknown> before-action pass context under mutation
  ---@return unknown emitted event records for the pass
  local function confusion(instance, context)
    if context.blockedBy ~= nil then
      return nil
    end
    local combatant = scopeCombatant(instance)
    local health = context.health --[[@as table<integer, integer>]]
    if not anchored(health, combatant) then
      return nil
    end
    if countDown(instance) <= 0 then
      return expireEvent(instance)
    end
    local stream = checkBattleStream(context)
    local cause = { kind = "confusion", combatant = combatant }
    local draw = stream.nextU16(stream, "confusion_hit", cause)
    -- subscript_0038_Confused announces every surviving check;
    -- subscript_0039_HurtSelfInConfusion follows it with the self-hit.
    local gate = { kind = "status-gate", key = instance.key, combatant = combatant, outcome = "passed" }
    if draw >= CONFUSION_HIT_THRESHOLD then
      return gate
    end
    gate.outcome = "self-hit"
    local stats = statsOf(facts, combatant)
    -- Confusion self-hits stay outside the strike-law checkpoints:
    -- explicit neutral facts keep the canonical owner strict without
    -- changing the self-hit arithmetic.
    local result = Damage.calculate({
      level = stats.level,
      power = CONFUSION_POWER,
      attack = stats.attack,
      defense = stats.defense,
      rawAttack = stats.attack,
      rawDefense = stats.defense,
      attackStage = 0,
      defenseStage = 0,
      criticalMultiplier = 1,
      category = "physical",
      burned = false,
      guts = false,
      stab = { numerator = 1, denominator = 1 },
      effectiveness = { numerator = 1, denominator = 1 },
      effectivenessFactors = { { numerator = 1, denominator = 1 } },
      weather = "none",
      weatherSuppressed = false,
      moveType = "typeless",
      solarBeam = false,
    }, stream)
    health[combatant] = healthOf(health, combatant) - result.amount
    context.blockedBy = instance.key
    return { gate, { kind = "tick", key = instance.key, combatant = combatant, amount = result.amount } }
  end
  handlers.confusion = confusion

  -- Infatuation immobilizes on a fair battle-stream draw and acts
  -- through otherwise; it carries no countdown. Source references: the
  -- move-fail state machine in src/battle/battle_controller_player.c
  -- and the infatuation subscript in files/battledata/script/subscript.
  ---@param instance table<string, unknown> live infatuation instance under the gate
  ---@param context table<string, unknown> before-action pass context under mutation
  ---@return unknown block event, or nil when the entry acts through
  local function infatuation(instance, context)
    if context.blockedBy ~= nil then
      return nil
    end
    local combatant = scopeCombatant(instance)
    local health = context.health --[[@as table<integer, integer>]]
    if not anchored(health, combatant) then
      return nil
    end
    local stream = checkBattleStream(context)
    local cause = { kind = "infatuation", combatant = combatant }
    -- subscript_0107_Infatuated names the lover on every check;
    -- subscript_0108_ImmobilizedByLove follows it with the block.
    local source = instance.source --[[@as table<string, unknown>]]
    local lover = source.combatant
    if type(lover) ~= "number" then
      error(BattleErrors.invalidState("infatuation names its lover", { key = instance.key }))
    end
    local gate = { kind = "status-gate", key = instance.key, combatant = combatant, outcome = "passed", lover = lover }
    if stream.nextU16(stream, "infatuation_gate", cause) % 2 == 0 then
      return gate
    end
    context.blockedBy = instance.key
    gate.outcome = "blocked"
    return { gate, { kind = "blocked", key = instance.key, combatant = combatant } }
  end
  handlers.infatuation = infatuation

  -- Encore counts down and names its forced move while it runs; the
  -- zeroed countdown expires through the session sweep. Move selection
  -- restriction at pick time stays with the selection owner: this
  -- timing only records the redirect verdict. Source reference:
  -- BtlCmd_TryEncore in src/battle/battle_command.c.
  ---@param instance table<string, unknown> live encore instance under the gate
  ---@param context table<string, unknown> before-action pass context under mutation
  ---@return unknown redirect or expiry event
  local function encore(instance, context)
    if context.blockedBy ~= nil then
      return nil
    end
    local combatant = scopeCombatant(instance)
    local health = context.health --[[@as table<integer, integer>]]
    if not anchored(health, combatant) then
      return nil
    end
    if countDown(instance) <= 0 then
      return expireEvent(instance)
    end
    local state = instance.state --[[@as table<string, unknown>]]
    if type(state.move) ~= "string" or state.move == "" then
      error(BattleErrors.invalidState("encore names its forced move", { key = instance.key }))
    end
    return { kind = "redirected", key = instance.key, combatant = combatant, move = state.move }
  end
  handlers.encore = encore

  -- Disable counts down and refuses only its named move; the zeroed
  -- countdown expires silently through the session sweep. Source
  -- reference: BtlCmd_TryDisable in src/battle/battle_command.c.
  ---@param instance table<string, unknown> live disable instance under the gate
  ---@param context table<string, unknown> before-action pass context under mutation
  ---@return unknown block event, or nil when the entry acts through
  local function disable(instance, context)
    if context.blockedBy ~= nil then
      return nil
    end
    local combatant = scopeCombatant(instance)
    local health = context.health --[[@as table<integer, integer>]]
    if not anchored(health, combatant) then
      return nil
    end
    if countDown(instance) <= 0 then
      return nil
    end
    local state = instance.state --[[@as table<string, unknown>]]
    if context.move == state.move then
      context.blockedBy = instance.key
      return { kind = "blocked", key = instance.key, combatant = combatant, move = state.move }
    end
    return nil
  end
  handlers.disable = disable

  -- Taunt counts down and refuses powerless (status) pending strikes;
  -- damaging strikes pass through, and the zeroed countdown expires
  -- silently through the session sweep. Source reference: the taunt
  -- subscript in files/battledata/script/subscript.
  ---@param instance table<string, unknown> live taunt instance under the gate
  ---@param context table<string, unknown> before-action pass context under mutation
  ---@return unknown block event, or nil when the entry acts through
  local function taunt(instance, context)
    if context.blockedBy ~= nil then
      return nil
    end
    local combatant = scopeCombatant(instance)
    local health = context.health --[[@as table<integer, integer>]]
    if not anchored(health, combatant) then
      return nil
    end
    if countDown(instance) <= 0 then
      return nil
    end
    if context.power == 0 then
      context.blockedBy = instance.key
      return { kind = "blocked", key = instance.key, combatant = combatant, move = context.move }
    end
    return nil
  end
  handlers.taunt = taunt

  -- Torment restricts move selection, never actions: no per-action
  -- native check exists, so this timing preserves the mark silently for
  -- the selection owner. Source reference: the torment subscript in
  -- files/battledata/script/subscript.
  ---@param instance table<string, unknown> live torment instance under the gate
  ---@return unknown silence; restriction lives at selection
  local function torment(instance, _)
    if type(instance.state) ~= "table" then
      error(BattleErrors.invalidState("timing handlers keep typed state a record", { key = instance.key }))
    end
    return nil
  end
  handlers.torment = torment

  return handlers
end

--- Builds the executable native handlers for one named finite timing.
--- Only keys with timing-valid native semantics are bound; a collected
--- instance without a handler fails loudly through the dispatch owner
--- instead of running another timing's semantics.
---@param facts NativeTimingFacts per-pass battle facts under the handlers
---@param timing string? finite timing under invocation, defaulting to the residual pass
---@return table<string, fun(instance: table<string, unknown>, context: table<string, unknown>): unknown> handlers by definition key
function NativeEffectHandlers.handlersFor(facts, timing)
  local selected = timing
  if selected == nil then
    selected = "residual"
  end
  assert(type(selected) == "string", "native handlers dispatch one named timing")
  if selected == "residual" then
    return buildResidualHandlers(facts)
  end
  if selected == "entry" then
    return buildEntryHandlers(facts)
  end
  if selected == "beforeAction" then
    return buildBeforeActionHandlers(facts)
  end
  error(BattleErrors.invalidState("native handlers dispatch only finite known timings", { timing = selected }))
end

return NativeEffectHandlers
