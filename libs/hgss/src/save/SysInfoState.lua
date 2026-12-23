-- Strict persisted state for the retail SysInfo block's product-owned fields.
-- The source SysInfo block carries machine identity (RTC, MAC, profile id) the
-- product never persists; only the mystery-gift active bit scripts touch,
-- the moment the game was started, and the moment the game was first cleared
-- ride here. The bucket carries exactly its schema, the boolean, and the two
-- date stamps, rejects malformed records without repairing them, and
-- round-trips through capture/restore. Pure domain code.
--
-- Retail sources: FieldSystem_GetAdventureStartTime reads the RTC moment the
-- adventure began; FieldSystem_SetGameClearTime (src/game_clear.c) stores the
-- local RTC date on the first clear only, and every later clear keeps the
-- original stamp. A save published before a stamp existed cannot know that
-- moment, so migration keeps it unknown instead of inventing one.

local Errors = require("libs.errors.src.Errors")
local GameSaveErrors = require("libs.hgss.src.save.GameSaveErrors")

---@class SysInfoState.Date
---@field year integer
---@field month integer
---@field day integer

---@class SysInfoState
---@field private _active boolean
---@field private _adventureStartedAt SysInfoState.Date|false
---@field private _firstClearAt SysInfoState.Date|false
local SysInfoState = {}
SysInfoState.__index = SysInfoState

SysInfoState.SCHEMA = "hgss-sys-info-v3"
SysInfoState.STATE_VERSION = 3
SysInfoState.LEGACY_V2_SCHEMA = "hgss-sys-info-v2"
SysInfoState.LEGACY_V2_STATE_VERSION = 2
SysInfoState.LEGACY_V1_SCHEMA = "hgss-sys-info-v1"

local TOP_FIELDS = {
  schema = true,
  stateVersion = true,
  mysteryGiftActive = true,
  adventureStartedAt = true,
  firstClearAt = true,
}
local LEGACY_V2_FIELDS = {
  schema = true,
  stateVersion = true,
  mysteryGiftActive = true,
  firstClearAt = true,
}
local LEGACY_V1_FIELDS = {
  schema = true,
  mysteryGiftActive = true,
}
local DATE_FIELDS = { year = true, month = true, day = true }

---@param message string
---@param context table<string, unknown>
local function fail(message, context)
  Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, message, context)
end

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

---@param value unknown
---@param what string
---@return SysInfoState.Date|false
local function checkStamp(value, what)
  if value == false then
    return false
  end
  if type(value) ~= "table" then
    fail("sysInfo " .. what .. " must be false or a date record", {})
  end
  assert(type(value) == "table")
  for key in pairs(value) do
    if DATE_FIELDS[key] ~= true then
      fail("sysInfo " .. what .. " has an unknown field", { field = key })
    end
  end
  local function bounded(field, min, max)
    local number = value[field]
    if not isInteger(number) or number < min or number > max then
      fail("sysInfo " .. what .. " " .. field .. " is invalid", { field = field, value = number })
    end
    return number --[[@as integer]]
  end
  return {
    year = bounded("year", 0, 9999) --[[@as integer]],
    month = bounded("month", 1, 12) --[[@as integer]],
    day = bounded("day", 1, 31) --[[@as integer]],
  }
end

---@param value unknown
---@param fields table<string, boolean>
---@param fieldsName string
local function checkKeys(value, fields, fieldsName)
  if type(value) ~= "table" then
    fail("sysInfo bucket must be a record", {})
  end
  assert(type(value) == "table")
  for key in pairs(value) do
    if fields[key] ~= true then
      fail("sysInfo " .. fieldsName .. " has an unknown field", { field = key })
    end
  end
end

---@param bucket table<string, unknown>
---@return table<string, unknown>
local function canonicalize(bucket)
  if type(bucket.mysteryGiftActive) ~= "boolean" then
    fail("sysInfo mystery-gift flag must be a boolean", {})
  end
  return {
    schema = SysInfoState.SCHEMA,
    stateVersion = SysInfoState.STATE_VERSION,
    mysteryGiftActive = bucket.mysteryGiftActive,
    adventureStartedAt = checkStamp(bucket.adventureStartedAt, "adventure start"),
    firstClearAt = checkStamp(bucket.firstClearAt, "first-clear stamp"),
  }
end

---@return table<string, unknown>
function SysInfoState.empty()
  return {
    schema = SysInfoState.SCHEMA,
    stateVersion = SysInfoState.STATE_VERSION,
    mysteryGiftActive = false,
    adventureStartedAt = false,
    firstClearAt = false,
  }
end

-- Migrates one stored bucket to the current shape. An exact current bucket
-- and the exact historical shapes resolve; only those historical shapes
-- migrate, and malformed current data is reported rather than repaired. A
-- bucket from before a stamp existed keeps that moment unknown.
---@param bucket unknown
---@return table<string, unknown> detached canonical bucket
function SysInfoState.migrate(bucket)
  if type(bucket) ~= "table" then
    fail("sysInfo bucket must be a record", {})
  end
  assert(type(bucket) == "table")
  if bucket.schema == SysInfoState.SCHEMA and bucket.stateVersion == SysInfoState.STATE_VERSION then
    checkKeys(bucket, TOP_FIELDS, "bucket")
    return canonicalize(bucket)
  end
  if bucket.schema == SysInfoState.LEGACY_V2_SCHEMA and bucket.stateVersion == SysInfoState.LEGACY_V2_STATE_VERSION then
    checkKeys(bucket, LEGACY_V2_FIELDS, "v2 bucket")
    return canonicalize({
      mysteryGiftActive = bucket.mysteryGiftActive,
      adventureStartedAt = false,
      firstClearAt = bucket.firstClearAt,
    })
  end
  -- The v1 bucket predates both the state-version field and the clear stamp:
  -- its schema and the boolean are all it carries.
  if bucket.schema == SysInfoState.LEGACY_V1_SCHEMA then
    checkKeys(bucket, LEGACY_V1_FIELDS, "v1 bucket")
    return canonicalize({
      mysteryGiftActive = bucket.mysteryGiftActive,
      adventureStartedAt = false,
      firstClearAt = false,
    })
  end
  fail("sysInfo bucket carries an unsupported schema", { schema = bucket.schema })
  error("unreachable", 0)
end

---@param record table<string, unknown> a stored bucket, migrated when historical
---@return SysInfoState
function SysInfoState.new(record)
  local bucket = SysInfoState.migrate(record)
  return setmetatable({
    _active = bucket.mysteryGiftActive == true,
    _adventureStartedAt = checkStamp(bucket.adventureStartedAt, "adventure start"),
    _firstClearAt = checkStamp(bucket.firstClearAt, "first-clear stamp"),
  }, SysInfoState)
end

---@return boolean
function SysInfoState:isMysteryGiftActive()
  return self._active == true
end

-- Retail ScrCmd_SetMysteryGiftActive has no operand and no clear
-- counterpart: the flag only ever turns on.
function SysInfoState:setMysteryGiftActive()
  self._active = true
end

---@param stamp SysInfoState.Date|false
---@return SysInfoState.Date|false
local function copyStamp(stamp)
  if stamp == false then
    return false
  end
  return { year = stamp.year, month = stamp.month, day = stamp.day }
end

-- The local date the adventure began, or false while it is unknown.
---@return SysInfoState.Date|false
function SysInfoState:adventureStartedAt()
  return copyStamp(self._adventureStartedAt)
end

-- Stores the adventure-start date once: the start moment never moves after it
-- is recorded.
---@param date { year: integer, month: integer, day: integer }
---@return boolean whether the stamp was stored
function SysInfoState:setAdventureStartedAt(date)
  if self._adventureStartedAt ~= false then
    return false
  end
  self._adventureStartedAt = checkStamp({ year = date.year, month = date.month, day = date.day }, "adventure start")
  return true
end

-- The local date the game was first cleared, or false while it never was or
-- cannot be known.
---@return SysInfoState.Date|false
function SysInfoState:firstClearAt()
  return copyStamp(self._firstClearAt)
end

-- Stores the first-clear stamp once: a save that already carries a known first
-- clear keeps its original date forever, and an already-cleared save whose v1
-- bucket could not store one never fabricates it.
---@param date { year: integer, month: integer, day: integer }
---@return boolean whether the stamp was stored
function SysInfoState:setFirstClearAt(date)
  if self._firstClearAt ~= false then
    return false
  end
  self._firstClearAt = checkStamp({ year = date.year, month = date.month, day = date.day }, "first-clear stamp")
  return true
end

---@return table<string, unknown> detached canonical bucket
function SysInfoState:capture()
  return canonicalize({
    mysteryGiftActive = self._active == true,
    adventureStartedAt = self._adventureStartedAt,
    firstClearAt = self._firstClearAt,
  })
end

return SysInfoState
