-- Compiler-pool component scenarios cover queue ownership, in-memory map
-- publication, and unsupported host capability handling.

local Assert = require("tests.support.Assert")
local CompressedCacheFixture = require("tests.support.CompressedCacheFixture")
local SnapshotArchive = require("tests.support.SnapshotArchive")
local BundleFixture = require("tests.support.BundleFixture")
local CacheFs = require("libs.storage.src.CacheFs")
local ResidentCache = require("libs.storage.src.ResidentCache")
local FakeCache = require("tests.support.FakeCache")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local MapCacheWriter = require("romdump.src.digest.map.MapCacheWriter")
local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")

local T = {}

---@param generation string
---@param path string
---@param data love.Data
---@return ResidentCache.BatchEntry
local function packedEntry(generation, path, data)
  local packed = ResidentCache.pack(data, path)
  return {
    path = path,
    sourceId = "base:" .. generation,
    contentId = generation .. "\0" .. path,
    size = packed.size,
    method = packed.method,
    body = packed.body,
    unsignedCrc32 = packed.unsignedCrc32,
    compressedSha256 = packed.compressedSha256,
  }
end

---@return CompilerPool
local function requirePool()
  local ok, pool = pcall(require, "romdump.src.build.CompilerPool")
  Assert.isTrue(ok, "the production compiler-pool boundary is missing")
  return assert(pool) --[[@as CompilerPool]]
end

local function requirePreparedArtifact()
  local ok, prepared = pcall(require, "romdump.src.build.PreparedArtifact")
  Assert.isTrue(ok, "the production prepared-artifact boundary is missing")
  return prepared --[[@as PreparedArtifact]]
end

local function withLove(fakeLove, fn)
  local previous = rawget(_G, "love")
  rawset(_G, "love", fakeLove)
  local ok, result = pcall(fn)
  rawset(_G, "love", previous)
  if not ok then
    error(result, 0)
  end
  return result
end

local function newThreadHost(processorCount)
  local dispatched = {}
  local threads = {}
  local channels = {}
  local inputs = {}
  -- Test-local liveness control: healthy threads by default. A test may arm
  -- stopOnDispatch so the first worker that receives real work reports itself
  -- stopped with no error text, exercising the production fatal path.
  local control = { stopOnDispatch = false, stopDone = false }
  local filesystemBackend = FakeCache.new()
  local filesystem = {
    write = function(path, data)
      return filesystemBackend:write(path, data)
    end,
    read = function(path)
      return filesystemBackend:read(path)
    end,
    getInfo = function(path)
      return filesystemBackend:getInfo(path)
    end,
    createDirectory = function(path)
      return filesystemBackend:createDirectory(path)
    end,
    remove = function(path)
      return filesystemBackend:remove(path)
    end,
    getDirectoryItems = function(path)
      return filesystemBackend:getDirectoryItems(path)
    end,
  }

  local function newChannel()
    local values = {}
    local channel = {}
    function channel:push(value)
      values[#values + 1] = value
      if type(value) == "table" and value.kind == "stop" and channel.thread ~= nil then
        channel.thread.stopRequests = channel.thread.stopRequests + 1
      end
      if type(value) == "table" and value.jobKey ~= nil and channel.thread ~= nil then
        dispatched[#dispatched + 1] = value.jobKey
        if control.stopOnDispatch and not control.stopDone and threads[1] ~= nil then
          control.stopDone = true
          threads[1].stopped = true
        end
      end
      return true
    end
    function channel:pop()
      if #values == 0 then
        return nil
      end
      local value = table.remove(values, 1)
      return value
    end
    function channel:demand()
      return self:pop()
    end
    function channel:getCount()
      return #values
    end
    channels[#channels + 1] = channel
    return channel
  end

  local function newThread()
    local thread = { starts = 0, waits = 0, stopRequests = 0, stopped = false, errorText = nil }
    function thread:start(_, workerId)
      self.starts = self.starts + 1
      self.workerId = workerId
      inputs[workerId] = channels[#channels]
    end
    function thread:wait()
      self.waits = self.waits + 1
      self.stopped = true
    end
    function thread:getError()
      return self.errorText
    end
    function thread:isRunning()
      if self.stopped or self.stopRequests > 0 then
        return false
      end
      return self.starts > 0 and self.waits == 0
    end
    threads[#threads + 1] = thread
    channels[#channels].thread = thread
    return thread
  end

  return {
    love = {
      filesystem = filesystem,
      system = {
        getProcessorCount = function()
          return processorCount
        end,
      },
      timer = {
        getTime = function()
          return 0
        end,
      },
      thread = {
        newChannel = newChannel,
        newThread = newThread,
      },
    },
    dispatched = dispatched,
    threads = threads,
    channels = channels,
    inputs = inputs,
    control = control,
  }
end

function T.failed_preparation_preserves_the_previous_map()
  local prepared = requirePreparedArtifact()
  local backend = FakeCache.new()
  local cache = CacheFs.forVersion("heartgold", backend)
  local generation = "failed-preparation-generation"
  local first = BundleFixture.minimal()
  local baseline = prepared.new({
    cacheFs = cache,
    generationId = generation,
    epoch = 1,
    kind = "map",
    key = tostring(first.mapId),
    jobKey = "map:" .. first.mapId,
  })
  MapCacheWriter.stage(baseline, first)
  baseline:finishSuccess({ mapId = first.mapId, marker = first.marker })
  ResidentArtifactFixture.materialize(baseline)
  local oldMarker = cache:read(MapAssetCache.mapDir(first.mapId) .. "/complete")
  local oldScene = cache:read(MapAssetCache.mapDir(first.mapId) .. "/scene.lua")

  local artifact = prepared.new({
    cacheFs = cache,
    generationId = generation,
    epoch = 1,
    kind = "map",
    key = tostring(first.mapId),
    jobKey = "map:" .. first.mapId,
  })
  Assert.throws(function()
    MapCacheWriter.stage(artifact, { mapId = first.mapId })
  end)
  artifact:abort()

  Assert.equal(cache:read(MapAssetCache.mapDir(first.mapId) .. "/complete"), oldMarker)
  Assert.equal(cache:read(MapAssetCache.mapDir(first.mapId) .. "/scene.lua"), oldScene)
  Assert.equal(artifact:status(), "aborted", "a failed preparation seals no output")
end

-- Epoch ownership pins the census contract: a new selection inherits no
-- live lookup, the same selection is idempotent, and identical keys
-- restart as new-epoch interest while old physical slots stay busy.
function T.selected_epoch_resets_current_lookup()
  local CompilerPool = requirePool()
  local host = newThreadHost(2)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  local function mapJob(key, mapId, priority, epoch)
    return {
      generationId = "epoch-generation",
      epoch = epoch,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = priority,
      sizeClass = "normal",
      dependencies = {},
      payload = { mapId = mapId },
    }
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = "epoch-generation" }, 1)
    pool:request(mapJob("60", 60, 100, 1))
    pool:request(mapJob("60", 60, 100, 1))
    pool:selectGeneration({ versionId = "heartgold", generationId = "epoch-generation" }, 1)
    pool:request(mapJob("60", 60, 100, 1))
    pool:update()
  end)
  Assert.deepEqual(host.dispatched, { "map:60" }, "one job exists per identity within its epoch")
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = "epoch-generation" }, 2)
  end)
  Assert.equal(pool:status("map:60"), "unknown", "the new epoch inherits no live lookup")
  withLove(host.love, function()
    pool:request(mapJob("60", 60, 100, 2))
    pool:update()
  end)
  Assert.equal(pool:status("map:60"), "queued", "identical keys restart as new-epoch interest")
  Assert.deepEqual(host.dispatched, { "map:60" }, "the new record waits on the still-busy old slot")
  local diagnostics = pool:diagnostics()
  Assert.isTrue(
    tostring(diagnostics.workerStates):find("busy", 1, true) ~= nil,
    "old physical slots stay busy across selections: " .. tostring(diagnostics.workerStates)
  )
  pool:shutdown()
end

-- Queued promotion reorders dispatch while running work holds its slot:
-- strengthening a queued record promotes it, strengthening a running
-- record neither preempts nor resubmits it.
function T.queued_promotion_reorders_dispatch_while_running_holds()
  local CompilerPool = requirePool()
  local host = newThreadHost(2)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  local function mapJob(key, mapId, priority)
    return {
      generationId = "promotion-generation",
      epoch = 1,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = priority,
      sizeClass = "normal",
      dependencies = {},
      payload = { mapId = mapId },
    }
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = "promotion-generation" }, 1)
    pool:request(mapJob("60", 60, 100))
    pool:request(mapJob("61", 61, 100))
    pool:request(mapJob("60", 60, 0))
    pool:update()
  end)
  Assert.deepEqual(host.dispatched, { "map:60" }, "the promoted queued job dispatches first")
  Assert.equal(pool:status("map:60"), "running", "the promoted job executes")
  Assert.equal(pool:status("map:61"), "queued", "unpromoted work waits")
  withLove(host.love, function()
    pool:request(mapJob("60", 60, 0))
    pool:update()
  end)
  Assert.deepEqual(host.dispatched, { "map:60" }, "strengthening a running job resubmits nothing")
  Assert.equal(pool:status("map:60"), "running", "running work is never preempted")
  Assert.equal(pool:status("map:61"), "queued", "the waiter still waits on the busy slot")
  pool:shutdown()
end

-- Retirement cancels logical queued work: the record reads cancelled, no
-- new work is accepted into the retired selection, and the next epoch
-- starts clean.
function T.retired_selection_cancels_queued_work()
  local CompilerPool = requirePool()
  local host = newThreadHost(2)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  local function mapJob(key, mapId, priority, epoch)
    return {
      generationId = "retirement-generation",
      epoch = epoch,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = priority,
      sizeClass = "normal",
      dependencies = {},
      payload = { mapId = mapId },
    }
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = "retirement-generation" }, 1)
    pool:request(mapJob("60", 60, 100, 1))
    Assert.isTrue(pool:retireSelection(1), "retirement accepts its epoch")
    Assert.isFalse(pool:retireSelection(1), "retirement does not repeat")
  end)
  Assert.equal(pool:status("map:60"), "cancelled", "retired queued work reads cancelled")
  local ok = pcall(function()
    withLove(host.love, function()
      pool:request(mapJob("61", 61, 100, 1))
    end)
  end)
  Assert.isFalse(ok, "the retired selection accepts no later work")
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = "retirement-generation" }, 2)
    pool:request(mapJob("60", 60, 100, 2))
  end)
  Assert.equal(pool:status("map:60"), "queued", "the next epoch accepts the key as new work")
  pool:shutdown()
end

function T.queued_jobs_are_deduplicated_and_priority_fifo()
  local CompilerPool = requirePool()
  local host = newThreadHost(4)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = "deduplication-generation" }, 1)
  end)

  local function mapJob(key, mapId, priority)
    return {
      generationId = "deduplication-generation",
      epoch = 1,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = priority,
      sizeClass = "normal",
      dependencies = {},
      payload = { mapId = mapId },
    }
  end

  withLove(host.love, function()
    pool:request(mapJob("60", 60, 100))
    pool:request(mapJob("61", 61, 10))
    pool:request(mapJob("60", 60, 0))
    pool:request(mapJob("62", 62, 10))
    pool:update()
  end)

  -- The bounded batch pool runs two workers: the promoted map:60 keeps its
  -- original sequence ahead of map:61, and map:62 waits for a free worker.
  Assert.deepEqual(host.dispatched, { "map:60", "map:61" })
  Assert.equal(pool:status("map:60"), "running")
  Assert.equal(pool:status("map:61"), "running")
  Assert.equal(pool:status("map:62"), "queued")
  pool:shutdown()
end

function T.missing_thread_support_fails_before_cache_mutation()
  local CompilerPool = requirePool()
  for _, mode in ipairs({ "batch", "interactive" }) do
    local createdWorkers = 0
    local fakeLove = {
      system = {
        getProcessorCount = function()
          return 4
        end,
      },
      thread = {
        newThread = function()
          createdWorkers = createdWorkers + 1
          return {}
        end,
        newChannel = function()
          return {}
        end,
      },
    }
    withLove(fakeLove, function()
      local err = Assert.throws(function()
        CompilerPool.new({ versionId = "heartgold", mode = mode })
      end)
      Assert.isTrue(tostring(err):lower():find("thread", 1, true) ~= nil, "error names missing thread support")
    end)
    Assert.equal(createdWorkers, 0, "capability preflight starts no workers")
  end
end

function T.dispatch_failure_joins_started_workers()
  local CompilerPool = requirePool()
  local started = {}
  local threads = {}
  local armFailure = false
  local function channel()
    local values = {}
    return {
      push = function(_, value)
        values[#values + 1] = value
        return true
      end,
      pop = function()
        if #values == 0 then
          return nil
        end
        return table.remove(values, 1)
      end,
      demand = function(self)
        return self:pop()
      end,
      getCount = function()
        return #values
      end,
    }
  end
  local fakeLove = {
    system = {
      getProcessorCount = function()
        return 4
      end,
    },
    thread = {
      newChannel = channel,
      newThread = function()
        if armFailure and #threads == 1 then
          error("injected worker construction failure")
        end
        local thread = { waits = 0 }
        function thread:start()
          started[#started + 1] = self
        end
        function thread:wait()
          self.waits = self.waits + 1
        end
        function thread:getError()
          return nil
        end
        threads[#threads + 1] = thread
        return thread
      end,
    },
  }

  withLove(fakeLove, function()
    local pool = CompilerPool.new({ versionId = "heartgold", mode = "batch" })
    Assert.equal(#threads, 0, "construction acquires no compiler thread")
    armFailure = true
    pool:selectGeneration({ versionId = "heartgold", generationId = "construction-failure-generation" }, 1)
    for _, key in ipairs({ "60", "61" }) do
      pool:request({
        generationId = "construction-failure-generation",
        epoch = 1,
        versionId = "heartgold",
        kind = "map",
        key = key,
        jobKey = "map:" .. key,
        priority = 0,
        sizeClass = "normal",
        dependencies = {},
        payload = { mapId = tonumber(key) },
      })
    end
    Assert.throws(function()
      pool:update()
    end, "the second lazy worker construction fails")
  end)
  Assert.equal(#started, 1, "workers before the failed construction were started")
  for _, thread in ipairs(threads) do
    Assert.equal(thread.waits, 1, "each acquired worker is joined exactly once")
  end
end

-- Shared publication keeps one committed body for equal logical content even
-- when valid DEFLATE encodings differ. It compares the logical bytes once,
-- without the obsolete PNG-era semantic pass, and contradictory transport
-- metadata cannot be hidden by a byte-identical fast path.
function T.shared_reconciliation_compares_different_encodings_once_and_rejects_bad_metadata()
  local CompilerPool = requirePool()
  local ArtifactState = require("romdump.src.build.ArtifactState")
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  local host = newThreadHost(2)
  host.love.data = hostLove.data
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "shared-encoding-generation"
  local path = "data/generated/geometry/shared-encoding"
  local text = string.rep("shared-content-0123456789\n", 256)
  local firstBody, secondBody
  local function entryAtLevel(level)
    local logical = assert(hostLove.data.newByteData(text))
    local body = assert(hostLove.data.compress("data", "deflate", logical, level))
    logical:release()
    return {
      path = path,
      sourceId = "base:" .. generation,
      contentId = generation .. "\0" .. path,
      size = #text,
      method = 8,
      body = body,
      unsignedCrc32 = SnapshotArchive.crc32(text),
      compressedSha256 = CompressedCacheFixture.sha256(body),
    }
  end
  local function commit(key, entry)
    return pool:_commitArtifact({
      versionId = "heartgold",
      generationId = generation,
      epoch = 1,
      kind = "map",
      key = key,
      dependencies = {},
    }, {
      marker = "ready-" .. key,
      sharedPaths = { path },
      entries = { entry },
    })
  end
  local ok, failure = xpcall(function()
    withLove(host.love, function()
      pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
      pool.sourceSettledQuery = function()
        return false
      end
      local first = entryAtLevel(1)
      firstBody = first.body
      commit("80", first)
      local committed = assert(pool:cacheFs():resolveAsset(path))
      Assert.isTrue(committed.body == first.body, "the first encoding remains authoritative")

      local second = entryAtLevel(9)
      secondBody = second.body
      Assert.isTrue(
        second.body:getString() ~= first.body:getString(),
        "the fixture uses distinct valid DEFLATE encodings"
      )
      Assert.equal(second.size, committed.size, "logical sizes agree")
      Assert.equal(second.unsignedCrc32, committed.unsignedCrc32, "logical CRCs agree")
      local firstLogical = ResidentCache.readBlob(committed)
      local secondLogical = ResidentCache.readBlob(second)
      Assert.equal(
        firstLogical:getString(),
        secondLogical:getString(),
        "both encodings materialize the same logical bytes"
      )
      firstLogical:release()
      secondLogical:release()
      local compared, commitFailure = pcall(commit, "81", second)
      Assert.isTrue(compared, "equal logical content commits across encodings: " .. tostring(commitFailure))
      Assert.isTrue(pool:cacheFs():resolveAsset(path) == committed, "equal content retains the first committed body")
      local facts = assert(pool:artifactFacts())
      Assert.deepEqual(assert(ArtifactState.read(facts, "map", "80")).files, { path }, "the first fact shares the body")
      Assert.deepEqual(
        assert(ArtifactState.read(facts, "map", "81")).files,
        { path },
        "the second fact shares the body"
      )

      local contradictory = {}
      for key, value in pairs(second) do
        contradictory[key] = value
      end
      contradictory.size = contradictory.size + 1
      local rejected, conflict = pcall(commit, "82", contradictory)
      Assert.isFalse(rejected, "contradictory logical metadata is not accepted as identical content")
      Assert.isTrue(
        tostring(conflict):find("PREPARED_SHARED_CONFLICT", 1, true) ~= nil,
        "the metadata contradiction names the shared-content conflict: " .. tostring(conflict)
      )
      Assert.isTrue(pool:cacheFs():resolveAsset(path) == committed, "a contradiction preserves the committed body")
      Assert.isNil(ArtifactState.read(facts, "map", "82"), "a contradictory artifact publishes no fact")
    end)
  end, debug.traceback)
  pcall(pool.shutdown, pool)
  if secondBody ~= nil then
    secondBody:release()
  end
  if firstBody ~= nil then
    firstBody:release()
  end
  if not ok then
    error(failure, 0)
  end
end

-- Two artifacts may declare one shared payload: the controller reconciles it
-- at commit, reuses the committed bytes for an identical declaration, and
-- refuses the whole artifact when its bytes contradict them.
function T.staged_shared_files_promote_once_and_conflicts_fail()
  local CompilerPool = requirePool()
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  local host = newThreadHost(2)
  host.love.data = hostLove.data
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "shared-promotion-generation"
  local sharedPath = "data/generated/geometry/shared"
  local function bytes(text)
    return assert(hostLove.data.newByteData(text))
  end
  local function dispatchMap(key)
    withLove(host.love, function()
      pool:request({
        generationId = generation,
        epoch = 1,
        versionId = "heartgold",
        kind = "map",
        key = key,
        jobKey = "map:" .. key,
        priority = 0,
        sizeClass = "normal",
        dependencies = {},
        payload = { mapId = tonumber(key) },
      })
      pool:update()
    end)
    return assert(host.channels[2]:pop(), "the worker received the job")
  end
  local function reportShared(dispatched, key, sharedText)
    local shared = bytes(sharedText)
    local marker = bytes("ready")
    host.channels[1]:push({
      workerId = 1,
      epoch = 1,
      generationId = generation,
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      dispatchId = dispatched.dispatchId,
      status = "prepared",
      marker = "complete",
      ownedRoots = { "data/generated/maps/" .. key },
      sharedPaths = { sharedPath },
      entries = {
        packedEntry(generation, sharedPath, shared),
        packedEntry(generation, "data/generated/maps/" .. key .. "/complete", marker),
      },
    })
    withLove(host.love, function()
      pool:update()
    end)
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    pool.sourceSettledQuery = function()
      return false
    end
  end)

  reportShared(dispatchMap("61"), "61", "first")
  Assert.equal(pool:status("map:61"), "ready", "the first artifact commits its shared payload")
  local sharedEntry = assert(pool:cacheFs():resolveAsset(sharedPath), "the shared payload is resident")
  Assert.equal(sharedEntry.body:getString(), "first")

  reportShared(dispatchMap("62"), "62", "first")
  Assert.equal(pool:status("map:62"), "ready", "identical shared bytes commit once")
  Assert.isTrue(
    pool:cacheFs():resolveAsset(sharedPath) == sharedEntry,
    "identical shared bytes reuse the committed buffer"
  )
  Assert.equal(pool:cacheFs():readData("data/generated/maps/62/complete"):getString(), "ready")

  reportShared(dispatchMap("63"), "63", "different")
  local state, details = pool:status("map:63")
  Assert.equal(state, "failed", "a shared contradiction refuses the whole artifact")
  Assert.isTrue(
    tostring(details and details.error or ""):find("PREPARED_SHARED_CONFLICT", 1, true) ~= nil,
    "the contradiction names its cause: " .. tostring(details and details.error)
  )
  Assert.equal(
    pool:cacheFs():readData(sharedPath):getString(),
    "first",
    "a shared conflict never overwrites committed bytes"
  )
  Assert.isNil(
    pool:cacheFs():resolveAsset("data/generated/maps/63/complete"),
    "a shared conflict exposes no family output"
  )
  pool:shutdown()
end

-- Two artifacts may publish one logical path without declaring it shared: an
-- owned output of both resolves to the payload the first artifact installed,
-- each fact keeps its own declarations, one captured cut lists the payload
-- once, and a contradiction still refuses the whole artifact.
function T.overlapping_owned_outputs_commit_once_and_conflicts_fail()
  local CompilerPool = requirePool()
  local ArtifactState = require("romdump.src.build.ArtifactState")
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  local host = newThreadHost(2)
  host.love.data = hostLove.data
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "owned-overlap-generation"
  local ownedPath = "data/generated/geometry/overlapped"
  local function bytes(text)
    return assert(hostLove.data.newByteData(text))
  end
  local function dispatchMap(key)
    withLove(host.love, function()
      pool:request({
        generationId = generation,
        epoch = 1,
        versionId = "heartgold",
        kind = "map",
        key = key,
        jobKey = "map:" .. key,
        priority = 0,
        sizeClass = "normal",
        dependencies = {},
        payload = { mapId = tonumber(key) },
      })
      pool:update()
    end)
    return assert(host.channels[2]:pop(), "the worker received the job")
  end
  local function reportOwned(dispatched, key, ownedText)
    local owned = bytes(ownedText)
    local marker = bytes("ready")
    host.channels[1]:push({
      workerId = 1,
      epoch = 1,
      generationId = generation,
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      dispatchId = dispatched.dispatchId,
      status = "prepared",
      marker = "complete",
      ownedRoots = { ownedPath, "data/generated/maps/" .. key },
      sharedPaths = {},
      entries = {
        packedEntry(generation, ownedPath, owned),
        packedEntry(generation, "data/generated/maps/" .. key .. "/complete", marker),
      },
    })
    withLove(host.love, function()
      pool:update()
    end)
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    pool.sourceSettledQuery = function()
      return false
    end
  end)

  reportOwned(dispatchMap("71"), "71", "overlapped")
  Assert.equal(pool:status("map:71"), "ready", "the first artifact commits its owned output")
  local committed = assert(pool:cacheFs():resolveAsset(ownedPath), "the owned output is resident")
  Assert.equal(committed.body:getString(), "overlapped")

  reportOwned(dispatchMap("72"), "72", "overlapped")
  Assert.equal(pool:status("map:72"), "ready", "an artifact producing an identical owned output commits")
  Assert.isTrue(
    pool:cacheFs():resolveAsset(ownedPath) == committed,
    "identical owned bytes reuse the committed buffer instead of replacing it"
  )
  local facts = assert(pool:artifactFacts())
  for _, key in ipairs({ "71", "72" }) do
    local fact = assert(ArtifactState.read(facts, "map", key), "each artifact keeps its own fact: " .. key)
    Assert.deepEqual(fact.files, {
      ownedPath,
      "data/generated/maps/" .. key .. "/complete",
    }, "each fact names the payload it published: " .. key)
    Assert.deepEqual(fact.ownedRoots, {
      ownedPath,
      "data/generated/maps/" .. key,
    }, "each fact keeps its owned roots: " .. key)
    Assert.deepEqual(fact.sharedPaths, {}, "neither artifact declares the payload shared: " .. key)
  end

  local cut = pool:snapshotCut({ versionId = "heartgold", generationId = generation }, { sequence = 1 })
  local rows, carried = 0, nil
  for _, entry in ipairs(cut.entries) do
    if entry.path == ownedPath then
      rows = rows + 1
      carried = entry.body
    end
  end
  Assert.equal(rows, 1, "one cut lists the overlapping payload once")
  Assert.isTrue(carried == committed.body, "the cut carries the committed buffer")
  Assert.equal(#cut.artifacts, 2, "both artifacts are captured")
  for _, artifact in ipairs(cut.artifacts) do
    local namesPayload = false
    for _, path in ipairs(artifact.files) do
      if path == ownedPath then
        namesPayload = true
      end
    end
    Assert.isTrue(namesPayload, "each captured artifact names the payload it published")
  end

  reportOwned(dispatchMap("73"), "73", "contradiction")
  local state, details = pool:status("map:73")
  Assert.equal(state, "failed", "a contradictory owned output refuses the whole artifact")
  Assert.isTrue(
    tostring(details and details.error or ""):find("PREPARED_SHARED_CONFLICT", 1, true) ~= nil,
    "the contradiction names its cause: " .. tostring(details and details.error)
  )
  Assert.isTrue(
    pool:cacheFs():resolveAsset(ownedPath) == committed,
    "a contradiction never overwrites the committed payload"
  )
  Assert.isNil(
    pool:cacheFs():resolveAsset("data/generated/maps/73/complete"),
    "a contradictory artifact exposes no family output"
  )

  -- The boot side of a hydrate: the captured cut seeds a fresh committed
  -- generation as one payload and both artifact facts.
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 2)
    pool:seedCommittedGeneration(cut.entries, cut.artifacts)
  end)
  local seeded = assert(pool:cacheFs():resolveAsset(ownedPath), "a hydrated cut carries the payload")
  Assert.equal(seeded.body:getString(), "overlapped")
  local seededFacts = assert(pool:artifactFacts())
  for _, key in ipairs({ "71", "72" }) do
    Assert.notNil(ArtifactState.read(seededFacts, "map", key), "a hydrated cut keeps its fact: " .. key)
  end
  pool:shutdown()
end

function T.shutdown_is_idempotent_and_joins_workers()
  local CompilerPool = requirePool()
  local host = newThreadHost(4)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ versionId = "heartgold", mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  withLove(host.love, function()
    Assert.equal(#host.threads, 0, "construction starts no shutdown worker")
    pool:selectGeneration({ versionId = "heartgold", generationId = "shutdown-generation" }, 1)
    pool:request({
      generationId = "shutdown-generation",
      epoch = 1,
      versionId = "heartgold",
      kind = "map",
      key = "60",
      jobKey = "map:60",
      priority = 0,
      sizeClass = "normal",
      dependencies = {},
      payload = { mapId = 60 },
    })
    pool:update()
  end)
  Assert.equal(pool:workerSlotCount(), 1, "shutdown owns the worker started by real demand")
  pool:shutdown()
  pool:shutdown()
  Assert.equal(pool:workerSlotCount(), 0, "shutdown retains no joined worker records")
  for _, thread in ipairs(host.threads) do
    Assert.equal(thread.waits, 1, "shutdown joins every worker once")
  end
end

-- A worker whose thread never provably joins forbids a successful
-- shutdown: the failure surfaces, the failed worker stays unjoined,
-- every other worker is still joined, and no later call can claim
-- success until the join genuinely completes.
function T.failed_worker_join_forbids_successful_shutdown()
  local CompilerPool = requirePool()
  local host = newThreadHost(4)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ versionId = "heartgold", mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = "join-failure-generation" }, 1)
    for _, key in ipairs({ "60", "61" }) do
      pool:request({
        generationId = "join-failure-generation",
        epoch = 1,
        versionId = "heartgold",
        kind = "map",
        key = key,
        jobKey = "map:" .. key,
        priority = 0,
        sizeClass = "normal",
        dependencies = {},
        payload = { mapId = tonumber(key) },
      })
    end
    pool:update()
  end)
  Assert.equal(pool:workerSlotCount(), 2, "two concurrent jobs start the workers under shutdown")
  local failing = assert(host.threads[1], "a first worker owns the injected failure")
  local realWait = failing.wait
  failing.wait = function(_)
    error("injected worker join failure", 0)
  end
  local firstOk, firstResult = pcall(function()
    return pool:shutdown()
  end)
  Assert.isFalse(firstOk and firstResult == true, "an unproved join never reports successful shutdown")
  Assert.isFalse(pool.workers[1].joined, "a failed wait never marks its worker joined")
  Assert.equal(host.threads[2].waits, 1, "shutdown still joins every other worker")
  failing.wait = realWait
  Assert.isTrue(pool:shutdown(), "a genuinely completed join reports success")
  Assert.isTrue(pool:shutdown(), "a proved shutdown stays idempotent")
  for _, thread in ipairs(host.threads) do
    Assert.equal(thread.waits, 1, "a proved shutdown joins every worker exactly once")
  end
end

function T.worker_dispatcher_rejects_unknown_job_kinds()
  local CompilerWorker = require("romdump.src.build.CompilerWorker")
  Assert.throws(function()
    CompilerWorker.execute({ kind = "unknown", key = "unknown:1" }, {})
  end)
end

function T.plain_worker_failures_keep_their_message()
  local CompilerPool = requirePool()
  local prepared = requirePreparedArtifact()
  local ScopedFs = require("libs.storage.src.ScopedFs")
  local backendStore = FakeCache.new()
  local filesystem = {
    write = function(path, data)
      return backendStore:write(path, data)
    end,
    read = function(path)
      return backendStore:read(path)
    end,
    getInfo = function(path)
      return backendStore:getInfo(path)
    end,
    createDirectory = function(path)
      return backendStore:createDirectory(path)
    end,
    remove = function(path)
      return backendStore:remove(path)
    end,
    getDirectoryItems = function(path)
      return backendStore:getDirectoryItems(path)
    end,
  }
  local resultChannel = nil
  local inputChannels = {}
  local channels = {}
  local function newChannel()
    local values = {}
    local channel = {}
    function channel:push(value)
      values[#values + 1] = value
      return true
    end
    function channel:pop()
      if #values == 0 then
        return nil
      end
      return table.remove(values, 1)
    end
    function channel:demand()
      return self:pop()
    end
    function channel:getCount()
      return #values
    end
    channels[#channels + 1] = channel
    return channel
  end
  local function newThread()
    local thread = { starts = 0, waits = 0 }
    function thread:start()
      self.starts = self.starts + 1
    end
    function thread:wait()
      self.waits = self.waits + 1
    end
    function thread:getError()
      return nil
    end
    function thread:isRunning()
      return self.starts > 0 and self.waits == 0
    end
    return thread
  end
  local fakeLove = {
    filesystem = filesystem,
    system = {
      getProcessorCount = function()
        return 2
      end,
    },
    timer = {
      getTime = function()
        return 0
      end,
    },
    thread = {
      newChannel = newChannel,
      newThread = newThread,
    },
  }
  local generationId = "plain-failure-generation"
  local pool = assert(withLove(fakeLove, function()
    local instance = CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
    instance:selectGeneration({ versionId = "heartgold", generationId = generationId }, 1)
    instance:request({
      versionId = "heartgold",
      generationId = generationId,
      epoch = 1,
      kind = "map",
      key = "60",
      jobKey = "map:60",
      priority = 0,
      sizeClass = "normal",
      dependencies = {},
      payload = { mapId = 60 },
    })
    instance:update()
    return instance
  end))
  resultChannel = channels[1]
  for index = 2, #channels do
    inputChannels[#inputChannels + 1] = channels[index]
  end
  local dispatchId, workerId = nil, nil
  for offset, channel in ipairs(inputChannels) do
    local dispatched = channel:pop()
    if type(dispatched) == "table" and dispatched.jobKey == "map:60" then
      dispatchId = dispatched.dispatchId
      workerId = offset
    end
  end
  Assert.notNil(dispatchId, "the pool dispatched the job with its dispatch identity")
  Assert.notNil(workerId, "the pool dispatched the job to a known worker")
  local backend = withLove(fakeLove, function()
    return ScopedFs.loveBackend()
  end)
  local cache = CacheFs.forVersion("heartgold", backend)
  local artifact = prepared.new({
    cacheFs = cache,
    generationId = generationId,
    epoch = 1,
    kind = "map",
    key = "60",
    jobKey = "map:60",
    dispatchId = dispatchId,
  })
  local cause = artifact:finishFailure("plain worker boom")
  resultChannel:push({
    workerId = workerId,
    epoch = 1,
    generationId = generationId,
    kind = "map",
    key = "60",
    jobKey = "map:60",
    dispatchId = dispatchId,
    status = "failed",
    error = cause.message,
  })
  withLove(fakeLove, function()
    pool:update()
  end)
  local state, details = pool:status("map:60")
  Assert.equal(state, "failed", "the worker failure settles the job")
  local message = tostring(details and details.error or "")
  Assert.isTrue(
    message:find("plain worker boom", 1, true) ~= nil,
    "the surfaced failure keeps the worker message: " .. message
  )
  Assert.isTrue(
    message:find("table: 0x", 1, true) == nil,
    "the surfaced failure is never an opaque table address: " .. message
  )
  pool:shutdown()
end

-- An unstaged worker failure keeps the cause its completion carries: with
-- no prepared stage to open, the pool falls back to the worker-sent detail
-- before the generic fault. The second job proves a typed cause keeps its
-- code and throw-site trace, and that consecutive failures on one worker
-- never cross-contaminate.
function T.unstaged_worker_failures_keep_their_worker_cause()
  local CompilerPool = requirePool()
  local backendStore = FakeCache.new()
  local filesystem = {
    write = function(path, data)
      return backendStore:write(path, data)
    end,
    read = function(path)
      return backendStore:read(path)
    end,
    getInfo = function(path)
      return backendStore:getInfo(path)
    end,
    createDirectory = function(path)
      return backendStore:createDirectory(path)
    end,
    remove = function(path)
      return backendStore:remove(path)
    end,
    getDirectoryItems = function(path)
      return backendStore:getDirectoryItems(path)
    end,
  }
  local resultChannel = nil
  local inputChannels = {}
  local channels = {}
  local function newChannel()
    local values = {}
    local channel = {}
    function channel:push(value)
      values[#values + 1] = value
      return true
    end
    function channel:pop()
      if #values == 0 then
        return nil
      end
      return table.remove(values, 1)
    end
    function channel:demand()
      return self:pop()
    end
    function channel:getCount()
      return #values
    end
    channels[#channels + 1] = channel
    return channel
  end
  local function newThread()
    local thread = { starts = 0, waits = 0 }
    function thread:start()
      self.starts = self.starts + 1
    end
    function thread:wait()
      self.waits = self.waits + 1
    end
    function thread:getError()
      return nil
    end
    function thread:isRunning()
      return self.starts > 0 and self.waits == 0
    end
    return thread
  end
  local fakeLove = {
    filesystem = filesystem,
    system = {
      getProcessorCount = function()
        return 2
      end,
    },
    timer = {
      getTime = function()
        return 0
      end,
    },
    thread = {
      newChannel = newChannel,
      newThread = newThread,
    },
  }
  local generationId = "unstaged-cause-generation"
  local pool = assert(withLove(fakeLove, function()
    local instance = CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
    instance:selectGeneration({ versionId = "heartgold", generationId = generationId }, 1)
    instance:request({
      versionId = "heartgold",
      generationId = generationId,
      epoch = 1,
      kind = "map",
      key = "60",
      jobKey = "map:60",
      priority = 0,
      sizeClass = "normal",
      dependencies = {},
      payload = { mapId = 60 },
    })
    instance:request({
      versionId = "heartgold",
      generationId = generationId,
      epoch = 1,
      kind = "map",
      key = "61",
      jobKey = "map:61",
      priority = 0,
      sizeClass = "normal",
      dependencies = {},
      payload = { mapId = 61 },
    })
    instance:update()
    return instance
  end))
  resultChannel = channels[1]
  for index = 2, #channels do
    inputChannels[#inputChannels + 1] = channels[index]
  end
  local function popDispatch(jobKey)
    for offset, channel in ipairs(inputChannels) do
      local dispatched = channel:pop()
      if type(dispatched) == "table" and dispatched.jobKey == jobKey then
        return dispatched, offset
      end
    end
    return nil, nil
  end
  local first, firstWorker = popDispatch("map:60")
  Assert.notNil(first, "the pool dispatches the first job with a stage name")
  resultChannel:push({
    workerId = firstWorker,
    epoch = 1,
    generationId = generationId,
    kind = "map",
    key = "60",
    jobKey = "map:60",
    dispatchId = first.dispatchId,
    status = "failed",
    error = "synthetic compile boom",
  })
  withLove(fakeLove, function()
    pool:update()
  end)
  local state60, details60 = pool:status("map:60")
  Assert.equal(state60, "failed", "the unstaged worker failure settles the job")
  local message60 = tostring(details60 and details60.error or "")
  Assert.isTrue(
    message60:find("synthetic compile boom", 1, true) ~= nil,
    "the surfaced failure keeps the worker message: " .. message60
  )
  Assert.isTrue(
    message60:find("worker failed", 1, true) == nil,
    "the surfaced failure is not the generic fault: " .. message60
  )
  local second, secondWorker = popDispatch("map:61")
  Assert.notNil(second, "the freed worker dispatches the second job")
  resultChannel:push({
    workerId = secondWorker,
    epoch = 1,
    generationId = generationId,
    kind = "map",
    key = "61",
    jobKey = "map:61",
    dispatchId = second.dispatchId,
    status = "failed",
    error = {
      code = "BAG_SOURCE_INVALID",
      message = "bag synthetic boom",
      context = { path = "assets/generated/maps/textures/drifted.g4im" },
      traceback = "stack traceback:\n\tsynthetic:1",
    },
  })
  withLove(fakeLove, function()
    pool:update()
  end)
  local state61, details61 = pool:status("map:61")
  Assert.equal(state61, "failed", "the typed worker failure settles the job")
  local message61 = tostring(details61 and details61.error or "")
  Assert.isTrue(
    message61:find("BAG_SOURCE_INVALID: bag synthetic boom", 1, true) ~= nil,
    "the surfaced failure keeps the typed cause: " .. message61
  )
  Assert.isTrue(
    message61:find("stack traceback", 1, true) ~= nil,
    "the surfaced failure keeps the throw-site trace: " .. message61
  )
  Assert.isTrue(
    message61:find("assets/generated/maps/textures/drifted.g4im", 1, true) ~= nil,
    "the surfaced failure keeps the diagnostic context: " .. message61
  )
  Assert.isTrue(
    message61:find("synthetic compile boom", 1, true) == nil,
    "consecutive failures never cross-contaminate: " .. message61
  )
  pool:shutdown()
end
-- A worker thread that stops behind a real command keeps truthful evidence:
-- The command preserves a worker failure recorded by the pool and joins the
-- worker exactly once. Real command, session, dependencies, and pool; only
-- the thread transport is controlled.
function T.stopped_worker_returns_recorded_failure_and_joins_worker()
  local CacheBuilder = require("romdump.src.CacheBuilder")
  local backend = FakeCache.new()
  local realForVersion = CacheFs.forVersion
  CacheFs.forVersion = function(versionId)
    return realForVersion(versionId, backend)
  end
  local host = newThreadHost(2)
  host.control.stopOnDispatch = true
  local ok, outcome = pcall(function()
    return withLove(host.love, function()
      local report, err = CacheBuilder.prepareVersion("heartgold", {
        identity = {
          versionId = "heartgold",
          generationId = "stopped-worker-generation",
          producerId = "d" .. string.rep("1", 64),
        },
        requirements = { "field-camera:global", "field-weather:global" },
        log = function() end,
      })
      -- Box both returns: the transport helper keeps only the first value.
      return { report = report, failure = err }
    end)
  end)
  local report = ok and outcome.report or nil
  local err = ok and outcome.failure or outcome
  CacheFs.forVersion = realForVersion
  Assert.isTrue(ok, "a recorded pool failure is handled instead of escaping: " .. tostring(report))
  Assert.isNil(report, "an interrupted command returns no success report")
  Assert.equal(err, "compiler worker stopped unexpectedly", "the command preserves the recorded fatal value")
  Assert.equal(#host.dispatched, 1, "only the first job reaches a worker before the stop")
  Assert.equal(#host.threads, 1, "one physical worker serves the command")
  Assert.equal(host.threads[1].waits, 1, "the stopped worker joins exactly once")
end

-- Large-backlog dispatch keeps priority/FIFO/admission order without sorting
-- the queued corpus on the dispatch path: a promoted sweep job keeps its
-- original sequence among required jobs while weaker work waits.
function T.large_backlog_dispatch_preserves_order_without_whole_queue_sort()
  local CompilerPool = requirePool()
  local host = newThreadHost(3)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "backlog-order-generation"
  local function mapJob(key, mapId, priority, sizeClass)
    return {
      generationId = generation,
      epoch = 1,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = priority,
      sizeClass = sizeClass or "normal",
      dependencies = {},
      payload = { mapId = mapId },
    }
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    for index = 1, 1200 do
      pool:request(mapJob(tostring(30000 + index), 30000 + index, 100))
    end
    pool:request(mapJob("31201", 31201, 10))
    pool:request(mapJob("31202", 31202, 10))
    pool:request(mapJob("31203", 31203, 0))
    pool:request(mapJob("30001", 30001, 0))
    local realSort = table.sort
    table.sort = function(list)
      assert(#list <= 16, "hot-path whole-queue sort during dispatch")
      return realSort(list)
    end
    local ok, sortFailure = pcall(function()
      pool:update()
    end)
    table.sort = realSort
    if not ok then
      error(sortFailure, 0)
    end
  end)
  Assert.deepEqual(
    { host.dispatched[1], host.dispatched[2] },
    { "map:30001", "map:31203" },
    "the promoted sweep job keeps its original sequence ahead of the later required job"
  )
  Assert.equal(pool:status("map:30001"), "running", "the promoted job executes")
  Assert.equal(pool:status("map:31203"), "running", "the required job executes")
  Assert.equal(pool:status("map:31201"), "queued", "weaker work waits behind required")
  Assert.equal(pool:status("map:30002"), "queued", "the backlog waits behind required")
  pool:shutdown()
end

-- Stronger priority dispatches first while weaker work waits, all without
-- sorting the queued corpus on the dispatch path. Family labels reserve
-- nothing: a waiting jumbo takes the next free worker like any other job.
function T.stronger_priority_dispatches_first_without_sort()
  local CompilerPool = requirePool()
  local host = newThreadHost(3)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "jumbo-reservation-generation"
  local function mapJob(key, mapId, priority, sizeClass)
    return {
      generationId = generation,
      epoch = 1,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = priority,
      sizeClass = sizeClass,
      dependencies = {},
      payload = { mapId = mapId },
    }
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    pool:request(mapJob("32001", 32001, 0, "heavy"))
    pool:update()
  end)
  Assert.deepEqual(host.dispatched, { "map:32001" }, "the heavy job takes the first worker")
  withLove(host.love, function()
    pool:request(mapJob("32002", 32002, 100, "jumbo"))
    pool:request(mapJob("32003", 32003, 100, "normal"))
    pool:request(mapJob("32004", 32004, 0, "normal"))
    local realSort = table.sort
    table.sort = function(list)
      assert(#list <= 16, "hot-path whole-queue sort during dispatch")
      return realSort(list)
    end
    local ok, sortFailure = pcall(function()
      pool:update()
    end)
    table.sort = realSort
    if not ok then
      error(sortFailure, 0)
    end
  end)
  Assert.deepEqual(
    host.dispatched,
    { "map:32001", "map:32004" },
    "the stronger arrival dispatches on the free worker while weaker work waits"
  )
  Assert.equal(pool:status("map:32002"), "queued", "the jumbo waits for a free worker")
  Assert.equal(pool:status("map:32003"), "queued", "same-priority work waits behind the queue head")
  local _, sweepDetails = pool:status("map:32003")
  Assert.equal(
    type(sweepDetails) == "table" and sweepDetails.waitingOn,
    "active-job",
    "the wait names physical occupancy"
  )
  pool:shutdown()
end

-- Promotion never leaves a dispatchable stale queue node and retry rejoins
-- behind older same-priority work with a fresh sequence.
function T.promotion_stale_nodes_never_dispatch_and_retry_takes_a_fresh_sequence()
  local CompilerPool = requirePool()
  local host = newThreadHost(2)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "stale-node-generation"
  local function mapJob(key, mapId, priority)
    return {
      generationId = generation,
      epoch = 1,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = priority,
      sizeClass = "normal",
      dependencies = {},
      payload = { mapId = mapId },
    }
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    pool:request(mapJob("33001", 33001, 100))
    pool:request(mapJob("33002", 33002, 100))
    pool:request(mapJob("33001", 33001, 0))
    pool:update()
  end)
  local dispatchedOrder = {}
  withLove(host.love, function()
    local dispatched = host.channels[2]:pop()
    assert(type(dispatched) == "table", "the worker received a job record")
    dispatchedOrder[#dispatchedOrder + 1] = assert(dispatched.jobKey, "dispatched work names its job")
    local dispatchId = assert(dispatched.dispatchId, "dispatched work carries its stage identity")
    host.channels[1]:push({
      workerId = 1,
      epoch = 1,
      generationId = generation,
      kind = "map",
      key = "33001",
      jobKey = "map:33001",
      dispatchId = dispatchId,
      status = "failed",
    })
    pool:update()
    Assert.equal(pool:status("map:33001"), "failed", "the worker failure settles the job")
    Assert.equal(pool:status("map:33002"), "running", "the waiter takes the freed worker")
    pool:request(mapJob("33003", 33003, 100))
    pool:retry("map:33001", 100)
    local runningMessage = host.channels[2]:pop()
    assert(type(runningMessage) == "table", "the waiter reached the worker")
    dispatchedOrder[#dispatchedOrder + 1] = assert(runningMessage.jobKey, "dispatched work names its job")
    host.channels[1]:push({
      workerId = 1,
      epoch = 1,
      generationId = generation,
      kind = "map",
      key = "33002",
      jobKey = "map:33002",
      dispatchId = assert(runningMessage.dispatchId, "dispatched work carries its stage identity"),
      status = "failed",
    })
    pool:update()
    local thirdMessage = host.channels[2]:pop()
    assert(type(thirdMessage) == "table", "the third job reached the worker")
    dispatchedOrder[#dispatchedOrder + 1] = assert(thirdMessage.jobKey, "dispatched work names its job")
    host.channels[1]:push({
      workerId = 1,
      epoch = 1,
      generationId = generation,
      kind = "map",
      key = "33003",
      jobKey = "map:33003",
      dispatchId = assert(thirdMessage.dispatchId, "dispatched work carries its stage identity"),
      status = "failed",
    })
    pool:update()
    local retriedMessage = host.channels[2]:pop()
    assert(type(retriedMessage) == "table", "the retried job reached the worker")
    dispatchedOrder[#dispatchedOrder + 1] = assert(retriedMessage.jobKey, "dispatched work names its job")
  end)
  Assert.deepEqual(
    dispatchedOrder,
    { "map:33001", "map:33002", "map:33003", "map:33001" },
    "the stale promotion node never dispatches and the retry rejoins last"
  )
  pool:shutdown()
end

-- Heavy/jumbo admission survives prepared pinning, selection retirement,
-- and late terminal replies: a prepared heavy blocks a second heavy, a
-- jumbo waits for the drain, an old physical heavy keeps blocking across a
-- new epoch, and its late reply releases exactly once.
-- Physical occupancy pins prepared results across retirement and late
-- completion: one prepared unpublished result per worker keeps its slot
-- whatever the family label, retirement never frees a running slot, and a
-- late terminal reply releases it exactly once. Family labels never
-- serialize the bounded workers.
function T.physical_occupancy_pins_prepared_results_across_retirement_and_late_completion()
  local CompilerPool = requirePool()
  local host = newThreadHost(3)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "scheduler-lifecycle-generation"
  local function mapJob(key, mapId, priority, sizeClass, epoch)
    return {
      generationId = generation,
      epoch = epoch or 1,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = priority,
      sizeClass = sizeClass,
      dependencies = {},
      payload = { mapId = mapId },
    }
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    pool:request(mapJob("61", 61, 0, "heavy"))
    pool:update()
    Assert.equal(pool:status("map:61"), "running", "the heavy job executes")
    pool:request(mapJob("62", 62, 0, "normal"))
    pool:update()
    Assert.equal(pool:status("map:62"), "running", "a normal job overlaps the heavy job")
    local normalMessage = host.channels[3]:pop()
    assert(type(normalMessage) == "table", "the second worker received the normal job")
    local normalStage = assert(normalMessage.dispatchId, "dispatched work carries its stage identity")
    host.channels[1]:push({
      workerId = 2,
      epoch = 1,
      generationId = generation,
      kind = "map",
      key = "62",
      jobKey = "map:62",
      dispatchId = normalStage,
      status = "failed",
    })
    pool:update()
    Assert.equal(pool:status("map:62"), "failed", "the normal job settles and frees its worker")
    Assert.equal(pool:status("map:61"), "running", "the heavy job still executes")
    -- No family exclusivity: the freed worker takes the next job whatever
    -- its label, and the jumbo queues only while both workers are busy.
    pool:request(mapJob("63", 63, 0, "heavy"))
    pool:request(mapJob("64", 64, 0, "jumbo"))
    pool:update()
    Assert.equal(pool:status("map:63"), "running", "the freed worker takes the next job")
    Assert.equal(pool:status("map:64"), "queued", "the jumbo waits while both workers are busy")
    local busyState, busyDetails = pool:status("map:64")
    Assert.equal(busyState, "queued", "the jumbo stays queued")
    Assert.equal(
      type(busyDetails) == "table" and busyDetails.waitingOn,
      "active-job",
      "the wait names physical occupancy, not a family rule"
    )
    local heavyMessage = host.channels[2]:pop()
    assert(type(heavyMessage) == "table", "the first worker received the heavy job")
    local heavyStage = assert(heavyMessage.dispatchId, "dispatched work carries its stage identity")
    host.channels[1]:push({
      workerId = 1,
      epoch = 1,
      generationId = generation,
      kind = "map",
      key = "61",
      jobKey = "map:61",
      dispatchId = heavyStage,
      status = "prepared",
      compileSeconds = 1,
      stageSeconds = 1,
      workSeconds = 1,
      stagedBytes = 8,
    })
    pool:update(0)
    Assert.equal(pool:status("map:61"), "prepared", "the prepared result stays pinned to its worker")
    pool:update()
    Assert.equal(
      pool:status("map:61"),
      "failed",
      "the terminal result releases admission even when publication finds no staged bytes"
    )
    Assert.equal(pool:status("map:64"), "running", "the freed worker takes the waiting jumbo")
    Assert.equal(pool:status("map:63"), "running", "the other worker still executes")
    Assert.isTrue(pool:retireSelection(1), "the selection retires while work executes")
    Assert.equal(pool:status("map:63"), "running", "retirement keeps the executing record")
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 2)
    pool:request(mapJob("65", 65, 0, "heavy", 2))
    local nextState, nextDetails = pool:status("map:65")
    Assert.equal(nextState, "queued", "the new epoch job waits")
    Assert.equal(
      type(nextDetails) == "table" and nextDetails.waitingOn,
      "active-job",
      "the retired physical occupancy still counts"
    )
    local retiredMessage = host.channels[3]:pop()
    assert(type(retiredMessage) == "table", "the retired job reached the second worker")
    local retiredStage = assert(retiredMessage.dispatchId, "retired work carries its stage identity")
    host.channels[1]:push({
      workerId = 2,
      epoch = 1,
      generationId = generation,
      kind = "map",
      key = "63",
      jobKey = "map:63",
      dispatchId = retiredStage,
      status = "failed",
    })
    pool:update()
    Assert.equal(pool:status("map:65"), "running", "the late reply releases the retired slot exactly once")
    pool:request(mapJob("66", 66, 0, "heavy", 2))
    Assert.equal(pool:status("map:66"), "queued", "further work still waits behind the running jobs")
  end)
  pool:shutdown()
end
-- Controller publication is a move, not a copy: the committed bytes are the
-- worker's own immutable buffers, the reader serves those buffers, and no host
-- file is read or written for them.
function T.controller_publication_moves_payload_without_byte_copies()
  local CompilerPool = requirePool()
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  local host = newThreadHost(2)
  host.love.data = hostLove.data
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "payload-free-publication-generation"
  local scenePath = "data/generated/maps/60/scene.lua"
  local sharedPath = "data/generated/geometry/shared"
  local function bytes(text)
    return assert(hostLove.data.newByteData(text))
  end
  local scene = bytes(string.rep("scene-payload", 64))
  local shared = bytes(string.rep("shared-payload", 64))
  local packedScene = packedEntry(generation, scenePath, scene)
  local packedShared = packedEntry(generation, sharedPath, shared)
  local writes, reads = {}, {}
  local filesystem = host.love.filesystem
  local realWrite, realRead = filesystem.write, filesystem.read
  filesystem.write = function(path, data)
    writes[#writes + 1] = path
    return realWrite(path, data)
  end
  filesystem.read = function(path)
    reads[#reads + 1] = path
    return realRead(path)
  end
  local ok, failure = pcall(function()
    withLove(host.love, function()
      pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
      pool:request({
        generationId = generation,
        epoch = 1,
        versionId = "heartgold",
        kind = "map",
        key = "60",
        jobKey = "map:60",
        priority = 0,
        sizeClass = "normal",
        dependencies = {},
        payload = { mapId = 60 },
      })
      pool:update()
    end)
    local dispatched = assert(host.channels[2]:pop(), "the worker received the job")
    writes, reads = {}, {}
    host.channels[1]:push({
      workerId = 1,
      epoch = 1,
      generationId = generation,
      kind = "map",
      key = "60",
      jobKey = "map:60",
      dispatchId = dispatched.dispatchId,
      status = "prepared",
      marker = "payload-free-marker",
      ownedRoots = { "data/generated/maps/60" },
      sharedPaths = { sharedPath },
      entries = {
        packedScene,
        packedShared,
      },
    })
    withLove(host.love, function()
      pool:update()
    end)
  end)
  filesystem.write = realWrite
  filesystem.read = realRead
  if not ok then
    error(failure, 0)
  end
  Assert.equal(pool:status("map:60"), "ready", "the sealed result commits")
  local reader = assert(pool:cacheFs(), "the selected generation owns its resident reader")
  Assert.isTrue(reader:resolveAsset(scenePath).body == packedScene.body, "the owned payload is the worker's own buffer")
  Assert.isTrue(
    reader:resolveAsset(sharedPath).body == packedShared.body,
    "the shared install is the worker's own buffer"
  )
  for _, path in ipairs(reads) do
    Assert.isFalse(
      path:find("maps/60", 1, true) ~= nil or path:find("geometry/shared", 1, true) ~= nil,
      "controller publication reads no payload bytes: " .. tostring(path)
    )
  end
  for _, path in ipairs(writes) do
    Assert.isFalse(
      path:find("maps/60", 1, true) ~= nil or path:find("geometry/shared", 1, true) ~= nil,
      "controller publication copies no payload bytes: " .. tostring(path)
    )
  end
  Assert.equal(reader:readData(scenePath):getString(), scene:getString(), "the owned payload moves intact")
  Assert.equal(reader:readData(sharedPath):getString(), shared:getString(), "the shared install lands intact")
  pool:shutdown()
end

-- The real compiler worker validates and seals a synthetic artifact (including
-- its generated raster) before packing successful entries. Native thread/Data
-- transport proves compression happens once at this boundary, never in the
-- controller, and failed/private staging is not part of the completion.
function T.native_compiler_worker_packs_only_validated_successful_entries()
  local host = assert(love.thread, "compiler publication needs real native threads")
  local input, output = assert(host.newChannel()), assert(host.newChannel())
  local thread = assert(host.newThread(CompressedCacheFixture.publicationWorkerSource()))
  thread:start(input, output, package.path)
  local function nextPacket(label)
    local deadline = love.timer.getTime() + 20
    while love.timer.getTime() < deadline do
      local packet = output:pop()
      if packet ~= nil then
        return packet
      end
      love.timer.sleep(0.002)
    end
    error("timed out waiting for " .. label .. ": " .. tostring(thread:getError()), 0)
  end
  local completed
  local ok, failure = xpcall(function()
    local generation = "native-compressed-worker-generation"
    local job = {
      kind = "map",
      key = "60",
      jobKey = "map:60",
      dispatchId = 1,
      versionId = "heartgold",
      generationId = generation,
      epoch = 1,
      dependencies = { sourceId = "base:" .. generation, artifacts = {}, entries = {} },
      payload = {},
    }
    input:push(job)
    local needed = nextPacket("source interest")
    Assert.equal(needed.status, "source-needed", "the real worker asks for its shared source")
    input:push({
      kind = "source-supplied",
      workerId = 1,
      jobKey = job.jobKey,
      versionId = job.versionId,
      generationId = generation,
      epoch = 1,
      romByteData = assert(love.data.newByteData("synthetic-source")),
    })
    local events, prepared = {}, nil
    local sceneText = string.rep("validated-before-pack\n", 64)
    local imageText = require("tests.support.RasterEncoder").encode(1, 1, string.char(255, 0, 0, 255))
    while prepared == nil do
      local packet = nextPacket("compiler completion")
      if packet.probe ~= nil then
        events[#events + 1] = packet.probe
      elseif packet.status == "prepared" or packet.status == "failed" then
        prepared = packet
      end
    end
    Assert.equal(prepared.status, "prepared", "the sealed synthetic artifact succeeds: " .. tostring(prepared.error))
    completed = prepared
    Assert.deepEqual(
      events,
      { "validated", "compress", "compress" },
      "validation seals all logical output before the worker packs each member once: " .. table.concat(events, ",")
    )
    Assert.equal(#prepared.entries, 2, "completion carries authored output and its generated raster")
    local scene, image
    for _, entry in ipairs(prepared.entries) do
      Assert.isNil(entry.data, "successful completion carries no raw logical alias")
      Assert.equal(type(entry.body), "userdata", "successful completion carries native member Data")
      Assert.equal(
        entry.unsignedCrc32,
        SnapshotArchive.crc32(entry.path:sub(-9) == "scene.lua" and sceneText or imageText),
        "logical CRC is recorded at packing"
      )
      if entry.path:sub(-9) == "scene.lua" then
        scene = entry
      else
        image = entry
      end
    end
    Assert.notNil(scene, "the authored scene is in the completion")
    Assert.notNil(image, "the generated raster is in the same sealed completion")
    Assert.equal(scene.method, 8, "compressible logical output is packed as raw DEFLATE")
    Assert.equal(scene.size, #sceneText, "transport size remains logical")
    Assert.isTrue(scene.body:getSize() < scene.size, "the compressed body is smaller")
    if image.method == 0 then
      Assert.equal(image.body:getString(), imageText, "the generated raster retains exact STORE logical bytes")
    else
      Assert.equal(image.method, 8, "a smaller generated raster uses raw DEFLATE")
      local logical = assert(love.data.decompress("data", "deflate", image.body))
      Assert.equal(logical:getString(), imageText, "the generated raster round-trips through its member body")
      logical:release()
      Assert.isTrue(image.body:getSize() < image.size, "DEFLATE is selected only when smaller")
    end
    Assert.equal(
      scene.compressedSha256,
      CompressedCacheFixture.sha256(scene.body),
      "the exact body hash crosses the thread"
    )

    input:push({
      kind = "map",
      key = "61",
      jobKey = "map:61",
      dispatchId = 2,
      versionId = job.versionId,
      generationId = generation,
      epoch = 1,
      dependencies = job.dependencies,
      payload = { fail = true },
    })
    local failed = nil
    while failed == nil do
      local packet = nextPacket("failed compiler completion")
      if packet.probe == "compress" then
        error("failed private output was compressed for publication", 0)
      end
      if packet.status == "failed" then
        failed = packet
      end
    end
    Assert.isTrue(
      tostring(failed.error):find("synthetic validation failure", 1, true) ~= nil,
      "the worker failure keeps its cause"
    )
    Assert.isNil(failed.entries, "failed private output crosses no member entries")
    Assert.deepEqual(
      events,
      { "validated", "compress", "compress" },
      "failure adds no compression or partial publication"
    )
  end, debug.traceback)
  pcall(function()
    input:push({ kind = "stop" })
  end)
  for _ = 1, 400 do
    if not thread:isRunning() then
      break
    end
    love.timer.sleep(0.005)
  end
  if thread:isRunning() then
    thread:kill("native compiler publication probe did not stop")
  end
  thread:wait()
  if completed ~= nil then
    for _, entry in ipairs(completed.entries or {}) do
      local data = entry.body or entry.data
      if type(data) == "userdata" then
        data:release()
      end
    end
  end
  if not ok then
    error(failure, 0)
  end
end

-- Successful prepared output crosses the controller as final member bodies,
-- not logical Data. Commit, snapshot, and a dependent worker dispatch all
-- borrow those same native bodies; publication itself never compresses.
function T.compressed_publication_and_dependency_views_keep_the_prepared_bodies()
  local CompilerPool = requirePool()
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  local host = newThreadHost(2)
  host.love.data = hostLove.data
  local generation = "compressed-publication-generation"
  local identity = { versionId = "heartgold", generationId = generation }
  local scenePath = "data/generated/maps/60/scene.lua"
  local imagePath = "assets/generated/maps/60/deferred.g4im"
  local scene = CompressedCacheFixture.blob(identity, scenePath, string.rep("validated-before-pack\n", 64), 8)
  local image = CompressedCacheFixture.blob(identity, imagePath, "PNGDATA", 0)
  local realCompress = hostLove.data.compress
  local compressions = 0
  hostLove.data.compress = function(...)
    compressions = compressions + 1
    return realCompress(...)
  end
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  local ok, failure = xpcall(function()
    withLove(host.love, function()
      pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
      pool:request({
        generationId = generation,
        epoch = 1,
        versionId = "heartgold",
        kind = "map",
        key = "60",
        jobKey = "map:60",
        priority = 0,
        sizeClass = "normal",
        dependencies = {},
        payload = { mapId = 60 },
      })
      pool:update()
    end)
    local dispatched = assert(host.inputs[1]:pop(), "the producer receives its job")
    host.channels[1]:push({
      workerId = 1,
      epoch = 1,
      generationId = generation,
      kind = "map",
      key = "60",
      jobKey = "map:60",
      dispatchId = dispatched.dispatchId,
      status = "prepared",
      marker = "compressed-ready",
      ownedRoots = { "data/generated/maps/60" },
      sharedPaths = { imagePath },
      entries = { scene, image },
    })
    withLove(host.love, function()
      pool:update()
    end)
    local state, details = pool:status("map:60")
    Assert.equal(state, "ready", "the validated compressed result commits: " .. tostring(details and details.error))
    local reader = assert(pool:cacheFs(), "the selected generation exposes its reader")
    local committedScene = assert(reader:resolveAsset(scenePath), "the compressed member commits")
    local committedImage = assert(reader:resolveAsset(imagePath), "the deferred image commits")
    Assert.isTrue(committedScene.body == scene.body, "publication retains the producer's compressed Data")
    Assert.isTrue(committedImage.body == image.body, "STORE publication retains the producer's Data")
    Assert.isNil(committedScene.data, "publication creates no logical raw alias")
    Assert.equal(committedScene.size, scene.size, "facts keep logical size")
    Assert.equal(committedScene.method, 8, "facts keep the selected compression method")
    Assert.equal(committedScene.unsignedCrc32, scene.unsignedCrc32, "facts keep logical CRC")
    Assert.equal(committedScene.compressedSha256, scene.compressedSha256, "facts keep exact body identity")
    Assert.equal(compressions, 0, "controller commit does not compress prepared members")
    local logical = assert(reader:readData(scenePath), "logical read returns the validated bytes")
    Assert.equal(
      logical:getString(),
      string.rep("validated-before-pack\n", 64),
      "logical read still returns the validated bytes"
    )
    logical:release()

    local cut = pool:snapshotCut(identity, { sequence = 4 })
    local cutScene
    for _, entry in ipairs(cut.entries) do
      if entry.path == scenePath then
        cutScene = entry
      end
    end
    Assert.isTrue(cutScene and cutScene.body == scene.body, "snapshot cuts borrow the committed body")
    Assert.isTrue(cutScene and cutScene.data == nil, "snapshot cuts carry no raw alias")

    withLove(host.love, function()
      pool:request({
        generationId = generation,
        epoch = 1,
        versionId = "heartgold",
        kind = "map",
        key = "61",
        jobKey = "map:61",
        priority = 0,
        sizeClass = "normal",
        dependencies = { { kind = "map", key = "60" } },
        payload = { mapId = 61 },
      })
      pool:update()
    end)
    local dependent = assert(host.inputs[2] and host.inputs[2]:pop(), "the dependent producer receives its job")
    Assert.equal(#dependent.dependencies.entries, 2, "the dependency view carries both committed members")
    for _, entry in ipairs(dependent.dependencies.entries) do
      Assert.isNil(entry.data, "dependency transport has no logical raw alias")
      if entry.path == scenePath then
        Assert.isTrue(entry.body == scene.body, "dependent work borrows the compressed scene body")
      else
        Assert.isTrue(entry.body == image.body, "dependent work borrows the STORE image body")
      end
    end
    Assert.equal(compressions, 0, "dependency dispatch does not recompress or materialize the corpus")
  end, debug.traceback)
  hostLove.data.compress = realCompress
  pcall(pool.shutdown, pool)
  scene.body:release()
  image.body:release()
  if not ok then
    error(failure, 0)
  end
end

local function selectedInteractivePool(host, generation)
  local CompilerPool = requirePool()
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "interactive", developmentRepositoryRoot = "/checkout" })
  end))
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
  end)
  return pool
end

local function activityMapJob(generation, key, mapId, priority)
  return {
    generationId = generation,
    epoch = 1,
    versionId = "heartgold",
    kind = "map",
    key = key,
    jobKey = "map:" .. key,
    priority = priority,
    sizeClass = "normal",
    dependencies = {},
    payload = { mapId = mapId },
  }
end

local function observeActivity(host, pool)
  return withLove(host.love, function()
    return pool:activityState()
  end)
end

-- A fresh selected pool holds no local work and waits on no worker, so
-- it reads idle without scanning queued interest.
function T.fresh_selected_pool_reports_idle_with_no_work_outstanding()
  local host = newThreadHost(4)
  local pool = selectedInteractivePool(host, "activity-idle-generation")
  Assert.equal(observeActivity(host, pool), "idle", "a fresh selected pool holds no runnable or waiting work")
  pool:shutdown()
end

-- Queued work that can dispatch immediately reads runnable.
function T.queued_dispatchable_work_reports_runnable()
  local generation = "activity-dispatchable-generation"
  local host = newThreadHost(4)
  local pool = selectedInteractivePool(host, generation)
  withLove(host.love, function()
    pool:request(activityMapJob(generation, "60", 60, 0))
  end)
  Assert.equal(observeActivity(host, pool), "runnable", "dispatchable queued work can advance now")
  pool:shutdown()
end

-- A worker reply already waiting on the result channel reads runnable,
-- and classification consumes nothing.
function T.queued_worker_reply_reports_runnable_without_consuming_it()
  local generation = "activity-reply-generation"
  local host = newThreadHost(4)
  local pool = selectedInteractivePool(host, generation)
  withLove(host.love, function()
    pool:request(activityMapJob(generation, "60", 60, 0))
    pool:update()
  end)
  local dispatched = assert(host.channels[2]:pop(), "the worker received its job record")
  local dispatchId = assert(dispatched.dispatchId, "dispatched work carries its stage identity")
  host.channels[1]:push({
    workerId = 1,
    epoch = 1,
    generationId = generation,
    kind = "map",
    key = "60",
    jobKey = "map:60",
    dispatchId = dispatchId,
    status = "failed",
  })
  Assert.equal(host.channels[1]:getCount(), 1, "the reply waits on the result channel")
  Assert.equal(observeActivity(host, pool), "runnable", "a queued worker reply can advance now")
  Assert.equal(host.channels[1]:getCount(), 1, "classification consumes no worker reply")
  pool:shutdown()
end

-- A prepared but unpublished completion reads runnable: publication can
-- advance without any new worker reply.
function T.prepared_completion_reports_runnable_before_publication()
  local generation = "activity-prepared-generation"
  local host = newThreadHost(4)
  local pool = selectedInteractivePool(host, generation)
  withLove(host.love, function()
    pool:request(activityMapJob(generation, "60", 60, 0))
    pool:update()
  end)
  local dispatched = assert(host.channels[2]:pop(), "the worker received its job record")
  local dispatchId = assert(dispatched.dispatchId, "dispatched work carries its stage identity")
  host.channels[1]:push({
    workerId = 1,
    epoch = 1,
    generationId = generation,
    kind = "map",
    key = "60",
    jobKey = "map:60",
    dispatchId = dispatchId,
    status = "prepared",
  })
  withLove(host.love, function()
    pool:update(0)
  end)
  Assert.equal(pool:status("map:60"), "prepared", "the completion waits for publication")
  Assert.equal(observeActivity(host, pool), "runnable", "an unpublished prepared result can advance now")
  pool:shutdown()
end

-- A busy worker with queued work behind it reads waiting: nothing local
-- can advance, but progress depends on the outstanding worker reply.
function T.occupied_worker_with_blocked_queue_reports_waiting()
  local generation = "activity-blocked-generation"
  local host = newThreadHost(4)
  local pool = selectedInteractivePool(host, generation)
  withLove(host.love, function()
    pool:request(activityMapJob(generation, "60", 60, 100))
    pool:update()
    pool:request(activityMapJob(generation, "61", 61, 100))
  end)
  Assert.equal(pool:status("map:60"), "running", "the first background job holds the single slot")
  Assert.equal(pool:status("map:61"), "queued", "the second background job waits on the held slot")
  Assert.equal(observeActivity(host, pool), "waiting", "blocked background work waits on its worker")
  pool:shutdown()
end

-- A source-close barrier without its acknowledgement reads waiting:
-- the controller must keep polling, never block indefinitely.
function T.close_barrier_without_acknowledgement_reports_waiting()
  local host = newThreadHost(4)
  local pool = selectedInteractivePool(host, "activity-close-generation")
  withLove(host.love, function()
    pool:request(activityMapJob("activity-close-generation", "60", 60, 0))
    pool:update()
    pool:quiesce()
  end)
  Assert.isFalse(pool:isQuiescent(), "the close acknowledgement is still outstanding")
  Assert.equal(observeActivity(host, pool), "waiting", "an unacknowledged close waits on its worker")
  pool:shutdown()
end

-- A fatal pool condition never reads idle: the next drive must pump
-- and surface it through the failure path.
function T.fatal_pool_condition_never_reports_idle()
  local generation = "activity-fatal-generation"
  local host = newThreadHost(4)
  host.control.stopOnDispatch = true
  local pool = selectedInteractivePool(host, generation)
  withLove(host.love, function()
    pool:request(activityMapJob(generation, "60", 60, 0))
    pool:update()
  end)
  local ok, _ = pcall(function()
    withLove(host.love, function()
      pool:update()
    end)
  end)
  Assert.isFalse(ok, "the stopped worker surfaces its fatal condition")
  Assert.equal(observeActivity(host, pool), "runnable", "a fatal pool condition never reads idle")
  pool:shutdown()
end

-- Required demand beside running background work stays dispatchable: the
-- pool reads runnable while a free worker can take it.
function T.required_work_beside_running_background_reports_runnable()
  local generation = "activity-required-beside-background"
  local host = newThreadHost(6)
  local pool = selectedInteractivePool(host, generation)
  withLove(host.love, function()
    pool:request(activityMapJob(generation, "70", 70, 100))
    pool:update()
  end)
  Assert.equal(pool:status("map:70"), "running", "the background job occupies its worker")
  withLove(host.love, function()
    pool:request(activityMapJob(generation, "71", 71, 0))
  end)
  Assert.equal(observeActivity(host, pool), "runnable", "required demand beside background work can advance now")
  pool:shutdown()
end

-- Synthetic direct-source selection for the source-lifetime scenarios: a
-- valid cartridge under a temporary catalog identity, persisted to a
-- temporary file so the pool can acquire it exactly like a user-owned ROM.
-- The catalog entry and the temporary file are removed even when the body
-- fails; every acquisition runs through the isolated test cache.
local function withDirectSourceSelection(versionId, gameCode, fn)
  local RomSource = require("romdump.src.source.RomSource")
  local NdsBuilder = require("tests.support.NdsBuilder")
  local DumpFixture = require("tests.support.DumpFixture")
  local GameVersion = require("romdump.src.source.GameVersion")
  local NdsRom = require("romdump.src.source.NdsRom")
  local spec = DumpFixture.spec()
  spec.gameCode = gameCode
  local data = NdsBuilder.build(spec)
  local sha1 = RomSource.fromString(data):sha1()
  local unique = tostring(os.time()) .. "-" .. tostring({}):match("0x(%x+)")
  local romPath = (os.getenv("TMPDIR") or "/tmp") .. "/portemon-source-" .. versionId .. "-" .. unique .. ".nds"
  local file = assert(io.open(romPath, "wb"), "the isolated source fixture must be writable")
  file:write(data)
  file:close()
  local saved = GameVersion.VERSIONS[versionId]
  GameVersion.VERSIONS[versionId] = {
    id = versionId,
    label = "Synthetic",
    displayName = "Synthetic Cartridge",
    sha1 = sha1,
    gameCode = gameCode,
    expectedSize = #data,
  }
  local rom, romErr = NdsRom.open(RomSource.fromString(data))
  if rom == nil then
    GameVersion.VERSIONS[versionId] = saved
    os.remove(romPath)
    error("synthetic cartridge failed to open: " .. tostring(romErr), 0)
  end
  -- The pool resolves its version cache through the love backend, so point
  -- that seam at an isolated in-memory backend for the selection: binding
  -- registration and staged publication (both rename-based) then run
  -- hermetically, exactly as they would against the real save root.
  local ScopedFs = require("libs.storage.src.ScopedFs")
  local realLoveBackend = ScopedFs.loveBackend
  local backend = FakeCache.new()
  ScopedFs.loveBackend = function()
    return backend
  end
  local bodyOk, bodyErr = pcall(fn, { data = data, sha1 = sha1, romPath = romPath, rom = rom, backend = backend })
  ScopedFs.loveBackend = realLoveBackend
  GameVersion.VERSIONS[versionId] = saved
  os.remove(romPath)
  if not bodyOk then
    error(bodyErr, 0)
  end
end

local function sourceMapJob(versionId, generation, epoch, key, mapId, priority)
  return {
    generationId = generation,
    epoch = epoch,
    versionId = versionId,
    kind = "map",
    key = key,
    jobKey = "map:" .. key,
    priority = priority,
    sizeClass = "normal",
    dependencies = {},
    payload = { mapId = mapId },
  }
end

local function dispatchedJob(host, workerId)
  local channel = assert(host.inputs[workerId], "missing input channel for worker " .. tostring(workerId))
  local message = channel:pop()
  assert(type(message) == "table" and message.jobKey ~= nil, "worker " .. workerId .. " received no job")
  return message
end

local function drainMessages(host, workerId)
  local channel = assert(host.inputs[workerId], "missing input channel for worker " .. tostring(workerId))
  local messages = {}
  while true do
    local message = channel:pop()
    if message == nil then
      return messages
    end
    messages[#messages + 1] = message
  end
end

local function reportSourceNeeded(host, workerId, dispatched, epoch, generation)
  host.channels[1]:push({
    status = "source-needed",
    workerId = workerId,
    epoch = epoch,
    generationId = generation,
    kind = dispatched.kind,
    key = dispatched.key,
    jobKey = dispatched.jobKey,
    dispatchId = dispatched.dispatchId,
  })
end

local function findSupply(messages)
  for _, message in ipairs(messages) do
    if type(message) == "table" and message.kind == "source-supplied" then
      return message
    end
  end
  return nil
end

local function closeMessage(messages)
  for _, message in ipairs(messages) do
    if type(message) == "table" and message.kind == "close-context" then
      return message
    end
  end
  return nil
end

-- The shared handle must travel by reference: the reply carries a real
-- buffer userdata, never a whole-buffer string copy of the ROM bytes.
local function assertSharedSupply(supply, data, owner)
  Assert.notNil(supply, "the pool answers " .. owner .. " with a source supply")
  local answered = assert(supply, "the pool answers " .. owner .. " with a source supply")
  Assert.equal(type(answered.romByteData), "userdata", "the supply carries the shared buffer by reference")
  for key, value in pairs(answered) do
    Assert.isFalse(
      type(value) == "string" and #value == #data and value == data,
      "the supply never copies the whole buffer into a string field: " .. tostring(key)
    )
  end
  return answered
end

-- The sealed output one compiled map carries back to the controller: a
-- private entry list plus the completion fact, exactly as the worker reports
-- it. The bytes never touch a host file.
local function sealedMapOutput(cacheFs, generation, epoch, key)
  local prepared = requirePreparedArtifact()
  local artifact = prepared.new({
    cacheFs = cacheFs,
    generationId = generation,
    epoch = epoch,
    kind = "map",
    key = key,
    jobKey = "map:" .. key,
  })
  artifact:write("data/generated/maps/" .. key .. "/complete", "ready")
  artifact:addOwnedRoot("data/generated/maps/" .. key)
  artifact:finishSuccess({ mapId = tonumber(key), marker = "sweep-marker" })
  local sealed = artifact:sealed()
  local entry = assert(sealed.entries[1], "a sealed map carries its output")
  local packed = packedEntry(generation, entry.path, entry.data)
  return {
    path = packed.path,
    body = packed.body,
    size = packed.size,
    method = packed.method,
    unsignedCrc32 = packed.unsignedCrc32,
    compressedSha256 = packed.compressedSha256,
    marker = sealed.marker,
    ownedRoots = sealed.ownedRoots,
    sharedPaths = sealed.sharedPaths,
  }
end

local function pushPrepared(host, workerId, epoch, generation, key, dispatchId, cacheFs)
  local output = sealedMapOutput(cacheFs, generation, epoch, key)
  host.channels[1]:push({
    workerId = workerId,
    epoch = epoch,
    generationId = generation,
    kind = "map",
    key = key,
    jobKey = "map:" .. key,
    dispatchId = dispatchId,
    status = "prepared",
    marker = output.marker,
    ownedRoots = output.ownedRoots,
    sharedPaths = output.sharedPaths,
    entries = { packedEntry(generation, output.path, assert(output.body)) },
  })
end

-- A hydrated selection owns no VM until work misses. Settled work retires the
-- physical thread, retry and later demand allocate fresh identities, and a
-- delayed reply from a retired identity cannot publish into the live view.
function T.settled_workers_retire_and_respawn_without_reusing_identity()
  local CompilerPool = requirePool()
  local host = newThreadHost(4)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "worker-respawn-generation"
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    pool:seedCommittedGeneration({}, {})
  end)
  Assert.equal(pool:workerSlotCount(), 0, "a complete warm selection starts no compiler VM")
  Assert.equal(#host.threads, 0, "the host creates no thread before a genuine miss")

  withLove(host.love, function()
    pool:request(sourceMapJob("heartgold", generation, 1, "60", 60, 0))
    pool:update()
  end)
  local first = dispatchedJob(host, 1)
  Assert.equal(pool:workerSlotCount(), 1, "the first miss starts one physical worker")
  pushPrepared(host, 1, 1, generation, "60", first.dispatchId, pool:cacheFs())
  withLove(host.love, function()
    pool:update()
  end)
  Assert.equal(pool:status("map:60"), "ready", "the busy result publishes before its worker retires")
  Assert.equal(pool:cacheFs():readData("data/generated/maps/60/complete"):getString(), "ready")
  Assert.equal(host.threads[1].stopRequests, 1, "settled idle work requests a clean stop")
  Assert.equal(host.threads[1].waits, 0, "a stopping worker stays owned until its exit is observed")
  Assert.equal(observeActivity(host, pool), "waiting", "a pending clean stop is not idle")
  withLove(host.love, function()
    pool:update()
  end)
  Assert.equal(pool:workerSlotCount(), 0, "the joined worker record leaves the live pool")
  Assert.equal(host.threads[1].waits, 1, "retirement joins the worker exactly once")

  withLove(host.love, function()
    pool:request(sourceMapJob("heartgold", generation, 1, "61", 61, 0))
    pool:update()
  end)
  local second = dispatchedJob(host, 2)
  host.channels[1]:push({
    workerId = 2,
    epoch = 1,
    generationId = generation,
    kind = "map",
    key = "61",
    jobKey = "map:61",
    dispatchId = second.dispatchId,
    status = "failed",
    error = "first attempt failed",
  })
  withLove(host.love, function()
    pool:update()
    pool:update()
    Assert.isTrue(pool:retry("map:61", 0), "the failed job retries after its worker retired")
    pool:update()
  end)
  local retried = dispatchedJob(host, 3)
  pushPrepared(host, 3, 1, generation, "61", retried.dispatchId, pool:cacheFs())
  withLove(host.love, function()
    pool:update()
    pool:update()
  end)
  local retryState, retryDetails = pool:status("map:61")
  Assert.equal(retryState, "ready", "the retried result publishes")
  Assert.equal(retryDetails.workerId, 3, "retry receives a fresh monotonically allocated worker identity")
  Assert.equal(pool:workerSlotCount(), 0, "the successful retry also settles to zero workers")

  host.channels[1]:push({
    workerId = 1,
    epoch = 1,
    generationId = generation,
    kind = "map",
    key = "60",
    jobKey = "map:60",
    dispatchId = first.dispatchId,
    status = "failed",
    error = "late reply from a retired worker",
  })
  withLove(host.love, function()
    pool:update()
  end)
  Assert.equal(pool:status("map:60"), "ready", "a retired worker's late reply cannot replace published facts")
  Assert.isNil(pool.fatalError, "a previously issued retired identity is ignored rather than treated as unknown")

  withLove(host.love, function()
    pool:request(sourceMapJob("heartgold", generation, 1, "62", 62, 0))
    pool:update()
  end)
  local fourth = dispatchedJob(host, 4)
  host.channels[1]:push({
    workerId = 4,
    epoch = 1,
    generationId = generation,
    kind = "map",
    key = "62",
    jobKey = "map:62",
    dispatchId = fourth.dispatchId,
    status = "failed",
  })
  withLove(host.love, function()
    pool:update()
    pool:update()
    pool:request(sourceMapJob("heartgold", generation, 1, "63", 63, 0))
    pool:update()
  end)
  Assert.equal(#host.threads, 5, "later demand keeps allocating identities instead of reusing retired slots")
  host.threads[5].errorText = "unexpected worker crash"
  local crashed, crash = pcall(function()
    withLove(host.love, function()
      pool:update()
    end)
  end)
  Assert.isFalse(crashed, "an unexpected live worker crash remains observable")
  Assert.isTrue(tostring(crash):find("unexpected worker crash", 1, true) ~= nil, "the crash keeps its cause")
  local state, details = pool:status("map:63")
  Assert.equal(state, "failed", "the crashed job settles as failed")
  Assert.isTrue(tostring(details.error):find("unexpected worker crash", 1, true) ~= nil)
  Assert.isTrue(pool:shutdown(), "shutdown still terminates every owned worker after a crash")
  Assert.equal(pool:workerSlotCount(), 0, "shutdown retains no worker records")
  for _, thread in ipairs(host.threads) do
    Assert.equal(thread.waits, 1, "each physical worker is joined exactly once")
  end
end

-- Quiescence closes the active context through its existing barrier, then
-- retires and joins the now-idle VM instead of retaining an empty Lua state.
function T.quiescence_reaps_the_worker_after_its_close_barrier()
  local CompilerPool = requirePool()
  local host = newThreadHost(2)
  local pool = selectedInteractivePool(host, "quiescence-retirement-generation")
  withLove(host.love, function()
    pool:request(activityMapJob("quiescence-retirement-generation", "60", 60, 0))
    pool:update()
    pool:quiesce()
  end)
  local dispatched = dispatchedJob(host, 1)
  Assert.equal(host.threads[1].stopRequests, 0, "quiescence never kills the busy worker")
  host.channels[1]:push({
    workerId = 1,
    epoch = 1,
    generationId = "quiescence-retirement-generation",
    kind = "map",
    key = "60",
    jobKey = "map:60",
    dispatchId = dispatched.dispatchId,
    status = "failed",
  })
  withLove(host.love, function()
    pool:update()
  end)
  local close = closeMessage(drainMessages(host, 1))
  Assert.notNil(close, "the busy worker closes its context before retirement")
  Assert.equal(host.threads[1].stopRequests, 0, "an outstanding close barrier prevents a concurrent stop")
  host.channels[1]:push({ status = "context-closed", workerId = 1, closeToken = close.closeToken })
  withLove(host.love, function()
    pool:update()
  end)
  Assert.equal(host.threads[1].stopRequests, 1, "the acknowledged idle worker receives a clean stop")
  Assert.equal(observeActivity(host, pool), "waiting", "quiescence waits for the stop to join")
  withLove(host.love, function()
    pool:update()
  end)
  Assert.isTrue(pool:isQuiescent(), "the joined exit completes quiescence")
  Assert.equal(pool:workerSlotCount(), 0, "quiescence retains no empty compiler VM")
  Assert.equal(host.threads[1].waits, 1, "quiescence joins the worker exactly once")
  pool:shutdown()
end

-- Loader reentry during clean retirement waits for the old exits and creates
-- replacement capacity; no new job is dispatched into a stopping VM.
function T.loader_reentry_waits_for_stopping_workers_before_respawning()
  local CompilerPool = requirePool()
  local host = newThreadHost(4)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "interactive", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "loader-reentry-generation"
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    pool:setLoading(true)
    for index = 1, 3 do
      pool:request(activityMapJob(generation, tostring(60000 + index), 60000 + index, 100))
    end
    pool:update()
    Assert.equal(pool:workerSlotCount(), 3, "loader demand starts three workers")
    for workerId = 1, 3 do
      local message = dispatchedJob(host, workerId)
      host.channels[1]:push({
        workerId = workerId,
        epoch = 1,
        generationId = generation,
        kind = message.kind,
        key = message.key,
        jobKey = message.jobKey,
        dispatchId = message.dispatchId,
        status = "failed",
      })
    end
    pool:setLoading(false)
    pool:update()
    Assert.equal(pool:workerSlotCount(), 3, "stopping workers remain owned until joined")
    for workerId = 1, 3 do
      Assert.equal(host.threads[workerId].stopRequests, 1, "each settled loader worker is asked to stop")
    end
    pool:setLoading(true)
    pool:request(activityMapJob(generation, "60010", 60010, 100))
    pool:update()
  end)
  Assert.equal(#host.threads, 4, "reentry creates a fresh worker after the retirees")
  Assert.equal(pool:workerSlotCount(), 1, "only the replacement remains owned")
  local replacement = dispatchedJob(host, 4)
  Assert.equal(replacement.jobKey, "map:60010", "the new demand reaches only the replacement worker")
  for workerId = 1, 3 do
    Assert.equal(host.threads[workerId].waits, 1, "each retiree joins before replacement dispatch")
  end
  Assert.equal(host.threads[4].stopRequests, 0, "the replacement is not asked to stop while loader work runs")
  host.channels[1]:push({
    workerId = 4,
    epoch = 1,
    generationId = generation,
    kind = replacement.kind,
    key = replacement.key,
    jobKey = replacement.jobKey,
    dispatchId = replacement.dispatchId,
    status = "failed",
  })
  withLove(host.love, function()
    pool:setLoading(false)
    pool:update()
    pool:update()
  end)
  Assert.equal(pool:workerSlotCount(), 0, "the replacement also retires after loader reentry settles")
  Assert.equal(host.threads[4].waits, 1, "the replacement joins exactly once")
  pool:shutdown()
end

-- Two concurrent misses open the registered ROM exactly once and lend both
-- workers the identical buffer: no per-worker file open, no second 128 MiB
-- allocation, no whole-buffer string copy through the channels.
function T.concurrent_source_misses_share_one_buffer_by_reference()
  local CompilerPool = requirePool()
  local RomSource = require("romdump.src.source.RomSource")
  local RomBinding = require("romdump.src.source.RomBinding")
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  withDirectSourceSelection("synthshared", "IXS2", function(selection)
    local host = newThreadHost(4)
    host.love.data = hostLove.data
    local realFromPath = RomSource.fromPath
    local fromPathCalls = 0
    RomSource.fromPath = function(path)
      fromPathCalls = fromPathCalls + 1
      return realFromPath(path)
    end
    local bodyOk, bodyErr = pcall(function()
      local outcome = withLove(host.love, function()
        local pool = CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
        local cache = CacheFs.forVersion("synthshared")
        local recorded, recordErr = RomBinding.record(cache, selection.rom, {
          kind = "nds",
          path = selection.romPath,
          displayName = "synthetic.nds",
          zipEntry = false,
        })
        Assert.notNil(recorded, "the binding registers the synthetic ROM: " .. tostring(recordErr))
        pool:selectGeneration({ versionId = "synthshared", generationId = "shared-generation" }, 1)
        pool:request(sourceMapJob("synthshared", "shared-generation", 1, "60", 60, 0))
        pool:request(sourceMapJob("synthshared", "shared-generation", 1, "61", 61, 0))
        pool:update()
        Assert.equal(pool:status("map:60"), "running", "the first miss dispatches")
        Assert.equal(pool:status("map:61"), "running", "the concurrent miss dispatches")
        local first = dispatchedJob(host, 1)
        local second = dispatchedJob(host, 2)
        reportSourceNeeded(host, 1, first, 1, "shared-generation")
        reportSourceNeeded(host, 2, second, 1, "shared-generation")
        local driveOk, driveErr = pcall(function()
          pool:update()
        end)
        local replies1 = drainMessages(host, 1)
        local replies2 = drainMessages(host, 2)
        pcall(function()
          pool:shutdown()
        end)
        return { driveOk = driveOk, driveErr = driveErr, replies1 = replies1, replies2 = replies2 }
      end)
      Assert.isTrue(
        outcome.driveOk,
        "the pool acquires one shared buffer for concurrent misses: " .. tostring(outcome.driveErr)
      )
      Assert.equal(fromPathCalls, 1, "two concurrent misses cause exactly one external acquisition")
      local firstSupply = assertSharedSupply(findSupply(outcome.replies1), selection.data, "the first worker")
      local secondSupply = assertSharedSupply(findSupply(outcome.replies2), selection.data, "the second worker")
      Assert.isTrue(
        firstSupply.romByteData == secondSupply.romByteData,
        "both workers borrow the identical buffer object"
      )
    end)
    RomSource.fromPath = realFromPath
    if not bodyOk then
      error(bodyErr, 0)
    end
  end)
end

-- The complete sweep keeps its scheduling from a direct source: the
-- required job overtakes background admission, every planned member
-- settles in memory, and settling ready work evicts nothing. The required
-- miss compiles through the one shared buffer; a background member settles
-- from its own in-memory result without source traffic.
function T.background_sweep_compiles_from_shared_source_without_evicting_ready_work()
  local CompilerPool = requirePool()
  local RomSource = require("romdump.src.source.RomSource")
  local RomBinding = require("romdump.src.source.RomBinding")
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  withDirectSourceSelection("synthsweep", "IXS3", function(selection)
    local host = newThreadHost(4)
    host.love.data = hostLove.data
    local realFromPath = RomSource.fromPath
    local fromPathCalls = 0
    RomSource.fromPath = function(path)
      fromPathCalls = fromPathCalls + 1
      return realFromPath(path)
    end
    local bodyOk, bodyErr = pcall(function()
      local outcome = withLove(host.love, function()
        local pool = CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
        local cache = CacheFs.forVersion("synthsweep")
        local recorded, recordErr = RomBinding.record(cache, selection.rom, {
          kind = "nds",
          path = selection.romPath,
          displayName = "synthetic.nds",
          zipEntry = false,
        })
        Assert.notNil(recorded, "the binding registers the synthetic ROM: " .. tostring(recordErr))
        pool:selectGeneration({ versionId = "synthsweep", generationId = "sweep-generation" }, 1)
        pool:request(sourceMapJob("synthsweep", "sweep-generation", 1, "60", 60, 0))
        pool:request(sourceMapJob("synthsweep", "sweep-generation", 1, "61", 61, 100))
        pool:request(sourceMapJob("synthsweep", "sweep-generation", 1, "62", 62, 100))
        pool:update()
        local required = dispatchedJob(host, 1)
        Assert.equal(required.jobKey, "map:60", "the required job overtakes background admission")
        local background = dispatchedJob(host, 2)
        Assert.equal(background.jobKey, "map:61", "background work still admits beside the required job")
        pushPrepared(host, 2, 1, "sweep-generation", "61", background.dispatchId, pool:cacheFs())
        pool:update()
        Assert.equal(pool:status("map:61"), "ready", "the background member settles without source traffic")
        Assert.equal(fromPathCalls, 0, "a settled background member acquires no source")
        reportSourceNeeded(host, 1, required, 1, "sweep-generation")
        local driveOk, driveErr = pcall(function()
          pool:update()
        end)
        if not driveOk then
          pcall(function()
            pool:shutdown()
          end)
          return { driveOk = driveOk, driveErr = driveErr }
        end
        local supply = findSupply(drainMessages(host, 1))
        assertSharedSupply(supply, selection.data, "the required miss")
        pushPrepared(host, 1, 1, "sweep-generation", "60", required.dispatchId, pool:cacheFs())
        pool:update()
        Assert.equal(pool:status("map:60"), "ready", "the required miss compiles and publishes")
        local last = dispatchedJob(host, 2)
        Assert.equal(last.jobKey, "map:62", "the sweep continues through every planned member")
        pushPrepared(host, 2, 1, "sweep-generation", "62", last.dispatchId, pool:cacheFs())
        pool:update()
        local diagnostics = pool:diagnostics()
        pcall(function()
          pool:shutdown()
        end)
        return {
          driveOk = true,
          status60 = pool:status("map:60"),
          status61 = pool:status("map:61"),
          status62 = pool:status("map:62"),
          ready = diagnostics.counts.ready,
          cancelled = diagnostics.counts.cancelled,
        }
      end)
      Assert.isTrue(
        outcome.driveOk,
        "the sweep hands its required miss to the shared source: " .. tostring(outcome.driveErr)
      )
      Assert.equal(fromPathCalls, 1, "the sweep acquires its source exactly once")
      Assert.equal(outcome.status60, "ready", "the required member settles")
      Assert.equal(outcome.status61, "ready", "the first background member settles")
      Assert.equal(outcome.status62, "ready", "the trailing background member settles")
      Assert.equal(outcome.ready, 3, "every planned member is ready")
      Assert.equal(outcome.cancelled, 0, "settling ready work cancels nothing")
    end)
    RomSource.fromPath = realFromPath
    if not bodyOk then
      error(bodyErr, 0)
    end
  end)
end

-- The pool-owned buffer outlives any single job but never a borrower: the
-- pool closes borrowers only after the sweep settles, keeps the buffer
-- while one close is still outstanding, drops it after the last
-- acknowledgement, reacquires exactly once on the next miss, and never
-- lets a stale epoch touch the new selection.
function T.source_release_waits_for_every_borrower_close_then_reacquires_on_demand()
  local CompilerPool = requirePool()
  local RomSource = require("romdump.src.source.RomSource")
  local RomBinding = require("romdump.src.source.RomBinding")
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  withDirectSourceSelection("synthrelease", "IXS4", function(selection)
    local host = newThreadHost(4)
    host.love.data = hostLove.data
    local realFromPath = RomSource.fromPath
    local fromPathCalls = 0
    RomSource.fromPath = function(path)
      fromPathCalls = fromPathCalls + 1
      return realFromPath(path)
    end
    local bodyOk, bodyErr = pcall(function()
      local outcome = withLove(host.love, function()
        local pool = CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
        local cache = CacheFs.forVersion("synthrelease")
        local recorded, recordErr = RomBinding.record(cache, selection.rom, {
          kind = "nds",
          path = selection.romPath,
          displayName = "synthetic.nds",
          zipEntry = false,
        })
        Assert.notNil(recorded, "the binding registers the synthetic ROM: " .. tostring(recordErr))
        pool:selectGeneration({ versionId = "synthrelease", generationId = "release-generation" }, 1)
        pool:request(sourceMapJob("synthrelease", "release-generation", 1, "60", 60, 0))
        pool:request(sourceMapJob("synthrelease", "release-generation", 1, "61", 61, 0))
        pool:update()
        local first = dispatchedJob(host, 1)
        local second = dispatchedJob(host, 2)
        reportSourceNeeded(host, 1, first, 1, "release-generation")
        reportSourceNeeded(host, 2, second, 1, "release-generation")
        local driveOk, driveErr = pcall(function()
          pool:update()
        end)
        if not driveOk then
          pcall(function()
            pool:shutdown()
          end)
          return { driveOk = driveOk, driveErr = driveErr }
        end
        local firstSupply = assertSharedSupply(findSupply(drainMessages(host, 1)), selection.data, "the first borrower")
        local secondSupply =
          assertSharedSupply(findSupply(drainMessages(host, 2)), selection.data, "the second borrower")
        Assert.isTrue(firstSupply.romByteData == secondSupply.romByteData, "both borrowers share one backing")
        local sharedBuffer = firstSupply.romByteData
        -- Both jobs settle with the sweep exhausted and no further
        -- interest: the pool must now ask every borrower to close.
        pushPrepared(host, 1, 1, "release-generation", "60", first.dispatchId, pool:cacheFs())
        pushPrepared(host, 2, 1, "release-generation", "61", second.dispatchId, pool:cacheFs())
        pool:update(math.huge)
        Assert.equal(pool:status("map:60"), "ready", "the first job settles")
        Assert.equal(pool:status("map:61"), "ready", "the second job settles")
        local firstClose = closeMessage(drainMessages(host, 1))
        local secondClose = closeMessage(drainMessages(host, 2))
        Assert.notNil(firstClose, "the settled sweep closes the first borrower")
        Assert.notNil(secondClose, "the settled sweep closes the second borrower")
        -- One acknowledgement is not enough: a later miss must still find
        -- the retained buffer instead of acquiring again.
        host.channels[1]:push({ status = "context-closed", workerId = 1, closeToken = firstClose.closeToken })
        pool:update()
        pool:request(sourceMapJob("synthrelease", "release-generation", 1, "62", 62, 0))
        pool:update()
        local third = dispatchedJob(host, 3)
        reportSourceNeeded(host, 3, third, 1, "release-generation")
        local retainOk, retainErr = pcall(function()
          pool:update()
        end)
        local retainedSupply = findSupply(drainMessages(host, 3))
        -- The last acknowledgement releases the buffer: the next miss
        -- acquires exactly once more.
        host.channels[1]:push({ status = "context-closed", workerId = 2, closeToken = secondClose.closeToken })
        pool:update()
        pool:request(sourceMapJob("synthrelease", "release-generation", 1, "63", 63, 0))
        pool:update()
        local fourth = dispatchedJob(host, 2)
        reportSourceNeeded(host, 2, fourth, 1, "release-generation")
        local reacquireOk, reacquireErr = pcall(function()
          pool:update()
        end)
        local reacquiredSupply = findSupply(drainMessages(host, 2))
        -- A stale first-epoch request against the reselected generation
        -- acquires nothing and disturbs nothing.
        pool:selectGeneration({ versionId = "synthrelease", generationId = "release-generation" }, 2)
        pool:request(sourceMapJob("synthrelease", "release-generation", 2, "64", 64, 0))
        host.channels[1]:push({
          status = "source-needed",
          workerId = 1,
          epoch = 1,
          generationId = "release-generation",
          kind = "map",
          key = "60",
          jobKey = "map:60",
          dispatchId = first.dispatchId,
        })
        local staleOk, staleErr = pcall(function()
          pool:update()
        end)
        local staleReplies = drainMessages(host, 1)
        local newStatus = pool:status("map:64")
        pcall(function()
          pool:shutdown()
        end)
        return {
          driveOk = true,
          sharedBuffer = sharedBuffer,
          retainOk = retainOk,
          retainErr = retainErr,
          retainedSupply = retainedSupply,
          reacquireOk = reacquireOk,
          reacquireErr = reacquireErr,
          reacquiredSupply = reacquiredSupply,
          staleOk = staleOk,
          staleErr = staleErr,
          staleReplies = staleReplies,
          newStatus = newStatus,
        }
      end)
      Assert.isTrue(outcome.driveOk, "the pool lends one buffer to both borrowers: " .. tostring(outcome.driveErr))
      Assert.isTrue(
        outcome.retainOk,
        "one outstanding close keeps the buffer without a new acquisition: " .. tostring(outcome.retainErr)
      )
      local retained = assertSharedSupply(outcome.retainedSupply, selection.data, "the retained buffer")
      Assert.isTrue(
        retained.romByteData == outcome.sharedBuffer,
        "the later miss reuses the retained buffer instead of acquiring again"
      )
      Assert.isTrue(outcome.reacquireOk, "the miss after the last close reacquires: " .. tostring(outcome.reacquireErr))
      assertSharedSupply(outcome.reacquiredSupply, selection.data, "the post-release miss")
      Assert.equal(fromPathCalls, 2, "exactly one acquisition before release and one after")
      Assert.isTrue(outcome.staleOk, "a stale epoch request never breaks the pool: " .. tostring(outcome.staleErr))
      Assert.isNil(findSupply(outcome.staleReplies), "a stale request earns no supply")
      Assert.isTrue(
        outcome.newStatus == "queued" or outcome.newStatus == "running",
        "the reselected generation keeps its own interest: " .. tostring(outcome.newStatus)
      )
    end)
    RomSource.fromPath = realFromPath
    if not bodyOk then
      error(bodyErr, 0)
    end
  end)
end

-- A repeated request for the same live slot and a request from an unknown
-- worker fabricate nothing: the duplicate is answered idempotently from
-- the retained buffer, the stranger earns no supply, and neither triggers
-- a second acquisition nor disturbs the live selection.
function T.duplicate_and_unknown_source_requests_acquire_nothing_extra()
  local CompilerPool = requirePool()
  local RomSource = require("romdump.src.source.RomSource")
  local RomBinding = require("romdump.src.source.RomBinding")
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  withDirectSourceSelection("synthduplicate", "IXDP", function(selection)
    local host = newThreadHost(4)
    host.love.data = hostLove.data
    local realFromPath = RomSource.fromPath
    local fromPathCalls = 0
    RomSource.fromPath = function(path)
      fromPathCalls = fromPathCalls + 1
      return realFromPath(path)
    end
    local bodyOk, bodyErr = pcall(function()
      local outcome = withLove(host.love, function()
        local pool = CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
        local cache = CacheFs.forVersion("synthduplicate")
        local recorded, recordErr = RomBinding.record(cache, selection.rom, {
          kind = "nds",
          path = selection.romPath,
          displayName = "synthetic.nds",
          zipEntry = false,
        })
        Assert.notNil(recorded, "the binding registers the synthetic ROM: " .. tostring(recordErr))
        pool:selectGeneration({ versionId = "synthduplicate", generationId = "dup-generation" }, 1)
        pool:request(sourceMapJob("synthduplicate", "dup-generation", 1, "60", 60, 0))
        pool:update()
        local first = dispatchedJob(host, 1)
        reportSourceNeeded(host, 1, first, 1, "dup-generation")
        local driveOk, driveErr = pcall(function()
          pool:update()
        end)
        if not driveOk then
          pcall(function()
            pool:shutdown()
          end)
          return { driveOk = driveOk, driveErr = driveErr }
        end
        local firstSupply = assertSharedSupply(findSupply(drainMessages(host, 1)), selection.data, "the first answer")
        -- The same live slot asks again: the retained buffer answers
        -- without a second acquisition.
        reportSourceNeeded(host, 1, first, 1, "dup-generation")
        local duplicateOk, duplicateErr = pcall(function()
          pool:update()
        end)
        local secondSupply = findSupply(drainMessages(host, 1))
        -- A stranger names no live slot: it earns no supply and no
        -- acquisition, and the pool keeps serving its selection.
        host.channels[1]:push({
          status = "source-needed",
          workerId = 99,
          epoch = 1,
          generationId = "dup-generation",
          kind = "map",
          key = "60",
          jobKey = "map:60",
          dispatchId = first.dispatchId,
        })
        local strangerOk, strangerErr = pcall(function()
          pool:update()
        end)
        local strangerSupplies = {}
        for _, channel in pairs(host.inputs) do
          while true do
            local message = channel:pop()
            if message == nil then
              break
            end
            if type(message) == "table" and message.kind == "source-supplied" then
              strangerSupplies[#strangerSupplies + 1] = message
            end
          end
        end
        pool:request(sourceMapJob("synthduplicate", "dup-generation", 1, "61", 61, 0))
        pool:update()
        local followup = pool:status("map:61")
        pcall(function()
          pool:shutdown()
        end)
        return {
          driveOk = true,
          firstSupply = firstSupply,
          duplicateOk = duplicateOk,
          duplicateErr = duplicateErr,
          secondSupply = secondSupply,
          strangerOk = strangerOk,
          strangerErr = strangerErr,
          strangerSupplies = strangerSupplies,
          followup = followup,
        }
      end)
      Assert.isTrue(outcome.driveOk, "the first miss acquires its buffer: " .. tostring(outcome.driveErr))
      Assert.isTrue(
        outcome.duplicateOk,
        "a duplicate live request never breaks the pool: " .. tostring(outcome.duplicateErr)
      )
      local second = assertSharedSupply(outcome.secondSupply, selection.data, "the duplicate answer")
      Assert.isTrue(
        second.romByteData == outcome.firstSupply.romByteData,
        "the duplicate borrows the identical retained buffer"
      )
      Assert.isTrue(outcome.strangerOk, "an unknown worker never breaks the pool: " .. tostring(outcome.strangerErr))
      Assert.equal(#outcome.strangerSupplies, 0, "an unknown worker earns no supply")
      Assert.equal(fromPathCalls, 1, "duplicates and strangers acquire nothing extra")
      Assert.isTrue(
        outcome.followup == "queued" or outcome.followup == "running",
        "the live selection keeps serving: " .. tostring(outcome.followup)
      )
    end)
    RomSource.fromPath = realFromPath
    if not bodyOk then
      error(bodyErr, 0)
    end
  end)
end

-- Release timing follows the sweep, not pool idleness: while the
-- completion owner still has unsettled source work, an idle pool keeps
-- its buffer instead of opening a release round; once the sweep settles,
-- the same idle pool closes borrowers as usual.
function T.source_release_waits_for_settled_sweep_work_before_closing_borrowers()
  local CompilerPool = requirePool()
  local RomSource = require("romdump.src.source.RomSource")
  local RomBinding = require("romdump.src.source.RomBinding")
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  withDirectSourceSelection("synthhold", "IXS5", function(selection)
    local host = newThreadHost(4)
    host.love.data = hostLove.data
    local bodyOk, bodyErr = pcall(function()
      local outcome = withLove(host.love, function()
        local pool = CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
        local cache = CacheFs.forVersion("synthhold")
        local recorded, recordErr = RomBinding.record(cache, selection.rom, {
          kind = "nds",
          path = selection.romPath,
          displayName = "synthetic.nds",
          zipEntry = false,
        })
        Assert.notNil(recorded, "the binding registers the synthetic ROM: " .. tostring(recordErr))
        pool:selectGeneration({ versionId = "synthhold", generationId = "hold-generation" }, 1)
        -- The sweep still owns future source work: the pool must not
        -- open a release round even once its own queues drain.
        local settled = false
        pool.sourceSettledQuery = function()
          return settled
        end
        pool:request(sourceMapJob("synthhold", "hold-generation", 1, "60", 60, 0))
        pool:update()
        local first = dispatchedJob(host, 1)
        reportSourceNeeded(host, 1, first, 1, "hold-generation")
        pool:update()
        assertSharedSupply(findSupply(drainMessages(host, 1)), selection.data, "the borrower")
        pushPrepared(host, 1, 1, "hold-generation", "60", first.dispatchId, pool:cacheFs())
        pool:update(math.huge)
        Assert.equal(pool:status("map:60"), "ready", "the job settles")
        Assert.isNil(
          closeMessage(drainMessages(host, 1)),
          "an unsettled sweep keeps the idle buffer without closing borrowers"
        )
        -- The same idle pool closes borrowers once the sweep settles.
        settled = true
        pool:update()
        local close = closeMessage(drainMessages(host, 1))
        Assert.notNil(close, "a settled sweep closes the borrower")
        host.channels[1]:push({ status = "context-closed", workerId = 1, closeToken = close.closeToken })
        pool:update()
        pcall(function()
          pool:shutdown()
        end)
        return { closeToken = close.closeToken }
      end)
      Assert.notNil(outcome.closeToken, "the settled close carries its barrier token")
    end)
    if not bodyOk then
      error(bodyErr, 0)
    end
  end)
end

-- One boot-held source survives the gap before warming: a composed
-- selection plus boot gate opens the registered synthetic cartridge
-- exactly once, idle pool updates across the pre-sweep gap reopen nothing
-- and keep the identical buffer, and retirement releases it through the
-- exact barrier. No offer is involved; the file binding alone suffices.
function T.boot_held_source_survives_idle_until_retirement()
  local RomSource = require("romdump.src.source.RomSource")
  local RomBinding = require("romdump.src.source.RomBinding")
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  withDirectSourceSelection("heartgold", "IPKE", function(selection)
    local host = newThreadHost(4)
    host.love.data = hostLove.data
    local realFromPath = RomSource.fromPath
    local fromPathCalls = 0
    RomSource.fromPath = function(path, options)
      fromPathCalls = fromPathCalls + 1
      return realFromPath(path, options)
    end
    local bodyOk, bodyErr = pcall(function()
      local cache = CacheFs.forVersion("heartgold")
      local recorded, recordErr = RomBinding.record(cache, selection.rom, {
        kind = "nds",
        path = selection.romPath,
        displayName = "synthetic.nds",
        zipEntry = false,
      })
      Assert.notNil(recorded, "the binding registers the synthetic ROM: " .. tostring(recordErr))
      local CacheService = require("app.src.CacheService")
      local Worker = require("romdump.src.build.CacheControllerWorker").Worker
      local service = assert(CacheService.new({ thread = host.love.thread }))
      local worker = Worker.new(service._command, service._reply)
      local epoch = assert(service:select({ versionId = "heartgold" }))
      Assert.isTrue(
        type(service.requestBootSource) == "function",
        "the boot gate queues behind selection on the same control stream"
      )
      Assert.isTrue(
        type(service.bootSourceStatus) == "function",
        "the boot gate reports its epoch-scoped readiness without filesystem work"
      )
      Assert.isTrue(service:requestBootSource(epoch), "the live epoch queues its boot gate")
      service:update()
      withLove(host.love, function()
        worker:step()
      end)
      service:update()
      local status, _ = service:bootSourceStatus(epoch)
      Assert.equal(status, "ready", "the registered synthetic source satisfies the boot gate")
      Assert.equal(fromPathCalls, 1, "the boot preflight opens the registered source exactly once")
      local pool = assert(worker.pool, "the selection owns its compiler pool")
      local held = pool.sharedSource
      local heldBuffer = type(held) == "table" and held.byteData or held
      Assert.isTrue(heldBuffer ~= nil, "the preflight pins one shared buffer")
      withLove(host.love, function()
        for _ = 1, 5 do
          pool:update()
        end
      end)
      Assert.equal(fromPathCalls, 1, "idle pre-sweep updates reopen nothing")
      local idleHeld = pool.sharedSource
      local idleBuffer = type(idleHeld) == "table" and idleHeld.byteData or idleHeld
      Assert.isTrue(idleBuffer == heldBuffer, "the idle gap keeps the identical buffer")
      local barrier = assert(service:retire(epoch), "retirement returns its barrier identity")
      service:update()
      withLove(host.love, function()
        worker:step()
      end)
      service:update()
      Assert.equal(service:barrierStatus(epoch, barrier), "ready", "the retirement acknowledgement lands")
      Assert.isNil(pool.sharedSource, "retirement releases the boot-held buffer")
      service:shutdown()
      withLove(host.love, function()
        pool:shutdown()
      end)
    end)
    RomSource.fromPath = realFromPath
    if not bodyOk then
      error(bodyErr, 0)
    end
  end)
end

-- A boot-held buffer survives borrower-free idle updates across the
-- pre-sweep gap, while quiescence overrides the hold: the next idle
-- update drops the buffer through the ordinary borrower-free path.
function T.boot_hold_survives_borrower_free_idle_and_quiesce_overrides_it()
  local CompilerPool = requirePool()
  local GameVersion = require("romdump.src.source.GameVersion")
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  local host = newThreadHost(4)
  host.love.data = hostLove.data
  withLove(host.love, function()
    local pool = CompilerPool.new({ mode = "interactive", developmentRepositoryRoot = "/checkout" })
    pool:selectGeneration({ versionId = "heartgold", generationId = "hold-generation" }, 1)
    local info = GameVersion.info("heartgold")
    local buffer = hostLove.data.newByteData("synthetic-boot-bytes")
    Assert.isTrue(
      pool:offerSource(1, buffer, { versionId = "heartgold", romSha1 = info.sha1 }),
      "the live offer is accepted"
    )
    Assert.isTrue(pool:prepareBootSource(1, true), "the preflight pins the offered buffer")
    Assert.isTrue(pool.sharedSource.byteData == buffer, "the preflight pins the identical buffer")
    for _ = 1, 5 do
      pool:update()
    end
    Assert.isTrue(
      pool.sharedSource ~= nil and pool.sharedSource.byteData == buffer,
      "borrower-free idle updates keep the boot-held buffer"
    )
    pool:quiesce()
    pool:update()
    Assert.isNil(pool.sharedSource, "quiescence overrides the hold and the idle buffer drops")
    pool:shutdown()
  end)
end

-- A no-source preflight discards a queued offer with zero file IO and
-- retains nothing: a later source preflight must open the registration
-- instead of resurrecting the discarded bytes.
function T.boot_preflight_without_source_discards_offer_with_zero_io()
  local CompilerPool = requirePool()
  local RomSource = require("romdump.src.source.RomSource")
  local GameVersion = require("romdump.src.source.GameVersion")
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  local host = newThreadHost(4)
  host.love.data = hostLove.data
  local realFromPath = RomSource.fromPath
  local fromPathCalls = 0
  RomSource.fromPath = function(path, options)
    fromPathCalls = fromPathCalls + 1
    return realFromPath(path, options)
  end
  local bodyOk, bodyErr = pcall(function()
    withLove(host.love, function()
      local pool = CompilerPool.new({ mode = "interactive", developmentRepositoryRoot = "/checkout" })
      pool:selectGeneration({ versionId = "heartgold", generationId = "complete-generation" }, 1)
      local info = GameVersion.info("heartgold")
      local buffer = hostLove.data.newByteData("synthetic-boot-bytes")
      Assert.isTrue(
        pool:offerSource(1, buffer, { versionId = "heartgold", romSha1 = info.sha1 }),
        "the live offer is accepted"
      )
      Assert.isTrue(pool:prepareBootSource(1, false), "the no-source preflight succeeds")
      Assert.equal(fromPathCalls, 0, "the fast path performs zero source opens")
      Assert.isNil(pool.sharedSource, "the fast path retains no buffer")
      local held, failure = pool:prepareBootSource(1, true)
      Assert.isNil(held, "no discarded offer resurrects a later preflight")
      Assert.equal(failure.code, "ROM_SOURCE_REQUIRED", "the later preflight reads its registration")
      pool:shutdown()
    end)
  end)
  RomSource.fromPath = realFromPath
  if not bodyOk then
    error(bodyErr, 0)
  end
end

-- Hold release and preflight both refuse foreign epochs without effect;
-- releasing the live hold drops the idle buffer at once.
function T.boot_hold_release_refuses_stale_epoch()
  local CompilerPool = requirePool()
  local GameVersion = require("romdump.src.source.GameVersion")
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  local host = newThreadHost(4)
  host.love.data = hostLove.data
  withLove(host.love, function()
    local pool = CompilerPool.new({ mode = "interactive", developmentRepositoryRoot = "/checkout" })
    pool:selectGeneration({ versionId = "heartgold", generationId = "release-generation" }, 1)
    local info = GameVersion.info("heartgold")
    local buffer = hostLove.data.newByteData("synthetic-boot-bytes")
    Assert.isTrue(
      pool:offerSource(1, buffer, { versionId = "heartgold", romSha1 = info.sha1 }),
      "the live offer is accepted"
    )
    Assert.isTrue(pool:prepareBootSource(1, true), "the preflight pins the offered buffer")
    Assert.isNil(pool:prepareBootSource(99, true), "a foreign preflight pins nothing")
    Assert.isFalse(pool:releaseBootSourceHold(99), "a foreign epoch releases no hold")
    Assert.isTrue(pool.sharedSource.byteData == buffer, "a foreign release keeps the held buffer")
    Assert.isTrue(pool:releaseBootSourceHold(1), "the live epoch releases its hold")
    Assert.isNil(pool.sharedSource, "the released idle buffer drops at once")
    Assert.isFalse(pool:releaseBootSourceHold(1), "a second release is a no-op")
    pool:shutdown()
  end)
end
-- Loader-expanded source borrowers retire like any other clean idle VM. The
-- stop itself closes the borrowed context; if the sweep settles while that
-- exit is in progress, the release round waits for the join instead of sending
-- an unacknowledgeable close command. Ordinary workers remain usable first.
function T.loader_source_borrowers_retire_before_an_unsettled_sweep_finishes()
  local CompilerPool = requirePool()
  local GameVersion = require("romdump.src.source.GameVersion")
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  local host = newThreadHost(4)
  host.love.data = hostLove.data
  local pool = selectedInteractivePool(host, "loader-borrower-retirement-generation")
  local generation = "loader-borrower-retirement-generation"
  local settled = false
  local function request(keys, priority)
    withLove(host.love, function()
      for _, key in ipairs(keys) do
        pool:request(activityMapJob(generation, key, tonumber(key), priority or 100))
      end
      pool:update()
    end)
  end
  local function borrow(workerId, dispatched)
    reportSourceNeeded(host, workerId, dispatched, 1, generation)
    withLove(host.love, function()
      pool:update()
    end)
    assertSharedSupply(findSupply(drainMessages(host, workerId)), "synthetic-offered-source", "worker " .. workerId)
    Assert.isTrue(pool.sourceBorrowers[workerId] == true, "the live worker owns a source borrow")
  end
  local function finish(workerId, dispatched)
    pushPrepared(host, workerId, 1, generation, dispatched.key, dispatched.dispatchId, pool:cacheFs())
    withLove(host.love, function()
      pool:update(math.huge)
    end)
  end
  local ok, failure = xpcall(function()
    withLove(host.love, function()
      local info = GameVersion.info("heartgold")
      local buffer = hostLove.data.newByteData("synthetic-offered-source")
      Assert.isTrue(
        pool:offerSource(1, buffer, { versionId = "heartgold", romSha1 = info.sha1 }),
        "the source offer is accepted"
      )
      pool.sourceSettledQuery = function()
        return settled
      end
      pool:setLoading(true)
      request({ "60", "61", "62" })
      Assert.equal(pool:workerSlotCount(), 3, "loader demand creates three physical workers")
      local dispatched = {}
      for workerId = 1, 3 do
        dispatched[workerId] = dispatchedJob(host, workerId)
      end
      for workerId = 1, 3 do
        borrow(workerId, dispatched[workerId])
      end

      pool:setLoading(false)
      Assert.equal(pool:occupancyLimit(), 2, "loader exit restores ordinary admission")
      finish(3, dispatched[3])
      Assert.equal(host.threads[3].stopRequests, 1, "the idle excess source borrower receives a clean stop")
      Assert.isNil(closeMessage(drainMessages(host, 3)), "retirement does not send a second close protocol")
      pool:update()
      Assert.equal(host.threads[3].waits, 1, "the excess borrower joins before the sweep settles")
      Assert.equal(pool:workerSlotCount(), 2, "only ordinary workers remain")
      Assert.isNil(pool.sourceBorrowers[3], "joined exit ends borrower ownership")
      finish(1, dispatched[1])
      finish(2, dispatched[2])
      Assert.equal(pool:status("map:60"), "ready", "the first ordinary job settles")
      Assert.equal(pool:status("map:61"), "ready", "the second ordinary job settles")

      Assert.equal(host.threads[1].stopRequests, 0, "the first ordinary worker is not retiring")
      Assert.equal(host.threads[2].stopRequests, 0, "the second ordinary worker is not retiring")
      Assert.equal(observeActivity(host, pool), "idle", "ordinary workers are idle before new demand")
      request({ "63", "64" }, 0)
      Assert.equal(pool:status("map:63"), "running", "required ordinary demand dispatches")
      Assert.equal(pool:status("map:64"), "running", "the second required ordinary demand dispatches")
      local ordinaryA = assert(host.inputs[1]:pop(), "ordinary worker one received no job")
      local ordinaryB = assert(host.inputs[2]:pop(), "ordinary worker two received no job")
      borrow(1, ordinaryA)
      borrow(2, ordinaryB)
      finish(1, ordinaryA)
      finish(2, ordinaryB)
      Assert.equal(pool:status("map:63"), "ready", "the first ordinary worker remains usable")
      Assert.equal(pool:status("map:64"), "ready", "the second ordinary worker remains usable")

      pool:setLoading(true)
      request({ "65", "66", "67" })
      local expandedA = assert(host.inputs[1]:pop(), "expanded worker one received no job")
      local expandedB = assert(host.inputs[2]:pop(), "expanded worker two received no job")
      local excess = assert(host.inputs[4]:pop(), "expanded excess worker received no job")
      borrow(1, expandedA)
      borrow(2, expandedB)
      borrow(4, excess)
      pool:setLoading(false)
      finish(4, excess)
      Assert.equal(host.threads[4].stopRequests, 1, "the second excess borrower also retires cleanly")

      settled = true
      pushPrepared(host, 1, 1, generation, "65", expandedA.dispatchId, pool:cacheFs())
      pushPrepared(host, 2, 1, generation, "66", expandedB.dispatchId, pool:cacheFs())
      pool:update(math.huge)
      Assert.equal(host.threads[4].waits, 1, "the release round accepts joined exit as closure")
      Assert.isNil(pool.sourceBorrowers[4], "the stopping borrower leaves the release round on join")
      Assert.isNil(pool.sourceReleaseWait[4], "joined exit clears release waiting ownership")
      Assert.isNil(
        closeMessage(drainMessages(host, 4)),
        "a stopping borrower is never sent a close it cannot acknowledge"
      )
      Assert.isTrue(pool.sharedSource ~= nil, "ordinary borrower acknowledgements still pin the shared source")
      local closeA =
        assert(closeMessage(drainMessages(host, 1)), "the first ordinary borrower receives the release close")
      local closeB =
        assert(closeMessage(drainMessages(host, 2)), "the second ordinary borrower receives the release close")
      host.channels[1]:push({ status = "context-closed", workerId = 1, closeToken = closeA.closeToken })
      host.channels[1]:push({ status = "context-closed", workerId = 2, closeToken = closeB.closeToken })
      pool:update()
      Assert.isNil(pool.sharedSource, "the final acknowledgement releases the shared source")
      Assert.equal(pool:workerSlotCount(), 2, "acknowledged ordinary workers remain owned until their stops join")
      pool:update()
      Assert.equal(pool:workerSlotCount(), 0, "settled sweep retirement joins every remaining VM")
      Assert.equal(pool:status("map:65"), "ready", "the release race does not lose prepared work")
      Assert.equal(pool:status("map:66"), "ready", "both ordinary results stay published")
    end)
  end, debug.traceback)
  pcall(pool.shutdown, pool)
  if not ok then
    error(failure, 0)
  end
end

-- Loader capacity grows lazily across urgency lanes. Busy over-cap workers
-- finish before excess slots retire, and no prepared result becomes visible
-- before its terminal completion is accepted.
function T.loader_presentation_fills_every_free_worker_across_urgency_lanes()
  local CompilerPool = requirePool()
  local hostLove = assert(rawget(_G, "love"), "the suite runs under the host runtime")
  local host = newThreadHost(5)
  host.love.data = hostLove.data
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "interactive", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "loader-capacity-generation"
  local function job(key, priority, sizeClass)
    return {
      generationId = generation,
      epoch = 1,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = priority,
      sizeClass = sizeClass or "normal",
      dependencies = {},
      payload = { mapId = tonumber(key) },
    }
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    Assert.equal(pool:workerSlotCount(), 0, "a warm selection starts no compiler VM")
    pool:request(job("40001", 0))
    pool:update()
    Assert.equal(#host.threads, 1, "the first eligible job starts one compiler")
    Assert.equal(#host.dispatched, 1, "an ordinary session runs the required job alone")

    pool:request(job("40002", 10))
    pool:request(job("40003", 100))
    pool:setLoading(true)
    Assert.equal(#host.threads, 1, "the loader report alone starts no thread")
    Assert.equal(
      pool:occupancyLimit(),
      4,
      "the loader raises the active admission bound to the host's usable processors"
    )
    pool:update()
    Assert.equal(#host.dispatched, 3, "the loader fills every free slot across the urgency lanes")
    Assert.equal(pool:status("map:40002"), "running", "near work takes a loader-side slot")
    Assert.equal(pool:status("map:40003"), "running", "sweep work takes a loader-side slot")
    Assert.equal(#host.threads, 3, "only work that needs a thread starts one")

    pool:request(job("40006", 100))
    pool:request(job("40007", 100))
    pool:update()
    Assert.equal(#host.threads, 4, "concurrent eligible work grows the pool to its loader bound")
    Assert.equal(pool:status("map:40006"), "running", "the fourth slot takes loader work")
    Assert.equal(pool:status("map:40007"), "queued", "the loader bound still caps concurrent work")
    local messages = {}
    for workerId = 1, 4 do
      messages[workerId] = dispatchedJob(host, workerId)
    end

    pool.sourceSettledQuery = function()
      return false
    end
    pool:setLoading(false)
    pool:update()
    Assert.equal(pool:occupancyLimit(), 2, "loader exit restores ordinary admission")
    Assert.equal(pool:workerSlotCount(), 4, "busy over-cap workers are never preempted")
    for workerId = 1, 4 do
      Assert.equal(host.threads[workerId].stopRequests, 0, "loader exit stops no busy worker")
    end

    for _, workerId in ipairs({ 3, 4 }) do
      local message = messages[workerId]
      host.channels[1]:push({
        workerId = workerId,
        epoch = 1,
        generationId = generation,
        kind = message.kind,
        key = message.key,
        jobKey = message.jobKey,
        dispatchId = message.dispatchId,
        status = "failed",
      })
    end
    pool:update()
    Assert.equal(pool:workerSlotCount(), 4, "idle retirees stay owned until their exits are observed")
    Assert.equal(host.threads[1].stopRequests, 0, "the lowest busy worker is not a retiree")
    Assert.equal(host.threads[2].stopRequests, 0, "the other busy worker is not a retiree")
    Assert.equal(host.threads[3].stopRequests, 1, "the highest idle excess worker stops first")
    Assert.equal(host.threads[4].stopRequests, 1, "the next idle excess worker also stops")
    pool:update()
    Assert.equal(pool:workerSlotCount(), 2, "joined excess workers leave the ordinary pair")
    Assert.equal(host.threads[3].waits, 1, "the first retiree joins exactly once")
    Assert.equal(host.threads[4].waits, 1, "the second retiree joins exactly once")

    local first = messages[1]
    pushPrepared(host, 1, 1, generation, first.key, first.dispatchId, pool:cacheFs())
    pool:update()
    Assert.equal(pool:status("map:" .. first.key), "ready", "the busy prepared result commits before retirement")
    Assert.equal(pool:cacheFs():readData("data/generated/maps/" .. first.key .. "/complete"):getString(), "ready")
    local second = messages[2]
    host.channels[1]:push({
      workerId = 2,
      epoch = 1,
      generationId = generation,
      kind = second.kind,
      key = second.key,
      jobKey = second.jobKey,
      dispatchId = second.dispatchId,
      status = "failed",
    })
    pool:update()
    Assert.equal(pool:workerSlotCount(), 2, "ordinary capacity survives the unsettled sweep gap")
    Assert.equal(host.threads[1].stopRequests, 0, "the published ordinary worker stays available for sweep work")
    Assert.equal(host.threads[2].stopRequests, 0, "the failed ordinary worker stays available for sweep work")

    local queued = dispatchedJob(host, 1)
    Assert.equal(queued.jobKey, "map:40007", "the waiting sweep job takes the freed ordinary slot")
    host.channels[1]:push({
      workerId = 1,
      epoch = 1,
      generationId = generation,
      kind = queued.kind,
      key = queued.key,
      jobKey = queued.jobKey,
      dispatchId = queued.dispatchId,
      status = "failed",
    })
    pool:update()
    pool.sourceSettledQuery = function()
      return true
    end
    pool:update()
    Assert.equal(host.threads[1].stopRequests, 1, "settlement asks the first ordinary worker to stop")
    Assert.equal(host.threads[2].stopRequests, 1, "settlement asks the second ordinary worker to stop")
    Assert.equal(observeActivity(host, pool), "waiting", "pending stops keep activity truthful")
    pool:update()
    Assert.equal(pool:workerSlotCount(), 0, "a settled sweep owns no compiler VMs")
    Assert.equal(
      pool:diagnostics().workerCount,
      0,
      "diagnostics report physical ownership rather than allocation history"
    )
    Assert.equal(host.threads[1].waits, 1, "the first ordinary worker joins once")
    Assert.equal(host.threads[2].waits, 1, "the second ordinary worker joins once")
  end)
  pool:shutdown()
end

-- Loader exit retires only the surplus idle workers in one pump: with four
-- idle workers and an unsettled sweep, exactly the two highest-numbered
-- workers stop while the ordinary pair stays available for reuse without
-- fresh VMs. Settling the sweep afterwards retires the remaining pair.
function T.loader_exit_retires_only_the_surplus_idle_workers()
  local CompilerPool = requirePool()
  local host = newThreadHost(5)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "interactive", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "loader-exit-surplus-generation"
  local function job(key)
    return {
      generationId = generation,
      epoch = 1,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = 0,
      sizeClass = "normal",
      dependencies = {},
      payload = { mapId = tonumber(key) },
    }
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    pool:setLoading(true)
    for index = 1, 4 do
      pool:request(job(tostring(60000 + index)))
    end
    pool:update()
    Assert.equal(#host.threads, 4, "loader demand owns four compiler VMs")
    local messages = {}
    for workerId = 1, 4 do
      messages[workerId] = dispatchedJob(host, workerId)
    end
    local function fail(workerId)
      local message = messages[workerId]
      host.channels[1]:push({
        workerId = workerId,
        epoch = 1,
        generationId = generation,
        kind = message.kind,
        key = message.key,
        jobKey = message.jobKey,
        dispatchId = message.dispatchId,
        status = "failed",
      })
    end
    pool.sourceSettledQuery = function()
      return false
    end
    pool:setLoading(false)
    Assert.equal(pool:occupancyLimit(), 2, "leaving the loader restores the ordinary bound")
    for workerId = 1, 4 do
      fail(workerId)
    end
    pool:update()
    Assert.equal(pool:workerSlotCount(), 4, "retirees stay owned until their exits are observed")
    Assert.equal(host.threads[4].stopRequests, 1, "the highest idle excess worker stops")
    Assert.equal(host.threads[3].stopRequests, 1, "only the second excess worker stops")
    Assert.equal(host.threads[2].stopRequests, 0, "the second ordinary worker is retained")
    Assert.equal(host.threads[1].stopRequests, 0, "the first ordinary worker is retained")
    pool:update()
    Assert.equal(pool:workerSlotCount(), 2, "exactly the surplus pair leaves")
    Assert.equal(host.threads[4].waits, 1, "the highest retiree joins once")
    Assert.equal(host.threads[3].waits, 1, "the second retiree joins once")
    Assert.equal(host.threads[2].waits, 0, "the retained ordinary worker never joins")
    Assert.equal(host.threads[1].waits, 0, "the first ordinary worker never joins")
    Assert.equal(#host.threads, 4, "retirement allocates no fresh VMs")
    pool:request(job("60010"))
    pool:request(job("60011"))
    pool:update()
    Assert.equal(pool:status("map:60010"), "running", "retained workers reuse for ordinary demand")
    Assert.equal(pool:status("map:60011"), "running", "the ordinary pair serves new demand")
    Assert.equal(#host.threads, 4, "reuse allocates no fresh VMs")
    local resumed = {}
    resumed[1] = dispatchedJob(host, 1)
    resumed[2] = dispatchedJob(host, 2)
    Assert.equal(resumed[1].jobKey, "map:60010", "the first retained worker takes new work")
    Assert.equal(resumed[2].jobKey, "map:60011", "the second retained worker takes new work")
    messages[1] = resumed[1]
    messages[2] = resumed[2]
    pool.sourceSettledQuery = function()
      return true
    end
    for workerId = 1, 2 do
      fail(workerId)
    end
    pool:update()
    Assert.equal(host.threads[1].stopRequests, 1, "settlement stops the first retained worker")
    Assert.equal(host.threads[2].stopRequests, 1, "settlement stops the second retained worker")
    pool:update()
    Assert.equal(pool:workerSlotCount(), 0, "a settled sweep owns no compiler VMs")
    Assert.equal(host.threads[1].waits, 1, "the first retained worker joins once")
    Assert.equal(host.threads[2].waits, 1, "the second retained worker joins once")
  end)
  pool:shutdown()
end

-- Loader exit restores the ordinary active bound for new work immediately.
-- Idle low-numbered excess workers retire while the high-numbered busy jobs
-- finish; queued work waits for a non-retiring slot and never enters a VM
-- that has been asked to stop.
function T.loader_exit_bounds_new_required_dispatch_to_the_ordinary_cap()
  local CompilerPool = requirePool()
  local host = newThreadHost(5)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "interactive", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "loader-exit-bound-generation"
  local function job(key)
    return {
      generationId = generation,
      epoch = 1,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = 0,
      sizeClass = "normal",
      dependencies = {},
      payload = { mapId = tonumber(key) },
    }
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    Assert.equal(pool:workerSlotCount(), 0, "selection alone starts no worker")
    pool:setLoading(true)
    for index = 1, 4 do
      pool:request(job(tostring(50000 + index)))
    end
    pool:update()
    Assert.equal(#host.dispatched, 4, "the loader runs required work up to the host bound")
    Assert.equal(#host.threads, 4, "four concurrent jobs own four threads")
    local messages = {}
    for workerId = 1, 4 do
      messages[workerId] = dispatchedJob(host, workerId)
    end
    local function settle(workerId)
      local message = messages[workerId]
      host.channels[1]:push({
        workerId = workerId,
        epoch = 1,
        generationId = generation,
        kind = message.kind,
        key = message.key,
        jobKey = message.jobKey,
        dispatchId = message.dispatchId,
        status = "failed",
      })
    end

    pool:setLoading(false)
    Assert.equal(pool:occupancyLimit(), 2, "leaving the loader restores the ordinary active bound")
    pool:request(job("50010"))
    pool:update()
    Assert.equal(pool:status("map:50010"), "queued", "no new above-cap work dispatches after loader exit")
    local _, details = pool:status("map:50010")
    Assert.equal(
      type(details) == "table" and details.waitingOn,
      "active-job",
      "the post-loader wait names physical occupancy"
    )
    Assert.equal(#host.dispatched, 4, "busy retained workers take no post-loader work")

    settle(1)
    settle(2)
    pool:update()
    Assert.equal(pool:status("map:50010"), "queued", "two busy over-cap jobs still hold the restored bound")
    Assert.equal(pool:workerSlotCount(), 4, "retiring workers stay owned until joined")
    Assert.equal(host.threads[1].stopRequests, 1, "the lowest idle excess worker is asked to stop")
    Assert.equal(host.threads[2].stopRequests, 1, "the next idle excess worker is asked to stop")
    Assert.equal(host.threads[3].stopRequests, 0, "the busy third worker is not preempted")
    Assert.equal(host.threads[4].stopRequests, 0, "the busy fourth worker is not preempted")
    pool:update()
    Assert.equal(pool:workerSlotCount(), 2, "the joined idle extras leave the two busy workers")

    settle(3)
    pool:update()
    Assert.equal(pool:status("map:50010"), "running", "queued work takes the newly freed non-retiring slot")
    Assert.equal(#host.dispatched, 5, "the queued job dispatches exactly once")
    local resumed = dispatchedJob(host, 3)
    Assert.equal(resumed.jobKey, "map:50010", "the freed physical worker receives the queued job")
    Assert.equal(pool:status("map:" .. tostring(50004)), "running", "the last over-cap job is never preempted")
    Assert.equal(host.threads[3].stopRequests, 0, "a worker reused for admissible work is not retired")

    messages[3] = resumed
    settle(3)
    settle(4)
    pool:update()
    Assert.equal(host.threads[3].stopRequests, 1, "the final ordinary worker pair starts retiring")
    Assert.equal(host.threads[4].stopRequests, 1, "the other final ordinary worker starts retiring")
    pool:update()
    Assert.equal(pool:workerSlotCount(), 0, "loader exit and settled work leave no VMs")
    Assert.equal(host.threads[3].waits, 1, "the third worker joins once")
    Assert.equal(host.threads[4].waits, 1, "the fourth worker joins once")
  end)
  pool:shutdown()
end

-- Same-urgency sweep candidates enter and dispatch in size-class order, oldest
-- first inside each class, while required work is never displaced by a cheap
-- sweep job.
function T.same_urgency_sweep_dispatches_in_size_class_order()
  local CompilerPool = requirePool()
  local host = newThreadHost(5)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "interactive", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "sweep-size-order-generation"
  local function job(key, priority, sizeClass)
    return {
      generationId = generation,
      epoch = 1,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = priority,
      sizeClass = sizeClass,
      dependencies = {},
      payload = { mapId = tonumber(key) },
    }
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    pool:setLoading(true)
    pool:request(job("41001", 100, "jumbo"))
    pool:request(job("41002", 100, "heavy"))
    pool:request(job("41003", 100, "normal"))
    pool:request(job("41004", 100, "normal"))
    pool:request(job("41005", 0, "jumbo"))
    pool:update()
  end)
  Assert.deepEqual(
    { host.dispatched[1], host.dispatched[2], host.dispatched[3], host.dispatched[4] },
    { "map:41005", "map:41003", "map:41004", "map:41002" },
    "required work leads, then the sweep's cheapest classes with FIFO inside each class"
  )
  Assert.equal(pool:status("map:41001"), "queued", "the jumbo sweep job takes the last remaining slot")
  pool:shutdown()
end

-- A prepared result pins its own worker and is never counted a second time
-- against admission: with two prepared results pinned and one loader-side slot
-- still free, runnable work keeps dispatching.
function T.prepared_results_never_double_count_against_idle_slots()
  local CompilerPool = requirePool()
  local host = newThreadHost(4)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "interactive", developmentRepositoryRoot = "/checkout" })
  end))
  local generation = "prepared-accounting-generation"
  local function job(key)
    return {
      generationId = generation,
      epoch = 1,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = 100,
      sizeClass = "normal",
      dependencies = {},
      payload = { mapId = tonumber(key) },
    }
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    pool:setLoading(true)
    Assert.equal(#host.threads, 0, "the loader report alone starts no thread")
    Assert.equal(pool:occupancyLimit(), 3, "the loader presentation raises the active bound to three slots")
    pool:request(job("43001"))
    pool:request(job("43002"))
    pool:request(job("43003"))
    pool:update(0)
    Assert.equal(#host.threads, 3, "three concurrent jobs own three threads")
    Assert.equal(pool:status("map:43001"), "running", "the first slot starts work")
    Assert.equal(pool:status("map:43002"), "running", "the second slot starts work")
    Assert.equal(pool:status("map:43003"), "running", "the third slot starts work")
    -- Two workers report prepared results that keep pinning their own slots;
    -- publication is deliberately held back so the pinned state persists.
    for _, workerId in ipairs({ 1, 2 }) do
      local message = host.channels[workerId + 1]:pop()
      assert(type(message) == "table", "the worker received its job")
      host.channels[1]:push({
        workerId = workerId,
        epoch = 1,
        generationId = generation,
        kind = message.kind,
        key = message.key,
        jobKey = message.jobKey,
        dispatchId = assert(message.dispatchId, "dispatched work carries its stage identity"),
        status = "prepared",
        compileSeconds = 1,
        stageSeconds = 1,
        workSeconds = 1,
        stagedBytes = 8,
      })
    end
    pool:update(0)
    Assert.equal(pool:status("map:43001"), "prepared", "the first prepared result stays pinned")
    Assert.equal(pool:status("map:43002"), "prepared", "the second prepared result stays pinned")
    -- The third worker's result is consumed so its slot is genuinely free.
    local third = host.channels[4]:pop()
    assert(type(third) == "table", "the third worker received its job")
    host.channels[1]:push({
      workerId = 3,
      epoch = 1,
      generationId = generation,
      kind = third.kind,
      key = third.key,
      jobKey = third.jobKey,
      dispatchId = assert(third.dispatchId, "dispatched work carries its stage identity"),
      status = "failed",
    })
    pool:update(0)
    Assert.equal(pool:status("map:43003"), "failed", "the settled job frees its slot")
    pool:request(job("43004"))
    pool:update(0)
    Assert.equal(
      pool:status("map:43004"),
      "running",
      "two prepared results beside one free slot still admit runnable work"
    )
  end)
  pool:shutdown()
end

-- A present managed archive is authoritative: corruption fails closed even when
-- a valid legacy binding could reopen the original. Only absence of both
-- canonical and backup permits the compatibility path.
function T.corrupt_managed_source_never_falls_back_to_the_legacy_binding()
  local CompilerPool = requirePool()
  local Fixture = require("tests.support.ManagedRomFixture")
  local RomBinding = require("romdump.src.source.RomBinding")
  local RomSource = require("romdump.src.source.RomSource")
  local NdsRom = require("romdump.src.source.NdsRom")
  local ZipBuilder = require("tests.support.ZipBuilder")
  Fixture.with(function(fixture)
    Assert.isTrue(love.filesystem.createDirectory("roms"), "managed root setup failed")
    Assert.isTrue(
      love.filesystem.write(fixture.canonical, ZipBuilder.build({ { name = "game.nds", data = fixture.cart.data } })),
      "managed archive setup failed"
    )
    local source = RomSource.fromString(fixture.cart.data)
    local rom = assert(NdsRom.open(source, fixture.cart.versions))
    local recorded, recordErr = RomBinding.record(CacheFs.forVersion(fixture.cart.info.id), rom, {
      kind = "nds",
      path = fixture.originalPath,
      displayName = "original.nds",
      zipEntry = false,
    }, fixture.cart.versions)
    rom:release()
    Assert.isTrue(recorded, "legacy binding setup failed: " .. tostring(recordErr))

    local host = newThreadHost(1)
    host.love.filesystem = love.filesystem
    host.love.data = love.data
    host.love.timer = love.timer
    local realFromPath = RomSource.fromPath
    local externalOpens = 0
    local function acquire()
      RomSource.fromPath = function(...)
        externalOpens = externalOpens + 1
        return realFromPath(...)
      end
      local pool = assert(withLove(host.love, function()
        return CompilerPool.new({ mode = "interactive" })
      end))
      withLove(host.love, function()
        pool:selectGeneration({ versionId = fixture.cart.info.id, generationId = "managed-authority-generation" }, 1)
      end)
      local outcome
      withLove(host.love, function()
        outcome = { pool:prepareBootSource(1, true) }
      end)
      local held, failure = outcome[1], outcome[2]
      local byteData = pool.sharedSource and pool.sharedSource.byteData or nil
      withLove(host.love, function()
        pool:shutdown()
      end)
      RomSource.fromPath = realFromPath
      return held, failure, byteData
    end

    Assert.isTrue(love.filesystem.write(fixture.canonical, "broken managed container"), "corruption setup failed")
    local ok, held, failure, byteData = pcall(acquire)
    RomSource.fromPath = realFromPath
    Assert.isTrue(ok, "managed corruption must return a typed source failure: " .. tostring(held))
    Assert.isNil(held, "a corrupt managed archive must not admit the source")
    Assert.equal(type(failure), "table", "managed corruption must carry a typed failure")
    Assert.equal(failure.code, "ROM_ARCHIVE_INVALID", "corruption names the managed archive failure")
    Assert.isNil(byteData, "a corrupt managed archive retains no shared Data")
    Assert.equal(externalOpens, 0, "a present corrupt archive must never open the legacy original")

    Assert.isTrue(
      love.filesystem.write(fixture.backup, ZipBuilder.build({ { name = "game.nds", data = fixture.cart.data } })),
      "recoverable backup setup failed"
    )
    Assert.isTrue(love.filesystem.remove(fixture.canonical), "canonical removal setup failed")
    held, failure, byteData = acquire()
    Assert.isTrue(held == true, "a missing canonical permits a valid backup: " .. tostring(failure))
    Assert.notNil(byteData, "backup acquisition retains its verified buffer")
    Assert.equal(externalOpens, 0, "backup recovery remains managed-first")

    Assert.isTrue(love.filesystem.remove(fixture.backup), "backup removal setup failed")
    Assert.isTrue(
      love.filesystem.write(fixture.stage, "interrupted stage is not installed evidence"),
      "stage setup failed"
    )
    held, failure, byteData = acquire()
    Assert.isTrue(held == true, "missing managed storage permits the valid legacy source: " .. tostring(failure))
    Assert.notNil(byteData, "legacy acquisition retains its verified buffer")
    Assert.equal(externalOpens, 1, "the compatibility path opens the legacy source exactly once")
    local digest = love.data.hash("sha1", byteData)
    local hex = {}
    for index = 1, #digest do
      hex[index] = string.format("%02x", digest:byte(index))
    end
    Assert.equal(table.concat(hex), fixture.cart.sha1)
  end)
end

-- Idle selection is bounded by currently owned workers, not by every numeric
-- identity the process has ever issued. Sparse live maps stay sparse after
-- repeated retirements and respawns.
function T.idle_worker_selection_scans_live_identity_state_only()
  local CompilerPool = requirePool()
  local host = newThreadHost(2)
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "interactive" })
  end))
  local worker = {
    id = 99999,
    started = true,
    joined = false,
    stopping = false,
    slot = nil,
    srcCloseToken = nil,
    closeSent = false,
    closeAcked = false,
    input = { push = function() end },
    thread = {
      isRunning = function()
        return true
      end,
      wait = function() end,
      getError = function() end,
    },
  }
  local reads = 0
  pool.nextWorkerId = 100000
  pool.workerLimit = 1
  pool.workers = setmetatable({ [worker.id] = worker }, {
    __index = function()
      reads = reads + 1
      return nil
    end,
  })
  local selected = withLove(host.love, function()
    return pool:_idleWorkerFor()
  end)
  Assert.isTrue(selected == worker, "the live idle worker is selected")
  Assert.isTrue(reads <= 1, "selection does not probe retired numeric identities")
  pool:shutdown()
end

-- Bounded owner snapshots describe live physical occupancy and queue urgency
-- without consulting retained history: required/background counts follow the
-- canonical lanes, busy and kinds follow physical worker slots (including
-- retired occupied slots), outcomes count once per actual attempt, and the
-- oldest required wait tracks original admission across promotion and retry.
-- Sampling changes no scheduler state.
function T.compiler_snapshots_report_physical_occupancy_without_scanning_history()
  local CompilerPool = requirePool()
  local hostLove = assert(rawget(_G, "love"), "snapshot coverage needs the host runtime")
  local host = newThreadHost(4)
  host.love.data = assert(hostLove.data, "sealed completions need binary data")
  local fakeNow = 1000
  host.love.timer.getTime = function()
    return fakeNow
  end
  local generation = "snapshot-generation"
  local pool = assert(withLove(host.love, function()
    return CompilerPool.new({ mode = "batch", developmentRepositoryRoot = "/checkout" })
  end))
  Assert.isTrue(
    type(pool.performanceSnapshot) == "function",
    "the compiler pool owns a bounded scalar projection of its physical state"
  )
  local function snapshot()
    return withLove(host.love, function()
      return pool:performanceSnapshot()
    end)
  end
  local function snapshotShape(snap, oldestPresent, what)
    local allowed = {
      busy = true,
      limit = true,
      workers = true,
      requiredQueued = true,
      backgroundQueued = true,
      activeKinds = true,
      completed = true,
      failed = true,
      oldestRequiredSeconds = true,
      pendingPublications = true,
    }
    for key in pairs(snap) do
      Assert.isTrue(allowed[key] == true, what .. " carries no extra field: " .. tostring(key))
    end
    for _, key in ipairs({
      "busy",
      "limit",
      "workers",
      "requiredQueued",
      "backgroundQueued",
      "completed",
      "failed",
      "pendingPublications",
    }) do
      local value = snap[key]
      Assert.isTrue(
        type(value) == "number" and value % 1 == 0 and value >= 0,
        what .. " reports " .. key .. " as a nonnegative integer"
      )
    end
    Assert.isTrue(type(snap.activeKinds) == "table", what .. " reports active kinds as a map")
    local kindTotal = 0
    for kind, count in pairs(snap.activeKinds) do
      Assert.isTrue(type(kind) == "string", what .. " keys active kinds by canonical kind")
      Assert.isTrue(
        type(count) == "number" and count % 1 == 0 and count > 0,
        what .. " counts every active kind positively"
      )
      kindTotal = kindTotal + count
    end
    Assert.equal(kindTotal, snap.busy, what .. " accounts every occupied slot by kind")
    if oldestPresent ~= nil then
      Assert.near(snap.oldestRequiredSeconds, oldestPresent, 0.5, what .. " ages the oldest required wait")
    else
      Assert.isNil(snap.oldestRequiredSeconds, what .. " reports no oldest wait without required queues")
    end
  end
  local function mapJob(key, mapId, priority, epoch)
    return {
      generationId = generation,
      epoch = epoch or 1,
      versionId = "heartgold",
      kind = "map",
      key = key,
      jobKey = "map:" .. key,
      priority = priority,
      sizeClass = "normal",
      dependencies = {},
      payload = { mapId = mapId },
    }
  end
  local function sealedEntries(key)
    local scenePath = "data/generated/maps/" .. key .. "/scene.lua"
    local sharedPath = "data/generated/geometry/shared-snapshot-" .. key
    return {
      packedEntry(generation, scenePath, assert(hostLove.data.newByteData(string.rep("scene" .. key, 64)))),
      packedEntry(generation, sharedPath, assert(hostLove.data.newByteData(string.rep("shared" .. key, 64)))),
    },
      sharedPath
  end
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 1)
    fakeNow = 1000
    pool:request(mapJob("62", 62, 0))
    fakeNow = 1010
    pool:request(mapJob("61", 61, 10))
    fakeNow = 1020
    pool:request(mapJob("60", 60, 100))
  end)
  fakeNow = 1020
  local queued = snapshot()
  snapshotShape(queued, 20, "a queued selection")
  Assert.equal(queued.busy, 0, "no slot is occupied before dispatch")
  Assert.equal(queued.workers, 0, "no worker exists before dispatch")
  Assert.equal(queued.limit, pool:occupancyLimit(), "the snapshot carries the live admission bound")
  Assert.equal(queued.requiredQueued, 1, "only the priority-zero lane counts as required")
  Assert.equal(queued.backgroundQueued, 2, "near and sweep lanes count as background")
  Assert.equal(queued.completed, 0, "nothing completed before dispatch")
  Assert.equal(queued.failed, 0, "nothing failed before dispatch")
  Assert.equal(queued.pendingPublications, 0, "nothing awaits publication before dispatch")
  Assert.deepEqual(queued.activeKinds, {}, "no kinds are active before dispatch")
  withLove(host.love, function()
    pool:update()
  end)
  Assert.deepEqual(host.dispatched, { "map:62", "map:61" }, "required work dispatches before background work")
  local running = snapshot()
  snapshotShape(running, nil, "a dispatched selection")
  Assert.equal(running.busy, 2, "both workers hold a physical job")
  Assert.equal(running.workers, 2, "two physical workers exist")
  Assert.deepEqual(running.activeKinds, { map = 2 }, "active kinds follow physical slots, not job keys")
  Assert.equal(running.requiredQueued, 0, "the required lane drained onto the workers")
  Assert.equal(running.backgroundQueued, 1, "the unpromoted background request still waits")
  Assert.deepEqual(snapshot(), running, "sampling twice reports identical scalars")
  Assert.deepEqual(host.dispatched, { "map:62", "map:61" }, "sampling dispatches nothing further")
  Assert.equal(pool:status("map:62"), "running", "sampling changes no job state")
  withLove(host.love, function()
    Assert.equal(pool:request(mapJob("60", 60, 100)), "queued", "a duplicate queued request stays queued")
  end)
  Assert.deepEqual(snapshot(), running, "a duplicate queued request changes no count")
  withLove(host.love, function()
    fakeNow = 1030
    Assert.equal(pool:request(mapJob("60", 60, 0)), "queued", "a queued request strengthens to required")
    pool:request(mapJob("63", 63, 10))
  end)
  local promoted = snapshot()
  snapshotShape(promoted, 10, "a promoted selection")
  Assert.equal(promoted.requiredQueued, 1, "the strengthened request counts as required")
  Assert.equal(promoted.backgroundQueued, 1, "the later background request counts separately")
  local outgoing62 = assert(host.channels[2]:pop(), "the first worker received the required job")
  Assert.equal(outgoing62.jobKey, "map:62", "the required job dispatched first")
  local outgoing61 = assert(host.channels[3]:pop(), "the second worker received the background job")
  Assert.equal(outgoing61.jobKey, "map:61", "the background job dispatched second")
  local entries62, shared62 = sealedEntries("62")
  local entries61, shared61 = sealedEntries("61")
  host.channels[1]:push({
    workerId = 1,
    epoch = 1,
    generationId = generation,
    kind = "map",
    key = "62",
    jobKey = "map:62",
    dispatchId = assert(outgoing62.dispatchId, "dispatched work carries its stage identity"),
    status = "prepared",
    marker = "snapshot-marker-62",
    ownedRoots = { "data/generated/maps/62" },
    sharedPaths = { shared62 },
    entries = entries62,
  })
  host.channels[1]:push({
    workerId = 2,
    epoch = 1,
    generationId = generation,
    kind = "map",
    key = "61",
    jobKey = "map:61",
    dispatchId = assert(outgoing61.dispatchId, "dispatched work carries its stage identity"),
    status = "prepared",
    marker = "snapshot-marker-61",
    ownedRoots = { "data/generated/maps/61" },
    sharedPaths = { shared61 },
    entries = entries61,
  })
  withLove(host.love, function()
    pool:update()
  end)
  Assert.deepEqual(
    host.dispatched,
    { "map:62", "map:61", "map:60" },
    "the promoted request dispatches once a slot frees"
  )
  local published = snapshot()
  snapshotShape(published, nil, "a publishing selection")
  Assert.equal(published.completed, 1, "exactly one sealed publication counts")
  Assert.equal(published.pendingPublications, 1, "the second sealed result still awaits publication")
  Assert.equal(published.busy, 2, "the pinned unpublished result still occupies its worker")
  Assert.equal(published.requiredQueued, 0, "the promoted request left its lane for the freed worker")
  Assert.equal(published.backgroundQueued, 1, "the later background request still waits")
  withLove(host.love, function()
    Assert.equal(pool:request(mapJob("62", 62, 100)), "ready", "a committed artifact reuses without redispatch")
  end)
  Assert.equal(snapshot().completed, 1, "a cached reuse is not a new physical completion")
  Assert.deepEqual(host.dispatched, { "map:62", "map:61", "map:60" }, "a cached reuse dispatches nothing")
  local outgoing60 = assert(host.channels[2]:pop(), "the freed worker received the promoted job")
  Assert.equal(outgoing60.jobKey, "map:60", "the promoted job dispatched onto the freed worker")
  withLove(host.love, function()
    pool:update()
  end)
  local drained = snapshot()
  snapshotShape(drained, nil, "a drained selection")
  Assert.equal(drained.completed, 2, "the second publication counts exactly once")
  Assert.equal(drained.pendingPublications, 0, "no sealed result awaits publication")
  Assert.equal(drained.busy, 2, "the waiting background job takes the second freed worker")
  Assert.deepEqual(host.dispatched, { "map:62", "map:61", "map:60", "map:63" }, "the background job dispatches last")
  host.channels[1]:push({
    workerId = 1,
    epoch = 1,
    generationId = generation,
    kind = "map",
    key = "60",
    jobKey = "map:60",
    dispatchId = assert(outgoing60.dispatchId, "dispatched work carries its stage identity"),
    status = "failed",
    error = "injected snapshot failure",
  })
  withLove(host.love, function()
    pool:update()
  end)
  local failedOnce = snapshot()
  snapshotShape(failedOnce, nil, "a failed selection")
  Assert.equal(failedOnce.failed, 1, "one terminal dispatch failure counts once")
  Assert.equal(failedOnce.completed, 2, "earlier publications survive a later failure")
  Assert.equal(failedOnce.busy, 1, "the failed slot frees its worker")
  Assert.equal(failedOnce.workers, 2, "freed threads stay owned while slots clear")
  Assert.deepEqual(failedOnce.activeKinds, { map = 1 }, "only the surviving slot keeps its kind")
  withLove(host.love, function()
    fakeNow = 1040
    Assert.equal(pool:retry("map:60", 0), "queued", "a failed job rejoins its lane on retry")
  end)
  fakeNow = 1050
  local retried = snapshot()
  snapshotShape(retried, 10, "a retried selection")
  Assert.equal(retried.requiredQueued, 1, "the retry counts as a new required attempt")
  Assert.equal(retried.failed, 1, "retrying keeps the earlier outcome until the new attempt settles")
  withLove(host.love, function()
    pool:update()
  end)
  local outgoingRetry = assert(host.channels[2]:pop(), "the freed worker received the retried job")
  Assert.equal(outgoingRetry.jobKey, "map:60", "the retry dispatches onto the idle worker")
  host.channels[1]:push({
    workerId = 1,
    epoch = 1,
    generationId = generation,
    kind = "map",
    key = "60",
    jobKey = "map:60",
    dispatchId = outgoing60.dispatchId,
    status = "failed",
    error = "injected stale failure",
  })
  withLove(host.love, function()
    pool:update()
  end)
  local staleDropped = snapshot()
  Assert.equal(staleDropped.failed, 1, "a repeat of a settled attempt settles nothing new")
  Assert.equal(staleDropped.busy, 2, "the live retry keeps its slot through the stale reply")
  host.channels[1]:push({
    workerId = 1,
    epoch = 1,
    generationId = generation,
    kind = "map",
    key = "60",
    jobKey = "map:60",
    dispatchId = assert(outgoingRetry.dispatchId, "retried work carries a fresh stage identity"),
    status = "failed",
    error = "injected retried failure",
  })
  withLove(host.love, function()
    pool:update()
  end)
  local failedTwice = snapshot()
  Assert.equal(failedTwice.failed, 2, "the fresh attempt counts its own outcome")
  Assert.equal(failedTwice.completed, 2, "publications still survive later failures")
  Assert.equal(failedTwice.busy, 1, "only the surviving background job still runs")
  withLove(host.love, function()
    Assert.isTrue(pool:retireSelection(1), "the selection retires while work executes")
  end)
  local retired = snapshot()
  snapshotShape(retired, nil, "a retired selection")
  Assert.equal(retired.requiredQueued, 0, "retirement cancels logical queues")
  Assert.equal(retired.backgroundQueued, 0, "retirement cancels every logical lane")
  Assert.equal(retired.completed, 0, "counters reset at the selection boundary")
  Assert.equal(retired.failed, 0, "counters reset at the selection boundary")
  Assert.equal(retired.pendingPublications, 0, "retirement releases unpublished pins")
  Assert.equal(retired.busy, 1, "the live retired slot stays occupied until its reply")
  Assert.equal(retired.workers, 2, "retired threads stay owned until their replies")
  Assert.deepEqual(retired.activeKinds, { map = 1 }, "the retired slot keeps its kind")
  withLove(host.love, function()
    pool:selectGeneration({ versionId = "heartgold", generationId = generation }, 2)
  end)
  local reselected = snapshot()
  snapshotShape(reselected, nil, "a fresh selection")
  Assert.equal(reselected.requiredQueued, 0, "no stale required head survives reselection")
  Assert.equal(reselected.busy, 1, "the old occupied slot still counts after reselection")
  local outgoing63 = assert(host.channels[3]:pop(), "the second worker received the background job")
  Assert.equal(outgoing63.jobKey, "map:63", "the background job dispatched onto the second worker")
  withLove(host.love, function()
    pool:request(mapJob("70", 70, 0, 2))
  end)
  Assert.equal(snapshot().requiredQueued, 1, "the new epoch queues its own required work")
  host.channels[1]:push({
    workerId = 2,
    epoch = 1,
    generationId = generation,
    kind = "map",
    key = "63",
    jobKey = "map:63",
    dispatchId = assert(outgoing63.dispatchId, "retired work carries its stage identity"),
    status = "failed",
    error = "injected retired failure",
  })
  withLove(host.love, function()
    pool:update()
  end)
  local released = snapshot()
  snapshotShape(released, nil, "a selection with a settled retired slot")
  Assert.equal(released.failed, 0, "a retired attempt never counts toward the new epoch")
  Assert.equal(released.completed, 0, "a retired attempt never counts toward the new epoch")
  Assert.equal(released.busy, 1, "the new epoch job takes the released slot")
  Assert.deepEqual(
    host.dispatched,
    { "map:62", "map:61", "map:60", "map:63", "map:60", "map:70" },
    "the new epoch job dispatches once its slot frees"
  )
  local outgoing70 = assert(host.channels[2]:pop(), "the idle worker received the new epoch job")
  Assert.equal(outgoing70.jobKey, "map:70", "the new epoch job dispatched after the retired slot freed")
  host.channels[1]:push({
    workerId = 1,
    epoch = 2,
    generationId = generation,
    kind = "map",
    key = "70",
    jobKey = "map:70",
    dispatchId = assert(outgoing70.dispatchId, "new epoch work carries its stage identity"),
    status = "failed",
    error = "injected new epoch failure",
  })
  withLove(host.love, function()
    pool:update()
  end)
  local newFailed = snapshot()
  Assert.equal(newFailed.failed, 1, "the new epoch counts its own attempt")
  Assert.equal(newFailed.busy, 0, "no slot still runs after the last live job settles")
  pool:shutdown()
  local wideHost = newThreadHost(8)
  local wide = assert(withLove(wideHost.love, function()
    return CompilerPool.new({ mode = "interactive", developmentRepositoryRoot = "/checkout" })
  end))
  withLove(wideHost.love, function()
    wide:setLoading(true)
    wide:selectGeneration({ versionId = "heartgold", generationId = "snapshot-loading-generation" }, 1)
    for index = 71, 77 do
      wide:request({
        generationId = "snapshot-loading-generation",
        epoch = 1,
        versionId = "heartgold",
        kind = "map",
        key = tostring(index),
        jobKey = "map:" .. tostring(index),
        priority = 0,
        sizeClass = "normal",
        dependencies = {},
        payload = { mapId = index },
      })
    end
    wide:update()
  end)
  local loaded = withLove(wideHost.love, function()
    return wide:performanceSnapshot()
  end)
  snapshotShape(loaded, nil, "a loader selection")
  Assert.equal(loaded.busy, 7, "a loader presentation fills every processor behind the main thread")
  Assert.equal(loaded.limit, wide:occupancyLimit(), "the snapshot carries the loader bound")
  withLove(wideHost.love, function()
    wide:setLoading(false)
  end)
  local throttled = withLove(wideHost.love, function()
    return wide:performanceSnapshot()
  end)
  Assert.equal(throttled.busy, 7, "lowering the budget never uncounts running slots")
  Assert.equal(throttled.limit, wide:occupancyLimit(), "the snapshot carries the lowered bound")
  Assert.isTrue(throttled.busy > throttled.limit, "truthful counts survive a budget cut below occupancy")
  wide:shutdown()
end

return { tests = T }
