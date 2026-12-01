-- Rock Smash item roll: the pure odds, hit, and drawn-index rule behind the
-- item a smashed rock may yield after its wild-encounter check misses.
-- Source basis: the retail ROM's Rock Smash item check. The caller supplies
-- the 0..99 draw source, so the roll owns no random state. Pure domain
-- module: no love dependency.

local RockSmashItem = {}

local ODDS_BONUS_ABILITIES = {
  SUCTION_CUPS = true,
  MAGNET_PULL = true,
  KEEN_EYE = true,
}

local LUCK_ABILITIES = {
  SERENE_GRACE = true,
  SUPER_LUCK = true,
}

local BONUS = 5
local MAX_ODDS = 100
local ITEM_COUNT = 8

-- Upper bounds (exclusive) of the item index ladder over a 0..99 draw.
local INDEX_LADDER = { 25, 45, 55, 65, 75, 85, 95 }

---@param draw integer
---@return integer zero-based item index
local function indexFor(draw)
  for index, bound in ipairs(INDEX_LADDER) do
    if draw < bound then
      return index - 1
    end
  end
  return ITEM_COUNT - 1
end

-- Retail decides whether a rock contains an item before it spawns the
-- discovery emote. Zero odds skip the chance draw entirely.
---@param args { odds: integer, ability: string?, followerUsing: boolean, draw: fun(): integer }
---@return boolean hit
function RockSmashItem.hit(args)
  assert(type(args) == "table" and type(args.draw) == "function", "the item roll needs its draw source")
  local odds = args.odds
  assert(type(odds) == "number" and odds % 1 == 0 and odds >= 0 and odds <= MAX_ODDS, "the item odds are 0..100")
  if odds == 0 then
    return false
  end
  if args.ability ~= nil and ODDS_BONUS_ABILITIES[args.ability] then
    odds = odds + BONUS
  end
  if args.followerUsing then
    odds = odds + BONUS
  end
  if odds > MAX_ODDS then
    odds = MAX_ODDS
  end
  return args.draw() < odds
end

-- The item index is drawn only after the source discovery emote completes.
---@param args { items: string[], ability: string?, draw: fun(): integer }
---@return string item key
function RockSmashItem.item(args)
  assert(type(args) == "table" and type(args.draw) == "function", "the item index needs its draw source")
  assert(type(args.items) == "table" and #args.items == ITEM_COUNT, "the item index needs its 8-item table")
  local index = indexFor(args.draw())
  if args.ability ~= nil and LUCK_ABILITIES[args.ability] and index < ITEM_COUNT - 1 then
    index = index + 1
  end
  return args.items[index + 1]
end

return RockSmashItem
