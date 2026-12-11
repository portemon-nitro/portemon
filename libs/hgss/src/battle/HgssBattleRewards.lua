-- Native battle consequence planning: prize money for defeated trainers,
-- blackout debit for lost battles, and shaped post-battle effects. Plans
-- are detached records; applying them stays with the owning state
-- (player money through the player owner, friendship through the mon
-- owner, trainer-defeat flags and story rewards through the owning
-- scripts, which receive their rewards back instead of seeing them
-- applied twice). Amounts never go negative and prize money respects the
-- player money ceiling. Pure domain module: no live state, no love
-- dependency.
--
-- Trainer prize money follows the native rule: the defeated trainer's
-- final ordered party member decides the prize level, the trainer
-- class contributes its pinned payout rate, and the amount is
-- level * 4 * class rate * money multiplier, doubled once for an
-- ordinary doubles battle. Paired battles sum both trainers without the
-- doubles doubling. Unknown classes, empty parties, and malformed reward
-- metadata fail planning before anything publishes.

local PlayerData = require("libs.hgss.src.save.PlayerData")

---@class HgssBattleRewards
local HgssBattleRewards = {}

-- Native blackout penalty by earned badge count, capped at eight badges:
-- badge counts 0 through 8 scale the debit by 2, 4, 6, 9, 12, 16, 20,
-- 25, 30. The table is indexed by min(badges, 8), so open-ended counts
-- from modded badge sets still cap at the native full-set penalty; the
-- base factor below multiplies the strongest own party level before the
-- penalty applies.
local BLACKOUT_BASE_PER_LEVEL = 4
local BLACKOUT_BADGE_PENALTY = { 2, 4, 6, 9, 12, 16, 20, 25, 30 }

---@param levels unknown
---@return integer
local function checkLevels(levels)
  if type(levels) ~= "table" or #levels == 0 then
    error("battle reward planning requires a non-empty party level array", 0)
  end
  local strongest = 0
  for _, level in ipairs(levels) do
    if type(level) ~= "number" or level % 1 ~= 0 or level < 1 or level > 100 then
      error("battle reward planning needs party levels in 1..100", 0)
    end
    if level > strongest then
      strongest = level --[[@as integer]]
    end
  end
  return strongest
end

---@param levels unknown
---@param index integer
---@return integer final ordered party level deciding the prize
local function checkPrizeLevels(levels, index)
  if type(levels) ~= "table" or #levels == 0 then
    error("prize planning requires trainer " .. index .. " to carry a non-empty party level array", 0)
  end
  for _, level in ipairs(levels) do
    if type(level) ~= "number" or level % 1 ~= 0 or level < 1 or level > 100 then
      error("prize planning needs trainer " .. index .. " party levels in 1..100", 0)
    end
  end
  return levels[#levels] --[[@as integer]]
end

---@param trainer unknown
---@param index integer
---@return table<string, unknown> detached per-trainer prize facts
local function checkTrainerReward(trainer, index)
  if type(trainer) ~= "table" then
    error("prize planning requires trainer " .. index .. " reward facts as a record", 0)
  end
  local entry = trainer --[[@as table<string, unknown>]]
  if type(entry.trainerClass) ~= "number" or entry.trainerClass % 1 ~= 0 or entry.trainerClass < 0 then
    error("prize planning requires trainer " .. index .. " to carry its numeric trainer class", 0)
  end
  if type(entry.classRate) ~= "number" or entry.classRate % 1 ~= 0 or entry.classRate < 0 then
    error("prize planning requires trainer " .. index .. " to carry its class payout rate", 0)
  end
  local level = checkPrizeLevels(entry.partyLevels, index)
  return {
    trainerClass = entry.trainerClass,
    level = level,
    classRate = entry.classRate,
  }
end

-- Plans trainer prize money from detached native trainer facts: one or two
-- trainers carrying their numeric class, ordered party levels, and pinned
-- class rate, plus the represented battle format and the battle-local
-- money multiplier (1, or 2 while a money-up holder has sent out).
-- Trainer-defeat flags and story rewards stay script-owned: anything the
-- caller declares under scriptRewards is echoed back for the owning
-- script to apply, never applied here.
---@param args { trainers: table<integer, table<string, unknown>>, battleFormat: string, moneyMultiplier: integer, scriptRewards: table<string, unknown>?, paydayScattered: integer? }
---@return { kind: string, battleFormat: string, multiplier: integer, trainers: table<integer, table<string, unknown>>, amount: integer, payday: integer, scriptRewards: table<string, unknown> }
function HgssBattleRewards.planMoney(args)
  if type(args) ~= "table" then
    error("prize planning requires an argument record", 0)
  end
  if type(args.trainers) ~= "table" or #args.trainers == 0 or #args.trainers > 2 then
    error("prize planning settles one defeated trainer, or two in a paired battle", 0)
  end
  if args.battleFormat ~= "single" and args.battleFormat ~= "double" then
    error("prize planning settles a represented singles or doubles battle", 0)
  end
  if args.moneyMultiplier ~= 1 and args.moneyMultiplier ~= 2 then
    error("prize planning scales through a money multiplier of 1 or 2", 0)
  end
  -- Scattered pay day coins pay out scaled and capped beside the
  -- trainer shares, following the native pay day accumulation.
  local scattered = args.paydayScattered or 0
  if type(scattered) ~= "number" or scattered % 1 ~= 0 or scattered < 0 then
    error("prize planning counts scattered coins", 0)
  end
  local scriptRewards = args.scriptRewards or {}
  if type(scriptRewards) ~= "table" then
    error("prize planning script rewards must be a record when present", 0)
  end
  if #args.trainers == 2 and args.battleFormat ~= "double" then
    error("prize planning settles paired trainers only on a doubles field", 0)
  end
  local trainers = {} ---@type table<integer, table<string, unknown>>
  local amount = 0
  for index, trainer in ipairs(args.trainers) do
    local facts = checkTrainerReward(trainer, index)
    local level = facts.level --[[@as integer]]
    local classRate = facts.classRate --[[@as integer]]
    local share = level * 4 * classRate * args.moneyMultiplier --[[@as integer]]
    -- An ordinary doubles battle doubles one trainer's prize once; a
    -- paired battle instead sums both trainers without doubling.
    if #args.trainers == 1 and args.battleFormat == "double" then
      share = share * 2
    end
    facts.amount = share
    trainers[#trainers + 1] = facts
    amount = amount + share
  end
  local payday = scattered * args.moneyMultiplier --[[@as integer]]
  if payday > 65535 then
    payday = 65535
  end
  return {
    kind = "money",
    battleFormat = args.battleFormat,
    multiplier = args.moneyMultiplier,
    trainers = trainers,
    amount = math.min(PlayerData.MAX_MONEY, amount + payday),
    payday = payday,
    scriptRewards = scriptRewards,
  }
end

-- Plans the blackout debit for a lost battle: the strongest own party
-- level scaled by earned badges, capped at the money on hand so the
-- debit never takes the pocket below zero.
---@param args { money: integer, partyLevels: integer[], badges: integer? }
---@return { kind: string, level: integer, badges: integer, amount: integer }
function HgssBattleRewards.planLoss(args)
  if type(args) ~= "table" then
    error("blackout planning requires an argument record", 0)
  end
  if type(args.money) ~= "number" or args.money % 1 ~= 0 or args.money < 0 then
    error("blackout planning requires non-negative integer money on hand", 0)
  end
  local badges = args.badges or 0
  if type(badges) ~= "number" or badges % 1 ~= 0 or badges < 0 then
    error("blackout planning requires a non-negative integer badge count", 0)
  end
  local strongest = checkLevels(args.partyLevels)
  local penalty = BLACKOUT_BADGE_PENALTY[math.min(badges, 8) + 1]
  assert(penalty ~= nil, "the badge penalty covers every capped badge count")
  local debit = strongest * BLACKOUT_BASE_PER_LEVEL * penalty
  return {
    kind = "loss",
    level = strongest,
    badges = badges,
    amount = math.min(args.money, debit),
  }
end

-- End-of-battle item generation (battle_command.c
-- BtlCmd_GenerateEndOfBattleItem, run by subscript_0004_BattleWin):
-- the whole party is walked in slot order, fainted included, and every
-- mon holding nothing rolls for its ability. Pickup gates on one draw
-- in ten, then a percent draw walks the level-shifted weight bands;
-- Honey Gather rolls once against a chance climbing five points per
-- ten levels. Eggs, holders, and other abilities draw nothing. The
-- caller supplies the raw draw stream (one unsigned value per call,
-- reduced here exactly as the native command reduces its rolls) and
-- the settlements it returns are applied to the party held items by
-- the owning writeback. Plans are detached records.
local PICKUP_COMMON = {
  "POTION",
  "ANTIDOTE",
  "SUPER_POTION",
  "GREAT_BALL",
  "REPEL",
  "ESCAPE_ROPE",
  "FULL_HEAL",
  "HYPER_POTION",
  "ULTRA_BALL",
  "REVIVE",
  "RARE_CANDY",
  "SUN_STONE",
  "MOON_STONE",
  "HEART_SCALE",
  "FULL_RESTORE",
  "MAX_REVIVE",
  "PP_UP",
  "MAX_ELIXIR",
}
local PICKUP_RARE = {
  "HYPER_POTION",
  "NUGGET",
  "KINGS_ROCK",
  "FULL_RESTORE",
  "ETHER",
  "IRON_BALL",
  "TM56",
  "ELIXIR",
  "TM86",
  "LEFTOVERS",
  "TM26",
}
local PICKUP_WEIGHTS = { 30, 40, 50, 60, 70, 80, 90, 94, 98 }
local HONEY_GATHER_CHANCE = { 5, 10, 15, 20, 25, 30, 35, 40, 45, 50 }

---@param mon unknown
---@param index integer party index in caller order
---@return { slot: integer, level: integer, ability: string?, heldItem: string, isEgg: boolean }
local function checkEndOfBattleMon(mon, index)
  if type(mon) ~= "table" then
    error("end-of-battle planning requires party mon " .. index .. " as a record", 0)
  end
  local slot = mon.slot
  if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 or slot > 5 then
    error("end-of-battle planning requires party mon " .. index .. " to name a slot in 0..5", 0)
  end
  local level = mon.level
  if type(level) ~= "number" or level % 1 ~= 0 or level < 1 or level > 100 then
    error("end-of-battle planning requires party mon " .. index .. " to carry a level in 1..100", 0)
  end
  local ability = mon.ability
  if ability ~= nil and type(ability) ~= "string" then
    error("end-of-battle planning requires party mon " .. index .. " ability as a key", 0)
  end
  local heldItem = mon.heldItem
  if heldItem ~= nil and type(heldItem) ~= "string" then
    error("end-of-battle planning requires party mon " .. index .. " held item as a key", 0)
  end
  if mon.isEgg ~= nil and mon.isEgg ~= true and mon.isEgg ~= false then
    error("end-of-battle planning requires party mon " .. index .. " egg state as a flag", 0)
  end
  return {
    slot = slot,
    level = level,
    ability = ability,
    heldItem = heldItem or "NONE",
    isEgg = mon.isEgg == true,
  }
end

-- Plans the silent held-item settlements of one won battle: pickup and
-- honey-gather rolls over the final party facts, in party order.
---@param args { party: table<integer, table<string, unknown>>, draw: fun(label: string): integer }
---@return { slot: integer, item: string }[] settlements in party order
function HgssBattleRewards.planEndOfBattleItems(args)
  if type(args) ~= "table" then
    error("end-of-battle planning requires an argument record", 0)
  end
  if type(args.party) ~= "table" then
    error("end-of-battle planning requires the final party facts", 0)
  end
  if type(args.draw) ~= "function" then
    error("end-of-battle planning requires its draw source", 0)
  end
  local draw = args.draw
  local settlements = {}
  for index, mon in ipairs(args.party) do
    local facts = checkEndOfBattleMon(mon, index)
    if not facts.isEgg and facts.heldItem == "NONE" then
      if facts.ability == "PICKUP" then
        if draw("pickup_gate") % 10 == 0 then
          local roll = draw("pickup_item") % 100
          local band = math.min(math.floor((facts.level - 1) / 10), 9)
          local item = nil
          for offset, weight in ipairs(PICKUP_WEIGHTS) do
            if weight > roll then
              item = PICKUP_COMMON[band + offset]
              break
            end
          end
          if item == nil then
            -- Rolls 98 and 99 land past the final weight and read the
            -- rare table at band+1 and band respectively.
            item = PICKUP_RARE[band + (99 - roll) + 1]
          end
          assert(item ~= nil, "the pickup bands cover every roll")
          settlements[#settlements + 1] = { slot = facts.slot, item = item }
        end
      elseif facts.ability == "HONEY_GATHER" then
        local bracket = math.min(math.floor((facts.level - 1) / 10), 9)
        if draw("honey_gather") % 100 < HONEY_GATHER_CHANCE[bracket + 1] then
          settlements[#settlements + 1] = { slot = facts.slot, item = "HONEY" }
        end
      end
    end
  end
  return settlements
end

-- Shapes caller-declared post-battle effects (friendship awards the mon
-- owner applies, Pokerus spread state, held-item settlements) without
-- inventing rates: every effect carries its explicit slot and amount, and
-- victory-gated effects are dropped on defeat so a failed battle applies
-- nothing. The plan is detached; application stays with the owners.
---@param args { victory: boolean, friendship: { slot: integer, amount: integer, victoryOnly: boolean? }[]?, pokerusSpread: boolean? }
---@return { victory: boolean, friendship: { slot: integer, amount: integer }[], pokerusSpread: boolean }
function HgssBattleRewards.planPostBattle(args)
  if type(args) ~= "table" then
    error("post-battle planning requires an argument record", 0)
  end
  if type(args.victory) ~= "boolean" then
    error("post-battle planning requires a victory flag", 0)
  end
  local declared = args.friendship or {}
  if type(declared) ~= "table" then
    error("post-battle friendship effects must be an array when present", 0)
  end
  local friendship = {}
  for _, award in ipairs(declared) do
    if type(award) ~= "table" then
      error("post-battle friendship awards must be records", 0)
    end
    if type(award.slot) ~= "number" or award.slot % 1 ~= 0 or award.slot < 0 or award.slot > 5 then
      error("post-battle friendship awards name a party slot in 0..5", 0)
    end
    if type(award.amount) ~= "number" or award.amount % 1 ~= 0 or award.amount < 0 or award.amount > 255 then
      error("post-battle friendship awards carry an amount in 0..255", 0)
    end
    if award.victoryOnly ~= true or args.victory then
      friendship[#friendship + 1] = { slot = award.slot, amount = award.amount }
    end
  end
  local spread = args.pokerusSpread
  if spread == nil then
    spread = false
  end
  if type(spread) ~= "boolean" then
    error("post-battle pokerus spread must be a boolean when present", 0)
  end
  return { victory = args.victory, friendship = friendship, pokerusSpread = spread }
end

return HgssBattleRewards
