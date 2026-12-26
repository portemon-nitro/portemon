-- One Lua coordinator joins the application selectors to the native
-- production service for both interactive and batch use: the two modes
-- share one generation identity and store, demand that cannot run without
-- a source fails with its causal source error instead of reading ready,
-- and a read-only coordinator hydrates the same snapshot while refusing
-- demand. Targeted-flush durability is proven against a private root by
-- cache_builder_test: flushing this suite's source-less heartgold session
-- in-process would overwrite the runner-prepared shared snapshot.

local Assert = require("tests.support.Assert")

local T = {}

local function requireCoordinator()
  local ok, session = pcall(require, "romdump.src.build.ProductionSession")
  Assert.isTrue(
    ok and session ~= nil and type(session.new) == "function",
    "one shared production coordinator joins Lua planning to the native session: " .. tostring(session)
  )
  return session
end

local function receipt(runtime)
  return {
    luaDigest = "d" .. string.rep("e", 64),
    assetContractSourceDigest = runtime.info().assetContractSourceDigest,
  }
end

local function failureText(observation)
  if type(observation) ~= "table" then
    return tostring(observation)
  end
  local cause = observation.error or observation.cause or observation.failure
  if type(cause) == "table" then
    cause = cause.message or cause.code or tostring(cause)
  end
  return tostring(cause)
end

local function awaitIdentity(coordinator)
  local deadline = love.timer.getTime() + 30
  while true do
    coordinator:update(love.timer.getTime(), false)
    local identity = coordinator:identity()
    if identity ~= nil and identity.generationId ~= nil then
      return identity
    end
    local status = coordinator.session:status()
    Assert.isTrue(status.failed ~= true, "profile activation must not fail terminally")
    Assert.isTrue(love.timer.getTime() < deadline, "native profile activation must settle")
    love.timer.sleep(0.001)
  end
end

local function awaitReader(coordinator)
  local deadline = love.timer.getTime() + 30
  while true do
    coordinator:update(love.timer.getTime(), false)
    local reader = coordinator:reader()
    if reader ~= nil then
      return reader
    end
    Assert.isTrue(love.timer.getTime() < deadline, "the native store must become readable")
    love.timer.sleep(0.001)
  end
end

local function awaitTerminal(coordinator, handle)
  local deadline = love.timer.getTime() + 60
  while true do
    coordinator:update(love.timer.getTime(), false)
    local observation = coordinator:observe(handle)
    if observation ~= nil and observation.state ~= "pending" then
      return observation
    end
    Assert.isTrue(love.timer.getTime() < deadline, "coordinator demand must settle")
    love.timer.sleep(0.001)
  end
end

function T.interactive_and_batch_sessions_share_identity_and_fail_demand_without_a_source()
  local ProductionSession = requireCoordinator()
  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local ok, err = pcall(function()
    local frozen = receipt(runtime)

    local interactive = assert(ProductionSession.new({
      producer = producer,
      receipt = frozen,
      versionId = "heartgold",
      mode = "interactive",
      binding = nil,
    }))
    Assert.notNil(interactive.session, "the coordinator exposes its owned native session")
    Assert.notNil(interactive.plan, "the coordinator exposes its owned Lua plan")
    local interactiveIdentity = awaitIdentity(interactive)
    Assert.isTrue(
      tostring(interactiveIdentity.producerId):match("^p:[0-9a-f]+$") ~= nil,
      "interactive identity carries the native producer id"
    )
    Assert.isTrue(
      tostring(interactiveIdentity.generationId):match("^g:[0-9a-f]+$") ~= nil,
      "interactive identity carries the native generation id"
    )
    local reader = awaitReader(interactive)
    Assert.isFalse(reader:exists("missing/generated.bin"), "the empty native store answers honestly")

    local near = interactive:request("milestone", "bootstrap", "near")
    Assert.notNil(near, "the first demand registers a semantic handle")
    local required = interactive:request("milestone", "bootstrap", "required")
    Assert.equal(required, near, "stronger urgency promotes the same demand instead of duplicating it")
    local observation = awaitTerminal(interactive, near)
    Assert.equal(observation.state, "failed", "demand without a source never reads ready")
    Assert.isTrue(
      failureText(observation):lower():find("source", 1, true) ~= nil,
      "the failure carries its causal source error: " .. failureText(observation)
    )
    local statistics = interactive.session:statistics()
    for _, field in ipairs({ "sourceBytes", "residentPackedBytes", "committedJobs", "queuedJobs" }) do
      Assert.equal(type(statistics[field]), "number", "native statistics carry " .. field)
    end
    Assert.equal(
      interactive.session:statistics().residentPackedBytes,
      statistics.residentPackedBytes,
      "querying statistics copies and reattributes nothing"
    )
    interactive:close()

    local batch = assert(ProductionSession.new({
      producer = producer,
      receipt = frozen,
      versionId = "heartgold",
      mode = "batch",
      binding = nil,
    }))
    local batchIdentity = awaitIdentity(batch)
    Assert.equal(
      batchIdentity.producerId,
      interactiveIdentity.producerId,
      "batch and interactive share one producer identity"
    )
    Assert.equal(
      batchIdentity.generationId,
      interactiveIdentity.generationId,
      "batch and interactive share one generation identity"
    )
    batch:close()

    -- The same identity reopens with no source bound and exposes its
    -- store, with no reopened source required. (No flush here: see the
    -- header — durability against a private root lives in
    -- cache_builder_test.)
    local warm = assert(ProductionSession.new({
      producer = producer,
      receipt = frozen,
      versionId = "heartgold",
      mode = "batch",
      binding = nil,
    }))
    Assert.equal(awaitIdentity(warm).generationId, interactiveIdentity.generationId, "warm reopen keeps the generation")
    Assert.notNil(awaitReader(warm), "warm reopen exposes the native store without a source")
    warm:close()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

function T.readonly_session_refuses_demand_and_persists_nothing()
  local ProductionSession = requireCoordinator()
  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local ok, err = pcall(function()
    local frozen = receipt(runtime)
    local normal = assert(ProductionSession.new({
      producer = producer,
      receipt = frozen,
      versionId = "heartgold",
      mode = "batch",
      binding = nil,
    }))
    local identity = awaitIdentity(normal)
    normal:close()

    local readOnly = assert(ProductionSession.new({
      producer = producer,
      receipt = frozen,
      versionId = "heartgold",
      mode = "batch",
      binding = nil,
      readOnly = true,
    }))
    Assert.equal(
      awaitIdentity(readOnly).generationId,
      identity.generationId,
      "read-only hydration sees the same generation"
    )
    Assert.notNil(awaitReader(readOnly), "read-only hydration exposes the native store")
    local before = readOnly.session:snapshotStatus()
    local admitted, handle = pcall(function()
      return readOnly:request("milestone", "bootstrap", "required")
    end)
    Assert.isTrue(not admitted or handle == nil, "a read-only coordinator refuses demand instead of admitting it")
    readOnly:update(love.timer.getTime(), false)
    local after = readOnly.session:snapshotStatus()
    Assert.equal(after.revision, before.revision, "read-only use advances no snapshot revision")
    Assert.equal(after.durableRevision, before.durableRevision, "read-only use persists nothing")
    readOnly:close()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

function T.coordinator_requires_the_injected_producer_and_receipt()
  local ProductionSession = requireCoordinator()
  local admitted, coordinator, failure = pcall(function()
    return ProductionSession.new({ versionId = "heartgold", mode = "interactive", binding = nil })
  end)
  Assert.isTrue(
    not admitted or coordinator == nil,
    "a coordinator without its producer and receipt is refused, never given a fallback owner"
  )
  if admitted and coordinator == nil then
    Assert.notNil(failure, "the refusal carries its cause")
  end
end

-- Coordinator bounds below use a recording fake native session and plan:
-- they unit-test this module's own admission/sweep bookkeeping (bounded
-- budgets, buffer retention, causal prerequisite propagation), while the
-- tests above prove the same coordinator against the real native session.
local function fakeCoordinator(planOverrides)
  local ProductionSession = requireCoordinator()
  local submitted = {}
  local session = {
    submitted = submitted,
    lookupState = "missing",
    lookupMetadata = nil,
    failedFamilies = {},
    readyFamilies = {},
  }
  function session:status()
    return { state = "active", source = { state = "not_needed" }, identity = { generationId = "g:fake" } }
  end
  function session:store()
    return nil
  end
  function session:lookup(ref)
    local state = self.lookupState
    if self.lookupReadyFamilies ~= nil then
      state = self.lookupReadyFamilies[ref.family] and "ready" or "missing"
    end
    local result = { state = state }
    if state == "ready" then
      result.metadata = self.lookupMetadata
    end
    return result
  end
  function session:request(plan, urgency)
    submitted[#submitted + 1] = { plan = plan, urgency = urgency }
    local families = {}
    for _, root in ipairs(plan.roots) do
      families[#families + 1] = root.family
    end
    return { families = families, family = families[1] }
  end
  function session:observe(ticket)
    for _, family in ipairs(ticket.families or { ticket.family }) do
      if self.failedFamilies[family] then
        return { state = "failed", error = { code = "PREREQUISITE_FAILED", message = "prerequisite boom" } }
      end
    end
    for _, family in ipairs(ticket.families or { ticket.family }) do
      if not self.readyFamilies[family] then
        return { state = "pending" }
      end
    end
    return { state = "ready" }
  end
  local plan = { adopted = { ["source-plan"] = {}, ["mon-layout"] = {} } }
  function plan:reference(family, selector)
    return { family = family, selector = selector or {} }
  end
  plan._committed = {}
  function plan:hasCommittedResult(ref)
    return self._committed[ref.family] == true
  end
  function plan:adoptCommitted(ref)
    self._committed[ref.family] = true
    return true
  end
  function plan:hasAdoptedResult(ref)
    return self._committed[ref.family] == true
  end
  function plan:pruneAdoptedResult(_)
    return false
  end
  function plan:releaseFinalizeConsumers(...) end
  function plan:dropFinalizeCache(_) end
  function plan:request(family, selector)
    if self.requestImpl ~= nil then
      return self.requestImpl(family, selector)
    end
    local ref = { family = family, selector = selector or {} }
    return { roots = { ref }, jobs = { { family = family, selector = selector or {}, depends = {} } } }
  end
  function plan:scopes()
    return nil, { { family = "source-plan", selector = {} }, { family = "mon-layout", selector = {} } }
  end
  for key, value in pairs(planOverrides or {}) do
    plan[key] = value
  end
  local coordinator = setmetatable({
    session = session,
    plan = plan,
    _closed = false,
    _readOnly = false,
    _requests = {},
    _pending = {},
    _roots = {},
    _settledCount = 0,
    _sweepFailure = nil,
    _now = nil,
    _scopesSealed = true,
    _scopes = { milestones = {}, complete = {} },
    _sweepEnabled = false,
    _composites = {},
    _sweepBuffer = {},
    _sweepExhausted = false,
    _lastForegroundAt = 0,
    _reader = nil,
    _resident = nil,
  }, ProductionSession)
  return coordinator, session, plan
end

function T.batch_sessions_never_flush_periodically()
  local coordinator, session = fakeCoordinator()
  coordinator._mode = "batch"
  local flushCalls = 0
  function session:snapshotStatus()
    return { state = "dirty", revision = 1 }
  end
  function session:flush()
    flushCalls = flushCalls + 1
    return 1
  end
  coordinator:update(1000, false)
  coordinator:update(1010, false)
  coordinator:update(1020, false)
  Assert.equal(flushCalls, 0, "batch sessions leave snapshot writes to the explicit batch flush")
end

function T.interactive_sessions_flush_periodically_when_dirty()
  local coordinator, session = fakeCoordinator()
  coordinator._mode = "interactive"
  local flushCalls = 0
  function session:snapshotStatus()
    return { state = "dirty", revision = 1 }
  end
  function session:flush()
    flushCalls = flushCalls + 1
    return 1
  end
  coordinator:update(1000, false)
  coordinator:update(1010, false)
  Assert.isTrue(flushCalls > 0, "interactive sessions debounce-flush dirty revisions")
end

function T.sweep_submits_roots_beyond_the_reorder_window_once_each_until_exhaustion()
  local rootCount = 20
  local cursor = 0
  local coordinator, session = fakeCoordinator({
    nextSweep = function(_)
      cursor = cursor + 1
      if cursor > rootCount then
        return nil, "done"
      end
      return { family = "sweepfam", selector = { n = cursor } }, "pending"
    end,
  })
  coordinator:enableSweep()
  for _ = 1, 10 do
    coordinator:update(1000, false)
  end
  Assert.isTrue(coordinator._sweepExhausted, "the sweep terminates when the plan cursor is exhausted")
  Assert.equal(#coordinator._sweepBuffer, 0, "no sweep lookahead remains after exhaustion")
  Assert.equal(#session.submitted, rootCount, "every sweep root beyond the first window was eventually submitted")
  for index, submission in ipairs(session.submitted) do
    Assert.equal(submission.plan.roots[1].selector.n, index, "sweep roots submit once each in plan order")
    Assert.equal(submission.urgency, "sweep", "sweep roots submit at sweep urgency")
  end
end

function T.settled_roots_drop_tickets_and_leave_the_active_poll_set()
  local coordinator, session = fakeCoordinator()
  session.readyFamilies["fam"] = true
  coordinator:request("fam", { n = 1 }, "required")
  coordinator:update(1000, false)
  coordinator:update(1001, false)
  local found
  for _, state in pairs(coordinator._roots) do
    found = state
  end
  Assert.isTrue(found ~= nil and found.done, "the root settles done once its ticket reports ready")
  Assert.isNil(found.rootTicket, "a settled root drops its native ticket handle")
  Assert.equal(#found.tickets, 0, "a settled root drops its ticket list")
  Assert.isNil(coordinator._activeRoots[found.key], "a settled root leaves the active poll set")
end

function T.sweep_in_flight_is_capped_by_settlement_not_submission()
  local rootCount = 200
  local cursor = 0
  local coordinator, session = fakeCoordinator({
    nextSweep = function(_)
      cursor = cursor + 1
      if cursor > rootCount then
        return nil, "done"
      end
      return { family = "sweepfam", selector = { n = cursor } }, "pending"
    end,
  })
  coordinator:enableSweep()
  for _ = 1, 30 do
    coordinator:update(1000, false)
  end
  Assert.isTrue(#session.submitted <= 64, "unsettled sweep submissions stay within the lookahead cap")
  Assert.equal(coordinator._sweepInFlightCount, #session.submitted, "every submission holds an in-flight slot")
  session.readyFamilies["sweepfam"] = true
  for _ = 1, 40 do
    coordinator:update(1001, false)
  end
  Assert.isTrue(#session.submitted > 64, "settled sweep roots release their slots for later roots")
end

-- Pending-handle visits are budgeted separately from expansions,
-- and rotation is fair within an urgency class: a pass whose first
-- handles only hit re-expansion backoff stops after the visit bound,
-- but the next pass rotates to handles the first pass never reached
-- instead of re-visiting the same backed-off prefix forever.
function T.pending_handle_visits_are_bounded_when_expansions_back_off()
  local expansions = 0
  local attempted = {}
  local coordinator = fakeCoordinator({
    requestImpl = function(family, selector)
      expansions = expansions + 1
      attempted[selector.n] = true
      local ref = { family = family, selector = selector or {} }
      -- Empty jobs keep every handle pending (attempted but never
      -- submitted), so each pass backoff-stamps exactly the handles
      -- it visited and rotation must carry later passes onward.
      return { roots = { ref }, jobs = {} }
    end,
  })
  for n = 1, 40 do
    coordinator:request("fam", { n = n }, "required")
  end
  coordinator:update(1000, false)
  Assert.equal(expansions, 8, "the first pass expands only the ordinary admission budget")
  expansions = 0
  coordinator:update(1000.1, false)
  Assert.equal(expansions, 8, "the second pass rotates to the next handles within the visit bound")
  for pass = 3, 5 do
    coordinator:update(1000 + (pass - 1) * 0.1, false)
  end
  local distinct = 0
  for _ in pairs(attempted) do
    distinct = distinct + 1
  end
  Assert.equal(distinct, 40, "fair rotation eventually visits every pending handle")
end

-- Urgency beats queue position: stuck near handles (backoff, empty
-- expansions) must not starve a fresh required handle behind them,
-- and promoting an already-queued near handle to required moves it
-- to the front of the required class immediately.
function T.required_work_is_not_starved_by_stuck_near_handles()
  local flags = { promoted = false }
  local expansions = 0
  local coordinator, session = fakeCoordinator({
    requestImpl = function(family, selector)
      expansions = expansions + 1
      local ref = { family = family, selector = selector or {} }
      local admitted = selector.n == 100 or (selector.n == 1 and flags.promoted)
      if not admitted then
        return { roots = { ref }, jobs = {} }
      end
      return { roots = { ref }, jobs = { { family = family, selector = selector or {}, depends = {} } } }
    end,
  })
  local stuck = {}
  for n = 1, 12 do
    stuck[n] = coordinator:request("fam", { n = n }, "near")
  end
  coordinator:update(1000, false)
  Assert.equal(expansions, 8, "the first pass is bounded by the ordinary visit budget")
  local fresh = coordinator:request("fam", { n = 100 }, "required")
  local promoted = coordinator:request("fam", { n = 1 }, "required")
  Assert.equal(promoted, stuck[1], "promotion upgrades the queued handle instead of duplicating it")
  flags.promoted = true
  expansions = 0
  coordinator:update(1000.1, false)
  Assert.isTrue(fresh.admitted, "fresh required work admits ahead of the stuck near prefix")
  Assert.isTrue(expansions <= 8, "the pass stays within the visit bound")
  local sawRequired = false
  for _, submission in ipairs(session.submitted) do
    if submission.urgency == "required" and submission.plan.roots[1].selector.n == 100 then
      sawRequired = true
    end
  end
  Assert.isTrue(sawRequired, "the required handle reached the native session at required urgency")
  coordinator:update(1000.3, false)
  Assert.isTrue(promoted.admitted, "the promoted handle admits once its backoff expires")
end

-- Leftover expansion budget is not sweep budget while required or
-- near work is still waiting for admission.
function T.sweep_waits_while_required_work_is_pending()
  local coordinator, session = fakeCoordinator({
    nextSweep = function(_)
      return { family = "fam", selector = { n = 555 } }, "pending"
    end,
    requestImpl = function(family, selector)
      local ref = { family = family, selector = selector or {} }
      if selector.n == 555 then
        return { roots = { ref }, jobs = { { family = family, selector = selector, depends = {} } } }
      end
      return { roots = { ref }, jobs = {} }
    end,
  })
  coordinator:enableSweep()
  for n = 1, 8 do
    coordinator:request("fam", { n = n }, "required")
  end
  coordinator:update(1000, false)
  coordinator:update(1000.1, false)
  Assert.equal(#session.submitted, 0, "the sweep spends no leftover budget ahead of waiting required work")
end

function T.ordinary_admission_is_bounded_per_update_and_loading_raises_the_bound()
  local coordinator, session = fakeCoordinator()
  local handles = {}
  for n = 1, 12 do
    handles[n] = coordinator:request("fam", { n = n }, "required")
  end
  coordinator:update(1000, false)
  local admitted = 0
  for _, handle in ipairs(handles) do
    if handle.admitted then
      admitted = admitted + 1
    end
  end
  Assert.equal(admitted, 8, "ordinary admission admits at most the bounded budget per update")
  Assert.equal(#session.submitted, 8, "only the admitted handles reached the native session")
  coordinator:update(1001, true)
  admitted = 0
  for _, handle in ipairs(handles) do
    if handle.admitted then
      admitted = admitted + 1
    end
  end
  Assert.equal(admitted, 12, "the remaining demand admits on the next bounded pass")
  Assert.equal(#session.submitted, 12, "every admitted handle submitted exactly its own job")
end

function T.prerequisite_failure_fails_the_dependent_handle_with_its_cause()
  local coordinator, session = fakeCoordinator({
    requestImpl = function(family, selector)
      if family == "mainfam" then
        return nil, { { family = "prereq", selector = {} } }
      end
      local ref = { family = family, selector = selector or {} }
      return { roots = { ref }, jobs = { { family = family, selector = selector or {}, depends = {} } } }
    end,
  })
  session.failedFamilies.prereq = true
  local handle = coordinator:request("mainfam", { n = 1 }, "required")
  coordinator:update(1000, false)
  coordinator:update(1001, false)
  local observation = coordinator:observe(handle)
  Assert.equal(observation.state, "failed", "a failed prerequisite fails its dependent instead of pending forever")
  Assert.isTrue(
    failureText(observation):find("prerequisite boom", 1, true) ~= nil,
    "the dependent carries the causal prerequisite failure: " .. failureText(observation)
  )
end

function T.equal_adoption_is_idempotent_and_conflicting_adoption_fails()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local coordinator, session = fakeCoordinator()
  coordinator.plan = ProductionPlan.create("heartgold")
  local ref = coordinator.plan:reference("script-summary", {})
  session.lookupState = "ready"
  session.lookupMetadata = { coverage = 1 }
  Assert.isTrue(coordinator:_adopt(ref), "the first adoption folds the committed metadata into the plan")
  Assert.isTrue(coordinator:_adopt(ref), "equal re-adoption is idempotent")
  session.lookupMetadata = { coverage = 2 }
  local adopted, failure = pcall(function()
    return coordinator:_adopt(ref)
  end)
  Assert.isTrue(not adopted, "conflicting metadata must fail instead of silently replacing the adoption")
  Assert.isTrue(
    tostring(failure):find("conflicting", 1, true) ~= nil,
    "the conflict names its cause: " .. tostring(failure)
  )
end

function T.request_before_discovery_settles_stays_pending_then_fails_with_its_cause()
  local ProductionSession = requireCoordinator()
  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local ok, err = pcall(function()
    local coordinator = assert(ProductionSession.new({
      producer = producer,
      receipt = receipt(runtime),
      versionId = "heartgold",
      mode = "interactive",
      binding = nil,
    }))
    local handle = coordinator:request("milestone", "bootstrap", "required")
    Assert.equal(
      coordinator:observe(handle).state,
      "pending",
      "demand registered before discovery settles reads pending, never ready"
    )
    local observation = awaitTerminal(coordinator, handle)
    Assert.equal(observation.state, "failed", "missing discovery plus no source settles as a causal failure")
    Assert.isTrue(
      failureText(observation):lower():find("source", 1, true) ~= nil,
      "the delayed failure carries its source cause: " .. failureText(observation)
    )
    coordinator:close()
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

function T.nested_marker_root_settles_through_its_own_continuation()
  local coordinator, session, plan = fakeCoordinator()
  plan.requestImpl = function(family, selector)
    local ref = { family = family, selector = selector or {} }
    if family == "outer" then
      local innerJob = plan._committed.inner
          and {
            family = "inner",
            selector = {},
            depends = { { family = "leaf", selector = {} } },
            finalize = { marker = true },
          }
        or { family = "inner", selector = {}, depends = { { family = "leaf", selector = {} } }, bundleMarker = true }
      return {
        roots = { ref },
        jobs = {
          innerJob,
          {
            family = "outer",
            selector = {},
            depends = { { family = "inner", selector = {} } },
            finalize = { marker = true },
          },
        },
      }
    end
    if family == "inner" and not plan._committed.leaf then
      return nil, { { family = "leaf", selector = {} } }
    end
    local depends = family == "inner" and { { family = "leaf", selector = {} } } or {}
    local job = { family = family, selector = selector or {}, depends = depends }
    if family == "inner" then
      job.finalize = { marker = true }
    end
    return { roots = { ref }, jobs = { job } }
  end
  session.lookupReadyFamilies = {}
  local handle = coordinator:request("outer", {}, "required")
  coordinator:update(1000, false)
  Assert.equal(
    coordinator:observe(handle).state,
    "pending",
    "the outer root waits while its nested bundle is unresolved"
  )
  local leafSubmitted = false
  for _, submission in ipairs(session.submitted) do
    for _, job in ipairs(submission.plan.jobs) do
      if job.family == "leaf" then
        leafSubmitted = true
      end
      Assert.isNil(job.bundleMarker, "a marker pseudo-job never reaches the native session")
    end
  end
  Assert.isTrue(leafSubmitted, "the nested bundle's leaf enrolls as its own prerequisite")
  session.readyFamilies.leaf = true
  session.lookupReadyFamilies.leaf = true
  coordinator:update(1001, false)
  local innerSubmitted = false
  for _, submission in ipairs(session.submitted) do
    for _, job in ipairs(submission.plan.jobs) do
      if job.family == "inner" and job.finalize ~= nil then
        innerSubmitted = true
      end
    end
  end
  Assert.isTrue(innerSubmitted, "the nested finalizer submits once its leaf commits")
  session.readyFamilies.inner = true
  session.lookupReadyFamilies.inner = true
  coordinator:update(1002, false)
  Assert.isTrue(handle.admitted, "the outer root submits after its nested bundle commits")
  session.readyFamilies.outer = true
  coordinator:update(1003, false)
  Assert.equal(
    coordinator:observe(handle).state,
    "ready",
    "the outer root settles ready through the nested continuation"
  )
end

function T.restored_nested_bundle_satisfies_outer_root_without_leaf_adoption()
  local coordinator, session, plan = fakeCoordinator()
  -- Restored snapshot: the inner bundle and its leaf are committed
  -- natively, but the plan has not adopted the leaf results, so the
  -- outer expansion still emits the inner bundle as a marker job.
  plan._committed.inner = true
  plan._committed.leaf = true
  plan.requestImpl = function(family, selector)
    local ref = { family = family, selector = selector or {} }
    if family == "outer" then
      return {
        roots = { ref },
        jobs = {
          { family = "inner", selector = {}, depends = { { family = "leaf", selector = {} } }, bundleMarker = true },
          {
            family = "outer",
            selector = {},
            depends = { { family = "inner", selector = {} } },
            finalize = { marker = true },
          },
        },
      }
    end
    return { roots = { ref }, jobs = { { family = family, selector = selector or {}, depends = {} } } }
  end
  session.lookupReadyFamilies = { inner = true, leaf = true }
  local handle = coordinator:request("outer", {}, "required")
  coordinator:update(1000, false)
  Assert.isTrue(handle.admitted, "a restored nested bundle satisfies the outer root without re-adoption")
  for _, submission in ipairs(session.submitted) do
    for _, job in ipairs(submission.plan.jobs) do
      Assert.isNil(job.bundleMarker, "the satisfied marker never reaches the native session")
      Assert.isTrue(job.family ~= "inner", "a committed nested bundle is not resubmitted")
    end
  end
  session.readyFamilies.outer = true
  coordinator:update(1001, false)
  Assert.equal(coordinator:observe(handle).state, "ready", "the outer root settles ready against the restored bundle")
end

function T.required_demand_promotes_a_sweep_submitted_root()
  local coordinator, session = fakeCoordinator({
    nextSweep = function(_)
      return { family = "fam", selector = { n = 1 } }, "pending"
    end,
  })
  coordinator:enableSweep()
  coordinator:update(1000, false)
  local sweepSubmissions = #session.submitted
  Assert.isTrue(sweepSubmissions > 0, "the sweep submitted the root at sweep urgency")
  local handle = coordinator:request("fam", { n = 1 }, "required")
  Assert.notNil(handle, "foreground demand registers against the swept root")
  coordinator:update(1001, false)
  local promoted = false
  for _, submission in ipairs(session.submitted) do
    if submission.urgency == "required" and #submission.plan.jobs == 0 then
      for _, root in ipairs(submission.plan.roots) do
        if root.family == "fam" then
          promoted = true
        end
      end
    end
  end
  Assert.isTrue(promoted, "the new required handle promotes the sweep-submitted root natively")
end

function T.composite_upgrade_propagates_to_member_and_phase_handles()
  local coordinator, session = fakeCoordinator()
  local logical = coordinator:requestLogical(5, "sweep")
  coordinator:update(1000, false)
  local mapData = coordinator._requests["map-data|mapId=5"]
  Assert.notNil(mapData, "logical expansion enrolled its map-data phase handle")
  Assert.equal(mapData.urgency, "sweep", "phase handles start at the composite urgency")
  coordinator:requestLogical(5, "required")
  Assert.equal(logical.urgency, "required", "the composite itself upgrades")
  Assert.equal(mapData.urgency, "required", "the upgrade propagates to already-enrolled phase handles")
  coordinator.plan.adopted["source-plan"] = {
    mapCells = { { mapId = 7, cells = { { matrixMemberId = 3, index = 0 } } } },
    audioSequences = {},
  }
  local field = coordinator:requestField(7, "sweep")
  local cell = field.handles[#field.handles]
  coordinator:requestField(7, "required")
  Assert.equal(field.logical.urgency, "required", "a field upgrade propagates to its logical closure")
  if cell ~= nil and cell.kind == "field-cell" then
    Assert.equal(cell.urgency, "required", "a field upgrade propagates to cell handles")
  end
  Assert.isTrue(session ~= nil, "fake session present")
end

function T.sweep_root_with_prerequisites_settles_its_finalizer()
  local coordinator, session, plan = fakeCoordinator()
  local swept = false
  plan.nextSweep = function(_)
    if swept then
      return nil, "done"
    end
    swept = true
    return { family = "sweepfam", selector = {} }, "pending"
  end
  plan.requestImpl = function(family, selector)
    local ref = { family = family, selector = selector or {} }
    if family == "sweepfam" and not plan._committed.leaf then
      return nil, { { family = "leaf", selector = {} } }
    end
    local depends = family == "sweepfam" and { { family = "leaf", selector = {} } } or {}
    return { roots = { ref }, jobs = { { family = family, selector = selector or {}, depends = depends } } }
  end
  session.lookupReadyFamilies = {}
  coordinator:enableSweep()
  coordinator:update(1000, false)
  Assert.equal(#coordinator._sweepBuffer, 1, "the unsubmitted sweep root stays buffered while its leaf is in flight")
  session.readyFamilies.leaf = true
  session.lookupReadyFamilies.leaf = true
  coordinator:update(1001, false)
  local rootSubmitted = false
  for _, submission in ipairs(session.submitted) do
    for _, job in ipairs(submission.plan.jobs) do
      if job.family == "sweepfam" then
        rootSubmitted = true
      end
    end
  end
  Assert.isTrue(rootSubmitted, "the sweep submits the root job itself once its leaf commits")
  Assert.equal(#coordinator._sweepBuffer, 0, "the submitted sweep root leaves the buffer")
  session.readyFamilies.sweepfam = true
  session.lookupReadyFamilies.sweepfam = true
  coordinator:update(1002, false)
  local state
  for _, rootState in pairs(coordinator._roots) do
    if rootState.ref.family == "sweepfam" then
      state = rootState
    end
  end
  Assert.isTrue(state ~= nil and state.done == true, "the sweep root settles done instead of being consumed unobserved")
end

function T.complete_only_sweep_enrolls_discovery_and_settles_its_failure()
  local coordinator, session = fakeCoordinator()
  coordinator.plan.adopted = {}
  coordinator._scopesSealed = false
  coordinator:enableSweep()
  coordinator:update(1000, false)
  local enrolled = {}
  for _, submission in ipairs(session.submitted) do
    enrolled[submission.plan.roots[1].family] = submission.urgency
  end
  Assert.equal(enrolled["source-plan"], "sweep", "a complete-only sweep enrolls source-plan discovery")
  Assert.equal(enrolled["mon-layout"], "sweep", "a complete-only sweep enrolls mon-layout discovery")
  Assert.isNil(coordinator:sweepFailure(), "discovery in flight is not a sweep failure")

  local failing, failingSession = fakeCoordinator()
  failing.plan.adopted = {}
  failing._scopesSealed = false
  failingSession.failedFamilies["source-plan"] = true
  failing:enableSweep()
  failing:update(1000, false)
  failing:update(1001, false)
  Assert.notNil(failing:sweepFailure(), "a discovery failure settles the complete sweep with its cause")
end

-- A sweep root leaves the buffer once submitted; its later ticket
-- failure must still settle the sweep with its cause instead of
-- leaving the complete gate waiting on stale scope state.
function T.sweep_root_failure_after_submission_settles_the_sweep_with_its_cause()
  local coordinator, session = fakeCoordinator()
  local swept = false
  coordinator.plan.nextSweep = function(_)
    if swept then
      return nil, "done"
    end
    swept = true
    return { family = "sweepfam", selector = {} }, "pending"
  end
  coordinator:enableSweep()
  coordinator:update(1000, false)
  Assert.equal(#session.submitted, 1, "the sweep root submitted and left the buffer")
  Assert.equal(#coordinator._sweepBuffer, 0, "the submitted root is no longer buffered")
  Assert.isNil(coordinator:sweepFailure(), "no sweep failure while the root is in flight")
  session.failedFamilies.sweepfam = true
  coordinator:update(1001, false)
  Assert.notNil(coordinator:sweepFailure(), "the submitted root's failure settles the sweep")
  Assert.isTrue(
    failureText({ error = coordinator:sweepFailure() }):find("prerequisite boom", 1, true) ~= nil,
    "the sweep failure carries the causal ticket error"
  )
end

-- Settled roots retain no metadata payload: the ticket's projection
-- is dropped at settlement, and explicit observation fetches the
-- metadata from the committed owner (cold and warm paths alike).
function T.settled_roots_drop_metadata_until_explicit_observation()
  local coordinator, session, plan = fakeCoordinator()
  session.readyFamilies.fam = true
  plan.adoptResult = function(_, _)
    return true
  end
  local ticketMetadata = { coverage = 999, blob = string.rep("x", 100) }
  session.observe = function(_, _)
    return { state = "ready", metadata = ticketMetadata }
  end
  local handle = coordinator:request("fam", { n = 5 }, "required")
  coordinator:update(1000, false)
  coordinator:update(1001, false)
  -- The committed owner now answers the lookup the cold ticket path
  -- never retained; explicit observation must fetch from it.
  session.lookupState = "ready"
  session.lookupMetadata = { coverage = 7 }
  local state
  for _, rootState in pairs(coordinator._roots) do
    state = rootState
  end
  Assert.isTrue(state ~= nil and state.done, "the root settles done")
  Assert.isNil(state.metadata, "the settled root retains no metadata payload")
  local observation = coordinator:observe(handle)
  Assert.equal(observation.state, "ready")
  Assert.equal(
    observation.metadata and observation.metadata.coverage,
    7,
    "explicit observation fetches metadata from the committed owner"
  )
  -- Warm parity: a root already committed (no ticket metadata at
  -- all) observes the same committed metadata.
  plan._committed.fam = true
  local warm = coordinator:request("fam", { n = 9 }, "required")
  coordinator:update(1002, false)
  local warmObservation = coordinator:observe(warm)
  Assert.equal(warmObservation.state, "ready", "the warm committed root reads ready")
  Assert.equal(
    warmObservation.metadata and warmObservation.metadata.coverage,
    7,
    "warm observation returns the same committed metadata"
  )
end

-- A planning error in one asset's expansion fails only that asset: the
-- coordinator records the cause on its root and keeps admitting other
-- demand instead of propagating the Lua error out of update().
function T.planning_failure_fails_only_its_own_root_and_admission_continues()
  local coordinator, session = fakeCoordinator({
    requestImpl = function(family, selector)
      if family == "boomfam" then
        error("boomfam expansion exploded", 0)
      end
      local ref = { family = family, selector = selector or {} }
      return { roots = { ref }, jobs = { { family = family, selector = selector or {}, depends = {} } } }
    end,
  })
  local bad = coordinator:request("boomfam", {}, "required")
  local good = coordinator:request("okfam", {}, "required")
  coordinator:update(1000, false)
  local observation = coordinator:observe(bad)
  Assert.equal(observation.state, "failed", "the asset whose planning raised settles failed with its cause")
  Assert.isTrue(
    failureText(observation):find("boomfam expansion exploded", 1, true) ~= nil,
    "the planning cause reaches the observer: " .. failureText(observation)
  )
  Assert.isTrue(good.admitted or #session.submitted > 0, "admission of other assets continues past the failure")
end

-- A root the native store already holds committed adopts its result into
-- the plan on the admission path, so dependents gated on that adoption
-- expand instead of waiting forever for a settlement that never comes.
function T.committed_prerequisite_is_adopted_before_its_dependent_expands()
  local coordinator, session, plan = fakeCoordinator({
    requestImpl = function(family, selector)
      local ref = { family = family, selector = selector or {} }
      if family == "consumerfam" then
        local prerequisite = { family = "restoredfam", selector = {} }
        if not plan:hasAdoptedResult(prerequisite) then
          return nil, { prerequisite }
        end
        return { roots = { ref }, jobs = { { family = family, selector = selector or {}, depends = {} } } }
      end
      return { roots = { ref }, jobs = { { family = family, selector = selector or {}, depends = {} } } }
    end,
  })
  function session:committed(ref)
    return ref.family == "restoredfam"
  end
  session.lookupState = "ready"
  session.lookupMetadata = nil
  local handle = coordinator:request("consumerfam", {}, "required")
  coordinator:update(1000, false)
  coordinator:update(1000.3, false)
  coordinator:update(1000.6, false)
  Assert.isTrue(
    plan:hasAdoptedResult({ family = "restoredfam", selector = {} }),
    "the committed prerequisite result is adopted into the plan"
  )
  Assert.isTrue(
    handle.admitted or #session.submitted > 0,
    "the dependent expands once its committed prerequisite is adopted"
  )
end

-- Every failed root stays individually observable with its cause, so a
-- builder can list all failures instead of stopping at the first.
function T.failed_roots_lists_every_failure_with_its_cause()
  local coordinator, session = fakeCoordinator()
  session.failedFamilies = { failone = true, failtwo = true }
  coordinator:request("failone", { n = 1 }, "required")
  coordinator:request("failtwo", { n = 2 }, "required")
  coordinator:update(1000, false)
  coordinator:update(1001, false)
  Assert.notNil(coordinator.failedRoots, "the coordinator enumerates its failed roots")
  local failures = coordinator:failedRoots()
  Assert.equal(#failures, 2, "both failed roots are listed, not just the first")
  local causes = {}
  for _, failure in ipairs(failures) do
    causes[failure.family] = failureText(failure)
  end
  Assert.isTrue(
    (causes.failone or ""):find("prerequisite boom", 1, true) ~= nil,
    "the first failure carries its own cause"
  )
  Assert.isTrue(
    (causes.failtwo or ""):find("prerequisite boom", 1, true) ~= nil,
    "the second failure carries its own cause"
  )
end

-- A failed snapshot write retries with growing delay up to a bound,
-- latches its error once, and stops instead of re-flushing every update
-- or losing the failure silently.
function T.failed_snapshot_flush_retries_with_backoff_up_to_a_bound()
  local coordinator, session = fakeCoordinator()
  coordinator._mode = "interactive"
  local flushCalls = 0
  local snapshot = { state = "failed", revision = 1, error = { code = "SNAPSHOT_WRITE_FAILED", message = "disk full" } }
  function session:snapshotStatus()
    return snapshot
  end
  function session:flush()
    flushCalls = flushCalls + 1
    return nil
  end
  coordinator:update(1000, false)
  coordinator:update(1000.1, false)
  coordinator:update(1001, false)
  Assert.isTrue(flushCalls <= 1, "a failed flush is not retried on every update")
  for step = 1, 40 do
    coordinator:update(1001 + step * 10, false)
  end
  Assert.isTrue(flushCalls >= 2, "the failed flush was retried")
  Assert.isTrue(flushCalls <= 6, "flush retries stop at their bound")
  Assert.notNil(coordinator.flushFailure, "the coordinator exposes the latched flush failure")
  Assert.isTrue(
    failureText(coordinator:flushFailure()):find("disk full", 1, true) ~= nil,
    "the flush error is reported once with its cause"
  )
  local settled = flushCalls
  coordinator:update(2000, false)
  coordinator:update(3000, false)
  Assert.equal(flushCalls, settled, "no flush attempts happen after the retry bound")
end

return { tests = T }
