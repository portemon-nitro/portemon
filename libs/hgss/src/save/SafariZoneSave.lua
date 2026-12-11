-- Owns the persisted solo Safari saved bucket: the two local area sets with
-- their placed objects, the per-type area ages, the active-set selector, the
-- object unlock level and snapshot, and the day-deferral counter carried
-- while a visit runs. The personal set seeds from the source default layout
-- the trainer seed selects (the new-game path draws one random value for
-- both the trainer identity and the default set); the second set opens on
-- the native identity layout. Pure domain module: no love dependency.

local Errors = require("libs.errors.src.Errors")
local GameSaveErrors = require("libs.hgss.src.save.GameSaveErrors")

local SafariZoneSave = {}

SafariZoneSave.SCHEMA = "g4-safari-zone-v1"

local AREA_COUNT = 12
local AREAS_PER_SET = 6
local SET_COUNT = 2
local MAX_OBJECTS_PER_AREA = 30
local MAX_OBJECT_ID = 23
local MAX_AGE = 255
local MAX_UNLOCK_LEVEL = 4
local MAX_UNLOCK_TIME = 65535
local MAX_DEFERRED_DAYS = 255

-- Source default layouts in native area numbering, in source order.
local DEFAULT_SETS = {
  [0] = { 0, 7, 1, 5, 3, 6 },
  [1] = { 1, 8, 5, 6, 3, 7 },
  [2] = { 5, 9, 6, 7, 3, 8 },
  [3] = { 6, 10, 7, 8, 3, 9 },
  [4] = { 7, 2, 8, 9, 3, 10 },
  [5] = { 8, 0, 9, 10, 3, 2 },
  [6] = { 9, 1, 10, 2, 3, 0 },
  [7] = { 10, 5, 2, 0, 3, 1 },
  [8] = { 2, 6, 0, 1, 3, 5 },
  [9] = { 0, 2, 5, 7, 3, 9 },
}

---@param message string
local function invalid(message)
  Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, message, { bucket = "safari" })
end

---@param value unknown
---@param low integer
---@param high integer
---@return boolean
local function integerIn(value, low, high)
  return type(value) == "number" and value % 1 == 0 and value >= low and value <= high
end

---@param value unknown
---@param keys table<string, boolean>
---@param what string
local function checkKeys(value, keys, what)
  if type(value) ~= "table" then
    invalid(what .. " must be a record")
  end
  assert(type(value) == "table", "safari bucket records read as tables")
  for key in pairs(value) do
    if keys[key] ~= true then
      invalid(what .. " carries an unknown field")
    end
  end
end

---@param value unknown
---@param length integer
---@param what string
---@return table<integer, unknown>
local function checkArray(value, length, what)
  if type(value) ~= "table" or #value ~= length then
    invalid(what .. " must carry exactly " .. length .. " records")
  end
  assert(type(value) == "table", "safari arrays read as tables")
  local count = 0
  for key in pairs(value) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > length then
      invalid(what .. " must be a dense record array")
    end
    count = count + 1
  end
  if count ~= length then
    invalid(what .. " must be a dense record array")
  end
  return value --[[@as table<integer, unknown>]]
end

---@param object unknown
---@return table<string, unknown>
local function validateObject(object)
  checkKeys(object, { id = true, x = true, y = true, z = true }, "a placed safari object")
  assert(type(object) == "table", "placed objects read as records")
  local record = object --[[@as table<string, unknown>]]
  if
    not integerIn(record.id, 0, MAX_OBJECT_ID)
    or not integerIn(record.x, 0, 255)
    or not integerIn(record.y, 0, 255)
    or not integerIn(record.z, 0, 255)
  then
    invalid("a placed safari object carries invalid facts")
  end
  return { id = record.id, x = record.x, y = record.y, z = record.z }
end

---@param set unknown
---@return table<string, unknown>
local function validateSet(set)
  checkKeys(set, { areas = true, ages = true }, "a safari area set")
  assert(type(set) == "table", "safari sets read as records")
  local record = set --[[@as table<string, unknown>]]
  local areas = checkArray(record.areas, AREAS_PER_SET, "a safari area set")
  local seen = {}
  local canonicalAreas = {}
  for index = 1, AREAS_PER_SET do
    local area = areas[index]
    checkKeys(area, { areaType = true, objects = true }, "a safari area")
    assert(type(area) == "table", "safari areas read as records")
    local areaRecord = area --[[@as table<string, unknown>]]
    if not integerIn(areaRecord.areaType, 0, AREA_COUNT - 1) then
      invalid("a safari area names an unknown area type")
    end
    local areaType = areaRecord.areaType --[[@as integer]]
    if seen[areaType] == true then
      invalid("a safari area set repeats an area type")
    end
    seen[areaType] = true
    local objects = areaRecord.objects
    if type(objects) ~= "table" then
      invalid("a safari area carries its placed objects as an array")
    end
    assert(type(objects) == "table", "placed objects read as an array")
    local objectCount = #objects
    if objectCount > MAX_OBJECTS_PER_AREA then
      invalid("a safari area carries more objects than its source bound")
    end
    local canonicalObjects = {}
    local counted = 0
    for key in pairs(objects) do
      if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > objectCount then
        invalid("placed objects must be a dense record array")
      end
      counted = counted + 1
    end
    if counted ~= objectCount then
      invalid("placed objects must be a dense record array")
    end
    for index2 = 1, objectCount do
      canonicalObjects[index2] = validateObject(objects[index2])
    end
    canonicalAreas[index] = { areaType = areaType, objects = canonicalObjects }
  end
  local ages = record.ages
  if type(ages) ~= "table" then
    invalid("a safari area set carries its ages by area type")
  end
  assert(type(ages) == "table", "safari ages read as a record")
  local ageCount = 0
  for key in pairs(ages) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 0 or key > AREA_COUNT - 1 then
      invalid("safari ages key by area type only")
    end
    ageCount = ageCount + 1
  end
  if ageCount ~= AREA_COUNT then
    invalid("safari ages cover every area type")
  end
  local canonicalAges = {}
  for areaType = 0, AREA_COUNT - 1 do
    local age = ages[areaType]
    if not integerIn(age, 0, MAX_AGE) then
      invalid("a safari area age is invalid")
    end
    canonicalAges[areaType] = age
  end
  return { areas = canonicalAreas, ages = canonicalAges }
end

-- The fresh bucket for one trainer seed: the personal set opens on the
-- source default layout the seed selects, the second set on the identity
-- layout, every age at zero, and no object unlocked yet.
---@param trainerId integer
---@return table<string, unknown>
function SafariZoneSave.initial(trainerId)
  assert(
    type(trainerId) == "number" and trainerId % 1 == 0 and trainerId >= 0,
    "a safari bucket initialises from a trainer seed"
  )
  local seed = trainerId --[[@as integer]]
  local function blankAges()
    local ages = {}
    for areaType = 0, AREA_COUNT - 1 do
      ages[areaType] = 0
    end
    return ages
  end
  local function areasFor(types)
    local areas = {}
    for index, areaType in ipairs(types) do
      areas[index] = { areaType = areaType, objects = {} }
    end
    return areas
  end
  local identity = {}
  for areaType = 0, AREAS_PER_SET - 1 do
    identity[#identity + 1] = areaType
  end
  return {
    schema = SafariZoneSave.SCHEMA,
    sets = {
      { areas = areasFor(DEFAULT_SETS[seed % 10]), ages = blankAges() },
      { areas = areasFor(identity), ages = blankAges() },
    },
    activeSet = 0,
    unlockLevel = 0,
    unlockTime = 0,
    deferredDays = 0,
  }
end

-- Validates one persisted bucket and returns a detached canonical copy.
-- Malformed current state is rejected by this owner, never repaired.
---@param bucket unknown
---@return table<string, unknown>
function SafariZoneSave.validate(bucket)
  checkKeys(
    bucket,
    { schema = true, sets = true, activeSet = true, unlockLevel = true, unlockTime = true, deferredDays = true },
    "the safari bucket"
  )
  assert(type(bucket) == "table", "the safari bucket reads as a record")
  local record = bucket --[[@as table<string, unknown>]]
  if record.schema ~= SafariZoneSave.SCHEMA then
    invalid("the safari bucket schema is invalid")
  end
  if not integerIn(record.activeSet, 0, SET_COUNT - 1) then
    invalid("the safari active set selector is invalid")
  end
  if not integerIn(record.unlockLevel, 0, MAX_UNLOCK_LEVEL) then
    invalid("the safari object unlock level is invalid")
  end
  if not integerIn(record.unlockTime, 0, MAX_UNLOCK_TIME) then
    invalid("the safari unlock snapshot is invalid")
  end
  if not integerIn(record.deferredDays, 0, MAX_DEFERRED_DAYS) then
    invalid("the safari deferred day counter is invalid")
  end
  local sets = checkArray(record.sets, SET_COUNT, "the safari bucket sets")
  return {
    schema = SafariZoneSave.SCHEMA,
    sets = { validateSet(sets[1]), validateSet(sets[2]) },
    activeSet = record.activeSet,
    unlockLevel = record.unlockLevel,
    unlockTime = record.unlockTime,
    deferredDays = record.deferredDays,
  }
end

return SafariZoneSave
