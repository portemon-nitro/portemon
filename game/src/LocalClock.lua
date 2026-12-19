-- Injectable local civil-time boundary for game policies. The default
-- adapter is the only production owner of the host clock; callers receive a
-- validated copy and independently apply greeting, music, or weather rules.

---@class LocalCivilTime
---@field year integer
---@field month integer
---@field day integer
---@field hour integer
---@field minute integer
---@field second integer

---@class LocalClock
---@field _provider fun(): LocalCivilTime
local LocalClock = {}
LocalClock.__index = LocalClock

local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

local DAYS_IN_MONTH = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

local function daysInMonth(year, month)
  if month == 2 and (year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0)) then
    return 29
  end
  return DAYS_IN_MONTH[month]
end

local function check(record)
  assert(type(record) == "table", "LocalClock provider must return a civil-time table")
  assert(isInteger(record.year) and record.year >= 1, "LocalClock year must be a positive integer")
  assert(isInteger(record.month) and record.month >= 1 and record.month <= 12, "LocalClock month is invalid")
  assert(
    isInteger(record.day) and record.day >= 1 and record.day <= daysInMonth(record.year, record.month),
    "LocalClock day is invalid"
  )
  assert(isInteger(record.hour) and record.hour >= 0 and record.hour <= 23, "LocalClock hour is invalid")
  assert(isInteger(record.minute) and record.minute >= 0 and record.minute <= 59, "LocalClock minute is invalid")
  assert(isInteger(record.second) and record.second >= 0 and record.second <= 59, "LocalClock second is invalid")
end

---@param record LocalCivilTime validated provider record
---@param out table<string, unknown> caller-owned record receiving the copy
---@return LocalCivilTime
local function copyInto(record, out)
  out.year = record.year
  out.month = record.month
  out.day = record.day
  out.hour = record.hour
  out.minute = record.minute
  out.second = record.second
  return out --[[@as LocalCivilTime]]
end

---@param provider fun(): LocalCivilTime
---@return LocalClock
function LocalClock.new(provider)
  assert(type(provider) == "function", "LocalClock.new requires a provider")
  return setmetatable({ _provider = provider }, LocalClock)
end

---@return LocalCivilTime
function LocalClock:nowLocal()
  return self:nowLocalInto({})
end

-- Writes the validated current civil time into a caller-owned record, so
-- per-frame readers sample without allocating.
---@param out table<string, unknown> caller-owned record
---@return LocalCivilTime the same record, filled
function LocalClock:nowLocalInto(out)
  local record = self._provider()
  check(record)
  return copyInto(record, out)
end

---@return LocalClock
function LocalClock.system()
  -- The host clock resolves at whole seconds: one civil record serves every
  -- sample within the same host second.
  local sampledAt = nil
  local record = nil
  return LocalClock.new(function()
    local at = os.time()
    if at ~= sampledAt or record == nil then
      local now = os.date("*t", at)
      record = {
        year = now.year,
        month = now.month,
        day = now.day,
        hour = now.hour,
        minute = now.min,
        second = now.sec,
      }
      sampledAt = at
    end
    return record
  end)
end

return LocalClock
