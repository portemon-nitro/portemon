-- One Lua coordinator joins the application selectors to the native
-- production service for both interactive and batch use: the two modes
-- share one generation identity and store, demand that cannot run without
-- a source fails with its causal source error instead of reading ready,
-- and a read-only coordinator hydrates the same snapshot while refusing
-- demand. Targeted-flush durability is proven against a private root by
-- cache_builder_test: flushing this suite's source-less heartgold session
-- in-process would overwrite the runner-prepared shared snapshot. The
-- coordinator's own scheduling contracts (declaration order, demand and
-- promotion, build slicing, discovery adoption, sweep control, debounced
-- flush) run against a fake native session that mirrors the scheduler's
-- observable semantics.

local Assert = require("tests.support.Assert")
local ProductionInventories = require("tests.support.ProductionInventories")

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
    local cause = failureText(observation):lower()
    Assert.isTrue(
      cause:find("source", 1, true) ~= nil or cause:find("rom", 1, true) ~= nil,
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

-- The tests below drive the coordinator against a fake native session that
-- mirrors the scheduler's observable contract: declarations are validated
-- against the graph, a committed or failed root settles once, builds are
-- handed out once, strongest urgency first, and `finalize` ends a build.
local URGENCY = { required = 0, near = 1, sweep = 2 }

local function refKey(ref)
  local fields = {}
  for field in pairs(ref.selector) do
    fields[#fields + 1] = field
  end
  table.sort(fields)
  local parts = { ref.family }
  for _, field in ipairs(fields) do
    parts[#parts + 1] = field .. "=" .. tostring(ref.selector[field])
  end
  return table.concat(parts, "|")
end

local function newFakeNative(options)
  options = options or {}
  local fake = {
    nodes = {},
    order = {},
    declareCalls = {},
    demands = {},
    sweepModes = {},
    flushCalls = 0,
    retired = 0,
    sealed = options.restored == true,
    graph = options.restored == true,
    urgency = {},
    committedValues = {},
    failed = {},
    settledSent = {},
    pendingSettle = {},
    handedOut = {},
    builds = {},
    finalized = {},
    failBuilds = {},
    literalCalls = 0,
    snapshot = options.snapshot or { state = "clean", revision = 0 },
    sweepState = { settled = false },
    source = options.source or { state = "not_needed" },
    identityReported = false,
    pollCalls = 0,
    lastMaxBuilds = nil,
    sealCalls = 0,
  }
  local function node(ref)
    return fake.nodes[refKey(ref)]
  end
  function fake:declare(jobs)
    if self.sealed then
      error("CONFLICT: the job graph is sealed", 0)
    end
    local local_ = {}
    for _, job in ipairs(jobs) do
      local key = refKey(job)
      for _, dependency in ipairs(job.depends) do
        assert(
          self.nodes[refKey(dependency)] ~= nil or local_[refKey(dependency)] ~= nil,
          key .. " depends on an undeclared job " .. refKey(dependency)
        )
      end
      local_[key] = job
    end
    for _, job in ipairs(jobs) do
      local key = refKey(job)
      if self.nodes[key] == nil then
        self.nodes[key] = { ref = { family = job.family, selector = job.selector }, job = job }
        self.order[#self.order + 1] = key
      end
    end
    self.declareCalls[#self.declareCalls + 1] = #jobs
  end
  function fake:sealScopes(scopes)
    assert(not self.sealed, "second seal")
    for _, ref in ipairs(scopes.complete) do
      assert(node(ref) ~= nil, "scope root is undeclared: " .. refKey(ref))
    end
    self.sealed = true
    self.graph = true
    self.sealCalls = self.sealCalls + 1
    self.scopes = scopes
  end
  function fake:demand(roots, urgency)
    for _, ref in ipairs(roots) do
      local entry = assert(node(ref), "demand of an undeclared job " .. refKey(ref))
      local key = refKey(ref)
      local rank = URGENCY[urgency]
      if self.urgency[key] == nil or rank < self.urgency[key] then
        self.urgency[key] = rank
      end
      self.demands[#self.demands + 1] = { key = key, urgency = urgency }
      if self.committedValues[key] ~= nil or self.failed[key] ~= nil then
        self.pendingSettle[key] = true
      end
      entry.demanded = true
    end
  end
  function fake:setSweep(mode)
    self.sweepModes[#self.sweepModes + 1] = mode
  end
  -- Commit a leaf (non-finalizer) job with its projected result.
  function fake:commit(ref, value)
    local key = refKey(ref)
    assert(self.nodes[key] ~= nil, "commit of an undeclared job " .. key)
    self.committedValues[key] = { value = value }
    if self.urgency[key] ~= nil then
      self.pendingSettle[key] = true
    end
  end
  function fake:failJob(ref, message)
    local key = refKey(ref)
    self.failed[key] = message
    if self.urgency[key] ~= nil then
      self.pendingSettle[key] = true
    end
    for dependentKey, entry in pairs(self.nodes) do
      for _, dependency in ipairs(entry.job.depends) do
        if refKey(dependency) == key then
          self.failed[dependentKey] = self.failed[dependentKey] or message
          if self.urgency[dependentKey] ~= nil then
            self.pendingSettle[dependentKey] = true
          end
        end
      end
    end
  end
  function fake:_depsCommitted(entry)
    for _, dependency in ipairs(entry.job.depends) do
      if self.committedValues[refKey(dependency)] == nil then
        return false
      end
    end
    return true
  end
  function fake:poll(maxBuilds)
    self.pollCalls = self.pollCalls + 1
    self.lastMaxBuilds = maxBuilds
    local poll = {
      state = options.state or "active",
      error = options.state == "failed" and { code = "TERMINAL", message = "session boom" } or nil,
      graph = self.graph,
      sealed = self.sealed,
      complete = "pending",
      sweep = self.sweepState,
      snapshot = self.snapshot,
      source = self.source,
    }
    if not self.identityReported then
      self.identityReported = true
      poll.identity = { generationId = "g:fake", producerId = "p:fake" }
    end
    local settled = {}
    local keys = {}
    for key in pairs(self.pendingSettle) do
      keys[#keys + 1] = key
    end
    table.sort(keys)
    for _, key in ipairs(keys) do
      self.pendingSettle[key] = nil
      local entry = self.nodes[key]
      if self.failed[key] ~= nil then
        settled[#settled + 1] = {
          family = entry.ref.family,
          selector = entry.ref.selector,
          state = "failed",
          error = self.failed[key],
        }
      else
        settled[#settled + 1] = { family = entry.ref.family, selector = entry.ref.selector, state = "ready" }
      end
    end
    poll.settled = settled
    -- Finalizer jobs whose dependencies are committed and that someone wants.
    local wanted = {}
    for _, key in ipairs(self.order) do
      local entry = self.nodes[key]
      if
        entry.job.finalizer
        and self.urgency[key] ~= nil
        and not self.handedOut[key]
        and self.committedValues[key] == nil
        and self.failed[key] == nil
        and self:_depsCommitted(entry)
      then
        wanted[#wanted + 1] = key
      end
    end
    table.sort(wanted, function(left, right)
      if self.urgency[left] ~= self.urgency[right] then
        return self.urgency[left] < self.urgency[right]
      end
      return left < right
    end)
    local builds = {}
    for index = 1, math.min(maxBuilds, #wanted) do
      local key = wanted[index]
      self.handedOut[key] = true
      builds[#builds + 1] = { family = self.nodes[key].ref.family, selector = self.nodes[key].ref.selector }
    end
    if #builds > 0 then
      poll.builds = builds
    end
    return poll
  end
  function fake:finalize(ref, payload)
    local key = refKey(ref)
    assert(self.handedOut[key], "CONFLICT: finalize was not requested for this job")
    self.finalized[#self.finalized + 1] = { key = key, payload = payload }
    self:commit(ref, {})
  end
  function fake:failBuild(ref, message)
    local key = refKey(ref)
    assert(self.handedOut[key], "CONFLICT: failBuild needs a build that poll handed out")
    self.failBuilds[#self.failBuilds + 1] = { key = key, message = message }
    self:failJob(ref, { code = "TERMINAL", message = message })
  end
  function fake:failures()
    local failures = {}
    for _, key in ipairs(self.order) do
      if self.failed[key] ~= nil then
        failures[#failures + 1] = {
          family = self.nodes[key].ref.family,
          selector = self.nodes[key].ref.selector,
          error = self.failed[key],
        }
      end
    end
    return failures
  end
  function fake:result(ref)
    local committed = self.committedValues[refKey(ref)]
    if committed == nil then
      return nil
    end
    local value = committed.value
    local handle = {}
    function handle:get(path)
      local current = value
      for _, key in ipairs(path or {}) do
        if type(current) ~= "table" then
          return nil
        end
        current = current[key]
      end
      return current
    end
    function handle:count()
      return #value
    end
    function handle:leaf()
      return { leaf = true }
    end
    return handle
  end
  function fake:literal(value, maxNodes)
    self.literalCalls = self.literalCalls + 1
    local count = 0
    local function walk(current)
      count = count + 1
      if count > maxNodes then
        return false
      end
      if type(current) == "table" and not current.literal then
        for _, child in pairs(current) do
          if not walk(child) then
            return false
          end
        end
      end
      return true
    end
    if not walk(value) then
      return nil
    end
    return { literal = true, nodes = count }
  end
  function fake:lookup(_)
    return { state = "missing" }
  end
  function fake:store()
    return nil
  end
  function fake:status()
    return { state = "active" }
  end
  function fake:snapshotStatus()
    return self.snapshot
  end
  function fake:flush()
    self.flushCalls = self.flushCalls + 1
    return nil
  end
  function fake:recordFirstPlay(name)
    assert(self.sealed, "INVALID_INPUT: session scopes are not sealed")
    self.firstPlay = (self.firstPlay or 0) + 1
    self.firstPlayName = name
  end
  function fake:setLoading() end
  function fake:checkBootSource() end
  function fake:retire()
    self.retired = self.retired + 1
    return "barrier"
  end
  return fake
end

local function fakeCoordinator(options)
  options = options or {}
  local ProductionSession = requireCoordinator()
  local runtime = require("portemon.runtime")
  local fake = newFakeNative(options)
  local producer = {
    select = function()
      return fake
    end,
  }
  local coordinator = assert(ProductionSession.new({
    producer = producer,
    receipt = receipt(runtime),
    versionId = "heartgold",
    mode = options.mode or "interactive",
    binding = nil,
    readOnly = options.readOnly,
  }))
  return coordinator, fake
end

local function discoveryFixture()
  return {
    ["source-plan"] = ProductionInventories.sourcePlan(),
    ["mon-layout"] = ProductionInventories.monLayout(),
  }
end

local function pump(coordinator, rounds, now)
  now = now or 1000
  for step = 1, rounds do
    coordinator:update(now + step * 0.001, false)
  end
end

local function commitClosure(fake, coordinator, ref, values)
  -- Commit every non-finalizer job in the closure of `ref`.
  local visited = {}
  local function visit(key)
    if visited[key] then
      return
    end
    visited[key] = true
    local entry = fake.nodes[key]
    for _, dependency in ipairs(entry.job.depends) do
      visit(refKey(dependency))
    end
    if not entry.job.finalizer then
      fake:commit(entry.ref, (values or {})[key] or {})
    end
  end
  visit(refKey(coordinator.plan:reference(ref.family, ref.selector)))
end

function T.a_leafless_root_is_declared_demanded_built_and_settles_once()
  local coordinator, fake = fakeCoordinator()
  local handle = coordinator:request("spawns", {}, "required")
  Assert.equal(coordinator:observe(handle).state, "pending", "nothing is native before the first poll")
  pump(coordinator, 3)
  Assert.equal(#fake.declareCalls, 1, "the closure is declared in one call")
  Assert.equal(fake.demands[1].key, "spawns", "the root is demanded after its closure is declared")
  Assert.equal(fake.demands[1].urgency, "required", "the demand carries the request urgency")
  Assert.equal(#fake.finalized, 1, "the handed-out build is finalized")
  Assert.equal(#fake.finalized[1].payload.records > 0, true, "the finalize payload carries records")
  Assert.equal(coordinator:observe(handle).state, "ready", "a committed root reads ready")
  local demands = #fake.demands
  pump(coordinator, 3)
  Assert.equal(#fake.finalized, 1, "a build is handed out and finalized exactly once")
  Assert.equal(#fake.demands, demands, "a settled root is never demanded again")
  coordinator:close()
end

function T.stronger_urgency_promotes_the_same_handle_and_weaker_is_ignored()
  local coordinator, fake = fakeCoordinator()
  local near = coordinator:request("spawns", {}, "near")
  pump(coordinator, 1)
  local required = coordinator:request("spawns", {}, "required")
  Assert.equal(required, near, "the same demand is promoted, not duplicated")
  local weaker = coordinator:request("spawns", {}, "sweep")
  Assert.equal(weaker, near, "a weaker request shares the handle")
  pump(coordinator, 1)
  local urgencies = {}
  for _, demand in ipairs(fake.demands) do
    urgencies[#urgencies + 1] = demand.urgency
  end
  Assert.deepEqual(urgencies, { "near", "required" }, "each strictly stronger urgency is demanded once")
  coordinator:close()
end

function T.a_build_that_raises_fails_its_root_with_the_cause_and_the_queue_continues()
  local PlanFinalizers = require("romdump.src.build.plan.PlanFinalizers")
  local original = PlanFinalizers.builders["spawns"]
  PlanFinalizers.builders["spawns"] = function()
    error("builder boom", 0)
  end
  local ok, err = pcall(function()
    local coordinator, fake = fakeCoordinator()
    local failing = coordinator:request("spawns", {}, "required")
    local healthy = coordinator:request("field-weather", {}, "required")
    pump(coordinator, 6)
    Assert.equal(#fake.failBuilds, 1, "the failed build is reported to the native session once")
    Assert.isTrue(fake.failBuilds[1].message:find("builder boom", 1, true) ~= nil, "failBuild carries the cause")
    local observation = coordinator:observe(failing)
    Assert.equal(observation.state, "failed", "the root fails")
    Assert.isTrue(failureText(observation):find("builder boom", 1, true) ~= nil, "the failure carries its cause")
    Assert.equal(coordinator:observe(healthy).state, "ready", "an unrelated build still lands")
    local failed = coordinator:failedRoots()
    Assert.equal(#failed, 1, "failed roots list the failure")
    Assert.equal(failed[1].family, "spawns", "failed roots name the family")
    coordinator:close()
  end)
  PlanFinalizers.builders["spawns"] = original
  if not ok then
    error(err, 0)
  end
end

function T.builds_are_time_sliced_across_updates_and_batch_runs_them_to_completion()
  local Checkpoint = require("romdump.src.build.Checkpoint")
  local PlanFinalizers = require("romdump.src.build.plan.PlanFinalizers")
  local original = PlanFinalizers.builders["spawns"]
  local steps = 0
  PlanFinalizers.builders["spawns"] = function()
    for _ = 1, 50 do
      steps = steps + 1
      Checkpoint.here()
    end
    return { records = {}, references = {} }
  end
  local ok, err = pcall(function()
    local WorkQueue = require("romdump.src.build.WorkQueue")
    local clock = 0
    local function tick()
      clock = clock + 0.001
      return clock
    end
    local interactive, interactiveFake = fakeCoordinator()
    interactive._queue = WorkQueue.new(tick)
    interactive:request("spawns", {}, "required")
    interactive:update(1, false)
    interactive:update(1.001, false)
    Assert.isTrue(steps > 0 and steps < 50, "an ordinary update stops a build at its slice budget")
    Assert.equal(#interactiveFake.finalized, 0, "a suspended build has not finalized")
    for round = 1, 100 do
      interactive:update(1.002 + round * 0.001, false)
    end
    Assert.equal(steps, 50, "the build resumes across updates until it completes")
    Assert.equal(#interactiveFake.finalized, 1, "the build finalizes once it completes")
    interactive:close()

    steps = 0
    local batch, batchFake = fakeCoordinator({ mode = "batch" })
    batch:request("spawns", {}, "required")
    batch:update(1, true)
    batch:update(1.001, true)
    Assert.equal(steps, 50, "a batch update runs queued work to completion")
    Assert.equal(#batchFake.finalized, 1, "the batch build finalized in one update")
    batch:close()
  end)
  PlanFinalizers.builders["spawns"] = original
  if not ok then
    error(err, 0)
  end
end

function T.oversized_record_values_are_converted_to_literals_in_pieces()
  local PlanFinalizers = require("romdump.src.build.plan.PlanFinalizers")
  local original = PlanFinalizers.builders["spawns"]
  local big = {}
  for index = 1, 30 do
    local row = {}
    for column = 1, 1000 do
      row[column] = column
    end
    big[index] = row
  end
  PlanFinalizers.builders["spawns"] = function()
    return {
      records = { { role = "index", value = big }, { role = "scalar", value = 1 } },
      references = {},
    }
  end
  local ok, err = pcall(function()
    local coordinator, fake = fakeCoordinator({ mode = "batch" })
    coordinator:request("spawns", {}, "required")
    pump(coordinator, 3, 1)
    Assert.equal(#fake.finalized, 1, "the build finalized")
    local records = fake.finalized[1].payload.records
    Assert.isTrue(fake.literalCalls > 1, "a value over the node budget is converted in several calls")
    Assert.isTrue(records[1].value[1].literal == true, "the pieces of the oversized value are literals")
    Assert.equal(records[2].value, 1, "a scalar value is passed through")
    Assert.equal(big[1][1], 1, "the builder's own table is left untouched")
    Assert.isNil(big[1].literal, "no literal handle is written into the builder's table")
    coordinator:close()
  end)
  PlanFinalizers.builders["spawns"] = original
  if not ok then
    error(err, 0)
  end
end

function T.finalize_reader_hands_a_builder_committed_results_once_per_build()
  local PlanFinalizers = require("romdump.src.build.plan.PlanFinalizers")
  local original = PlanFinalizers.builders["spawns"]
  local seen = {}
  PlanFinalizers.builders["spawns"] = function(plan, _, reader)
    local leaf = plan:reference("field-weather")
    seen.first = reader.result(leaf)
    seen.second = reader.field(leaf, { "x" })
    return { records = {}, references = {} }
  end
  local ok, err = pcall(function()
    local coordinator, fake = fakeCoordinator({ mode = "batch" })
    fake.committedValues["field-weather"] = { value = { x = 7 } }
    coordinator.session:declare({ { family = "field-weather", selector = {}, depends = {}, finalizer = true } })
    coordinator:request("spawns", {}, "required")
    pump(coordinator, 3, 1)
    Assert.equal(#fake.finalized, 1, "the build ran")
    Assert.equal(seen.first.x, 7, "a whole result reads through the committed handle")
    Assert.equal(seen.second, 7, "a field reads through the same committed handle")
    coordinator:close()
  end)
  PlanFinalizers.builders["spawns"] = original
  if not ok then
    error(err, 0)
  end
end

function T.builds_wait_for_dependencies_and_foreground_work_gets_a_wider_build_window()
  local coordinator, fake = fakeCoordinator()
  coordinator:request("field-font", {}, "sweep")
  pump(coordinator, 2)
  Assert.equal(fake.lastMaxBuilds, 1, "an idle session takes one build at a time")
  Assert.equal(#fake.finalized, 0, "a finalizer waits for its leaves")
  coordinator:request("spawns", {}, "required")
  pump(coordinator, 1, 2000)
  Assert.isTrue(fake.lastMaxBuilds > 1, "the player's work widens the build window")
  coordinator:close()
end

function T.read_only_coordinators_refuse_demand_and_never_flush_or_build()
  local coordinator, fake = fakeCoordinator({ readOnly = true, snapshot = { state = "dirty", revision = 1 } })
  Assert.isNil(coordinator:request("spawns", {}, "required"), "a read-only session refuses demand")
  coordinator:enableSweep()
  pump(coordinator, 3, 1000)
  coordinator:update(1100, false)
  Assert.equal(fake.flushCalls, 0, "a read-only session persists nothing")
  Assert.equal(#fake.demands, 0, "a read-only session demands nothing")
  Assert.equal(fake.lastMaxBuilds, 0, "a read-only session takes no builds")
  coordinator:close()
end

function T.read_only_coordinators_adopt_the_inventories_a_snapshot_holds()
  local coordinator, fake = fakeCoordinator({ readOnly = true })
  local fixture = discoveryFixture()
  for name, inventory in pairs(fixture) do
    fake:declare({ { family = name, selector = {}, depends = {} } })
    fake:commit({ family = name, selector = {} }, inventory)
  end
  coordinator:update(1, false)
  Assert.notNil(coordinator.plan.adopted["source-plan"], "the source inventory is adopted from the snapshot")
  Assert.notNil(coordinator.plan.adopted["mon-layout"], "the layout inventory is adopted from the snapshot")
  Assert.notNil(coordinator.plan:scopes(), "the audit's scopes derive from the adopted inventories")
  coordinator:close()
end

function T.close_with_a_suspended_build_retires_once_and_drops_the_build()
  local Checkpoint = require("romdump.src.build.Checkpoint")
  local PlanFinalizers = require("romdump.src.build.plan.PlanFinalizers")
  local original = PlanFinalizers.builders["spawns"]
  PlanFinalizers.builders["spawns"] = function()
    for _ = 1, 100 do
      Checkpoint.here()
    end
    return { records = {}, references = {} }
  end
  local ok, err = pcall(function()
    local WorkQueue = require("romdump.src.build.WorkQueue")
    local clock = 0
    local coordinator, fake = fakeCoordinator()
    coordinator._queue = WorkQueue.new(function()
      clock = clock + 0.001
      return clock
    end)
    coordinator:request("spawns", {}, "required")
    coordinator:update(1, false)
    coordinator:update(1.001, false)
    Assert.equal(coordinator._queue:count(), 1, "the build is suspended mid-way")
    local barrier = coordinator:close()
    Assert.equal(barrier, "barrier", "close returns the native barrier")
    Assert.equal(fake.retired, 1, "the native session is retired")
    Assert.equal(coordinator._queue:count(), 0, "the suspended build is dropped")
    Assert.equal(coordinator:close(), "barrier", "a second close is idempotent")
    Assert.equal(fake.retired, 1, "the native session is retired exactly once")
    local polls = fake.pollCalls
    coordinator:update(2, false)
    Assert.equal(fake.pollCalls, polls, "a closed session polls nothing")
    Assert.equal(#fake.finalized, 0, "a dropped build never finalizes")
    Assert.isNil(coordinator:request("spawns", {}, "required"), "a closed session refuses demand")
  end)
  PlanFinalizers.builders["spawns"] = original
  if not ok then
    error(err, 0)
  end
end

function T.a_failed_boot_source_fails_demand_with_the_native_error_and_is_reported()
  local sourceError = { code = "SOURCE_REQUIRED", message = "no source is bound" }
  local coordinator, fake = fakeCoordinator({ source = { state = "failed", error = sourceError } })
  local handle = coordinator:request("field-weather", {}, "required")
  pump(coordinator, 2)
  fake:failJob(coordinator.plan:reference("field-weather"), "field-weather requires a verified ROM")
  pump(coordinator, 2)
  local observation = coordinator:observe(handle)
  Assert.equal(observation.state, "failed", "demand that needs the source fails")
  Assert.isTrue(failureText(observation):find("verified ROM", 1, true) ~= nil, failureText(observation))
  Assert.equal(coordinator:sourceStatus().state, "failed", "the source status is exposed from the last poll")
  Assert.equal(coordinator:sourceStatus().error.code, "SOURCE_REQUIRED", "the causal source error is reported")
  coordinator:close()
end

function T.a_failed_native_session_fails_pending_handles_with_the_terminal_error()
  local coordinator = fakeCoordinator({ state = "failed" })
  local handle = coordinator:request("spawns", {}, "required")
  pump(coordinator, 2)
  Assert.equal(coordinator:state(), "failed", "the terminal state is exposed")
  local observation = coordinator:observe(handle)
  Assert.equal(observation.state, "failed", "a pending handle fails with the terminal error")
  Assert.isTrue(failureText(observation):find("session boom", 1, true) ~= nil, failureText(observation))
  coordinator:close()
end

function T.a_failed_dependency_fails_the_dependent_with_the_dependency_cause()
  local coordinator, fake = fakeCoordinator()
  local handle = coordinator:request("field-font", {}, "required")
  pump(coordinator, 2)
  local leaf = coordinator.plan:reference("field-font.font-0")
  Assert.notNil(fake.nodes[refKey(leaf)], "the leaf is declared as a dependency")
  fake:failJob(leaf, { code = "BOOM", message = "leaf boom" })
  pump(coordinator, 2)
  local observation = coordinator:observe(handle)
  Assert.equal(observation.state, "failed", "the dependent fails")
  Assert.isTrue(failureText(observation):find("leaf boom", 1, true) ~= nil, failureText(observation))
  Assert.isTrue(#coordinator:failedRoots() >= 1, "failed roots list the failure")
  coordinator:close()
end

function T.a_root_needing_discovery_enrolls_it_adopts_it_and_then_declares_its_closure()
  local coordinator, fake = fakeCoordinator()
  local fixture = discoveryFixture()
  local handle = coordinator:request("audio-bank", { bankId = 1 }, "near")
  pump(coordinator, 2)
  Assert.equal(fake.demands[1].key, "source-plan", "the blocked closure demands the source inventory first")
  Assert.isNil(fake.nodes["audio-bank|bankId=1"], "the dependent is not declared before its inventory")
  fake:commit({ family = "source-plan", selector = {} }, fixture["source-plan"])
  pump(coordinator, 3)
  Assert.notNil(coordinator.plan.adopted["source-plan"], "the committed inventory is adopted")
  Assert.notNil(fake.nodes["audio-bank|bankId=1"], "the dependent closure is declared after adoption")
  local demanded = false
  for _, demand in ipairs(fake.demands) do
    demanded = demanded or demand.key == "audio-bank|bankId=1"
  end
  Assert.isTrue(demanded, "the root is demanded once declared")
  Assert.equal(coordinator:observe(handle).state, "pending", "the root settles with its commit")
  commitClosure(fake, coordinator, { family = "audio-bank", selector = { bankId = 1 } })
  pump(coordinator, 3)
  Assert.equal(coordinator:observe(handle).state, "ready", "the root reads ready once committed")
  coordinator:close()
end

function T.a_failed_discovery_fails_the_roots_that_wait_for_it()
  local coordinator, fake = fakeCoordinator()
  local handle = coordinator:request("audio-bank", { bankId = 1 }, "near")
  pump(coordinator, 2)
  fake:failJob({ family = "source-plan", selector = {} }, { code = "BOOM", message = "discovery boom" })
  pump(coordinator, 3)
  local observation = coordinator:observe(handle)
  Assert.equal(observation.state, "failed", "the waiting root fails")
  Assert.isTrue(failureText(observation):find("discovery boom", 1, true) ~= nil, failureText(observation))
  coordinator:close()
end

function T.a_discovery_that_failed_earlier_fails_roots_milestones_and_the_graph_that_ask_later()
  local coordinator, fake = fakeCoordinator()
  local early = coordinator:request("audio-bank", { bankId = 1 }, "near")
  pump(coordinator, 2)
  fake:failJob({ family = "source-plan", selector = {} }, { code = "BOOM", message = "discovery boom" })
  pump(coordinator, 3)
  Assert.equal(coordinator:observe(early).state, "failed", "the waiting root fails")
  local late = coordinator:request("audio-bank", { bankId = 2 }, "near")
  local milestone = coordinator:request("milestone", "startup-audio", "required")
  local field = coordinator:requestField(0, "near")
  coordinator:enableSweep()
  pump(coordinator, 4)
  for name, handle in pairs({ root = late, milestone = milestone, field = field }) do
    local observation = coordinator:observe(handle)
    Assert.equal(observation.state, "failed", "a " .. name .. " asked after the failure fails")
    Assert.isTrue(failureText(observation):find("discovery boom", 1, true) ~= nil, failureText(observation))
  end
  fake:failJob({ family = "mon-layout", selector = {} }, { code = "BOOM", message = "layout boom" })
  pump(coordinator, 4)
  Assert.isTrue(
    failureText({ error = coordinator:sweepFailure() }):find("discovery boom", 1, true) ~= nil,
    "the graph fails with the first cause"
  )
  coordinator:close()
end

function T.milestones_and_fields_waiting_for_a_discovery_fail_with_its_cause()
  local coordinator, fake = fakeCoordinator()
  local milestone = coordinator:request("milestone", "startup-audio", "required")
  local field = coordinator:requestField(0, "near")
  pump(coordinator, 2)
  Assert.equal(coordinator:observe(milestone).state, "pending", "the milestone waits for its inventory")
  Assert.equal(coordinator:observe(field).state, "pending", "the field waits for its inventory")
  fake:failJob({ family = "source-plan", selector = {} }, { code = "BOOM", message = "discovery boom" })
  pump(coordinator, 3)
  for name, handle in pairs({ milestone = milestone, field = field }) do
    local observation = coordinator:observe(handle)
    Assert.equal(observation.state, "failed", "the " .. name .. " fails")
    Assert.isTrue(failureText(observation):find("discovery boom", 1, true) ~= nil, failureText(observation))
  end
  coordinator:close()
end

function T.the_graph_failure_is_reported_once_both_discoveries_settled()
  local coordinator, fake = fakeCoordinator()
  coordinator:enableSweep()
  pump(coordinator, 3)
  fake:failJob({ family = "source-plan", selector = {} }, { code = "BOOM", message = "first boom" })
  pump(coordinator, 3)
  Assert.isNil(coordinator:sweepFailure(), "the graph does not fail while the other discovery is outstanding")
  fake:failJob({ family = "mon-layout", selector = {} }, { code = "BOOM", message = "second boom" })
  pump(coordinator, 3)
  Assert.isTrue(
    failureText({ error = coordinator:sweepFailure() }):find("first boom", 1, true) ~= nil,
    "the graph fails with the first cause once both settled"
  )
  coordinator:close()
end

function T.a_restored_graph_demands_directly_and_reads_inventories_lazily()
  local coordinator, fake = fakeCoordinator({ restored = true })
  local fixture = discoveryFixture()
  for name, inventory in pairs(fixture) do
    fake.nodes[name] = { ref = { family = name, selector = {} }, job = { family = name, selector = {}, depends = {} } }
    fake.order[#fake.order + 1] = name
    fake:commit({ family = name, selector = {} }, inventory)
  end
  local leaf = { family = "audio-bank", selector = { bankId = 1 } }
  fake.nodes["audio-bank|bankId=1"] =
    { ref = leaf, job = { family = "audio-bank", selector = leaf.selector, depends = {} } }
  fake.order[#fake.order + 1] = "audio-bank|bankId=1"
  fake.nodes["audio-catalog"] = {
    ref = { family = "audio-catalog", selector = {} },
    job = { family = "audio-catalog", selector = {}, depends = {} },
  }
  fake.order[#fake.order + 1] = "audio-catalog"
  local handle = coordinator:request("audio-bank", { bankId = 1 }, "required")
  pump(coordinator, 2)
  Assert.equal(#fake.declareCalls, 0, "a restored graph is never declared again")
  Assert.equal(fake.demands[1].key, "audio-bank|bankId=1", "the root is demanded directly")
  Assert.isNil(coordinator.plan.adopted["source-plan"], "no inventory is read for a root that needs none")
  fake:commit(leaf, {})
  pump(coordinator, 2)
  Assert.equal(coordinator:observe(handle).state, "ready", "the demanded root settles")
  local milestone = coordinator:request("milestone", "startup-audio", "required")
  pump(coordinator, 4)
  Assert.notNil(coordinator.plan.adopted["source-plan"], "a milestone that needs audio banks reads the inventory")
  Assert.equal(coordinator:observe(milestone).state, "pending", "the milestone waits for its roots")
  coordinator:close()
end

function T.the_complete_graph_is_declared_in_slices_sealed_once_and_swept_after_quiet()
  local coordinator, fake = fakeCoordinator({ mode = "interactive" })
  local fixture = discoveryFixture()
  coordinator:enableSweep()
  pump(coordinator, 2)
  fake:commit({ family = "source-plan", selector = {} }, fixture["source-plan"])
  fake:commit({ family = "mon-layout", selector = {} }, fixture["mon-layout"])
  local settledRounds = 0
  while fake.sealCalls == 0 and settledRounds < 400 do
    pump(coordinator, 1, 1000 + settledRounds)
    settledRounds = settledRounds + 1
  end
  Assert.equal(fake.sealCalls, 1, "the complete scope is sealed once")
  Assert.isTrue(#fake.declareCalls > 5, "the complete graph is declared in many slices")
  for _, count in ipairs(fake.declareCalls) do
    Assert.isTrue(count <= 100, "a declaration slice is bounded")
  end
  Assert.isTrue(#fake.order > 1000, "the whole job graph is declared")
  Assert.equal(#fake.sweepModes, 0, "the sweep waits for a quiet period")
  coordinator:update(5000, false)
  coordinator:update(5002, false)
  Assert.equal(fake.sweepModes[#fake.sweepModes], "on", "the sweep runs when the player is idle")
  coordinator:request("spawns", {}, "required")
  coordinator:update(5003, false)
  Assert.equal(
    fake.sweepModes[#fake.sweepModes],
    "paused",
    "the sweep pauses while the player's own request is pending"
  )
  coordinator:close()
end

function T.first_play_is_recorded_once_the_scopes_are_sealed()
  local coordinator, fake = fakeCoordinator({ mode = "batch" })
  local fixture = discoveryFixture()
  coordinator:recordFirstPlay()
  coordinator:update(1, true)
  Assert.isNil(fake.firstPlay, "nothing is recorded before the graph is sealed")
  coordinator:update(1.001, true)
  fake:commit({ family = "source-plan", selector = {} }, fixture["source-plan"])
  fake:commit({ family = "mon-layout", selector = {} }, fixture["mon-layout"])
  for round = 1, 6 do
    coordinator:update(1.002 + round * 0.001, true)
  end
  Assert.equal(fake.sealCalls, 1, "recording first play seals the scopes")
  Assert.equal(fake.firstPlay, 1, "first play is recorded exactly once")
  Assert.equal(fake.firstPlayName, "first-play", "the first-play milestone is the one recorded")
  coordinator:close()
end

function T.batch_sweep_runs_without_waiting_for_a_quiet_period()
  local coordinator, fake = fakeCoordinator({ mode = "batch" })
  coordinator:enableSweep()
  coordinator:update(1, true)
  coordinator:update(1.0005, true)
  local fixture = discoveryFixture()
  fake:commit({ family = "source-plan", selector = {} }, fixture["source-plan"])
  fake:commit({ family = "mon-layout", selector = {} }, fixture["mon-layout"])
  for round = 1, 5 do
    coordinator:update(1 + round * 0.001, true)
  end
  Assert.equal(fake.sealCalls, 1, "a batch update declares the whole graph and seals it")
  Assert.equal(fake.sweepModes[#fake.sweepModes], "on", "the batch sweep starts at once")
  fake.sweepState = { settled = true, failure = "sweep boom" }
  coordinator:update(2, true)
  Assert.isTrue(coordinator:sweepSettled(), "the sweep settles from the poll")
  Assert.equal(coordinator:sweepFailure(), "sweep boom", "the sweep failure is reported")
  coordinator:close()
end

function T.composites_demand_their_members_and_fail_with_a_member_cause()
  local coordinator, fake = fakeCoordinator()
  local fixture = discoveryFixture()
  local field = coordinator:requestField(0, "near")
  pump(coordinator, 2)
  fake:commit({ family = "source-plan", selector = {} }, fixture["source-plan"])
  pump(coordinator, 4)
  Assert.notNil(fake.nodes["map|mapId=0"], "the visual map is declared")
  Assert.notNil(fake.nodes["field-cell|index=0|matrixMemberId=0"], "the map's cells are declared")
  local before = #fake.demands
  coordinator:requestField(0, "required")
  pump(coordinator, 2)
  Assert.isTrue(#fake.demands > before, "an upgrade demands every member again at the stronger urgency")
  Assert.equal(coordinator:observe(field).state, "pending", "the composite waits for its members")
  fake:failJob({ family = "map", selector = { mapId = 0 } }, { code = "BOOM", message = "map boom" })
  pump(coordinator, 3)
  local observation = coordinator:observe(field)
  Assert.equal(observation.state, "failed", "a failed member fails the composite")
  Assert.isTrue(failureText(observation):find("map boom", 1, true) ~= nil, failureText(observation))
  coordinator:close()
end

function T.batch_sessions_never_flush_periodically()
  local coordinator, fake = fakeCoordinator({ mode = "batch", snapshot = { state = "dirty", revision = 1 } })
  coordinator:update(1000, false)
  coordinator:update(1010, false)
  coordinator:update(1020, false)
  Assert.equal(fake.flushCalls, 0, "batch sessions leave snapshot writes to the explicit batch flush")
  coordinator:close()
end

function T.interactive_sessions_flush_after_a_quiet_interval_when_dirty()
  local coordinator, fake = fakeCoordinator({ snapshot = { state = "dirty", revision = 1 } })
  coordinator:update(1000, false)
  coordinator:update(1001, false)
  Assert.equal(fake.flushCalls, 0, "a dirty snapshot is not flushed before the quiet interval")
  coordinator:update(1002.5, false)
  Assert.equal(fake.flushCalls, 1, "a dirty snapshot flushes once the quiet interval has passed")
  fake.snapshot = { state = "clean", revision = 1 }
  coordinator:update(1010, false)
  Assert.equal(fake.flushCalls, 1, "a clean snapshot is left alone")
  coordinator:close()
end

function T.failed_snapshot_flush_retries_with_backoff_up_to_a_bound()
  local snapshot = { state = "failed", revision = 1, error = { code = "SNAPSHOT_WRITE_FAILED", message = "disk full" } }
  local coordinator, fake = fakeCoordinator({ snapshot = snapshot })
  coordinator:update(1000, false)
  coordinator:update(1000.1, false)
  coordinator:update(1001, false)
  Assert.isTrue(fake.flushCalls <= 1, "a failed flush is not retried on every update")
  for step = 1, 40 do
    coordinator:update(1001 + step * 10, false)
  end
  Assert.isTrue(fake.flushCalls >= 2, "the failed flush was retried")
  Assert.isTrue(fake.flushCalls <= 6, "flush retries stop at their bound")
  Assert.isTrue(
    failureText({ error = coordinator:flushFailure() }):find("disk full", 1, true) ~= nil,
    "the flush error is reported once with its cause"
  )
  local settled = fake.flushCalls
  coordinator:update(2000, false)
  coordinator:update(3000, false)
  Assert.equal(fake.flushCalls, settled, "no flush attempts happen after the retry bound")
  coordinator:close()
end

return { tests = T }
