-- One Lua coordinator joining the production plan to a native session. The
-- native session owns the job graph, scheduling, sweep, source gate and
-- persistence; this owner declares the graph (a demanded root's closure
-- first, then the rest in slices, then seals it), demands roots, builds the
-- finalize payloads the scheduler hands out, and polls once per update.
-- Everything that can run long on the main thread (graph walk, finalizer
-- builds, literal conversion, discovery adoption) is a task in one
-- time-sliced work queue, strongest urgency first.

local Checkpoint = require("romdump.src.build.Checkpoint")
local CacheFs = require("libs.storage.src.CacheFs")
local Errors = require("libs.errors.src.Errors")
local FinalizeReader = require("romdump.src.build.FinalizeReader")
local PlanValidation = require("romdump.src.build.plan.PlanValidation")
local ProductionPlan = require("romdump.src.build.ProductionPlan")
local ResidentCache = require("libs.storage.src.ResidentCache")
local WorkQueue = require("romdump.src.build.WorkQueue")

---@class ProductionSession
---@field session PortemonRuntimeSession the owned native production session
---@field plan ProductionPlanInstance the Lua production plan
---@field _mode string "interactive" sessions debounce-flush and sweep when idle; "batch" sessions never do
---@field _readOnly boolean read-only sessions refuse demand and persist nothing
---@field _closed boolean
---@field _queue WorkQueue time-sliced tasks: graph walks, discovery adoption, finalizer builds
---@field _readerOwner FinalizeReader.Owner
---@field _resident table<string, unknown>? resident view over the native store
---@field _reader table<string, unknown>? generated-file reader over `_resident`
---@field _poll table<string, unknown>? the last native poll
---@field _identity table<string, unknown>? generation identity of the first poll
---@field _failure table<string, unknown>|string|nil terminal native session error
---@field _barrier userdata? native barrier returned by retirement
---@field _graph boolean the native job graph is complete (restored or sealed)
---@field _walking boolean the complete graph walk has begun
---@field _graphScopes PortemonRuntimeScopes? scopes whose complete graph walk starts on the next update
---@field _graphFailure table<string, unknown>|string|nil failure of the complete graph walk
---@field _declared table<string, boolean> jobs declared natively, by reference key
---@field _closures table<string, string> per-root closure state: "declaring" or "declared"
---@field _parked table<string, { resume: fun(), fail: fun(cause: table<string, unknown>|string) }[]> walks waiting for an inventory
---@field _inventoryFailures table<string, table<string, unknown>|string> failed discovery by inventory
---@field _roots table<string, ProductionSessionRoot> demanded roots by reference key
---@field _intake ProductionSessionRoot[] roots enrolled and not yet demanded
---@field _foreground table<string, boolean> player-demanded roots not yet settled
---@field _requests table<string, ProductionSessionRequest> semantic handles by dedupe key
---@field _composites ProductionSessionRequest[] logical-field and field handles still pending
---@field _unresolved ProductionSessionRequest[] milestone handles waiting for an inventory
---@field _building integer finalizer builds handed out and not yet finished
---@field _sweepEnabled boolean
---@field _firstPlayWanted boolean first play awaits sealed scopes
---@field _sweepMode string "off", "paused" or "on", as last told to the native session
---@field _lastForegroundAt number
---@field _flushDueAt number?
---@field _flushAttempts integer
---@field _flushRetryAt number?
---@field _flushFailure table<string, unknown>|string|nil
---@field _audioIndexValue table<string, unknown>? adopted audio sequence index
---@field _scriptSummaryHandle PortemonRuntimeResult? committed script summary result
local ProductionSession = {}
ProductionSession.__index = ProductionSession

-- Time a frame gives the work queue per update; batch sessions run without one.
local BUDGET_ORDINARY_SECONDS = 0.003
local BUDGET_LOADING_SECONDS = 0.012
-- Jobs declared per native call and checkpoint of a graph walk.
local DECLARE_BATCH = 100
-- Node budget of one native literal conversion (a few milliseconds).
local LITERAL_MAX_NODES = 2500
-- Finalizer builds handed out at once: one while idle, more while the
-- player waits, a full batch in batch mode.
local BUILDS_IDLE = 1
local BUILDS_FOREGROUND = 3
local BUILDS_BATCH = 16
local SWEEP_QUIET_SECONDS = 1.0
local FLUSH_QUIET_SECONDS = 2.0
local FLUSH_MAX_RETRIES = 5
local FLUSH_RETRY_CAP_SECONDS = 60.0
local URGENCY_RANK = { required = 0, near = 1, sweep = 2 }
local URGENCY_OF_RANK = { [0] = "required", "near", "sweep" }
local UNDEMANDED_RANK = 3

local DISCOVERY_FAMILIES = { ["source-plan"] = true, ["mon-layout"] = true }

local refKeyOf = PlanValidation.refKey

local function nowSeconds()
  local host = rawget(_G, "love")
  if host ~= nil and host.timer ~= nil and type(host.timer.getTime) == "function" then
    return host.timer.getTime()
  end
  return os.clock()
end

local function selectorKeyOf(selector)
  return refKeyOf({ family = "", selector = selector })
end

local function copyRef(ref)
  return { family = ref.family, selector = PlanValidation.copy(ref.selector) }
end

---@class ProductionSessionRoot
---@field ref table<string, unknown>
---@field rank integer strongest urgency rank demanded so far; 3 until demanded
---@field state string? "ready" or "failed" once settled
---@field failure table<string, unknown>|string|nil

---@class ProductionSessionRequest
---@field kind string family name, "milestone", "field" or "logical-field"
---@field key string semantic dedupe key
---@field selector table<string, unknown>
---@field scopeName string? milestone name when kind is "milestone"
---@field urgency string strongest registered urgency
---@field failure table<string, unknown>|string|nil causal failure
---@field mapId integer? map identity for field/logical composites
---@field _rootRefs table<string, unknown>[]? roots once resolved
---@field _ready boolean? terminal readiness latch
---@field members table<string, unknown>[]? logical-field members once expanded
---@field memberHandles ProductionSessionRequest[]? handles of the logical members
---@field phase1 ProductionSessionRequest[]? handles the logical expansion waits for
---@field expanding boolean? a logical expansion task is queued
---@field needsCells boolean? whether field cells still need enrolling
---@field handles ProductionSessionRequest[]? sub-handles of a field composite
---@field logical ProductionSessionRequest? logical sub-handle of a field composite

-- Settle a root failed with its cause.
---@param root ProductionSessionRoot
---@param cause table<string, unknown>|string
function ProductionSession:_failRoot(root, cause)
  if root.state == nil then
    root.state = "failed"
    root.failure = cause
    self._foreground[refKeyOf(root.ref)] = nil
  end
end

---@param ref table<string, unknown>
---@return ProductionSessionRoot
function ProductionSession:_root(ref)
  local key = refKeyOf(ref)
  local root = self._roots[key]
  if root == nil then
    root = { ref = copyRef(ref), rank = UNDEMANDED_RANK }
    self._roots[key] = root
  end
  return root
end

-- Register interest in a root; the native demand follows on the next
-- update. Stronger urgency promotes, weaker or equal is ignored. Work
-- the coordinator itself needs (`background`) does not count as the
-- player waiting.
---@param ref table<string, unknown>
---@param urgency string
---@param background boolean?
function ProductionSession:_enroll(ref, urgency, background)
  local root = self:_root(ref)
  local rank = URGENCY_RANK[urgency]
  if root.state ~= nil or rank >= root.rank then
    return
  end
  root.rank = rank
  if not background and rank < URGENCY_RANK.sweep then
    self._foreground[refKeyOf(ref)] = true
    self._lastForegroundAt = nowSeconds()
  end
  self._intake[#self._intake + 1] = root
end

---@param root ProductionSessionRoot
function ProductionSession:_demand(root)
  local ok, cause = pcall(self.session.demand, self.session, { root.ref }, URGENCY_OF_RANK[root.rank])
  if not ok then
    self:_failRoot(root, cause or "demand failed")
  end
end

-- Walk `roots`' closure into native declarations as a queued task. A job
-- that needs a discovery inventory parks the walk until it is adopted.
---@param taskKey string
---@param rankOf fun(): integer
---@param roots table<string, unknown>[]
---@param onDone fun()
---@param onFail fun(cause: table<string, unknown>|string)
function ProductionSession:_walk(taskKey, rankOf, roots, onDone, onFail)
  local walker = self.plan:declarations(roots, self._declared)
  local function step()
    while true do
      local batch, state, inventory = walker(DECLARE_BATCH)
      if #batch > 0 then
        self.session:declare(batch)
      end
      if state == "done" then
        return onDone()
      elseif state == "blocked" then
        local function resume()
          self._queue:push(taskKey, rankOf(), step, onFail)
        end
        return self:_park(assert(inventory, "a blocked declaration names its inventory"), rankOf(), resume, onFail)
      end
      Checkpoint.here()
    end
  end
  self._queue:push(taskKey, rankOf(), step, onFail)
end

-- Run `resume` once the inventory is adopted, asking for its discovery now.
---@param name string
---@param rank integer
---@param resume fun()
---@param fail fun(cause: table<string, unknown>|string)
function ProductionSession:_park(name, rank, resume, fail)
  local failure = self._inventoryFailures[name]
  if failure ~= nil then
    fail(failure)
    return
  end
  local parked = self._parked[name]
  if parked == nil then
    parked = {}
    self._parked[name] = parked
  end
  parked[#parked + 1] = { resume = resume, fail = fail }
  self:_needInventory(name, rank)
end

-- Demand a discovery inventory; its settlement queues the adoption. The
-- graph walk asks at sweep rank, but a sweep-urgency job is held until
-- the sweep runs, which needs the graph the inventory is for.
---@param name string
---@param rank integer
function ProductionSession:_needInventory(name, rank)
  if self.plan.adopted[name] == nil then
    local background = rank == URGENCY_RANK.sweep
    self:_enroll(self.plan:reference(name), background and "near" or URGENCY_OF_RANK[rank], background)
  end
end

-- Read an inventory result into the plan. Reads the committed result, so
-- it works on a restored graph with no discovery run.
---@param name string
---@return table<string, unknown>
function ProductionSession:_readInventory(name)
  return assert(self:_adoptCommitted(name), "inventory is not committed: " .. name)
end

-- Adopt an inventory that is committed already, nil when it is not.
---@param name string
---@return table<string, unknown>?
function ProductionSession:_adoptCommitted(name)
  local adopted = self.plan.adopted[name]
  if adopted ~= nil then
    return adopted
  end
  local handle = self.session:result(self.plan:reference(name))
  if handle == nil then
    return nil
  end
  Checkpoint.here()
  self.plan:adopt(name, assert(FinalizeReader.readResult(handle, name), "inventory has no result: " .. name))
  return self.plan.adopted[name]
end

-- A discovery job committed: adopt its inventory, then resume its waiters.
---@param name string
function ProductionSession:_adoptInventory(name)
  self._queue:push("inventory:" .. name, 0, function()
    self:_readInventory(name)
    local parked = self._parked[name] or {}
    self._parked[name] = nil
    for _, waiter in ipairs(parked) do
      waiter.resume()
    end
  end, function(cause)
    self:_failParked(name, cause)
  end)
end

---@param name string
---@param cause table<string, unknown>|string
function ProductionSession:_failParked(name, cause)
  self._inventoryFailures[name] = cause
  local parked = self._parked[name] or {}
  self._parked[name] = nil
  for _, waiter in ipairs(parked) do
    waiter.fail(cause)
  end
end

-- Demand every enrolled root: directly once the graph is known, else after
-- declaring the root's closure.
function ProductionSession:_flushIntake()
  local intake = self._intake
  self._intake = {}
  for _, root in ipairs(intake) do
    local key = refKeyOf(root.ref)
    if root.state == nil then
      local closure = self._closures[key]
      if self._graph or closure == "declared" then
        self:_demand(root)
      elseif closure == nil then
        self._closures[key] = "declaring"
        self:_walk("closure:" .. key, function()
          return root.rank
        end, { root.ref }, function()
          self._closures[key] = "declared"
          if root.state == nil then
            self:_demand(root)
          end
        end, function(cause)
          self:_failRoot(root, cause)
        end)
      else
        self._queue:raise("closure:" .. key, root.rank)
      end
    end
  end
end

-- Convert a record value into native literals piece by piece, so the
-- native payload read of the finalize call stays small.
---@param value unknown
---@return unknown
function ProductionSession:_literal(value)
  if type(value) ~= "table" then
    return value
  end
  local literal = self.session:literal(value, LITERAL_MAX_NODES)
  Checkpoint.here()
  if literal ~= nil then
    return literal
  end
  local pieces = {}
  for key, child in pairs(value) do
    pieces[key] = type(child) == "table" and self:_literal(child) or child
  end
  return pieces
end

---@param ref table<string, unknown>
function ProductionSession:_runBuild(ref)
  local reader = FinalizeReader.new(self.session, self.plan, self._readerOwner)
  local payload = self.plan:finalize(ref, reader)
  for _, record in ipairs(payload.records) do
    record.value = self:_literal(record.value)
  end
  self.session:finalize(ref, payload)
  self._building = self._building - 1
end

-- A finalize build the scheduler handed out: queued behind the player's
-- own work while the player waits.
---@param ref table<string, unknown>
function ProductionSession:_startBuild(ref)
  local rank = next(self._foreground) ~= nil and URGENCY_RANK.near or URGENCY_RANK.sweep
  self._building = self._building + 1
  self._queue:push("build:" .. refKeyOf(ref), rank, function()
    self:_runBuild(ref)
  end, function(cause)
    self._building = self._building - 1
    pcall(self.session.failBuild, self.session, ref, cause)
  end)
end

---@param entry table<string, unknown> a settled root from the poll
function ProductionSession:_settle(entry)
  local root = self:_root(entry)
  self._foreground[refKeyOf(root.ref)] = nil
  if entry.state == "ready" then
    root.state = "ready"
    if DISCOVERY_FAMILIES[entry.family] then
      self:_adoptInventory(entry.family)
    end
  else
    self:_failRoot(root, entry.error)
    if DISCOVERY_FAMILIES[entry.family] then
      self:_failParked(entry.family, entry.error)
    end
  end
end

---@param poll table<string, unknown>
function ProductionSession:_absorb(poll)
  self._poll = poll
  if poll.identity ~= nil then
    self._identity = poll.identity
    self.plan._generationId = poll.identity.generationId
  end
  if poll.state == "failed" and self._failure == nil then
    self._failure = poll.error
  end
  if poll.state ~= "active" then
    return
  end
  if poll.graph then
    self._graph = true
  end
  for _, entry in ipairs(poll.settled or {}) do
    self:_settle(entry)
  end
  for _, build in ipairs(poll.builds or {}) do
    self:_startBuild(build)
  end
end

local function sweepRank()
  return URGENCY_RANK.sweep
end

-- Declare the complete scope in slices, then seal it.
---@param scopes PortemonRuntimeScopes
function ProductionSession:_walkGraph(scopes)
  local function sealed()
    self.session:sealScopes(scopes)
    self._graph = true
  end
  local function failed(cause)
    self._graphFailure = cause
  end
  self:_walk("graph", sweepRank, scopes.complete, sealed, failed)
end

-- Everything the graph needs before its walk: both inventories, then the
-- complete scope declared in slices and sealed.
function ProductionSession:_beginGraph()
  self._walking = true
  local function seal()
    self._graphScopes = assert(self.plan:scopes())
  end
  local pending = 0
  local failure
  local function settled()
    pending = pending - 1
    if pending > 0 then
      return
    end
    if failure ~= nil then
      self._graphFailure = failure
    else
      seal()
    end
  end
  local names = {}
  for _, name in ipairs({ "source-plan", "mon-layout" }) do
    if self.plan.adopted[name] == nil then
      names[#names + 1] = name
    end
  end
  pending = #names
  if pending == 0 then
    return seal()
  end
  for _, name in ipairs(names) do
    self:_park(name, URGENCY_RANK.sweep, settled, function(cause)
      failure = failure or cause
      settled()
    end)
  end
end

-- Milestone handles resolve their roots once the inventory they need is adopted.
function ProductionSession:_resolveMilestones()
  local unresolved = self._unresolved
  self._unresolved = {}
  for _, handle in ipairs(unresolved) do
    if handle.failure == nil then
      local roots, inventory = self.plan:milestoneRoots(handle.scopeName)
      if roots == nil then
        self:_inventoryReady(handle, assert(inventory, "an unresolved milestone names its inventory"))
        if handle.failure == nil then
          self._unresolved[#self._unresolved + 1] = handle
        end
      else
        handle._rootRefs = roots
        for _, ref in ipairs(roots) do
          self:_enroll(ref, handle.urgency)
        end
      end
    end
  end
end

---@param now number
function ProductionSession:_syncSweep(now)
  if not self._graph or not self._sweepEnabled then
    return
  end
  local idle = next(self._foreground) == nil and now - self._lastForegroundAt >= SWEEP_QUIET_SECONDS
  local wanted = (idle or self._mode == "batch") and "on" or "paused"
  if wanted ~= self._sweepMode then
    self._sweepMode = wanted
    self.session:setSweep(wanted)
  end
end

-- Debounced snapshot persistence for interactive sessions: a dirty
-- native revision flushes after a short quiet interval, one write at
-- a time (the native flush dedups in-flight writes), and a revision
-- that advances during the write re-dirties and re-arms on a later
-- update. Gameplay never blocks on the write itself.
---@param now number
---@param snapshot table<string, unknown>?
function ProductionSession:_maybeFlush(now, snapshot)
  if self._mode ~= "interactive" then
    -- Batch durability is the batch owner's explicit flush-to-target;
    -- a periodic write here could overlap the batch's settled cut and
    -- let a deduplicating flush report the older revision as success.
    return
  end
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
      local ok, revision = pcall(self.session.flush, self.session)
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
    local attempts = self._flushAttempts
    if attempts < FLUSH_MAX_RETRIES then
      if self._flushRetryAt == nil then
        local delay = math.min(FLUSH_QUIET_SECONDS * (2 ^ attempts), FLUSH_RETRY_CAP_SECONDS)
        self._flushRetryAt = now + delay
      end
      if now >= self._flushRetryAt then
        self._flushAttempts = attempts + 1
        self._flushRetryAt = nil
        pcall(self.session.flush, self.session)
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

  local coordinator = setmetatable({
    _mode = mode,
    session = session,
    plan = plan,
    _readOnly = options.readOnly == true,
    _closed = false,
    _queue = WorkQueue.new(nowSeconds),
    _reader = nil,
    _resident = nil,
    _poll = nil,
    _identity = nil,
    _failure = nil,
    _graph = false,
    _walking = false,
    _graphScopes = nil,
    _graphFailure = nil,
    _declared = {},
    _closures = {},
    _parked = {},
    _inventoryFailures = {},
    _roots = {},
    _intake = {},
    _foreground = {},
    _requests = {},
    _composites = {},
    _unresolved = {},
    _building = 0,
    _sweepEnabled = false,
    _firstPlayWanted = false,
    _sweepMode = "off",
    _lastForegroundAt = nowSeconds(),
    _flushDueAt = nil,
    _flushAttempts = 0,
    _flushRetryAt = nil,
    _flushFailure = nil,
  }, ProductionSession)
  local function inventory(name)
    return coordinator:_readInventory(name)
  end
  local function bytes(path)
    local reader = assert(coordinator:_refreshReader(), "the committed store is not readable")
    return reader:read(path)
  end
  coordinator._readerOwner = { inventory = inventory, bytes = bytes }
  return coordinator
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

---@return table<string, unknown>?
function ProductionSession:identity()
  if self._closed then
    return nil
  end
  return self._identity
end

-- The native session state as of the last update: "selecting", "active",
-- "failed" or "retired"; nil before the first update.
---@return string?
function ProductionSession:state()
  return self._poll ~= nil and self._poll.state or nil
end

---@return table<string, unknown>|string|nil error terminal native error
function ProductionSession:terminalError()
  return self._failure
end

---@return table<string, unknown>? source boot-source status of the last update
function ProductionSession:sourceStatus()
  return self._poll ~= nil and self._poll.source or nil
end

---@return table<string, unknown>? snapshot persistence status of the last update
function ProductionSession:snapshot()
  return self._poll ~= nil and self._poll.snapshot or nil
end

-- "pending", "ready" or "failed" for the complete scope.
---@return string?
function ProductionSession:completeState()
  return self._poll ~= nil and self._poll.complete or nil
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

-- The committed script summary result, opened once.
---@return PortemonRuntimeResult
function ProductionSession:_scriptSummary()
  local summary = self._scriptSummaryHandle
  if summary == nil then
    summary = assert(self.session:result(self.plan:reference("script-summary")), "the script summary is not committed")
    self._scriptSummaryHandle = summary
  end
  return summary
end

-- Adopted audio sequence metadata by id and by symbol, built once.
---@param sourcePlan table<string, unknown>
---@return table<string, unknown> audioIndex
function ProductionSession:_audioIndex(sourcePlan)
  local index = self._audioIndexValue
  if index == nil then
    local sequences, sequenceBySymbol = {}, {}
    for _, entry in ipairs(sourcePlan.audioSequences) do
      sequences[entry.sequenceId] = { bankId = entry.bankId }
      if entry.symbol ~= nil then
        sequenceBySymbol[entry.symbol] = entry.sequenceId
      end
    end
    index = { sequences = sequences, sequenceBySymbol = sequenceBySymbol }
    self._audioIndexValue = index
  end
  return index
end

-- Expand one logical-field composite once its map-data record and script
-- summary are ready: read the published field record, fold the adopted
-- source inventory's audio bindings, and enroll every closure member.
-- The expansion runs as a queued task; failures settle the composite.
---@param handle ProductionSessionRequest
function ProductionSession:_expandLogical(handle)
  if handle.members ~= nil or handle.failure ~= nil or handle.expanding then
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
    local observation = self:observe(phaseHandle)
    if observation.state == "failed" then
      handle.failure = observation.error
      return
    end
    if observation.state ~= "ready" then
      return
    end
  end
  if not self:_inventoryReady(handle, "source-plan") then
    return
  end
  handle.expanding = true
  local mapId = handle.mapId
  assert(mapId ~= nil, "logical field handle carries its map id")
  self._queue:push("logical:" .. tostring(mapId), URGENCY_RANK[handle.urgency], function()
    local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
    local field = reader:loadLua(FieldMapDataCache.fieldPath(mapId))
    assert(type(field) == "table" and field.mapId == mapId, "logical field record is unavailable")
    Checkpoint.here()
    local scriptSequences = {}
    local scriptBankId = field.scriptBankId
    if type(scriptBankId) == "number" and scriptBankId % 1 == 0 and scriptBankId >= 0 then
      scriptSequences = assert(
        self:_scriptSummary():get({ "memberAudioSequences", tostring(math.floor(scriptBankId)) }),
        "script member " .. tostring(scriptBankId) .. " has no published audio closure"
      )
    end
    local LogicalFieldPlan = require("romdump.src.build.recipes.support.LogicalFieldPlan")
    local members =
      LogicalFieldPlan.members(mapId, field, scriptSequences, self:_audioIndex(self.plan.adopted["source-plan"]))
    handle.expanding = false
    handle.members = members
    handle.memberHandles = {}
    for _, member in ipairs(members) do
      local memberReq = memberHandle(self, member.kind, member.key, handle.urgency)
      assert(memberReq ~= nil, "logical field member has no family mapping: " .. tostring(member.kind))
      handle.memberHandles[#handle.memberHandles + 1] = memberReq
    end
  end, function(cause)
    handle.expanding = false
    handle.failure = cause
  end)
end

-- Whether a composite can use an adopted inventory yet; asks for it and
-- fails the composite when its discovery failed.
---@param handle ProductionSessionRequest
---@param name string
---@return boolean
function ProductionSession:_inventoryReady(handle, name)
  if self.plan.adopted[name] ~= nil then
    return true
  end
  local failure = self._inventoryFailures[name]
  if failure ~= nil then
    handle.failure = failure
  else
    self:_needInventory(name, URGENCY_RANK[handle.urgency])
  end
  return false
end

function ProductionSession:_enrollFieldCells(handle)
  if not handle.needsCells then
    return
  end
  if not self:_inventoryReady(handle, "source-plan") then
    return
  end
  handle.needsCells = false
  for _, cell in ipairs(self.plan:mapGroupCells(handle.mapId)) do
    handle.handles[#handle.handles + 1] =
      self:request("field-cell", { matrixMemberId = cell.matrixMemberId, index = cell.index }, handle.urgency)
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
  if logicalObservation.state ~= "ready" or handle.needsCells then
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
      -- Promote every already-enrolled phase/member handle; members
      -- enrolled later read the upgraded urgency from this handle.
      for _, sub in ipairs(existing.phase1 or {}) do
        self:request(sub.kind, sub.selector, urgency)
      end
      for _, sub in ipairs(existing.memberHandles or {}) do
        self:request(sub.kind, sub.selector, urgency)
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
        self:request(sub.kind, sub.selector, urgency)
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
    logical = self:requestLogical(mapId, urgency),
    handles = { self:request("map", { mapId = mapId }, urgency) },
    needsCells = true,
  }
  self._requests[key] = handle
  self._composites[#self._composites + 1] = handle
  self:_enrollFieldCells(handle)
  return handle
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
      selector = PlanValidation.copy(key)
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
      for _, ref in ipairs(existing._rootRefs or {}) do
        self:_enroll(ref, urgency)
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
  }
  self._requests[dedupeKey] = handle
  if scopeName == nil then
    handle._rootRefs = { self.plan:reference(kind, selector) }
    self:_enroll(handle._rootRefs[1], urgency)
  else
    self._unresolved[#self._unresolved + 1] = handle
  end
  if URGENCY_RANK[urgency] < URGENCY_RANK.sweep then
    self._lastForegroundAt = nowSeconds()
  end
  return handle
end

---@param handle ProductionSessionRequest
---@return table<string, unknown> observation { state, error? }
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
    return { state = "ready" }
  end
  if self._failure ~= nil then
    handle.failure = self._failure
    return { state = "failed", error = self._failure }
  end
  local roots = handle._rootRefs
  if roots == nil then
    return { state = "pending" }
  end
  -- Readiness is the conjunction of the handle's roots; the first
  -- causal root failure settles the handle with that failure.
  for _, ref in ipairs(roots) do
    local root = self._roots[refKeyOf(ref)]
    if root ~= nil and root.state == "failed" then
      handle.failure = root.failure
      return { state = "failed", error = root.failure }
    end
    if root == nil or root.state ~= "ready" then
      return { state = "pending" }
    end
  end
  handle._ready = true
  return { state = "ready" }
end

-- The failure that kept the complete graph from being declared and sealed.
---@return table<string, unknown>|string|nil failure
function ProductionSession:graphFailure()
  return self._graphFailure
end

---@return table<string, unknown>|string|nil failure the first sweep failure, when present
function ProductionSession:sweepFailure()
  if self._graphFailure ~= nil then
    return self._graphFailure
  end
  local sweep = self._poll ~= nil and self._poll.sweep or nil
  return sweep ~= nil and sweep.failure or nil
end

---@return table<string, unknown>|string|nil failure the latched snapshot flush failure, when present
function ProductionSession:flushFailure()
  return self._flushFailure
end

-- Every wanted job that failed, with its own error and, for a failure that
-- propagated from a dependency, that dependency's reference.
---@return table<string, unknown>[] failures each {family, selector, failure, cause?}
function ProductionSession:failedRoots()
  local failures = {}
  for _, entry in ipairs(self.session:failures()) do
    failures[#failures + 1] =
      { family = entry.family, selector = entry.selector, failure = entry.error, cause = entry.cause }
  end
  return failures
end

-- True once every root of the sweep has completed or failed.
---@return boolean settled
function ProductionSession:sweepSettled()
  local sweep = self._poll ~= nil and self._poll.sweep or nil
  return sweep ~= nil and sweep.settled == true
end

-- Record that the player reached first play: the native session notes it
-- once the scopes are sealed, which this coordinator arranges.
function ProductionSession:recordFirstPlay()
  if self._closed or self._readOnly then
    return
  end
  self._firstPlayWanted = true
end

function ProductionSession:enableSweep()
  if self._closed or self._readOnly then
    return
  end
  self._sweepEnabled = true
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
  local batch = self._mode == "batch"
  local builds = 0
  if not self._readOnly then
    builds = batch and BUILDS_BATCH or (next(self._foreground) ~= nil and BUILDS_FOREGROUND or BUILDS_IDLE)
    builds = math.max(0, builds - self._building)
  end
  local poll = self.session:poll(builds)
  self:_absorb(poll)
  if poll.state ~= "active" then
    return
  end
  if self._readOnly then
    -- A read-only session submits nothing; it adopts whichever discovery
    -- inventories the restored snapshot already holds.
    for name in pairs(DISCOVERY_FAMILIES) do
      self:_adoptCommitted(name)
    end
    return
  end
  self:_resolveMilestones()
  self:_flushIntake()
  for index = #self._composites, 1, -1 do
    local composite = self._composites[index]
    if composite._ready or composite.failure ~= nil then
      table.remove(self._composites, index)
    else
      self:_pollComposite(composite)
    end
  end
  if (self._sweepEnabled or self._firstPlayWanted) and not self._walking and not self._graph then
    self:_beginGraph()
  end
  if self._firstPlayWanted and poll.sealed then
    self._firstPlayWanted = false
    self.session:recordFirstPlay("first-play")
  end
  local graphScopes = self._graphScopes
  if graphScopes ~= nil then
    self._graphScopes = nil
    self:_walkGraph(graphScopes)
  end
  self:_syncSweep(now)
  local budget = nil
  if not batch then
    budget = loading == true and BUDGET_LOADING_SECONDS or BUDGET_ORDINARY_SECONDS
  end
  self._queue:run(budget)
  self:_maybeFlush(now, poll.snapshot)
end

function ProductionSession:close()
  if self._closed then
    return self._barrier
  end
  self._closed = true
  self._queue:clear()
  self._requests = {}
  self._composites = {}
  self._roots = {}
  self._intake = {}
  self._parked = {}
  if self._resident ~= nil then
    self._resident:close()
    self._resident = nil
    self._reader = nil
  end
  self._barrier = self.session:retire()
  return self._barrier
end

return ProductionSession
