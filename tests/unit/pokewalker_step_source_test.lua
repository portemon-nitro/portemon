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
  Assert.isTrue(ok, "the installation step source must publish durable step snapshots: " .. tostring(module))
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

-- A single absurd provider count must never poison the durable
-- high-water ledger: credited ranges only ever move forward, so an
-- unbounded count would inflate every downstream total forever.
function T.absurd_provider_counts_never_publish_and_recover_cleanly()
  local now = dayStart(0) + 12 * 3600
  local function nowSeconds()
    return now
  end
  local dayTotals = { [dayStart(0) / DAY_SECONDS] = 1000000000 }
  local walker = fakeNativeWalker(dayTotals, nowSeconds, 10 * DAY_SECONDS)
  local backend = controllableBackend()

  local source = openSource(backend, walker, nowSeconds)
  source:requestPermission()
  settle(source, walker)
  Assert.equal(source:snapshot().total, 0, "an absurd one-day count publishes nothing")

  dayTotals[dayStart(0) / DAY_SECONDS] = 100
  now = now + 50
  settle(source, walker)
  Assert.equal(source:snapshot().total, 100, "a well-formed count after the absurd one credits exactly")
  source:close()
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
  Assert.isTrue(
    afterError.complete == false,
    "a partial batch is exposed as incomplete, never as a fresh complete sample"
  )
  Assert.isTrue(afterError.historyGap ~= true, "a recoverable read error is not permanent history loss")

  failingDays[dayTwo] = nil
  settle(source, walker)
  Assert.equal(
    source:snapshot().total,
    220,
    "the next refresh retries the still-open range and credits only its new delta"
  )
  Assert.isTrue(source:snapshot().complete == true, "the successful retry is a complete observation again")
  Assert.isTrue(source:snapshot().historyGap ~= true, "retry recovery clears without leaving a permanent gap")
  source:close()
end

function T.commit_boundary_needs_a_covering_complete_publication()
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

  -- A batch started before the confirm cannot satisfy its boundary:
  -- the boundary schedules a follow-up covering its cutoff instead.
  Assert.isTrue(source:refresh(), "setup starts a pre-confirm batch")
  now = now + 3600
  dayTotals[dayStart(0) / DAY_SECONDS] = 150
  local boundary = source:requestCommitBoundary()
  Assert.equal(boundary.failed, false, "the boundary opens while the older batch is in flight")
  Assert.equal(boundary.requestedAt, now, "the boundary cutoff is the confirm instant")
  settle(source, walker)
  local settled = source:snapshot()
  Assert.isTrue(settled.generation > boundary.generation, "a later publication lands after the boundary")
  Assert.isTrue(settled.sampledAt >= boundary.requestedAt, "the satisfying publication covers the cutoff")
  Assert.isTrue(settled.complete == true, "the satisfying publication is complete")
  Assert.equal(settled.total, 150, "the follow-up credits the pre-confirm steps to the baseline, not the stroll")

  -- A same-total fresh batch is perfectly valid when it provably
  -- postdates the confirm.
  now = now + 600
  local sameTotal = source:requestCommitBoundary()
  settle(source, walker)
  local fresh = source:snapshot()
  Assert.isTrue(fresh.generation > sameTotal.generation, "the same-total batch publishes a new generation")
  Assert.isTrue(fresh.sampledAt >= sameTotal.requestedAt, "and covers its cutoff")
  Assert.equal(fresh.total, 150, "with no new steps the total is unchanged")
  source:close()
end

function T.commit_boundary_rejects_a_partial_publication()
  local now = dayStart(0) + 12 * 3600
  local function nowSeconds()
    return now
  end
  local dayOne = dayStart(0) / DAY_SECONDS
  local dayTwo = dayStart(1) / DAY_SECONDS
  local failingDays = {}
  local dayTotals = { [dayOne] = 100 }
  local walker = fakeNativeWalker(dayTotals, nowSeconds, 10 * DAY_SECONDS, failingDays)
  local source = openSource(FakeCache.new(), walker, nowSeconds)
  source:requestPermission()
  settle(source, walker)
  now = dayStart(1) + 12 * 3600
  dayTotals[dayTwo] = 40
  settle(source, walker)
  Assert.equal(source:snapshot().total, 140, "setup credits two ranges")

  now = dayStart(1) + 13 * 3600
  failingDays[dayOne] = true
  local boundary = source:requestCommitBoundary()
  settle(source, walker)
  local partial = source:snapshot()
  Assert.isTrue(partial.generation > boundary.generation, "the partial batch still publishes its valid credit")
  Assert.isTrue(partial.complete == false, "but it is incomplete, so it cannot satisfy the boundary")
  Assert.isTrue(partial.historyGap ~= true, "the failed range stays recoverable, not a permanent gap")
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

function T.simulated_zero_ledger_is_durable_before_first_credit()
  local function nowSeconds()
    return dayStart(0) + 12 * 3600
  end
  local backend = FakeCache.new()
  local simulated = openSource(backend, nil, nowSeconds, true)
  local initial = simulated:snapshot()
  Assert.equal(initial.status, "ready", "the simulated stream is ready from construction")
  Assert.notNil(initial.streamId, "the simulated stream exposes its durable identity")
  Assert.equal(initial.total, 0, "the simulated stream exposes total zero before its first credit")
  Assert.equal(simulated:snapshot().streamId, initial.streamId, "the identity is stable within the process")
  Assert.isTrue(next(backend.files) ~= nil, "the zero ledger is published before ready is exposed")
  simulated:close()

  -- Departing at zero and restarting before any Insert keeps one stream:
  -- the first credit after relaunch lands on the same identity.
  local reopened = openSource(backend, nil, nowSeconds, true)
  Assert.equal(reopened:snapshot().streamId, initial.streamId, "restart before any credit keeps the zero identity")
  Assert.equal(reopened:snapshot().total, 0, "restart before any credit keeps total zero")
  reopened:addDebugStep()
  local credited = reopened:snapshot()
  Assert.equal(credited.total, 1, "the first credit after restart advances the exposed total by one")
  Assert.equal(credited.streamId, initial.streamId, "the first credit keeps the durable identity")
  reopened:close()
end

function T.async_permission_grant_initializes_once_ready_without_a_second_prompt()
  local now = dayStart(0) + 12 * 3600
  local function nowSeconds()
    return now
  end
  local granted = false
  local walker = {}
  function walker:status()
    return granted and "ready" or "pending"
  end
  function walker:requestPermission()
    return granted and "ready" or "pending"
  end
  local pendingQuery = nil
  function walker:beginQuery(requestId, startMs, endMs)
    pendingQuery = { requestId = requestId, startMs = startMs, endMs = endMs, status = "ok", count = 0 }
    return true
  end
  function walker:pollQuery()
    local response = pendingQuery
    pendingQuery = nil
    return response
  end
  local source = openSource(FakeCache.new(), walker, nowSeconds)
  Assert.equal(source:snapshot().status, "pending", "an uninitialized authorized stream never advertises ready")
  Assert.isNil(source:snapshot().streamId, "no identity is exposed before the durable publication")
  Assert.equal(source:requestPermission(), "pending", "the request stays pending while authorization completes")
  source:update()
  Assert.equal(source:snapshot().status, "pending", "update before the grant publishes nothing")
  granted = true
  source:update()
  source:update()
  local ready = source:snapshot()
  Assert.equal(ready.status, "ready", "the completed grant publishes the zero ledger and becomes ready")
  Assert.notNil(ready.streamId, "the initialized stream carries its identity")
  Assert.equal(ready.total, 0, "the initialized stream starts at zero")
  source:close()
end

function T.revoked_query_completion_drains_before_a_new_batch_starts()
  local now = dayStart(0) + 12 * 3600
  local function nowSeconds()
    return now
  end
  local dayTotals = { [dayStart(0) / DAY_SECONDS] = 10 }
  local walker = fakeNativeWalker(dayTotals, nowSeconds, 10 * DAY_SECONDS)
  local source = openSource(FakeCache.new(), walker, nowSeconds)
  source:requestPermission()
  settle(source, walker)
  Assert.equal(source:snapshot().total, 10, "setup credits the opening range")

  -- Start a refresh, then revoke before its completion is polled: the
  -- abandoned completion lands in the single native slot afterwards.
  Assert.isTrue(source:refresh(), "a refresh batch starts")
  local realStatus = walker.status
  walker.status = function()
    return "denied"
  end
  source:update()
  walker.status = realStatus
  dayTotals[dayStart(0) / DAY_SECONDS] = 25
  settle(source, walker)
  Assert.equal(source:snapshot().total, 25, "regranting publishes a fresh sample in the same process")
  source:close()
end

function T.wholly_failed_batch_never_advances_freshness()
  local now = dayStart(0) + 12 * 3600
  local function nowSeconds()
    return now
  end
  local dayTotals = { [dayStart(0) / DAY_SECONDS] = 10 }
  local failingDays = { [dayStart(0) / DAY_SECONDS] = true }
  local walker = fakeNativeWalker(dayTotals, nowSeconds, 10 * DAY_SECONDS, failingDays)
  local source = openSource(FakeCache.new(), walker, nowSeconds)
  source:requestPermission()
  settle(source, walker)
  local failed = source:snapshot()
  Assert.equal(
    failed.status,
    "error",
    "a wholly failed first read is diagnosed, never presented as a fresh ready sample"
  )
  Assert.isTrue(failed.historyGap ~= true, "a transient wholly failed read is not permanent history loss")
  failingDays[dayStart(0) / DAY_SECONDS] = nil
  settle(source, walker)
  Assert.equal(source:snapshot().status, "ready", "the source recovers when a later read succeeds")
  Assert.equal(source:snapshot().total, 10, "recovery credits the range exactly once")
  source:close()
end

function T.authorized_source_without_a_ledger_reports_actionable_initialization()
  local function nowSeconds()
    return dayStart(0) + 12 * 3600
  end
  local walker = fakeNativeWalker({}, nowSeconds, 10 * DAY_SECONDS)
  local source = openSource(FakeCache.new(), walker, nowSeconds)
  -- The OS grant survived a restart that lost the pending ledger
  -- write: ready provider, no ledger, no in-process opt-in. That is
  -- an actionable initialization state, never silent pending work.
  local initial = source:snapshot()
  Assert.equal(
    initial.status,
    "permission_required",
    "an authorized source with no opt-in reports the actionable state"
  )
  Assert.isTrue(initial.pending ~= true, "no initialization work is outstanding before the opt-in")
  Assert.isNil(initial.streamId, "no identity exists before the initialization publishes")
  local boundary = source:requestCommitBoundary()
  Assert.isTrue(boundary.failed, "no observation can be scheduled without an opt-in")
  Assert.equal(source:requestPermission(), "ready", "the explicit initialization action publishes the zero ledger")
  settle(source, walker)
  local ready = source:snapshot()
  Assert.equal(ready.status, "ready", "initialization completes through the permission action")
  Assert.notNil(ready.streamId, "one durable stream identity is issued")
  Assert.equal(ready.total, 0, "the initialized stream starts at zero, crediting no pre-opt-in history")
  source:close()
end

function T.failed_or_cancelled_boundary_never_retries_off_cadence()
  local now = dayStart(0) + 12 * 3600
  local function nowSeconds()
    return now
  end
  local dayTotals = { [dayStart(0) / DAY_SECONDS] = 10 }
  local failingDays = {}
  local walker = fakeNativeWalker(dayTotals, nowSeconds, 10 * DAY_SECONDS, failingDays)
  local source = openSource(FakeCache.new(), walker, nowSeconds)
  source:requestPermission()
  settle(source, walker)
  Assert.equal(source:snapshot().total, 10, "setup credits the opening range")

  -- A pre-confirm batch is in flight when the boundary is requested;
  -- every follow-up range then fails. The scheduled cutoff must die
  -- with the failed batch instead of re-querying every update.
  Assert.isTrue(source:refresh(), "setup starts the pre-confirm batch")
  now = now + 10
  failingDays[dayStart(0) / DAY_SECONDS] = true
  local boundary = source:requestCommitBoundary()
  Assert.isFalse(boundary.failed, "the boundary opens while the older batch is in flight")
  settle(source, walker)
  local queriesAfterFailure = walker.calls.beginQuery
  for _ = 1, 20 do
    source:update()
  end
  Assert.equal(walker.calls.beginQuery, queriesAfterFailure, "a terminally failed boundary starts no off-cadence retry")
  now = now + 50
  source:update()
  Assert.isTrue(walker.calls.beginQuery > queriesAfterFailure, "the ordinary cadence resumes the periodic owner")
  settle(source, walker)

  -- Cancelling a scheduled cutoff lets the in-flight batch publish
  -- its credit but starts no follow-up for the dead request.
  failingDays[dayStart(0) / DAY_SECONDS] = nil
  dayTotals[dayStart(0) / DAY_SECONDS] = 25
  settle(source, walker)
  Assert.equal(source:snapshot().total, 25, "recovery credits the range exactly once")
  dayTotals[dayStart(0) / DAY_SECONDS] = 40
  Assert.isTrue(source:refresh(), "setup starts another pre-confirm batch")
  local batchStart = now
  now = now + 10
  source:requestCommitBoundary()
  source:cancelCommitBoundary()
  settle(source, walker)
  local queriesAfterCancel = walker.calls.beginQuery
  for _ = 1, 20 do
    source:update()
  end
  Assert.equal(walker.calls.beginQuery, queriesAfterCancel, "a cancelled boundary starts no follow-up batch")
  Assert.equal(source:snapshot().sampledAt, batchStart, "the in-flight batch still publishes its own sample")
  Assert.equal(source:snapshot().total, 40, "the in-flight batch credit is kept")
  source:close()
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

-- An aborted batch (a malformed or mismatched response) never
-- presented as a complete observation, and completeness is not
-- persisted: a restarted source has proved no batch yet.
function T.aborted_batch_is_exposed_as_incomplete_and_restart_starts_unproved()
  local walker = { mode = "ok", count = 50 }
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
  local backend = FakeCache.new()
  local source = openSource(backend, walker, nowSeconds)
  source:requestPermission()
  settle(source, walker)
  Assert.equal(source:snapshot().total, 50, "setup completes a good batch")
  Assert.isTrue(source:snapshot().complete == true, "a clean batch is a complete observation")

  walker.mode = "mismatch"
  settle(source, walker)
  Assert.equal(source:snapshot().status, "error", "the aborted batch is a diagnosed error")
  Assert.isFalse(source:snapshot().complete, "an aborted batch never reads as a complete observation")
  Assert.equal(source:snapshot().total, 50, "the aborted batch publishes nothing new")
  source:close()

  local restarted = openSource(backend, walker, nowSeconds)
  Assert.isFalse(restarted:snapshot().complete, "a restarted source has proved no batch in this process")
  restarted:close()
end

function T.snapshot_publishes_the_same_ledger_daily_projection()
  local now = dayStart(0) + 12 * 3600
  local function nowSeconds()
    return now
  end
  local dayTotals = { [dayStart(0) / DAY_SECONDS] = 100 }
  local walker = fakeNativeWalker(dayTotals, nowSeconds, 10 * DAY_SECONDS)
  local backend = FakeCache.new()
  local source = openSource(backend, walker, nowSeconds)
  source:requestPermission()
  settle(source, walker)
  local opening = source:snapshot()
  Assert.equal(opening.dayStart, dayStart(0), "the snapshot names the UTC day of its own sample")
  Assert.equal(opening.daySteps, 100, "the snapshot carries that day's same-ledger count")

  -- Crossing midnight takes only the new day's count: the cumulative
  -- total keeps both days, the daily projection never sums them.
  now = dayStart(1) + 6 * 3600
  dayTotals[dayStart(1) / DAY_SECONDS] = 20
  settle(source, walker)
  local rolled = source:snapshot()
  Assert.equal(rolled.total, 120, "the cumulative total spans both days")
  Assert.equal(rolled.dayStart, dayStart(1), "the projection rolls to the new UTC day")
  Assert.equal(rolled.daySteps, 20, "the new day counts only its own steps, never a cross-day delta")

  dayTotals[dayStart(1) / DAY_SECONDS] = 35
  settle(source, walker)
  Assert.equal(source:snapshot().daySteps, 35, "the day high-water advances with its own range")
  source:close()

  local restarted = openSource(backend, walker, nowSeconds)
  local republished = restarted:snapshot()
  Assert.equal(republished.dayStart, dayStart(1), "the durable ledger republishes its day identity after restart")
  Assert.equal(republished.daySteps, 35, "the durable ledger republishes its day count after restart")
  restarted:close()

  -- The simulated development stream publishes its own day too.
  local simulated = openSource(FakeCache.new(), nil, nowSeconds, true)
  simulated:addDebugStep()
  simulated:addDebugStep()
  local fakeSnapshot = simulated:snapshot()
  Assert.equal(fakeSnapshot.dayStart, dayStart(1), "the simulated snapshot names its own sample day")
  Assert.equal(fakeSnapshot.daySteps, 2, "simulated credits land in the current day projection")
  simulated:close()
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

function T.stream_identity_is_process_unique_and_leaves_global_random_untouched()
  local function freshModule()
    package.loaded["app.src.pokewalker.StepSource"] = nil
    return stepSourceModule()
  end
  local function nowSeconds()
    return dayStart(0) + 12 * 3600
  end
  math.randomseed(77)
  local expectedFirst = math.random()
  local expectedSecond = math.random()
  math.randomseed(77)
  local actualFirst = math.random()
  local firstModule = freshModule()
  local first = firstModule.new({
    storage = SaveFs.global(FakeCache.new()),
    simulated = true,
    now = nowSeconds,
  })
  local coherentSecond = math.random()
  first:close()
  Assert.equal(actualFirst, expectedFirst, "constructing a stream does not disturb math.random")
  Assert.equal(coherentSecond, expectedSecond, "stream construction consumes no global random draws")

  math.randomseed(77)
  local secondModule = freshModule()
  local second = secondModule.new({
    storage = SaveFs.global(FakeCache.new()),
    simulated = true,
    now = nowSeconds,
  })
  local firstId = first:snapshot().streamId
  local secondId = second:snapshot().streamId
  Assert.isTrue(firstId ~= secondId, "same-instant independent constructions keep distinct stream identities")
  second:close()
end

function T.simulated_reinitialization_exposes_a_complete_zero_ledger()
  local backend = FakeCache.new()
  local fs = SaveFs.global(backend)
  Assert.isTrue(fs:write("pokewalker-dev-device.lua", "return { broken"), "setup writes a malformed ledger")
  local function nowSeconds()
    return dayStart(0) + 12 * 3600
  end
  local source = openSource(backend, nil, nowSeconds, true)
  Assert.equal(source:snapshot().status, "error", "the malformed ledger is diagnosed")
  Assert.equal(source:snapshot().complete, false, "an unusable ledger is not complete")
  Assert.equal(source:requestPermission(), "ready", "the explicit retry reinitializes the simulated stream")
  local snapshot = source:snapshot()
  Assert.equal(snapshot.status, "ready", "the reinitialized simulated stream is ready")
  Assert.equal(snapshot.total, 0, "the reinitialized stream starts at zero")
  Assert.equal(snapshot.complete, true, "synchronous simulated publication is complete")
  local boundary = source:requestCommitBoundary()
  Assert.equal(boundary.snapshot and boundary.snapshot.complete, true, "the boundary snapshot is complete")
  source:close()
end

function T.refused_next_range_start_aborts_batch_completeness()
  local walker = { failStart = false, count = 50 }
  local pending = nil
  function walker:status()
    return "ready"
  end
  function walker:requestPermission()
    return "ready"
  end
  function walker:beginQuery(requestId, startMs, endMs)
    if self.failStart then
      return false
    end
    pending = {
      requestId = requestId,
      startMs = startMs,
      endMs = endMs,
      status = "ok",
      count = self.count,
    }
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
  settle(source, walker)
  Assert.equal(source:snapshot().total, 50, "setup completes a clean batch")
  Assert.equal(source:snapshot().complete, true, "the clean batch is complete")

  walker.failStart = true
  Assert.isFalse(source:refresh(), "a refused query start aborts the new batch")
  Assert.equal(source:snapshot().status, "error", "the refused start is diagnosed")
  Assert.equal(source:snapshot().complete, false, "an aborted batch never stays complete")
  Assert.equal(source:snapshot().total, 50, "the last published total stands")
  source:close()
end

function T.future_sealed_boundaries_and_ranges_are_rejected()
  local function nowSeconds()
    return dayStart(0) + 12 * 3600
  end
  local future = dayStart(20)
  local function tryLedger(record, label)
    local backend = FakeCache.new()
    local fs = SaveFs.global(backend)
    Assert.isTrue(fs:writeLua("pokewalker-device.lua", record), "setup writes the malformed ledger")
    local walker = fakeNativeWalker({}, nowSeconds, 10 * DAY_SECONDS)
    local source = openSource(backend, walker, nowSeconds)
    local snapshot = source:snapshot()
    Assert.equal(snapshot.status, "error", label .. " is diagnosed")
    Assert.isNil(snapshot.total, label .. " exposes no forged total")
    source:refresh()
    Assert.equal(walker.calls.beginQuery, 0, label .. " triggers no provider query")
    source:close()
  end
  tryLedger({
    schema = "portemon-steps-v1",
    streamId = "forged",
    trackingStart = dayStart(0),
    sealedBoundary = future,
    sealedTotal = 123456,
    ranges = {},
    sampledAt = dayStart(0) + 12 * 3600,
    historyGap = false,
  }, "a future sealed boundary")
  tryLedger({
    schema = "portemon-steps-v1",
    streamId = "forged",
    trackingStart = dayStart(0),
    sealedBoundary = dayStart(0),
    sealedTotal = 0,
    ranges = { [future] = 123456 },
    sampledAt = dayStart(0) + 12 * 3600,
    historyGap = false,
  }, "a future range day")
end


return { tests = T }
