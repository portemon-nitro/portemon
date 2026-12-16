-- Live owner of the four berry pots: exact retail segment growth over a
-- caller-supplied civil-time sample, mulch-adjusted intervals and
-- drainage, and one-item plant/mulch, watering, and whole-yield harvest
-- transactions against the live Bag and game-stats owners. Growth facts
-- are injected plain records keyed by berry; this owner loads no assets
-- and reads no clock itself. Retail source: src/berry_growth.c in the
-- HGSS decompilation (segment drain, stage advance, ripe factor, lifetime
-- shortcut), with the terminal expiry defined as the cleared pot.
-- Pure domain code: no love dependency.

local BerryPotsSave = require("libs.hgss.src.save.BerryPotsSave")

---@class BerryPots
---@field private _record table<string, unknown> detached persisted bucket
---@field private _bag HgssBagService
---@field private _stats GameStats
---@field private _berryKeys string[] catalog berry keys in native order
---@field private _mulchKeys string[] catalog mulch keys in native order
---@field private _berrySet table<string, boolean>
---@field private _mulchSet table<string, boolean>
---@field private _mulchByKey table<string, string> mulch key to modifier kind
---@field private _gooeyKey string
local BerryPots = {}
BerryPots.__index = BerryPots

local POT_COUNT = 4

-- Catalog native identities: berries are the 64 items from the first
-- berry item onward; mulches are the four consecutive mulch items in
-- Growth, Damp, Stable, Gooey order.
local FIRST_BERRY_NATIVE_ID = 149
local LAST_BERRY_NATIVE_ID = 212
local MULCH_NATIVE_IDS = { 95, 96, 97, 98 }
local MULCH_KINDS = { "growth", "damp", "stable", "gooey" }

---@param index unknown
local function checkIndex(index)
  assert(
    type(index) == "number" and index % 1 == 0 and index >= 0 and index < POT_COUNT,
    "berry pot index must be an integer in 0..3"
  )
end

---@param pot table<string, unknown>
---@return table<string, unknown> detached copy
local function copyPot(pot)
  return {
    berryKey = pot.berryKey,
    stage = pot.stage,
    minutesToNextStage = pot.minutesToNextStage,
    drainMinutes = pot.drainMinutes,
    yield = pot.yield,
    regrowthCount = pot.regrowthCount,
    moisture = pot.moisture,
    health = pot.health,
    mulchKey = pot.mulchKey,
  }
end

---@param pot table<string, unknown>
local function clearPot(pot)
  pot.berryKey = false
  pot.stage = 0
  pot.minutesToNextStage = 0
  pot.drainMinutes = 0
  pot.yield = 0
  pot.regrowthCount = 0
  pot.moisture = 0
  pot.health = 0
  pot.mulchKey = false
end

-- The logical soil bucket a projection reports: dry, damp, or wet.
---@param moisture integer
---@return integer
local function soilBucket(moisture)
  if moisture == 0 then
    return 0
  elseif moisture <= 50 then
    return 1
  end
  return 2
end

-- Validates one injected growth record locally: the three source facts
-- must be positive integers. The caller contract (compiled source data)
-- owns their ranges across all berries; a malformed record is a
-- programming failure, never a skipped pot.
---@param growth unknown
---@param berryKey string
---@return { intervalMinutes: integer, drainPerHour: integer, yieldMultiplier: integer }
local function growthFor(growth, berryKey)
  assert(type(growth) == "table", "berry growth facts must be a keyed record")
  local props = growth[berryKey]
  assert(type(props) == "table", "berry growth facts carry every planted berry")
  local function positive(value, what)
    assert(
      type(value) == "number" and value == value and value ~= math.huge and value % 1 == 0 and value > 0,
      "berry growth " .. what .. " must be a positive integer"
    )
    return value
  end
  return {
    intervalMinutes = positive(props.intervalMinutes, "intervalMinutes"),
    drainPerHour = positive(props.drainPerHour, "drainPerHour"),
    yieldMultiplier = positive(props.yieldMultiplier, "yieldMultiplier"),
  }
end

-- Computes the mulch-adjusted interval, hourly drain, ripe-duration
-- factor, and regrowth limit for one pot from its base growth facts,
-- exactly as the retail segment arithmetic derives them.
---@param pot table<string, unknown>
---@param props { intervalMinutes: integer, drainPerHour: integer, yieldMultiplier: integer }
---@return integer interval, integer drain, integer ripeFactor, integer limit
function BerryPots:_adjusted(pot, props)
  local mulch = pot.mulchKey
  local kind = mulch ~= false and self._mulchByKey[mulch] or nil
  local interval = props.intervalMinutes
  local drain = props.drainPerHour
  if kind == "growth" then
    interval = math.floor(interval * 3 / 4)
    drain = drain + math.floor(drain / 2)
  elseif kind == "damp" then
    interval = interval + math.floor(interval / 2)
    drain = math.floor(drain / 2)
  end
  local ripeFactor = kind == "stable" and 6 or 4
  local limit = kind == "gooey" and 15 or 10
  return interval, drain, ripeFactor, limit
end

-- Days before January 1 of the given year in the proleptic Gregorian
-- calendar from 0001-01-01.
---@param year integer
---@return integer
local function daysBeforeYear(year)
  local prior = year - 1
  return prior * 365 + math.floor(prior / 4) - math.floor(prior / 100) + math.floor(prior / 400)
end

local MONTH_DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

---@param year integer
---@return boolean
local function isLeapYear(year)
  return year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0)
end

-- Converts one validated civil sample to continuous Gregorian seconds
-- from 0001-01-01 00:00:00. The sample fields are authoritative; no
-- host clock, offset, or DST conversion enters here.
---@param nowLocal unknown
---@return integer
local function civilSeconds(nowLocal)
  assert(type(nowLocal) == "table", "berry catch-up requires a civil-time sample")
  local sample = nowLocal --[[@as table<string, unknown>]]
  local function field(name, low, high)
    local value = sample[name]
    assert(
      type(value) == "number" and value % 1 == 0 and value >= low and value <= high,
      "civil-time sample field " .. name .. " is outside its range"
    )
    return value
  end
  local year = field("year", 1, 999999)
  local month = field("month", 1, 12)
  local monthLength = MONTH_DAYS[month]
  if month == 2 and isLeapYear(year) then
    monthLength = 29
  end
  local day = field("day", 1, monthLength)
  local hour = field("hour", 0, 23)
  local minute = field("minute", 0, 59)
  local second = field("second", 0, 59)
  local days = daysBeforeYear(year)
  for past = 1, month - 1 do
    days = days + MONTH_DAYS[past]
    if past == 2 and isLeapYear(year) then
      days = days + 1
    end
  end
  days = days + day - 1
  return ((days * 24 + hour) * 60 + minute) * 60 + second
end

-- Restores the one live pot owner over a persisted bucket, borrowing
-- the authoritative Bag and stats owners. Berry and mulch membership
-- resolves once through the Bag catalog's native identities; a record
-- naming anything outside those memberships fails construction.
---@param record table<string, unknown>
---@param bag HgssBagService
---@param stats GameStats
---@return BerryPots
function BerryPots.new(record, bag, stats)
  assert(type(bag) == "table" and type(bag.catalog) == "function", "berry pots require the live Bag owner")
  assert(type(stats) == "table" and type(stats.prepareChanges) == "function", "berry pots require the live stats owner")
  local normalized = BerryPotsSave.normalize(record)
  local catalog = bag:catalog()
  local berryKeys = {}
  local berrySet = {}
  for nativeId = FIRST_BERRY_NATIVE_ID, LAST_BERRY_NATIVE_ID do
    local key = catalog:itemKeyByNativeId(nativeId)
    berryKeys[#berryKeys + 1] = key
    berrySet[key] = true
  end
  local mulchKeys = {}
  local mulchSet = {}
  local mulchByKey = {}
  for position, nativeId in ipairs(MULCH_NATIVE_IDS) do
    local key = catalog:itemKeyByNativeId(nativeId)
    mulchKeys[#mulchKeys + 1] = key
    mulchSet[key] = true
    mulchByKey[key] = MULCH_KINDS[position]
  end
  local self = setmetatable({
    _record = normalized,
    _bag = bag,
    _stats = stats,
    _berryKeys = berryKeys,
    _mulchKeys = mulchKeys,
    _berrySet = berrySet,
    _mulchSet = mulchSet,
    _mulchByKey = mulchByKey,
    _gooeyKey = mulchKeys[4],
  }, BerryPots)
  local pots = normalized.pots --[[@as table[] ]]
  for index = 1, POT_COUNT do
    local pot = pots[index]
    if pot.berryKey ~= false and berrySet[pot.berryKey] ~= true then
      error("berry pot record names a berry outside the catalog", 0)
    end
    if pot.mulchKey ~= false and mulchSet[pot.mulchKey] ~= true then
      error("berry pot record names a mulch outside the catalog", 0)
    end
    if pot.regrowthCount > 9 and pot.mulchKey ~= self._gooeyKey then
      error("berry pot regrowth beyond the ninth requires Gooey mulch", 0)
    end
  end
  return self
end

---@param index integer zero-based pot index
---@return table<string, unknown> detached pot record
function BerryPots:pot(index)
  checkIndex(index)
  local pots = self._record.pots --[[@as table[] ]]
  return copyPot(pots[index + 1])
end

---@return table<string, unknown> detached persistable bucket
function BerryPots:capture()
  return BerryPotsSave.normalize(self._record)
end

---@return boolean whether the clock reference has been sampled
function BerryPots:_initialized()
  return self._record.lastRtcSeconds ~= false
end

-- Advances every pot by a whole number of minutes, computing all
-- candidates before any of them publishes so a missing growth record
-- fails the whole advance untouched.
---@param pots table[]
---@param elapsed integer whole minutes
---@param growth table<string, unknown>
---@return table[] candidate pots
local function advanceAll(self, pots, elapsed, growth)
  local candidates = {}
  for index = 1, POT_COUNT do
    candidates[index] = copyPot(pots[index])
  end
  for index = 1, POT_COUNT do
    local pot = candidates[index]
    if pot.stage == 0 then
      -- Empty pots are skipped by growth; mulch and moisture persist.
    else
      local props = growthFor(growth, pot.berryKey)
      local interval, drain, ripeFactor, limit = self:_adjusted(pot, props)
      if elapsed >= interval * ((ripeFactor + 3) * limit + 1) then
        clearPot(pot)
      else
        local remaining = elapsed
        while remaining > 0 and pot.stage ~= 0 do
          local step = math.min(remaining, pot.minutesToNextStage)
          if pot.stage ~= 5 then
            local total = pot.drainMinutes + step
            local hours = math.floor(total / 60)
            pot.drainMinutes = total % 60
            if pot.moisture >= hours * drain then
              pot.moisture = pot.moisture - hours * drain
            else
              if pot.moisture > 0 then
                hours = hours - math.ceil(pot.moisture / drain)
              end
              pot.moisture = 0
              pot.health = math.max(0, pot.health - hours)
            end
          end
          remaining = remaining - step
          pot.minutesToNextStage = pot.minutesToNextStage - step
          if pot.minutesToNextStage == 0 then
            if pot.stage == 5 then
              pot.yield = 0
              pot.stage = 2
              pot.health = 5
              pot.regrowthCount = pot.regrowthCount + 1
              if pot.regrowthCount >= limit then
                clearPot(pot)
                break
              end
            elseif pot.stage == 4 then
              pot.yield = math.max(2, pot.health * props.yieldMultiplier)
              pot.stage = 5
            else
              pot.stage = pot.stage + 1
            end
            pot.minutesToNextStage = interval * (pot.stage == 5 and ripeFactor or 1)
          end
        end
      end
    end
  end
  return candidates
end

-- Applies one caller-chosen civil sample: sets an uninitialized
-- reference, rebases on rollback, drops sub-minute remainders, and
-- otherwise advances all four pots by the whole elapsed minutes,
-- publishing candidates and the exact new reference together. Returns
-- one projection per pot whose stage or logical soil changed.
---@param nowLocal table<string, unknown> LocalClock civil sample
---@param growth table<string, unknown> keyed plain growth facts
---@return { index: integer, beforeStage: integer, stage: integer, beforeSoil: integer, soil: integer }[]
function BerryPots:catchUp(nowLocal, growth)
  local now = civilSeconds(nowLocal)
  local reference = self._record.lastRtcSeconds
  if reference == false then
    self._record.lastRtcSeconds = now
    return {}
  end
  assert(type(reference) == "number", "berry pot reference reads as seconds")
  if now < reference then
    self._record.lastRtcSeconds = now
    return {}
  end
  local elapsed = math.floor((now - reference) / 60)
  if elapsed == 0 then
    return {}
  end
  local pots = self._record.pots --[[@as table[] ]]
  local candidates = advanceAll(self, pots, elapsed, growth)
  local projections = {}
  for index = 1, POT_COUNT do
    local before = pots[index]
    local after = candidates[index]
    local beforeSoil = soilBucket(before.moisture)
    local soil = soilBucket(after.moisture)
    if before.stage ~= after.stage or beforeSoil ~= soil then
      projections[#projections + 1] = {
        index = index - 1,
        beforeStage = before.stage,
        stage = after.stage,
        beforeSoil = beforeSoil,
        soil = soil,
      }
    end
  end
  self._record.pots = candidates
  self._record.lastRtcSeconds = now
  return projections
end

---@param action string "plant" or "fertilize"
---@return integer summed live quantity over the membership
function BerryPots:totalStock(action)
  assert(action == "plant" or action == "fertilize", "berry pot stock action must be plant or fertilize")
  local keys = action == "plant" and self._berryKeys or self._mulchKeys
  local total = 0
  for _, key in ipairs(keys) do
    total = total + self._bag:quantity(key)
  end
  return total
end

-- Stages the Bag (and optionally stats) candidates for one item
-- transaction and verifies both are still current before publication;
-- a failed preparation after the caller's own preconditions is a
-- programming error, never a silent refusal.
---@param deltas { op: string, item: string, quantity: integer }[]
---@param expectedRevision integer
---@param statsChanges { observations: { kind: string, species: string?, event: string|integer?, points: integer? }[] }?
---@return BagPreparation bagPreparation, StatsPreparation? statsPreparation
local function prepareTransaction(self, deltas, expectedRevision, statsChanges)
  local bagPreparation, reason = self._bag:prepareInventoryChanges(expectedRevision, deltas)
  assert(bagPreparation ~= nil, "berry pot transaction preparation failed: " .. tostring(reason))
  local statsPreparation = nil
  if statsChanges ~= nil then
    statsPreparation = self._stats:prepareChanges(statsChanges)
  end
  assert(bagPreparation:isCurrent(), "berry pot Bag preparation went stale")
  if statsPreparation ~= nil then
    assert(statsPreparation:isCurrent(), "berry pot stats preparation went stale")
  end
  return bagPreparation, statsPreparation
end

-- Plants one berry or applies one mulch, taking exactly one item. The
-- plant arms the mulch-adjusted interval over preserved mulch and a
-- full moisture/health reset, and records one planted-berry statistic;
-- expected refusals commit nothing. The clock reference never moves.
---@param index integer zero-based pot index
---@param action string "plant" or "fertilize"
---@param itemKey string
---@param expectedBagRevision integer
---@param growth table<string, unknown> keyed plain growth facts
---@return boolean, string? refusal reason on false
function BerryPots:applyItem(index, action, itemKey, expectedBagRevision, growth)
  checkIndex(index)
  assert(action == "plant" or action == "fertilize", "berry pot action must be plant or fertilize")
  assert(type(itemKey) == "string", "berry pot item must be an item key")
  assert(self:_initialized(), "berry pot mutations require an initialized clock reference")
  if expectedBagRevision ~= self._bag:revision() then
    return false, "stale"
  end
  local pots = self._record.pots --[[@as table[] ]]
  local pot = pots[index + 1]
  if action == "plant" then
    if self._berrySet[itemKey] ~= true then
      return false, "invalid_item"
    end
    if pot.stage ~= 0 then
      return false, "invalid_pot"
    end
  else
    if self._mulchSet[itemKey] ~= true then
      return false, "invalid_item"
    end
    if pot.stage ~= 0 or pot.mulchKey ~= false then
      return false, "invalid_pot"
    end
  end
  if self._bag:quantity(itemKey) < 1 then
    return false, "no_stock"
  end
  local candidate = copyPot(pot)
  local statsChanges = nil
  if action == "plant" then
    local props = growthFor(growth, itemKey)
    local interval = self:_adjusted(candidate, props)
    candidate.berryKey = itemKey
    candidate.stage = 1
    candidate.minutesToNextStage = interval
    candidate.drainMinutes = 0
    candidate.yield = 0
    candidate.regrowthCount = 0
    candidate.moisture = 100
    candidate.health = 5
    statsChanges = { observations = { { kind = "berry_planted" } } }
  else
    candidate.mulchKey = itemKey
  end
  local bagPreparation, statsPreparation =
    prepareTransaction(self, { { op = "take", item = itemKey, quantity = 1 } }, expectedBagRevision, statsChanges)
  bagPreparation.publish()
  if statsPreparation ~= nil then
    statsPreparation.publish()
  end
  pots[index + 1] = candidate
  return true
end

-- Restores one pot's moisture to full, including empty and ripe pots,
-- without touching timers, health, drain remainder, yield, inventory,
-- or statistics. The clock reference never moves.
---@param index integer zero-based pot index
---@return boolean
function BerryPots:water(index)
  checkIndex(index)
  assert(self:_initialized(), "berry pot mutations require an initialized clock reference")
  local pots = self._record.pots --[[@as table[] ]]
  pots[index + 1].moisture = 100
  return true
end

-- Answers whether a ripe pot's whole yield currently fits the Bag.
-- Read-only: it locks nothing and publishes nothing.
---@param index integer zero-based pot index
---@return boolean
function BerryPots:canHarvest(index)
  checkIndex(index)
  local pots = self._record.pots --[[@as table[] ]]
  local pot = pots[index + 1]
  return pot.stage == 5 and self._bag:hasSpace(pot.berryKey, pot.yield)
end

-- Harvests one ripe pot: the whole yield joins the Bag, one script
-- score event awards once, and every pot field clears including the
-- mulch. Expected refusals commit nothing.
---@param index integer zero-based pot index
---@param expectedBagRevision integer
---@return { berryKey: string, quantity: integer }?, string? refusal reason on nil
function BerryPots:harvest(index, expectedBagRevision)
  checkIndex(index)
  if expectedBagRevision ~= self._bag:revision() then
    return nil, "stale"
  end
  local pots = self._record.pots --[[@as table[] ]]
  local pot = pots[index + 1]
  if pot.stage ~= 5 then
    return nil, "invalid_pot"
  end
  if not self._bag:hasSpace(pot.berryKey, pot.yield) then
    return nil, "bag_full"
  end
  local berryKey = pot.berryKey --[[@as string]]
  local quantity = pot.yield --[[@as integer]]
  local bagPreparation, reason =
    self._bag:prepareInventoryChanges(expectedBagRevision, { { op = "add", item = berryKey, quantity = quantity } })
  if bagPreparation == nil then
    assert(reason == "bag_full", "berry pot harvest preparation failed: " .. tostring(reason))
    return nil, "bag_full"
  end
  local statsPreparation = self._stats:prepareChanges({
    observations = { { kind = "script_score_event", event = 0 } },
  })
  assert(bagPreparation:isCurrent(), "berry pot Bag preparation went stale")
  assert(statsPreparation:isCurrent(), "berry pot stats preparation went stale")
  bagPreparation.publish()
  statsPreparation.publish()
  clearPot(pot)
  return { berryKey = berryKey, quantity = quantity }
end

return BerryPots
