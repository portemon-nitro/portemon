-- Finite adapter over the optional packaged native walker bridge
-- (love.system walker functions). Absence is a first-class answer, never a
-- crash: on a host without the packaged bridge every operation reports
-- unavailable/unsupported. Platform authorization names map onto the
-- snapshot status vocabulary, query envelopes are type-checked before they
-- reach the step ledger, and malformed native answers become diagnosed
-- errors instead of guesses.

local NativeWalker = {}
NativeWalker.__index = NativeWalker

---@class WalkerPinResult
---@field status string requested|unsupported|error
---@field error string?

local AUTHORIZATION_MAP = {
  authorized = "ready",
  pending = "pending",
  not_determined = "permission_required",
  denied = "denied",
  unavailable = "unavailable",
}

local PIN_STATUSES = { requested = true, unsupported = true, error = true }

---@return boolean mobile host, the only hosts the packaged bridge targets
local function onMobileHost()
  if love == nil or love.system == nil or type(love.system.getOS) ~= "function" then
    return false
  end
  local osName = love.system.getOS()
  return osName == "Android" or osName == "iOS"
end

---@param name string
---@return function? raw bridge function, nil when the bridge is absent
local function bridgeFunction(name)
  if not onMobileHost() then
    return nil
  end
  local fn = love.system[name]
  if type(fn) ~= "function" then
    return nil
  end
  return fn
end

---@return boolean
local function hasBridge()
  return bridgeFunction("walkerStepStatus") ~= nil
end

---@param raw unknown
---@return string mapped status, "error" for a malformed envelope
local function mapAuthorization(raw)
  if type(raw) ~= "table" or type(raw.status) ~= "string" then
    return "error"
  end
  return AUTHORIZATION_MAP[raw.status] or "error"
end

---@param value number
---@return integer?
local function integerMs(value)
  if type(value) ~= "number" or value ~= value or value < 0 or value == math.huge or value % 1 ~= 0 then
    return nil
  end
  return math.floor(value)
end

---@class NativeWalker
---@field status fun(self: NativeWalker): string
---@field requestPermission fun(self: NativeWalker): string
---@field beginQuery fun(self: NativeWalker, requestId: string|number, startMs: number, endMs: number): boolean
---@field pollQuery fun(self: NativeWalker): table<string, unknown>?
---@field takeWalkerLaunch fun(self: NativeWalker): table<string, unknown>?
---@field cancelQuery fun(self: NativeWalker): boolean
---@field historyHorizonDays fun(self: NativeWalker): integer?
---@field canPinWalkerShortcut fun(self: NativeWalker): boolean
---@field requestPinWalkerShortcut fun(self: NativeWalker): WalkerPinResult
---@field setWalkerShortcutEnabled fun(self: NativeWalker, enabled: boolean): boolean

---@return NativeWalker
function NativeWalker.new()
  return setmetatable({}, NativeWalker)
end

---@return string ready|pending|permission_required|denied|unavailable|error
function NativeWalker:status()
  local fn = bridgeFunction("walkerStepStatus")
  if fn == nil then
    return "unavailable"
  end
  local ok, raw = pcall(fn)
  if not ok then
    return "error"
  end
  return mapAuthorization(raw)
end

---@return string mapped status after the explicit platform request
function NativeWalker:requestPermission()
  local fn = bridgeFunction("requestWalkerStepPermission")
  if fn == nil then
    return "unavailable"
  end
  local ok, raw = pcall(fn)
  if not ok then
    return "error"
  end
  return mapAuthorization(raw)
end

---@param requestId string|number
---@param startMs number
---@param endMs number
---@return boolean accepted
function NativeWalker:beginQuery(requestId, startMs, endMs)
  local fn = bridgeFunction("beginWalkerStepQuery")
  if fn == nil then
    return false
  end
  if type(requestId) ~= "string" and type(requestId) ~= "number" then
    return false
  end
  local start = integerMs(startMs)
  local finish = integerMs(endMs)
  if start == nil or finish == nil or finish < start then
    return false
  end
  local ok, accepted = pcall(fn, tostring(requestId), start, finish)
  return ok and accepted == true
end

---@return table<string, unknown>? normalized query response, nil while pending
function NativeWalker:pollQuery()
  local fn = bridgeFunction("pollWalkerStepQuery")
  if fn == nil then
    return nil
  end
  local ok, raw = pcall(fn)
  if not ok then
    return { status = "error", error = "native step query failed", malformed = true }
  end
  if raw == nil then
    return nil
  end
  local function diagnosed()
    local result = { status = "error", error = "malformed native step query result", malformed = true }
    if type(raw) == "table" and (type(raw.requestId) == "string" or type(raw.requestId) == "number") then
      result.requestId = raw.requestId
      if type(raw.startMs) == "number" then
        result.startMs = raw.startMs
      end
      if type(raw.endMs) == "number" then
        result.endMs = raw.endMs
      end
    end
    return result
  end
  if type(raw) ~= "table" then
    return diagnosed()
  end
  if type(raw.requestId) ~= "string" and type(raw.requestId) ~= "number" then
    return diagnosed()
  end
  local startMs = integerMs(raw.startMs)
  local endMs = integerMs(raw.endMs)
  if startMs == nil or endMs == nil or endMs < startMs then
    return diagnosed()
  end
  if raw.status == "ok" then
    local count = integerMs(raw.count)
    if count == nil then
      return diagnosed()
    end
    return {
      requestId = raw.requestId,
      startMs = startMs,
      endMs = endMs,
      status = "ok",
      count = count,
    }
  end
  if raw.status == "error" then
    return {
      requestId = raw.requestId,
      startMs = startMs,
      endMs = endMs,
      status = "error",
      error = type(raw.error) == "string" and raw.error or "native step query failed",
    }
  end
  return diagnosed()
end

---@return boolean the native side discarded the outstanding query
function NativeWalker:cancelQuery()
  local fn = bridgeFunction("walkerCancelStepQuery")
  if fn == nil then
    return false
  end
  local ok, accepted = pcall(fn)
  return ok and accepted == true
end

-- The provider's guaranteed retained-history horizon in days: the
-- Recording API retains up to ten days of subscription data, while
-- CMPedometer history reaches back seven days. Nil off mobile hosts,
-- where no packaged provider exists.
---@return integer?
function NativeWalker:historyHorizonDays()
  if love == nil or love.system == nil or type(love.system.getOS) ~= "function" then
    return nil
  end
  local osName = love.system.getOS()
  if osName == "Android" then
    return 10
  end
  if osName == "iOS" then
    return 7
  end
  return nil
end

---@return table<string, unknown>? the one pending walker launch intent, if present
function NativeWalker:takeWalkerLaunch()
  local fn = bridgeFunction("takeWalkerLaunch")
  if fn == nil then
    return nil
  end
  local ok, raw = pcall(fn)
  if not ok or type(raw) ~= "table" then
    return nil
  end
  if raw.kind ~= "pokewalker" then
    return nil
  end
  return { kind = "pokewalker" }
end

---@return boolean the launcher offers a shortcut pin request
function NativeWalker:canPinWalkerShortcut()
  local fn = bridgeFunction("canPinWalkerShortcut")
  if fn == nil then
    return false
  end
  local ok, capable = pcall(fn)
  return ok and capable == true
end

---@return WalkerPinResult pin outcome; "requested" never claims installation
function NativeWalker:requestPinWalkerShortcut()
  if not hasBridge() or not self:canPinWalkerShortcut() then
    return { status = "unsupported" }
  end
  local fn = bridgeFunction("requestPinWalkerShortcut")
  if fn == nil then
    return { status = "unsupported" }
  end
  local ok, raw = pcall(fn)
  if not ok then
    return { status = "error", error = "native shortcut pin request failed" }
  end
  local status = nil
  local message = nil
  if type(raw) == "string" then
    status = raw
  elseif type(raw) == "table" then
    status = raw.status
    message = raw.error
  end
  if type(status) ~= "string" or not PIN_STATUSES[status] then
    return { status = "error", error = "malformed native shortcut pin result" }
  end
  if status == "error" then
    return { status = "error", error = type(message) == "string" and message or "shortcut pin request failed" }
  end
  return { status = status }
end

---@param enabled boolean
---@return boolean the platform accepted the registration change
function NativeWalker:setWalkerShortcutEnabled(enabled)
  local fn = bridgeFunction("setWalkerShortcutEnabled")
  if fn == nil then
    return false
  end
  local ok, accepted = pcall(fn, enabled == true)
  return ok and accepted == true
end

return NativeWalker
