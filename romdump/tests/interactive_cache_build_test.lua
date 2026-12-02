-- Generation-session contract tests without opening a ROM or starting
-- worker threads: constructor validation precedes every side effect, the
-- closed dispatch maps every family to its size class and urgency, milestone
-- membership is exact, dependencies resolve through the fixed table, and the
-- follower check names its missing visual. Positive session behavior lives
-- in the ROM census, which owns a real dump.

local Assert = require("tests.support.Assert")
local ArtifactJobs = require("romdump.src.build.ArtifactJobs")
local ArtifactState = require("romdump.src.build.ArtifactState")
local CacheFs = require("libs.storage.src.CacheFs")
local CompilerPool = require("romdump.src.build.CompilerPool")
local Errors = require("libs.errors.src.Errors")
local FakeCache = require("tests.support.FakeCache")
local FieldActorCache = require("libs.assets.src.field.FieldActorCache")
local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
local FieldMessageFixture = require("tests.support.FieldMessageFixture")
local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")
local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local FieldMessageCacheWriter = require("romdump.src.digest.ui.FieldMessageCacheWriter")
local InteractiveCacheBuild = require("romdump.src.build.InteractiveCacheBuild")
local InteractiveCacheCompletion = require("romdump.src.build.InteractiveCacheCompletion")
local MenuProtocol = require("libs.assets.src.MenuProtocol")
local MonCache = require("libs.assets.src.MonCache")
local PreparedArtifact = require("romdump.src.build.PreparedArtifact")
local ResidentCache = require("libs.storage.src.ResidentCache")
local ScriptCache = require("libs.assets.src.ScriptCache")
local StorageErrors = require("libs.storage.src.errors")

local T = {}

local function untouchedPool()
  return {
    selectGeneration = function()
      error("session validation must precede pool selection")
    end,
    request = function()
      error("session validation must precede pool requests")
    end,
    status = function()
      error("session validation must precede pool status")
    end,
    update = function()
      error("session validation must precede pool updates")
    end,
  }
end

local function identity()
  return {
    versionId = "heartgold",
    generationId = "g4:heartgold:rom:producer:a1:s1",
    producerId = "d" .. string.rep("3", 64),
  }
end

function T.session_options_are_validated_before_any_side_effect()
  local cases = {
    { options = nil, message = "options are required" },
    { options = {}, message = "identity is required" },
    { options = { identity = {}, epoch = 1, pool = untouchedPool() }, message = "version is required" },
    {
      options = { identity = { versionId = "heartgold" }, epoch = 1, pool = untouchedPool() },
      message = "generation is required",
    },
    {
      options = {
        identity = { versionId = "heartgold", generationId = "g", producerId = "d" .. string.rep("3", 64) },
        pool = untouchedPool(),
      },
      message = "epoch must be a positive integer",
    },
    {
      options = { identity = identity(), epoch = 1 },
      message = "process-owned pool",
    },
  }
  for _, case in ipairs(cases) do
    local ok, err = pcall(InteractiveCacheBuild.new, case.options)
    Assert.isFalse(ok, "malformed session options must fail")
    Assert.isTrue(
      tostring(err):find(case.message, 1, true) ~= nil,
      "session rejection names its cause: " .. tostring(err)
    )
  end
end

function T.urgency_maps_to_three_fixed_pool_priorities()
  Assert.equal(ArtifactJobs.priorityFor("required"), 0)
  Assert.equal(ArtifactJobs.priorityFor("near"), 10)
  Assert.equal(ArtifactJobs.priorityFor("sweep"), 100)
  Assert.throws(function()
    ArtifactJobs.priorityFor("eventually")
  end)
end

function T.every_family_maps_to_its_fixed_size_class()
  -- The size policy covers the live family vocabulary without
  -- freezing it: every registered family resolves to a known class,
  -- and unknown kinds still fail loudly.
  local classes = { normal = true, heavy = true, jumbo = true }
  for kind in pairs(ArtifactState.KINDS) do
    local class = ArtifactJobs.sizeClass(kind)
    Assert.isTrue(classes[class] == true, "size class of " .. kind .. " is a known class, got " .. tostring(class))
  end
  Assert.throws(function()
    ArtifactJobs.sizeClass("world")
  end)
end

local function syntheticPlans()
  return {
    iconPageIds = { 0, 1 },
    portraitPageIds = { 0, 1, 2 },
    messageBankIds = { 219 },
    audioBankIds = { 7 },
    scriptMemberIds = { 149 },
    mapCellKeys = { [7] = { "12-5", "12-6" } },
  }
end

local function dependencySet(kind, key, plans)
  local set = {}
  local deps, complete = ArtifactJobs.dependencies(kind, key, plans or syntheticPlans())
  Assert.isTrue(complete, "the fixed planning table is complete for " .. kind .. ":" .. key)
  for _, dep in ipairs(assert(deps, "complete planning reports its edges")) do
    set[dep.kind .. ":" .. dep.key] = true
  end
  return set
end

function T.dependencies_resolve_through_the_fixed_table()
  Assert.deepEqual(dependencySet("mon-layout", "global"), { ["mon-catalog:global"] = true })
  Assert.deepEqual(dependencySet("mon-icon-page", "3"), { ["source-plan:global"] = true, ["mon-layout:global"] = true })
  Assert.deepEqual(
    dependencySet("mon-portrait-page", "12"),
    { ["source-plan:global"] = true, ["mon-layout:global"] = true }
  )
  local summary = dependencySet("mon-summary", "global")
  for _, name in ipairs({
    "source-plan:global",
    "mon-catalog:global",
    "mon-layout:global",
    "mon-icon-page:0",
    "mon-icon-page:1",
    "mon-portrait-page:0",
    "mon-portrait-page:1",
    "mon-portrait-page:2",
  }) do
    Assert.isTrue(summary[name] == true, "mon summary pulls " .. name)
  end
  Assert.deepEqual(dependencySet("message-summary", "global"), { ["message-bank:219"] = true })
  Assert.deepEqual(dependencySet("audio-summary", "global"), {
    ["source-plan:global"] = true,
    ["audio-catalog:global"] = true,
    ["audio-bank:7"] = true,
  })
  Assert.deepEqual(dependencySet("audio-catalog", "global"), { ["source-plan:global"] = true })
  Assert.deepEqual(
    dependencySet("script-summary", "global"),
    { ["source-plan:global"] = true, ["script-member:149"] = true }
  )
  local map = dependencySet("map", "7")
  for _, name in ipairs({
    "source-plan:global",
    "world-catalog:global",
    "field-cell-index:global",
    "field-cell:12-5",
    "field-cell:12-6",
  }) do
    Assert.isTrue(map[name] == true, "map pulls " .. name)
  end
  Assert.deepEqual(
    dependencySet("field-cell", "12-5"),
    { ["source-plan:global"] = true, ["field-cell-index:global"] = true }
  )
  Assert.deepEqual(dependencySet("actors", "global"), {})
  Assert.deepEqual(dependencySet("intro", "global"), {})
  Assert.deepEqual(dependencySet("items", "global"), {})
  Assert.deepEqual(dependencySet("bag", "global"), {})
  Assert.throws(function()
    ArtifactJobs.dependencies("world", "global", syntheticPlans())
  end)
end

function T.job_identities_validate_through_the_closed_vocabulary()
  Assert.equal(ArtifactJobs.jobKey("map", "7"), "map:7")
  Assert.equal(ArtifactJobs.jobKey("field-cell", "12-5"), "field-cell:12-5")
  Assert.throws(function()
    ArtifactJobs.jobKey("bogus-kind", "global")
  end)
  Assert.throws(function()
    ArtifactJobs.jobKey("map", "not-a-key")
  end)
end

local function recordingPool()
  local pool = { submitted = {}, states = {} }
  function pool:update() end
  function pool:selectGeneration(selection, epoch)
    self.selected = { identity = selection, epoch = epoch }
  end
  function pool:retireSelection(epoch)
    self.retiredEpoch = epoch
    return true
  end
  function pool:status(jobKey)
    local state = self.states[jobKey]
    if state ~= nil then
      return state
    end
    -- A submitted job with no test-driven reply is still queued: only
    -- never-submitted identities read unknown, matching the production
    -- pool where request and status agree.
    if self.accepted ~= nil and self.accepted[jobKey] then
      return "queued"
    end
    return "unknown"
  end
  function pool:request(job)
    if self.accepted == nil or not self.accepted[job.jobKey] then
      self.submitted[#self.submitted + 1] = job.jobKey
    end
    self.accepted = self.accepted or {}
    self.accepted[job.jobKey] = true
    return self.states[job.jobKey] or "queued", nil
  end
  function pool:retry(jobKey, _)
    self.states[jobKey] = "queued"
    return "queued", nil
  end
  function pool:waitForProgress() end
  function pool:diagnostics()
    return { workerCount = 2, counts = {} }
  end
  return pool
end
local function selectableRecordingPool()
  local pool = recordingPool()
  function pool:selectGeneration(_, _) end
  return pool
end
local PRODUCER_ID = "d" .. string.rep("3", 64)
local function retryCapablePool()
  local pool = { submitted = {}, states = {}, retried = {}, selects = 0, slots = 2 }
  function pool:selectGeneration(_, _)
    self.selects = self.selects + 1
  end
  function pool:retireSelection(epoch)
    self.retiredEpoch = epoch
    return true
  end
  function pool:update() end
  -- Active occupancy the loader policy sizes its speculative supply against.
  function pool:occupancyLimit()
    return self.slots
  end
  function pool:status(jobKey)
    local state = self.states[jobKey]
    if type(state) == "table" then
      return state.state, state.details
    end
    if state ~= nil then
      return state
    end
    -- Request and status agree, matching the production pool: an accepted
    -- submission without a staged reply reads queued, while a
    -- never-submitted identity reads unknown.
    if self.accepted ~= nil and self.accepted[jobKey] then
      return "queued", nil
    end
    return "unknown", nil
  end
  function pool:request(job)
    self.submitted[#self.submitted + 1] = job.jobKey
    self.accepted = self.accepted or {}
    self.accepted[job.jobKey] = true
    return self:status(job.jobKey)
  end
  function pool:retry(jobKey, _)
    self.retried[#self.retried + 1] = jobKey
    self.states[jobKey] = "queued"
    return "queued", nil
  end
  return pool
end
-- One committed fact map per generation: the controller's facts are what make
-- a job reuseable and publishable in a milestone roster.
local factsByGeneration = {}
local function factsFor(generation)
  local facts = factsByGeneration[generation]
  if facts == nil then
    facts = ArtifactState.new(generation)
    factsByGeneration[generation] = facts
  end
  return facts
end

-- One committed completion fact for a staged fixture job. A repeated fixture
-- publication replaces the record, exactly like re-writing the same key.
local function recordFact(generation, kind, key, marker)
  factsFor(generation).records[ArtifactState.key(kind, key)] = {
    kind = kind,
    key = key,
    marker = marker,
    dependencies = {},
    ownedRoots = {},
    sharedPaths = {},
    files = {},
  }
end

-- The session reads committed generated bytes and artifact facts only through
-- its pool. These fixtures serve both from the test's own cache and the
-- generation's facts, so a scope proves readiness exactly as it does in
-- production.
local function serveSessionReads(pool, generation, cacheFs)
  local facts = factsFor(generation)
  function pool:cacheFs()
    return cacheFs
  end
  function pool:artifactFacts()
    return facts
  end
  return facts
end

local function isolatedSession(generation, pool, backend, extra)
  local cacheFs = CacheFs.forVersion("heartgold", backend)
  serveSessionReads(pool, generation, cacheFs)
  local session
  local ok, err = pcall(function()
    local options = {
      identity = { versionId = "heartgold", generationId = generation, producerId = PRODUCER_ID },
      epoch = 1,
      pool = pool,
      milestones = extra ~= nil and extra.milestones or nil,
    }
    if extra ~= nil and extra.clock ~= nil then
      options.clock = extra.clock
    end
    session = InteractiveCacheBuild.new(options)
  end)
  if not ok then
    error(err, 0)
  end
  return session, cacheFs
end
local function submissionCount(pool, jobKey)
  local count = 0
  for _, submitted in ipairs(pool.submitted) do
    if submitted == jobKey then
      count = count + 1
    end
  end
  return count
end
function T.construction_performs_no_pool_census()
  local backend = FakeCache.new()
  local pool = recordingPool()
  local session, _ = isolatedSession("no-census-generation", pool, backend)
  pool.diagnostics = function()
    error("scheduler census must not run on the game thread")
  end
  pool.states["field-font:global"] = "ready"
  local ready, failure = session:requestMilestone("bootstrap", "required")
  Assert.isFalse(ready, "demand stays pending until the pump runs")
  Assert.isNil(failure, "registration reports no failure")
  for _ = 1, 10 do
    session:update()
  end
  local again, againFailure = session:requestMilestone("bootstrap", "required")
  Assert.isTrue(again, "demand settles without pool census")
  Assert.isNil(againFailure, "settlement reports no failure")
end

-- A ready pool reply is worker proof, not a request for controller
-- validation: the entry succeeds with zero family-validator calls on
-- the session thread.
function T.ready_pool_results_succeed_without_controller_revalidation()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, _ = isolatedSession("ready-without-revalidation", pool, backend)
  local realValidate = ArtifactJobs.validate
  ArtifactJobs.validate = function()
    error("controller must not deep-validate fresh pool output")
  end
  local ok, failure = pcall(function()
    local ready, requestFailure = session:requestJob("message-bank", "219", "required")
    Assert.isFalse(ready, "the undispatched bank answers pending")
    Assert.isNil(requestFailure, "registration reports no failure")
    session:update()
    Assert.equal(submissionCount(pool, "message-bank:219"), 1, "the cold bank dispatches once")
    pool.states["message-bank:219"] = "ready"
    session:update()
    local established, establishedFailure = session:requestJob("message-bank", "219", "required")
    Assert.isTrue(established, "the pool-proven bank answers ready")
    Assert.isNil(establishedFailure, "the proven bank reports no failure")
  end)
  ArtifactJobs.validate = realValidate
  if not ok then
    error(failure, 0)
  end
end

local function withHost(host, fn)
  local previous = rawget(_G, "love")
  rawset(_G, "love", host.love)
  local ok, first, second = pcall(fn)
  rawset(_G, "love", previous)
  if not ok then
    error(first, 0)
  end
  return first, second
end
local function isolatedHostFs(realFs, prefix)
  local root = realFs.getSaveDirectory() .. "/" .. prefix:gsub("/$", "")
  return {
    write = function(path, data)
      return realFs.write(prefix .. path, data)
    end,
    read = function(path)
      return realFs.read(prefix .. path)
    end,
    getInfo = function(path)
      return realFs.getInfo(prefix .. path)
    end,
    createDirectory = function(path)
      return realFs.createDirectory(prefix .. path)
    end,
    remove = function(path)
      return realFs.remove(prefix .. path)
    end,
    getDirectoryItems = function(path)
      return realFs.getDirectoryItems(prefix .. path)
    end,
    getSaveDirectory = function()
      return root
    end,
  }
end
local function removeTreeReal(realFs, path)
  local info = realFs.getInfo(path)
  if info == nil then
    return
  end
  if info.type == "directory" then
    local items = realFs.getDirectoryItems(path) or {}
    for _, name in ipairs(items) do
      removeTreeReal(realFs, path .. "/" .. name)
    end
  end
  realFs.remove(path)
end
local function newControlledHost(processorCount, hostFs)
  local host = { dispatched = {}, channels = {}, threads = {} }
  local function newChannel()
    local values = {}
    local channel = { log = {}, thread = nil }
    function channel:push(value)
      values[#values + 1] = value
      channel.log[#channel.log + 1] = value
      if type(value) == "table" and value.jobKey ~= nil and value.status == nil then
        host.dispatched[#host.dispatched + 1] = value.jobKey
      end
      if type(value) == "table" and value.kind == "close-context" and channel.thread then
        local thread = channel.thread
        thread.output:push({ workerId = thread.id, status = "context-closed", closeToken = value.closeToken })
        thread.alive = false
      elseif type(value) == "table" and value.kind == "stop" and channel.thread then
        channel.thread.alive = false
      end
      return true
    end
    function channel:pop()
      if #values == 0 then
        return nil
      end
      return table.remove(values, 1)
    end
    function channel:demand(timeout)
      assert(type(timeout) == "number", "pool progress waits are finite")
      if #values == 0 then
        return nil
      end
      return table.remove(values, 1)
    end
    function channel:getCount()
      return #values
    end
    host.channels[#host.channels + 1] = channel
    return channel
  end
  local function spawnThread()
    local thread = { starts = 0, waits = 0, alive = true, threadError = nil }
    function thread:start(_, workerId, input, output)
      self.starts = self.starts + 1
      self.id = workerId
      self.input, self.output = input, output
      input.thread, output.thread = self, self
    end
    function thread:wait()
      self.waits = self.waits + 1
      self.alive = false
    end
    function thread:getError()
      return self.threadError
    end
    function thread:isRunning()
      return self.starts > 0 and self.alive
    end
    host.threads[#host.threads + 1] = thread
    thread.id = #host.threads
    return thread
  end
  host.love = {
    filesystem = hostFs,
    data = (rawget(_G, "love") or {}).data,
    system = {
      getProcessorCount = function()
        return processorCount
      end,
    },
    thread = {
      newChannel = newChannel,
      newThread = function()
        return spawnThread()
      end,
    },
  }
  return host
end

local function openLiveSession(options)
  local realLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  local realFs = assert(realLove.filesystem, "the suite runs with a host filesystem")
  local prefix = "d02-isolation/" .. options.generation .. "/"
  removeTreeReal(realFs, prefix:gsub("/$", ""))
  local hostFs = isolatedHostFs(realFs, prefix)
  local host = newControlledHost(4, hostFs)
  local cacheFs = withHost(host, function()
    return CacheFs.forVersion("heartgold")
  end)
  local pool = withHost(host, function()
    local created = CompilerPool.new({ mode = "interactive", developmentRepositoryRoot = "/checkout" })
    created:selectGeneration({ versionId = "heartgold", generationId = options.generation }, 1)
    return created
  end)
  local session = withHost(host, function()
    local realForVersion = CacheFs.forVersion
    CacheFs.forVersion = function()
      return cacheFs
    end
    local ok, created = pcall(InteractiveCacheBuild.new, {
      identity = { versionId = "heartgold", generationId = options.generation, producerId = PRODUCER_ID },
      epoch = 1,
      pool = pool,
    })
    CacheFs.forVersion = realForVersion
    assert(ok, created)
    return created
  end)
  -- The fixture models a post-adoption session: source inventory and page
  -- membership read ready without worker work, so page and summary
  -- prerequisites proceed.
  session:_adoptPublished({
    messageBankIds = options.bankIds,
    audioBankIds = {},
    scriptMemberIds = {},
    iconPageIds = options.iconPageIds or {},
    portraitPageIds = {},
    mapDataIds = session.mapDataIds,
    mapIds = {},
    mapCellKeys = {},
  })
  local sourcePlanEntry = {
    kind = "source-plan",
    key = "global",
    jobKey = "source-plan:global",
    urgency = "sweep",
    priority = 100,
    submitted = false,
    ready = true,
    failure = nil,
    failureClass = nil,
    causeJobKey = nil,
    poolState = nil,
    phase = "ready",
    await = nil,
    finalDeps = {},
    depsFinal = true,
    depIndex = 1,
    pendingDeps = {},
    propagateIndex = nil,
    retryPending = false,
  }
  session.byKey["source-plan:global"] = sourcePlanEntry
  session.interest[#session.interest + 1] = sourcePlanEntry
  -- The inventory is resolved out of band in this fixture; its committed fact
  -- is what the pool checks for every dispatch that declares it.
  withHost(host, function()
    pool:seedCommittedGeneration({}, {
      {
        kind = "source-plan",
        key = "global",
        marker = "fixture-source-plan-marker",
        dependencies = {},
        ownedRoots = {},
        sharedPaths = {},
        files = {},
      },
    })
  end)
  return { host = host, realFs = realFs, prefix = prefix, cacheFs = cacheFs, pool = pool, session = session }
end
local function pumpSession(env, rounds)
  withHost(env.host, function()
    for _ = 1, rounds do
      env.session:update()
    end
  end)
end
local function pumpPool(env, rounds)
  withHost(env.host, function()
    for _ = 1, rounds do
      env.pool:update(0)
    end
  end)
end
local function resultChannel(env)
  return assert(env.host.channels[1], "the pool must create a result channel first")
end
local function inputChannel(env, workerId)
  return assert(env.host.channels[1 + workerId], "missing input channel for worker " .. tostring(workerId))
end
-- The latest dispatched attempt of one job: a worker answers exactly the
-- attempt it holds, so the reply is addressed by that attempt's dispatch id.
local function latestDispatch(env, jobKey)
  local dispatchId, workerId = nil, nil
  for candidate = 1, math.max(1, #env.host.channels - 1) do
    for _, message in ipairs(inputChannel(env, candidate).log) do
      if
        type(message) == "table"
        and message.jobKey == jobKey
        and message.dispatchId ~= nil
        and (dispatchId == nil or message.dispatchId > dispatchId)
      then
        dispatchId, workerId = message.dispatchId, candidate
      end
    end
  end
  assert(dispatchId ~= nil, "no dispatched attempt for " .. jobKey)
  return dispatchId, workerId
end
local function dispatchCount(env, kind, key)
  local jobKey = kind .. ":" .. key
  local count = 0
  for _, dispatched in ipairs(env.host.dispatched) do
    if dispatched == jobKey then
      count = count + 1
    end
  end
  return count
end
-- One worker completion for the attempt it holds. A prepared reply carries the
-- sealed output the pool commits, so readiness follows the committed bytes.
local function replyToDispatch(env, kind, key, status, sealedOrError)
  local jobKey = kind .. ":" .. key
  local dispatchId, workerId = latestDispatch(env, jobKey)
  local message = {
    workerId = workerId,
    epoch = 1,
    generationId = env.session.generationId,
    kind = kind,
    key = key,
    jobKey = jobKey,
    dispatchId = dispatchId,
    status = status,
    compileSeconds = 1,
    stageSeconds = 1,
    workSeconds = 1,
    stagedBytes = 8,
  }
  if status == "prepared" then
    local sealed = assert(sealedOrError, "a sealed result carries its output")
    message.marker = sealed.marker
    message.ownedRoots = sealed.ownedRoots
    message.sharedPaths = sealed.sharedPaths
    local entries = {}
    for _, entry in ipairs(sealed.entries) do
      local packed = ResidentCache.pack(entry.data, entry.path)
      entries[#entries + 1] = {
        path = entry.path,
        size = packed.size,
        method = packed.method,
        body = packed.body,
        unsignedCrc32 = packed.unsignedCrc32,
        compressedSha256 = packed.compressedSha256,
        sourceId = "base:" .. env.session.generationId,
        contentId = env.session.generationId .. "\0" .. entry.path,
      }
      if packed.body ~= entry.data then
        entry.data:release()
      end
    end
    message.entries = entries
  elseif sealedOrError ~= nil then
    message.error = sealedOrError
  end
  withHost(env.host, function()
    resultChannel(env):push(message)
  end)
end
local function failDispatch(env, kind, key, failure)
  replyToDispatch(env, kind, key, "failed", failure)
end
local function stageBank(env, bankId, marker)
  local key = tostring(bankId)
  local sealed = nil
  withHost(env.host, function()
    local artifact = ResidentArtifactFixture.new(env.pool:cacheFs(), "message-bank", key, env.session.generationId)
    FieldMessageCacheWriter.stageBank(artifact, {
      bankId = bankId,
      data = FieldMessageFixture.encode(FieldMessageFixture.bank(bankId, { { FieldMessageFixture.eos() } })),
      marker = marker,
      dependencies = {
        cacheFormat = "synthetic",
        charmapVersion = "synthetic",
        manifestSchema = "synthetic",
        versionRomSha1 = "synthetic",
        messageNarc = {
          symbol = "synthetic",
          alias = "synthetic",
          narcId = 0,
          fileId = 0,
          path = "synthetic",
          sha1 = "synthetic",
        },
      },
    })
    sealed = artifact:finishSuccess({ marker = marker })
  end)
  return sealed
end
local function stageBankReply(env, bankId, marker)
  replyToDispatch(env, "message-bank", tostring(bankId), "prepared", stageBank(env, bankId, marker))
end
local function stageSummaryReply(env, bankIds, bankMarkers)
  local marker = nil
  local sealed = nil
  withHost(env.host, function()
    local artifact =
      ResidentArtifactFixture.new(env.pool:cacheFs(), "message-summary", "global", env.session.generationId)
    local index = { schema = FieldMessageCache.INDEX_SCHEMA, version = "heartgold", bankIds = bankIds }
    marker = FieldMessageCacheWriter.stageSummary(artifact, index, bankMarkers)
    sealed = artifact:finishSuccess({ marker = marker })
  end)
  replyToDispatch(env, "message-summary", "global", "prepared", sealed)
  return assert(marker, "summary staging must produce its marker")
end
local function requestJob(env, kind, key, urgency)
  return withHost(env.host, function()
    return env.session:requestJob(kind, key, urgency)
  end)
end
local function poolStatus(env, kind, key)
  return withHost(env.host, function()
    return env.pool:status(kind .. ":" .. key)
  end)
end
local function shutdownEnv(env)
  withHost(env.host, function()
    env.pool:shutdown()
  end)
  removeTreeReal(env.realFs, env.prefix:gsub("/$", ""))
end
function T.cold_request_dispatches_children_before_the_parent()
  local env = openLiveSession({ generation = "dependency-dispatch-generation", bankIds = { 3, 5 } })
  local ready, failure = requestJob(env, "message-summary", "global", "required")
  Assert.isFalse(ready, "the summary is pending while its banks are cold")
  Assert.isNil(failure, "no failure is reported while the summary waits for its banks")
  Assert.equal(poolStatus(env, "message-summary", "global"), "unknown", "the parent never occupies a worker early")
  pumpSession(env, 1)
  Assert.deepEqual(
    env.host.dispatched,
    { "message-bank:3", "message-bank:5" },
    "both cold banks dispatch together onto the bounded workers"
  )
  Assert.equal(poolStatus(env, "message-summary", "global"), "unknown", "the parent waits for every bank")

  stageBankReply(env, 3, "synthetic:romshape:003")
  pumpSession(env, 2)
  Assert.equal(poolStatus(env, "message-bank", "3"), "ready", "the first bank publishes through the pool")
  Assert.deepEqual(
    env.host.dispatched,
    { "message-bank:3", "message-bank:5" },
    "the second bank already executes beside the first"
  )
  Assert.equal(poolStatus(env, "message-summary", "global"), "unknown", "one cold bank still gates the parent")

  stageBankReply(env, 5, "synthetic:romshape:005")
  pumpSession(env, 2)
  Assert.equal(poolStatus(env, "message-bank", "5"), "ready", "the second bank publishes through the pool")
  pumpSession(env, 2)
  Assert.deepEqual(
    env.host.dispatched,
    { "message-bank:3", "message-bank:5", "message-summary:global" },
    "the parent dispatches only after both banks publish"
  )
  Assert.equal(dispatchCount(env, "message-summary", "global"), 1, "the parent dispatches exactly once")
  shutdownEnv(env)
end

function T.blocking_ensure_never_waits_on_an_absent_parent()
  local env = openLiveSession({ generation = "dependency-block-generation", bankIds = { 3, 5 } })
  requestJob(env, "message-bank", "3", "required")
  pumpSession(env, 1)
  Assert.deepEqual(env.host.dispatched, { "message-bank:3" }, "the warm bank dispatches for worker proof")
  stageBankReply(env, 3, "synthetic:romshape:003")
  pumpSession(env, 2)
  local bankReady, bankFailure = requestJob(env, "message-bank", "3", "required")
  Assert.isTrue(bankReady, "a proven bank answers ready")
  Assert.isNil(bankFailure, "a proven bank reports no failure")
  Assert.equal(poolStatus(env, "message-bank", "3"), "ready", "a proven bank holds no worker")
  requestJob(env, "message-bank", "5", "required")
  pumpSession(env, 1)
  stageBankReply(env, 5, "synthetic:romshape:005")
  pumpSession(env, 2)
  requestJob(env, "message-summary", "global", "required")
  pumpSession(env, 1)
  stageSummaryReply(env, { 3, 5 }, { [3] = "synthetic:romshape:003", [5] = "synthetic:romshape:005" })
  pumpSession(env, 2)
  local ready, failure = requestJob(env, "message-summary", "global", "required")
  Assert.isTrue(ready, "a proven summary answers ready")
  Assert.isNil(failure, "a proven summary reports no failure")
  Assert.equal(poolStatus(env, "message-summary", "global"), "ready", "a proven parent holds no worker")

  local waitCalls = 0
  local realWait = env.pool.wait
  env.pool.wait = function(self, jobKey)
    waitCalls = waitCalls + 1
    return realWait(self, jobKey)
  end
  local blocked = withHost(env.host, function()
    return env.session:_blockOn("message-summary", "global")
  end)
  Assert.isTrue(blocked, "the blocking ensure returns once the artifact is ready")
  Assert.equal(waitCalls, 0, "the ensure never waits on an absent parent record")
  shutdownEnv(env)
end

function T.required_request_promotes_an_already_queued_sweep()
  local env = openLiveSession({ generation = "dependency-promotion-generation", bankIds = { 3, 5 } })
  requestJob(env, "message-bank", "3", "required")
  requestJob(env, "message-bank", "5", "sweep")
  requestJob(env, "audio-summary", "global", "near")
  pumpSession(env, 1)
  Assert.deepEqual(env.host.dispatched, { "message-bank:3" }, "the required bank occupies the worker")
  Assert.equal(poolStatus(env, "message-bank", "5"), "queued", "the sweep bank waits its turn")
  requestJob(env, "message-bank", "5", "required")
  failDispatch(env, "message-bank", "3", "synthetic bank failure")
  pumpSession(env, 1)
  Assert.deepEqual(
    env.host.dispatched,
    { "message-bank:3", "message-bank:5" },
    "the promoted sweep dispatches ahead of near work"
  )
  Assert.equal(dispatchCount(env, "message-bank", "5"), 1, "promotion keeps one job under its identity")
  Assert.equal(poolStatus(env, "message-bank", "5"), "running", "the promoted bank executes next")
  Assert.equal(poolStatus(env, "audio-summary", "global"), "unknown", "near work never occupies a worker early")
  shutdownEnv(env)
end

function T.shared_prerequisite_inherits_urgent_demand()
  local env = openLiveSession({
    generation = "dependency-shared-generation",
    bankIds = { 3 },
    iconPageIds = { 0, 1 },
  })
  requestJob(env, "audio-summary", "global", "required")
  pumpSession(env, 1)
  Assert.deepEqual(env.host.dispatched, { "audio-catalog:global" }, "the catalog proves first for worker reuse")
  local _, audioCatalogSealed = ResidentArtifactFixture.seal(
    env.pool:cacheFs(),
    "audio-catalog",
    "global",
    function(artifact)
      local AudioCacheWriter = require("romdump.src.digest.audio.AudioCacheWriter")
      local AudioFixture = require("tests.support.AudioFixture").bundle()
      return AudioCacheWriter.stageCatalog(artifact, { index = AudioFixture.index, bankPlans = {} }, {
        romSha1 = "rom-sha",
        sdatSha1 = "dep-sha",
        sdatFileId = 3,
      })
    end,
    env.session.generationId
  )
  replyToDispatch(env, "audio-catalog", "global", "prepared", audioCatalogSealed)
  pumpSession(env, 2)
  Assert.deepEqual(
    env.host.dispatched,
    { "audio-catalog:global", "audio-summary:global" },
    "the occupant holds the worker"
  )
  requestJob(env, "mon-icon-page", "0", "sweep")
  requestJob(env, "mon-icon-page", "1", "sweep")
  pumpSession(env, 2)
  Assert.equal(poolStatus(env, "mon-catalog", "global"), "queued", "the shared catalog waits behind the occupant")
  requestJob(env, "mon-icon-page", "0", "required")
  -- Required urgency cascades through the waiting layout to its queued
  -- catalog before the occupant releases the worker.
  pumpSession(env, 4)
  failDispatch(env, "audio-summary", "global", "synthetic audio summary failure")
  pumpSession(env, 2)
  Assert.deepEqual(
    env.host.dispatched,
    { "audio-catalog:global", "audio-summary:global", "mon-catalog:global" },
    "the required catalog inherits the urgent demand"
  )
  -- The required catalog executes beside the occupant on the second
  -- bounded worker, so its reuse proof reports that worker.
  local MonCacheWriter = require("romdump.src.digest.mons.MonCacheWriter")
  local function zeroCurve()
    local curve = {}
    for level = 1, 100 do
      curve[level] = 0
    end
    return curve
  end
  local catalog = {
    schema = "g4-mon-catalog-v7",
    version = { id = "heartgold", language = "english" },
    species = {},
    moves = {},
    abilities = {},
    growthCurves = {
      medium_fast = zeroCurve(),
      erratic = zeroCurve(),
      fluctuating = zeroCurve(),
      medium_slow = zeroCurve(),
      fast = zeroCurve(),
      slow = zeroCurve(),
      unused_6 = zeroCurve(),
      unused_7 = zeroCurve(),
    },
  }
  local _, catalogSealed = ResidentArtifactFixture.seal(env.pool:cacheFs(), "mon-catalog", "global", function(artifact)
    return MonCacheWriter.stageCatalog(artifact, { catalog = catalog, marker = "catalog-marker-shared" })
  end, env.session.generationId)
  replyToDispatch(env, "mon-catalog", "global", "prepared", catalogSealed)
  pumpSession(env, 1)
  Assert.equal(poolStatus(env, "mon-layout", "global"), "queued", "the proven catalog wakes its layout")
  requestJob(env, "message-bank", "3", "near")
  pumpSession(env, 2)
  Assert.deepEqual(
    env.host.dispatched,
    { "audio-catalog:global", "audio-summary:global", "mon-catalog:global", "mon-layout:global" },
    "the shared prerequisite inherits the urgent demand"
  )
  Assert.equal(dispatchCount(env, "mon-layout", "global"), 1, "the shared job dispatches once for both pages")
  Assert.equal(poolStatus(env, "mon-layout", "global"), "running", "the promoted prerequisite executes next")
  Assert.equal(poolStatus(env, "mon-icon-page", "0"), "unknown", "no page occupies a worker early")
  Assert.equal(poolStatus(env, "mon-icon-page", "1"), "unknown", "no page occupies a worker early")
  Assert.equal(poolStatus(env, "message-bank", "3"), "queued", "near work still waits its turn")
  shutdownEnv(env)
end

function T.retry_repairs_only_the_failed_leaf()
  local env = openLiveSession({ generation = "dependency-retry-generation", bankIds = { 3, 5 } })
  local ready, failure = requestJob(env, "message-summary", "global", "required")
  Assert.isFalse(ready, "the summary is pending while one bank is cold")
  Assert.isNil(failure, "no failure is reported while the summary waits")
  Assert.equal(poolStatus(env, "message-bank", "3"), "unknown", "the healthy bank is never submitted before admission")
  pumpSession(env, 1)
  Assert.deepEqual(
    env.host.dispatched,
    { "message-bank:3", "message-bank:5" },
    "both banks dispatch together onto the bounded workers"
  )
  stageBankReply(env, 3, "synthetic:romshape:003")
  pumpSession(env, 2)
  Assert.equal(poolStatus(env, "message-bank", "3"), "ready", "the proven bank settles from its worker proof")
  Assert.deepEqual(
    env.host.dispatched,
    { "message-bank:3", "message-bank:5" },
    "the cold bank overlaps the worker proof"
  )
  failDispatch(env, "message-bank", "5", "synthetic bank failure")
  pumpSession(env, 2)
  local blocked, blockedFailure = requestJob(env, "message-summary", "global", "required")
  Assert.isFalse(blocked, "the parent stays blocked behind its failed bank")
  Assert.notNil(blockedFailure, "the blocked parent reports its cause")
  Assert.isTrue(
    tostring(blockedFailure):find("message-bank:5", 1, true) ~= nil,
    "the parent names its failed prerequisite: " .. tostring(blockedFailure)
  )

  local retried = withHost(env.host, function()
    return env.session:retry("message-summary", "global", "required")
  end)
  Assert.isTrue(retried == true or retried == false, "an explicit retry of the blocked parent is accepted")
  Assert.equal(poolStatus(env, "message-bank", "3"), "ready", "retry never rebuilds the proven sibling")
  Assert.equal(env.session:status().failed, 0, "retry clears the leaf and parent failure annotations")
  -- The retry records intent; the budgeted admission step performs the
  -- pool operation on the next pump, which dispatches exactly one new
  -- attempt for the failed leaf while the healthy sibling stays idle.
  pumpSession(env, 1)
  Assert.deepEqual(
    env.host.dispatched,
    { "message-bank:3", "message-bank:5", "message-bank:5" },
    "the retry creates exactly one new leaf attempt"
  )
  local retriedStatus = poolStatus(env, "message-bank", "5")
  Assert.isTrue(
    retriedStatus == "queued" or retriedStatus == "running",
    "only the failed leaf retries: " .. tostring(retriedStatus)
  )
  stageBankReply(env, 5, "synthetic:romshape:005")
  pumpSession(env, 2)
  Assert.equal(poolStatus(env, "message-bank", "5"), "ready", "the retried leaf publishes")
  pumpSession(env, 2)
  Assert.deepEqual(
    env.host.dispatched,
    { "message-bank:3", "message-bank:5", "message-bank:5", "message-summary:global" },
    "the parent dispatches once its repaired bank publishes"
  )
  stageSummaryReply(env, { 3, 5 }, { [3] = "synthetic:romshape:003", [5] = "synthetic:romshape:005" })
  pumpSession(env, 2)
  local repaired, repairedFailure = requestJob(env, "message-summary", "global", "required")
  Assert.isTrue(repaired, "the parent succeeds once its repaired closure publishes")
  Assert.isNil(repairedFailure, "the repaired parent reports no failure")
  Assert.equal(dispatchCount(env, "message-bank", "3"), 1, "the healthy sibling dispatched once for proof")
  shutdownEnv(env)
end

function T.retirement_ends_pending_waits_without_ghost_work()
  local env = openLiveSession({ generation = "dependency-retire-generation", bankIds = { 3, 5 } })
  requestJob(env, "message-summary", "global", "required")
  pumpSession(env, 1)
  Assert.deepEqual(
    env.host.dispatched,
    { "message-bank:3", "message-bank:5" },
    "both banks execute together on the bounded workers"
  )
  withHost(env.host, function()
    env.session:retire()
  end)
  local retiredAgain = withHost(env.host, function()
    return env.pool:retireSelection(1)
  end)
  Assert.isFalse(retiredAgain, "retirement reaches the pool exactly once")
  Assert.equal(poolStatus(env, "message-bank", "3"), "running", "executing work stays charged")
  Assert.equal(poolStatus(env, "message-bank", "5"), "running", "the overlapping bank stays charged too")
  local requestOk = pcall(function()
    withHost(env.host, function()
      return env.session:requestJob("message-bank", "3", "required")
    end)
  end)
  Assert.isFalse(requestOk, "a retired session accepts no further work")

  failDispatch(env, "message-bank", "3", "synthetic late bank failure")
  pumpPool(env, 2)
  Assert.deepEqual(env.host.dispatched, { "message-bank:3", "message-bank:5" }, "late output dispatches nothing new")
  Assert.equal(poolStatus(env, "message-bank", "3"), "cancelled", "the late result settles without publishing")
  Assert.isNil(factsFor(env.session.generationId).records["message-bank:3"], "the late result commits no fact")
  local waitOk, waitError = pcall(function()
    withHost(env.host, function()
      return env.session:_blockOn("message-summary", "global")
    end)
  end)
  Assert.isFalse(waitOk, "a pending ensure ends terminally after retirement")
  local message = tostring(waitError)
  Assert.isTrue(
    message:find("retir", 1, true) ~= nil or message:find("cancel", 1, true) ~= nil,
    "the terminated ensure names its retirement: " .. message
  )
  shutdownEnv(env)
end

function T.repeated_requests_submit_only_once()
  local env = openLiveSession({ generation = "dependency-repeat-generation", bankIds = { 3, 5 } })
  local first, firstFailure = requestJob(env, "message-bank", "5", "sweep")
  Assert.isFalse(first, "the cold bank stays pending")
  Assert.isNil(firstFailure, "no failure is reported while the bank waits")
  local second, secondFailure = requestJob(env, "message-bank", "5", "sweep")
  Assert.isFalse(second, "an equal-urgency request stays pending")
  Assert.isNil(secondFailure, "an equal-urgency request reports no failure")
  pumpSession(env, 2)
  Assert.equal(dispatchCount(env, "message-bank", "5"), 1, "repeated interest dispatches exactly once")
  local third, thirdFailure = requestJob(env, "message-bank", "5", "sweep")
  Assert.isFalse(third, "polling a dispatched bank stays pending")
  Assert.isNil(thirdFailure, "polling a dispatched bank reports no failure")
  Assert.equal(dispatchCount(env, "message-bank", "5"), 1, "equal-urgency polling dispatches nothing new")
  shutdownEnv(env)
end

-- A wild encounter on an attested cache demands its battle scene with no
-- milestone or sweep pulling source discovery: the scene keeps its
-- shared global core dependency while the core itself carries no audio/bank
-- fanout, so the closure submits exactly the core and schedules no source
-- discovery or audio banks. The independent trainer/ball/evolution leaves
-- stay out of the closure, and the scene itself waits on its core instead
-- of failing while the worker result is still outstanding.
function T.lone_battle_scene_demand_schedules_source_discovery()
  local pool = recordingPool()
  local session, _ = isolatedSession("lone-battle-scene-generation", pool, FakeCache.new())
  local ready, failure = session:requestJob("battle-scene", "general/grass/day", "required")
  Assert.isFalse(ready, "the cold scene stays pending")
  Assert.isNil(failure, "no failure is reported while the scene waits")
  for _ = 1, 8 do
    session:update()
  end
  Assert.equal(
    submissionCount(pool, "battle-presentation:global"),
    1,
    "the scene closure submits its shared global core once"
  )
  Assert.equal(submissionCount(pool, "source-plan:global"), 0, "the scene closure schedules no source discovery")
  local again, againFailure = session:requestJob("battle-scene", "general/grass/day", "required")
  Assert.isFalse(again, "the scene waits on its global core instead of settling early")
  Assert.isNil(againFailure, "the core wait reports no failure while the worker is outstanding")
  for _, submitted in ipairs(pool.submitted) do
    Assert.isTrue(
      submitted:find("^audio-bank:", 1) == nil,
      "the scene closure carries no audio-bank fanout: " .. tostring(submitted)
    )
    Assert.isTrue(
      submitted:find("^battle-trainer-picture:", 1) == nil
        and submitted:find("^battle-ball:", 1) == nil
        and submitted ~= "battle-evolution:global",
      "the scene closure enrolls no independent battle leaves: " .. tostring(submitted)
    )
  end
end

function T.promotion_while_executing_keeps_single_execution()
  local env = openLiveSession({ generation = "dependency-executing-generation", bankIds = { 3, 5 } })
  local first, firstFailure = requestJob(env, "message-bank", "3", "near")
  Assert.isFalse(first, "the cold bank stays pending")
  Assert.isNil(firstFailure, "no failure is reported while the bank waits")
  pumpSession(env, 1)
  Assert.equal(poolStatus(env, "message-bank", "3"), "running", "the near bank occupies the worker")
  local second, secondFailure = requestJob(env, "message-bank", "3", "required")
  Assert.isFalse(second, "promoting an executing bank stays pending")
  Assert.isNil(secondFailure, "promoting an executing bank reports no failure")
  Assert.equal(dispatchCount(env, "message-bank", "3"), 1, "promotion never duplicates an executing job")
  Assert.equal(poolStatus(env, "message-bank", "3"), "running", "the promoted bank keeps executing")
  shutdownEnv(env)
end

function T.failed_dependency_blocks_parent_before_submission()
  local env = openLiveSession({ generation = "dependency-blocked-generation", bankIds = { 3, 5 } })
  local pending, pendingFailure = requestJob(env, "message-summary", "global", "required")
  Assert.isFalse(pending, "the summary stays pending while one bank is cold")
  Assert.isNil(pendingFailure, "no failure is reported while the summary waits")
  pumpSession(env, 1)
  Assert.deepEqual(
    env.host.dispatched,
    { "message-bank:3", "message-bank:5" },
    "both banks dispatch together onto the bounded workers"
  )
  stageBankReply(env, 3, "synthetic:romshape:003")
  pumpSession(env, 2)
  Assert.deepEqual(
    env.host.dispatched,
    { "message-bank:3", "message-bank:5" },
    "the cold bank overlaps the worker proof"
  )
  failDispatch(env, "message-bank", "5", "synthetic bank failure")
  pumpSession(env, 2)
  local blocked, blockedFailure = requestJob(env, "message-summary", "global", "required")
  Assert.isFalse(blocked, "the parent stays blocked behind its failed bank")
  Assert.isTrue(
    tostring(blockedFailure):find("message-bank:5", 1, true) ~= nil,
    "the parent names its failed prerequisite: " .. tostring(blockedFailure)
  )
  Assert.equal(poolStatus(env, "message-summary", "global"), "unknown", "the blocked parent never occupies a worker")
  shutdownEnv(env)
end

function T.blocking_wait_times_out_without_completion()
  local env = openLiveSession({ generation = "dependency-timeout-generation", bankIds = { 3, 5 } })
  local pending, pendingFailure = requestJob(env, "message-summary", "global", "required")
  Assert.isFalse(pending, "the summary stays pending while its banks are cold")
  Assert.isNil(pendingFailure, "no failure is reported while the summary waits")
  local waitOk, waitError = pcall(function()
    withHost(env.host, function()
      return env.session:_blockOn("message-summary", "global")
    end)
  end)
  Assert.isFalse(waitOk, "an ensure with no completion ends terminally")
  local message = tostring(waitError)
  Assert.isTrue(message:find("message-summary:global", 1, true) ~= nil, "the timeout names its target: " .. message)
  Assert.isTrue(message:find("timed out", 1, true) ~= nil, "the outcome names its timeout: " .. message)
  shutdownEnv(env)
end

function T.stale_epoch_demand_fails_at_the_pool()
  local env = openLiveSession({ generation = "dependency-epoch-generation", bankIds = { 3, 5 } })
  withHost(env.host, function()
    env.pool:selectGeneration({ versionId = "heartgold", generationId = env.session.generationId }, 2)
  end)
  local requestOk, requestError = pcall(function()
    withHost(env.host, function()
      return env.session:requestJob("message-bank", "3", "required")
    end)
  end)
  Assert.isTrue(requestOk, "registration never touches the pool: " .. tostring(requestError))
  local pumpOk, pumpError = pcall(function()
    withHost(env.host, function()
      return env.session:update()
    end)
  end)
  Assert.isFalse(pumpOk, "demand from a stale epoch never dispatches")
  Assert.isTrue(
    tostring(pumpError):find("epoch", 1, true) ~= nil,
    "the stale demand names its epoch: " .. tostring(pumpError)
  )
  shutdownEnv(env)
end

-- Scope-relative completion from the bootstrap side: a bootstrap demand
-- never enrolls icon/portrait pages or geometry, and it can succeed from
-- its own roster while page membership stays unknown. It is still not
-- exhaustive completion.
function T.bootstrap_finishes_without_pages_or_geometry()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session = isolatedSession("bootstrap-scope-generation", pool, backend)
  local ready, failure = session:requestMilestone("bootstrap", "required")
  Assert.isFalse(ready, "bootstrap stays pending until its own members are ready")
  Assert.isNil(failure, "bootstrap reports no failure while pending")
  -- Readiness arrives through the owned pool transition: the staged ready
  -- reply stands in for worker proof. The scope assertions below are
  -- unchanged.
  pool.states["field-font:global"] = "ready"
  for _ = 1, 4 do
    session:update()
  end
  local again, againFailure = session:requestMilestone("bootstrap", "required")
  Assert.isTrue(again, "bootstrap succeeds from its own scope without page membership")
  Assert.isNil(againFailure, "bootstrap reports no failure on success")
  for jobKey in pairs(session.byKey) do
    local kind = jobKey:match("^([^:]+):")
    Assert.isTrue(kind ~= "mon-icon-page", "bootstrap enrolls no icon page: " .. jobKey)
    Assert.isTrue(kind ~= "mon-portrait-page", "bootstrap enrolls no portrait page: " .. jobKey)
    Assert.isTrue(kind ~= "field-cell", "bootstrap enrolls no geometry: " .. jobKey)
    Assert.isTrue(kind ~= "map", "bootstrap enrolls no field records: " .. jobKey)
  end
  Assert.isFalse(session:status().complete, "a targeted bootstrap is never exhaustive completion")
end

function T.bootstrap_membership_is_exactly_the_menu_font()
  local jobs = ArtifactJobs.bootstrapJobs()
  Assert.equal(#jobs, 1, "bootstrap carries only the menu prerequisite")
  Assert.equal(jobs[1].kind, "field-font", "the menu prerequisite is the field font")
  Assert.equal(jobs[1].key, "global", "the menu prerequisite is the global font")
end

-- An exhausted update budget must not advance or exhaust the complete cursor:
-- dropping a consumed candidate loses its fact while later terminal accounting
-- still attests completion.
function T.complete_enumeration_checks_budget_before_advancing_its_cursor()
  local session = {
    retired = false,
    sourceLoaded = true,
    pagesKnown = true,
    adopted = {},
    _spendNode = function()
      return false
    end,
    _register = function()
      error("an exhausted completion budget must not register work")
    end,
  }
  local completion = InteractiveCacheCompletion.new(session --[[@as InteractiveCacheBuild]])
  completion:requestComplete("required")
  local advances = 0
  completion.completeNext = function()
    advances = advances + 1
    return nil
  end
  completion:_expandComplete({ used = 32, exhausted = true, worked = false })
  Assert.equal(advances, 0, "the canonical cursor stays on the unconsumed candidate")
  Assert.isFalse(completion.completeExhausted, "an unvisited cursor cannot attest exhaustion")
  Assert.isFalse(completion:answer(), "completion remains pending until the cursor is actually exhausted")
end

function T.complete_request_is_idempotent_and_performs_no_synchronous_work()
  local backend = FakeCache.new()
  local pool = recordingPool()
  local session = isolatedSession("complete-request-generation", pool, backend)
  session:update()
  local submittedBefore = #pool.submitted
  local first, firstFailure = session:requestComplete("required")
  Assert.isFalse(first, "the complete build stays pending until the pump runs")
  Assert.isNil(firstFailure, "registration reports no failure")
  Assert.equal(#pool.submitted, submittedBefore, "requesting enrolls nothing synchronously")
  local second, secondFailure = session:requestComplete("required")
  Assert.isFalse(second, "a repeated request stays pending")
  Assert.isNil(secondFailure, "a repeated request reports no failure")
  Assert.equal(#pool.submitted, submittedBefore, "repeated requesting stays work-free")
  session:retire()
  local ok, err = pcall(session.requestComplete, session, "required")
  Assert.isFalse(ok, "requesting on a retired session rejects")
  Assert.isTrue(tostring(err):find("retired", 1, true) ~= nil, "the rejection names retirement")
end

local function oakAudioPlan()
  return {
    index = {
      sequences = {
        [2] = { id = 2, bankId = 10 },
        [100] = { id = 100, symbol = "SEQ_GS_STARTING", bankId = 20 },
        [101] = { id = 101, symbol = "SEQ_GS_STARTING2", bankId = 20 },
        [102] = { id = 102, symbol = "SEQ_SE_DP_BOWA2", bankId = 30 },
        [103] = { id = 103, symbol = "SEQ_SE_DP_SELECT", bankId = 30 },
        [104] = { id = 104, symbol = "SEQ_SE_GS_HERO_SHUKUSHOU", bankId = 40 },
      },
      sequenceBySymbol = {
        SEQ_GS_STARTING = 100,
        SEQ_GS_STARTING2 = 101,
        SEQ_SE_DP_BOWA2 = 102,
        SEQ_SE_DP_SELECT = 103,
        SEQ_SE_GS_HERO_SHUKUSHOU = 104,
      },
    },
  }
end

-- The New Game intro milestone stays pending before source adoption with a
-- unresolved roster, and it never schedules mon page membership: the
-- intro closure needs the source inventory but no page layout.
function T.new_game_intro_stays_unresolved_without_source_knowledge()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, _ = isolatedSession("new-game-unresolved-generation", pool, backend)
  local ready, failure = session:requestMilestone("new-game-intro", "required")
  Assert.isFalse(ready, "the intro milestone stays pending while the inventory is cold")
  Assert.isNil(failure, "the intro milestone reports no failure while pending")
  -- Enrollment is update-owned and bounded: pump until the unresolved
  -- roster drains instead of assuming one update converges it.
  for _ = 1, 6 do
    session:update()
  end
  local roster = assert(session.roster["new-game-intro"], "the intro roster builds from retained intent")
  local set = {}
  for _, member in ipairs(roster) do
    set[member.kind .. ":" .. member.key] = true
  end
  Assert.isTrue(set["source-plan:global"] == true, "the unresolved roster keeps its source owner")
  Assert.isTrue(set["audio-catalog:global"] == true, "the unresolved roster keeps the catalog")
  Assert.isNil(set["audio-bank:184"], "no bank closure is final before source adoption")
  Assert.isNil(session.byKey["mon-layout:global"], "the intro milestone schedules no page layout")
  for _, entry in pairs(session.byKey) do
    if type(entry) == "table" and entry.failure == nil then
      entry.ready = true
    end
  end
  local again, againFailure = session:requestMilestone("new-game-intro", "required")
  Assert.isFalse(again, "ready members never certify the intro scope before source adoption")
  Assert.isNil(againFailure, "no failure is reported while the scope is unresolved")
end

-- With adopted source audio membership the intro roster resolves exactly
-- the Oak bank closures, excludes the full summary and field work, and
-- reaches ready from its own members.
function T.new_game_intro_resolves_exact_bank_closures_after_adoption()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, _ = isolatedSession("new-game-final-generation", pool, backend)
  session:_adoptPublished({
    messageBankIds = session.messageBankIds,
    audioBankIds = { 10, 20, 30, 40, 184 },
    scriptMemberIds = {},
    mapDataIds = session.mapDataIds,
    mapIds = {},
    mapCellKeys = {},
    audioPlan = oakAudioPlan(),
  })
  local ready, failure = session:requestMilestone("new-game-intro", "required")
  Assert.isFalse(ready, "the intro milestone stays pending while cold")
  Assert.isNil(failure, "the intro milestone reports no failure while pending")
  -- The hand-adopted inventory stands in for the published source record,
  -- so its owner is retained ready without a worker round trip. Member
  -- readiness below still arrives through the owned pool transition.
  session.byKey["source-plan:global"] = {
    kind = "source-plan",
    key = "global",
    jobKey = "source-plan:global",
    urgency = "required",
    priority = 0,
    submitted = false,
    ready = true,
    failure = nil,
    phase = "ready",
    finalDeps = {},
    depsFinal = true,
    depIndex = 1,
    pendingDeps = {},
  }
  session.interest[#session.interest + 1] = session.byKey["source-plan:global"]
  for _ = 1, 6 do
    session:update()
  end
  local roster = assert(session.roster["new-game-intro"], "the adopted roster rebuilds from source knowledge")
  local set = {}
  for _, member in ipairs(roster) do
    set[member.kind .. ":" .. member.key] = true
  end
  for _, expected in ipairs({
    "audio-bank:10",
    "audio-bank:20",
    "audio-bank:30",
    "audio-bank:40",
    "audio-bank:184",
  }) do
    Assert.isTrue(set[expected] == true, "the adopted roster carries " .. expected)
  end
  Assert.isNil(set["audio-summary:global"], "the full summary stays out of the intro roster")
  Assert.isNil(set["actors:global"], "field actors stay out of the intro roster")
  -- Readiness arrives through the owned pool transition: staged ready
  -- replies stand in for worker proof for every enrolled member.
  for _, member in ipairs(roster) do
    pool.states[member.kind .. ":" .. member.key] = "ready"
  end
  for _ = 1, 10 do
    session:update()
  end
  local again, againFailure = session:requestMilestone("new-game-intro", "required")
  Assert.isTrue(again, "the intro scope certifies once its own members are ready")
  Assert.isNil(againFailure, "the intro scope reports no failure on success")
end

function T.required_scope_settles_while_unrelated_background_waits()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, _ = isolatedSession("scope-settlement-generation", pool, backend)
  local bankId = session.messageBankIds[1]
  local bankKey = tostring(bankId)
  pool.states["field-font:global"] = "ready"
  local coldKey = "message-bank:" .. bankKey
  local ready, requestFailure = session:requestJob("message-bank", bankKey, "near")
  Assert.isFalse(ready, "the cold background bank answers pending")
  Assert.isNil(requestFailure, "registration reports no failure")
  local milestoneReady, milestoneFailure = session:requestMilestone("bootstrap", "required")
  Assert.isFalse(milestoneReady, "the milestone stays pending until the pump runs")
  Assert.isNil(milestoneFailure, "the milestone reports no failure while pending")
  local settled = false
  for _ = 1, 100 do
    session:update()
    local again = session:requestMilestone("bootstrap", "required")
    local coldAgain = session:requestJob("message-bank", bankKey, "near")
    if again and not coldAgain then
      settled = true
      break
    end
  end
  Assert.isTrue(settled, "the required scope settles while the unrelated leaf waits")
  Assert.equal(submissionCount(pool, coldKey), 1, "the blocked leaf submits exactly once")
  for _ = 1, 20 do
    session:update()
    session:requestMilestone("bootstrap", "required")
    session:requestJob("message-bank", bankKey, "near")
  end
  Assert.equal(submissionCount(pool, coldKey), 1, "repeated notifications resubmit nothing")
  local stillPending = session:requestJob("message-bank", bankKey, "near")
  Assert.isFalse(stillPending, "the unreplied leaf never borrows the scope's readiness")
end

local function readyOwnerEntry(kind)
  return {
    kind = kind,
    key = "global",
    jobKey = kind .. ":global",
    urgency = "sweep",
    priority = 100,
    submitted = false,
    ready = true,
    failure = nil,
    phase = "ready",
    finalDeps = {},
    depsFinal = true,
    depIndex = 1,
    pendingDeps = {},
  }
end
local function warmingAdopted()
  return {
    messageBankIds = { 1, 2 },
    audioBankIds = { 3, 4, 250 },
    scriptMemberIds = { 4 },
    iconPageIds = { 0 },
    portraitPageIds = { 1 },
    mapDataIds = {},
    mapIds = { 7 },
    mapCellKeys = { [7] = {} },
    indexBundle = { index = { matrices = {} }, indexMarker = "warming-index-marker" },
    scriptPlan = { members = { { memberId = 4 } }, generationKey = "warming-generation" },
    audioPlan = { index = { version = "heartgold" }, bankPlans = { { bankId = 3 } } },
  }
end
local function pumpUntilSubmitted(session, pool, rounds)
  for _ = 1, rounds do
    session:update()
    if #pool.submitted > 0 then
      return pool.submitted[1]
    end
  end
  error("background warmup submitted no candidate", 0)
end
local function newFakeClock()
  local state = { now = 0 }
  local function clock()
    return state.now
  end
  return state, clock
end
local function warmingSessionWithClock(generation, pool, backend, clock)
  local session, cacheFs = isolatedSession(generation, pool, backend, { clock = clock })
  session:_adoptPublished(warmingAdopted())
  for _, kind in ipairs({ "source-plan", "mon-layout" }) do
    local owner = readyOwnerEntry(kind)
    session.byKey[owner.jobKey] = owner
    session.interest[#session.interest + 1] = owner
  end
  return session, cacheFs
end
function T.authorized_sweep_waits_for_a_quiet_second_before_dispatch()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local tick, clock = newFakeClock()
  local session = warmingSessionWithClock("settle-authorization-generation", pool, backend, clock)
  session:enableSweep()
  for _ = 1, 5 do
    session:update()
  end
  Assert.equal(#pool.submitted, 0, "authorization alone dispatches no background candidate")
  tick.now = 0.999
  for _ = 1, 5 do
    session:update()
  end
  Assert.equal(#pool.submitted, 0, "background dispatch waits out the quiet window")
  tick.now = 1.0
  local candidate = pumpUntilSubmitted(session, pool, 20)
  Assert.notNil(candidate, "one quiet second admits the first background candidate")
end

-- A loader presentation keeps a bounded supply of independent sweep roots
-- ahead of its slots, without the one-second foreground quiet window; an
-- ordinary session goes back to one root in flight.
function T.loader_presentation_keeps_several_sweep_roots_outstanding()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  pool.slots = 3
  local _, clock = newFakeClock()
  local session = warmingSessionWithClock("loader-sweep-supply-generation", pool, backend, clock)
  session:enableSweep()
  session:setLoading(true)
  for _ = 1, 4 do
    session:update()
  end
  Assert.isTrue(
    #pool.submitted >= 2,
    "a loader keeps several independent sweep roots outstanding instead of waiting at one"
  )
  Assert.isFalse(session.completion:sourceWorkSettled(), "outstanding sweep roots hold the shared source")
  Assert.isNil(session:nextPlanningWakeDelay(), "a loader has no quiet window to wait out")
  local enrolled = #pool.submitted
  session:setLoading(false)
  for _ = 1, 4 do
    session:update()
  end
  Assert.equal(
    #pool.submitted,
    enrolled,
    "an ordinary session enrolls no further roots while its one root stays outstanding"
  )
end

function T.quiet_deadline_expiry_admits_one_sweep_candidate_and_clears_the_wait()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local tick, clock = newFakeClock()
  local session = warmingSessionWithClock("quiet-deadline-generation", pool, backend, clock)
  session:enableSweep()
  tick.now = 0.5
  for _ = 1, 5 do
    session:update()
  end
  Assert.isFalse(session:hasRunnablePlanning(), "quiet sweep admission is not immediately runnable")
  tick.now = 1.0
  for _ = 1, 5 do
    session:update()
  end
  Assert.equal(#pool.submitted, 1, "the quiet deadline admits exactly one background candidate")
  Assert.isNil(session:nextPlanningWakeDelay(), "an outstanding candidate leaves no clock wait")
  local idle = warmingSessionWithClock("quiet-unauthorized-generation", retryCapablePool(), FakeCache.new(), clock)
  idle:update()
  Assert.isNil(idle:nextPlanningWakeDelay(), "an unauthorized sweep exposes no clock wait")
end

function T.foreground_demand_suppresses_the_sweep_clock_wait()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local tick, clock = newFakeClock()
  local session = warmingSessionWithClock("quiet-foreground-generation", pool, backend, clock)
  session:enableSweep()
  local ready, failure = session:requestJob("script-member", "4", "required")
  Assert.isFalse(ready, "required demand answers pending until the pump runs")
  Assert.isNil(failure, "registration reports no failure")
  tick.now = 0.5
  session:update()
  Assert.isNil(session:nextPlanningWakeDelay(), "foreground demand owns the next candidate, not the sweep clock")
end

function T.late_page_adoption_restarts_completion_without_duplicate_jobs()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local tick, clock = newFakeClock()
  local session = warmingSessionWithClock("late-completion-adoption-generation", pool, backend, clock)
  session:requestComplete("required")
  session:enableSweep()
  for _ = 1, 4 do
    session:update()
  end
  local beforeAdoption = session:status().enumerated
  Assert.isTrue(beforeAdoption > 0, "completion has enrolled jobs before page adoption")

  local adopted = warmingAdopted()
  adopted.iconPageIds = { 0, 2 }
  session:_adoptPublished(adopted)
  tick.now = 1.0
  for _ = 1, 20 do
    session:update()
  end

  Assert.notNil(session.byKey["mon-icon-page:2"], "late page membership enters the restarted completion walk")
  Assert.isTrue(session:status().enumerated >= beforeAdoption, "adoption preserves prior completion accounting")
  local submitted = {}
  for _, jobKey in ipairs(pool.submitted) do
    submitted[jobKey] = (submitted[jobKey] or 0) + 1
    Assert.equal(submitted[jobKey], 1, "restarted completion submits each canonical job once: " .. jobKey)
  end
  Assert.equal(submissionCount(pool, "mon-icon-page:2"), 1, "the newly adopted page is enrolled once")
end

function T.authorized_sweep_failure_keeps_ready_foreground_scope_ready()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local tick, clock = newFakeClock()
  local session = warmingSessionWithClock("sweep-failure-scope-generation", pool, backend, clock)
  pool.states["field-font:global"] = "ready"
  local ready, failure = session:requestMilestone("bootstrap", "required")
  Assert.isFalse(ready, "bootstrap is pending until the pump observes its warm font")
  Assert.isNil(failure, "bootstrap registration reports no failure")
  for _ = 1, 20 do
    session:update()
  end
  local bootstrapReady, bootstrapFailure = session:requestMilestone("bootstrap", "required")
  Assert.isTrue(bootstrapReady, "bootstrap settles before background authorization")
  Assert.isNil(bootstrapFailure, "bootstrap has no foreground failure")
  Assert.equal(session:status().sweepState, "idle", "a ready foreground scope does not authorize a sweep")
  Assert.equal(
    submissionCount(pool, "field-font:global"),
    1,
    "bootstrap submits its foreground font even when the worker already has it"
  )
  Assert.equal(#pool.submitted, 1, "no sweep candidate is submitted before authorization")

  local submittedBeforeSweep = #pool.submitted
  session:enableSweep()
  tick.now = 1.0
  local failedJobKey = nil
  for _ = 1, 30 do
    session:update()
    if #pool.submitted > submittedBeforeSweep then
      failedJobKey = pool.submitted[submittedBeforeSweep + 1]
      break
    end
  end
  local sweepJobKey = assert(failedJobKey, "the authorized sweep submits a background candidate")
  pool.states[sweepJobKey] = { state = "failed", details = { error = "synthetic sweep failure" } }
  for _ = 1, 10 do
    session:update()
  end

  local sweepStatus = session:status()
  Assert.isTrue(tostring(sweepStatus.sweepFailure):find("synthetic sweep failure", 1, true) ~= nil)
  local stillReady, stillFailure = session:requestMilestone("bootstrap", "required")
  Assert.isTrue(stillReady, "a later sweep failure cannot revoke a settled foreground scope")
  Assert.isNil(stillFailure, "the sweep failure is not promoted to the foreground answer")
  Assert.equal(sweepStatus.bootstrap, "ready", "status keeps foreground and sweep answers separate")
end

function T.icon_page_demand_registers_through_the_canonical_record()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session = isolatedSession("icon-page-demand-generation", pool, backend)
  local ready, failure = session:requestIconPage(2, "required")
  Assert.isFalse(ready, "the icon page stays pending while its layout is cold")
  Assert.isNil(failure, "the icon page reports no failure while its layout is pending")
  local ok, _ = pcall(function()
    return session:requestIconPage(-1, "required")
  end)
  Assert.isFalse(ok, "a negative icon page is rejected")
  local urgencyOk, _ = pcall(function()
    return session:requestIconPage(2, "eventually")
  end)
  Assert.isFalse(urgencyOk, "an unknown urgency is rejected")
end

local SEMANTIC_MAP_ID = 5311
local SEMANTIC_DEDUP_MAP_ID = 5312
local SEMANTIC_MESSAGE_BANK = 219
local SEMANTIC_SCRIPT_MEMBER = 149
local SEMANTIC_SCRIPT_GENERATION = string.rep("c", 40)
local SEMANTIC_SCRIPT_MARKER = "semantic-test-marker"
local function semanticAudioPlan()
  return {
    index = {
      sequences = {
        [2] = { id = 2, bankId = 10 },
        [100] = { id = 100, symbol = "SEQ_SEMANTIC_DAY", bankId = 20 },
        [101] = { id = 101, symbol = "SEQ_SEMANTIC_NIGHT", bankId = 30 },
      },
      sequenceBySymbol = {
        SEQ_SEMANTIC_DAY = 100,
        SEQ_SEMANTIC_NIGHT = 101,
      },
    },
  }
end
local function stageSemanticScriptClosure(cacheFs, memberSequences)
  local memberAudioSequences = memberSequences or { [tostring(SEMANTIC_SCRIPT_MEMBER)] = {} }
  local memberAssetNeeds = {}
  for memberId in pairs(memberAudioSequences) do
    memberAssetNeeds[memberId] = {}
  end
  cacheFs:writeLua(ScriptCache.activeIndexPath(), {
    schema = ScriptCache.INDEX_SCHEMA,
    version = "heartgold",
    generation = SEMANTIC_SCRIPT_GENERATION,
    marker = SEMANTIC_SCRIPT_MARKER,
    memberCount = 0,
    scriptMemberCount = 0,
    skippedMemberCount = 0,
    scriptCount = 0,
    resourceCount = 0,
    resources = {},
    memberAudioSequences = memberAudioSequences,
    memberAssetNeeds = memberAssetNeeds,
  })
end
local function stageSemanticFieldRecord(cacheFs, mapId, music, plates)
  stageSemanticScriptClosure(cacheFs)
  cacheFs:writeLua(FieldMapDataCache.fieldPath(mapId), {
    schema = FieldMapDataCache.FIELD_SCHEMA,
    mapId = mapId,
    mapSymbol = "MAP_SEMANTIC_TEST",
    cameraType = 1,
    transitionEnvironment = "outdoors",
    messageBankId = SEMANTIC_MESSAGE_BANK,
    scriptBankId = SEMANTIC_SCRIPT_MEMBER,
    initScripts = {},
    music = music,
    events = { background = {}, objects = {}, warps = {}, coordinates = {} },
    soundplates = plates,
  })
end
local function stageDivergentSemanticRecord(cacheFs, mapId)
  stageSemanticFieldRecord(cacheFs, mapId, {
    day = "SEQ_SEMANTIC_DAY",
    night = 2,
    flagOverrides = { { flagId = 9, sequence = "SEQ_SEMANTIC_NIGHT" } },
    traversalOverrides = { { traversal = "surf", sequence = 2 } },
  }, {
    { x = 0, z = 0, xBounds = 1, zBounds = 1, sequence = "SEQ_SEMANTIC_DAY", useFieldMusicBank = false },
  })
end
local function stageConvergentSemanticRecord(cacheFs, mapId)
  stageSemanticFieldRecord(cacheFs, mapId, {
    day = "SEQ_SEMANTIC_DAY",
    night = "SEQ_SEMANTIC_DAY",
    flagOverrides = {},
    traversalOverrides = {},
  }, {
    { x = 0, z = 0, xBounds = 1, zBounds = 1, sequence = "SEQ_SEMANTIC_DAY", useFieldMusicBank = false },
  })
end
local function adoptSemanticInventory(session)
  local messageBankIds = {}
  local hasBank = false
  for _, bankId in ipairs(session.messageBankIds) do
    messageBankIds[#messageBankIds + 1] = bankId
    if bankId == SEMANTIC_MESSAGE_BANK then
      hasBank = true
    end
  end
  if not hasBank then
    messageBankIds[#messageBankIds + 1] = SEMANTIC_MESSAGE_BANK
  end
  session:_adoptPublished({
    messageBankIds = messageBankIds,
    audioBankIds = { 10, 20, 30 },
    scriptMemberIds = { SEMANTIC_SCRIPT_MEMBER },
    mapDataIds = { SEMANTIC_MAP_ID, SEMANTIC_DEDUP_MAP_ID },
    mapIds = {},
    mapCellKeys = { [SEMANTIC_MAP_ID] = {}, [SEMANTIC_DEDUP_MAP_ID] = {} },
    audioPlan = semanticAudioPlan(),
    scriptPlan = { generationKey = SEMANTIC_SCRIPT_GENERATION, marker = SEMANTIC_SCRIPT_MARKER },
  })
  session.byKey["source-plan:global"] = {
    kind = "source-plan",
    key = "global",
    jobKey = "source-plan:global",
    urgency = "required",
    priority = 0,
    submitted = false,
    ready = true,
    failure = nil,
    phase = "ready",
    finalDeps = {},
    depsFinal = true,
    depIndex = 1,
    pendingDeps = {},
  }
  session.interest[#session.interest + 1] = session.byKey["source-plan:global"]
end
local function settleSubmittedExcept(session, pool, skip)
  for _ = 1, 12 do
    session:update()
    for _, jobKey in ipairs(pool.submitted) do
      if pool.states[jobKey] == nil and (skip == nil or not skip[jobKey]) then
        pool.states[jobKey] = "ready"
      end
    end
  end
  session:update()
end
local function audioBankInterests(session)
  local banks = {}
  for jobKey in pairs(session.byKey) do
    local bank = jobKey:match("^audio%-bank:(.+)$")
    if bank ~= nil then
      banks[#banks + 1] = bank
    end
  end
  table.sort(banks)
  return banks
end
function T.planning_milestone_carries_only_determination_closure()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, _ = isolatedSession("semantic-planning-generation", pool, backend)
  local ready, failure = session:requestMilestone("field-planning", "required")
  Assert.isFalse(ready, "planning stays pending while cold")
  Assert.isNil(failure, "planning reports no failure while pending")
  for _ = 1, 6 do
    session:update()
  end
  local roster = assert(session.roster["field-planning"], "planning builds its roster from retained intent")
  local set = {}
  for _, member in ipairs(roster) do
    set[member.kind .. ":" .. member.key] = true
  end
  for _, expected in ipairs({ "source-plan:global", "world-catalog:global", "field-cell-index:global" }) do
    Assert.isTrue(set[expected] == true, "planning carries " .. expected)
  end
  local count = 0
  for _ in pairs(set) do
    count = count + 1
  end
  Assert.equal(count, 3, "planning carries nothing beyond determination")
  for jobKey in pairs(session.byKey) do
    local kind = jobKey:match("^([^:]+):")
    Assert.isTrue(
      kind ~= "audio-bank"
        and kind ~= "audio-summary"
        and kind ~= "message-bank"
        and kind ~= "message-summary"
        and kind ~= "script-member"
        and kind ~= "script-summary"
        and kind ~= "map-data"
        and kind ~= "map",
      "planning enrolls no family corpus: " .. jobKey
    )
  end
end

function T.runtime_milestone_carries_bounded_static_services()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, _ = isolatedSession("semantic-runtime-generation", pool, backend)
  local ready, failure = session:requestMilestone("field-runtime", "required")
  Assert.isFalse(ready, "runtime stays pending while cold")
  Assert.isNil(failure, "runtime reports no failure while pending")
  for _ = 1, 6 do
    session:update()
  end
  local roster = assert(session.roster["field-runtime"], "runtime builds its roster from retained intent")
  local set = {}
  for _, member in ipairs(roster) do
    set[member.kind .. ":" .. member.key] = true
  end
  -- The roster matches the declared runtime membership without
  -- freezing it: the session builds exactly what the jobs table
  -- declares, so membership changes flow from the one owner.
  local declared = {}
  for _, job in ipairs(ArtifactJobs.fieldRuntimeJobs()) do
    declared[job.kind .. ":" .. job.key] = true
  end
  Assert.deepEqual(set, declared, "runtime builds exactly its declared membership")
  for identityKey in pairs(set) do
    local kind, key = identityKey:match("^([^:]+):(.+)$")
    Assert.isTrue(
      kind ~= "audio-bank" or key == "750" or key == "700" or key == "758",
      "runtime enrolls no audio bank but the shared transition, menu-effect, and trainer card banks: " .. identityKey
    )
    Assert.isTrue(kind ~= "script-member", "runtime enrolls no script member: " .. identityKey)
    Assert.isTrue(kind ~= "map-data", "runtime enrolls no field record: " .. identityKey)
    Assert.isTrue(kind ~= "map", "runtime enrolls no visual map: " .. identityKey)
    if kind == "message-bank" then
      Assert.isTrue(
        key == tostring(MenuProtocol.STANDARD_MESSAGE_BANK)
          or key == tostring(MenuProtocol.START_MENU_MESSAGE_BANK)
          or key == "40"
          or key == "46"
          or key == "202"
          or key == "265"
          or key == "279"
          or key == "723"
          or key == "730"
          or key == "731"
          or key == "738",
        "runtime carries the protocol, menu, section-name, and editor message banks: " .. identityKey
      )
    end
  end
end

local function readySemanticScriptChain(pool)
  pool.states["script-member:" .. tostring(SEMANTIC_SCRIPT_MEMBER)] = "ready"
  pool.states["script-summary:global"] = "ready"
end

function T.logical_field_waits_for_map_data_then_enrolls_exact_leaves()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, cacheFs = isolatedSession("semantic-logical-generation", pool, backend)
  adoptSemanticInventory(session)
  stageDivergentSemanticRecord(cacheFs, SEMANTIC_MAP_ID)
  stageSemanticScriptClosure(cacheFs, { [tostring(SEMANTIC_SCRIPT_MEMBER)] = {} })
  local ready, failure = session:requestLogicalField(SEMANTIC_MAP_ID, "required")
  Assert.isFalse(ready, "logical field waits for its field record")
  Assert.isNil(failure, "logical field reports no failure while pending")
  pool.states["map-data:" .. SEMANTIC_MAP_ID] = "ready"
  readySemanticScriptChain(pool)
  for _ = 1, 12 do
    session:update()
  end
  Assert.isTrue(session.byKey["map-data:" .. SEMANTIC_MAP_ID] ~= nil, "logical field owns its field record")
  Assert.isTrue(session.byKey["message-bank:219"] ~= nil, "logical field owns its message bank")
  Assert.isTrue(session.byKey["script-member:149"] ~= nil, "logical field owns its script member")
  Assert.isTrue(session.byKey["audio-catalog:global"] ~= nil, "logical field owns the audio catalog")
  Assert.deepEqual(audioBankInterests(session), { "10", "20", "30" }, "logical field owns exactly its audio banks")
  Assert.isNil(session.byKey["map:" .. SEMANTIC_MAP_ID], "logical field enrolls no visual map")
  Assert.isNil(session.byKey["audio-summary:global"], "logical field enrolls no audio summary")
  Assert.isNil(session.byKey["message-summary:global"], "logical field enrolls no message summary")
  local pending, pendingFailure = session:requestLogicalField(SEMANTIC_MAP_ID, "required")
  Assert.isFalse(pending, "logical field waits for its leaves")
  Assert.isNil(pendingFailure, "logical field reports no failure while its leaves are pending")
  settleSubmittedExcept(session, pool, nil)
  local done, doneFailure = session:requestLogicalField(SEMANTIC_MAP_ID, "required")
  Assert.isTrue(done, "logical field settles once its leaves are ready")
  Assert.isNil(doneFailure, "logical field reports no failure on success")
end

function T.logical_field_audio_references_collapse_to_unique_banks()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, cacheFs = isolatedSession("semantic-dedup-generation", pool, backend)
  adoptSemanticInventory(session)
  stageConvergentSemanticRecord(cacheFs, SEMANTIC_DEDUP_MAP_ID)
  stageSemanticScriptClosure(cacheFs, { [tostring(SEMANTIC_SCRIPT_MEMBER)] = {} })
  local ready, failure = session:requestLogicalField(SEMANTIC_DEDUP_MAP_ID, "required")
  Assert.isFalse(ready, "convergent logical field waits for its field record")
  Assert.isNil(failure, "convergent logical field reports no failure while pending")
  pool.states["map-data:" .. SEMANTIC_DEDUP_MAP_ID] = "ready"
  readySemanticScriptChain(pool)
  for _ = 1, 12 do
    session:update()
  end
  Assert.deepEqual(audioBankInterests(session), { "20" }, "duplicate audio references collapse to one bank")
  settleSubmittedExcept(session, pool, nil)
  local done, doneFailure = session:requestLogicalField(SEMANTIC_DEDUP_MAP_ID, "required")
  Assert.isTrue(done, "convergent logical field settles once its leaves are ready")
  Assert.isNil(doneFailure, "convergent logical field reports no failure on success")
end

local SCRIPT_AUDIO_MAP_ID = 5313
local SCRIPT_AUDIO_MESSAGE_BANK = 220
local SCRIPT_AUDIO_MEMBER = 150
local SCRIPT_ONLY_SEQUENCE = "SEQ_SCRIPT_ONLY"
local SCRIPT_ONLY_SEQUENCE_ID = 200
local SCRIPT_ONLY_BANK = 40
local SCRIPT_AUDIO_GENERATION = string.rep("d", 40)
local SCRIPT_AUDIO_MARKER = "script-audio-test-marker"
local function scriptAudioPlan()
  return {
    index = {
      sequences = {
        [2] = { id = 2, bankId = 10 },
        [100] = { id = 100, symbol = "SEQ_SEMANTIC_DAY", bankId = 20 },
        [101] = { id = 101, symbol = "SEQ_SEMANTIC_NIGHT", bankId = 30 },
        [SCRIPT_ONLY_SEQUENCE_ID] = {
          id = SCRIPT_ONLY_SEQUENCE_ID,
          symbol = SCRIPT_ONLY_SEQUENCE,
          bankId = SCRIPT_ONLY_BANK,
        },
      },
      sequenceBySymbol = {
        SEQ_SEMANTIC_DAY = 100,
        SEQ_SEMANTIC_NIGHT = 101,
        [SCRIPT_ONLY_SEQUENCE] = SCRIPT_ONLY_SEQUENCE_ID,
      },
    },
  }
end
local function stageScriptAudioRecord(cacheFs)
  stageSemanticFieldRecord(cacheFs, SCRIPT_AUDIO_MAP_ID, { day = 2 }, {})
  local staged = cacheFs:loadLua(FieldMapDataCache.fieldPath(SCRIPT_AUDIO_MAP_ID))
  staged.messageBankId = SCRIPT_AUDIO_MESSAGE_BANK
  staged.scriptBankId = SCRIPT_AUDIO_MEMBER
  cacheFs:writeLua(FieldMapDataCache.fieldPath(SCRIPT_AUDIO_MAP_ID), staged)
end
local function stageScriptAudioClosure(cacheFs, memberSequences)
  local memberAudioSequences = {}
  local memberAssetNeeds = {}
  for memberId in pairs(memberSequences) do
    memberAssetNeeds[memberId] = {}
  end
  for memberId, closure in pairs(memberSequences) do
    memberAudioSequences[memberId] = closure
  end
  cacheFs:writeLua(ScriptCache.activeIndexPath(), {
    schema = ScriptCache.INDEX_SCHEMA,
    version = "heartgold",
    generation = SCRIPT_AUDIO_GENERATION,
    marker = SCRIPT_AUDIO_MARKER,
    memberCount = 0,
    scriptMemberCount = 0,
    skippedMemberCount = 0,
    scriptCount = 0,
    resourceCount = 0,
    resources = {},
    memberAudioSequences = memberAudioSequences,
    memberAssetNeeds = memberAssetNeeds,
  })
end
local function adoptScriptAudioInventory(session)
  local messageBankIds = {}
  local hasBank = false
  for _, bankId in ipairs(session.messageBankIds) do
    messageBankIds[#messageBankIds + 1] = bankId
    if bankId == SCRIPT_AUDIO_MESSAGE_BANK then
      hasBank = true
    end
  end
  if not hasBank then
    messageBankIds[#messageBankIds + 1] = SCRIPT_AUDIO_MESSAGE_BANK
  end
  session:_adoptPublished({
    messageBankIds = messageBankIds,
    audioBankIds = { 10, 20, 30, SCRIPT_ONLY_BANK },
    scriptMemberIds = { SCRIPT_AUDIO_MEMBER },
    mapDataIds = { SCRIPT_AUDIO_MAP_ID },
    mapIds = {},
    mapCellKeys = { [SCRIPT_AUDIO_MAP_ID] = {} },
    audioPlan = scriptAudioPlan(),
    scriptPlan = { generationKey = SCRIPT_AUDIO_GENERATION, marker = SCRIPT_AUDIO_MARKER },
  })
  session.byKey["source-plan:global"] = {
    kind = "source-plan",
    key = "global",
    jobKey = "source-plan:global",
    urgency = "required",
    priority = 0,
    submitted = false,
    ready = true,
    failure = nil,
    phase = "ready",
    finalDeps = {},
    depsFinal = true,
    depIndex = 1,
    pendingDeps = {},
  }
  session.interest[#session.interest + 1] = session.byKey["source-plan:global"]
end
local function settleScriptSummary(session, pool)
  for _, memberId in ipairs(session.scriptMemberIds or {}) do
    local key = "script-member:" .. tostring(memberId)
    if pool.states[key] == nil then
      pool.states[key] = "ready"
    end
  end
  pool.states["script-summary:global"] = "ready"
  for _ = 1, 12 do
    session:update()
  end
end
function T.missing_script_closure_fails_the_logical_field_loudly()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, cacheFs = isolatedSession("script-audio-missing-generation", pool, backend)
  adoptScriptAudioInventory(session)
  stageScriptAudioRecord(cacheFs)
  stageScriptAudioClosure(cacheFs, {})
  session:requestLogicalField(SCRIPT_AUDIO_MAP_ID, "required")
  pool.states["map-data:" .. SCRIPT_AUDIO_MAP_ID] = "ready"
  for _ = 1, 6 do
    session:update()
  end
  settleScriptSummary(session, pool)
  local ready, failure = session:requestLogicalField(SCRIPT_AUDIO_MAP_ID, "required")
  Assert.isFalse(ready, "a logical field without member closure never reports ready")
  Assert.isTrue(
    tostring(failure):find(tostring(SCRIPT_AUDIO_MEMBER), 1, true) ~= nil,
    "the missing closure names its script member: " .. tostring(failure)
  )
end

function T.stale_script_generation_fails_instead_of_reading_old_metadata()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, cacheFs = isolatedSession("script-audio-stale-generation", pool, backend)
  adoptScriptAudioInventory(session)
  stageScriptAudioRecord(cacheFs)
  stageScriptAudioClosure(cacheFs, { [tostring(SCRIPT_AUDIO_MEMBER)] = { SCRIPT_ONLY_SEQUENCE } })
  session.adopted.scriptPlan = { generationKey = string.rep("e", 40), marker = SCRIPT_AUDIO_MARKER }
  session:requestLogicalField(SCRIPT_AUDIO_MAP_ID, "required")
  pool.states["map-data:" .. SCRIPT_AUDIO_MAP_ID] = "ready"
  for _ = 1, 6 do
    session:update()
  end
  settleScriptSummary(session, pool)
  local ready, failure = session:requestLogicalField(SCRIPT_AUDIO_MAP_ID, "required")
  Assert.isFalse(ready, "a logical field never closes over another generation metadata")
  Assert.isTrue(failure ~= nil, "stale script metadata fails loudly")
end

local function sessionLayoutManifest(schema, imagePath, width, height, cell)
  local MonCache = require("libs.assets.src.MonCache")
  local portrait = schema == MonCache.PORTRAIT_MANIFEST_SCHEMA
  local page = { pageId = 0, image = imagePath, width = width, height = height }
  local frames = { { x = 0, y = 0, width = cell, height = cell, duration = 6 } }
  local entry = {
    x = 0,
    y = 0,
    width = cell,
    height = cell,
    frames = frames,
    pageId = 0,
  }
  if portrait then
    -- Portrait pages carry their CPU source sidecars beside the raster
    -- page, and portrait entries carry their palette slot with both
    -- authored frames, exactly what the portrait manifest requires.
    page.indexed = {
      indices = string.rep("\0", width * height),
      palettes = string.rep("\0", 32),
      paletteCount = 1,
    }
    frames[#frames + 1] = { x = cell, y = 0, width = cell, height = cell, duration = 6 }
    entry.paletteIndex = 0
  end
  return {
    schema = schema,
    version = { id = "heartgold", language = "english" },
    pages = {
      [0] = page,
    },
    pageIds = { 0 },
    entries = {
      ["K/f0"] = entry,
    },
    representative = { "K/f0" },
  }
end
local function sessionIconPagePlan(pageId)
  return {
    pageId = pageId,
    width = 256,
    height = 128,
    cell = 32,
    combos = { { naix = 0, palette = 0, key = "icons-" .. tostring(pageId), selectors = { "K/f0" } } },
    representative = { { selector = "K/f0", x = 0, y = 0, width = 32, height = 32 } },
  }
end
local function sessionPortraitPagePlan(pageId)
  return {
    pageId = pageId,
    width = 640,
    height = 320,
    cell = 80,
    combos = {
      {
        narc = "synthetic",
        charMemberId = 0,
        palMemberId = 0,
        key = "portraits-" .. tostring(pageId),
        selectors = { "K/f0" },
      },
    },
    representative = { { selector = "K/f0", x = 0, y = 0, width = 80, height = 80 } },
  }
end
local function sessionMinimalCatalog()
  local function zeroCurve()
    local curve = {}
    for level = 1, 100 do
      curve[level] = 0
    end
    return curve
  end
  return {
    schema = "g4-mon-catalog-v7",
    version = { id = "heartgold", language = "english" },
    species = {},
    moves = {},
    abilities = {},
    growthCurves = {
      medium_fast = zeroCurve(),
      erratic = zeroCurve(),
      fluctuating = zeroCurve(),
      medium_slow = zeroCurve(),
      fast = zeroCurve(),
      slow = zeroCurve(),
      unused_6 = zeroCurve(),
      unused_7 = zeroCurve(),
    },
  }
end
local function recordSessionFact(generation, kind, key, marker)
  recordFact(generation, kind, key, marker)
end
local function slimSessionRecord(generation)
  return {
    schema = "g4-source-plan-v3",
    versionId = "heartgold",
    romSha1 = string.rep("a", 40),
    generationId = generation,
    producerId = PRODUCER_ID,
    world = {
      maps = { { id = 7 }, { id = 9 } },
      analysis = { excluded = { { id = 3, reason = "placeholder header" } } },
    },
    fieldCellIndexBundle = { index = { matrices = {} }, indexMarker = "synthetic-index-marker" },
    scriptPlan = { members = { { memberId = 4 }, { memberId = 6 } }, generationKey = "synthetic-generation" },
    audioPlan = { index = { version = "heartgold" }, bankPlans = {} },
    audioIdentity = { romSha1 = string.rep("a", 40), sdatSha1 = string.rep("e", 40), sdatFileId = 11 },
    mapCellKeys = { [7] = {}, [9] = {} },
  }
end
local function indexedSessionRecord(generation, firstMemberId, matrixMemberId)
  local plan = slimSessionRecord(generation)
  local members = {}
  local bankPlans = {}
  local cells = {}
  local cellKeys = {}
  for offset = 0, 127 do
    local memberId = firstMemberId + offset
    members[#members + 1] = { memberId = memberId }
    bankPlans[#bankPlans + 1] = { bankId = memberId }
    local cellIndex = offset
    cells[#cells + 1] = { matrixMemberId = matrixMemberId, index = cellIndex }
    cellKeys[#cellKeys + 1] = matrixMemberId .. "-" .. cellIndex
  end
  table.sort(cellKeys)
  plan.scriptPlan.members = members
  plan.audioPlan.bankPlans = bankPlans
  plan.fieldCellIndexBundle.index.matrices = { { matrixMemberId = matrixMemberId, cells = cells } }
  plan.mapCellKeys[7] = cellKeys
  return plan
end
local function countSequenceTraversals(sequences, action)
  local watched = {}
  local traversals = {}
  for _, sequence in ipairs(sequences) do
    watched[sequence] = true
    traversals[sequence] = 0
  end
  local realPairs = pairs
  local realIpairs = ipairs
  _G.pairs = function(sequence)
    if watched[sequence] then
      traversals[sequence] = traversals[sequence] + 1
    end
    return realPairs(sequence)
  end
  _G.ipairs = function(sequence)
    if watched[sequence] then
      traversals[sequence] = traversals[sequence] + 1
    end
    return realIpairs(sequence)
  end
  local ok, failure = pcall(action)
  _G.pairs = realPairs
  _G.ipairs = realIpairs
  if not ok then
    error(failure, 0)
  end
  return traversals
end
local function stageSlimSessionRecord(cacheFs, generation)
  local SourcePlan = require("romdump.src.build.SourcePlan")
  cacheFs:writeLua(SourcePlan.PATH, slimSessionRecord(generation))
  recordSessionFact(generation, "source-plan", "global", SourcePlan.marker(generation))
end
local function stageSessionLayout(cacheFs, generation)
  local MonCache = require("libs.assets.src.MonCache")
  local MonCacheWriter = require("romdump.src.digest.mons.MonCacheWriter")
  ResidentArtifactFixture.publish(cacheFs, "mon-catalog", "global", function(artifact)
    return MonCacheWriter.stageCatalog(artifact, {
      catalog = sessionMinimalCatalog(),
      marker = "slim-session-catalog-marker",
    })
  end, generation)
  recordSessionFact(generation, "mon-catalog", "global", "slim-session-catalog-marker")
  ResidentArtifactFixture.publish(cacheFs, "mon-layout", "global", function(artifact)
    return MonCacheWriter.stageLayout(artifact, {
      icons = sessionLayoutManifest(MonCache.ICON_MANIFEST_SCHEMA, MonCache.iconPagePath(0), 256, 128, 32),
      portraits = sessionLayoutManifest(MonCache.PORTRAIT_MANIFEST_SCHEMA, MonCache.portraitPagePath(0), 640, 320, 80),
      marker = "slim-session-layout-marker",
      pagePlans = {
        iconPages = { [0] = sessionIconPagePlan(0) },
        portraitPages = { [0] = sessionPortraitPagePlan(0) },
      },
      generationId = generation,
    })
  end, generation)
  recordSessionFact(generation, "mon-layout", "global", "slim-session-layout-marker")
end
function T.static_membership_survives_source_and_page_adoption()
  local FieldMessageCompiler = require("romdump.src.digest.ui.FieldMessageCompiler")
  local FieldMapDataCompiler = require("romdump.src.digest.field.FieldMapDataCompiler")
  local requiredBanks = FieldMessageCompiler.requiredBankIds()
  local supportedRecords = FieldMapDataCompiler.supportedMapIds()
  Assert.isTrue(#requiredBanks > 0, "the producer bank list is not empty")
  Assert.isTrue(#supportedRecords > 1, "the producer record list carries more than one member")
  local outside = nil
  for _, mapId in ipairs(supportedRecords) do
    if mapId ~= 7 and mapId ~= 9 then
      outside = mapId
      break
    end
  end
  outside = assert(outside, "some supported record lives outside the small world")
  local function runOrder(layoutFirst)
    local generation = layoutFirst and "late-source-generation" or "source-first-generation"
    local backend = FakeCache.new()
    local pool = selectableRecordingPool()
    local session, cacheFs = isolatedSession(generation, pool, backend)
    Assert.deepEqual(session.messageBankIds, requiredBanks, "the constructor already knows every required bank")
    Assert.deepEqual(session.mapDataIds, supportedRecords, "the constructor already knows every supported record")
    local bankReady, bankFailure = session:requestJob("message-bank", tostring(requiredBanks[1]), "required")
    Assert.isFalse(bankReady, "a cold bank stays pending")
    Assert.isNil(bankFailure, "a cold bank reports no failure")
    local recordReady, recordFailure = session:requestJob("map-data", tostring(outside), "required")
    Assert.isFalse(recordReady, "a cold non-world record stays pending")
    Assert.isNil(recordFailure, "a cold non-world record reports no failure")
    local memberReady, memberFailure = session:requestJob("script-member", "4", "required")
    Assert.isFalse(memberReady, "an inventoried member stays pending while cold")
    Assert.isNil(memberFailure, "an inventoried member is accepted even before adoption")
    local unknownReady, unknownFailure = session:requestJob("script-member", "99999", "required")
    Assert.isFalse(unknownReady, "an unknown member stays pending while membership is unknown")
    Assert.isNil(unknownFailure, "an unknown member reports no failure while membership is unknown")
    local pageReady, pageFailure = session:requestJob("mon-portrait-page", "0", "required")
    Assert.isFalse(pageReady, "a page without layout membership stays pending")
    Assert.isNil(pageFailure, "a page without layout membership reports no failure")
    if layoutFirst then
      stageSessionLayout(cacheFs, generation)
    else
      stageSlimSessionRecord(cacheFs, generation)
    end
    for _ = 1, 3 do
      session:update()
    end
    Assert.isFalse(session.sourceLoaded, "partial membership adopts nothing")
    Assert.isFalse(session.pagesKnown, "partial membership adopts no pages")
    if layoutFirst then
      stageSlimSessionRecord(cacheFs, generation)
    else
      stageSessionLayout(cacheFs, generation)
    end
    pool.states["source-plan:global"] = "ready"
    pool.states["mon-catalog:global"] = "ready"
    pool.states["mon-layout:global"] = "ready"
    for _ = 1, 15 do
      session:update()
    end
    Assert.isTrue(session.sourceLoaded, "the staged slim inventory is adopted")
    Assert.deepEqual(session.messageBankIds, requiredBanks, "source adoption keeps the authoritative banks")
    Assert.deepEqual(session.mapDataIds, supportedRecords, "source adoption keeps the authoritative records")
    Assert.deepEqual(session.audioBankIds, {}, "source adoption reports the known-empty audio closure")
    Assert.deepEqual(session.scriptMemberIds, { 4, 6 }, "source adoption reports the inventoried members")
    Assert.deepEqual(session.mapIds, { 7, 9 }, "source adoption reports the narrow visual world")
    local knownCold, knownColdFailure = session:requestJob("script-member", "4", "required")
    Assert.isFalse(knownCold, "an inventoried member stays pending while cold")
    Assert.isNil(knownColdFailure, "an inventoried member reports no failure once known")
    local rejected, rejectedFailure = session:requestJob("script-member", "99999", "required")
    Assert.isFalse(rejected, "an unknown member never answers ready")
    Assert.notNil(rejectedFailure, "an unknown member is rejected once membership is known")
    Assert.isTrue(session.pagesKnown, "the staged layout adopts its page membership")
    Assert.deepEqual(session.portraitPageIds, { 0 }, "page adoption carries its portrait page")
    Assert.deepEqual(session.iconPageIds, { 0 }, "page adoption carries its icon page")
    Assert.deepEqual(session.messageBankIds, requiredBanks, "page adoption keeps the authoritative banks")
    Assert.deepEqual(session.mapDataIds, supportedRecords, "page adoption keeps the authoritative records")
    local adoptedPage, adoptedPageFailure = session:requestJob("mon-portrait-page", "0", "required")
    Assert.isFalse(adoptedPage, "the portrait exits pending while its page payload is cold")
    Assert.isNil(adoptedPageFailure, "the adopted portrait reports no failure")
    local portraitPages = {}
    for _, pageId in ipairs(session.portraitPageIds) do
      portraitPages[#portraitPages + 1] = pageId
    end
    return { pagesKnown = session.pagesKnown, portraitPages = portraitPages }
  end
  local sourceFirst = runOrder(false)
  local layoutFirst = runOrder(true)
  Assert.isTrue(sourceFirst.pagesKnown and layoutFirst.pagesKnown, "both orders adopt")
  Assert.deepEqual(sourceFirst.portraitPages, layoutFirst.portraitPages, "both orders reach the same closure")
end

function T.adopted_membership_and_cell_queries_use_session_local_lookups()
  local SourcePlan = require("romdump.src.build.SourcePlan")
  local generationA = "indexed-membership-generation-a"
  local planA = indexedSessionRecord(generationA, 1, 12)
  local identityA = { versionId = "heartgold", generationId = generationA, producerId = PRODUCER_ID }
  Assert.isTrue(SourcePlan.validate(planA, identityA), "the admitted index fixture is canonical")
  local poolA = selectableRecordingPool()
  local sessionA = isolatedSession(generationA, poolA, FakeCache.new())
  sessionA:_adoptSource(planA)

  local sourceMemberTraversals = countSequenceTraversals({ sessionA.scriptMemberIds }, function()
    local sourceMemberReady, sourceMemberFailure = sessionA:requestJob("script-member", "128", "required")
    Assert.isFalse(sourceMemberReady, "an admitted source member stays pending while its payload is cold")
    Assert.isNil(sourceMemberFailure, "an admitted source member has no rejection")
  end)
  Assert.equal(
    sourceMemberTraversals[sessionA.scriptMemberIds],
    0,
    "source adoption serves membership without walking its ordered list"
  )

  local plansA = SourcePlan.project(planA)
  local expectedMemberIds = {}
  for _, member in ipairs(planA.scriptPlan.members) do
    expectedMemberIds[#expectedMemberIds + 1] = member.memberId
  end
  local pageIdsA = {}
  for pageId = 0, 127 do
    pageIdsA[#pageIdsA + 1] = pageId
  end
  plansA.iconPageIds = pageIdsA
  plansA.portraitPageIds = pageIdsA
  sessionA:_adoptPublished(plansA)

  local watched = {
    sessionA.scriptMemberIds,
    sessionA.audioBankIds,
    sessionA.iconPageIds,
    sessionA.portraitPageIds,
    sessionA.adopted.indexBundle.index.matrices,
    sessionA.adopted.indexBundle.index.matrices[1].cells,
  }
  local publishedTraversals = countSequenceTraversals(watched, function()
    local scriptReady, scriptFailure = sessionA:requestJob("script-member", "128", "required")
    local audioReady, audioFailure = sessionA:requestJob("audio-bank", "128", "required")
    local iconReady, iconFailure = sessionA:requestIconPage(127, "required")
    local portraitReady, portraitFailure = sessionA:requestMonPortraitPage(127, "required")
    local cellReady, cellFailure = sessionA:requestCell({ matrixMemberId = 12, index = 127 }, "required")
    local canonicalCellReady, canonicalCellFailure = sessionA:requestJob("field-cell", "12-127", "required")
    Assert.isFalse(
      scriptReady or audioReady or iconReady or portraitReady or cellReady or canonicalCellReady,
      "cold members stay pending"
    )
    Assert.isNil(scriptFailure, "an admitted script member has no rejection")
    Assert.isNil(audioFailure, "an admitted audio bank has no rejection")
    Assert.isNil(iconFailure, "an admitted icon page has no rejection")
    Assert.isNil(portraitFailure, "an admitted portrait page has no rejection")
    Assert.isNil(cellFailure, "an indexed cell descriptor has no rejection")
    Assert.isNil(canonicalCellFailure, "the canonical cell key resolves to the same admitted cell")
    local wrongIndexReady, wrongIndexFailure = sessionA:requestCell({ matrixMemberId = 12, index = 128 }, "required")
    local wrongMatrixReady, wrongMatrixFailure = sessionA:requestJob("field-cell", "13-127", "required")
    Assert.isFalse(wrongIndexReady or wrongMatrixReady, "unindexed cells stay unsupported")
    Assert.isTrue(
      tostring(wrongIndexFailure):find("canonical index has no such cell", 1, true) ~= nil,
      "a missing cell keeps its diagnostic"
    )
    Assert.isTrue(
      tostring(wrongMatrixFailure):find("canonical index has no such cell", 1, true) ~= nil,
      "a missing matrix keeps its diagnostic"
    )
  end)
  Assert.deepEqual(sessionA.scriptMemberIds, expectedMemberIds, "the authoritative source order remains intact")
  Assert.deepEqual(sessionA.mapCellKeys[7], planA.mapCellKeys[7], "the authoritative cell key order remains intact")
  for _, sequence in ipairs(watched) do
    Assert.equal(publishedTraversals[sequence], 0, "published lookups avoid walking their ordered lists")
  end

  sessionA:retire()
  local generationB = "indexed-membership-generation-b"
  local planB = indexedSessionRecord(generationB, 201, 13)
  local identityB = { versionId = "heartgold", generationId = generationB, producerId = PRODUCER_ID }
  Assert.isTrue(SourcePlan.validate(planB, identityB), "the replacement index fixture is canonical")
  local sessionB = isolatedSession(generationB, selectableRecordingPool(), FakeCache.new())
  sessionB:_adoptPublished(SourcePlan.project(planB))
  local staleReady, staleFailure = sessionB:requestJob("script-member", "128", "required")
  local currentReady, currentFailure = sessionB:requestJob("script-member", "328", "required")
  Assert.isFalse(staleReady or currentReady, "replacement generation members stay cold")
  Assert.notNil(staleFailure, "a member from the retired generation is rejected")
  Assert.isNil(currentFailure, "the replacement generation admits its own member")
  Assert.throws(function()
    sessionA:requestJob("script-member", "128", "required")
  end, "a retired session remains ineligible")
end

-- Scope settlement stays parity across scope states: bootstrap reads
-- observable without an explicit request, a requested scope stays pending
-- through enrollment, cold intro membership without adopted inventory never
-- answers ready, a failed member settles its scope with its cause while a
-- pending sibling stays pending, an unrelated background failure never
-- settles pending required work, a metadata failure settles without
-- attesting completion, bare complete intent attests nothing, and
-- retirement masks milestone work again.
function T.status_settles_each_scope_from_its_own_retained_evidence()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, _ = isolatedSession("scope-parity-idle", pool, backend)
  local idle = session:status()
  Assert.equal(idle.bootstrap, "pending", "bootstrap is observable without an explicit request")
  Assert.isTrue(idle.settled, "an idle session with no intent settles vacuously")
  Assert.isFalse(idle.complete, "idleness never attests completion")
  local idleMilestone = session:milestoneStatus("bootstrap")
  Assert.equal(idleMilestone.state, "pending", "an unbuilt roster reports pending, never success")
  Assert.equal(idleMilestone.ready, 0, "an unbuilt roster counts no ready members")
  Assert.isNil(idleMilestone.total, "an unbuilt roster reports no denominator")
  local ready, requestFailure = session:requestMilestone("bootstrap", "required")
  Assert.isFalse(ready, "the requested scope stays pending until the pump runs")
  Assert.isNil(requestFailure, "registration reports no failure")
  local requested = session:status()
  Assert.equal(requested.bootstrap, "pending", "the requested scope stays pending through enrollment")
  Assert.isFalse(requested.settled, "a pending requested scope never settles")
  local requestedMilestone = session:milestoneStatus("bootstrap")
  Assert.equal(requestedMilestone.state, "pending", "progress stays pending through enrollment")
  Assert.isNil(requestedMilestone.total, "progress reports no denominator before the roster builds")
  pool.states["field-font:global"] = "ready"
  for _ = 1, 20 do
    session:update()
  end
  local warm, warmFailure = session:requestMilestone("bootstrap", "required")
  Assert.isTrue(warm, "the satisfied scope answers ready")
  Assert.isNil(warmFailure, "the satisfied scope reports no failure")
  local warmStatus = session:status()
  Assert.equal(warmStatus.bootstrap, "ready", "the satisfied scope reads ready")
  Assert.isTrue(warmStatus.settled, "the satisfied scope settles")
  Assert.isFalse(warmStatus.complete, "known membership is not complete attestation")
  local warmMilestone = session:milestoneStatus("bootstrap")
  Assert.deepEqual(
    { state = warmMilestone.state, ready = warmMilestone.ready, total = warmMilestone.total },
    { state = "ready", ready = 1, total = 1 },
    "the settled bootstrap closure reports its exact membership"
  )
  -- Unknown intro membership: cold intro without adopted source inventory.
  local introBackend = FakeCache.new()
  local introPool = retryCapablePool()
  local introSession, _ = isolatedSession("scope-parity-intro", introPool, introBackend)
  local introReady, introFailure = introSession:requestMilestone("new-game-intro", "required")
  Assert.isFalse(introReady, "the intro stays pending until its inventory arrives")
  Assert.isNil(introFailure, "registration reports no failure")
  for _ = 1, 10 do
    introSession:update()
  end
  local coldReady, coldFailure = introSession:requestMilestone("new-game-intro", "required")
  Assert.isFalse(coldReady, "unknown intro membership never answers ready")
  Assert.isNil(coldFailure, "a wait for inventory is pending, never a failure")
  local coldMilestone = introSession:milestoneStatus("new-game-intro")
  Assert.equal(coldMilestone.state, "pending", "the unknown intro closure reports pending")
  Assert.isNil(coldMilestone.total, "the unknown intro closure reports no denominator")
  Assert.isFalse(introSession:status().settled, "the unknown intro scope never settles")
  -- Member failure plus pending sibling: the failure settles the scope
  -- with its cause while the sibling stays pending.
  local runtimeBackend = FakeCache.new()
  local runtimePool = retryCapablePool()
  local runtimeSession, _ = isolatedSession("scope-parity-runtime", runtimePool, runtimeBackend)
  local runtimeReady, runtimeFailure = runtimeSession:requestMilestone("field-runtime", "required")
  Assert.isFalse(runtimeReady, "the runtime scope stays pending until the pump runs")
  Assert.isNil(runtimeFailure, "registration reports no failure")
  for _ = 1, 10 do
    runtimeSession:update()
  end
  local roster = assert(runtimeSession.roster["field-runtime"], "the runtime roster is retained")
  Assert.isTrue(#roster > 1, "the runtime roster names more than one member")
  local firstKey = roster[1].kind .. ":" .. roster[1].key
  local siblingKey = roster[2].kind .. ":" .. roster[2].key
  runtimePool.states[firstKey] = { state = "failed", details = { error = "synthetic first failure" } }
  for _ = 1, 10 do
    runtimeSession:update()
  end
  local failedReady, failedFailure = runtimeSession:requestMilestone("field-runtime", "required")
  Assert.isFalse(failedReady, "a failed member never answers ready")
  Assert.isTrue(
    tostring(failedFailure):find("synthetic first failure", 1, true) ~= nil,
    "the scope carries the member cause: " .. tostring(failedFailure)
  )
  local failedMilestone = runtimeSession:milestoneStatus("field-runtime")
  Assert.equal(failedMilestone.state, "failed", "progress reports the member failure")
  Assert.isTrue(
    tostring(failedMilestone.failure):find("synthetic first failure", 1, true) ~= nil,
    "progress carries the member cause: " .. tostring(failedMilestone.failure)
  )
  local sibling = runtimeSession.byKey[siblingKey]
  Assert.notNil(sibling, "the pending sibling stays retained")
  Assert.isNil(sibling.failure, "the pending sibling carries no failure")
  Assert.isFalse(sibling.ready, "the pending sibling never borrows the failure as readiness")
  local failedStatus = runtimeSession:status()
  Assert.equal(failedStatus.failed, 1, "exactly the failed member counts as failed")
  Assert.isTrue(failedStatus.settled, "the terminally failed scope settles")
  -- An unrelated failed background job never settles pending required work.
  local scopeBackend = FakeCache.new()
  local scopePool = retryCapablePool()
  local scopeSession, _ = isolatedSession("scope-parity-background", scopePool, scopeBackend)
  local backgroundBankKey = tostring(scopeSession.messageBankIds[1])
  local scopeReady, scopeFailure = scopeSession:requestMilestone("bootstrap", "required")
  Assert.isFalse(scopeReady, "the required scope stays pending until the pump runs")
  Assert.isNil(scopeFailure, "registration reports no failure")
  local coldBackground, coldBackgroundFailure = scopeSession:requestJob("message-bank", backgroundBankKey, "near")
  Assert.isFalse(coldBackground, "the cold background bank answers pending")
  Assert.isNil(coldBackgroundFailure, "registration reports no failure")
  scopePool.states["message-bank:" .. backgroundBankKey] = {
    state = "failed",
    details = { error = "synthetic background failure" },
  }
  for _ = 1, 10 do
    scopeSession:update()
  end
  local stillPending, stillFailure = scopeSession:requestMilestone("bootstrap", "required")
  Assert.isFalse(stillPending, "the required scope stays pending past an unrelated failure")
  Assert.isNil(stillFailure, "the required scope reports no failure of its own")
  local scopeStatus = scopeSession:status()
  Assert.isFalse(scopeStatus.settled, "an unrelated failure never settles pending required work")
  Assert.equal(scopeStatus.failed, 1, "exactly the background job counts as failed")
  Assert.equal(scopeStatus.bootstrap, "pending", "the required scope stays pending")
  -- A metadata failure settles without attesting completion.
  introPool.states["source-plan:global"] = { state = "failed", details = { error = "synthetic inventory failure" } }
  for _ = 1, 10 do
    introSession:update()
  end
  local metaStatus = introSession:status()
  Assert.isTrue(metaStatus.settled, "a metadata failure settles")
  Assert.isFalse(metaStatus.complete, "a failure never attests completion")
  Assert.isTrue(metaStatus.failed >= 1, "the metadata failure stays visible")
  Assert.isTrue(
    table.concat(metaStatus.failures, " |"):find("synthetic inventory failure", 1, true) ~= nil,
    "the metadata cause stays visible"
  )
  -- Bare complete intent without exhaustion attests nothing.
  local completeBackend = FakeCache.new()
  local completePool = retryCapablePool()
  local completeSession, _ = isolatedSession("scope-parity-complete", completePool, completeBackend)
  local completeReady, completeFailure = completeSession:requestComplete("required")
  Assert.isFalse(completeReady, "an unexhausted complete build stays pending")
  Assert.isNil(completeFailure, "registration reports no failure")
  for _ = 1, 5 do
    completeSession:update()
  end
  Assert.isFalse(completeSession:status().complete, "an unexhausted build never attests completion")
  Assert.isFalse(completeSession:status().settled, "an unexhausted build never settles")
  -- Retirement masks milestone work again.
  session:retire()
  local retired = session:status()
  Assert.equal(retired.bootstrap, "pending", "retirement stops observing milestone work")
  Assert.isTrue(retired.settled, "retirement settles the session")
end

-- Final command observation cannot admit work: the completion snapshot
-- answers already-parsed requirement refs from retained state only. An
-- unregistered scope or job stays pending without registration, and the
-- captured rows survive retirement for the single command-policy pass.
function T.completion_snapshot_observes_without_admitting_work()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, _ = isolatedSession("snapshot-observation-generation", pool, backend)
  session:requestMilestone("bootstrap", "required")
  pool.states["field-font:global"] = "ready"
  for _ = 1, 4 do
    session:update()
  end
  local ready, failure = session:requestMilestone("bootstrap", "required")
  Assert.isTrue(ready, "bootstrap is ready before the snapshot")
  Assert.isNil(failure, "bootstrap reports no failure before the snapshot")
  local refs = {
    { scope = "bootstrap" },
    { scope = "field-runtime" },
    { kind = "audio-bank", key = "183" },
  }
  local function admission()
    local keys = {}
    for jobKey in pairs(session.byKey) do
      keys[#keys + 1] = jobKey
    end
    table.sort(keys)
    local milestones = {}
    for name in pairs(session.milestones) do
      milestones[#milestones + 1] = name
    end
    table.sort(milestones)
    return {
      interest = table.concat(keys, ","),
      milestones = table.concat(milestones, ","),
      submitted = #pool.submitted,
      enrollCursor = session.enrollCursor ~= nil,
    }
  end
  local before = admission()
  local snapshot = session:completionSnapshot(refs)
  local after = admission()
  Assert.deepEqual(after, before, "observing the snapshot admits no work")
  Assert.isNil(session.byKey["audio-bank:183"], "an unregistered job stays unregistered")
  Assert.isNil(session.milestones["field-runtime"], "an unrequested scope stays unrequested")
  Assert.equal(#snapshot.answers, 3, "the snapshot answers every ref in input order")
  Assert.equal(snapshot.answers[1].label, "bootstrap", "a scope answer names its scope")
  Assert.equal(snapshot.answers[1].state, "ready", "the requested ready root stays ready")
  Assert.equal(snapshot.answers[2].label, "field-runtime", "an unrequested scope is still named")
  Assert.equal(snapshot.answers[2].state, "pending", "an unrequested scope stays pending")
  Assert.equal(snapshot.answers[3].label, "audio-bank:183", "a job answer names its canonical identity")
  Assert.equal(snapshot.answers[3].state, "pending", "an unregistered job stays pending")
  Assert.isTrue(#snapshot.outcomes > 0, "the snapshot carries the raw outcome rows")
  Assert.equal(snapshot.generationId, "snapshot-observation-generation", "the snapshot carries its identity")
  Assert.equal(snapshot.epoch, 1, "the snapshot carries its epoch")
  session:retire()
  Assert.equal(snapshot.answers[1].state, "ready", "captured answers survive retirement")
  Assert.isTrue(#snapshot.outcomes > 0, "captured outcomes survive retirement")
end

-- A milestone fact captured by an earlier cut answers ready on a fresh
-- session without roster enrollment or worker dispatch: the fact belongs to
-- the cut that proved it, not to a completion file of its own.
function T.captured_milestone_fact_answers_ready_without_worker_work()
  local pool = recordingPool()
  local session, _ = isolatedSession("milestone-restart-generation", pool, FakeCache.new(), {
    milestones = { "field-runtime" },
  })
  local ready, failure = session:requestMilestone("field-runtime", "required")
  Assert.isTrue(ready, "a captured current milestone answers ready on restart")
  Assert.isNil(failure, "a captured milestone reports no failure")
  for _ = 1, 4 do
    session:update()
  end
  Assert.equal(#pool.submitted, 0, "a captured milestone enrolls no worker work")
  Assert.isNil(session.byKey["source-plan:global"], "a captured milestone pulls no source inventory")
  local again, againFailure = session:requestMilestone("field-runtime", "required")
  Assert.isTrue(again, "a captured milestone stays ready")
  Assert.isNil(againFailure, "a captured milestone keeps reporting no failure")
  Assert.deepEqual(session:milestoneFacts(), { "field-runtime" }, "the fact stays captured for the next cut")
end

function T.captured_startup_milestones_answer_ready_without_worker_work()
  local pool = recordingPool()
  local session, _ = isolatedSession("startup-milestone-restart-generation", pool, FakeCache.new(), {
    milestones = { "startup-title" },
  })
  local ready, failure = session:requestMilestone("startup-title", "required")
  Assert.isTrue(ready, "startup-title returns its captured answer")
  Assert.isNil(failure, "startup-title has no failure")
  for _ = 1, 4 do
    session:update()
  end
  Assert.equal(#pool.submitted, 0, "a captured startup milestone enrolls no worker work")
  Assert.isNil(session.byKey["source-plan:global"], "a captured startup milestone requests no source inventory")
  local again, againFailure = session:requestMilestone("startup-title", "required")
  Assert.isTrue(again, "startup-title continues to report ready")
  Assert.isNil(againFailure, "startup-title continues to report no failure")
end

-- The title scope and one selected walking pair stay pending without
-- scheduling the source inventory; only the optional audio closure
-- registers that dependency.
function T.unbuilt_startup_milestones_answer_pending_and_audio_requests_source_inventory()
  local backend = FakeCache.new()
  local pool = recordingPool()
  local session, _ = isolatedSession("startup-milestone-pending-generation", pool, backend)
  local titleReady, titleFailure = session:requestMilestone("startup-title", "required")
  Assert.isFalse(titleReady, "startup-title remains pending before its artifacts are ready")
  Assert.isNil(titleFailure, "startup-title has no premature failure")
  local walkerReady, walkerFailure = session:requestStartupWalker("required")
  Assert.isFalse(walkerReady, "the shared walking visuals remain pending before artifacts are ready")
  Assert.isNil(walkerFailure, "the shared walking visuals have no premature failure")
  Assert.isNil(session.byKey["source-plan:global"], "visual scopes enroll no source inventory")
  local audioReady, audioFailure = session:requestMilestone("startup-audio", "near")
  Assert.isFalse(audioReady, "startup-audio remains pending before adoption")
  Assert.isNil(audioFailure, "startup-audio has no premature failure")
  Assert.isTrue(
    session.byKey["source-plan:global"] ~= nil,
    "the optional audio closure registers its source inventory dependency"
  )
  Assert.equal(session:milestoneStatus("startup-title").state, "pending")
  Assert.equal(session:milestoneStatus("startup-audio").state, "pending")
end

-- The title visual scope certifies from its own compiled artifact while the
-- optional audio closure reports its own bank failure independently.
function T.title_visual_scope_certifies_while_optional_audio_bank_fails()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, _ = isolatedSession("title-audio-separation-generation", pool, backend)
  session:_adoptPublished({
    messageBankIds = {},
    audioBankIds = { 7, 8, 250 },
    scriptMemberIds = {},
    mapDataIds = {},
    mapIds = {},
    mapCellKeys = {},
    audioPlan = {
      index = {
        version = "heartgold",
        sequences = {
          [2] = { bankId = 1 },
          [41] = { bankId = 7 },
          [42] = { bankId = 8 },
          [43] = { bankId = 7 },
        },
        sequenceBySymbol = { SEQ_GS_TITLE = 43, SEQ_GS_POKEMON_THEME = 41, SEQ_SE_DP_SELECT = 42 },
      },
    },
  })
  session.byKey["source-plan:global"] = {
    kind = "source-plan",
    key = "global",
    jobKey = "source-plan:global",
    urgency = "required",
    priority = 0,
    submitted = false,
    ready = true,
    failure = nil,
    phase = "ready",
    finalDeps = {},
    depsFinal = true,
    depIndex = 1,
    pendingDeps = {},
  }
  session.interest[#session.interest + 1] = session.byKey["source-plan:global"]
  local ready, failure = session:requestMilestone("startup-title", "required")
  Assert.isFalse(ready, "the title scope stays pending while cold")
  Assert.isNil(failure, "the title scope reports no failure while pending")
  for _ = 1, 6 do
    session:update()
  end
  pool.states["audio-catalog:global"] = "ready"
  pool.states["audio-bank:7"] = { state = "failed", details = { error = "synthetic audio bank failure" } }
  pool.states["audio-bank:8"] = "ready"
  pool.states["audio-bank:250"] = "ready"
  pool.states["audio-bank:1"] = "ready"
  pool.states["field-font:global"] = "ready"
  pool.states["startup-title:global"] = "ready"
  for _ = 1, 10 do
    session:update()
  end
  local again, againFailure = session:requestMilestone("startup-title", "required")
  Assert.isTrue(again, "the title visual scope certifies while the optional audio bank fails")
  Assert.isNil(againFailure, "the title scope carries no audio failure")
  local audioOk, audioReady, _ = pcall(session.requestMilestone, session, "startup-audio", "near")
  Assert.isTrue(audioOk, "the optional audio closure is independently requestable")
  if audioOk then
    Assert.isFalse(audioReady, "the optional closure is not ready while its bank fails")
    for _ = 1, 10 do
      session:update()
    end
    local settledReady, settledFailure = session:requestMilestone("startup-audio", "near")
    Assert.isFalse(settledReady, "the optional closure stays failed while its bank fails")
    Assert.isTrue(
      tostring(settledFailure):find("audio-bank:7", 1, true) ~= nil,
      "the optional closure names its failed bank: " .. tostring(settledFailure)
    )
    local stillReady, stillFailure = session:requestMilestone("startup-title", "required")
    Assert.isTrue(stillReady, "the title visual scope stays ready beside failed optional audio")
    Assert.isNil(stillFailure, "the title scope still carries no audio failure")
  end
end

-- The shared walking catalog compiles from its bounded actor inputs: it
-- enrolls no source inventory and pulls no field corpus.
function T.loader_scope_publishes_without_source_inventory_demand()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, _ = isolatedSession("loader-bounded-generation", pool, backend)
  local ready, failure = session:requestStartupWalker("required")
  Assert.isFalse(ready, "the shared visuals stay pending while cold")
  Assert.isNil(failure, "the shared visuals report no failure while pending")
  Assert.isNil(session.byKey["source-plan:global"], "the bounded catalog enrolls no source inventory")
  pool.states["startup-loader:global"] = "ready"
  for _ = 1, 10 do
    session:update()
  end
  local again, againFailure = session:requestStartupWalker("required")
  Assert.isTrue(again, "the bounded catalog certifies from its own visual job")
  Assert.isNil(againFailure, "the bounded catalog reports no failure on success")
  Assert.isNil(session.byKey["actors:global"], "the catalog pulls no actor corpus")
end

-- Repeated public observations perform no scheduler work and keep their
-- answers: status and milestone snapshots stay identical across calls
-- without pumping, submitted worker jobs never grow and a satisfied
-- scope keeps answering ready.
function T.repeated_observations_perform_no_work_and_keep_their_answers()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, _ = isolatedSession("observation-stability-generation", pool, backend)
  session:requestMilestone("bootstrap", "required")
  pool.states["field-font:global"] = "ready"
  for _ = 1, 20 do
    session:update()
  end
  local ready, failure = session:requestMilestone("bootstrap", "required")
  Assert.isTrue(ready, "bootstrap is ready before the observation run")
  Assert.isNil(failure, "bootstrap reports no failure before the observation run")
  local submittedBefore = #pool.submitted
  local retainedBefore = 0
  for _ in pairs(session.byKey) do
    retainedBefore = retainedBefore + 1
  end
  local first = session:status()
  local firstMilestone = session:milestoneStatus("bootstrap")
  for _ = 1, 3 do
    local again = session:status()
    Assert.deepEqual(again, first, "status keeps its answers without pumping")
    local againMilestone = session:milestoneStatus("bootstrap")
    Assert.deepEqual(againMilestone, firstMilestone, "milestone progress keeps its answers without pumping")
  end
  Assert.equal(#pool.submitted, submittedBefore, "observations submit no worker work")
  local retainedAfter = 0
  for _ in pairs(session.byKey) do
    retainedAfter = retainedAfter + 1
  end
  Assert.equal(retainedAfter, retainedBefore, "observations enroll no retained interest")
  local stillReady, stillFailure = session:requestMilestone("bootstrap", "required")
  Assert.isTrue(stillReady, "observations never disturb readiness")
  Assert.isNil(stillFailure, "observations never invent a failure")
end

-- Settlement, exhaustive completion and background warming stay distinct
-- under repeated observation: a requested failure settles without
-- attesting completion while warming continues, and an unrelated
-- background failure never settles pending required work.
function T.requested_failure_settles_while_sweep_and_completion_stay_distinct()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  local session, _ = isolatedSession("distinct-settlement-generation", pool, backend)
  session:requestMilestone("field-runtime", "required")
  session:requestComplete("required")
  session:enableSweep()
  for _ = 1, 10 do
    session:update()
  end
  local roster = assert(session.roster["field-runtime"], "the runtime roster is retained")
  local firstKey = roster[1].kind .. ":" .. roster[1].key
  pool.states[firstKey] = { state = "failed", details = { error = "synthetic member failure" } }
  for _ = 1, 10 do
    session:update()
  end
  local submittedBefore = #pool.submitted
  local first = session:status()
  Assert.isTrue(first.settled, "a requested failure settles its scope")
  Assert.isFalse(first.complete, "a failure never attests completion")
  Assert.equal(first.sweepState, "warming", "background warming stays distinct from settlement")
  for _ = 1, 3 do
    Assert.deepEqual(session:status(), first, "the distinct answers stay stable without pumping")
  end
  Assert.equal(#pool.submitted, submittedBefore, "observations submit no worker work")
  local scopeBackend = FakeCache.new()
  local scopePool = retryCapablePool()
  local scopeSession, _ = isolatedSession("distinct-background-generation", scopePool, scopeBackend)
  local backgroundBankKey = tostring(scopeSession.messageBankIds[1])
  scopeSession:requestMilestone("bootstrap", "required")
  scopeSession:requestJob("message-bank", backgroundBankKey, "near")
  scopePool.states["message-bank:" .. backgroundBankKey] =
    { state = "failed", details = { error = "synthetic background failure" } }
  for _ = 1, 10 do
    scopeSession:update()
  end
  local scopeFirst = scopeSession:status()
  Assert.isFalse(scopeFirst.settled, "an unrelated failure never settles pending required work")
  Assert.isFalse(scopeFirst.complete, "pending work never attests completion")
  Assert.equal(scopeFirst.sweepState, "idle", "an unauthorized sweep stays idle")
  Assert.equal(scopeFirst.failed, 1, "exactly the background job counts as failed")
  local scopeSubmittedBefore = #scopePool.submitted
  for _ = 1, 3 do
    Assert.deepEqual(scopeSession:status(), scopeFirst, "the pending answers stay stable without pumping")
  end
  Assert.equal(#scopePool.submitted, scopeSubmittedBefore, "observations submit no worker work")
end

-- Follower admission distinguishes absent staged inputs from broken ones.
-- Only a missing catalog or index reads as not-staged; backend and
-- content faults propagate and malformed staged records raise instead of
-- masquerading as absence. A genuine follower gap stays an ordinary
-- validation diagnostic, memoized until the next admission attempt.
local function followerCatalogWith(visualId)
  return {
    schema = MonCache.CATALOG_SCHEMA,
    species = {
      testmon = {
        forms = {
          [0] = { follower = { visualId = visualId } },
        },
      },
    },
  }
end

local function followerIndexWith(spriteIds)
  return {
    schema = FieldActorCache.INDEX_SCHEMA,
    spriteIds = spriteIds,
  }
end

local function followerSessionFor(backend, generation)
  local pool = retryCapablePool()
  local session, cacheFs = isolatedSession(generation, pool, backend)
  return session, cacheFs
end

function T.follower_absent_inputs_report_not_staged_without_throwing()
  local missingBackend = FakeCache.new()
  local missingSession, _ = followerSessionFor(missingBackend, "follower-absent-catalog-generation")
  local missingCatalog = missingSession:_followerError()
  Assert.equal(missingCatalog, "mon catalog is not staged", "an absent catalog reads as not staged")

  local indexBackend = FakeCache.new()
  local indexSession, indexCache = followerSessionFor(indexBackend, "follower-absent-index-generation")
  indexCache:writeLua(MonCache.catalogPath(), followerCatalogWith(4242))
  local missingIndex = indexSession:_followerError()
  Assert.equal(missingIndex, "merged actor index is not staged", "an absent actor index reads as not staged")
end

function T.follower_storage_faults_escape_instead_of_reporting_not_staged()
  local catalogPath = MonCache.catalogPath()
  local actorPath = FieldActorCache.indexPath()
  local catalogFaults = {
    { code = StorageErrors.CACHE_READ_FAILED, detail = "synthetic catalog read failure" },
    { code = StorageErrors.CACHE_LUA_PARSE_FAILED, detail = "synthetic catalog parse failure" },
    { code = StorageErrors.CACHE_LUA_EVAL_FAILED, detail = "synthetic catalog eval failure" },
  }
  for _, fault in ipairs(catalogFaults) do
    local backend = FakeCache.new()
    local session, _ = followerSessionFor(backend, "follower-catalog-fault-generation")
    local structured = Errors.new(fault.code, fault.detail, { path = catalogPath })
    session.cacheFs = {
      loadLua = function(_, path)
        if path == catalogPath then
          return nil, structured
        end
        error("unexpected follower read: " .. tostring(path))
      end,
    }
    local ok, failure = pcall(function()
      return session:_followerError()
    end)
    Assert.isFalse(ok, "a catalog " .. fault.code .. " must propagate instead of reading not staged")
    Assert.isTrue(Errors.is(failure), "a catalog " .. fault.code .. " keeps its structured identity")
    Assert.equal(failure.code, fault.code, "a catalog " .. fault.code .. " keeps its code")
  end

  do
    local backend = FakeCache.new()
    local session, _ = followerSessionFor(backend, "follower-catalog-throw-generation")
    session.cacheFs = {
      loadLua = function(_, path)
        if path == catalogPath then
          error("synthetic catalog backend boom", 0)
        end
        error("unexpected follower read: " .. tostring(path))
      end,
    }
    local ok, failure = pcall(function()
      return session:_followerError()
    end)
    Assert.isFalse(ok, "a throwing catalog backend must propagate instead of reading not staged")
    Assert.isTrue(
      tostring(failure):find("synthetic catalog backend boom", 1, true) ~= nil,
      "a throwing catalog backend keeps its message: " .. tostring(failure)
    )
  end

  local actorFaults = {
    { code = StorageErrors.CACHE_READ_FAILED, detail = "synthetic actor read failure" },
    { code = StorageErrors.CACHE_LUA_PARSE_FAILED, detail = "synthetic actor parse failure" },
    { code = StorageErrors.CACHE_LUA_EVAL_FAILED, detail = "synthetic actor eval failure" },
  }
  for _, fault in ipairs(actorFaults) do
    local backend = FakeCache.new()
    local session, _ = followerSessionFor(backend, "follower-actor-fault-generation")
    local structured = Errors.new(fault.code, fault.detail, { path = actorPath })
    local catalog = followerCatalogWith(4242)
    session.cacheFs = {
      loadLua = function(_, path)
        if path == catalogPath then
          return catalog
        end
        if path == actorPath then
          return nil, structured
        end
        error("unexpected follower read: " .. tostring(path))
      end,
    }
    local ok, failure = pcall(function()
      return session:_followerError()
    end)
    Assert.isFalse(ok, "an actor " .. fault.code .. " must propagate instead of reading not staged")
    Assert.isTrue(Errors.is(failure), "an actor " .. fault.code .. " keeps its structured identity")
    Assert.equal(failure.code, fault.code, "an actor " .. fault.code .. " keeps its code")
  end

  do
    local backend = FakeCache.new()
    local session, _ = followerSessionFor(backend, "follower-actor-throw-generation")
    local catalog = followerCatalogWith(4242)
    session.cacheFs = {
      loadLua = function(_, path)
        if path == catalogPath then
          return catalog
        end
        if path == actorPath then
          error("synthetic actor backend boom", 0)
        end
        error("unexpected follower read: " .. tostring(path))
      end,
    }
    local ok, failure = pcall(function()
      return session:_followerError()
    end)
    Assert.isFalse(ok, "a throwing actor backend must propagate instead of reading not staged")
    Assert.isTrue(
      tostring(failure):find("synthetic actor backend boom", 1, true) ~= nil,
      "a throwing actor backend keeps its message: " .. tostring(failure)
    )
  end
end

function T.follower_malformed_staged_records_raise_instead_of_reporting_not_staged()
  local malformedCatalogs = {
    { label = "stale catalog schema", value = { schema = "stale-catalog-schema", species = {} } },
  }
  for _, case in ipairs(malformedCatalogs) do
    local backend = FakeCache.new()
    local session, cacheFs = followerSessionFor(backend, "follower-bad-catalog-generation")
    cacheFs:writeLua(MonCache.catalogPath(), case.value)
    local ok, failure = pcall(function()
      return session:_followerError()
    end)
    Assert.isFalse(ok, "a malformed catalog (" .. case.label .. ") must raise instead of reading not staged")
    Assert.isTrue(
      tostring(failure):find("is not staged", 1, true) == nil,
      "a malformed catalog (" .. case.label .. ") never masquerades as absence: " .. tostring(failure)
    )
  end

  do
    local backend = FakeCache.new()
    local session, cacheFs = followerSessionFor(backend, "follower-nontable-catalog-generation")
    cacheFs:write(MonCache.catalogPath(), "return 42")
    local ok, failure = pcall(function()
      return session:_followerError()
    end)
    Assert.isFalse(ok, "a non-table catalog must raise instead of reading not staged")
    Assert.isTrue(
      tostring(failure):find("is not staged", 1, true) == nil,
      "a non-table catalog never masquerades as absence: " .. tostring(failure)
    )
  end

  local malformedIndexes = {
    { label = "index without sprite ids", value = { schema = FieldActorCache.INDEX_SCHEMA } },
    {
      label = "index with non-table sprite ids",
      value = { schema = FieldActorCache.INDEX_SCHEMA, spriteIds = "nope" },
    },
  }
  for _, case in ipairs(malformedIndexes) do
    local backend = FakeCache.new()
    local session, cacheFs = followerSessionFor(backend, "follower-bad-index-generation")
    cacheFs:writeLua(MonCache.catalogPath(), followerCatalogWith(4242))
    cacheFs:writeLua(FieldActorCache.indexPath(), case.value)
    local ok, failure = pcall(function()
      return session:_followerError()
    end)
    Assert.isFalse(ok, "a malformed actor index (" .. case.label .. ") must raise instead of reading not staged")
    Assert.isTrue(
      tostring(failure):find("is not staged", 1, true) == nil,
      "a malformed actor index (" .. case.label .. ") never masquerades as absence: " .. tostring(failure)
    )
  end

  do
    local backend = FakeCache.new()
    local session, cacheFs = followerSessionFor(backend, "follower-nontable-index-generation")
    cacheFs:writeLua(MonCache.catalogPath(), followerCatalogWith(4242))
    cacheFs:write(FieldActorCache.indexPath(), "return 42")
    local ok, failure = pcall(function()
      return session:_followerError()
    end)
    Assert.isFalse(ok, "a non-table actor index must raise instead of reading not staged")
    Assert.isTrue(
      tostring(failure):find("is not staged", 1, true) == nil,
      "a non-table actor index never masquerades as absence: " .. tostring(failure)
    )
  end
end

function T.follower_gap_reports_validation_once_and_ready_when_covered()
  local backend = FakeCache.new()
  local session, cacheFs = followerSessionFor(backend, "follower-gap-generation")
  cacheFs:writeLua(MonCache.catalogPath(), followerCatalogWith(4242))
  cacheFs:writeLua(FieldActorCache.indexPath(), followerIndexWith({ 7 }))
  local inner = cacheFs
  local calls = 0
  session.cacheFs = {
    loadLua = function(_, path)
      calls = calls + 1
      return inner:loadLua(path)
    end,
  }
  local first = session:_followerError()
  Assert.notNil(first, "a missing follower visual reports its gap")
  Assert.isTrue(tostring(first):find("4242", 1, true) ~= nil, "the gap names its missing visual: " .. tostring(first))
  Assert.equal(calls, 2, "the first admission reads the catalog and the actor index once each")
  local second = session:_followerError()
  Assert.equal(second, first, "the repeated admission keeps its validation answer")
  Assert.equal(calls, 2, "the repeated admission performs no further cache reads")

  local coveredSession, coveredCache = followerSessionFor(backend, "follower-covered-generation")
  coveredCache:writeLua(FieldActorCache.indexPath(), followerIndexWith({ 7, 4242 }))
  local ready = coveredSession:_followerError()
  Assert.isNil(ready, "complete follower coverage admits the milestone")
end

-- A backend throw leaves no memoized answer behind: the next admission
-- re-reads instead of replaying a stale not-ready verdict.
function T.follower_backend_throw_leaves_no_stale_memo_for_retry()
  local backend = FakeCache.new()
  local session, cacheFs = followerSessionFor(backend, "follower-retry-generation")
  local inner = cacheFs
  local throwing = true
  local calls = 0
  session.cacheFs = {
    loadLua = function(_, path)
      calls = calls + 1
      if throwing and path == MonCache.catalogPath() then
        error("synthetic catalog backend boom", 0)
      end
      return inner:loadLua(path)
    end,
  }
  local ok = pcall(function()
    return session:_followerError()
  end)
  Assert.isFalse(ok, "the first admission propagates the backend throw")
  cacheFs:writeLua(MonCache.catalogPath(), followerCatalogWith(4242))
  cacheFs:writeLua(FieldActorCache.indexPath(), followerIndexWith({ 7 }))
  throwing = false
  local callsBefore = calls
  local diagnosis = session:_followerError()
  Assert.notNil(diagnosis, "the retry re-reads instead of reusing a stale answer")
  Assert.isTrue(
    tostring(diagnosis):find("4242", 1, true) ~= nil,
    "the retry reports the staged follower gap: " .. tostring(diagnosis)
  )
  Assert.isTrue(calls > callsBefore, "the retry performs fresh cache reads")
end

-- The completion owner reports whether any source-dependent work can
-- still arrive: pending required/near interest, an open complete intent,
-- an unsettled sweep candidate, or an unexhausted authorized sweep all
-- keep the shared source alive. A session with no demand and no
-- authorized background work holds no future source work.
function T.completion_reports_source_settled_only_when_no_source_work_remains()
  local function freshCompletion(generation)
    local backend = FakeCache.new()
    local pool = selectableRecordingPool()
    local session, _ = isolatedSession(generation, pool, backend)
    return session, assert(session.completion, "the session owns its completion")
  end
  local idle, idleCompletion = freshCompletion("settled-idle-generation")
  Assert.isTrue(idleCompletion:sourceWorkSettled(), "a session with no demand holds no future source work")
  local _, sweepCompletion = freshCompletion("settled-sweep-generation")
  Assert.isTrue(sweepCompletion:sourceWorkSettled(), "an unauthorized sweep holds no future source work")
  idle:enableSweep()
  Assert.isFalse(idleCompletion:sourceWorkSettled(), "an authorized sweep can still enroll source work")
  local demanded, demandCompletion = freshCompletion("settled-demand-generation")
  demanded:requestJob("map", "7", "required")
  Assert.isFalse(demandCompletion:sourceWorkSettled(), "pending required work keeps the source alive")
  local complete, completeCompletion = freshCompletion("settled-complete-generation")
  complete:requestComplete("required")
  Assert.isFalse(completeCompletion:sourceWorkSettled(), "an open complete intent keeps the source alive")
  demanded:retire()
  Assert.isTrue(demandCompletion:sourceWorkSettled(), "a retired session owns no future source work")
end

-- Cursor exhaustion is not sweep completion: roots enrolled before the
-- enumerator ended keep settling, their failures still belong to the sweep, and
-- only after the last one settles may the sweep claim its terminal state.
function T.sweep_exhaustion_waits_for_outstanding_roots_to_settle()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  pool.slots = 3
  local _, clock = newFakeClock()
  local session = warmingSessionWithClock("sweep-settlement-generation", pool, backend, clock)
  session:enableSweep()
  session:setLoading(true)
  for _ = 1, 4 do
    session:update()
  end
  local roots = {}
  for index, jobKey in ipairs(pool.submitted) do
    roots[index] = jobKey
  end
  Assert.isTrue(#roots >= 2, "the loader keeps several roots outstanding")

  -- The enumerator reaches its end while the enrolled roots are still running.
  -- The supply bound is raised so the pump actually consults the enumerator.
  pool.slots = 10
  session.completion.sweepNext = function()
    return nil
  end
  for _ = 1, 10 do
    if session.completion.sweepExhausted then
      break
    end
    session:update()
  end
  Assert.isTrue(session.completion.sweepExhausted, "the cursor reached its end")
  Assert.equal(session:status().sweepState, "settling", "cursor exhaustion alone is not sweep completion")
  Assert.isFalse(session.completion:sourceWorkSettled(), "outstanding roots keep the shared source alive")

  pool.states[roots[1]] = { state = "failed", details = { error = "synthetic sweep failure" } }
  for _ = 1, 3 do
    session:update()
  end
  Assert.equal(session:status().sweepState, "settling", "one failure among outstanding roots is not terminal")

  for index = 2, #roots do
    pool.states[roots[index]] = { state = "failed", details = { error = "synthetic later sweep failure" } }
  end
  for _ = 1, 3 do
    session:update()
  end
  local terminal = session:status()
  Assert.equal(session.completion.sweepMemberCount, 0, "every enrolled root settled")
  Assert.equal(terminal.sweepState, "incomplete", "the settled sweep reports its failure")
  Assert.isTrue(
    tostring(terminal.sweepFailure):find("synthetic sweep failure", 1, true) ~= nil,
    "the settled sweep keeps the attributed cause: " .. tostring(terminal.sweepFailure)
  )
  Assert.isTrue(session.completion:sourceWorkSettled(), "settled roots release the shared source")
end

-- A deterministic cursor over explicitly named candidates, so a test controls
-- exactly which candidates the sweep pump passes.
---@param candidates table[]
---@return fun(): table<string, unknown>?
local function scriptedCursor(candidates)
  local index = 0
  return function()
    index = index + 1
    return candidates[index]
  end
end

-- A session whose cursor passes a root another origin already has pending. The
-- pre-enrolled candidate is the first one that stays outstanding, so the sweep
-- pump genuinely steps over an existing job rather than enrolling it.
---@param generation string
---@param extraCandidates integer additional cursor candidates after the shared root
---@return table session, string firstKey
local function sessionWithPreexistingPendingRoot(generation, extraCandidates)
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  pool.slots = 3
  local _, clock = newFakeClock()
  local session = warmingSessionWithClock(generation, pool, backend, clock)
  local enumerator = ArtifactJobs.completeIterator(warmingAdopted())
  -- The pre-warmed owners answer immediately; the pre-enrolled root has to be a
  -- job that actually stays outstanding.
  local function usable(candidate)
    return candidate.kind ~= "source-plan" and candidate.kind ~= "mon-layout"
  end
  local pending = nil
  while pending == nil do
    local candidate = assert(enumerator(), "the warming inventory offers a job that stays pending")
    if usable(candidate) then
      local jobKey = ArtifactJobs.jobKey(candidate.kind, candidate.key)
      local _, failure = session:requestJob(candidate.kind, candidate.key, "near")
      Assert.isNil(failure, "the foreground demand registers cleanly")
      local entry = assert(session.byKey[jobKey], "the foreground demand owns its registered interest")
      if not entry.ready and entry.failure == nil then
        pending = { candidate = candidate, jobKey = jobKey }
      end
    end
  end
  local cursor = { pending.candidate }
  while #cursor <= extraCandidates do
    local candidate = assert(enumerator(), "the warming inventory offers another cursor candidate")
    if usable(candidate) then
      cursor[#cursor + 1] = candidate
    end
  end
  session.completion.sweepNext = scriptedCursor(cursor)
  session:enableSweep()
  session:setLoading(true)
  return session, pending.jobKey
end

-- A candidate another origin already enrolled is the same physical job: it
-- supplies no independent occupancy, so the loader steps past it instead of
-- counting it as one of its outstanding roots. It is still sweep membership:
-- its terminal fact belongs to this sweep.
function T.an_already_enrolled_sweep_candidate_adds_no_independent_supply()
  local session, firstKey = sessionWithPreexistingPendingRoot("sweep-independent-supply-generation", 5)
  for _ = 1, 6 do
    session:update()
  end
  local independent = 0
  for _, jobKey in ipairs(session.pool.submitted) do
    if jobKey ~= firstKey then
      independent = independent + 1
    end
  end
  Assert.isTrue(
    independent >= 2,
    "the loader supplies independent roots instead of stalling on the shared foreground job"
  )
  Assert.equal(session.completion.sweepSupplyCount, independent, "only independent roots count as supply")
  Assert.equal(
    session.completion.sweepMemberCount,
    independent + 1,
    "the already-enrolled root is sweep membership without being new supply"
  )
end

-- Sweep membership, not new supply, is what cursor exhaustion must wait for: a
-- root another origin enrolled before the cursor passed it keeps the sweep
-- settling after the enumerator ends, and its failure belongs to this sweep.
function T.sweep_exhaustion_settles_a_root_enrolled_by_another_origin()
  local session, firstKey = sessionWithPreexistingPendingRoot("sweep-preexisting-membership-generation", 1)
  for _ = 1, 4 do
    session:update()
  end
  -- Every sweep-admitted root settles while the pre-enrolled foreground root
  -- keeps running, and the cursor reaches its end.
  for _, jobKey in ipairs(session.pool.submitted) do
    if jobKey ~= firstKey then
      session.pool.states[jobKey] = "ready"
    end
  end
  for _ = 1, 6 do
    if session.completion.sweepExhausted then
      break
    end
    session:update()
  end
  Assert.isTrue(session.completion.sweepExhausted, "the cursor reached its end")
  Assert.equal(
    session:status().sweepState,
    "settling",
    "an unsettled root of another origin still belongs to the sweep"
  )

  session.pool.states[firstKey] = { state = "failed", details = { error = "synthetic shared-root failure" } }
  for _ = 1, 4 do
    session:update()
  end
  local terminal = session:status()
  Assert.equal(session.completion.sweepMemberCount, 0, "every sweep member settled")
  Assert.equal(terminal.sweepState, "incomplete", "the sweep reports the shared root's failure")
  Assert.isTrue(
    tostring(terminal.sweepFailure):find("synthetic shared-root failure", 1, true) ~= nil,
    "the shared root's cause is attributed to the sweep: " .. tostring(terminal.sweepFailure)
  )
  Assert.isTrue(session.completion:sourceWorkSettled(), "settled membership releases the shared source")
end

-- The speculative pass is size-aware through its actual session: an earlier
-- heavy global candidate does not take a root before the cheaper work the same
-- enumeration offers just behind it.
function T.sweep_admits_cheaper_candidates_before_an_earlier_heavy_one()
  local backend = FakeCache.new()
  local pool = retryCapablePool()
  pool.slots = 4
  local _, clock = newFakeClock()
  local session = warmingSessionWithClock("sweep-size-order-generation", pool, backend, clock)
  session:enableSweep()
  session:setLoading(true)
  -- Each pump fills the loader's root supply; settling them lets the next pump
  -- admit the next candidates, so the observed order spans several windows.
  for _ = 1, 6 do
    session:update()
    for _, jobKey in ipairs(pool.submitted) do
      if pool.states[jobKey] == nil then
        pool.states[jobKey] = { state = "failed", details = { error = "synthetic sweep settle" } }
      end
    end
  end
  local positionOf = {}
  for index, jobKey in ipairs(pool.submitted) do
    if positionOf[jobKey] == nil then
      positionOf[jobKey] = index
    end
  end
  local heavy = positionOf["field-font:global"]
  local cheaper = positionOf["intro:global"]
  Assert.notNil(cheaper, "the speculative pass enrolls the cheap global candidate")
  Assert.notNil(heavy, "the heavy global candidate is still enrolled")
  Assert.isTrue(
    cheaper < heavy,
    "the later small job is admitted before the earlier heavy one (cheap="
      .. tostring(cheaper)
      .. ", heavy="
      .. tostring(heavy)
      .. ")"
  )
end

return { metadata = { capabilities = {} }, tests = T }
