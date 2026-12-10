-- Central friendship arithmetic: the retail MonApplyFriendshipMod band table
-- (tmp/pokeheartgold src/pokemon.c sFriendshipModTable) with its event
-- companions (src/pokemon_mood.c). Pure domain module: no catalog, no
-- love, no save access. Callers resolve the held-item friendship boost
-- through their own catalog and skip nothing the facts already describe,
-- except eggs, which never move. The walking coin flip draws through the
-- caller's generator exactly like the source LCRandom check.

---@class Friendship
local Friendship = {}

Friendship.MAX = 255
Friendship.MOOD_MAX = 127
Friendship.MOOD_MIN = -127
Friendship.TIER_MID_MIN = 100
Friendship.TIER_HI_MIN = 200

-- The only semantic held item behind HOLD_EFFECT_FRIENDSHIP_UP
-- (tmp/pokeheartgold files/itemtool/itemdata/item_data.csv: only
-- ITEM_SOOTHE_BELL carries the effect). Generated catalogs spell the same
-- fact as friendshipBoost; call sites without catalog access name this
-- identity instead so both spellings stay visibly one fact.
Friendship.SOOTHE_BELL = "SOOTHE_BELL"

-- Retail FRIENDSHIP_EVENT_* identities in source order.
Friendship.EVENT = {
  GROW_LEVEL = 0,
  VITAMIN = 1,
  BATTLE_ITEM = 2,
  LEAGUE_BATTLE = 3,
  LEARN_TMHM = 4,
  WALKING = 5,
  FAINT_SMALL = 6,
  HEAL_FIELD_PSN = 7,
  FAINT_LARGE = 8,
  CONTEST_WIN = 9,
}

-- Retail sFriendshipModTable rows in event order, low/mid/high tiers.
Friendship.BANDS = {
  [0] = { 5, 3, 2 },
  [1] = { 5, 3, 2 },
  [2] = { 1, 1, 0 },
  [3] = { 3, 2, 1 },
  [4] = { 1, 1, 0 },
  [5] = { 1, 1, 1 },
  [6] = { -1, -1, -1 },
  [7] = { -5, -5, -10 },
  [8] = { -5, -5, -10 },
  [9] = { 3, 2, 1 },
}

-- Mood companions the source applies beside each event
-- (ApplyMonMoodModifier call sites): level-up, league, and TM/HM rises,
-- the survived-poison drop, and the two faint drops. Item moods ride the
-- generated item data instead and never appear here.
Friendship.MOOD_BY_EVENT = {
  [0] = 40,
  [3] = 50,
  [4] = 40,
  [7] = -50,
  [6] = -80,
  [8] = -100,
}

---@param eventId integer retail friendship event identity
---@return table<integer, integer> the source band row for the event
local function bandRow(eventId)
  local row = Friendship.BANDS[eventId]
  if type(row) ~= "table" then
    error("friendship event must name a retail event identity", 0)
  end
  return row --[[@as table<integer, integer>]]
end

---@param friendship integer current friendship in 0..255
---@return integer tier index into the band row
local function tierIndex(friendship)
  assert(
    type(friendship) == "number" and friendship % 1 == 0 and friendship >= 0 and friendship <= Friendship.MAX,
    "friendship bands read a byte"
  )
  if friendship >= Friendship.TIER_HI_MIN then
    return 3
  end
  if friendship >= Friendship.TIER_MID_MIN then
    return 2
  end
  return 1
end

-- Names the retail band delta for one event at one friendship value.
---@param eventId integer retail friendship event identity
---@param friendship integer current friendship in 0..255
---@return integer
function Friendship.bandFor(eventId, friendship)
  return bandRow(eventId)[tierIndex(friendship)]
end

--- Selects the retail faint event for a knockout: the large penalty
--- applies only when the highest opposing level exceeds the fainted mon
--- by thirty levels or more (AdjustFriendshipOnBattleFaint reads the
--- higher foe in doubles).
---@param playerLevel integer fainted mon level in 1..100
---@param foeLevel integer highest opposing level in 1..100
---@return integer FAINT_SMALL or FAINT_LARGE retail event identity
function Friendship.faintEvent(playerLevel, foeLevel)
  assert(
    type(playerLevel) == "number" and playerLevel % 1 == 0 and playerLevel >= 1 and playerLevel <= 100,
    "faint penalties read a level in 1..100"
  )
  assert(
    type(foeLevel) == "number" and foeLevel % 1 == 0 and foeLevel >= 1 and foeLevel <= 100,
    "faint penalties read a foe level in 1..100"
  )
  if foeLevel > playerLevel and foeLevel - playerLevel >= 30 then
    return Friendship.EVENT.FAINT_LARGE
  end
  return Friendship.EVENT.FAINT_SMALL
end

-- Selects the tier band from an item's own low/mid/high parameters
-- (DoItemFriendshipMod reads the current friendship the same way): the
-- low band below one hundred, the mid band below two hundred, the high
-- band at or above it.
---@param bands { lo: integer, med: integer, hi: integer } item friendship parameters
---@param friendship integer current friendship in 0..255
---@return integer
function Friendship.tierBand(bands, friendship)
  assert(type(bands) == "table", "item bands form a low/mid/high record")
  local lo, med, hi = bands.lo, bands.med, bands.hi
  assert(
    type(lo) == "number"
      and lo % 1 == 0
      and type(med) == "number"
      and med % 1 == 0
      and type(hi) == "number"
      and hi % 1 == 0,
    "item bands carry integer deltas"
  )
  local tier = tierIndex(friendship)
  if tier == 1 then
    return lo
  end
  if tier == 2 then
    return med
  end
  return hi
end

---@class FriendshipFacts
---@field friendship integer current friendship in 0..255
---@field ball string|nil semantic ball key; only the luxury ball changes the delta
---@field eggLocation integer|nil native map section the mon's egg record names
---@field heldBoost boolean|nil true while the held item boosts friendship gains
---@field isEgg boolean|nil true for unhatched eggs, which never move on the event path

---@param facts FriendshipFacts
---@param location integer|nil native map section the event resolves against
---@param mod integer signed band delta under application
---@return integer the clamped result
local function applyPositiveBonuses(facts, location, mod)
  if facts.ball == "LUXURY_BALL" then
    mod = mod + 1
  end
  if location ~= nil and facts.eggLocation == location then
    mod = mod + 1
  end
  if facts.heldBoost == true then
    mod = math.floor(mod * 150 / 100)
  end
  return mod
end

---@param facts FriendshipFacts resolved mon facts under application
---@param mod integer signed band delta under application
---@param location integer|nil native map section the event resolves against
---@return integer the clamped result
local function applyClamped(facts, mod, location)
  local friendship = assert(facts.friendship, "friendship facts carry the current value")
  assert(
    type(friendship) == "number" and friendship % 1 == 0 and friendship >= 0 and friendship <= Friendship.MAX,
    "friendship facts carry a byte"
  )
  if mod > 0 then
    mod = applyPositiveBonuses(facts, location, mod)
  end
  friendship = friendship + mod
  if friendship > Friendship.MAX then
    friendship = Friendship.MAX
  end
  if friendship < 0 then
    friendship = 0
  end
  return friendship
end

-- Applies one retail event band (MonApplyFriendshipMod in
-- tmp/pokeheartgold src/pokemon.c): unhatched eggs never move, then the
-- tier delta for the current value with the luxury, same-section, and
-- held-item bonuses before clamping.
---@param facts FriendshipFacts resolved mon facts under application
---@param eventId integer retail friendship event identity
---@param location integer|nil native map section the event resolves against
---@return integer the clamped result
function Friendship.applyEvent(facts, eventId, location)
  assert(type(facts) == "table", "event application reads resolved mon facts")
  local friendship = assert(facts.friendship, "friendship facts carry the current value")
  if facts.isEgg == true then
    return friendship
  end
  return applyClamped(facts, Friendship.bandFor(eventId, friendship), location)
end

-- Applies one item band delta with the source item-write order
-- (DoItemFriendshipMod in tmp/pokeheartgold src/use_item_on_mon.c): a
-- full mon takes no positive delta, an empty mon takes no negative delta,
-- and positive deltas take the shared bonuses before clamping. Unlike the
-- event path, the source item write never checks for eggs, so neither
-- does this owner.
---@param facts FriendshipFacts resolved mon facts under application
---@param mod integer signed item band delta under application
---@param location integer|nil native map section the use resolves against
---@return integer the clamped result
function Friendship.applyItem(facts, mod, location)
  assert(type(facts) == "table", "item application reads resolved mon facts")
  assert(type(mod) == "number" and mod % 1 == 0, "item application reads an integer delta")
  local friendship = assert(facts.friendship, "friendship facts carry the current value")
  if friendship == Friendship.MAX and mod > 0 then
    return friendship
  end
  if friendship == 0 and mod < 0 then
    return friendship
  end
  return applyClamped(facts, mod, location)
end

-- Answers whether the source walking coin flip skips this tick: retail
-- returns early when the generator's low bit is set, so an even draw
-- applies.
---@param rng Gen4Lcrng generator exposing the battle-tested u16 draw
---@return boolean true when the walking tick is skipped
function Friendship.walkingSkipped(rng)
  assert(type(rng) == "table" and type(rng.nextU16) == "function", "walking draws through the shared generator")
  return rng:nextU16() % 2 == 1
end

-- Applies one mood companion with signed-byte clamping.
---@param mood integer current mood in -127..127
---@param delta integer signed mood delta under application
---@return integer the clamped result
function Friendship.applyMood(mood, delta)
  assert(type(mood) == "number" and mood % 1 == 0, "mood application reads an integer mood")
  assert(type(delta) == "number" and delta % 1 == 0, "mood application reads an integer delta")
  local adjusted = mood + delta
  if adjusted > Friendship.MOOD_MAX then
    adjusted = Friendship.MOOD_MAX
  end
  if adjusted < Friendship.MOOD_MIN then
    adjusted = Friendship.MOOD_MIN
  end
  return adjusted
end

return Friendship
