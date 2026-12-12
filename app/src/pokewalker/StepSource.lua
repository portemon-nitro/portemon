-- Installation-local step ledger and snapshot owner. One durable stream
-- identity per installation (the simulated development stream has its own
-- identity and file namespace): the total is the sealed prefix plus the
-- high-water counts of the still-open UTC-day ranges, published atomically
-- before any snapshot exposes it. Historical native queries run as bounded
-- sequential batches on the calling thread; a batch builds a candidate
-- ledger and only a successful durable write adopts it, so a failed write,
-- a revoked permission, or a malformed response can never move the
-- published count.

local StepSource = {}
StepSource.__index = StepSource

local SCHEMA = "portemon-steps-v1"
local DAY_SECONDS = 86400
local REFRESH_INTERVAL_SECONDS = 45
-- Providers retain 7..10 days of history. Ranges finished more than this
-- long before the sample are never queried again: their credited high-water
-- is sealed as-is and the gap is diagnosed. Errors on older finished ranges
-- (past the shorter bound) take the same path when the provider refuses one.
local MAX_QUERY_AGE_SECONDS = 10 * DAY_SECONDS
local ERROR_SEAL_AGE_SECONDS = 7 * DAY_SECONDS

local REAL_PATH = "pokewalker-device.lua"
local REAL_PENDING_PATH = "pokewalker-device.pending.lua"
local SIMULATED_PATH = "pokewalker-dev-device.lua"
local SIMULATED_PENDING_PATH = "pokewalker-dev-device.pending.lua"

local KNOWN_STATUSES = {
  ready = true,
  pending = true,
  permission_required = true,
  denied = true,
  unavailable = true,
  error = true,
}

---@class StepLedger
---@field streamId string
---@field trackingStart integer first credited instant, in unix seconds
---@field sealedBoundary integer start of the first open UTC day, in unix seconds
---@field sealedTotal integer steps credited by sealed days
---@field ranges table<integer, integer> open UTC day start -> credited high-water count
---@field sampledAt integer unix seconds of the latest published sample
---@field historyGap boolean a provider range aged out before it could be read

---@class StepSnapshot
---@field status string ready|pending|permission_required|denied|unavailable|error
---@field streamId string?
---@field total integer?
---@field sampledAt integer?
---@field historyGap boolean
---@field simulated boolean

---@class WalkerQueryResponse
---@field requestId string|number
---@field startMs number?
---@field endMs number?
---@field start number?
---@field finish number?
---@field status string ok|error
---@field count number?
---@field error string?

local streamCounter = 0

---@return string opaque unique lowercase hex stream identity
local function newStreamId()
  streamCounter = streamCounter + 1
  local parts = {}
  for _ = 1, 16 do
    parts[#parts + 1] = string.format("%x", math.random(0, 15))
  end
  parts[#parts + 1] = string.format("%x", streamCounter % 16)
  parts[#parts + 1] = string.format("%x", math.floor((os.time() or 0) % 16))
  return table.concat(parts)
end

---@param value unknown
---@return boolean
local function isNonnegativeInteger(value)
  return type(value) == "number" and value == value and value >= 0 and value < math.huge and value % 1 == 0
end

---@param seconds number
---@return integer
local function dayStartOf(seconds)
  return math.floor(seconds / DAY_SECONDS) * DAY_SECONDS
end

---@param ledger StepLedger
---@return integer
local function totalOf(ledger)
  local total = ledger.sealedTotal
  for _, count in pairs(ledger.ranges) do
    total = total + count
  end
  return total
end

---@param ledger StepLedger
---@return StepLedger
local function copyLedger(ledger)
  local ranges = {}
  for day, count in pairs(ledger.ranges) do
    ranges[day] = count
  end
  return {
    streamId = ledger.streamId,
    trackingStart = ledger.trackingStart,
    sealedBoundary = ledger.sealedBoundary,
    sealedTotal = ledger.sealedTotal,
    ranges = ranges,
    sampledAt = ledger.sampledAt,
    historyGap = ledger.historyGap,
  }
end

---@param record unknown
---@return StepLedger?
local function validateLedger(record)
  if type(record) ~= "table" then
    return nil
  end
  if record.schema ~= SCHEMA then
    return nil
  end
  if type(record.streamId) ~= "string" or record.streamId == "" then
    return nil
  end
  if not isNonnegativeInteger(record.trackingStart) then
    return nil
  end
  if not isNonnegativeInteger(record.sealedBoundary) or record.sealedBoundary % DAY_SECONDS ~= 0 then
    return nil
  end
  if record.sealedBoundary < dayStartOf(record.trackingStart) then
    return nil
  end
  if not isNonnegativeInteger(record.sealedTotal) then
    return nil
  end
  if not isNonnegativeInteger(record.sampledAt) or record.sampledAt < record.trackingStart then
    return nil
  end
  if type(record.historyGap) ~= "boolean" then
    return nil
  end
  if type(record.ranges) ~= "table" then
    return nil
  end
  local ranges = {}
  for day, count in pairs(record.ranges) do
    if not isNonnegativeInteger(day) or day % DAY_SECONDS ~= 0 or day < record.sealedBoundary then
      return nil
    end
    if not isNonnegativeInteger(count) then
      return nil
    end
    ranges[day] = count
  end
  return {
    streamId = record.streamId,
    trackingStart = record.trackingStart,
    sealedBoundary = record.sealedBoundary,
    sealedTotal = record.sealedTotal,
    ranges = ranges,
    sampledAt = record.sampledAt,
    historyGap = record.historyGap,
  }
end

---@param ledger StepLedger
---@return table<string, unknown>
local function encodeLedger(ledger)
  return {
    schema = SCHEMA,
    streamId = ledger.streamId,
    trackingStart = ledger.trackingStart,
    sealedBoundary = ledger.sealedBoundary,
    sealedTotal = ledger.sealedTotal,
    ranges = ledger.ranges,
    sampledAt = ledger.sampledAt,
    historyGap = ledger.historyGap,
  }
end

---@param value number
---@return integer milliseconds from seconds or milliseconds input
local function toMillis(value)
  if value < 100000000000 then
    return math.floor(value * 1000)
  end
  return math.floor(value)
end

---@class StepSourceRange
---@field day integer
---@field start integer
---@field finish integer

---@class StepSourceAwaiting: StepSourceRange
---@field requestId integer

---@class StepSourceBatch
---@field generation integer
---@field sampleTime integer
---@field candidate StepLedger
---@field plan StepSourceRange[]
---@field nextIndex integer
---@field awaiting StepSourceAwaiting?

---@class StepSource
---@field private _storage table<string, unknown>
---@field private _walker table<string, unknown>?
---@field private _simulated boolean
---@field private _now fun(): integer
---@field private _path string
---@field private _pendingPath string
---@field private _ledger StepLedger?
---@field private _ledgerInvalid boolean
---@field private _status string
---@field private _fault string?
---@field private _diagnosticGap boolean
---@field private _closed boolean
---@field private _generation integer
---@field private _nextRequestId integer
---@field private _batch StepSourceBatch?
---@field private _lastAttemptAt integer
---@field snapshot fun(self: StepSource): StepSnapshot
---@field requestPermission fun(self: StepSource): string
---@field refresh fun(self: StepSource): boolean
---@field update fun(self: StepSource)
---@field addDebugStep fun(self: StepSource): boolean
---@field close fun(self: StepSource)

---@return string mapped walker status, "error" for an unusable answer
function StepSource:_walkerStatus()
  local walker = self._walker
  if walker == nil then
    return "unavailable"
  end
  local ok, status = pcall(function()
    return walker:status()
  end)
  if not ok or type(status) ~= "string" or not KNOWN_STATUSES[status] then
    return "error"
  end
  return status
end

---@param ledger StepLedger
---@return boolean published
function StepSource:_publish(ledger)
  local ok = pcall(function()
    self._storage:writeLua(self._pendingPath, encodeLedger(ledger))
    self._storage:replace(self._pendingPath, self._path)
  end)
  if not ok then
    self._fault = "ledger write failed"
    return false
  end
  self._ledger = ledger
  self._fault = nil
  return true
end

-- Seal every finished open range whose 24-hour grace has elapsed at
-- sampleTime, in boundary order. Sealing only moves a range's credited
-- count into the sealed prefix, so the published total never changes.
---@param ledger StepLedger
---@param sampleTime integer
local function sealEligibleRanges(ledger, sampleTime)
  while true do
    local finish = ledger.sealedBoundary + DAY_SECONDS
    if sampleTime < finish + DAY_SECONDS then
      return
    end
    ledger.sealedTotal = ledger.sealedTotal + (ledger.ranges[ledger.sealedBoundary] or 0)
    ledger.ranges[ledger.sealedBoundary] = nil
    ledger.sealedBoundary = finish
  end
end

---@return StepLedger fresh unpersisted ledger anchored at the current instant
function StepSource:_freshLedger()
  local startedAt = self._now()
  return {
    streamId = newStreamId(),
    trackingStart = startedAt,
    sealedBoundary = dayStartOf(startedAt),
    sealedTotal = 0,
    ranges = {},
    sampledAt = startedAt,
    historyGap = false,
  }
end

function StepSource:_invalidateBatch()
  self._generation = self._generation + 1
  if self._batch ~= nil then
    self._batch = nil
    -- Drain one superseded response so it can never be adopted by a later
    -- batch; the generation bump alone already forbids applying it.
    local walker = self._walker
    if walker ~= nil and type(walker.pollQuery) == "function" then
      pcall(function()
        walker:pollQuery()
      end)
    end
  end
end

---@param status string freshly read mapped status
function StepSource:_adoptStatus(status)
  if status == self._status then
    return
  end
  self._status = status
  self._fault = nil
  if status ~= "ready" and self._batch ~= nil then
    self:_invalidateBatch()
  end
end

---@param candidate StepLedger
---@param sampleTime integer
---@return StepSourceRange[] bounded whole-range query plan
local function buildPlan(candidate, sampleTime)
  -- Ranges the provider can no longer hold are sealed without a query:
  -- the credited high-water is kept and the loss is diagnosed.
  while candidate.sealedBoundary + DAY_SECONDS <= sampleTime - MAX_QUERY_AGE_SECONDS do
    candidate.sealedTotal = candidate.sealedTotal + (candidate.ranges[candidate.sealedBoundary] or 0)
    candidate.ranges[candidate.sealedBoundary] = nil
    candidate.sealedBoundary = candidate.sealedBoundary + DAY_SECONDS
    candidate.historyGap = true
  end
  local plan = {}
  local lastDay = dayStartOf(sampleTime)
  local day = candidate.sealedBoundary
  while day <= lastDay do
    plan[#plan + 1] = {
      day = day,
      start = math.max(day, candidate.trackingStart),
      finish = math.min(day + DAY_SECONDS, sampleTime),
    }
    day = day + DAY_SECONDS
  end
  return plan
end

---@return boolean started
function StepSource:_beginNextRange()
  local batch = self._batch
  assert(batch ~= nil)
  batch.awaiting = nil
  if batch.nextIndex > #batch.plan then
    return false
  end
  local range = batch.plan[batch.nextIndex]
  self._nextRequestId = self._nextRequestId + 1
  local requestId = self._nextRequestId
  local walker = self._walker
  if walker == nil then
    self._fault = "step query could not start"
    self._batch = nil
    return false
  end
  local ok, accepted = pcall(function()
    return walker:beginQuery(requestId, range.start * 1000, range.finish * 1000)
  end)
  if not ok or accepted ~= true then
    self._fault = "step query could not start"
    self._batch = nil
    return false
  end
  batch.awaiting = {
    requestId = requestId,
    day = range.day,
    start = range.start,
    finish = range.finish,
  }
  return true
end

---@return boolean started
function StepSource:_startBatch()
  local ledger = self._ledger
  if ledger == nil or self._walker == nil then
    return false
  end
  local sampleTime = self._now()
  if sampleTime < ledger.sampledAt then
    self._diagnosticGap = true
    return false
  end
  local candidate = copyLedger(ledger)
  local batch = {
    generation = self._generation,
    sampleTime = sampleTime,
    candidate = candidate,
    plan = buildPlan(candidate, sampleTime),
    nextIndex = 1,
    awaiting = nil,
  }
  self._batch = batch
  self._lastAttemptAt = sampleTime
  if #batch.plan == 0 then
    self._batch = nil
    candidate.sampledAt = math.max(candidate.sampledAt, sampleTime)
    return self:_publish(candidate)
  end
  return self:_beginNextRange()
end

function StepSource:_finishBatch()
  local batch = self._batch
  assert(batch ~= nil)
  self._batch = nil
  local candidate = batch.candidate
  candidate.sampledAt = math.max(candidate.sampledAt, batch.sampleTime)
  if self:_publish(candidate) then
    self._diagnosticGap = false
  end
end

function StepSource:_abortBatch()
  self._fault = "step query failed"
  self._batch = nil
end

---@param response unknown
function StepSource:_applyResponse(response)
  local batch = self._batch
  assert(batch ~= nil)
  local awaiting = batch.awaiting
  assert(awaiting ~= nil)
  if type(response) ~= "table" then
    self:_abortBatch()
    return
  end
  local startMs = response.startMs ~= nil and response.startMs or response.start
  local endMs = response.endMs ~= nil and response.endMs or response.finish
  if type(startMs) ~= "number" or type(endMs) ~= "number" then
    self:_abortBatch()
    return
  end
  if tostring(response.requestId) ~= tostring(awaiting.requestId) then
    self:_abortBatch()
    return
  end
  if toMillis(startMs) ~= awaiting.start * 1000 or toMillis(endMs) ~= awaiting.finish * 1000 then
    self:_abortBatch()
    return
  end
  local candidate = batch.candidate
  if response.status == "error" then
    -- A provider error on a well-formed envelope skips only this range:
    -- flag the gap, keep its prior high-water untouched and unsealed, and
    -- continue with the next range so the batch still publishes. The next
    -- refresh retries the still-open range. (Malformed envelopes and bad
    -- counts on an "ok" response abort above/in the ok branch instead.)
    local dayEnd = awaiting.day + DAY_SECONDS
    local agedOut = awaiting.finish == dayEnd and dayEnd <= batch.sampleTime - ERROR_SEAL_AGE_SECONDS
    if agedOut and awaiting.day == candidate.sealedBoundary then
      candidate.sealedTotal = candidate.sealedTotal + (candidate.ranges[awaiting.day] or 0)
      candidate.ranges[awaiting.day] = nil
      candidate.sealedBoundary = dayEnd
    end
    candidate.historyGap = true
  elseif response.status == "ok" then
    if not isNonnegativeInteger(response.count) then
      self:_abortBatch()
      return
    end
    local previous = candidate.ranges[awaiting.day] or 0
    candidate.ranges[awaiting.day] = math.max(previous, response.count)
    local dayEnd = awaiting.day + DAY_SECONDS
    if
      awaiting.finish == dayEnd
      and batch.sampleTime >= dayEnd + DAY_SECONDS
      and awaiting.day == candidate.sealedBoundary
    then
      candidate.sealedTotal = candidate.sealedTotal + candidate.ranges[awaiting.day]
      candidate.ranges[awaiting.day] = nil
      candidate.sealedBoundary = dayEnd
    end
  else
    self:_abortBatch()
    return
  end
  batch.nextIndex = batch.nextIndex + 1
  if not self:_beginNextRange() and self._batch ~= nil then
    self:_finishBatch()
  end
end

---@param opts { storage: table<string, unknown>, nativeWalker: table<string, unknown>?, simulated: boolean?, now: fun(): integer? }
---@return StepSource
function StepSource.new(opts)
  assert(type(opts) == "table", "StepSource requires its storage collaborator")
  local storage = assert(opts.storage, "StepSource requires a storage")
  assert(
    type(storage.writeLua) == "function"
      and type(storage.loadLua) == "function"
      and type(storage.replace) == "function"
      and type(storage.exists) == "function",
    "StepSource requires a SaveFs-shaped storage"
  )
  local simulated = opts.simulated == true
  local now = opts.now
  if now == nil then
    now = function()
      return os.time()
    end
  end
  assert(type(now) == "function", "StepSource requires a clock function")
  local walker = opts.nativeWalker
  if not simulated and walker ~= nil then
    assert(
      type(walker.status) == "function"
        and type(walker.requestPermission) == "function"
        and type(walker.beginQuery) == "function"
        and type(walker.pollQuery) == "function",
      "StepSource requires a NativeWalker-shaped native walker"
    )
  end

  local self = setmetatable({
    _storage = storage,
    _walker = simulated and nil or walker,
    _simulated = simulated,
    _now = now,
    _path = simulated and SIMULATED_PATH or REAL_PATH,
    _pendingPath = simulated and SIMULATED_PENDING_PATH or REAL_PENDING_PATH,
    _ledger = nil,
    _ledgerInvalid = false,
    _status = "unavailable",
    _fault = nil,
    _diagnosticGap = false,
    _closed = false,
    _generation = 0,
    _nextRequestId = 0,
    _batch = nil,
    _lastAttemptAt = 0,
  }, StepSource)

  local record = storage:loadLua(self._path)
  if record ~= nil then
    local ledger = validateLedger(record)
    if ledger ~= nil then
      self._ledger = ledger
      self._lastAttemptAt = ledger.sampledAt
    else
      self._ledgerInvalid = true
      self._fault = "stored step ledger is invalid"
    end
  elseif storage:exists(self._path) then
    self._ledgerInvalid = true
    self._fault = "stored step ledger is invalid"
  end

  if simulated then
    self._status = "ready"
    if self._ledger == nil and not self._ledgerInvalid then
      -- Intentional: the simulated stream is exposed in memory (identity,
      -- total 0) before its first durable publish. The identity is stable
      -- within the process and becomes durable on the first credit.
      self._ledger = self:_freshLedger()
      self._lastAttemptAt = self._ledger.sampledAt
    end
  elseif walker ~= nil then
    self._status = self:_walkerStatus()
  end
  return self
end

---@return StepSnapshot detached snapshot of the last published ledger
function StepSource:snapshot()
  local status
  if self._simulated then
    status = "ready"
  elseif self._ledgerInvalid and self._ledger == nil then
    status = "error"
  elseif self._status ~= "ready" then
    status = self._status
  elseif self._fault ~= nil and self._batch == nil then
    status = "error"
  else
    status = self._status
  end
  local ledger = self._ledger
  return {
    status = status,
    streamId = ledger ~= nil and ledger.streamId or nil,
    total = ledger ~= nil and totalOf(ledger) or nil,
    sampledAt = ledger ~= nil and ledger.sampledAt or nil,
    historyGap = ledger ~= nil and ledger.historyGap == true or self._diagnosticGap == true,
    simulated = self._simulated,
  }
end

---@return string the mapped status after the explicit request
function StepSource:requestPermission()
  if self._closed then
    return "error"
  end
  if self._simulated then
    self._status = "ready"
    return "ready"
  end
  local walker = self._walker
  if walker == nil then
    self._status = "unavailable"
    return "unavailable"
  end
  local ok, status = pcall(function()
    return walker:requestPermission()
  end)
  if not ok or type(status) ~= "string" or not KNOWN_STATUSES[status] then
    status = "error"
  end
  self:_adoptStatus(status)
  if status ~= "ready" then
    return status
  end
  if self._ledger == nil then
    -- Explicit opt-in (or diagnosed reinitialization of an invalid stored
    -- ledger) issues the one durable stream identity. Nothing is adopted
    -- until the fresh ledger is published.
    local fresh = self:_freshLedger()
    if not self:_publish(fresh) then
      return "error"
    end
    self._ledgerInvalid = false
    self._diagnosticGap = false
    self._lastAttemptAt = fresh.sampledAt
  end
  if self._batch == nil then
    self:_startBatch()
  end
  return self._status
end

---@return boolean a refresh batch is in flight or was started
function StepSource:refresh()
  if self._closed or self._simulated then
    return false
  end
  self:_adoptStatus(self:_walkerStatus())
  if self._status ~= "ready" or self._ledger == nil then
    return false
  end
  if self._batch ~= nil then
    return true
  end
  return self:_startBatch()
end

function StepSource:update()
  if self._closed or self._simulated then
    return
  end
  self:_adoptStatus(self:_walkerStatus())
  if self._status ~= "ready" then
    return
  end
  local batch = self._batch
  if batch ~= nil then
    if batch.generation ~= self._generation then
      self:_invalidateBatch()
      return
    end
    local walker = self._walker
    assert(walker ~= nil)
    local ok, response = pcall(function()
      return walker:pollQuery()
    end)
    if not ok then
      self:_abortBatch()
      return
    end
    if response ~= nil then
      self:_applyResponse(response --[[@as WalkerQueryResponse]])
    end
    return
  end
  local ledger = self._ledger
  if ledger == nil then
    return
  end
  local sampleTime = self._now()
  if sampleTime < ledger.sampledAt then
    self._diagnosticGap = true
    return
  end
  if sampleTime - self._lastAttemptAt >= REFRESH_INTERVAL_SECONDS then
    self:_startBatch()
  end
end

---@return boolean the increment was durably published
function StepSource:addDebugStep()
  if self._closed or not self._simulated then
    return false
  end
  -- The development stream takes the same durable publication path as a
  -- native sample: a failed write keeps the previous published total.
  local candidate
  if self._ledger ~= nil then
    candidate = copyLedger(self._ledger)
  else
    candidate = self:_freshLedger()
    self._ledgerInvalid = false
  end
  local sampledAt = self._now()
  candidate.sampledAt = math.max(candidate.sampledAt, sampledAt)
  local day = dayStartOf(sampledAt)
  if day < candidate.sealedBoundary then
    candidate.sealedTotal = candidate.sealedTotal + 1
  else
    candidate.ranges[day] = (candidate.ranges[day] or 0) + 1
  end
  sealEligibleRanges(candidate, candidate.sampledAt)
  return self:_publish(candidate)
end

function StepSource:close()
  if self._closed then
    return
  end
  self._closed = true
  self:_invalidateBatch()
  -- The native subscription deliberately survives close: closing the
  -- source never unsubscribes the platform recording.
end

return StepSource
