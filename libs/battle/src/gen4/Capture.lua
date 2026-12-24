-- Exact native catch and shake arithmetic plus the single owned throw path.
-- Native anchor: BattleSystem_CalculateBallShakes (battle command flow):
-- the rate and the tenths-fixed ball multiplier stage first with
-- left-to-right integer floors, sleep and freeze double the odds while
-- burn, paralysis, and poison add half, full odds guarantee the catch, and
-- each of the four shake checks spends one labeled draw until the first
-- failure. The ball leaves at the throw before any shake is staged; illegal
-- throws fail before spend with zero draws spent. A landed throw returns
-- the existing target record unchanged and claims no placement: retention
-- stays with the later committer. Visible shakes cap at three staged
-- checks while the catch needs all four probability checks; apricorn rate
-- bonuses adjust the rate before the clamp, and the safari stage adjusts
-- the rate at the throw from battle-local format state.

local Errors = require("libs.errors.src.Errors")
local CaptureContext = require("libs.battle.src.gen4.CaptureContext")
local CaptureFormats = require("libs.battle.src.gen4.formats.CaptureFormats")

---@alias ParticipantId integer
---@alias CombatantId integer
---@alias PersistentMonSource table<string, unknown>

---@class CombatantRef
---@field combatant integer
---@field activation integer?

---@class CaptureAttempt
---@field actor ParticipantId
---@field inventoryId string?
---@field ball string
---@field target CombatantRef
---@field sessionTarget table<string, unknown>? authoritative target facts from the session boundary
---@field sessionAttacker table<string, unknown>? authoritative attacker facts from the session boundary

---@class CaptureResult
---@field id integer
---@field target CombatantId
---@field source PersistentMonSource?
---@field ball string
---@field mon table<string, unknown>
---@field shakes integer
---@field context CaptureContext
---@field success boolean

---@class CaptureCalculation
---@field success boolean
---@field shakes integer
---@field reason string
---@field odds integer
---@field threshold integer?

local Capture = {}

Capture.CONSUMPTION_CHECKPOINT = "capture_throw"
Capture.SHAKE_LABEL = "capture:shake"
--- Visible shakes reported to presentation, capped below the probability law.
Capture.MAX_SHAKES = 3
--- Probability checks a non-guaranteed throw must pass to land the catch.
Capture.PROBABILITY_CHECKS = 4
Capture.GUARANTEED_ODDS = 255

---@param code string refusal code under report
---@param message string human-readable reason under report
---@param context table<string, unknown>? structured blame under report
---@return Errors.Error typed failure carrying the refusal code
local function failure(code, message, context)
  return Errors.new(code, message, context or { code = code })
end

---@param types unknown candidate type list under inspection
---@param wanted string[] type keys staging the bonus
---@return boolean true when a listed type is present
local function hasAnyType(types, wanted)
  if type(types) ~= "table" then
    return false
  end
  for _, entry in
    ipairs(types --[[@as string[] ]])
  do
    for _, key in ipairs(wanted) do
      if entry == key then
        return true
      end
    end
  end
  return false
end

--- Native Nest Ball law (battle_command.c): below level 40 the tenths
--- multiplier is 40 minus the target level, floored at one ball; level 40
--- and above throws plain 1x. Native anchor: NEST_BALL case, `40 - level`
--- with the `< 10` floor, defaulting to the plain multiplier otherwise.
---@param level number target level under staging
---@return integer tenths-fixed nest multiplier from the source law
local function nestMultiplier(level)
  if level >= 40 then
    return 10
  end
  local staged = math.floor(40 - level)
  if staged < 10 then
    staged = 10
  end
  return staged
end

---@param attackerLevel number thrower level under staging
---@param targetLevel number target level under staging
---@return integer staged rate factor from the floored native tiers
local function levelRateFactor(attackerLevel, targetLevel)
  if attackerLevel <= targetLevel then
    return 1
  end
  if math.floor(attackerLevel / 2) <= targetLevel then
    return 2
  end
  if math.floor(attackerLevel / 4) <= targetLevel then
    return 4
  end
  return 8
end

---@param weight number target weight in hectograms under staging
---@param rate number current rate under staging
---@return integer additive heavy adjustment from the staged weight bands
local function heavyAdjustment(weight, rate)
  if weight >= 4096 then
    return 40
  end
  if weight >= 3072 then
    return 30
  end
  if weight >= 2048 then
    return 20
  end
  if rate < 1024 then
    return -20
  end
  return 0
end

---@param odds integer staged odds under shaking
---@return integer shake threshold staging zero odds as an instant breakout
local function shakeThreshold(odds)
  if odds <= 0 then
    return 0
  end
  local inner = math.floor(0xFF0000 / odds)
  local first = math.floor(math.sqrt(inner))
  local second = math.floor(math.sqrt(first))
  return math.floor(0xFFFF0 / second)
end

--- Native safari catch-rate stages 0..12 as numerator/denominator pairs:
--- bait lowers the stage toward 10/40 while rock raises it toward 40/10.
local SAFARI_CATCH_RATE_STAGES = {
  { 10, 40 },
  { 10, 35 },
  { 10, 30 },
  { 10, 25 },
  { 10, 20 },
  { 10, 15 },
  { 10, 10 },
  { 15, 10 },
  { 20, 10 },
  { 25, 10 },
  { 30, 10 },
  { 35, 10 },
  { 40, 10 },
}

local FIXED_MULTIPLIER = { GREAT_BALL = 15, SAFARI_BALL = 15, SPORT_BALL = 15, ULTRA_BALL = 20 }

---@param ball string staged ball key under staging
---@param target table<string, unknown> staged target facts under staging
---@param env table<string, unknown> staged encounter facts under staging
---@return integer tenths-fixed ball multiplier
local function ballMultiplier(ball, target, env)
  local turns = env.turns --[[@as number]]
  local fixed = FIXED_MULTIPLIER[ball]
  if fixed ~= nil then
    return fixed
  end
  if ball == "NET_BALL" and hasAnyType(target.types, { "water", "bug" }) then
    return 30
  elseif ball == "DIVE_BALL" and env.method == "surf" then
    return 35
  elseif ball == "NEST_BALL" then
    return nestMultiplier(target.level --[[@as number]])
  elseif ball == "REPEAT_BALL" and env.pokedexCaught == true then
    return 30
  elseif ball == "TIMER_BALL" then
    return math.min(40, turns + 10)
  elseif ball == "DUSK_BALL" and (env.timeOfDay == "night" or env.inCave == true) then
    return 35
  elseif ball == "QUICK_BALL" and turns < 1 then
    return 40
  end
  return 10
end

--- Balls whose rate adjustment runs inside the native conditional branch
--- (itemTemp > ITEM_SAFARI_BALL): only their adjusted rate is clamped to
--- 255. The standard table balls (Poke, Great, Ultra, Safari) skip the
--- clamp, so a Safari stage can push the rate past 255 before the 1.5x
--- multiplier. Native anchor: the `catchRate > 0xFF` clamp sits inside the
--- conditional branch, while the table branch below it has none.
---@param ball string staged ball key under inspection
---@return boolean true when the native conditional branch clamps the rate
local function clampsRate(ball)
  return ball ~= "POKE_BALL" and ball ~= "GREAT_BALL" and ball ~= "ULTRA_BALL" and ball ~= "SAFARI_BALL"
end

---@param ball string staged ball key under staging
---@param rate number rate before the ball adjusts it
---@param target table<string, unknown> staged target facts under staging
---@param env table<string, unknown> staged encounter facts under staging
---@return number rate after the ball's own adjustment
local function ballAdjustedRate(ball, rate, target, env)
  local baseSpeed = target.baseSpeed --[[@as number]]
  if ball == "FAST_BALL" and baseSpeed >= 100 then
    return rate * 4
  elseif ball == "LURE_BALL" and env.fished == true then
    return rate * 3
  elseif ball == "MOON_BALL" and CaptureContext.isMoonLine(target.species) then
    return rate * 4
  elseif ball == "HEAVY_BALL" then
    return rate + heavyAdjustment(target.weight --[[@as number]], rate)
  elseif ball == "LEVEL_BALL" then
    return rate * levelRateFactor(env.attackerLevel --[[@as number]], target.level --[[@as number]])
  elseif ball == "LOVE_BALL" and target.species == env.attackerSpecies and target.gender ~= env.attackerGender then
    return rate * 8
  end
  return rate
end

---@param ball string staged ball key under staging
---@param target table<string, unknown> staged target facts under staging
---@param env table<string, unknown> staged encounter facts under staging
---@return number staged rate after the apricorn adjustments
---@return number staged tenths-fixed ball multiplier
local function stageRateAndMultiplier(ball, target, env)
  local rate = target.catchRate --[[@as number]]
  if ball == "SAFARI_BALL" and env.safariCatchRateStage ~= nil then
    local stage = env.safariCatchRateStage --[[@as integer]]
    assert(stage % 1 == 0 and stage >= 0 and stage <= 12, "safari throws carry a stage from 0 to 12")
    local pair = SAFARI_CATCH_RATE_STAGES[stage + 1]
    rate = math.floor((pair[1] * rate) / pair[2])
  end
  rate = ballAdjustedRate(ball, rate, target, env)
  if clampsRate(ball) then
    if rate > 0xFF then
      rate = 0xFF
    elseif rate < 0 then
      rate = 1
    end
  end
  return rate, ballMultiplier(ball, target, env)
end

--- Native status law (battle_command.c): sleep or freeze doubles the
--- modified rate, while burn, paralysis, poison, or bad poison adds half
--- with integer truncation; both clauses apply when both hold. The status
--- fact carries the canonical persistent-condition key (sleep, freeze,
--- burn, paralysis, poison, toxic); legacy capture vocabulary maps onto it.
---@param status unknown staged status fact under normalization
---@return string normalized canonical capture status, "healthy" when none
local function normalizeStatus(status)
  if status == "sleep" or status == "asleep" then
    return "sleep"
  end
  if status == "freeze" or status == "frozen" then
    return "freeze"
  end
  if status == "burn" or status == "burned" then
    return "burn"
  end
  if status == "paralysis" or status == "paralyzed" then
    return "paralysis"
  end
  if status == "poison" or status == "poisoned" or status == "toxic" or status == "badly_poisoned" then
    return "poison"
  end
  return "healthy"
end

---@param target table<string, unknown> staged target facts under staging
---@param rate number staged rate under staging
---@param multiplier number staged tenths-fixed multiplier under staging
---@return integer staged odds before the shake checks
local function stageOdds(target, rate, multiplier)
  local maxHp = target.maxHp --[[@as number]]
  local lostHp = maxHp * 3 - target.hp --[[@as number]] * 2
  local staged = math.floor((rate * multiplier) / 10)
  local odds = math.floor((staged * lostHp) / (maxHp * 3))
  local status = normalizeStatus(target.status)
  if status == "sleep" or status == "freeze" then
    odds = odds * 2
  end
  if status == "burn" or status == "paralysis" or status == "poison" then
    odds = math.floor((odds * 15) / 10)
  end
  return odds
end

---@param code string refusal code
---@param message string human-readable reason
---@param context table<string, unknown>? extra blame beside the code
local function refuse(code, message, context)
  local blame = { code = code }
  for key, value in pairs(context or {}) do
    blame[key] = value
  end
  error(failure(code, message, blame))
end

--- Resolves the throw's target combatant and its catchable mon.
---@param attempt CaptureAttempt
---@param battle table<string, unknown>
---@return integer targetId
---@return table<string, unknown> combatant
---@return table<string, unknown> mon
local function resolveTarget(attempt, battle)
  local targetRef = attempt.target
  if type(targetRef) ~= "table" or type(targetRef.combatant) ~= "number" then
    refuse("invalid_target", "throws name their target combatant")
  end
  local targetId = targetRef.combatant --[[@as integer]]
  local combatants = battle.combatants
  local combatant = type(combatants) == "table" and (combatants --[[@as table<integer, unknown>]])[targetId] or nil
  if type(combatant) ~= "table" then
    refuse("invalid_target", "the target holds no combatant", { target = targetId })
  end
  combatant = combatant --[[@as table<string, unknown>]]
  if targetRef.activation ~= nil and combatant.activation ~= nil and targetRef.activation ~= combatant.activation then
    refuse("invalid_target", "the entry token no longer holds the slot", { target = targetId })
  end
  local mon = combatant.mon
  if
    type(mon) ~= "table" or type((mon --[[@as table<string, unknown>]]).species) ~= "string"
  then
    refuse("invalid_target", "the target holds no catchable mon", { target = targetId })
  end
  local hp = combatant.hp
  if type(hp) ~= "number" or type(combatant.maxHp) ~= "number" or hp <= 0 then
    refuse("invalid_target", "fainted targets are not catchable", { target = targetId })
  end
  return targetId, combatant, mon --[[@as table<string, unknown>]]
end

--- Resolves the mode policy and refuses balls and targets it forbids.
---@param attempt CaptureAttempt
---@param battle table<string, unknown>
---@param combatant table<string, unknown>
---@param targetId integer
---@return CapturePolicy
local function resolvePolicy(attempt, battle, combatant, targetId)
  local mode = battle.mode
  if mode == nil then
    mode = "wild"
  end
  if type(mode) ~= "string" then
    refuse("unknown_mode", "the capture mode is missing")
  end
  local policy = CaptureFormats.policyFor(CaptureFormats.register(), mode --[[@as string]])
  if combatant.ownedByTrainer == true and not policy.trainerCapture then
    refuse("trainer_target", "trainer targets are refused without cost", { target = targetId })
  end
  if policy.scripted then
    refuse("scripted_battle", "tutorial throws belong to the script", { mode = policy.mode })
  end
  if policy.allowedBalls ~= nil then
    local admitted = false
    for _, allowed in ipairs(policy.allowedBalls) do
      admitted = admitted or allowed == attempt.ball
    end
    if not admitted then
      refuse("wrong_ball", "the mode admits only its own balls", { ball = attempt.ball, mode = policy.mode })
    end
  end
  -- A special mode pays for its own ball from its own counter and
  -- admits no other ball at all: an ordinary bag ball in a safari or
  -- contest battle refuses here, before any stock or counter moves,
  -- never debiting ordinary bag stock behind a special receipt.
  if policy.specialBall ~= nil and attempt.ball ~= policy.specialBall then
    refuse("wrong_ball", "the mode admits only its special ball", { ball = attempt.ball, mode = policy.mode })
  end
  return policy
end

local SPECIAL_COUNTER_REFUSAL = {
  safariBalls = "no_safari_balls",
  sportBalls = "no_sport_balls",
  parkBalls = "no_park_balls",
}

--- Refuses a throw whose special counter or shared stack holds no ball.
---@param attempt CaptureAttempt
---@param battle table<string, unknown>
---@param policy CapturePolicy
local function requireBall(attempt, battle, policy)
  local ball = attempt.ball
  if policy.counter ~= nil and policy.specialBall == ball then
    local counter = battle[policy.counter]
    if type(counter) ~= "number" or counter < 1 then
      local code = SPECIAL_COUNTER_REFUSAL[policy.counter] or "no_special_balls"
      refuse(code, "the special counter has no ball left", { mode = policy.mode })
    end
    return
  end
  local inventories = battle.inventories
  local stock = type(inventories) == "table"
      and (inventories --[[@as table<string, unknown>]])[attempt.inventoryId or "party"]
    or nil
  local quantities = type(stock) == "table" and (stock --[[@as table<string, unknown>]]).quantities or nil
  local units = type(quantities) == "table" and (quantities --[[@as table<string, integer>]])[ball] or 0
  if type(units) ~= "number" or units < 1 then
    refuse("empty", "the shared stack has no ball left", { ball = ball })
  end
end

--- Resolves the single typed target staging path: the session boundary
--- owns every capture fact, so the attempt carries the staged target
--- record resolved from the authoritative species, type, level, gender,
--- and condition owners (C01-C03). Combatant and mon records are never
--- scraped for flat capture fields; a missing staging record refuses as
--- a composition defect instead of guessing a species rate. Guaranteed
--- throws read no odds, so they stage without target facts.
---@param attempt CaptureAttempt throw under staging
---@return table<string, unknown> staged target facts from the session boundary
local function sessionTargetFor(attempt)
  local target = attempt.sessionTarget
  if type(target) ~= "table" then
    if CaptureContext.isGuaranteed(attempt.ball) then
      return {}
    end
    refuse("missing_fact", "the throw carries no staged target facts", { ball = attempt.ball })
  end
  return target --[[@as table<string, unknown>]]
end

-- The encounter facts the conditional balls read, from the battle's
-- launch environment (the source's battle setup facts): the completed
-- turn count (totalTurns, zero on the first turn), the target species'
-- Pokedex caught flag (BattleSystem_CheckMonCaught), the water or cave
-- battle terrain (BattleSystem_GetTerrainId), a fishing encounter
-- (BattleSystem_IsFishing), and the launch time of day.
---@param attempt CaptureAttempt
---@param battle table<string, unknown>
---@param policy CapturePolicy
---@param species string the target's species
---@return table<string, unknown>
local function envFactsFor(attempt, battle, policy, species)
  local actorSlot = (battle.combatants --[[@as table<integer, unknown>]])[attempt.actor]
  local holder = type(actorSlot) == "table" and actorSlot --[[@as table<string, unknown>]] or {}
  local actorMon = type(holder.mon) == "table" and holder.mon --[[@as table<string, unknown>]] or {}
  local sessionAttacker = attempt.sessionAttacker
  if type(sessionAttacker) ~= "table" then
    sessionAttacker = {}
  end
  local round = battle.round
  assert(type(round) == "number" and round % 1 == 0 and round >= 1, "throws read the live battle round")
  local environment = battle.environment
  assert(type(environment) == "table", "throws read the battle launch environment")
  ---@cast environment table<string, unknown>
  local caught = environment.caughtSpecies
  local facts = {
    mode = policy.mode,
    turns = round - 1,
    pokedexCaught = type(caught) == "table" and caught[species] == true,
    attackerLevel = sessionAttacker.level or actorMon.level,
    attackerSpecies = sessionAttacker.species or actorMon.species,
    attackerGender = sessionAttacker.gender or actorMon.gender,
    method = environment.terrain == "water" and "surf" or "land",
    fished = environment.fished == true,
    timeOfDay = environment.timeOfDay or "day",
    inCave = environment.terrain == "cave",
    backdrop = battle.backdrop or "field",
  }
  if policy.mode == "safari" and attempt.ball == "SAFARI_BALL" and type(battle.formatState) == "table" then
    facts.safariCatchRateStage = (battle.formatState --[[@as table<string, unknown>]]).safariCatchRateStage
  end
  return facts
end

--- Stages the validated context for a throw: resolves the target, the mode
--- policy, legality, resources, and the per-ball facts. Every refusal
--- below spends nothing.
---@param attempt CaptureAttempt throw under staging
---@param battle table<string, unknown> battle-owned execution state under staging
---@return CaptureContext staged context for calculation
---@return CapturePolicy effective mode policy for the throw
---@return integer target combatant identity for the throw
---@return table<string, unknown> target slot holding the mon
local function stageThrow(attempt, battle)
  local ball = attempt.ball
  if not CaptureContext.isBall(ball) then
    refuse("unknown_ball", "the throw names no recognized ball", { ball = ball })
  end
  local targetId, combatant, mon = resolveTarget(attempt, battle)
  local policy = resolvePolicy(attempt, battle, combatant, targetId)
  local context =
    CaptureContext.forBall(ball, sessionTargetFor(attempt), envFactsFor(attempt, battle, policy, mon.species))
  requireBall(attempt, battle, policy)
  return context, policy, targetId, combatant
end

--- Validates a throw without spending anything: illegal targets, scripted
--- battles, and missing resources fail here with zero draws, stock, or
--- state changed.
---@param attempt CaptureAttempt throw under validation
---@param view table<string, unknown> battle-owned execution state under validation
---@return boolean true when the throw may execute
function Capture.validate(attempt, view)
  assert(type(attempt) == "table", "throws validate an attempt record")
  assert(type(view) == "table", "throws validate against battle state")
  stageThrow(attempt, view)
  return true
end

--- Calculates exact odds and shakes from a staged context. Park throws
--- report full shakes with no threshold and spend no draws; other throws
--- spend one labeled shake draw per check until the first failure. Master
--- throws run the same checks at plain odds and then force the catch, so
--- a failed check still lands after spending its draw. The catch needs
--- four checks while visible shakes cap at three: passes one through
--- three shake visibly and the fourth decides silently.
---@param attempt CaptureAttempt throw under calculation
---@param context CaptureContext staged context carrying the facts each ball reads
---@param stream table<string, unknown> labeled native draw stream under calculation
---@return CaptureCalculation staged odds, shakes, and threshold
function Capture.calculate(attempt, context, stream)
  assert(type(attempt) == "table", "throws calculate from an attempt record")
  assert(type(stream) == "table", "shake checks spend labeled draws")
  CaptureContext.validate(context)
  local staged = context --[[@as CaptureContext]]
  local ball = staged.ball
  local target = staged.target --[[@as table<string, unknown>]]
  local env = staged.env --[[@as table<string, unknown>]]
  if CaptureContext.isGuaranteed(ball) then
    return { success = true, shakes = Capture.MAX_SHAKES, reason = "guaranteed", odds = Capture.GUARANTEED_ODDS }
  end
  local rate, multiplier = stageRateAndMultiplier(ball, target, env)
  local odds = stageOdds(target, rate, multiplier)
  if odds >= Capture.GUARANTEED_ODDS then
    return { success = true, shakes = Capture.MAX_SHAKES, reason = "guaranteed", odds = odds }
  end
  local threshold = shakeThreshold(odds)
  local cause = { ball = ball, odds = odds, threshold = threshold }
  local visibleShakes = 0
  for check = 1, Capture.PROBABILITY_CHECKS do
    local draw = (stream --[[@as BattleRng]]):nextU16(Capture.SHAKE_LABEL, cause)
    if draw >= threshold then
      -- Retail runs the shake loop before the Master Ball override
      -- (battle_command.c): the failed check spends its draw, then the
      -- throw lands anyway at full shakes.
      if ball == "MASTER_BALL" then
        return {
          success = true,
          shakes = Capture.MAX_SHAKES,
          reason = "guaranteed",
          odds = odds,
          threshold = threshold,
        }
      end
      return { success = false, shakes = visibleShakes, reason = "broke_free", odds = odds, threshold = threshold }
    end
    if check <= Capture.MAX_SHAKES then
      visibleShakes = visibleShakes + 1
    end
  end
  return { success = true, shakes = visibleShakes, reason = "caught", odds = odds, threshold = threshold }
end

---@param spent table<string, unknown> battle-owned execution state spending the throw
---@param policy CapturePolicy effective mode policy paying for the throw
---@param attempt CaptureAttempt throw paying for its ball
local function spendThrow(spent, policy, attempt)
  -- Retail tutorial ball stock is never consumed
  -- (battle_controller_player.c ~1755, Bag_TakeItem skipped under
  -- TRAINER|TUTORIAL): lesson throws take the turn but spend no stock
  -- and ledger no consumption.
  if spent.tutorial == true then
    return
  end
  local ball = attempt.ball --[[@as string]]
  if policy.counter ~= nil and policy.specialBall == ball then
    local counter = policy.counter --[[@as string]]
    spent[counter] = spent[counter] --[[@as number]] - 1
    -- The stocked inventory mirror spends beside the counter so the
    -- bag never shows a ball the counter already paid; settlement
    -- still rides the counter receipt, never the mirror.
    local mirrorId = attempt.inventoryId
    local inventories = spent.inventories
    if type(mirrorId) == "string" and type(inventories) == "table" then
      local stock = inventories[mirrorId]
      if type(stock) == "table" and type(stock.quantities) == "table" and type(stock.quantities[ball]) == "number" then
        stock.quantities[ball] = stock.quantities[ball] - 1
      end
    end
    return
  end
  local inventoryId = attempt.inventoryId or "party"
  local inventories = spent.inventories --[[@as table<string, unknown>]]
  local stock = (inventories --[[@as table<string, unknown>]])[inventoryId] --[[@as table<string, unknown>]]
  local quantities = stock.quantities --[[@as table<string, integer>]]
  quantities[ball] = quantities[ball] - 1
  assert(type(spent.ledger) == "table", "throws record their consumption")
  local ledger = spent.ledger --[[@as table<integer, table<string, unknown>>]]
  ledger[#ledger + 1] = {
    inventoryId = inventoryId,
    item = ball,
    delta = -1,
    checkpoint = Capture.CONSUMPTION_CHECKPOINT,
  }
end

---@param value unknown persistent mon data being copied
---@return unknown detached copy of a persistent mon value
local function copyMonValue(value)
  if type(value) ~= "table" then
    return value
  end
  local copy = {}
  for key, item in pairs(value) do
    copy[key] = copyMonValue(item)
  end
  return copy
end

---@param mon table<string, unknown> source wild mon being caught
---@param ball string Ball used for the successful throw
---@param hp integer live battle health at capture time
---@return table<string, unknown> owned caught mon with its actual Ball provenance
local function copyCaughtMon(mon, ball, hp)
  local origin = mon.origin
  if type(origin) ~= "table" or type(origin.ball) ~= "string" then
    error(
      failure("invalid_captured_mon", "a caught mon requires a valid origin record", { code = "invalid_captured_mon" })
    )
  end
  if type(hp) ~= "number" or hp % 1 ~= 0 or hp < 0 then
    error(
      failure("invalid_captured_mon", "a caught mon carries its capture-time health", { code = "invalid_captured_mon" })
    )
  end
  local caught = copyMonValue(mon) --[[@as table<string, unknown>]]
  local caughtOrigin = caught.origin --[[@as table<string, unknown>]]
  caughtOrigin.ball = ball
  -- Battle damage lives on the combatant slot, not the persistent
  -- record, so the caught copy syncs its condition to the health the
  -- target was captured at instead of the full-health source record.
  local caughtCondition = caught.condition --[[@as table<string, unknown>]]
  if type(caughtCondition) ~= "table" then
    error(
      failure("invalid_captured_mon", "a caught mon carries its capture-time health", { code = "invalid_captured_mon" })
    )
  end
  caughtCondition.currentHp = hp
  if ball == "FRIEND_BALL" then
    caught.friendship = 200
  end
  return caught
end

--- Executes a throw through the single owned path: validate, spend the
--- ball at the throw, stage the shake checks, and return the caught mon
--- with ordered throw, shake, and outcome events. Success carries an owned
--- caught record and never claims placement.
---@param attempt CaptureAttempt throw under execution
---@param battle table<string, unknown> battle-owned execution state being thrown in
---@param stream table<string, unknown> labeled native draw stream under execution
---@return table<string, unknown> execution outcome carrying the result and its events
function Capture.execute(attempt, battle, stream)
  assert(type(attempt) == "table", "throws execute an attempt record")
  assert(type(battle) == "table", "throws execute against battle state")
  assert(type(stream) == "table", "shake checks spend labeled draws")
  local context, policy, targetId, combatant = stageThrow(attempt, battle)
  spendThrow(battle, policy, attempt)
  -- Retail tutorial throws always catch (battle_command.c:7185,
  -- BattleSystem_CalculateBallShakes under PAL_PARK|TUTORIAL returns
  -- BALL_SHAKE_MAX): the lesson succeeds without spending its shake
  -- draws, so odds stay untouched like the retail early return.
  local calculation
  if battle.tutorial == true then
    calculation = { success = true, shakes = Capture.MAX_SHAKES, reason = "tutorial", odds = Capture.GUARANTEED_ODDS }
  else
    calculation = Capture.calculate(attempt, context, stream)
  end
  local ball = attempt.ball --[[@as string]]
  local mon = combatant.mon --[[@as table<string, unknown>]]
  local sequence = battle.captureSeq --[[@as integer?]] or 0
  sequence = sequence + 1
  battle.captureSeq = sequence
  local result = {
    id = sequence,
    target = targetId,
    source = mon.origin,
    ball = ball,
    mon = calculation.success and copyCaughtMon(mon, ball, combatant.hp) or mon,
    shakes = calculation.shakes,
    context = context,
    success = calculation.success,
  }
  local events = {} ---@type table<integer, table<string, unknown>>
  events[#events + 1] = { kind = "throw", ball = ball, target = targetId }
  for index = 1, calculation.shakes do
    events[#events + 1] = { kind = "shake", index = index }
  end
  if calculation.success then
    events[#events + 1] = { kind = "caught", shakes = calculation.shakes }
  else
    events[#events + 1] = { kind = "broke_free", shakes = calculation.shakes }
  end
  return { result = result, events = events }
end

return Capture
