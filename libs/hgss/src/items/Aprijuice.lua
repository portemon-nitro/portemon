-- Pure Aprijuice blend, ranking, preset, and feeding arithmetic for the
-- mart-owned mixer. Source: src/apricorn_box.c (flavor deltas, ranking,
-- queue mixing) and src/application/apricorn_box/apricorn_box_overlay.c::
-- ApricornBox_FeedAprijuice in the retail decompilation. Flavor columns
-- follow the source performance order power, skill, speed, jump, stamina;
-- records crossing this module use semantic stat keys. No inventory, time,
-- party, or generator ownership lives here: callers stage the returned
-- values through their own owners.

local Aprijuice = {}

-- Semantic stats in source performance order; an index minus one is the
-- native flavor position.
local FLAVOR_ORDER = { "power", "skill", "speed", "jump", "stamina" }
Aprijuice.FLAVOR_ORDER = FLAVOR_ORDER

-- Source flavor deltas per Apricorn in native order (red, yellow, blue,
-- green, pink, white, black), columns in flavor order.
local FLAVOR_DELTAS = {
  { 4, -2, 0, 0, 0 },
  { 0, 4, -2, 0, 0 },
  { 0, 0, 4, -2, 0 },
  { 0, 0, 0, 4, -2 },
  { -2, 0, 0, 0, 4 },
  { -2, -2, -2, -2, -2 },
  { 2, 2, 2, 2, 2 },
}

local APRICORN_ROW = {
  RED_APRICORN = 1,
  YLW_APRICORN = 2,
  BLU_APRICORN = 3,
  GRN_APRICORN = 4,
  PNK_APRICORN = 5,
  WHT_APRICORN = 6,
  BLK_APRICORN = 7,
}

-- Source preset juices: fan count, mildness, and flavors in native order.
local PRESETS = {
  { fanCount = 0, mildness = 116, flavors = { 22, 10, 0, 0, 0 } },
  { fanCount = 150, mildness = 120, flavors = { 0, 20, 14, 0, 0 } },
  { fanCount = 540, mildness = 125, flavors = { 0, 0, 28, 20, 0 } },
  { fanCount = 200, mildness = 136, flavors = { 0, 0, 0, 24, 14 } },
  { fanCount = 150, mildness = 104, flavors = { 12, 0, 0, 0, 20 } },
}

-- Native ranking codes carried in an entry's stat slot.
Aprijuice.MIXED = 5
Aprijuice.NONE = 6
Aprijuice.OWN_INDEX = 8
Aprijuice.QUEUE_CAPACITY = 5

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

---@param flavors table<string, integer>
---@return integer[] native-order flavor values, detached
local function nativeFlavors(flavors)
  assert(type(flavors) == "table", "juice flavors are a record")
  local values = {}
  for index, stat in ipairs(FLAVOR_ORDER) do
    values[index] = checkedInteger(flavors[stat], 0, 63, "juice flavor " .. stat)
  end
  return values
end

---@param values integer[]
---@return table<string, integer>
local function semanticFlavors(values)
  local flavors = {}
  for index, stat in ipairs(FLAVOR_ORDER) do
    flavors[stat] = values[index]
  end
  return flavors
end

---@param record table<string, unknown>
---@return integer mildness
local function recordMildness(record)
  assert(type(record) == "table", "a juice record is required")
  return checkedInteger(record.mildness, 0, 255, "juice mildness")
end

-- The source preset at a zero-based preset index (0..4), detached, or nil
-- for any index outside the preset table.
---@param index integer
---@return { fanCount: integer, mildness: integer, flavors: table<string, integer> }?
function Aprijuice.preset(index)
  if type(index) ~= "number" or index % 1 ~= 0 or index < 0 or index >= #PRESETS then
    return nil
  end
  local preset = PRESETS[index + 1]
  return {
    fanCount = preset.fanCount,
    mildness = preset.mildness,
    flavors = semanticFlavors(preset.flavors),
  }
end

Aprijuice.PRESET_COUNT = #PRESETS

-- The source flavor total behind stand pricing and record validity:
-- the flavor sum capped at one hundred.
---@param flavors table<string, integer>
---@return integer
function Aprijuice.flavorTotal(flavors)
  local total = 0
  for _, value in ipairs(nativeFlavors(flavors)) do
    total = total + value
  end
  if total > 100 then
    return 100
  end
  return total
end

-- Source flavor strength levels by amount for ranking entry types 0, 1, 2.
---@param entryType integer ranking entry position (0, 1, or 2)
---@param value integer flavor amount
---@return integer
local function flavorLevel(entryType, value)
  if value == 0 then
    return 0
  end
  if entryType == 0 then
    if value > 62 then
      return 6
    elseif value > 50 then
      return 5
    elseif value > 40 then
      return 4
    elseif value > 30 then
      return 3
    elseif value > 20 then
      return 2
    end
    return 1
  elseif entryType == 1 then
    if value > 40 then
      return 4
    elseif value > 30 then
      return 3
    elseif value > 20 then
      return 2
    end
    return 1
  elseif entryType == 2 then
    if value > 20 then
      return 3
    elseif value > 10 then
      return 2
    end
    return 1
  end
  return 0
end

-- Ranks one juice record's flavors strongest first with the native
-- sorting and entry packing, including the mixed entry when four or five
-- flavors crowd within twelve points. Entry stats are semantic stat keys,
-- Aprijuice.MIXED, or Aprijuice.NONE. Returns detached records; the
-- record's flavors and mildness are validated but never mutated.
---@param record { flavors: table<string, integer>, mildness: integer }
---@return { entries: table[], order: string[], ties: integer, count: integer }
function Aprijuice.rank(record)
  local values = nativeFlavors(assert(record.flavors, "a juice record carries flavors"))
  recordMildness(record)
  local pairsList = {}
  local count = 0
  for index = 1, 5 do
    pairsList[index] = { id = index - 1, value = values[index] }
    if values[index] > 0 then
      count = count + 1
    end
  end
  if count > 0 then
    for i = 1, 5 do
      for j = i + 1, 5 do
        local current, other = pairsList[i].value, pairsList[j].value
        if current > other then
          -- already ahead
        elseif current == other and pairsList[i].id < pairsList[j].id then
          -- tied ahead by lower native id
        else
          pairsList[i], pairsList[j] = pairsList[j], pairsList[i]
        end
      end
    end
  end
  local function pack(pair, entryType)
    return {
      stat = FLAVOR_ORDER[pair.id + 1],
      amount = pair.value,
      strength = flavorLevel(entryType, pair.value),
    }
  end
  local function plainStat(stat, amount, strength)
    return { stat = stat, amount = amount, strength = strength }
  end
  local entries = {
    plainStat(Aprijuice.NONE, 0, 0),
    plainStat(Aprijuice.NONE, 0, 0),
    plainStat(Aprijuice.NONE, 0, 0),
  }
  if count == 1 then
    entries[1] = pack(pairsList[1], 0)
  elseif count == 2 then
    entries[1] = pack(pairsList[1], 0)
    entries[2] = pack(pairsList[2], 1)
  elseif count == 3 then
    entries[1] = pack(pairsList[1], 0)
    entries[2] = pack(pairsList[2], 1)
    entries[3] = pack(pairsList[3], 2)
  elseif count == 4 or count == 5 then
    if pairsList[1].value - pairsList[4].value <= 12 then
      local top = pairsList[1].value
      local strength = 1
      if top > 20 then
        strength = 3
      elseif top > 7 then
        strength = 2
      end
      entries[1] = plainStat(Aprijuice.MIXED, top, strength)
      entries[2] = plainStat(Aprijuice.NONE, pairsList[2].value, 0)
      entries[3] = plainStat(Aprijuice.NONE, pairsList[3].value, 0)
    else
      entries[1] = pack(pairsList[1], 0)
      entries[2] = pack(pairsList[2], 1)
      if count == 4 then
        entries[3] = pack(pairsList[5], 2)
      else
        entries[3] = plainStat(Aprijuice.MIXED, pairsList[3].value, 1)
      end
    end
  end
  local minimum = pairsList[5].value
  local ties = 0
  local order = {}
  for index, pair in ipairs(pairsList) do
    order[index] = FLAVOR_ORDER[pair.id + 1]
    if pair.value == minimum then
      ties = ties + 1
    end
  end
  return { entries = entries, order = order, ties = ties, count = count }
end

-- Blends queued Apricorns into a juice state in queue order with the
-- native signed deltas, per-flavor clamping, the stronger-flavors-first
-- mildness reduction, and the hundred-total shave (white Apricorns
-- exempt). Returns the blended flavors, the adjusted mildness, and the
-- three servings one blend yields. The input state is not mutated.
---@param state { queue: string[], flavors: table<string, integer>, mildness: integer }
---@return { flavors: table<string, integer>, mildness: integer, servings: integer }
function Aprijuice.mix(state)
  assert(type(state) == "table", "mixing requires a juice state")
  assert(type(state.queue) == "table", "mixing requires the queued Apricorns")
  local values = nativeFlavors(state.flavors)
  local mildness = recordMildness(state)
  for _, key in ipairs(state.queue) do
    local rowIndex = APRICORN_ROW[key]
    assert(rowIndex ~= nil, "queued Apricorn keys name a known Apricorn")
    local row = FLAVOR_DELTAS[rowIndex]
    local action = rowIndex - 1
    -- Rank the two strongest current flavors before this Apricorn lands;
    -- a positive delta outside both of them lowers mildness afterward.
    local order = { 0, 1, 2, 3, 4 }
    for i = 1, 2 do
      for j = i + 1, 5 do
        local left, right = order[i] + 1, order[j] + 1
        if values[left] > values[right] or (values[left] == values[right] and order[i] < order[j]) then
          -- already ahead
        else
          order[i], order[j] = order[j], order[i]
        end
      end
    end
    local reduce = false
    local total = 0
    local maxValue, maxIndex = 0, 1
    for index = 1, 5 do
      local change = row[index]
      local old = values[index]
      local value = old + change
      if
        change > 0
        and values[order[1] + 1] ~= 0
        and order[1] + 1 ~= index
        and values[order[2] + 1] ~= 0
        and order[2] + 1 ~= index
      then
        reduce = true
      end
      if value >= 63 then
        value = 63
      elseif value < 0 then
        value = 0
      end
      if (action == 6 or value <= old) and value > maxValue then
        maxValue = value
        maxIndex = index
      end
      values[index] = value
      total = total + value
    end
    if reduce then
      mildness = mildness >= 10 and mildness - 10 or 0
    end
    -- The source total is a u8 accumulator, so sums past 255 wrap
    -- before the hundred-total comparison.
    total = total % 256
    if action ~= 5 and total > 100 then
      values[maxIndex] = values[maxIndex] - (total - 100)
    end
  end
  return { flavors = semanticFlavors(values), mildness = mildness, servings = 3 }
end

-- Rounds a value to single precision the way the source float penalty
-- expression evaluates: each operation rounds to a 24-bit mantissa.
---@param value number
---@return number
local function singlePrecision(value)
  if value == 0 then
    return 0
  end
  local mantissa, exponent = math.frexp(value)
  local scaled = mantissa * 16777216 -- 2^24
  local rounded = math.floor(scaled)
  local fraction = scaled - rounded
  if fraction > 0.5 or (fraction == 0.5 and rounded % 2 == 1) then
    rounded = rounded + 1
  end
  return math.ldexp(rounded, exponent - 24)
end

-- The signed party modifiers one feeding of a juice record grants: the
-- top flavor earns one-and-a-half times its amount plus ten, the second
-- earns one-and-a-half times its amount, and the weakest flavor takes the
-- mildness-bracket penalty. Amounts truncate like the native casts and
-- every modifier clamps to -127..127. Returns a detached semantic row.
---@param record { flavors: table<string, integer>, mildness: integer }
---@return { power: integer, stamina: integer, skill: integer, jump: integer, speed: integer }
function Aprijuice.modifiers(record)
  local mildness = recordMildness(record)
  local ranking = Aprijuice.rank(record)
  local order = ranking.order
  local function entryStat(entryIndex, orderIndex)
    local stat = ranking.entries[entryIndex].stat
    if type(stat) == "number" then
      return order[orderIndex]
    end
    return stat
  end
  local statA = entryStat(1, 1)
  local statB = entryStat(2, 2)
  local amountA = ranking.entries[1].amount
  local amountB = ranking.entries[2].amount
  local mods = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 }
  mods[statA] = math.floor(amountA * 3 / 2)
  if amountA ~= 0 then
    mods[statA] = mods[statA] + 10
  end
  mods[statB] = math.floor(amountB * 3 / 2)
  local total = amountA + amountB
  -- Source penalty truncates a single-precision product to u8; exact
  -- rational arithmetic differs by one in the mildness bracket where
  -- the float factor sits just below its decimal value.
  local penalty
  if mildness == 255 then
    penalty = math.floor(singlePrecision(singlePrecision(0.1) * total))
  elseif mildness >= 200 then
    penalty = math.floor(singlePrecision(singlePrecision(0.2) * total))
  else
    local factor = singlePrecision(1 - singlePrecision(singlePrecision(0.1) * math.floor(mildness / 25)))
    penalty = math.floor(singlePrecision(total * factor))
  end
  local weakest = order[5]
  mods[weakest] = mods[weakest] - penalty
  for _, stat in ipairs(FLAVOR_ORDER) do
    if mods[stat] < -127 then
      mods[stat] = -127
    elseif mods[stat] > 127 then
      mods[stat] = 127
    end
  end
  return mods
end

return Aprijuice
