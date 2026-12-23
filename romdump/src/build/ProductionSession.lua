-- One Lua coordinator joining the frozen production plan to a native
-- session: it adopts restored discovery through read-only lookups, admits
-- semantic demand through prerequisite plans within a bounded Lua budget,
-- feeds an authorized lazy sweep, and exposes the native store as the
-- existing reader. All execution, fact, and readiness truth stays native;
-- this owner keeps only compact admission state (pending interests,
-- prerequisite tickets, and the sweep lookahead), never a fact or byte map.

local CacheFs = require("libs.storage.src.CacheFs")
local Errors = require("libs.errors.src.Errors")
local ProductionPlan = require("romdump.src.build.ProductionPlan")
local ResidentCache = require("libs.storage.src.ResidentCache")

local ProductionSession = {}
ProductionSession.__index = ProductionSession

local ORDINARY_ADMISSION = 8
local LOADING_ADMISSION = 32
local SWEEP_LOOKAHEAD = 64
local SWEEP_REORDER = 8
local SWEEP_QUIET_SECONDS = 1.0
local URGENCY_RANK = { required = 0, near = 1, sweep = 2 }

local DISCOVERY_FAMILIES = { ["source-plan"] = true, ["mon-layout"] = true }

local function nowSeconds()
  local host = rawget(_G, "love")
  if host ~= nil and host.timer ~= nil and type(host.timer.getTime) == "function" then
    return host.timer.getTime()
  end
  return os.clock()
end

local function refKeyOf(ref)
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

local function selectorKeyOf(selector)
  local fields = {}
  for field in pairs(selector) do
    fields[#fields + 1] = field
  end
  table.sort(fields)
  local parts = {}
  for _, field in ipairs(fields) do
    parts[#parts + 1] = field .. "=" .. tostring(selector[field])
  end
  return table.concat(parts, "|")
end

-- A bundle-marker job is the plain (non-finalize) variant of a bundle
-- root whose leaves are not adopted yet; its finalize variant is
-- submitted later under the same ref, so marker-carrying expansions
-- keep the staged path while marker-free expansions submit whole.
---@param jobs table<string, unknown>[]
---@return boolean
local function hasBundleMarker(jobs)
  for _, job in ipairs(jobs) do
    if job.bundleMarker then
      return true
    end
  end
  return false
end

-- A finalize job admits only once every dependency is a committed
-- fact: adopted results and adopted discovery inventories imply
-- commitment, while a monostate leaf (no adopted projection) needs one
-- lookup.
---@param self ProductionSession
---@param job table<string, unknown>
---@return boolean
local function finalizeJobReady(self, job)
  for _, dependency in ipairs(job.depends or {}) do
    if dependency.family == "source-plan" or dependency.family == "mon-layout" then
      if self.plan.adopted == nil or self.plan.adopted[dependency.family] == nil then
        return false
      end
    elseif not self.plan:hasAdoptedResult(dependency) then
      local lookup = self.session:lookup(dependency)
      if lookup == nil or lookup.state ~= "ready" then
        return false
      end
    end
  end
  return true
end

---@param self ProductionSession
---@param jobs table<string, unknown>[]
---@return boolean
local function finalizeDepsCommitted(self, jobs)
  for _, job in ipairs(jobs) do
    if job.finalize ~= nil and not finalizeJobReady(self, job) then
      return false
    end
  end
  return true
end

-- Tiered whole-plan submission for expansions whose finalize
-- dependencies are not all committed yet (for example mon-summary over
-- every mon page): plain jobs submit in one request, then each batch
-- of finalize jobs submits in one request once its own dependencies
-- commit. Each tier submits once; retries only add newly-ready
-- finalize batches. Returns the last ticket submitted (or nil) and
-- whether every job is now submitted.
---@param self ProductionSession
---@param rootRef table<string, unknown>
---@param jobs table<string, unknown>[]
---@param urgency string
---@param tierState table<string, unknown>
---@return userdata? ticket
---@return boolean allSubmitted
local function submitTiered(self, rootRef, jobs, urgency, tierState)
  if tierState.finalizeSubmitted == nil then
    tierState.finalizeSubmitted = {}
  end
  local plainJobs, finalizeJobs = {}, {}
  for _, job in ipairs(jobs) do
    if job.finalize ~= nil then
      finalizeJobs[#finalizeJobs + 1] = job
    else
      plainJobs[#plainJobs + 1] = job
    end
  end
  local lastTicket = nil
  if tierState.plainDone then
    -- Stall recovery: plain jobs submitted but none queued or running
    -- and finalize tiers still pending means the native scheduler
    -- lost the plain batch (no failure surfaced). Resubmit the plain
    -- tier once per committed-count change; the native owner dedups
    -- definitions and reschedules only what it never scheduled.
    local statistics = self.session:statistics()
    if
      statistics.queuedJobs == 0
      and statistics.runningJobs == 0
      and tierState.lastStallCommitted ~= statistics.committedJobs
    then
      tierState.lastStallCommitted = statistics.committedJobs
      tierState.plainDone = false
    end
  end
  if not tierState.plainDone and #plainJobs > 0 then
    local plainRefs = {}
    for _, job in ipairs(plainJobs) do
      plainRefs[refKeyOf({ family = job.family, selector = job.selector })] = true
    end
    local roots, seenRoots = {}, {}
    for _, job in ipairs(finalizeJobs) do
      for _, dependency in ipairs(job.depends or {}) do
        local key = refKeyOf(dependency)
        if plainRefs[key] and not seenRoots[key] then
          seenRoots[key] = true
          roots[#roots + 1] = dependency
        end
      end
    end
    if #roots == 0 then
      for _, job in ipairs(plainJobs) do
        roots[#roots + 1] = { family = job.family, selector = job.selector }
      end
    end
    lastTicket = self.session:request({ roots = roots, jobs = plainJobs }, urgency)
    tierState.plainDone = true
  end
  local readyJobs, readyRoots = {}, {}
  for _, job in ipairs(finalizeJobs) do
    local jobRef = { family = job.family, selector = job.selector }
    local jobKey = refKeyOf(jobRef)
    if not tierState.finalizeSubmitted[jobKey] and finalizeJobReady(self, job) then
      tierState.finalizeSubmitted[jobKey] = true
      readyJobs[#readyJobs + 1] = job
      readyRoots[#readyRoots + 1] = jobRef
    end
  end
  if #readyJobs > 0 then
    lastTicket = self.session:request({ roots = readyRoots, jobs = readyJobs }, urgency)
    for _, job in ipairs(readyJobs) do
      self.plan:releaseFinalizeConsumers(rootRef, job.depends or {})
      self.plan:dropFinalizeCache(rootRef)
    end
  end
  local allSubmitted = tierState.plainDone == true or #plainJobs == 0
  for _, job in ipairs(finalizeJobs) do
    if not tierState.finalizeSubmitted[refKeyOf({ family = job.family, selector = job.selector })] then
      allSubmitted = false
    end
  end
  return lastTicket, allSubmitted
end

local function copyRef(ref)
  local selector = {}
  for field, value in pairs(ref.selector) do
    selector[field] = value
  end
  return { family = ref.family, selector = selector }
end

---@class ProductionSession
---@field session PortemonRuntimeSession the owned native production session
---@field plan table<string, unknown> the Lua production plan (scopes, requests, adoption)
---@field reader fun(self: ProductionSession): table<string, unknown>?
---@field identity fun(self: ProductionSession): table<string, unknown>?
---@field requestLogical fun(self: ProductionSession, mapId: integer, urgency: string): ProductionSessionRequest
---@field requestField fun(self: ProductionSession, mapId: integer, urgency: string): ProductionSessionRequest
---@field request fun(self: ProductionSession, kind: string, key: string|table<string, unknown>, urgency: string): ProductionSessionRequest?
---@field observe fun(self: ProductionSession, handle: ProductionSessionRequest): table<string, unknown>
---@field enableSweep fun(self: ProductionSession)
---@field update fun(self: ProductionSession, now: number, loading: boolean)
---@field close fun(self: ProductionSession): userdata

---@class ProductionSessionRequest
---@field members table<string, unknown>[]? logical-expansion member refs once expanded
---@field memberHandles ProductionSessionRequest[]? handles admitted for the logical members
---@field phase1 ProductionSessionRequest[]? prerequisite expansion handles
---@field mapId integer? map identity for field/logical composite kinds
---@field needsCells boolean? whether field cells still need enrolling
---@field handles ProductionSessionRequest[] sub-handles of a field composite
---@field logical ProductionSessionRequest? logical sub-handle of a field composite
---@field _submittedJobs table<string, boolean>? native-submitted job keys during staged admission
---@field _ready boolean? terminal readiness latch for composite handles
---@field _readyMetadata table<string, unknown>? readiness projection for composite handles
---@field _deferredJobs table<string, unknown>[]? jobs deferred until their dependencies commit
---@field kind string
---@field key string semantic dedupe key
---@field selector table<string, unknown>
---@field scopeName string? milestone scope when kind is "milestone"
---@field urgency string strongest registered urgency
---@field tickets userdata[] native tickets once admitted
---@field failure table<string, unknown>|string|nil causal prerequisite failure
---@field admitted boolean

---@param options table<string, unknown> { producer, receipt, versionId, mode, binding, bindingError?, restore?, readOnly? }
---@return ProductionSession
function ProductionSession.new(options)
  assert(type(options) == "table", "production session options are required")
  local producer = options.producer
  local receipt = options.receipt
  if producer == nil or receipt == nil then
    Errors.raise(
      "PRODUCER_RECEIPT_REQUIRED",
      "production session requires the invocation producer and its frozen launch receipt",
      {}
    )
  end
  assert(
    type(receipt) == "table"
      and type(receipt.luaDigest) == "string"
      and receipt.luaDigest:match("^d[0-9a-f]+$") ~= nil
      and #receipt.luaDigest == 65
      and type(receipt.assetContractSourceDigest) == "string"
      and receipt.assetContractSourceDigest:match("^[0-9a-f]+$") ~= nil
      and #receipt.assetContractSourceDigest == 64,
    "production session requires a validated launch receipt"
  )
  local mode = options.mode
  assert(mode == "interactive" or mode == "batch", "production session mode must be interactive or batch")
  local versionId = options.versionId
  assert(type(versionId) == "string" and versionId ~= "", "production session requires its version")

  local plan = ProductionPlan.create(versionId)
  local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
  local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
  local ScriptSchema = require("libs.script.src.Schema")
  local profile = plan:profile(receipt.luaDigest, {
    revision = DerivedAssetContract.revision,
    scriptApi = ScriptSchema.API_VERSION,
    sourceDigest = receipt.assetContractSourceDigest,
    definitions = NativeAssetContract,
  })

  local binding = options.binding
  if binding ~= nil then
    assert(type(binding) == "table", "production source binding must be a record or nil")
  end
  local restore = options.restore
  if restore ~= nil then
    assert(type(restore) == "table" and type(restore.omit) == "table", "production restore requires its omit refs")
  end
  local session = producer:select(profile, binding, mode, restore)
  assert(session ~= nil, "native producer refused the production selection")
  local function fetchPayload(jobRef)
    local lookup = session:lookup(jobRef)
    if lookup == nil or lookup.state ~= "ready" then
      return nil
    end
    return lookup.metadata
  end
  plan._payloadFetcher = fetchPayload

  return setmetatable({
    session = session,
    plan = plan,
    _readOnly = options.readOnly == true,
    _closed = false,
    _reader = nil,
    _resident = nil,
    _requests = {},
    _pending = {},
    _prerequisiteTickets = {},
    _scopesSealed = false,
    _scopes = nil,
    _sweepEnabled = false,
    _composites = {},
    _sweepBuffer = {},
    _sweepExhausted = false,
    _settledCount = 0,
    _lastForegroundAt = nowSeconds(),
  }, ProductionSession)
end

-- Adopt one committed fact through a read-only lookup. Discovery metadata
-- folds into the plan's inventory; every other committed projection folds
-- in as an adopted result. Equal re-adoption is idempotent in the plan.
---@param ref table<string, unknown>
---@return boolean adoptedNow
function ProductionSession:_adopt(ref)
  -- A committed presence marker (no metadata projection exists to
  -- conflict) already proves adoption; metadata-bearing results still
  -- re-adopt through the lookup so conflicting prints fail in the plan.
  if not DISCOVERY_FAMILIES[ref.family] and self.plan:hasCommittedResult(ref) then
    return true
  end
  local status = self.session:status()
  if status == nil or status.state ~= "active" then
    return false
  end
  local lookup = self.session:lookup(ref)
  if lookup == nil or lookup.state ~= "ready" then
    return false
  end
  local metadata = lookup.metadata
  if metadata == nil then
    -- Bundle definitions and monostate leaves commit without a Lua
    -- metadata projection; their committed presence is the adoption.
    if not DISCOVERY_FAMILIES[ref.family] then
      self.plan:adoptCommitted(ref)
      return true
    end
    return false
  end
  if DISCOVERY_FAMILIES[ref.family] then
    self.plan:adopt(ref.family, metadata)
  else
    self.plan:adoptResult(ref, metadata)
    self.plan:pruneAdoptedResult(ref)
  end
  return true
end

function ProductionSession:_refreshReader()
  if self._reader ~= nil or self._closed then
    return self._reader
  end
  local store = self.session:store()
  if store == nil then
    return nil
  end
  self._resident = ResidentCache.fromNative(store)
  self._reader = CacheFs.fromStore(self._resident)
  return self._reader
end

---@return table<string, unknown>?
function ProductionSession:reader()
  if self._closed then
    return nil
  end
  return self:_refreshReader()
end

-- The epoch generation identity, once the native session publishes it,
-- is the stamp opening-scene manifests carry (the retired writer stamped
-- the job generation on every scene; the movie player requires one
-- common generation across all five). Admission only builds finalize
-- payloads from update(), which stamps before submitting demand.
---@param identity table<string, unknown>?
function ProductionSession:_stampGeneration(identity)
  if identity ~= nil and type(identity.generationId) == "string" and self.plan._generationId == nil then
    self.plan._generationId = identity.generationId
  end
end

---@return table<string, unknown>?
function ProductionSession:identity()
  if self._closed then
    return nil
  end
  local status = self.session:status()
  if status == nil then
    return nil
  end
  self:_stampGeneration(status.identity)
  return status.identity
end

function ProductionSession:_failRequest(handle, cause)
  if handle.failure == nil then
    handle.failure = cause
  end
  handle.tickets = {}
end

-- Submit one reference's own plan (recursively submitting its prerequisites
-- first) and return its native ticket, or nil while prerequisites are in
-- flight. A failed prerequisite ticket fails the returned causal chain via
-- the caller's pending poll; here a terminal prerequisite observation is
-- surfaced as the handle failure by the caller through _prerequisiteTickets.
---@param ref table<string, unknown>
---@param urgency string
---@param seen table<string, boolean>
---@return userdata? ticket
---@return table<string, unknown>|string|nil failure
function ProductionSession:_submitRef(ref, urgency, seen)
  local key = refKeyOf(ref)
  if seen[key] then
    return nil, nil
  end
  seen[key] = true
  if self._completedRefs ~= nil and self._completedRefs[key] then
    -- Already completed and pruned: the ticket that settled the ref is
    -- terminal-ready, so dependents reuse it instead of resubmitting
    -- the whole plan (native revalidation of every job per retry).
    if self._completedTickets ~= nil and self._completedTickets[key] ~= nil then
      return self._completedTickets[key], nil
    end
    local cachedJobs = self._requestJobsCache ~= nil and self._requestJobsCache[key] or nil
    local request = nil
    if cachedJobs ~= nil then
      request = { roots = { ref }, jobs = cachedJobs }
    else
      request = self.plan:request(ref.family, ref.selector)
    end
    if request ~= nil then
      return self.session:request(request, urgency), nil
    end
    return nil, nil
  end
  local pending0 = self._prerequisiteTickets[key]
  if pending0 ~= nil and pending0.complete and pending0.ticket ~= nil then
    local observation = self.session:observe(pending0.ticket)
    if observation.state == "failed" or observation.state == "cancelled" then
      return nil, observation.error or ("prerequisite " .. ref.family .. " failed")
    end
    return pending0.ticket, nil
  end
  if self:_adopt(ref) then
    return nil, nil
  end
  local request, prerequisites
  if pending0 ~= nil and pending0.jobs ~= nil then
    request = { jobs = pending0.jobs }
  else
    request, prerequisites = self.plan:request(ref.family, ref.selector)
  end
  if request ~= nil then
    local pending = self._prerequisiteTickets[key]
    if pending ~= nil then
      local observation = self.session:observe(pending.ticket)
      if observation.state == "failed" or observation.state == "cancelled" then
        local failure = observation.error or ("prerequisite " .. ref.family .. " failed")
        return nil, failure
      end
      if pending.complete then
        return pending.ticket, nil
      end
    end
    if not hasBundleMarker(request.jobs) and not finalizeDepsCommitted(self, request.jobs) then
      local tierState = pending ~= nil and pending.tierState or {}
      local ticket, allSubmitted = submitTiered(self, ref, request.jobs, urgency, tierState)
      self._prerequisiteTickets[key] = {
        ticket = ticket ~= nil and ticket or (pending ~= nil and pending.ticket or nil),
        ref = copyRef(ref),
        submitted = {},
        complete = false,
        tierState = tierState,
        -- The job list is static once the source inventory is adopted
        -- (map cells / summary banks expand from it); cache it so
        -- retries and finalize-leaf pruning reuse the same expansion.
        jobs = self.plan.adopted ~= nil and self.plan.adopted["source-plan"] ~= nil and request.jobs or nil,
      }
      if allSubmitted then
        self._prerequisiteTickets[key].complete = true
      end
      return self._prerequisiteTickets[key].ticket, nil
    end
    if not hasBundleMarker(request.jobs) and finalizeDepsCommitted(self, request.jobs) then
      -- Whole-plan fast path: the native scheduler owns the DAG (it
      -- admits a job only once its in-request dependencies succeed and
      -- strips already-committed dependencies at admission), so one
      -- request per root replaces per-job staged submission with its
      -- per-job dependency lookups and per-request native admissions.
      local ticket = self.session:request({ roots = { ref }, jobs = request.jobs }, urgency)
      for _, job in ipairs(request.jobs) do
        if job.finalize ~= nil then
          self.plan:releaseFinalizeConsumers(ref, job.depends or {})
          self.plan:dropFinalizeCache(ref)
        end
      end
      self._prerequisiteTickets[key] = {
        ticket = ticket,
        ref = copyRef(ref),
        submitted = {},
        complete = true,
        jobs = self.plan.adopted ~= nil and self.plan.adopted["source-plan"] ~= nil and request.jobs or nil,
      }
      return ticket, nil
    end
    -- Staged fallback for marker-carrying expansions: the plain
    -- marker job never submits, and every other job submits only
    -- once its dependencies are lookup-ready.
    local submitted = pending ~= nil and pending.submitted or {}
    local lastTicket = pending ~= nil and pending.ticket or nil
    local complete = true
    for _, job in ipairs(request.jobs) do
      local jobRef = { family = job.family, selector = job.selector }
      local jobKey = refKeyOf(jobRef)
      if job.bundleMarker then
        complete = false
      elseif not submitted[jobKey] then
        -- Submit only once dependencies are lookup-ready: the native
        -- scheduler does not reschedule a job admitted early.
        local readyNow = true
        for _, dependency in ipairs(job.depends or {}) do
          local lookup = self.session:lookup(dependency)
          if lookup == nil or lookup.state ~= "ready" then
            readyNow = false
            break
          end
        end
        if not readyNow then
          complete = false
        else
          submitted[jobKey] = true
          lastTicket = self.session:request({ roots = { jobRef }, jobs = { job } }, urgency)
          if job.finalize ~= nil then
            self.plan:releaseFinalizeConsumers(ref, job.depends or {})
            self.plan:dropFinalizeCache(ref)
          end
        end
      end
    end
    self._prerequisiteTickets[key] = {
      ticket = lastTicket,
      ref = copyRef(ref),
      submitted = submitted,
      complete = complete,
      -- The job list is static once the source inventory is adopted
      -- (map cells / summary banks expand from it); cache it so retries
      -- do not re-expand the whole plan DAG every update.
      jobs = self.plan.adopted ~= nil and self.plan.adopted["source-plan"] ~= nil and request.jobs or nil,
    }
    return lastTicket, nil
  end
  assert(prerequisites ~= nil and #prerequisites > 0, "production prerequisite request is unresolved: " .. ref.family)
  for _, prerequisite in ipairs(prerequisites) do
    local ticket, failure = self:_submitRef(prerequisite, urgency, seen)
    if failure ~= nil then
      return nil, failure
    end
    if ticket ~= nil then
      local observation = self.session:observe(ticket)
      if observation.state == "failed" or observation.state == "cancelled" then
        return nil, observation.error or ("prerequisite " .. prerequisite.family .. " failed")
      end
    end
    if ticket == nil then
      -- Adopted or still pending: either way the parent plan cannot be
      -- built yet; the next update retries from the adopted state.
      if not self:_adopt(prerequisite) then
        local pending = self._prerequisiteTickets[refKeyOf(prerequisite)]
        if pending ~= nil then
          local observation = self.session:observe(pending.ticket)
          if observation.state == "failed" or observation.state == "cancelled" then
            return nil, observation.error or ("prerequisite " .. prerequisite.family .. " failed")
          end
        end
      end
    else
      local observation = self.session:observe(ticket)
      if observation.state == "failed" or observation.state == "cancelled" then
        return nil, observation.error or ("prerequisite " .. prerequisite.family .. " failed")
      end
    end
  end
  return nil, nil
end

-- Map one logical-closure member (kind/key vocabulary) onto a family
-- request through this coordinator.
---@param kind string
---@param key string
---@param urgency string
---@return table<string, unknown>?
local function memberHandle(self, kind, key, urgency)
  if kind == "map-data" then
    return self:request("map-data", { mapId = tonumber(key) }, urgency)
  elseif kind == "message-bank" then
    return self:request("message-bank", { bankId = tonumber(key) }, urgency)
  elseif kind == "script-member" then
    return self:request("script-member", { memberId = tonumber(key) }, urgency)
  elseif kind == "script-summary" then
    return self:request("script-summary", {}, urgency)
  elseif kind == "audio-catalog" then
    return self:request("audio-catalog", {}, urgency)
  elseif kind == "audio-bank" then
    return self:request("audio-bank", { bankId = tonumber(key) }, urgency)
  end
  return nil
end

-- Expand one logical-field composite once its map-data record and script
-- summary are ready: read the published field record, fold the adopted
-- source inventory's audio bindings, and enroll every closure member.
-- Expansion failures settle the composite with their cause.
---@param handle ProductionSessionRequest
function ProductionSession:_expandLogical(handle)
  if handle.members ~= nil or handle.failure ~= nil then
    return
  end
  if handle.phase1 == nil then
    handle.phase1 = {
      memberHandle(self, "map-data", tostring(handle.mapId), handle.urgency),
      memberHandle(self, "script-summary", "global", handle.urgency),
    }
  end
  local reader = self:reader()
  if reader == nil then
    return
  end
  for _, phaseHandle in ipairs(handle.phase1) do
    if phaseHandle == nil then
      handle.phase1 = nil
      return
    end
    local observation = self:observe(phaseHandle)
    if observation.state == "failed" then
      handle.failure = observation.error
      return
    end
    if observation.state ~= "ready" then
      return
    end
  end
  local adopted = self.plan.adopted
  local sourcePlan = adopted ~= nil and adopted["source-plan"] or nil
  if sourcePlan == nil then
    return
  end
  local mapId = handle.mapId
  assert(mapId ~= nil, "logical field handle carries its map id")
  local ok, membersOrCause = pcall(function()
    local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
    local field = reader:loadLua(FieldMapDataCache.fieldPath(mapId))
    assert(type(field) == "table" and field.mapId == mapId, "logical field record is unavailable")
    local sequences, sequenceBySymbol = {}, {}
    for _, entry in ipairs(sourcePlan.audioSequences) do
      sequences[entry.sequenceId] = { bankId = entry.bankId }
      if entry.symbol ~= nil then
        sequenceBySymbol[entry.symbol] = entry.sequenceId
      end
    end
    local scriptSequences = {}
    local scriptBankId = field.scriptBankId
    if type(scriptBankId) == "number" and scriptBankId % 1 == 0 and scriptBankId >= 0 then
      local ScriptCache = require("libs.assets.src.ScriptCache")
      local active, activeError = ScriptCache.loadActive(reader)
      assert(active ~= nil, tostring(activeError))
      local closure, closureError = ScriptCache.audioSequencesForMember(active.index, math.floor(scriptBankId))
      assert(closure ~= nil, tostring(closureError))
      scriptSequences = closure
    end
    local LogicalFieldPlan = require("romdump.src.build.recipes.support.LogicalFieldPlan")
    return LogicalFieldPlan.members(mapId, field, scriptSequences, {
      sequences = sequences,
      sequenceBySymbol = sequenceBySymbol,
    })
  end)
  if not ok then
    handle.failure = tostring(membersOrCause)
    return
  end
  handle.members = membersOrCause
  handle.memberHandles = {}
  for _, member in ipairs(membersOrCause) do
    local memberReq = memberHandle(self, member.kind, member.key, handle.urgency)
    assert(memberReq ~= nil, "logical field member has no family mapping: " .. tostring(member.kind))
    handle.memberHandles[#handle.memberHandles + 1] = memberReq
  end
end

function ProductionSession:_enrollFieldCells(handle)
  if not handle.needsCells then
    return
  end
  local adopted = self.plan.adopted
  local sourcePlan = adopted ~= nil and adopted["source-plan"] or nil
  if sourcePlan == nil then
    return
  end
  handle.needsCells = false
  for _, group in ipairs(sourcePlan.mapCells) do
    if group.mapId == handle.mapId then
      for _, cell in ipairs(group.cells) do
        handle.handles[#handle.handles + 1] =
          self:request("field-cell", { matrixMemberId = cell.matrixMemberId, index = cell.index }, handle.urgency)
      end
    end
  end
end

---@param handle ProductionSessionRequest
---@return table<string, unknown> observation
function ProductionSession:_pollComposite(handle)
  if handle.failure ~= nil then
    return { state = "failed", error = handle.failure }
  end
  if handle.kind == "logical-field" then
    self:_expandLogical(handle)
    if handle.failure ~= nil then
      return { state = "failed", error = handle.failure }
    end
    if handle.memberHandles == nil then
      return { state = "pending" }
    end
    for _, memberReq in ipairs(handle.memberHandles) do
      local observation = self:observe(memberReq)
      if observation.state == "failed" then
        return { state = "failed", error = observation.error }
      end
      if observation.state ~= "ready" then
        return { state = "pending" }
      end
    end
    return { state = "ready" }
  end
  -- field: logical closure plus visual map and cells.
  self:_enrollFieldCells(handle)
  self:_expandLogical(handle.logical)
  if handle.logical.failure ~= nil then
    return { state = "failed", error = handle.logical.failure }
  end
  for _, subHandle in ipairs(handle.handles) do
    local observation = self:observe(subHandle)
    if observation.state == "failed" then
      return { state = "failed", error = observation.error }
    end
    if observation.state ~= "ready" then
      return { state = "pending" }
    end
  end
  local logicalObservation = self:observe(handle.logical)
  if logicalObservation.state == "failed" then
    return { state = "failed", error = logicalObservation.error }
  end
  if logicalObservation.state ~= "ready" then
    return { state = "pending" }
  end
  return { state = "ready" }
end

---@param mapId integer
---@param urgency string
---@return ProductionSessionRequest
function ProductionSession:requestLogical(mapId, urgency)
  assert(not self._closed and not self._readOnly, "production session is closed or read-only")
  assert(URGENCY_RANK[urgency] ~= nil, "production request requires a known urgency")
  local key = "logical-field:" .. tostring(mapId)
  local existing = self._requests[key]
  if existing ~= nil then
    if URGENCY_RANK[urgency] < URGENCY_RANK[existing.urgency] then
      existing.urgency = urgency
    end
    return existing
  end
  local handle = {
    kind = "logical-field",
    key = key,
    selector = {},
    mapId = mapId,
    urgency = urgency,
    tickets = {},
    failure = nil,
    admitted = false,
  }
  self._requests[key] = handle
  self._composites[#self._composites + 1] = handle
  if URGENCY_RANK[urgency] < URGENCY_RANK.sweep then
    self._lastForegroundAt = nowSeconds()
  end
  return handle
end

---@param mapId integer
---@param urgency string
---@return ProductionSessionRequest
function ProductionSession:requestField(mapId, urgency)
  assert(not self._closed and not self._readOnly, "production session is closed or read-only")
  assert(URGENCY_RANK[urgency] ~= nil, "production request requires a known urgency")
  local key = "field:" .. tostring(mapId)
  local existing = self._requests[key]
  if existing ~= nil then
    if URGENCY_RANK[urgency] < URGENCY_RANK[existing.urgency] then
      existing.urgency = urgency
      existing.logical.urgency = urgency
    end
    return existing
  end
  local handle = {
    kind = "field",
    key = key,
    selector = {},
    mapId = mapId,
    urgency = urgency,
    tickets = {},
    failure = nil,
    admitted = false,
    logical = self:requestLogical(mapId, urgency),
    handles = { self:request("map", { mapId = mapId }, urgency) },
    needsCells = true,
  }
  self._requests[key] = handle
  self._composites[#self._composites + 1] = handle
  self:_enrollFieldCells(handle)
  return handle
end

-- Seal the plan scopes natively unless a restored snapshot already
-- sealed them in this session (warm reopen): resealing conflicts.
---@param scopes PortemonRuntimeScopes
function ProductionSession:_sealScopes(scopes)
  local status = self.session:status()
  if status == nil or status.scopes == nil or status.scopes.sealed ~= true then
    self.session:sealScopes(scopes)
  end
  self._scopes = scopes
  self._scopesSealed = true
end

function ProductionSession:_admitHandle(handle)
  if self._readOnly then
    self:_failRequest(handle, "read-only production session refuses demand")
    return false
  end
  -- Admission re-expands the handle's plan DAG; retrying every update
  -- while prerequisites are unchanged burns the frame re-deriving the
  -- same refusal. A handle becomes retryable again only when a
  -- prerequisite settles or a discovery inventory is adopted.
  local settledNow = self._settledCount or 0
  local retryNow = love.timer.getTime()
  if
    handle._attemptedSettled ~= nil
    and handle._attemptedSettled == settledNow
    and handle._attemptedAt ~= nil
    and retryNow - handle._attemptedAt < 0.25
  then
    -- Direct handle tickets completing do not fire settle events, so a
    -- settle-only gate can starve staged jobs whose dependencies became
    -- ready through direct submission. The time backstop bounds retry
    -- re-expansion while guaranteeing progress.
    return false
  end
  handle._attemptedSettled = settledNow
  handle._attemptedAt = retryNow
  local roots
  if handle.scopeName ~= nil then
    if not self._scopesSealed then
      local scopes, missing = self.plan:scopes()
      if scopes == nil then
        for _, ref in ipairs(missing) do
          local _, failure = self:_submitRef(ref, handle.urgency, {})
          if failure ~= nil then
            self:_failRequest(handle, failure)
            return false
          end
        end
        return false
      end
      self:_sealScopes(scopes)
    end
    for _, milestone in ipairs(self._scopes.milestones) do
      if milestone.name == handle.scopeName then
        roots = milestone.roots
        break
      end
    end
    assert(roots ~= nil, "unknown production milestone scope: " .. tostring(handle.scopeName))
  else
    roots = { self.plan:reference(handle.kind, handle.selector) }
  end

  local tickets = handle.tickets or {}
  for _, root in ipairs(roots) do
    local ref = copyRef(root)
    -- Already committed with no projection to adopt: still submit so the
    -- native ticket vouches for readiness on this selection.
    self:_adopt(ref)
    local rootKey = refKeyOf(ref)
    local cachedJobs = self._requestJobsCache ~= nil and self._requestJobsCache[rootKey] or nil
    local request, prerequisites
    if cachedJobs ~= nil then
      request = { jobs = cachedJobs }
    else
      request, prerequisites = self.plan:request(ref.family, ref.selector)
      if request ~= nil and self.plan.adopted ~= nil and self.plan.adopted["source-plan"] ~= nil then
        -- Job lists are static once the source inventory is adopted;
        -- cache per root so admission retries do not re-expand the
        -- whole plan DAG for every unsettled handle on every settle.
        if self._requestJobsCache == nil then
          self._requestJobsCache = {}
        end
        self._requestJobsCache[rootKey] = request.jobs
      end
    end
    if request == nil then
      for _, prerequisite in ipairs(prerequisites) do
        local _, failure = self:_submitRef(prerequisite, handle.urgency, {})
        if failure ~= nil then
          self:_failRequest(handle, failure)
          return false
        end
      end
      return false
    end
    if not hasBundleMarker(request.jobs) and finalizeDepsCommitted(self, request.jobs) then
      -- Whole-plan fast path: the native scheduler owns the DAG (it
      -- admits a job only once its in-request dependencies succeed and
      -- strips already-committed dependencies at admission), so one
      -- request per root replaces per-job staged submission with its
      -- per-job dependency lookups and per-request native admissions.
      -- The root ticket is cached on the handle: milestone retries
      -- must not resubmit roots admitted by earlier attempts.
      if handle._rootTickets == nil then
        handle._rootTickets = {}
      end
      if handle._rootTickets[rootKey] == nil then
        handle._rootTickets[rootKey] = self.session:request({ roots = { ref }, jobs = request.jobs }, handle.urgency)
        tickets[#tickets + 1] = handle._rootTickets[rootKey]
      end
      for _, job in ipairs(request.jobs) do
        if job.finalize ~= nil then
          self.plan:releaseFinalizeConsumers(ref, job.depends or {})
          self.plan:dropFinalizeCache(ref)
        end
      end
    elseif not hasBundleMarker(request.jobs) then
      -- Tiered whole-plan: plain jobs submit once whole-plan, then
      -- each batch of finalize jobs whose dependencies have committed
      -- submits whole-plan; admission completes when the root
      -- finalizer has submitted.
      if handle._tierState == nil then
        handle._tierState = {}
      end
      local tierState = handle._tierState[rootKey]
      if tierState == nil then
        tierState = {}
        handle._tierState[rootKey] = tierState
      end
      local tierTicket, allSubmitted = submitTiered(self, ref, request.jobs, handle.urgency, tierState)
      if tierTicket ~= nil then
        tickets[#tickets + 1] = tierTicket
      end
      handle.tickets = tickets
      -- An unadmitted handle's observe() stays pending without
      -- consulting its tickets, so a native tier failure must surface
      -- here instead of pumping forever behind the retry backstop.
      for _, ticket in ipairs(tickets) do
        local observation = self.session:observe(ticket)
        if observation.state == "failed" or observation.state == "cancelled" then
          self:_failRequest(handle, observation.error or "production tier failed")
          return false
        end
      end
      if not allSubmitted then
        return false
      end
    else
      -- Staged admission: the native owner requires every job's
      -- dependencies to be committed facts before admission, so a plan
      -- carrying nested finalizers (for example battle-scene over
      -- battle-presentation) submits in dependency order across updates
      -- instead of one whole-plan request.
      if handle._submittedJobs == nil then
        handle._submittedJobs = {}
      end
      -- Rebuilt from this expansion on every attempt: retaining the
      -- previous attempt's deferred list would re-append the same
      -- unsubmitted jobs each retry and grow without bound.
      handle._deferredJobs = {}
      for _, job in ipairs(request.jobs) do
        local jobRef = { family = job.family, selector = job.selector }
        local jobKey = refKeyOf(jobRef)
        if job.bundleMarker then
          -- Nested bundle marker: the finalize variant (same ref) is
          -- submitted once its leaves are adopted; never submit plain.
        elseif not handle._submittedJobs[jobKey] then
          local deferred = false
          for _, dependency in ipairs(job.depends or {}) do
            local lookup = self.session:lookup(dependency)
            if lookup == nil or lookup.state ~= "ready" then
              deferred = true
              break
            end
          end
          if deferred then
            handle._deferredJobs[#handle._deferredJobs + 1] = job
          else
            handle._submittedJobs[jobKey] = true
            tickets[#tickets + 1] = self.session:request({ roots = { jobRef }, jobs = { job } }, handle.urgency)
            if job.finalize ~= nil then
              self.plan:releaseFinalizeConsumers(ref, job.depends or {})
              self.plan:dropFinalizeCache(ref)
            end
          end
        end
      end
      if #handle._deferredJobs > 0 then
        -- Retry deferred jobs next update; submitted tickets
        -- ride along in handle.tickets meanwhile.
        local retryJobs = {}
        for _, job in ipairs(handle._deferredJobs) do
          local jobRef = { family = job.family, selector = job.selector }
          if not handle._submittedJobs[refKeyOf(jobRef)] then
            local readyNow = true
            for _, dependency in ipairs(job.depends or {}) do
              local lookup = self.session:lookup(dependency)
              if lookup == nil or lookup.state ~= "ready" then
                readyNow = false
                break
              end
            end
            if readyNow then
              handle._submittedJobs[refKeyOf(jobRef)] = true
              tickets[#tickets + 1] = self.session:request({ roots = { jobRef }, jobs = { job } }, handle.urgency)
              if job.finalize ~= nil then
                self.plan:releaseFinalizeConsumers(ref, job.depends or {})
                self.plan:dropFinalizeCache(ref)
              end
            else
              retryJobs[#retryJobs + 1] = job
            end
          end
        end
        handle._deferredJobs = retryJobs
        handle.tickets = tickets
        if #retryJobs > 0 then
          return false
        end
      end
    end
  end
  handle.tickets = tickets
  handle.admitted = true
  return true
end

---@param kind string "milestone" or a production family name
---@param key string|table<string, unknown> scope name for milestones, selector otherwise
---@param urgency string "required"|"near"|"sweep"
---@return ProductionSessionRequest?
function ProductionSession:request(kind, key, urgency)
  if self._closed or self._readOnly then
    return nil
  end
  assert(type(kind) == "string" and kind ~= "", "production request requires its kind")
  assert(URGENCY_RANK[urgency] ~= nil, "production request requires a known urgency")
  local dedupeKey, selector, scopeName
  if kind == "milestone" then
    assert(type(key) == "string" and key ~= "", "milestone production request requires its scope name")
    scopeName = key
    selector = {}
    dedupeKey = "milestone|" .. key
  else
    if key == nil then
      selector = {}
    elseif type(key) == "table" then
      selector = {}
      for field, value in pairs(key) do
        selector[field] = value
      end
    else
      Errors.raise("PRODUCTION_SELECTOR_REQUIRED", "production family request requires its selector record", {})
    end
    -- Validate through the plan owner before registering interest.
    self.plan:reference(kind, selector)
    dedupeKey = kind .. "|" .. selectorKeyOf(selector)
  end
  local existing = self._requests[dedupeKey]
  if existing ~= nil then
    if URGENCY_RANK[urgency] < URGENCY_RANK[existing.urgency] then
      existing.urgency = urgency
      if existing.admitted and #existing.tickets > 0 then
        -- Native re-request at the stronger urgency promotes the same
        -- work; the returned tickets stay the caller's observation seam.
        local roots = {}
        if existing.scopeName ~= nil then
          local scopes = self._scopes
          if scopes ~= nil then
            for _, milestone in ipairs(scopes.milestones) do
              if milestone.name == existing.scopeName then
                roots = milestone.roots
              end
            end
          end
        else
          roots = { self.plan:reference(existing.kind, existing.selector) }
        end
        for _, root in ipairs(roots) do
          local request = self.plan:request(root.family, root.selector)
          if request ~= nil then
            self.session:request(request, urgency)
          end
        end
      else
        if existing.failure == nil then
          local queued = false
          for _, pending in ipairs(self._pending) do
            if pending == existing then
              queued = true
            end
          end
          if not queued then
            self._pending[#self._pending + 1] = existing
          end
        end
      end
    end
    return existing
  end
  local handle = {
    kind = kind,
    key = dedupeKey,
    selector = selector,
    scopeName = scopeName,
    urgency = urgency,
    tickets = {},
    failure = nil,
    admitted = false,
  }
  self._requests[dedupeKey] = handle
  self._pending[#self._pending + 1] = handle
  if URGENCY_RANK[urgency] < URGENCY_RANK.sweep then
    self._lastForegroundAt = nowSeconds()
  end
  return handle
end

---@param handle ProductionSessionRequest
---@return table<string, unknown> observation { state, error?, metadata? }
function ProductionSession:observe(handle)
  if type(handle) ~= "table" or self._closed then
    return { state = "pending" }
  end
  if handle.failure ~= nil then
    return { state = "failed", error = handle.failure }
  end
  if handle.kind == "logical-field" or handle.kind == "field" then
    return self:_pollComposite(handle)
  end
  if handle._ready then
    return { state = "ready", metadata = handle._readyMetadata }
  end
  if not handle.admitted then
    return { state = "pending" }
  end
  -- Single scan: ready tickets are dropped as they settle so a handle
  -- with thousands of job tickets neither retains them nor re-observes
  -- settled tickets on every poll. Readiness is terminal and cached.
  local metadata = nil
  local remaining = {}
  for _, ticket in ipairs(handle.tickets) do
    local observation = self.session:observe(ticket)
    if observation.state == "failed" or observation.state == "cancelled" then
      return { state = "failed", error = observation.error }
    end
    if observation.state == "ready" then
      if metadata == nil then
        metadata = observation.metadata
      end
    else
      remaining[#remaining + 1] = ticket
    end
  end
  handle.tickets = remaining
  if #remaining == 0 then
    handle._ready = true
    handle._readyMetadata = metadata
    return { state = "ready", metadata = metadata }
  end
  return { state = "pending" }
end

function ProductionSession:enableSweep()
  if self._closed or self._readOnly then
    return
  end
  self._sweepEnabled = true
end

function ProductionSession:_adoptDiscovery()
  for _, family in ipairs({ "source-plan", "mon-layout" }) do
    local ref = self.plan:reference(family)
    -- Already adopted inventories stay adopted; lookup stays read-only
    -- and equal metadata re-adoption is idempotent in the plan.
    local adopted = self.plan.adopted ~= nil and self.plan.adopted[family] ~= nil
    if not adopted and self:_adopt(ref) then
      self._settledCount = (self._settledCount or 0) + 1
    end
  end
end

-- A settled bundle root's finalize job already captured every leaf
-- payload it reads, so those results prune to presence markers here
-- instead of retaining payloads for the rest of the preparation.
local function pruneFinalizeLeaves(self, pending)
  if pending.jobs == nil then
    return
  end
  for _, job in ipairs(pending.jobs) do
    if job.finalize ~= nil then
      for _, dependency in ipairs(job.depends or {}) do
        self.plan:pruneAdoptedResult(dependency, true)
      end
    end
  end
end

-- Periodically return allocator arenas to the OS: long preparations
-- churn large transient plan tables, and without a full collection plus
-- trim the process RSS stays at its burst high-water mark.
local function trimAllocatorAfterSettles(self)
  local settled = self._settledCount or 0
  if settled - (self._lastTrimSettled or 0) < 16 then
    return
  end
  self._lastTrimSettled = settled
  collectgarbage("collect")
  local ok, ffi = pcall(require, "ffi")
  if ok and ffi ~= nil then
    pcall(function()
      ffi.cdef("int malloc_trim(size_t pad);")
      ffi.C.malloc_trim(0)
    end)
  end
end

function ProductionSession:_pollPrerequisites()
  for key, pending in pairs(self._prerequisiteTickets) do
    local observation = self.session:observe(pending.ticket)
    if observation.state == "ready" and not pending._readyCounted then
      -- A ready ticket unblocks retries even before adoption succeeds
      -- (bundle finalize jobs submit only after their leaves commit):
      -- dependents must re-run admission to submit the next stage.
      pending._readyCounted = true
      self._settledCount = (self._settledCount or 0) + 1
    end
    if (observation.state == "failed" or observation.state == "cancelled") and not pending._failureCounted then
      -- A terminal prerequisite unblocks dependent retries so they can
      -- consume the causal failure instead of waiting forever.
      pending._failureCounted = true
      self._settledCount = (self._settledCount or 0) + 1
    end
    if observation.state == "ready" and self:_adopt(pending.ref) then
      -- Only a successfully adopted ref settles the pending entry: a
      -- ready ticket for the last submitted job does not imply the
      -- ref fact exists while staged jobs remain deferred, and
      -- clearing here would discard the submitted-job set.
      self._prerequisiteTickets[key] = nil
      self.plan:pruneAdoptedResult(pending.ref)
      pruneFinalizeLeaves(self, pending)
      if self._completedRefs == nil then
        self._completedRefs = {}
        self._completedTickets = {}
      end
      self._completedRefs[key] = true
      self._completedTickets[key] = pending.ticket
      -- The jobs cache only serves admission retries; retaining every
      -- settled root's expansion (mon-summary alone is ~5k jobs) for
      -- the whole preparation is pure arena retention.
      if self._requestJobsCache ~= nil then
        self._requestJobsCache[key] = nil
      end
      self._settledCount = (self._settledCount or 0) + 1
    elseif observation.state == "ready" and pending.complete then
      -- Non-metadata refs (plain jobs) never adopt a projection, so
      -- their entries would otherwise retain tickets and submitted-job
      -- sets for the whole preparation. Once every job is submitted and
      -- the last ticket reports ready, drop the entry and remember only
      -- the compact completion marker plus that settled ticket.
      self._prerequisiteTickets[key] = nil
      pruneFinalizeLeaves(self, pending)
      if self._completedRefs == nil then
        self._completedRefs = {}
        self._completedTickets = {}
      end
      self._completedRefs[key] = true
      self._completedTickets[key] = pending.ticket
      -- The jobs cache only serves admission retries; retaining every
      -- settled root's expansion (mon-summary alone is ~5k jobs) for
      -- the whole preparation is pure arena retention.
      if self._requestJobsCache ~= nil then
        self._requestJobsCache[key] = nil
      end
      self._settledCount = (self._settledCount or 0) + 1
    end
    -- Failed prerequisite tickets stay until their dependents consume the
    -- causal failure in _submitRef/_admitHandle on the next admission pass;
    -- clearing here would lose the cause.
  end
  trimAllocatorAfterSettles(self)
end

function ProductionSession:_feedSweep(now)
  -- An exhausted plan cursor still drains the retained buffer: the final
  -- fill sets _sweepExhausted while its window remainder is unsubmitted.
  if not self._sweepEnabled or self._readOnly or (self._sweepExhausted and #self._sweepBuffer == 0) then
    return
  end
  if now - self._lastForegroundAt < SWEEP_QUIET_SECONDS then
    return
  end
  while #self._sweepBuffer < SWEEP_LOOKAHEAD and not self._sweepExhausted do
    local request, state = self.plan:nextSweep()
    if state == "done" or request == nil then
      if state == "done" then
        self._sweepExhausted = true
      end
      break
    end
    self._sweepBuffer[#self._sweepBuffer + 1] = request
  end
  local reorder = math.min(SWEEP_REORDER, #self._sweepBuffer)
  local window = {}
  for index = 1, reorder do
    window[index] = self._sweepBuffer[index]
  end
  -- Availability reorder inside the bounded window: roots whose facts are
  -- already committed settle without new native work; the rest submit in
  -- plan order. Submitted sweep tickets are dropped after admission.
  for _ = 1, reorder do
    local chosen = 1
    for index = 2, #window do
      local candidate = window[index].roots and window[index].roots[1]
      local current = window[chosen].roots and window[chosen].roots[1]
      if candidate ~= nil and current ~= nil then
        local candidateLookup = self.session:lookup(candidate)
        local currentLookup = self.session:lookup(current)
        if candidateLookup.state == "ready" and currentLookup.state ~= "ready" then
          chosen = index
        end
      end
    end
    local request = table.remove(window, chosen)
    self.session:request(request, "sweep")
  end
  -- Shift the buffer by the submitted window: the unsubmitted remainder
  -- (window tail plus lookahead beyond it) stays buffered for the next
  -- feed, and the monotonic plan cursor is never re-asked for roots
  -- already submitted here.
  local remaining = #self._sweepBuffer - reorder
  for index = 1, remaining do
    self._sweepBuffer[index] = self._sweepBuffer[reorder + index]
  end
  for index = #self._sweepBuffer, remaining + 1, -1 do
    self._sweepBuffer[index] = nil
  end
end

---@param now number seconds on the caller's clock
---@param loading boolean loader presentation owns the frame
function ProductionSession:update(now, loading)
  if self._closed then
    return
  end
  if type(now) ~= "number" then
    now = nowSeconds()
  end
  local status = self.session:status()
  if status ~= nil then
    self:_stampGeneration(status.identity)
  end
  if status ~= nil and status.state == "failed" and status.error ~= nil then
    for _, handle in pairs(self._requests) do
      if handle.failure == nil and not handle.admitted then
        self:_failRequest(handle, status.error)
      end
    end
  end
  self:_refreshReader()
  self:_adoptDiscovery()
  self:_pollPrerequisites()
  for _, composite in ipairs(self._composites) do
    if composite.kind == "field" then
      self:_enrollFieldCells(composite)
      self:_expandLogical(composite.logical)
    else
      self:_expandLogical(composite)
    end
  end
  -- Demand-driven source acquisition gate: while the bound selection's
  -- source is unchecked or checking, admission waits instead of
  -- submitting source-needing work the native owner would fail
  -- immediately. Registering the check lets the native owner open the
  -- bound source after hydration; a warm complete selection answers
  -- not_needed and opens nothing, and a failed check lets admission
  -- proceed so committed work still reads ready and new work fails
  -- with its causal source error.
  local sourceGateOpen = true
  if not self._readOnly and (#self._pending > 0 or self._sweepEnabled) then
    local current = self.session:status()
    if current == nil or current.state ~= "active" then
      -- Native lookup/request/seal all refuse while hydration is
      -- pending; admission waits for the active transition.
      sourceGateOpen = false
    elseif current.source ~= nil then
      if current.source.state == "unchecked" then
        self.session:checkBootSource()
        sourceGateOpen = false
      elseif current.source.state == "checking" then
        sourceGateOpen = false
      end
    end
  end
  if not self._readOnly and sourceGateOpen then
    -- Seal the frozen scopes once both inventories are adopted.
    if not self._scopesSealed then
      local scopes = self.plan:scopes()
      if scopes ~= nil then
        self:_sealScopes(scopes)
      end
    end
    local budget = loading == true and LOADING_ADMISSION or ORDINARY_ADMISSION
    local admitted = 0
    local index = 1
    while index <= #self._pending and admitted < budget do
      local handle = self._pending[index]
      if handle.failure ~= nil or handle.admitted then
        table.remove(self._pending, index)
      else
        if self:_admitHandle(handle) then
          admitted = admitted + 1
          table.remove(self._pending, index)
        else
          index = index + 1
        end
      end
    end
    self:_feedSweep(now)
  end
end

-- Revoke this selection: pending semantic interests drop, the reader
-- facade closes for new lookups, and the native session retires. The
-- physical barrier is returned so callers retaining it can observe
-- settlement; repeated closes return the same barrier.
---@return userdata barrier
function ProductionSession:close()
  if self._closed then
    return self._barrier
  end
  self._closed = true
  self._pending = {}
  self._composites = {}
  self._requests = {}
  self._prerequisiteTickets = {}
  self._sweepBuffer = {}
  if self._resident ~= nil then
    self._resident:close()
    self._resident = nil
    self._reader = nil
  end
  self._barrier = self.session:retire()
  return self._barrier
end

return ProductionSession
