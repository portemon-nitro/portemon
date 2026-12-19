-- Installation-local step ledger and snapshot owner. One durable stream
-- identity per installation (the simulated development stream has its own
-- identity and file namespace): the total is the sealed prefix plus the
-- high-water counts of the still-open UTC-day ranges, published atomically
-- before any snapshot exposes it. A snapshot is `ready` only with a
-- durably published ledger behind it: a fresh stream is initialized by an
-- explicit opt-in (permission request) and completes asynchronously as
-- `pending` until its zero ledger is published, never implicitly on boot.
-- Historical native queries run as bounded sequential batches on the
-- calling thread; a batch builds a candidate ledger and only a successful
-- durable write adopts it, so a failed write, a revoked permission, a
-- wholly failed batch, or a malformed response can never move the
-- published count or its freshness. Superseded in-flight queries drain
-- (or cancel natively) before a new generation may start.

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
-- Generous sustained-cadence ceiling for one queried range: five
-- steps per second around the clock is unreachable by a human, so
-- anything above it is provider nonsense, not a long day.
local MAX_STEPS_PER_SECOND = 5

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
---@field dayStart integer? UTC day start of the sample's own ledger day
---@field daySteps integer? credited steps of that same ledger day
---@field historyGap boolean
---@field simulated boolean
---@field pending boolean a batch, drain, or initial publication is outstanding
---@field generation integer durable publications completed in this process; each successful batch publish increments it
---@field complete boolean the latest published batch read every planned range without a provider error

---@class StepCommitBoundary
---@field generation integer published generation when the boundary was requested
---@field requestedAt integer cutoff instant (unix seconds) the fresh observation must cover
---@field failed boolean a diagnosed failure prevents a satisfying observation (terminal for this boundary)
---@field status string source status when the boundary was requested
---@field snapshot StepSnapshot? the satisfying snapshot for a synchronous (simulated) source

---@class WalkerQueryResponse
---@field requestId string|number
---@field startMs number
---@field endMs number
---@field status string ok|error
---@field count number?
---@field error string?
---@field malformed boolean? the native envelope itself was invalid (not a provider read error)

local streamCounter = 0

---@return string opaque unique lowercase hex stream identity
local function newStreamId()
  streamCounter = streamCounter + 1
  local now = math.floor(os.time() or 0)
  local clock = math.floor((os.clock() or 0) * 1000000)
  local mono = 0
  if type(love) == "table" and type(love.timer) == "table" and type(love.timer.getTime) == "function" then
    local ok, value = pcall(love.timer.getTime)
    if ok and type(value) == "number" then
      mono = math.floor(value * 1000000)
    end
  end
  -- A fresh table's address adds process-local entropy without touching
  -- Lua's shared math.random stream.
  local address = tonumber(tostring({}):match("0x(%x+)") or "0", 16) or 0
  local state = (now + clock * 131 + mono * 17 + address % 2147483647 + streamCounter * 1000003) % 2147483647
  if state == 0 then
    state = 1
  end
  local parts = {}
  for _ = 1, 6 do
    state = (state * 16807) % 2147483647
    parts[#parts + 1] = string.format("%08x", state)
  end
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
  local sampleDay = dayStartOf(record.sampledAt)
  if record.sealedBoundary > sampleDay then
    return nil
  end
  if type(record.ranges) ~= "table" then
    return nil
  end
  local ranges = {}
  for day, count in pairs(record.ranges) do
    if not isNonnegativeInteger(day) or day % DAY_SECONDS ~= 0 or day < record.sealedBoundary or day > sampleDay then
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
---@field okCount integer ranges answered ok in this batch
---@field errorCount integer ranges refused by the provider in this batch

---@class StepSource
---@field private _publishedGeneration integer
---@field private _lastBatchComplete boolean
---@field private _commitRequestedAt integer? cutoff a requested commit boundary still waits on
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
---@field private _closed boolean
---@field private _generation integer
---@field private _nextRequestId integer
---@field private _batch StepSourceBatch?
---@field private _draining boolean a superseded native query must be consumed before a new batch starts
---@field private _optIn boolean the user explicitly requested permission in this process
---@field private _initializing boolean an opt-in stream initialization is outstanding
---@field private _nextInitAttemptAt integer throttled retry instant for a failed initial publication
---@field private _historyHorizonSeconds integer provider-retained history bound for query planning
---@field private _lastAttemptAt integer
---@field snapshot fun(self: StepSource): StepSnapshot
---@field requestPermission fun(self: StepSource): string
---@field requestCommitBoundary fun(self: StepSource): StepCommitBoundary
---@field cancelCommitBoundary fun(self: StepSource)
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
  self._publishedGeneration = self._publishedGeneration + 1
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
  -- A superseded batch can never satisfy a scheduled cutoff: the
  -- follow-up request dies with it instead of retrying forever.
  self._commitRequestedAt = nil
  self._generation = self._generation + 1
  local batch = self._batch
  if batch == nil then
    return
  end
  self._batch = nil
  if batch.awaiting == nil then
    return
  end
  -- The superseded query may still complete into the native single-result
  -- slot, where it would refuse every later begin. Cancel it natively
  -- when the bridge supports that; otherwise remain in the draining state
  -- until its response is consumed here, so it can neither be adopted by
  -- a later batch nor wedge the native queue.
  self._draining = true
  local walker = self._walker
  if walker ~= nil and type(walker.cancelQuery) == "function" then
    local ok, cancelled = pcall(function()
      return walker:cancelQuery()
    end)
    if ok and cancelled == true then
      self._draining = false
    end
  end
end

-- Consumes one superseded native response when present. Returns true once
-- no abandoned query remains outstanding.
---@return boolean drained
function StepSource:_drainSuperseded()
  if not self._draining then
    return true
  end
  local walker = self._walker
  if walker == nil or type(walker.pollQuery) ~= "function" then
    self._draining = false
    return true
  end
  local ok, response = pcall(function()
    return walker:pollQuery()
  end)
  if ok and response ~= nil then
    self._draining = false
    return true
  end
  if not ok then
    -- A throwing poll is a diagnosed native failure, not a drainable
    -- response; the fault is already surfaced while a batch is active.
    -- With no batch to adopt, abandoning the drain keeps the queue usable.
    self._draining = false
    return true
  end
  return false
end

---@param status string freshly read mapped status
function StepSource:_adoptStatus(status)
  if status == self._status then
    return
  end
  self._status = status
  self._fault = nil
  if status ~= "ready" and status ~= "pending" then
    -- A terminal authorization state ends any scheduled cutoff; only
    -- an explicit new confirmation may request a new observation.
    self._commitRequestedAt = nil
  end
  if status ~= "ready" and self._batch ~= nil then
    self:_invalidateBatch()
  end
end

---@param candidate StepLedger
---@param sampleTime integer
---@param horizonSeconds integer provider-retained history bound
---@return StepSourceRange[] bounded whole-range query plan
local function buildPlan(candidate, sampleTime, horizonSeconds)
  -- Ranges the provider can no longer hold are sealed without a query:
  -- the credited high-water is kept and the loss is diagnosed. A day
  -- straddling the retention cutoff is sealed the same way: only part of
  -- it could still be read, so its coverage cannot be assumed complete.
  local cutoff = sampleTime - horizonSeconds
  while candidate.sealedBoundary < cutoff do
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
    self:_abortBatch("step query could not start")
    return false
  end
  local ok, accepted = pcall(function()
    return walker:beginQuery(requestId, range.start * 1000, range.finish * 1000)
  end)
  if not ok or accepted ~= true then
    self:_abortBatch("step query could not start")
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
    return false
  end
  if self._draining and not self:_drainSuperseded() then
    return false
  end
  local candidate = copyLedger(ledger)
  local batch = {
    generation = self._generation,
    sampleTime = sampleTime,
    candidate = candidate,
    plan = buildPlan(candidate, sampleTime, self._historyHorizonSeconds),
    nextIndex = 1,
    awaiting = nil,
    okCount = 0,
    errorCount = 0,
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
  -- A batch in which every read failed never becomes a fresh sample: the
  -- candidate (and its sampledAt advance) is discarded, the last
  -- published ledger stands, and the failure is diagnosed instead of
  -- presented as ready history.
  if batch.okCount == 0 and batch.errorCount > 0 then
    self._fault = "step query failed"
    self._lastBatchComplete = false
    -- Terminal failure of the batch ends a scheduled cutoff with it:
    -- the ordinary cadence owns any later retry, never an implicit
    -- immediate re-query loop behind a dead confirmation.
    self._commitRequestedAt = nil
    return
  end
  local candidate = batch.candidate
  candidate.sampledAt = math.max(candidate.sampledAt, batch.sampleTime)
  if self:_publish(candidate) then
    -- A batch with any recoverable range error still credits its valid
    -- ranges (passive reconciliation may use them), but it is not a
    -- complete observation and must not satisfy a transfer boundary.
    self._lastBatchComplete = batch.errorCount == 0
    if self._commitRequestedAt ~= nil and candidate.sampledAt < self._commitRequestedAt then
      -- The finished batch started before the boundary was requested:
      -- its sample cannot cover the cutoff, so run the follow-up batch
      -- the boundary scheduled instead of settling on stale credit. A
      -- follow-up that cannot even start is terminal for the cutoff.
      if not self:_startBatch() then
        self._commitRequestedAt = nil
      end
    elseif self._commitRequestedAt ~= nil then
      self._commitRequestedAt = nil
    end
  else
    self._commitRequestedAt = nil
  end
end

---@param fault string?
function StepSource:_abortBatch(fault)
  self._fault = fault or "step query failed"
  -- An aborted batch proved nothing about the ranges it covered:
  -- the last published ledger stands, but it is not a complete
  -- observation until a clean batch completes in this process.
  self._lastBatchComplete = false
  self._commitRequestedAt = nil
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
  -- The native adapter is the only unit/status authority: responses must
  -- already be integer-millisecond envelopes. Alternate field names or
  -- magnitude-guessed units are malformed input, not supported variants.
  if response.malformed == true then
    self:_abortBatch("malformed step query response")
    return
  end
  local startMs = response.startMs
  local endMs = response.endMs
  if type(startMs) ~= "number" or type(endMs) ~= "number" then
    self:_abortBatch("malformed step query response")
    return
  end
  if tostring(response.requestId) ~= tostring(awaiting.requestId) then
    self:_abortBatch()
    return
  end
  if startMs ~= awaiting.start * 1000 or endMs ~= awaiting.finish * 1000 then
    self:_abortBatch("malformed step query response")
    return
  end
  local candidate = batch.candidate
  if response.status == "error" then
    batch.errorCount = batch.errorCount + 1
    -- A provider error on a well-formed envelope skips only this range:
    -- keep its prior high-water untouched and unsealed, and continue
    -- with the next range so the batch still publishes the valid credit.
    -- The next refresh retries the still-open range, so a recoverable
    -- read failure is NOT permanent history loss: the durable gap bit
    -- is set only when the range is known unrecoverable (aged out past
    -- the provider horizon and sealed as-is). (Malformed envelopes and
    -- bad counts on an "ok" response abort above/in the ok branch.)
    local dayEnd = awaiting.day + DAY_SECONDS
    local agedOut = awaiting.finish == dayEnd and dayEnd <= batch.sampleTime - self._historyHorizonSeconds
    if agedOut and awaiting.day == candidate.sealedBoundary then
      candidate.sealedTotal = candidate.sealedTotal + (candidate.ranges[awaiting.day] or 0)
      candidate.ranges[awaiting.day] = nil
      candidate.sealedBoundary = dayEnd
      candidate.historyGap = true
    elseif agedOut then
      candidate.historyGap = true
    end
  elseif response.status == "ok" then
    if not isNonnegativeInteger(response.count) then
      self:_abortBatch("malformed step query response")
      return
    end
    -- Credited ranges are forward-only high-water marks, so one
    -- absurd count would poison the ledger permanently. Reject
    -- counts no human cadence could produce over the UTC days the
    -- range touches (a generous five steps per second sustained
    -- around the clock) as malformed; the batch publishes nothing
    -- and the next refresh retries.
    local lastQueriedDay = math.floor((math.max(awaiting.finish, awaiting.start + 1) - 1) / DAY_SECONDS)
    local queriedDays = math.max(1, lastQueriedDay - awaiting.day + 1)
    if
      response.count --[[@as integer]]
      > queriedDays * DAY_SECONDS * MAX_STEPS_PER_SECOND
    then
      self:_abortBatch("malformed step query response")
      return
    end
    batch.okCount = batch.okCount + 1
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

---@param opts { storage: table<string, unknown>, nativeWalker: table<string, unknown>?, simulated: boolean?, now: fun(): integer?, historyHorizonDays: integer? }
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

  local horizonSeconds = MAX_QUERY_AGE_SECONDS
  local requestedHorizonDays = rawget(opts, "historyHorizonDays")
  if type(requestedHorizonDays) == "number" and requestedHorizonDays >= 1 then
    horizonSeconds = math.floor(requestedHorizonDays) * DAY_SECONDS
  elseif walker ~= nil and type(walker.historyHorizonDays) == "function" then
    local okHorizon, days = pcall(function()
      return walker:historyHorizonDays()
    end)
    if okHorizon and type(days) == "number" and days >= 1 then
      horizonSeconds = math.floor(days) * DAY_SECONDS
    end
  end
  local self = setmetatable({
    _publishedGeneration = 0,
    _lastBatchComplete = false,
    _commitRequestedAt = nil,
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
    _closed = false,
    _generation = 0,
    _nextRequestId = 0,
    _batch = nil,
    _draining = false,
    _optIn = false,
    _initializing = false,
    _nextInitAttemptAt = 0,
    _historyHorizonSeconds = horizonSeconds,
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
    self._optIn = true
    if self._ledger == nil and not self._ledgerInvalid then
      -- The zero ledger publishes through the same atomic path as every
      -- other sample before `ready` is exposed, so a departure at zero
      -- survives a restart before the first credit with one identity.
      local fresh = self:_freshLedger()
      if self:_publish(fresh) then
        self._status = "ready"
        self._lastAttemptAt = fresh.sampledAt
      else
        self._status = "error"
      end
    elseif self._ledger ~= nil then
      self._status = "ready"
    end
    -- Simulated publications are synchronous and complete by
    -- construction; a real source proves completeness only by
    -- finishing a clean batch in this process.
    if self._ledger ~= nil then
      self._lastBatchComplete = true
    end
  elseif walker ~= nil then
    self._status = self:_walkerStatus()
  end
  return self
end

-- Publishes the zero ledger for an opted-in stream with no durable
-- identity yet. Throttled after a failed write so the ordinary update
-- pump never spins on storage. Returns true when a ledger is published.
---@return boolean initialized
function StepSource:_tryInitialize()
  if self._ledger ~= nil then
    self._initializing = false
    return true
  end
  if self._now() < self._nextInitAttemptAt then
    return false
  end
  self._initializing = true
  local fresh = self:_freshLedger()
  if not self:_publish(fresh) then
    self._nextInitAttemptAt = self._now() + 5
    return false
  end
  self._ledgerInvalid = false
  self._initializing = false
  self._lastAttemptAt = fresh.sampledAt
  if self._simulated then
    self._lastBatchComplete = true
  end
  return true
end

---@return StepSnapshot detached snapshot of the last published ledger
function StepSource:snapshot()
  local ledger = self._ledger
  local status
  if self._simulated then
    status = ledger ~= nil and self._fault == nil and "ready" or "error"
  elseif self._ledgerInvalid and ledger == nil then
    status = "error"
  elseif ledger == nil then
    -- No durable identity exists yet, so the stream can never advertise
    -- ready. An authorized provider without a ledger and without an
    -- in-process opt-in is an actionable initialization state (the OS
    -- grant survived a restart that lost the pending write), never
    -- silent pending work: only an accepted opt-in whose initialization
    -- or retry is actually outstanding reports pending.
    if self._status == "ready" then
      status = self._optIn and "pending" or "permission_required"
    else
      status = self._status
    end
  elseif self._status ~= "ready" then
    status = self._status
  elseif self._fault ~= nil and self._batch == nil and not self._draining then
    status = "error"
  else
    status = "ready"
  end
  local dayStart = nil
  local daySteps = nil
  if ledger ~= nil then
    local sampleDay = dayStartOf(ledger.sampledAt)
    -- The daily projection names the UTC day of this same durable
    -- sample from its own ledger ranges; a day already sealed into the
    -- aggregate prefix has no recoverable same-day count, so no count
    -- is guessed for it.
    if sampleDay >= ledger.sealedBoundary then
      dayStart = sampleDay
      daySteps = ledger.ranges[sampleDay] or 0
    end
  end
  return {
    status = status,
    streamId = ledger ~= nil and ledger.streamId or nil,
    total = ledger ~= nil and totalOf(ledger) or nil,
    sampledAt = ledger ~= nil and ledger.sampledAt or nil,
    dayStart = dayStart,
    daySteps = daySteps,
    -- Only irreversible ledger loss (ranges sealed unread past the
    -- provider horizon) is a durable history gap. Transient read
    -- failures and clock rollback surface through status/complete and
    -- are never persisted as permanent loss.
    historyGap = ledger ~= nil and ledger.historyGap == true or false,
    simulated = self._simulated,
    pending = self._batch ~= nil or self._draining or self._initializing or status == "pending",
    generation = self._publishedGeneration,
    complete = self._lastBatchComplete,
  }
end

---@return string the mapped status after the explicit request
function StepSource:requestPermission()
  if self._closed then
    return "error"
  end
  if self._simulated then
    self._optIn = true
    if self._ledger == nil and self:_tryInitialize() then
      self._status = "ready"
    end
    return self._ledger ~= nil and self._fault == nil and "ready" or "error"
  end
  local walker = self._walker
  if walker == nil then
    self._status = "unavailable"
    return "unavailable"
  end
  self._optIn = true
  local ok, status = pcall(function()
    return walker:requestPermission()
  end)
  if not ok or type(status) ~= "string" or not KNOWN_STATUSES[status] then
    status = "error"
  end
  self:_adoptStatus(status)
  if status == "pending" then
    -- Authorization/subscription completes asynchronously; update()
    -- finishes the initialization when the provider reports ready.
    self._initializing = self._ledger == nil
    return "pending"
  end
  if status ~= "ready" then
    self._initializing = false
    return status
  end
  if self._ledger == nil then
    -- Explicit opt-in (or diagnosed reinitialization of an invalid stored
    -- ledger) issues the one durable stream identity. Nothing is adopted
    -- until the fresh ledger is published; a failed write stays pending
    -- for the throttled retry in update() instead of advertising ready.
    self._nextInitAttemptAt = 0
    if not self:_tryInitialize() then
      return "pending"
    end
  end
  if self._batch == nil then
    self:_startBatch()
  end
  return self:snapshot().status
end

-- Requests the fresh-observation boundary a confirmed transfer settles
-- against. The returned boundary names the published generation and the
-- cutoff instant; the observation satisfies it only when a later durable
-- publication covers the cutoff (sampledAt >= requestedAt) and that
-- batch read every planned range (complete). A batch already in flight
-- from before the cutoff cannot satisfy it: a follow-up batch is
-- scheduled (started by _finishBatch, or by update() after a drain) so
-- the boundary settles on a sample that provably postdates the confirm.
-- A diagnosed terminal state fails the boundary immediately; the
-- simulated source is synchronous and satisfies its boundary at once
-- with the current frozen snapshot.
---@return StepCommitBoundary boundary
function StepSource:requestCommitBoundary()
  local now = self._now()
  if self._simulated then
    local snapshot = self:snapshot()
    return {
      generation = self._publishedGeneration,
      requestedAt = now,
      failed = snapshot.status ~= "ready",
      status = snapshot.status,
      snapshot = snapshot.status == "ready" and snapshot or nil,
    }
  end
  self:_adoptStatus(self:_walkerStatus())
  local boundary = {
    generation = self._publishedGeneration,
    requestedAt = now,
    failed = false,
    status = self._status,
  }
  if self._closed then
    boundary.failed = true
    boundary.status = "error"
    return boundary
  end
  if self._draining then
    if not self:_drainSuperseded() then
      -- A follow-up starts in update() once the drain completes.
      self._commitRequestedAt = now
      return boundary
    end
  end
  if self._status == "pending" then
    -- Authorization/subscription is completing asynchronously; the
    -- boundary stays open and update() starts the satisfying batch
    -- under the scheduled cutoff once the provider reports ready.
    self._commitRequestedAt = now
    return boundary
  end
  if self._status ~= "ready" then
    boundary.failed = true
    return boundary
  end
  if self._ledger == nil then
    if self._optIn then
      self:_tryInitialize()
    end
    if self._ledger == nil then
      if self._optIn then
        self._commitRequestedAt = now
      else
        -- No accepted opt-in in this process: no observation can be
        -- scheduled, so the boundary fails now instead of waiting on
        -- an initialization update() will never perform.
        boundary.failed = true
        boundary.status = self:snapshot().status
      end
      return boundary
    end
  end
  local batch = self._batch
  if batch ~= nil then
    if batch.sampleTime < now then
      self._commitRequestedAt = now
    end
    return boundary
  end
  if not self:_startBatch() then
    -- Synchronous rejection (clock rollback, a refused query start): no
    -- batch is running and none will cover this cutoff.
    self._commitRequestedAt = nil
    boundary.failed = true
    boundary.status = self:snapshot().status
  end
  return boundary
end

-- Cancels a scheduled commit cutoff whose confirmation is gone
-- (backed out, timed out, or closed). An in-flight batch still
-- finishes and publishes its credit, but no follow-up batch is
-- started for the dead request; the ordinary cadence resumes.
function StepSource:cancelCommitBoundary()
  self._commitRequestedAt = nil
end

---@return boolean a refresh batch is in flight or was started
function StepSource:refresh()
  if self._closed or self._simulated then
    return false
  end
  self:_adoptStatus(self:_walkerStatus())
  if self._draining then
    if not self:_drainSuperseded() then
      return true
    end
  end
  if self._status == "ready" and self._ledger == nil and self._optIn then
    self:_tryInitialize()
  end
  if self._status ~= "ready" or self._ledger == nil then
    return self._initializing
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
  if self._draining then
    -- A superseded completion must leave the native slot whatever the
    -- current authorization state is, or regranting can never recover
    -- in this process.
    self:_drainSuperseded()
    if self._draining then
      return
    end
  end
  if self._ledger == nil and self._optIn and self._status == "ready" then
    -- The asynchronous completion of an earlier permission request:
    -- publish the durable zero ledger, then take the first sample.
    if self:_tryInitialize() and self._batch == nil then
      self:_startBatch()
    end
    return
  end
  if self._commitRequestedAt ~= nil and self._status == "ready" and self._ledger ~= nil and self._batch == nil then
    -- A commit boundary scheduled while draining or pending: start its
    -- satisfying batch now regardless of the ordinary refresh cadence.
    if self:_startBatch() then
      return
    end
    self._commitRequestedAt = nil
    return
  end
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
  local published = self:_publish(candidate)
  if published then
    self._ledgerInvalid = false
    self._lastBatchComplete = true
  end
  return published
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
