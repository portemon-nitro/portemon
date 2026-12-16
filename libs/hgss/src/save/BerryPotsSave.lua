-- Persisted berry pot bucket: four detached pot records plus the RTC
-- reference, validated strictly at its schema version. The bucket owns
-- only record shape; whether a named berry or mulch key belongs to the
-- catalog memberships is the live domain owner's check at construction.
-- Pure data module: no clock sampling, no asset or catalog dependency.
-- Retail source: the four-pot save-misc records and separate RTC of the
-- HGSS decompilation (include/save_misc_data.h, src/save_misc.c).

local Errors = require("libs.errors.src.Errors")
local GameSaveErrors = require("libs.hgss.src.save.GameSaveErrors")

---@class BerryPotsSave
local BerryPotsSave = {}

BerryPotsSave.SCHEMA = "hgss-berry-pots-v1"
BerryPotsSave.STATE_VERSION = 1

local POT_COUNT = 4
local MAX_TIMER = 8640
local MAX_REGROWTH = 14
local MAX_UNMULCHED_REGROWTH = 9

local TOP_FIELDS = {
  schema = true,
  stateVersion = true,
  lastRtcSeconds = true,
  pots = true,
}

local POT_FIELDS = {
  berryKey = true,
  stage = true,
  minutesToNextStage = true,
  drainMinutes = true,
  yield = true,
  regrowthCount = true,
  moisture = true,
  health = true,
  mulchKey = true,
}

---@param message string
---@param context table<string, unknown>?
local function fail(message, context)
  Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, message, context or {})
end

---@param value unknown
---@param low integer
---@param high integer
---@return boolean
local function integerIn(value, low, high)
  return type(value) == "number"
    and value == value
    and value ~= math.huge
    and value ~= -math.huge
    and value % 1 == 0
    and value >= low
    and value <= high
end

---@return table<string, unknown> one fresh cleared pot record
local function clearedPot()
  return {
    berryKey = false,
    stage = 0,
    minutesToNextStage = 0,
    drainMinutes = 0,
    yield = 0,
    regrowthCount = 0,
    moisture = 0,
    health = 0,
    mulchKey = false,
  }
end

---@param value unknown
---@return boolean whether the value is a detached cleared record
local function isClearedPot(value)
  if type(value) ~= "table" then
    return false
  end
  return value.berryKey == false
    and value.stage == 0
    and value.minutesToNextStage == 0
    and value.drainMinutes == 0
    and value.yield == 0
    and value.regrowthCount == 0
    and value.moisture == 0
    and value.health == 0
    and value.mulchKey == false
end

---@param key unknown
---@param what string
local function checkItemKey(key, what)
  if key ~= false and (type(key) ~= "string" or key == "") then
    fail("berry pot " .. what .. " must be an item key or false", { field = what })
  end
end

-- Validates one pot record and returns a detached canonical copy. An
-- empty pot may carry a mulch and moisture but no berry-side state; a
-- planted pot has regrowth zero and a ripe pot carries the yield range.
-- The regrowth ceiling here is the shape bound (the Gooey limit needs
-- catalog membership, which only the live owner resolves); an unmulched
-- pot can never pass the tenth regrowth, so its ceiling is exact here.
---@param pot unknown
---@param index integer
---@return table<string, unknown>
local function validatePot(pot, index)
  if type(pot) ~= "table" then
    fail("berry pot record must be a table", { pot = index })
  end
  assert(type(pot) == "table", "pot validation reads the record")
  local record = pot --[[@as table<string, unknown>]]
  for key in pairs(record) do
    if POT_FIELDS[key] ~= true then
      fail("berry pot record carries an unknown field", { pot = index, field = key })
    end
  end
  for key in pairs(POT_FIELDS) do
    if record[key] == nil then
      fail("berry pot record is missing a field", { pot = index, field = key })
    end
  end
  checkItemKey(record.berryKey, "berryKey")
  checkItemKey(record.mulchKey, "mulchKey")
  if not integerIn(record.stage, 0, 5) then
    fail("berry pot stage must be an integer in 0..5", { pot = index })
  end
  if not integerIn(record.drainMinutes, 0, 59) then
    fail("berry pot drain remainder must be an integer in 0..59", { pot = index })
  end
  if not integerIn(record.moisture, 0, 100) then
    fail("berry pot moisture must be an integer in 0..100", { pot = index })
  end
  if not integerIn(record.health, 0, 5) then
    fail("berry pot health must be an integer in 0..5", { pot = index })
  end
  local stage = record.stage --[[@as integer]]
  if stage == 0 then
    if record.berryKey ~= false then
      fail("an empty berry pot carries no berry", { pot = index })
    end
    if
      record.minutesToNextStage ~= 0
      or record.drainMinutes ~= 0
      or record.yield ~= 0
      or record.regrowthCount ~= 0
      or record.health ~= 0
    then
      fail("an empty berry pot carries no growth state", { pot = index })
    end
  else
    if record.berryKey == false then
      fail("a planted berry pot carries its berry", { pot = index })
    end
    if not integerIn(record.minutesToNextStage, 1, MAX_TIMER) then
      fail("berry pot stage timer must be an integer in 1.." .. MAX_TIMER, { pot = index })
    end
    if stage == 5 then
      if not integerIn(record.yield, 2, 15) then
        fail("a ripe berry pot yield must be an integer in 2..15", { pot = index })
      end
    elseif record.yield ~= 0 then
      fail("only a ripe berry pot carries a yield", { pot = index })
    end
    if stage == 1 and record.regrowthCount ~= 0 then
      fail("a freshly planted berry pot carries no regrowths", { pot = index })
    end
  end
  local regrowthLimit = record.mulchKey == false and MAX_UNMULCHED_REGROWTH or MAX_REGROWTH
  if not integerIn(record.regrowthCount, 0, regrowthLimit) then
    fail("berry pot regrowth count is outside its range", { pot = index })
  end
  return {
    berryKey = record.berryKey,
    stage = record.stage,
    minutesToNextStage = record.minutesToNextStage,
    drainMinutes = record.drainMinutes,
    yield = record.yield,
    regrowthCount = record.regrowthCount,
    moisture = record.moisture,
    health = record.health,
    mulchKey = record.mulchKey,
  }
end

---@return table<string, unknown> the untouched four-pot bucket with no clock reference
function BerryPotsSave.initial()
  local pots = {}
  for index = 1, POT_COUNT do
    pots[index] = clearedPot()
  end
  return {
    schema = BerryPotsSave.SCHEMA,
    stateVersion = BerryPotsSave.STATE_VERSION,
    lastRtcSeconds = false,
    pots = pots,
  }
end

-- Validates one persisted bucket strictly and returns a detached
-- canonical copy. Malformed present state is rejected, never repaired;
-- only recognized historical migration (the GameSave envelope step)
-- installs the initial bucket.
---@param record unknown
---@return table<string, unknown>
function BerryPotsSave.normalize(record)
  if type(record) ~= "table" then
    fail("berry pot bucket must be a table", {})
  end
  assert(type(record) == "table", "bucket validation reads the record")
  local bucket = record --[[@as table<string, unknown>]]
  for key in pairs(bucket) do
    if TOP_FIELDS[key] ~= true then
      fail("berry pot bucket carries an unknown field", { field = key })
    end
  end
  for key in pairs(TOP_FIELDS) do
    if bucket[key] == nil then
      fail("berry pot bucket is missing a field", { field = key })
    end
  end
  if bucket.schema ~= BerryPotsSave.SCHEMA then
    fail("berry pot bucket schema is invalid", { schema = bucket.schema })
  end
  if bucket.stateVersion ~= BerryPotsSave.STATE_VERSION then
    fail("berry pot bucket state version is invalid", { stateVersion = bucket.stateVersion })
  end
  local pots = bucket.pots
  if type(pots) ~= "table" then
    fail("berry pot records must be an array", {})
  end
  assert(type(pots) == "table", "bucket validation reads the pot array")
  local count = 0
  for key in pairs(pots) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > POT_COUNT then
      fail("berry pot records must be a dense array of four", {})
    end
    count = count + 1
  end
  if count ~= POT_COUNT then
    fail("berry pot records must be a dense array of four", {})
  end
  local canonicalPots = {}
  for index = 1, POT_COUNT do
    canonicalPots[index] = validatePot(pots[index], index)
  end
  local reference = bucket.lastRtcSeconds
  if reference == false then
    for index = 1, POT_COUNT do
      if not isClearedPot(canonicalPots[index]) then
        fail("an uninitialized clock reference admits only untouched pots", { pot = index })
      end
    end
  elseif not integerIn(reference, 0, 9007199254740991) then
    fail("berry pot clock reference must be false or a non-negative integer", {})
  end
  return {
    schema = BerryPotsSave.SCHEMA,
    stateVersion = BerryPotsSave.STATE_VERSION,
    lastRtcSeconds = reference,
    pots = canonicalPots,
  }
end

return BerryPotsSave
