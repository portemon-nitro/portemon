-- One Lua coordinator joining the frozen production plan to a native
-- session: it adopts restored discovery through read-only lookups, admits
-- every semantic root (foreground demand, milestones, prerequisites, and
-- the authorized sweep) through one budgeted continuation, debounces
-- dirty snapshot flushes for interactive sessions, and exposes the
-- native store as the existing reader. All execution, fact, and
-- readiness truth stays native; this owner keeps only compact admission
-- state (root interests, their tickets, and the sweep lookahead), never
-- a fact or byte map.

local CacheFs = require("libs.storage.src.CacheFs")
local Errors = require("libs.errors.src.Errors")
local ProductionPlan = require("romdump.src.build.ProductionPlan")
local ResidentCache = require("libs.storage.src.ResidentCache")

local ProductionSession = {}
ProductionSession.__index = ProductionSession

local ORDINARY_ADMISSION = 8
local LOADING_ADMISSION = 32
local SWEEP_LOOKAHEAD = 64
local SWEEP_QUIET_SECONDS = 1.0
local FLUSH_QUIET_SECONDS = 2.0
local FLUSH_MAX_RETRIES = 5
local FLUSH_RETRY_CAP_SECONDS = 60.0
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

local function copyRef(ref)
  local selector = {}
  for field, value in pairs(ref.selector) do
    selector[field] = value
  end
  return { family = ref.family, selector = selector }
end

---@class ProductionSession
---@field _mode string coordinator mode: interactive sessions debounce-flush, batch sessions never do
---@field session PortemonRuntimeSession the owned native production session
---@field plan table<string, unknown> the Lua production plan (scopes, requests, adoption)
---@field reader fun(self: ProductionSession): table<string, unknown>?
---@field identity fun(self: ProductionSession): table<string, unknown>?
---@field requestLogical fun(self: ProductionSession, mapId: integer, urgency: string): ProductionSessionRequest
---@field requestField fun(self: ProductionSession, mapId: integer, urgency: string): ProductionSessionRequest
---@field request fun(self: ProductionSession, kind: string, key: string|table<string, unknown>, urgency: string): ProductionSessionRequest?
---@field observe fun(self: ProductionSession, handle: ProductionSessionRequest): table<string, unknown>
---@field enableSweep fun(self: ProductionSession)
---@field sweepFailure fun(self: ProductionSession): table<string, unknown>|string|nil
---@field flushFailure fun(self: ProductionSession): table<string, unknown>|string|nil
---@field failedRoots fun(self: ProductionSession): table<string, unknown>[]
---@field sweepSettled fun(self: ProductionSession): boolean
---@field update fun(self: ProductionSession, now: number, loading: boolean)
---@field close fun(self: ProductionSession): userdata

---@class ProductionSessionRootState
---@field ref table<string, unknown> semantic root reference
---@field key string root dedupe key
---@field urgency string strongest urgency enrolled for this root
---@field tickets userdata[] native tickets submitted for this root, dropped as they settle
---@field submittedJobs table<string, table<string, unknown>> native-submitted job refs by key for this root
---@field rootTicket userdata? ticket carrying this root, once submitted
---@field done boolean root fact committed and adopted
---@field failure table<string, unknown>|string|nil causal failure, retained for dependents
---@field metadata table<string, unknown>? never retained at rest; committed metadata is fetched on explicit observation
---@field _attemptedSettled integer?
---@field _attemptedAt number?

---@class ProductionSessionRequest
---@field members table<string, unknown>[]? logical-expansion member refs once expanded
---@field memberHandles ProductionSessionRequest[]? handles admitted for the logical members
---@field phase1 ProductionSessionRequest[]? prerequisite expansion handles
---@field mapId integer? map identity for field/logical composite kinds
---@field needsCells boolean? whether field cells still need enrolling
---@field handles ProductionSessionRequest[] sub-handles of a field composite
---@field logical ProductionSessionRequest? logical sub-handle of a field composite
---@field _ready boolean? terminal readiness latch for composite handles
---@field _readyMetadata table<string, unknown>? readiness projection for composite handles
---@field kind string
---@field key string semantic dedupe key
---@field selector table<string, unknown>
---@field scopeName string? milestone scope when kind is "milestone"
---@field urgency string strongest registered urgency
---@field tickets userdata[] legacy ticket list, kept empty for composite compatibility
---@field failure table<string, unknown>|string|nil causal prerequisite failure
---@field admitted boolean
---@field _queued boolean? whether the handle sits in an urgency queue
---@field _queuedUrgency string? urgency class queue the handle sits in
---@field _rootRefs table<string, unknown>[]? resolved semantic roots

-- One admission continuation for every semantic root: foreground
-- demand, milestone roots, prerequisites, and sweep roots all enroll
-- through _admitRoot, which either submits a valid native request
-- (plain jobs plus finalize jobs whose dependencies are committed) or
-- recursively enrolls the unresolved semantic prerequisites and
-- defers the rest. Marker pseudo-jobs are never submitted or cached:
-- a marker job's own ref is enrolled as a prerequisite root, and the
-- expansion is rebuilt on a later attempt once its leaves commit.
-- Native owns executable DAG readiness between submitted jobs; this
-- coordinator owns only root interests, their tickets, and failures.

---@param ref table<string, unknown>
---@return boolean committed
function ProductionSession:_committed(ref)
  if DISCOVERY_FAMILIES[ref.family] then
    if self.plan.adopted ~= nil and self.plan.adopted[ref.family] ~= nil then
      return true
    end
    return self:_adopt(ref)
  end
  if self.plan:hasAdoptedResult(ref) then
    return true
  end
  -- Presence only: readiness polls must not decode and copy the
  -- full metadata projection into Lua for every root. Adoption
  -- into the plan still happens on the settlement and discovery
  -- paths that call _adopt directly; the store refuses a second
  -- result for the same job, so no conflict check is lost here.
  if type(self.session.committed) == "function" then
    return self.session:committed(ref) == true
  end
  return self:_adopt(ref)
end

---@param ref table<string, unknown>
---@return ProductionSessionRootState
function ProductionSession:_rootState(ref)
  if self._roots == nil then
    self._roots = {}
  end
  local key = refKeyOf(ref)
  local state = self._roots[key]
  if state == nil then
    state = {
      ref = copyRef(ref),
      key = key,
      urgency = "sweep",
      tickets = {},
      submittedJobs = {},
      rootTicket = nil,
      done = false,
      failure = nil,
      metadata = nil,
    }
    self._roots[key] = state
    if self._activeRoots == nil then
      self._activeRoots = {}
    end
    self._activeRoots[key] = state
  end
  return state
end

-- Retire a settled root from the active polling set and release its
-- sweep in-flight slot. Settled roots keep only their minimal
-- terminal state (done/failure): the ticket's metadata projection
-- is dropped here, and explicit observation fetches the committed
-- metadata from the native owner instead. Native tickets are
-- dropped so their records are freed unless an outside holder
-- owns them.
---@param state ProductionSessionRootState
function ProductionSession:_deactivateRoot(state)
  state.rootTicket = nil
  state.tickets = {}
  state.submittedJobs = {}
  state.metadata = nil
  if self._activeRoots ~= nil then
    self._activeRoots[state.key] = nil
  end
  if self._sweepInFlight ~= nil and self._sweepInFlight[state.key] then
    self._sweepInFlight[state.key] = nil
    self._sweepInFlightCount = (self._sweepInFlightCount or 1) - 1
  end
end

-- Pending admission is urgency-ordered with fair rotation inside
-- each class: a visited-but-unadmitted handle rejoins the tail of
-- its class, so backoff-stuck handles cannot pin the head of the
-- queue ahead of required work enrolled (or promoted) behind them.
local PENDING_URGENCIES = { "required", "near", "sweep" }

---@param urgency string
---@return table<string, unknown>[] queue
function ProductionSession:_pendingQueue(urgency)
  if self._pendingByUrgency == nil then
    self._pendingByUrgency = {}
  end
  local queue = self._pendingByUrgency[urgency]
  if queue == nil then
    queue = {}
    self._pendingByUrgency[urgency] = queue
  end
  return queue
end

---@param handle ProductionSessionRequest
function ProductionSession:_enqueuePending(handle)
  if handle._queued or handle.admitted or handle.failure ~= nil then
    return
  end
  local queue = self:_pendingQueue(handle.urgency)
  queue[#queue + 1] = handle
  handle._queued = true
  handle._queuedUrgency = handle.urgency
end

---@param handle ProductionSessionRequest
function ProductionSession:_removePending(handle)
  if not handle._queued then
    return
  end
  local queue = self:_pendingQueue(handle._queuedUrgency)
  for index, queued in ipairs(queue) do
    if queued == handle then
      table.remove(queue, index)
      break
    end
  end
  handle._queued = false
  handle._queuedUrgency = nil
end

---@return boolean
function ProductionSession:_hasPending()
  if self._pendingByUrgency == nil then
    return false
  end
  for _, urgency in ipairs(PENDING_URGENCIES) do
    if #self:_pendingQueue(urgency) > 0 then
      return true
    end
  end
  return false
end

-- Pop the head of the strongest nonempty urgency class, skipping
-- handles already visited in this pass (rotated to their class tail).
---@param visited table<table<string, unknown>, boolean>
---@return ProductionSessionRequest?
function ProductionSession:_popNextPending(visited)
  for _, urgency in ipairs(PENDING_URGENCIES) do
    local queue = self:_pendingQueue(urgency)
    local scanned = 0
    while #queue > 0 and scanned < #queue do
      local handle = queue[1]
      table.remove(queue, 1)
      handle._queued = false
      handle._queuedUrgency = nil
      if visited[handle] then
        queue[#queue + 1] = handle
        handle._queued = true
        handle._queuedUrgency = urgency
        scanned = scanned + 1
      else
        return handle
      end
    end
  end
  return nil
end

-- Promote every job this root already submitted to the native
-- session at a stronger urgency. Native promotion expands the
-- dependency closure of each promoted root, so prerequisite jobs
-- submitted under this root (or reachable through its definition)
-- escalate without resubmission. Failure surfaces to the caller
-- instead of latching a stronger Lua rank that never took effect.
---@param state ProductionSessionRootState
---@param urgency string
---@return boolean promoted
---@return string? cause
function ProductionSession:_promoteSubmitted(state, urgency)
  local roots = {}
  local seenRefs = {}
  for key, ref in pairs(state.submittedJobs) do
    if type(ref) == "table" and not seenRefs[key] then
      seenRefs[key] = true
      roots[#roots + 1] = copyRef(ref)
    end
  end
  if state.rootTicket ~= nil and not seenRefs[state.key] then
    roots[#roots + 1] = copyRef(state.ref)
  end
  if #roots == 0 then
    return true, nil
  end
  local ok, cause = pcall(function()
    return self.session:request({ roots = roots, jobs = {} }, urgency)
  end)
  if not ok then
    return false, tostring(cause)
  end
  return true, nil
end

---@param state ProductionSessionRootState
---@param cause table<string, unknown>|string causal failure
local function failRoot(self, state, cause)
  state.failure = cause
  self:_deactivateRoot(state)
  self._settledCount = (self._settledCount or 0) + 1
end

-- One plan expansion, guarded: a recipe assertion while planning one
-- asset fails only that asset's root with its cause instead of taking
-- down the whole process through the caller's update loop.
---@param ref table<string, unknown>
---@return table<string, unknown>? request
---@return table<string, unknown>[]? prerequisites
---@return string? planning error text
function ProductionSession:_safePlanRequest(ref)
  local ok, request, prerequisites = pcall(function()
    return self.plan:request(ref.family, ref.selector)
  end)
  if not ok then
    return nil, nil, tostring(request)
  end
  return request, prerequisites, nil
end

-- Expand one root through the plan, admitting named prerequisites when
-- the plan gates on them and re-expanding once when they settle in the
-- same pass. A planning error settles the root failed.
---@param state ProductionSessionRootState
---@param ref table<string, unknown>
---@param budget table<string, integer>
---@param seen table<string, boolean>
---@return table<string, unknown>? request nil while prerequisites are pending
---@return boolean failed true when the root settled failed
function ProductionSession:_expandRequest(state, ref, budget, seen)
  local request, prerequisites, planningError = self:_safePlanRequest(ref)
  if planningError ~= nil then
    failRoot(self, state, planningError)
    return nil, true
  end
  if request ~= nil then
    return request, false
  end
  assert(prerequisites ~= nil, "production request expansion lacks prerequisites")
  for _, prerequisite in ipairs(prerequisites) do
    local outcome = self:_admitRoot(prerequisite, state.urgency, budget, seen)
    if outcome == "failed" then
      local prerequisiteState = self._roots[refKeyOf(prerequisite)]
      failRoot(self, state, prerequisiteState ~= nil and prerequisiteState.failure or "production prerequisite failed")
      return nil, true
    end
  end
  -- Prerequisites that were already restored settle in this same
  -- pass; one immediate re-expansion avoids a wasted round-trip.
  local allCommitted = true
  for _, prerequisite in ipairs(prerequisites) do
    if not self:_committed(prerequisite) then
      allCommitted = false
      break
    end
  end
  if allCommitted and budget.remaining > 0 then
    budget.remaining = budget.remaining - 1
    local expanded, _, reexpandError = self:_safePlanRequest(ref)
    if reexpandError ~= nil then
      failRoot(self, state, reexpandError)
      return nil, true
    end
    request = expanded
  end
  return request, false
end

-- Jobs that must not submit this pass: bundle markers whose bundle has
-- not committed, finalize jobs with an uncommitted dependency, and
-- anything transitively depending on a deferred job (the native owner
-- requires every submitted job's dependencies defined or committed).
---@param jobs table<string, unknown>[]
---@param depCommitted fun(dep: table<string, unknown>): boolean
---@return table<string, boolean> deferred job keys
local function deferredJobKeys(jobs, depCommitted)
  local deferred = {}
  for _, job in ipairs(jobs) do
    local jobKey = refKeyOf({ family = job.family, selector = job.selector })
    if job.bundleMarker then
      -- A marker whose bundle already committed natively is a
      -- satisfied dependency, not an unresolved definition: the
      -- restored fact stands without re-adopting its leaves or
      -- re-finalizing it, so dependents may submit against it.
      if not depCommitted({ family = job.family, selector = job.selector }) then
        deferred[jobKey] = true
      end
    elseif job.finalize ~= nil then
      for _, dependency in ipairs(job.depends or {}) do
        if not depCommitted(dependency) then
          deferred[jobKey] = true
          break
        end
      end
    end
  end
  -- Transitive deferral through a reverse index worklist: each
  -- edge is walked once when its dependency defers, instead of
  -- repeated whole-expansion passes until a fixpoint.
  local dependents = {}
  for _, job in ipairs(jobs) do
    local jobKey = refKeyOf({ family = job.family, selector = job.selector })
    for _, dependency in ipairs(job.depends or {}) do
      local depKey = refKeyOf(dependency)
      local list = dependents[depKey]
      if list == nil then
        list = {}
        dependents[depKey] = list
      end
      list[#list + 1] = jobKey
    end
  end
  local queue = {}
  for jobKey in pairs(deferred) do
    queue[#queue + 1] = jobKey
  end
  local queueIndex = 1
  while queueIndex <= #queue do
    local deferredKey = queue[queueIndex]
    queueIndex = queueIndex + 1
    for _, dependentKey in ipairs(dependents[deferredKey] or {}) do
      if not deferred[dependentKey] then
        deferred[dependentKey] = true
        queue[#queue + 1] = dependentKey
      end
    end
  end
  return deferred
end

-- Admit one semantic root through the single continuation. Returns
-- "submitted" once the root's own job (or its committed fact) is in
-- flight, "pending" while prerequisites are unresolved or the update
-- budget is exhausted, and "failed" with the causal failure latched
-- on the root state. Expansion attempts are budgeted by the caller:
-- each plan expansion consumes one unit, so a pass never walks an
-- unbounded prerequisite graph.
---@param ref table<string, unknown>
---@param urgency string
---@param budget table<string, integer> shared per-update expansion budget
---@param seen table<string, boolean> recursion guard for this chain
---@return string outcome
function ProductionSession:_admitRoot(ref, urgency, budget, seen)
  local state = self:_rootState(ref)
  if state.done then
    return "submitted"
  end
  if state.failure ~= nil then
    return "failed"
  end
  if URGENCY_RANK[urgency] < URGENCY_RANK[state.urgency] then
    state.urgency = urgency
    local promoted, cause = self:_promoteSubmitted(state, urgency)
    if not promoted then
      assert(cause ~= nil, "production promotion failure lacks a cause")
      failRoot(self, state, cause)
      return "failed"
    end
  end
  if state.rootTicket ~= nil then
    return "submitted"
  end
  if seen[state.key] then
    return "pending"
  end
  -- Re-expansion backoff: while nothing has settled and this root was
  -- attempted moments ago, its expansion cannot have changed.
  local now = self._now or nowSeconds()
  if
    state._attemptedSettled ~= nil
    and state._attemptedSettled == (self._settledCount or 0)
    and state._attemptedAt ~= nil
    and now - state._attemptedAt < 0.25
  then
    return "pending"
  end
  if self:_committed(ref) then
    self:_adopt(ref)
    state.done = true
    self:_deactivateRoot(state)
    return "submitted"
  end
  if budget.remaining <= 0 then
    return "pending"
  end
  budget.remaining = budget.remaining - 1
  state._attemptedSettled = self._settledCount or 0
  state._attemptedAt = now
  seen[state.key] = true
  local request, expansionFailed = self:_expandRequest(state, ref, budget, seen)
  if expansionFailed then
    return "failed"
  end
  if request == nil then
    return "pending"
  end
  local committedCache = {}
  local function depCommitted(dep)
    local depKey = refKeyOf(dep)
    local cached = committedCache[depKey]
    if cached == nil then
      cached = self:_committed(dep)
      committedCache[depKey] = cached
    end
    return cached
  end
  -- Enroll every unresolved prerequisite of this expansion: nested
  -- bundle markers (their finalize variant does not exist yet) and
  -- uncommitted finalize dependencies. Each enrolls as its own root
  -- through this same continuation, never as a cached placeholder.
  local function enroll(depRef)
    local outcome = self:_admitRoot(depRef, state.urgency, budget, seen)
    if outcome == "failed" then
      local depState = self._roots[refKeyOf(depRef)]
      failRoot(self, state, depState ~= nil and depState.failure or "production prerequisite failed")
      return false
    end
    return true
  end
  for _, job in ipairs(request.jobs) do
    if job.bundleMarker then
      if not enroll({ family = job.family, selector = job.selector }) then
        return "failed"
      end
    elseif job.finalize ~= nil then
      for _, dependency in ipairs(job.depends or {}) do
        if not depCommitted(dependency) and not enroll(dependency) then
          return "failed"
        end
      end
    end
  end
  local deferred = deferredJobKeys(request.jobs, depCommitted)
  local submitJobs, submitRoots = {}, {}
  local rootInSubmit = false
  for _, job in ipairs(request.jobs) do
    local jobRef = { family = job.family, selector = job.selector }
    local jobKey = refKeyOf(jobRef)
    if
      not deferred[jobKey]
      and not job.bundleMarker
      and not depCommitted(jobRef)
      and not state.submittedJobs[jobKey]
    then
      state.submittedJobs[jobKey] = copyRef(jobRef)
      submitJobs[#submitJobs + 1] = job
      submitRoots[#submitRoots + 1] = copyRef(jobRef)
      if jobKey == state.key then
        rootInSubmit = true
      end
    end
  end
  if #submitJobs > 0 then
    local ticket = self.session:request({ roots = submitRoots, jobs = submitJobs }, state.urgency)
    state.tickets[#state.tickets + 1] = ticket
    if rootInSubmit then
      state.rootTicket = ticket
    end
    for _, job in ipairs(submitJobs) do
      if job.finalize ~= nil then
        local jobRef = { family = job.family, selector = job.selector }
        self.plan:releaseFinalizeConsumers(jobRef, job.depends or {})
        self.plan:dropFinalizeCache(jobRef)
      end
    end
  end
  if state.rootTicket ~= nil then
    return "submitted"
  end
  return "pending"
end

-- Poll every root's tickets: any failed ticket settles its root with
-- that cause regardless of order, ready non-root tickets drop out,
-- and a ready root ticket adopts the root fact and settles the root.
function ProductionSession:_pollRoots()
  if self._activeRoots == nil then
    return
  end
  for _, state in pairs(self._activeRoots) do
    if not state.done and state.failure == nil then
      local index = 1
      while index <= #state.tickets do
        local ticket = state.tickets[index]
        local observation = self.session:observe(ticket)
        if observation.state == "failed" or observation.state == "cancelled" then
          state.failure = observation.error or ("production root " .. state.ref.family .. " failed")
          if self._sweepInFlight ~= nil and self._sweepInFlight[state.key] and self._sweepFailure == nil then
            -- The root left the sweep buffer at submission; its
            -- failure still settles the sweep with its cause.
            self._sweepFailure = state.failure
          end
          self:_deactivateRoot(state)
          self._settledCount = (self._settledCount or 0) + 1
          break
        elseif observation.state == "ready" then
          if ticket == state.rootTicket then
            state.done = true
            self:_deactivateRoot(state)
            self:_adopt(state.ref)
            self._settledCount = (self._settledCount or 0) + 1
            break
          end
          table.remove(state.tickets, index)
        else
          index = index + 1
        end
      end
    end
  end
end

-- Resolve a handle's semantic roots. Milestone roots resolve once the
-- scopes seal; before that the missing discovery inventories enroll
-- as prerequisites of the milestone itself. Returns nil while
-- unresolved (a discovery failure latches on the handle).
---@param handle ProductionSessionRequest
---@param budget table<string, integer>
---@return table<string, unknown>[]? roots
function ProductionSession:_handleRoots(handle, budget)
  if handle.scopeName == nil then
    if handle._rootRefs == nil then
      handle._rootRefs = { self.plan:reference(handle.kind, handle.selector) }
    end
    return handle._rootRefs
  end
  if not self._scopesSealed then
    local scopes, missing = self.plan:scopes()
    if scopes == nil then
      for _, ref in ipairs(missing) do
        local outcome = self:_admitRoot(ref, handle.urgency, budget, {})
        if outcome == "failed" then
          local state = self._roots[refKeyOf(ref)]
          self:_failRequest(handle, state ~= nil and state.failure or "discovery failed")
          return nil
        end
      end
      return nil
    end
    self:_sealScopes(scopes)
  end
  if handle._rootRefs == nil then
    local roots
    for _, milestone in ipairs(self._scopes.milestones) do
      if milestone.name == handle.scopeName then
        roots = milestone.roots
        break
      end
    end
    assert(roots ~= nil, "unknown production milestone scope: " .. tostring(handle.scopeName))
    handle._rootRefs = {}
    for _, root in ipairs(roots) do
      handle._rootRefs[#handle._rootRefs + 1] = copyRef(root)
    end
  end
  return handle._rootRefs
end

---@param handle ProductionSessionRequest
---@param budget table<string, integer>
---@return boolean admitted
function ProductionSession:_admitHandle(handle, budget)
  if self._sessionFailure ~= nil then
    self:_failRequest(handle, self._sessionFailure)
    return false
  end
  if self._readOnly then
    self:_failRequest(handle, "read-only production session refuses demand")
    return false
  end
  local roots = self:_handleRoots(handle, budget)
  if roots == nil then
    return false
  end
  local allSubmitted = true
  for index, ref in ipairs(roots) do
    local outcome = self:_admitRoot(ref, handle.urgency, budget, {})
    if outcome == "failed" then
      local state = self._roots[refKeyOf(ref)]
      self:_failRequest(handle, state ~= nil and state.failure or "production root failed")
      return false
    end
    if outcome ~= "submitted" then
      allSubmitted = false
    end
    if budget.remaining <= 0 and index < #roots then
      allSubmitted = false
      break
    end
  end
  if allSubmitted then
    handle.admitted = true
  end
  return allSubmitted
end

-- Debounced snapshot persistence for interactive sessions: a dirty
-- native revision flushes after a short quiet interval, one write at
-- a time (the native flush dedups in-flight writes), and a revision
-- that advances during the write re-dirties and re-arms on a later
-- update. Gameplay never blocks on the write itself.
function ProductionSession:_maybeFlush(now)
  if self._mode ~= "interactive" then
    -- Batch durability is the batch owner's explicit flush-to-target;
    -- a periodic write here could overlap the batch's settled cut and
    -- let a deduplicating flush report the older revision as success.
    return
  end
  if type(self.session.snapshotStatus) ~= "function" or type(self.session.flush) ~= "function" then
    return
  end
  local snapshot = self.session:snapshotStatus()
  if snapshot == nil then
    return
  end
  if snapshot.state == "dirty" then
    -- New work since the last failure earns a fresh retry budget.
    self._flushAttempts = 0
    self._flushRetryAt = nil
    self._flushFailure = nil
    if self._flushDueAt == nil then
      self._flushDueAt = now + FLUSH_QUIET_SECONDS
    end
    if now >= self._flushDueAt then
      local ok, revision = pcall(function()
        return self.session:flush()
      end)
      if ok and revision ~= nil then
        self._flushDueAt = now + FLUSH_QUIET_SECONDS
      else
        self._flushDueAt = nil
      end
    end
  elseif snapshot.state == "clean" then
    self._flushDueAt = nil
    self._flushAttempts = 0
    self._flushRetryAt = nil
    self._flushFailure = nil
  elseif snapshot.state == "failed" then
    self._flushDueAt = nil
    -- Latch the causal error once; retry the write with growing delay
    -- up to a bound so a transient failure (disk full, AV lock) on the
    -- last flush of a sweep is not silently lost at exit.
    if self._flushFailure == nil then
      self._flushFailure = snapshot.error or "snapshot flush failed"
    end
    local attempts = self._flushAttempts or 0
    if attempts < FLUSH_MAX_RETRIES then
      if self._flushRetryAt == nil then
        local delay = math.min(FLUSH_QUIET_SECONDS * (2 ^ attempts), FLUSH_RETRY_CAP_SECONDS)
        self._flushRetryAt = now + delay
      end
      if now >= self._flushRetryAt then
        self._flushAttempts = attempts + 1
        self._flushRetryAt = nil
        pcall(function()
          return self.session:flush()
        end)
      end
    end
  end
end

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
  assert(producer ~= nil, "production session requires the invocation producer")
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
  local session =
    assert(producer:select(profile, binding, mode, restore), "native producer refused the production selection")
  local function fetchPayload(jobRef)
    local lookup = session:lookup(jobRef)
    if lookup == nil or lookup.state ~= "ready" then
      return nil
    end
    return lookup.metadata
  end
  plan._payloadFetcher = fetchPayload

  local coordinator = setmetatable({
    _mode = mode,
    session = session,
    plan = plan,
    _readOnly = options.readOnly == true,
    _closed = false,
    _reader = nil,
    _resident = nil,
    _requests = {},
    _pendingByUrgency = { required = {}, near = {}, sweep = {} },
    _roots = {},
    _sweepFailure = nil,
    _flushDueAt = nil,
    _flushAttempts = 0,
    _flushRetryAt = nil,
    _flushFailure = nil,
    _now = nil,
    _scopesSealed = false,
    _scopes = nil,
    _sweepEnabled = false,
    _composites = {},
    _activeRoots = {},
    _sweepInFlight = {},
    _sweepInFlightCount = 0,
    _sweepBuffer = {},
    _sweepExhausted = false,
    _settledCount = 0,
    _lastForegroundAt = nowSeconds(),
  }, ProductionSession)
  -- Finalizers that derive manifest facts from a committed raster
  -- (the safari customizer exit mask) read its bytes through the
  -- coordinator's resident reader; metadata projections carry no bytes.
  local function fetchBytes(path)
    local reader = coordinator:_refreshReader()
    if reader == nil or not reader:exists(path, "file") then
      return nil
    end
    return reader:read(path)
  end
  plan._bytesFetcher = fetchBytes
  return coordinator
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
  if handle._ready then
    return { state = "ready" }
  end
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
        handle.failure = observation.error
        return { state = "failed", error = observation.error }
      end
      if observation.state ~= "ready" then
        return { state = "pending" }
      end
    end
    handle._ready = true
    return { state = "ready" }
  end
  -- field: logical closure plus visual map and cells.
  self:_enrollFieldCells(handle)
  self:_expandLogical(handle.logical)
  if handle.logical.failure ~= nil then
    handle.failure = handle.logical.failure
    return { state = "failed", error = handle.logical.failure }
  end
  for _, subHandle in ipairs(handle.handles) do
    local observation = self:observe(subHandle)
    if observation.state == "failed" then
      handle.failure = observation.error
      return { state = "failed", error = observation.error }
    end
    if observation.state ~= "ready" then
      return { state = "pending" }
    end
  end
  local logicalObservation = self:observe(handle.logical)
  if logicalObservation.state == "failed" then
    handle.failure = logicalObservation.error
    return { state = "failed", error = logicalObservation.error }
  end
  if logicalObservation.state ~= "ready" then
    return { state = "pending" }
  end
  handle._ready = true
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
      -- Propagate to every already-enrolled phase/member handle so
      -- their root continuations promote natively; members enrolled
      -- later read the upgraded urgency from this handle.
      local subHandles = {}
      for _, sub in ipairs(existing.phase1 or {}) do
        subHandles[#subHandles + 1] = sub
      end
      for _, sub in ipairs(existing.memberHandles or {}) do
        subHandles[#subHandles + 1] = sub
      end
      for _, sub in ipairs(subHandles) do
        if sub ~= nil and sub.kind ~= nil then
          self:request(sub.kind, sub.selector, urgency)
        end
      end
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
      self:requestLogical(mapId, urgency)
      for _, sub in ipairs(existing.handles) do
        if sub ~= nil and sub.kind ~= nil then
          self:request(sub.kind, sub.selector, urgency)
        end
      end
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
      if existing.admitted then
        -- Promote already-submitted roots natively at the stronger
        -- urgency; roots still admitting pick the urgency up from the
        -- handle when their continuation next expands.
        local roots = existing._rootRefs
        if roots == nil and existing.scopeName == nil then
          roots = { self.plan:reference(existing.kind, existing.selector) }
        end
        if roots ~= nil then
          for _, root in ipairs(roots) do
            local state = self._roots ~= nil and self._roots[refKeyOf(root)] or nil
            if state ~= nil and not state.done and state.failure == nil then
              state.urgency = urgency
              local promoted, cause = self:_promoteSubmitted(state, urgency)
              if not promoted then
                state.failure = cause
                self:_deactivateRoot(state)
                self._settledCount = (self._settledCount or 0) + 1
                if existing.failure == nil then
                  existing.failure = cause
                end
              end
            end
          end
        end
      else
        if existing.failure == nil then
          -- Promotion reprioritizes immediately: the handle moves to
          -- the head of its new, stronger urgency class.
          self:_removePending(existing)
          local queue = self:_pendingQueue(existing.urgency)
          table.insert(queue, 1, existing)
          existing._queued = true
          existing._queuedUrgency = existing.urgency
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
  if scopeName == nil then
    handle._rootRefs = { self.plan:reference(kind, selector) }
  end
  self._requests[dedupeKey] = handle
  self:_enqueuePending(handle)
  if URGENCY_RANK[urgency] < URGENCY_RANK.sweep then
    self._lastForegroundAt = nowSeconds()
  end
  return handle
end

-- Fetch one committed root's metadata from the native owner on
-- explicit observation; settled roots retain no projection.
---@param ref table<string, unknown>
---@return table<string, unknown>?
function ProductionSession:_committedMetadata(ref)
  if self.session == nil or type(self.session.lookup) ~= "function" then
    return nil
  end
  local lookup = self.session:lookup(ref)
  if lookup == nil or lookup.state ~= "ready" then
    return nil
  end
  return lookup.metadata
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
  local roots = handle._rootRefs
  if roots == nil and handle.scopeName == nil and handle.kind ~= nil then
    roots = { self.plan:reference(handle.kind, handle.selector) }
    handle._rootRefs = roots
  end
  if roots == nil then
    return { state = "pending" }
  end
  -- Readiness is the conjunction of the handle's root continuations:
  -- every root must settle, and the first causal root failure settles
  -- the handle with that failure.
  local metadata = nil
  for _, ref in ipairs(roots) do
    local state = self._roots ~= nil and self._roots[refKeyOf(ref)] or nil
    if state ~= nil and state.failure ~= nil then
      handle.failure = state.failure
      return { state = "failed", error = state.failure }
    end
    if state == nil or not state.done then
      return { state = "pending" }
    end
    if metadata == nil then
      metadata = self:_committedMetadata(ref)
    end
  end
  handle._ready = true
  handle._readyMetadata = metadata
  return { state = "ready", metadata = metadata }
end

---@return table<string, unknown>|string|nil failure the first sweep failure, when present
function ProductionSession:sweepFailure()
  return self._sweepFailure
end

---@return table<string, unknown>|string|nil failure the latched snapshot flush failure, when present
function ProductionSession:flushFailure()
  return self._flushFailure
end

-- Every root settled failed with its own cause, in deterministic key
-- order, so builders can list all failures instead of the first.
---@return table<string, unknown>[] failures each {family, selector, failure}
function ProductionSession:failedRoots()
  local failures = {}
  for _, state in pairs(self._roots or {}) do
    if state.failure ~= nil then
      failures[#failures + 1] = {
        family = state.ref.family,
        selector = copyRef(state.ref).selector,
        failure = state.failure,
      }
    end
  end
  table.sort(failures, function(left, right)
    return refKeyOf(left) < refKeyOf(right)
  end)
  return failures
end

-- True once the sweep has enrolled every remaining root and none are
-- buffered or in flight. Keep-going builders wait for this instead of
-- settling on the first failure.
---@return boolean settled
function ProductionSession:sweepSettled()
  return self._sweepExhausted == true and #self._sweepBuffer == 0 and (self._sweepInFlightCount or 0) == 0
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

function ProductionSession:_feedSweep(now, budget)
  if not self._sweepEnabled or self._readOnly then
    return
  end
  if now - self._lastForegroundAt < SWEEP_QUIET_SECONDS then
    return
  end
  if not self._scopesSealed then
    -- Discovery is an explicit prerequisite of sweep enrollment: both
    -- inventories enroll through the same root continuation, and a
    -- discovery failure settles the sweep with its cause instead of
    -- leaving the complete scope pending forever.
    for _, family in ipairs({ "source-plan", "mon-layout" }) do
      local ref = self.plan:reference(family)
      local outcome = self:_admitRoot(ref, "sweep", budget, {})
      if outcome == "failed" and self._sweepFailure == nil then
        local state = self._roots[refKeyOf(ref)]
        self._sweepFailure = state ~= nil and state.failure or "discovery failed"
      end
    end
    return
  end
  -- Refill is capped by roots still in flight (submitted but not
  -- settled), not merely by the unsubmitted buffer: submitted
  -- roots leave the buffer, so a submission-only cap would let
  -- repeated updates fill the native queue far past the lookahead.
  while
    #self._sweepBuffer < SWEEP_LOOKAHEAD
    and (self._sweepInFlightCount or 0) < SWEEP_LOOKAHEAD
    and not self._sweepExhausted
  do
    local ref, state = self.plan:nextSweep()
    if state == "done" then
      self._sweepExhausted = true
      break
    end
    if ref == nil then
      break
    end
    self._sweepBuffer[#self._sweepBuffer + 1] = ref
  end
  -- Buffered roots admit through the same continuation as foreground
  -- demand and leave the buffer only once their root job is submitted;
  -- the root state then tracks completion, so a leaf that commits
  -- later still unblocks its finalizer here.
  local index = 1
  while index <= #self._sweepBuffer and budget.remaining > 0 and (self._sweepInFlightCount or 0) < SWEEP_LOOKAHEAD do
    local ref = self._sweepBuffer[index]
    local outcome = self:_admitRoot(ref, "sweep", budget, {})
    if outcome == "failed" then
      if self._sweepFailure == nil then
        local state = self._roots[refKeyOf(ref)]
        self._sweepFailure = state ~= nil and state.failure or "sweep root failed"
      end
      table.remove(self._sweepBuffer, index)
    elseif outcome == "submitted" then
      local state = self._roots[refKeyOf(ref)]
      if
        state ~= nil
        and not state.done
        and state.failure == nil
        and not (self._sweepInFlight ~= nil and self._sweepInFlight[state.key])
      then
        if self._sweepInFlight == nil then
          self._sweepInFlight = {}
        end
        self._sweepInFlight[state.key] = true
        self._sweepInFlightCount = (self._sweepInFlightCount or 0) + 1
      end
      table.remove(self._sweepBuffer, index)
    else
      index = index + 1
    end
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
  self._now = now
  local status = self.session:status()
  if status ~= nil then
    self:_stampGeneration(status.identity)
  end
  if status ~= nil and status.state == "failed" and status.error ~= nil and self._sessionFailure == nil then
    -- Latch once: handles registered after the failure fail in
    -- _admitHandle from the latched cause, so settled failure does
    -- not rescan every request on every update.
    self._sessionFailure = status.error
    for _, handle in pairs(self._requests) do
      if handle.failure == nil and not handle.admitted then
        self:_failRequest(handle, status.error)
      end
    end
    if self._sweepEnabled and self._sweepFailure == nil then
      self._sweepFailure = status.error
    end
  end
  self:_refreshReader()
  self:_adoptDiscovery()
  self:_pollRoots()
  -- Settled composites leave the active list permanently; the
  -- backwards compaction visits each composite once on its way out
  -- instead of traversing every settled composite every frame.
  for index = #self._composites, 1, -1 do
    local composite = self._composites[index]
    if composite._ready or composite.failure ~= nil then
      table.remove(self._composites, index)
    elseif composite.kind == "field" then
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
  if not self._readOnly and (self:_hasPending() or self._sweepEnabled) then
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
    -- One shared expansion budget per update, charged per plan
    -- expansion (including recursive prerequisites), so a pass is
    -- bounded no matter how many handles or sweep roots are waiting.
    local budget = { remaining = loading == true and LOADING_ADMISSION or ORDINARY_ADMISSION }
    -- Visits are budgeted too: a handle that cannot expand yet
    -- (backoff, unresolved prerequisites) must not let one update
    -- walk the whole pending list for free.
    local visits = budget.remaining
    local visited = {}
    while budget.remaining > 0 and visits > 0 do
      local handle = self:_popNextPending(visited)
      if handle == nil then
        break
      end
      if handle.failure ~= nil or handle.admitted then
        -- Stale queue entry: drop it without charging a visit.
      else
        visited[handle] = true
        visits = visits - 1
        self:_admitHandle(handle, budget)
        if not handle.admitted and handle.failure == nil then
          -- Fair rotation: the unadmitted handle rejoins the tail of
          -- its (possibly upgraded) urgency class.
          self:_enqueuePending(handle)
        end
      end
    end
    -- Required work before sweep: leftover expansion budget is not
    -- spent on sweep roots while required or near handles still
    -- wait for admission.
    if #self:_pendingQueue("required") == 0 and #self:_pendingQueue("near") == 0 then
      self:_feedSweep(now, budget)
    end
    self:_maybeFlush(now)
  end
end

function ProductionSession:close()
  if self._closed then
    return self._barrier
  end
  self._closed = true
  self._pendingByUrgency = { required = {}, near = {}, sweep = {} }
  self._composites = {}
  self._requests = {}
  self._roots = {}
  self._sweepFailure = nil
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
