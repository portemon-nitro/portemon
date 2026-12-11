-- The one daily Pokéathlon performance calculation over a mon, a calendar
-- day, signed Aprijuice modifiers, and one form's base/min/max bounds.
-- Source: src/pokemon.c::CalcBoxMonPokeathlonPerformance and
-- CalcBoxmonPokeathlonStars in the retail decompilation, whose stat order
-- is power, skill, speed, jump, stamina for both the nature table rows and
-- the personality digit positions. Pure value logic: no clock, rendering,
-- assets, or generator draws; the caller supplies the day and modifiers.

local Personality = require("libs.mons.src.gen4.Personality")

local PokeathlonPerformance = {}

-- Stat keys in source performance order; the array index minus one is the
-- personality digit position and the nature-table column.
local STAT_ORDER = { "power", "skill", "speed", "jump", "stamina" }
PokeathlonPerformance.STAT_ORDER = STAT_ORDER

-- Source nature modifiers in performance order (power, skill, speed, jump,
-- stamina), one row per nature 0..24.
local NATURE_MODIFIERS = {
  { 10, 0, 0, 0, -10 },
  { 35, -35, 0, 0, 0 },
  { 35, 0, 0, 0, -35 },
  { 35, 0, 0, -35, 0 },
  { 35, 0, -35, 0, 0 },
  { -35, 35, 0, 0, 0 },
  { 0, 10, 0, -10, 0 },
  { 0, 35, 0, 0, -35 },
  { 0, 35, 0, -35, 0 },
  { 0, 35, -35, 0, 0 },
  { -35, 0, 0, 0, 35 },
  { 0, -35, 0, 0, 35 },
  { 0, 0, -10, 0, 10 },
  { 0, 0, 0, -35, 35 },
  { 0, 0, -35, 0, 35 },
  { -35, 0, 0, 35, 0 },
  { 0, -35, 0, 35, 0 },
  { 0, 0, 0, 35, -35 },
  { -10, 0, 0, 10, 0 },
  { 0, 0, -35, 35, 0 },
  { -35, 0, 35, 0, 0 },
  { 0, -35, 35, 0, 0 },
  { 0, 0, 35, 0, -35 },
  { 0, 0, 35, -35, 0 },
  { 0, -10, 10, 0, 0 },
}

---@param score integer the signed daily score after every adjustment
---@return integer star adjustment in -4..4
local function starAdjustment(score)
  if score <= -120 then
    return -4
  elseif score <= -80 then
    return -3
  elseif score <= -40 then
    return -2
  elseif score <= -15 then
    return -1
  elseif score <= 14 then
    return 0
  elseif score <= 39 then
    return 1
  elseif score <= 79 then
    return 2
  elseif score <= 119 then
    return 3
  else
    return 4
  end
end

---@param value unknown
---@param minimum integer
---@param maximum integer
---@param what string
---@return integer
local function checkedInteger(value, minimum, maximum, what)
  assert(
    type(value) == "number" and value % 1 == 0 and value >= minimum and value <= maximum,
    what .. " must be an integer in " .. minimum .. ".." .. maximum
  )
  return value --[[@as integer]]
end

-- Computes every stat for one day. Modifiers are one complete signed
-- custody row: every stat carries its integer modifier, and a missing or
-- partial row is refused rather than read as zero. Form bounds use the
-- canonical { base, min, max } shape. Returns a fresh record keyed by stat
-- name: { base, min, max, stars, modifier }.
---@param mon table<string, unknown> a mon record carrying its personality
---@param dayOfMonth integer calendar day of month, 1..31
---@param modifiers { power: integer, stamina: integer, skill: integer, jump: integer, speed: integer } signed Aprijuice modifiers
---@param formPerformance table<string, { base: integer, min: integer, max: integer }> the form's performance bounds by stat
---@return table<string, { base: integer, min: integer, max: integer, stars: integer, modifier: integer }>
function PokeathlonPerformance.calculate(mon, dayOfMonth, modifiers, formPerformance)
  assert(type(mon) == "table", "the performance calculation requires a mon record")
  local personality = checkedInteger(mon.personality, 0, 4294967295, "the mon personality")
  local day = checkedInteger(dayOfMonth, 1, 31, "the day of month")
  assert(type(formPerformance) == "table", "the performance calculation requires form bounds")
  assert(type(modifiers) == "table", "the performance calculation requires a complete modifier row")
  local nature = Personality.nature(personality)
  local natureRow = assert(NATURE_MODIFIERS[nature + 1], "nature modifiers cover every nature")
  local result = {}
  for index, stat in ipairs(STAT_ORDER) do
    local position = index - 1
    local bounds = formPerformance[stat]
    assert(type(bounds) == "table", "form performance covers stat " .. stat)
    local base = checkedInteger(bounds.base, 0, 99, "performance base for " .. stat)
    local minimum = checkedInteger(bounds.min, 0, 99, "performance minimum for " .. stat)
    local maximum = checkedInteger(bounds.max, 0, 99, "performance maximum for " .. stat)
    local modifier = checkedInteger(modifiers[stat], -128, 127, "performance modifier for " .. stat)
    local digit = math.floor(personality / (10 ^ position)) % 10
    local residue = (digit + (day + (7 - position)) * (day + (position + 3))) % 10
    local score = natureRow[index] + 2 * residue - 9 + modifier
    local stars = base + starAdjustment(score)
    if stars < minimum then
      stars = minimum
    elseif stars > maximum then
      stars = maximum
    end
    result[stat] = { base = base, min = minimum, max = maximum, stars = stars, modifier = modifier }
  end
  return result
end

return PokeathlonPerformance
