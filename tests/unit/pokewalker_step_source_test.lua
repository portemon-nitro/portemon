-- Installation step ledger: asynchronous historical counts are credited once
-- per UTC-day range, survive correction, rollover, restart, sealing, and
-- expired history, and never publish past a failed durable write. Headless:
-- an in-memory save backend, a scripted native walker, and a controllable
-- clock stand in for the device store, the OS pedometer, and wall time.

local Assert = require("tests.support.Assert")
local FakeCache = require("tests.support.FakeCache")
local SaveFs = require("libs.storage.src.SaveFs")

local T = {}

local DAY_SECONDS = 86400
local JAN1_UTC = 1704067200

local function stepSourceModule()
  local ok, module = pcall(require, "app.src.pokewalker.StepSource")
  Assert.isTrue(
    ok,
    "the installation step source must publish durable step snapshots: " .. tostring(module)
  )
  return module
end

local function dayStart(index)
  return JAN1_UTC + index * DAY_SECONDS
end

local function toMillis(value)
  if value < 100000000000 then
    return value * 1000
  end
  return value
end

-- Scripted post-mapping native walker. Counts are the aggregate steps the OS
-- reports for the exact queried range: whole UTC-day totals from the script,
-- refused once a range has aged out of the provider retention window.
local function fakeNativeWalker(dayTotals, nowSeconds, retentionSeconds, failingDays)
  local calls = { status = 0, requestPermission = 0, beginQuery = 0, pollQuery = 0 }
  local pending = nil
  local walker = { calls = calls }
  local function countFor(startMs, endMs)
    local firstDay = math.floor(startMs / (DAY_SECONDS * 1000))
    local lastDay = math.floor(math.max(startMs, endMs - 1) / (DAY_SECONDS * 1000))
    local total = 0
    for day = firstDay, lastDay do
      total = total + (dayTotals[day] or 0)
    end
    return total
  end
  function walker:status()
    calls.status = calls.status + 1
    return "ready"
  end
  function walker:requestPermission()
    calls.requestPermission = calls.requestPermission + 1
    return "ready"
  end
  function walker:beginQuery(requestId, startMs, endMs)
    calls.beginQuery = calls.beginQuery + 1
    local start = toMillis(startMs)
    local finish = toMillis(endMs)
    local horizon = nowSeconds() * 1000 - retentionSeconds * 1000
    local failing = false
    if failingDays ~= nil then
      local firstDay = math.floor(startMs / (DAY_SECONDS * 1000))
      local lastDay = math.floor(math.max(startMs, endMs - 1) / (DAY_SECONDS * 1000))
      for day = firstDay, lastDay do
        if failingDays[day] then
          failing = true
        end
      end
    end
    if failing then
      pending = {
        requestId = requestId,
        startMs = startMs,
        endMs = endMs,
        status = "error",
        error = "range unavailable from provider",
      }
    elseif finish <= horizon then
      pending = {
        requestId = requestId,
        startMs = startMs,
        endMs = endMs,
        status = "error",
        error = "range expired from provider history",
      }
    else
      pending = {
        requestId = requestId,
        startMs = startMs,
        endMs = endMs,
        status = "ok",
        count = countFor(start, finish),
      }
    end
    return true
  end
  function walker:pollQuery()
    calls.pollQuery = calls.pollQuery + 1
    local response = pending
    pending = nil
    return response
  end
  function walker:hasPending()
    return pending ~= nil
  end
  return walker
end

local function controllableBackend()
  local backend = FakeCache.new()
  local control = { failWrites = false }
  local realWrite = backend.write
  local realReplace = backend.replace
  backend.write = function(self, path, data)
    if control.failWrites then
      return false
    end
    return realWrite(self, path, data)
  end
  backend.replace = function(self, source, destination)
    if control.failWrites then
      return false
    end
    return realReplace(self, source, destination)
  end
  return backend, control
end

local function openSource(backend, walker, nowSeconds, simulated)
  return stepSourceModule().new({
    storage = SaveFs.global(backend),
    nativeWalker = walker,
    simulated = simulated or false,
    now = nowSeconds,
  })
end

-- Explicit refresh batches are driven to idle on the main thread: begin a
-- batch, then pump update until the native side has nothing outstanding.
local function settle(source, walker)
  source:refresh()
  for _ = 1, 256 do
    source:update()
    if walker ~= nil and not walker:hasPending() then
      break
    end
  end
  source:update()
end

function T.historical_ranges_are_credited_once_across_correction_rollover_restart_and_expiry()
  local now = dayStart(0) + 12 * 3600
  local function nowSeconds()
    return now
  end
  local dayTotals = { [dayStart(0) / DAY_SECONDS] = 100 }
  local walker = fakeNativeWalker(dayTotals, nowSeconds, 10 * DAY_SECONDS)
  local backend, control = controllableBackend()

  local source = openSource(backend, walker, nowSeconds)
  source:requestPermission()
  settle(source, walker)
  local snapshot = source:snapshot()
  Assert.equal(snapshot.status, "ready", "an authorized active source reports ready")
  Assert.equal(snapshot.simulated, false, "the real stream is not simulated")
  Assert.notNil(snapshot.streamId, "initialization issues one durable stream identity")
  Assert.equal(snapshot.total, 100, "the first historical range credits its reported count")
  Assert.equal(type(snapshot.sampledAt), "number", "a published sample carries its observation time")
  local streamId = snapshot.streamId

  snapshot.total = 9999
  Assert.equal(source:snapshot().total, 100, "snapshots are detached from caller mutation")

  settle(source, walker)
  Assert.equal(source:snapshot().total, 100, "the same reported range is credited once, never summed twice")

  dayTotals[dayStart(0) / DAY_SECONDS] = 95
  settle(source, walker)
  Assert.equal(source:snapshot().total, 100, "a downward provider correction never removes credited steps")

  dayTotals[dayStart(0) / DAY_SECONDS] = 130
  settle(source, walker)
  Assert.equal(source:snapshot().total, 130, "the range high-water mark advances to the corrected total")

  now = dayStart(1) + 6 * 3600
  dayTotals[dayStart(1) / DAY_SECONDS] = 20
  settle(source, walker)
  Assert.equal(source:snapshot().total, 150, "crossing UTC midnight credits the new day without recounting the old")

  source:close()
  local restarted = openSource(backend, walker, nowSeconds)
  Assert.equal(restarted:snapshot().total, 150, "the durable ledger republishes its last known total after restart")
  Assert.equal(restarted:snapshot().streamId, streamId, "restart keeps the same stream identity")

  dayTotals[dayStart(0) / DAY_SECONDS] = 140
  settle(restarted, walker)
  Assert.equal(restarted:snapshot().total, 160, "a late report for the previous day credits only its new delta")
  settle(restarted, walker)
  Assert.equal(restarted:snapshot().total, 160, "the late delta is credited exactly once")

  now = dayStart(2) + 12 * 3600
  dayTotals[dayStart(2) / DAY_SECONDS] = 5
  settle(restarted, walker)
  Assert.equal(restarted:snapshot().total, 165, "sealing finished ranges preserves the published total")

  now = dayStart(12) + 6 * 3600
  dayTotals[dayStart(12) / DAY_SECONDS] = 7
  settle(restarted, walker)
  local expired = restarted:snapshot()
  Assert.equal(expired.total, 172, "expired history retains every credited step and continues with available ranges")
  Assert.isTrue(expired.historyGap == true, "unavailable aged-out history is diagnosed as a gap, not silently dropped")

  dayTotals[dayStart(12) / DAY_SECONDS] = 17
  control.failWrites = true
  settle(restarted, walker)
  Assert.equal(restarted:snapshot().total, 172, "a failed ledger write never publishes the new total")
  Assert.equal(restarted:snapshot().streamId, streamId, "a failed write keeps the same stream identity")
  control.failWrites = false
  settle(restarted, walker)
  Assert.equal(restarted:snapshot().total, 182, "the next successful publication credits the withheld delta")
  Assert.equal(restarted:snapshot().status, "ready", "the source recovers after a failed publication")
  restarted:close()
end

function T.errored_middle_range_publishes_later_ranges_and_retries_on_recovery()
  local dayOne = dayStart(0) / DAY_SECONDS
  local dayTwo = dayStart(1) / DAY_SECONDS
  local dayThree = dayStart(2) / DAY_SECONDS
  local now = dayStart(0) + 12 * 3600
  local function nowSeconds()
    return now
  end
  local dayTotals = { [dayOne] = 100 }
  local failingDays = {}
  local walker = fakeNativeWalker(dayTotals, nowSeconds, 10 * DAY_SECONDS, failingDays)
  local source = openSource(FakeCache.new(), walker, nowSeconds)
  source:requestPermission()
  settle(source, walker)
  Assert.equal(source:snapshot().total, 100, "setup credits the first day")

  now = dayStart(1) + 12 * 3600
  dayTotals[dayTwo] = 30
  settle(source, walker)
  Assert.equal(source:snapshot().total, 130, "setup credits the second day high-water")

  now = dayStart(2) + 12 * 3600
  dayTotals[dayTwo] = 50
  dayTotals[dayThree] = 70
  failingDays[dayTwo] = true
  settle(source, walker)
  local afterError = source:snapshot()
  Assert.equal(afterError.status, "ready", "one provider error does not fault the whole refresh")
  Assert.equal(afterError.total, 200, "the errored range keeps its prior high-water while later ranges publish")
  Assert.isTrue(afterError.historyGap == true, "the errored range is diagnosed as a gap")

  failingDays[dayTwo] = nil
  settle(source, walker)
  Assert.equal(
    source:snapshot().total,
    220,
    "the next refresh retries the still-open range and credits only its new delta"
  )
  source:close()
end

function T.clock_rollback_freezes_crediting_until_time_progresses_again()
  local now = dayStart(0) + 12 * 3600
  local function nowSeconds()
    return now
  end
  local dayTotals = { [dayStart(0) / DAY_SECONDS] = 100 }
  local walker = fakeNativeWalker(dayTotals, nowSeconds, 10 * DAY_SECONDS)
  local source = openSource(FakeCache.new(), walker, nowSeconds)
  source:requestPermission()
  settle(source, walker)
  Assert.equal(source:snapshot().total, 100, "setup credits the opening range")

  now = now - 3600
  dayTotals[dayStart(0) / DAY_SECONDS] = 150
  settle(source, walker)
  Assert.equal(source:snapshot().total, 100, "clock rollback never credits from a rewound observation")

  now = dayStart(0) + 13 * 3600
  settle(source, walker)
  Assert.equal(source:snapshot().total, 150, "forward progression resumes crediting from the preserved high-water mark")
  source:close()
end

function T.simulated_stream_is_isolated_from_the_real_stream_and_survives_restart()
  local now = dayStart(0) + 12 * 3600
  local function nowSeconds()
    return now
  end
  local dayTotals = { [dayStart(0) / DAY_SECONDS] = 40 }
  local walker = fakeNativeWalker(dayTotals, nowSeconds, 10 * DAY_SECONDS)
  local backend = FakeCache.new()

  local real = openSource(backend, walker, nowSeconds)
  real:requestPermission()
  settle(real, walker)
  Assert.equal(real:snapshot().total, 40, "setup credits the real stream")
  local realId = real:snapshot().streamId

  local simulated = openSource(backend, nil, nowSeconds, true)
  simulated:addDebugStep()
  simulated:addDebugStep()
  simulated:addDebugStep()
  local fakeSnapshot = simulated:snapshot()
  Assert.equal(fakeSnapshot.simulated, true, "the development stream identifies itself as simulated")
  Assert.equal(fakeSnapshot.total, 3, "each debug step credits exactly one simulated step")
  Assert.notNil(fakeSnapshot.streamId, "the simulated stream has its own identity")
  Assert.isTrue(fakeSnapshot.streamId ~= realId, "simulated and real streams never share an identity")
  Assert.equal(real:snapshot().total, 40, "simulated steps never leak into the real stream")
  simulated:close()

  local reopened = openSource(backend, nil, nowSeconds, true)
  Assert.equal(reopened:snapshot().total, 3, "the simulated total persists across source replacement")
  Assert.equal(reopened:snapshot().streamId, fakeSnapshot.streamId, "the simulated identity persists")
  reopened:close()
  real:close()
end

function T.simulated_snapshot_exposes_identity_and_zero_before_first_credit()
  local function nowSeconds()
    return dayStart(0) + 12 * 3600
  end
  local backend = FakeCache.new()
  local simulated = openSource(backend, nil, nowSeconds, true)
  local initial = simulated:snapshot()
  Assert.equal(initial.status, "ready", "the simulated stream is ready from construction")
  Assert.notNil(initial.streamId, "the simulated stream has an in-memory identity before any credit")
  Assert.equal(initial.total, 0, "the simulated stream exposes total zero before its first credit")
  Assert.equal(simulated:snapshot().streamId, initial.streamId, "the in-memory identity is stable within the process")
  Assert.isNil(next(backend.files), "no durable simulated ledger exists before the first credit")

  simulated:addDebugStep()
  local credited = simulated:snapshot()
  Assert.equal(credited.total, 1, "the first credit advances the exposed total by one")
  Assert.equal(credited.streamId, initial.streamId, "the first credit keeps the in-memory identity")
  simulated:close()

  local reopened = openSource(backend, nil, nowSeconds, true)
  Assert.equal(reopened:snapshot().total, 1, "the first credit made the simulated stream durable")
  Assert.equal(reopened:snapshot().streamId, initial.streamId, "the durable identity matches the in-memory one")
  reopened:close()
end

function T.unavailable_provider_never_queries_or_initializes_a_stream()
  local calls = { beginQuery = 0 }
  local walker = {}
  function walker:status()
    return "unavailable"
  end
  function walker:requestPermission()
    return "unavailable"
  end
  function walker:beginQuery()
    calls.beginQuery = calls.beginQuery + 1
    return true
  end
  function walker:pollQuery()
    return nil
  end
  local function nowSeconds()
    return dayStart(0) + 3600
  end
  local source = openSource(FakeCache.new(), walker, nowSeconds)
  local initial = source:snapshot()
  Assert.equal(initial.status, "unavailable", "an unavailable provider reports unavailable")
  Assert.isNil(initial.total, "no stream exists before a successful opt-in")
  Assert.isNil(initial.streamId, "no identity is issued before a successful opt-in")
  source:refresh()
  source:update()
  Assert.equal(source:requestPermission(), "unavailable", "opt-in against an unavailable provider stays unavailable")
  source:refresh()
  source:update()
  Assert.equal(calls.beginQuery, 0, "an unavailable provider is never queried")
  Assert.isNil(source:snapshot().total, "an unavailable provider never manufactures a total")
  source:close()
end

function T.mismatched_and_malformed_responses_never_publish()
  local walker = { mode = "mismatch", count = 50 }
  local pending = nil
  function walker:status()
    return "ready"
  end
  function walker:requestPermission()
    return "ready"
  end
  function walker:beginQuery(requestId, startMs, endMs)
    local response = {
      requestId = requestId,
      startMs = startMs,
      endMs = endMs,
      status = "ok",
      count = self.count,
    }
    if self.mode == "mismatch" then
      response.requestId = tostring(requestId) .. "-stale"
    elseif self.mode == "range" then
      response.endMs = endMs + 1000
    elseif self.mode == "float" then
      response.count = 12.5
    elseif self.mode == "negative" then
      response.count = -3
    end
    pending = response
    return true
  end
  function walker:pollQuery()
    local response = pending
    pending = nil
    return response
  end
  function walker:hasPending()
    return pending ~= nil
  end
  local function nowSeconds()
    return dayStart(0) + 12 * 3600
  end
  local source = openSource(FakeCache.new(), walker, nowSeconds)
  source:requestPermission()
  Assert.isTrue(walker:hasPending(), "setup holds the first query in flight")
  settle(source, walker)
  Assert.equal(source:snapshot().total, 0, "a response for another request never publishes")
  Assert.equal(source:snapshot().status, "error", "a mismatched response is a diagnosed error")
  local streamId = source:snapshot().streamId
  Assert.notNil(streamId, "opt-in issued the stream identity before the bad response")

  walker.mode = "range"
  settle(source, walker)
  Assert.equal(source:snapshot().total, 0, "a response for another range never publishes")

  walker.mode = "float"
  settle(source, walker)
  Assert.equal(source:snapshot().total, 0, "a fractional step count never publishes")

  walker.mode = "negative"
  settle(source, walker)
  Assert.equal(source:snapshot().total, 0, "a negative step count never publishes")
  Assert.equal(source:snapshot().streamId, streamId, "rejected responses keep the stream identity")

  walker.mode = "ok"
  settle(source, walker)
  Assert.equal(source:snapshot().total, 50, "a well-formed response credits exactly its count")
  Assert.equal(source:snapshot().status, "ready", "the source recovers after rejected responses")
  source:close()
end

function T.real_source_never_reads_the_simulated_ledger()
  local function nowSeconds()
    return dayStart(0) + 12 * 3600
  end
  local backend = FakeCache.new()
  local simulated = openSource(backend, nil, nowSeconds, true)
  for _ = 1, 5 do
    simulated:addDebugStep()
  end
  local simulatedId = simulated:snapshot().streamId
  simulated:close()

  local walker = fakeNativeWalker({}, nowSeconds, 10 * DAY_SECONDS)
  local real = openSource(backend, walker, nowSeconds)
  Assert.isNil(real:snapshot().total, "the real stream does not adopt the simulated total")
  real:requestPermission()
  settle(real, walker)
  Assert.equal(real:snapshot().total, 0, "the real stream starts from its own provider answer, not the simulated file")
  Assert.isTrue(real:snapshot().streamId ~= simulatedId, "the real stream never reuses the simulated identity")
  real:close()
end

return { tests = T }
