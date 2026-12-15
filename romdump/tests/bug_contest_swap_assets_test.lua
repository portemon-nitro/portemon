-- Sparse on-demand demand contracts for the catch comparison
-- presentation artifact: the family registers as one global job outside
-- every field boot roster, the semantic host request coalesces into
-- that single demand with failures retained instead of readiness, and
-- the cache reader refuses a cold or incomplete publication. No ROM
-- dump is required; the worker transport is a recording channel fake
-- at the controller boundary only.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local SnapshotBootFixture = require("tests.support.SnapshotBootFixture")

local T = {}

local function newChannelHost()
  local channels = {}
  local function newChannel()
    local queue = {}
    local channel = { pushed = {} }
    function channel:push(value)
      queue[#queue + 1] = value
      self.pushed[#self.pushed + 1] = value
      return true
    end
    function channel:pop()
      if #queue == 0 then
        return nil
      end
      return table.remove(queue, 1)
    end
    function channel:demand()
      return table.remove(queue, 1)
    end
    channels[#channels + 1] = channel
    return channel
  end
  local function newThread(_)
    local thread = { starts = 0 }
    function thread:start(...)
      self.starts = self.starts + 1
      return true
    end
    function thread:wait()
      return true
    end
    function thread:isRunning()
      return true
    end
    return thread
  end
  return { newChannel = newChannel, newThread = newThread, channels = channels }
end

---@param err unknown
---@return string
local function errText(err)
  if type(err) == "table" and type(err.message) == "string" then
    return err.message
  end
  return tostring(err)
end

-- Loads a producer or host module that does not exist yet at this
-- baseline. The failure names the missing behaviour instead of
-- surfacing as a require error, so the pre-implementation red stays
-- attributable to the absent artifact demand rather than to loading.
---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage .. ": " .. errText(mod), 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

local function selectedHarness()
  local DerivedAssetProvisioner = require("app.src.DerivedAssetProvisioner")
  local CacheService = require("app.src.CacheService")
  local thread = newChannelHost()
  local service = CacheService.new({ thread = thread })
  local provisioner = DerivedAssetProvisioner.new({ service = service, versionId = "heartgold" })
  local epoch = assert(provisioner.epoch, "selection must yield an epoch")
  SnapshotBootFixture.installBoot(service, epoch)
  return {
    service = service,
    epoch = epoch,
    provisioner = provisioner,
    host = provisioner:gameHost(),
    thread = thread,
  }
end

---@param thread table
---@return table[] requests
local function emittedRequests(thread)
  local requests = {}
  for _, channel in ipairs(thread.channels) do
    for _, message in ipairs(channel.pushed) do
      if type(message) == "table" and message.op == "request" then
        requests[#requests + 1] = message
      end
    end
  end
  return requests
end

---@param harness table
---@param packet table
local function pushReply(harness, packet)
  -- The service creates its command channel first and its reply channel
  -- second; worker facts arrive on the reply channel only.
  local reply = harness.thread.channels[2]
  assert(reply ~= nil, "the harness must expose the service reply channel")
  reply:push(packet)
end

---@param host table
---@return function request the semantic catch comparison demand entry point
local function semanticRequest(host)
  local request = type(host) == "table"
      and (host.requestBugContestSwap or host.requestBugContestSwapAssets or nil)
    or nil
  Assert.isTrue(
    type(request) == "function",
    "the game host must expose the single bounded catch comparison request before sparse demand can be proven"
  )
  assert(type(request) == "function", "semantic request asserted above")
  return request
end

-- One semantic demand only: repeated requests coalesce into a single
-- selector-free controller demand, a ready worker result satisfies it,
-- and an unknown urgency never enters the request lifecycle.
function T.semantic_request_coalesces_to_one_global_demand()
  local harness = selectedHarness()
  local request = semanticRequest(harness.host)
  local ready, failure = request("required")
  Assert.isNil(ready, "the missing comparison artifact reads pending, not ready")
  Assert.isNil(failure, "the missing comparison artifact carries no failure yet")
  local secondReady, secondFailure = request("required")
  Assert.isNil(secondReady, "the repeated request reads pending, not ready")
  Assert.isNil(secondFailure, "the repeated request carries no failure yet")

  harness.service:update()
  local requests = emittedRequests(harness.thread)
  Assert.equal(#requests, 1, "the two semantic requests coalesce into one controller demand")
  local command = requests[1]
  Assert.equal(command.requestKind, "bug-contest-swap", "the demand carries the comparison presentation kind")
  Assert.equal(command.urgency, "required", "the demand carries the requested urgency")
  Assert.isNil(command.pageId, "the demand carries no page selector")
  Assert.isNil(command.name, "the demand carries no milestone selector")
  Assert.isNil(command.mapId, "the demand carries no map selector")
  Assert.isNil(command.sceneKey, "the demand carries no scene selector")

  harness.service:update()
  Assert.equal(#emittedRequests(harness.thread), 1, "a settled demand emits no duplicate request")

  pushReply(harness, {
    op = "request-result",
    epoch = harness.epoch,
    requestId = command.requestId,
    state = "ready",
    requiredSequence = 1,
  })
  harness.service:update()
  Assert.isTrue(request("required"), "a ready worker result satisfies the semantic request")

  Assert.isFalse(pcall(request, "soon"), "an unknown urgency must not enter the request lifecycle")
  harness.provisioner:dispose()
end

-- A failed generation never reads ready: the worker failure is retained
-- with its attribution on the semantic request instead of being
-- mistaken for a published artifact.
function T.failed_generation_never_reads_ready()
  local harness = selectedHarness()
  local request = semanticRequest(harness.host)
  Assert.isNil(request("required"), "the fresh generation starts pending")
  harness.service:update()
  local requests = emittedRequests(harness.thread)
  Assert.equal(#requests, 1, "the semantic request emits its one demand")
  pushReply(harness, {
    op = "request-result",
    epoch = harness.epoch,
    requestId = requests[1].requestId,
    state = "failed",
    requiredSequence = 1,
    errorMessage = "fixture comparison presentation failure",
  })
  harness.service:update()
  local ready, failure = request("required")
  Assert.isNil(ready, "a failed job never reads ready")
  Assert.notNil(failure, "a failed job retains its attribution")
  Assert.notNil(
    tostring(failure):find("fixture comparison presentation failure", 1, true),
    "the retained failure names the worker cause"
  )
  harness.provisioner:dispose()
end

local function sweepPlans()
  local matrices = {}
  for matrixMemberId = 1, 3 do
    local cells = {}
    for index = 0, 9 do
      cells[#cells + 1] = { matrixMemberId = matrixMemberId, index = index }
    end
    matrices[#matrices + 1] = { matrixMemberId = matrixMemberId, cells = cells }
  end
  return {
    messageBankIds = { 1, 219 },
    audioBankIds = { 3, 7 },
    scriptMemberIds = { 5, 149 },
    iconPageIds = { 0, 1 },
    portraitPageIds = { 0 },
    mapDataIds = { 2, 4 },
    indexBundle = { index = { matrices = matrices }, indexMarker = "sweep-index-marker" },
    mapIds = { 7, 9 },
  }
end

-- The family is one global-keyed job in the complete inventory and in
-- no field boot roster: preparing the field never demands the
-- comparison presentation, and the job plans behind its own edges.
function T.family_registers_without_field_boot_demand()
  local ArtifactState = requireFeature(
    "romdump.src.build.ArtifactState",
    "the artifact state must be published before comparison family registration can be proven"
  )
  local ArtifactJobs = requireFeature(
    "romdump.src.build.ArtifactJobs",
    "the artifact jobs must be published before comparison family registration can be proven"
  )
  local keyOk = pcall(ArtifactState.key, "bug-contest-swap", "global")
  Assert.isTrue(keyOk, "the comparison presentation family must admit its global fact")
  Assert.isFalse(
    pcall(ArtifactState.key, "bug-contest-swap", "0"),
    "the comparison presentation family must reject non-global keys"
  )

  for _, job in ipairs(ArtifactJobs.fieldRuntimeJobs()) do
    Assert.isTrue(
      not (job.kind == "bug-contest-swap" and job.key == "global"),
      "field boot never demands the comparison presentation"
    )
  end

  local seen = 0
  for _, job in ipairs(ArtifactJobs.completeJobs(sweepPlans())) do
    if job.kind == "bug-contest-swap" and job.key == "global" then
      seen = seen + 1
    end
  end
  Assert.equal(seen, 1, "the complete inventory enrolls the comparison presentation exactly once")

  local plannedOk, dependencies, complete = pcall(ArtifactJobs.dependencies, "bug-contest-swap", "global", {})
  Assert.isTrue(plannedOk, "the comparison presentation dependencies plan from empty session plans")
  assert(plannedOk, "dependencies asserted above")
  Assert.isTrue(type(complete) == "boolean", "the comparison presentation plan reports its completeness")
  local waitsForAudio = false
  for _, edge in ipairs(assert(dependencies, "the comparison presentation carries dependency edges")) do
    Assert.isTrue(
      not (edge.kind == "bug-contest-swap" and edge.key == "global"),
      "the comparison presentation never depends on itself"
    )
    Assert.isTrue(pcall(ArtifactState.key, edge.kind, edge.key), "every comparison dependency edge is a registered job")
    if edge.kind == "audio-catalog" and edge.key == "global" then
      waitsForAudio = true
    end
  end
  Assert.isTrue(waitsForAudio, "the comparison presentation waits for the shared audio catalog")
end

-- The cache reader refuses every incomplete state: a cold cache is
-- neither ready nor loadable, so no half-published generation can be
-- mistaken for the complete artifact.
function T.cache_reader_refuses_a_cold_cache()
  local Cache = requireFeature(
    "libs.assets.src.BugContestSwapCache",
    "the comparison presentation has no cache reader yet: readiness against a cold cache cannot be proven"
  )
  local isReady = assert(Cache.isReady, "the cache reader exposes its readiness check")
  local loadManifest = assert(Cache.loadManifest, "the cache reader exposes its manifest load")
  local enumerate = Cache.paths
  Assert.isTrue(type(enumerate) == "function", "the cache reader enumerates the artifact image closure")

  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  Assert.isFalse(isReady(cache, "cold-marker"), "a cold cache never reads ready")
  Assert.isFalse(pcall(loadManifest, cache), "a cold cache manifest never loads")
end

return { tests = T }
