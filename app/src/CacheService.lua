-- Epoch adapter over the native production service for the interactive
-- application. The service owns only the checked Lua epoch counter, the
-- live/retired coordinator routing, and the provisioner's return
-- convention; every plan, fact, byte, barrier, and snapshot truth lives
-- in the borrowed invocation producer behind ProductionSession. Ordinary
-- request/observe/update calls never wait on native work.

local Errors = require("libs.errors.src.Errors")
local ProductionSession = require("romdump.src.build.ProductionSession")

local CacheService = {}
CacheService.__index = CacheService

local MAX_EXACT_EPOCH = 9007199254740991

local VALID_URGENCIES = { required = true, near = true, sweep = true }
local URGENCY_ORDER = { required = 0, near = 10, sweep = 100 }

---@class CacheService
---@field _producer PortemonRuntimeProducer borrowed invocation producer
---@field _receipt table<string, string> frozen launch receipt
---@field _nextEpoch integer
---@field _liveEpoch integer?
---@field _retiringEpoch integer?
---@field _coordinators table<integer, ProductionSession> live coordinator by epoch (at most one)
---@field _retired table<integer, table<string, unknown>> retired epoch -> { session, barrier } minimal settlement refs
---@field _barrierEpoch table<userdata, integer> native barrier token -> owning epoch
---@field _barrierTerminal table<userdata, table<string, unknown>> settled token -> { epoch, state } lightweight record
---@field _failure string? terminal native failure, never restarted
---@field _records table<integer, table<string, table<string, unknown>>> epoch -> semantic key -> record
---@field _loading table<integer, boolean> last execution policy per epoch
---@field _bootRequested table<integer, boolean>
---@field _firstPlayRequested table<integer, boolean>
---@field _shutdown boolean
---@field select fun(self: CacheService, options: table<string, unknown>): integer?
---@field request fun(self: CacheService, epoch: integer, selector: table<string, unknown>): boolean?
---@field observe fun(self: CacheService, epoch: integer, selector: table<string, unknown>): boolean?, string?
---@field generationId fun(self: CacheService, epoch: integer): string?
---@field enableSweep fun(self: CacheService, epoch: integer)
---@field setExecutionPolicy fun(self: CacheService, epoch: integer, loading: boolean)
---@field retire fun(self: CacheService, epoch: integer): userdata?
---@field offerSource fun(self: CacheService, epoch: integer, verifiedSource: userdata): boolean?
---@field requestBootSource fun(self: CacheService, epoch: integer): boolean?
---@field bootSourceStatus fun(self: CacheService, epoch: integer): string?, table<string, unknown>?
---@field quiesce fun(self: CacheService, epoch: integer): userdata?
---@field barrierStatus fun(self: CacheService, epoch: integer, barrier: userdata): string?
---@field getCacheFs fun(self: CacheService, epoch: integer): CacheFs?
---@field cacheIdentity fun(self: CacheService, epoch: integer): table<string, unknown>?
---@field firstPlayReady fun(self: CacheService, epoch: integer): boolean?
---@field persistenceStatus fun(self: CacheService, epoch: integer): PortemonRuntimeSnapshotStatus?
---@field recordFirstPlay fun(self: CacheService, epoch: integer): boolean?
---@field statistics fun(self: CacheService, epoch: integer): PortemonRuntimeStatistics?
---@field pollPerformance fun(self: CacheService, epoch: integer, nowSeconds: number): table<string, unknown>?
---@field clearPerformance fun(self: CacheService)
---@field update fun(self: CacheService)
---@field shutdown fun(self: CacheService)

---@param options table<string, unknown> { producer, receipt }
---@return CacheService
function CacheService.new(options)
  if type(options) ~= "table" or options.producer == nil or options.receipt == nil then
    Errors.raise(
      "PRODUCER_RECEIPT_REQUIRED",
      "cache service requires the invocation producer and its frozen launch receipt",
      {}
    )
  end
  return setmetatable({
    _producer = options.producer,
    _receipt = options.receipt,
    _nextEpoch = 0,
    _liveEpoch = nil,
    _retiringEpoch = nil,
    _coordinators = {},
    _retired = {},
    _barrierEpoch = {},
    _barrierTerminal = {},
    _failure = nil,
    _records = {},
    _loading = {},
    _bootRequested = {},
    _firstPlayRequested = {},
    _shutdown = false,
  }, CacheService)
end

---@param versionId unknown
local function checkVersion(versionId)
  assert(type(versionId) == "string" and versionId ~= "", "cache selection requires a version")
end

---@param selector table<string, unknown>
---@return string dedupe key
local function selectorKey(selector)
  assert(type(selector) == "table", "cache request requires its selectors")
  local kind = selector.requestKind
  assert(type(kind) == "string" and kind ~= "", "cache request requires its kind")
  local urgency = selector.urgency
  if urgency ~= nil then
    assert(VALID_URGENCIES[urgency], "unknown cache urgency: " .. tostring(urgency))
  end
  if kind == "milestone" then
    assert(type(selector.name) == "string" and selector.name ~= "", "milestone request requires its name")
    return "milestone:" .. selector.name
  elseif kind == "field" or kind == "logical-field" then
    assert(
      type(selector.mapId) == "number" and selector.mapId % 1 == 0 and selector.mapId >= 0,
      "field request requires its map"
    )
    return kind .. ":" .. tostring(selector.mapId)
  elseif kind == "cell" then
    assert(
      type(selector.matrixMemberId) == "number" and selector.matrixMemberId % 1 == 0,
      "cell request requires its matrix member"
    )
    assert(type(selector.index) == "number" and selector.index % 1 == 0, "cell request requires its index")
    return "cell:" .. tostring(selector.matrixMemberId) .. ":" .. tostring(selector.index)
  elseif kind == "battle-scene" then
    assert(type(selector.sceneKey) == "string" and selector.sceneKey ~= "", "battle scene requires its key")
    return "battle-scene:" .. selector.sceneKey
  elseif kind == "audio-bank" then
    assert(
      type(selector.bankId) == "number" and selector.bankId % 1 == 0 and selector.bankId >= 0,
      "audio bank requires its bank"
    )
    return "audio-bank:" .. tostring(selector.bankId)
  elseif kind == "battle-effect" then
    assert(type(selector.effectKey) == "string" and selector.effectKey ~= "", "battle effect requires its key")
    return "battle-effect:" .. selector.effectKey
  elseif kind == "battle-trainer-picture" then
    assert(
      type(selector.trainerSelector) == "string" and selector.trainerSelector ~= "",
      "trainer picture requires its selector"
    )
    return "battle-trainer-picture:" .. selector.trainerSelector
  elseif kind == "battle-ball" then
    assert(type(selector.ballSelector) == "string" and selector.ballSelector ~= "", "battle ball requires its selector")
    return "battle-ball:" .. selector.ballSelector
  elseif kind == "opening-scene" then
    assert(
      type(selector.sceneNumber) == "number" and selector.sceneNumber % 1 == 0,
      "opening scene requires its number"
    )
    return "opening-scene:" .. tostring(selector.sceneNumber)
  elseif kind == "portrait" or kind == "icon-page" then
    assert(
      type(selector.pageId) == "number" and selector.pageId % 1 == 0 and selector.pageId >= 0,
      "page request requires its page"
    )
    return kind .. ":" .. tostring(selector.pageId)
  end
  return kind
end

-- Poll one semantic record to the provisioner convention:
-- nil,nil pending; true,nil ready; false,cause failed.
---@param epoch integer
---@param record table<string, unknown>
---@return boolean?
---@return string?
local function pollRecord(self, epoch, record)
  if record.failure ~= nil then
    local cause = record.failure
    if type(cause) == "table" then
      cause = cause.message or cause.code or tostring(cause)
    end
    return false, tostring(cause)
  end
  local coordinator = self._coordinators[epoch]
  if coordinator == nil or record.handle == nil then
    return nil, nil
  end
  local observation = coordinator:observe(record.handle)
  if observation.state == "ready" then
    return true, nil
  end
  if observation.state == "failed" then
    local cause = observation.error
    if type(cause) == "table" then
      cause = cause.message or cause.code or tostring(cause)
    end
    return false, tostring(cause)
  end
  return nil, nil
end

---@param epoch integer
---@return ProductionSession?
function CacheService:_liveCoordinator(epoch)
  if type(epoch) ~= "number" or epoch ~= self._liveEpoch or self._retiringEpoch ~= nil then
    return nil
  end
  return self._coordinators[epoch]
end

---@param options table<string, unknown> { versionId, binding?, bindingError?, restore? }
---@return integer? epoch, nil when the selection cannot start
function CacheService:select(options)
  assert(type(options) == "table", "cache selection requires its selectors")
  checkVersion(options.versionId)
  if self._failure ~= nil or self._shutdown then
    return nil
  end
  if self._nextEpoch >= MAX_EXACT_EPOCH then
    Errors.raise("CACHE_EPOCH_EXHAUSTED", "cache epoch counter is exhausted", {})
  end
  local binding = options.binding
  local bindingError = options.bindingError
  if binding == nil and options.bindingError == nil then
    local RomArchive = require("romdump.src.source.RomArchive")
    binding, bindingError = RomArchive.sourceSelection(options.versionId)
  end
  local ok, coordinatorOrCause = pcall(function()
    return ProductionSession.new({
      producer = self._producer,
      receipt = self._receipt,
      versionId = options.versionId,
      mode = "interactive",
      binding = binding,
      bindingError = bindingError,
      restore = options.restore,
    })
  end)
  if not ok or coordinatorOrCause == nil then
    self._failure = "native production selection failed: " .. tostring(coordinatorOrCause)
    return nil
  end
  self._nextEpoch = self._nextEpoch + 1
  local epoch = self._nextEpoch
  self._liveEpoch = epoch
  self._retiringEpoch = nil
  self._coordinators[epoch] = coordinatorOrCause
  self._records[epoch] = {}
  self._loading[epoch] = false
  self._bootRequested[epoch] = nil
  self._firstPlayRequested[epoch] = nil
  return epoch
end

---@param epoch integer
---@param selector table<string, unknown>
---@return boolean? true for the live epoch, nil for a stale epoch
function CacheService:request(epoch, selector)
  local coordinator = self:_liveCoordinator(epoch)
  if coordinator == nil then
    return nil
  end
  if self._failure ~= nil then
    return nil
  end
  local key = selectorKey(selector)
  assert(VALID_URGENCIES[selector.urgency], "cache request requires its urgency")
  local records = self._records[epoch]
  local record = records[key]
  if record ~= nil then
    if URGENCY_ORDER[selector.urgency] < URGENCY_ORDER[record.urgency] then
      record.urgency = selector.urgency
      if record.scopeName ~= nil then
        coordinator:request("milestone", record.scopeName, selector.urgency)
      elseif record.handle ~= nil and record.kind == "logical-field" then
        coordinator:requestLogical(record.handle.mapId, selector.urgency)
      elseif record.handle ~= nil and record.kind == "field" then
        coordinator:requestField(record.handle.mapId, selector.urgency)
      elseif record.handle ~= nil then
        coordinator:request(record.handle.kind, record.handle.selector, selector.urgency)
      end
    end
    return true
  end
  record = { kind = selector.requestKind, urgency = selector.urgency, handles = {} }
  -- The record registers only after the demand enrolls successfully:
  -- an unknown or refused kind throws without leaving a handle-less
  -- record that later calls would mistake for a live request.
  local kind = selector.requestKind
  if kind == "milestone" then
    record.scopeName = selector.name
    record.handle = coordinator:request("milestone", selector.name, selector.urgency)
  elseif kind == "logical-field" then
    record.handle = coordinator:requestLogical(selector.mapId, selector.urgency)
  elseif kind == "field" then
    record.handle = coordinator:requestField(selector.mapId, selector.urgency)
  elseif kind == "cell" then
    record.handle = coordinator:request(
      "field-cell",
      { matrixMemberId = selector.matrixMemberId, index = selector.index },
      selector.urgency
    )
  elseif kind == "portrait" then
    record.handle = coordinator:request("mon-portrait-page", { pageId = selector.pageId }, selector.urgency)
  elseif kind == "icon-page" then
    record.handle = coordinator:request("mon-icon-page", { pageId = selector.pageId }, selector.urgency)
  elseif kind == "audio-bank" then
    record.handle = coordinator:request("audio-bank", { bankId = selector.bankId }, selector.urgency)
  elseif kind == "battle-scene" then
    record.handle = coordinator:request("battle-scene", { sceneKey = selector.sceneKey }, selector.urgency)
  elseif kind == "pokedex" then
    record.handle = coordinator:request("pokedex", {}, selector.urgency)
  elseif kind == "easy-chat" then
    record.handle = coordinator:request("easy-chat", {}, selector.urgency)
  elseif kind == "battle-effect" then
    record.handle = coordinator:request("battle-effect", { effectKey = selector.effectKey }, selector.urgency)
  elseif kind == "battle-presentation" then
    record.handle = coordinator:request("battle-presentation", {}, selector.urgency)
  elseif kind == "battle-trainer-picture" then
    local side, classKey = tostring(selector.trainerSelector):match("^([a-z]+):([A-Z][A-Z0-9_]*)$")
    assert(side ~= nil and classKey ~= nil, "battle trainer picture requires its front:CLASS or back:CLASS selector")
    record.handle =
      coordinator:request("battle-trainer-picture", { side = side, classKey = classKey }, selector.urgency)
  elseif kind == "battle-ball" then
    local itemKey = tostring(selector.ballSelector):match("^ball:([A-Z][A-Z0-9_]*)$")
    assert(itemKey ~= nil, "battle ball requires its ball:ITEM selector")
    record.handle = coordinator:request("battle-ball", { itemKey = itemKey }, selector.urgency)
  elseif kind == "battle-evolution" then
    record.handle = coordinator:request("battle-evolution", {}, selector.urgency)
  elseif kind == "ending" then
    record.handle = coordinator:request("ending", {}, selector.urgency)
  elseif kind == "startup-walker" then
    record.handle = coordinator:request("startup-loader", {}, selector.urgency)
  elseif kind == "opening-scene" then
    record.handle = coordinator:request("opening-scene", { sceneNumber = selector.sceneNumber }, selector.urgency)
  elseif
    kind == "pokewalker"
    or kind == "alph-inscription"
    or kind == "alph-puzzle"
    or kind == "unown-report"
    or kind == "berry-pots"
    or kind == "safari-object-models"
    or kind == "safari-area-customizer"
    or kind == "safari-decoration"
    or kind == "voltorb-flip"
    or kind == "bug-contest-swap"
  then
    record.handle = coordinator:request(kind, {}, selector.urgency)
  else
    error("unknown cache request kind: " .. tostring(kind), 0)
  end
  if record.handle ~= nil then
    record.family = record.handle.kind
    record.selector = record.handle.selector
  end
  records[key] = record
  return true
end

---@param epoch integer
---@param selector table<string, unknown>
---@return boolean? ready
---@return string? failure
function CacheService:observe(epoch, selector)
  if self:_liveCoordinator(epoch) == nil then
    return nil, nil
  end
  if self._failure ~= nil then
    return nil, self._failure
  end
  local key = selectorKey(selector)
  local record = self._records[epoch][key]
  if record == nil then
    return nil, nil
  end
  return pollRecord(self, epoch, record)
end

---@param epoch integer
---@return string?
function CacheService:generationId(epoch)
  local coordinator = self:_liveCoordinator(epoch)
  if coordinator == nil or self._failure ~= nil then
    return nil
  end
  local identity = coordinator:identity()
  if identity == nil then
    return nil
  end
  return identity.generationId
end

---@param epoch integer
function CacheService:enableSweep(epoch)
  local coordinator = self:_liveCoordinator(epoch)
  if coordinator == nil or self._failure ~= nil then
    return
  end
  coordinator:enableSweep()
end

---@param epoch integer
---@param loading boolean
function CacheService:setExecutionPolicy(epoch, loading)
  local coordinator = self:_liveCoordinator(epoch)
  if coordinator == nil or self._failure ~= nil then
    return
  end
  local wanted = loading == true
  if self._loading[epoch] == wanted then
    return
  end
  self._loading[epoch] = wanted
  coordinator.session:setLoading(wanted)
end

-- Retire the live epoch: observation rights end now while physical
-- settlement is observed through the opaque native barrier.
---@param epoch integer
---@return userdata? barrier
function CacheService:retire(epoch)
  if type(epoch) ~= "number" or epoch ~= self._liveEpoch or self._retiringEpoch ~= nil then
    return nil
  end
  local coordinator = self._coordinators[epoch]
  self._retiringEpoch = epoch
  if coordinator == nil then
    return nil
  end
  -- A superseded retired epoch loses its settlement refs here;
  -- clean its barrier mappings so stale tokens cannot retain
  -- native barrier userdata (or be answered for) past supersession.
  for token, tokenEpoch in pairs(self._barrierEpoch) do
    if tokenEpoch ~= epoch then
      self._barrierEpoch[token] = nil
      self._barrierTerminal[token] = nil
    end
  end
  local barrier = coordinator:close()
  -- Drop the closed coordinator and its records now: only the native
  -- session and barrier refs survive for settlement queries, so a
  -- retired generation's plan and request state become garbage while
  -- the producer still owns the physical session natively.
  -- At most one retired epoch retains settlement refs: a later
  -- retirement supersedes any earlier unobserved one (the producer
  -- still owns that physical session natively until it settles).
  self._retired = { [epoch] = { session = coordinator.session, barrier = barrier } }
  self._coordinators[epoch] = nil
  self._records[epoch] = nil
  self._loading[epoch] = nil
  self._bootRequested[epoch] = nil
  self._firstPlayRequested[epoch] = nil
  if barrier ~= nil then
    self._barrierEpoch[barrier] = epoch
  end
  return barrier
end

---@param epoch integer
---@param verifiedSource userdata native verified source handle
---@return boolean? true when the native session accepted the offer
function CacheService:offerSource(epoch, verifiedSource)
  local coordinator = self:_liveCoordinator(epoch)
  if coordinator == nil or self._failure ~= nil then
    return nil
  end
  assert(type(verifiedSource) == "userdata", "source offer requires the verified native source handle")
  local result = coordinator.session:offerSource(verifiedSource)
  if result ~= nil and result.state == "accepted" then
    return true
  end
  return false
end

---@param epoch integer
---@return boolean?
function CacheService:requestBootSource(epoch)
  local coordinator = self:_liveCoordinator(epoch)
  if coordinator == nil or self._failure ~= nil then
    return nil
  end
  if self._bootRequested[epoch] then
    return true
  end
  self._bootRequested[epoch] = true
  coordinator.session:checkBootSource()
  return true
end

local SOURCE_REQUIRED_CODES = {
  SOURCE_REQUIRED = true,
  SOURCE_MISMATCH = true,
  IO = true,
}

---@param epoch integer
---@return string? status "pending", "ready", "source-required", or "failed"
---@return table<string, unknown>? detail on failure
function CacheService:bootSourceStatus(epoch)
  local coordinator = self:_liveCoordinator(epoch)
  if coordinator == nil then
    return nil
  end
  if self._failure ~= nil then
    return "failed", { code = "TERMINAL", message = self._failure }
  end
  if not self._bootRequested[epoch] then
    return nil
  end
  local status = coordinator.session:status()
  local source = status ~= nil and status.source or nil
  if source == nil then
    return "pending"
  end
  if source.state == "unchecked" or source.state == "checking" then
    return "pending"
  end
  if source.state == "ready" or source.state == "not_needed" then
    return "ready"
  end
  if source.state == "failed" then
    local error = source.error
    local code = type(error) == "table" and error.code or nil
    if code ~= nil and SOURCE_REQUIRED_CODES[code] then
      return "source-required", error
    end
    return "failed", error
  end
  return "pending"
end

---@param epoch integer
---@return userdata? barrier
function CacheService:quiesce(epoch)
  if type(epoch) ~= "number" then
    return nil
  end
  if epoch ~= self._liveEpoch and epoch ~= self._retiringEpoch then
    return nil
  end
  if self._failure ~= nil then
    return nil
  end
  local retired = self._retired[epoch]
  local session = retired ~= nil and retired.session
    or (self._coordinators[epoch] ~= nil and self._coordinators[epoch].session or nil)
  if session == nil then
    return nil
  end
  local barrier = session:quiesce()
  if barrier ~= nil then
    self._barrierEpoch[barrier] = epoch
  end
  return barrier
end

-- Settlement is not acknowledgement: observing a terminal state
-- releases the heavy retired session, but every still-held barrier
-- wrapper keeps reporting that immutable state from a lightweight
-- terminal record until it is superseded. Foreign/stale tokens
-- (unmapped, or mapped to another epoch) never gain rights.
---@param epoch integer
---@param barrier userdata
---@return string? "pending", "ready", "failed", or nil for an unknown barrier
function CacheService:barrierStatus(epoch, barrier)
  if type(barrier) ~= "userdata" or self._barrierEpoch[barrier] ~= epoch then
    return nil
  end
  if self._failure ~= nil then
    return "failed"
  end
  local terminal = self._barrierTerminal[barrier]
  if terminal ~= nil then
    return terminal.state
  end
  local retired = self._retired[epoch]
  local session = retired ~= nil and retired.session
    or (self._coordinators[epoch] ~= nil and self._coordinators[epoch].session or nil)
  if session == nil then
    return nil
  end
  local status = session:barrierStatus(barrier)
  if status == nil then
    return nil
  end
  if status.state ~= "pending" then
    -- Terminal settlement: drop the heavy session refs and record
    -- the immutable outcome for every wrapper minted for this epoch
    -- (retire plus any quiesce calls). The mapping itself survives
    -- so each holder can still acknowledge the settlement.
    self._retired[epoch] = nil
    for token, tokenEpoch in pairs(self._barrierEpoch) do
      if tokenEpoch == epoch then
        self._barrierTerminal[token] = { epoch = epoch, state = status.state }
      end
    end
  end
  return status.state
end

---@param epoch integer
---@return CacheFs?
function CacheService:getCacheFs(epoch)
  local coordinator = self:_liveCoordinator(epoch)
  if coordinator == nil then
    return nil
  end
  return coordinator:reader()
end

---@param epoch integer
---@return table<string, unknown>?
function CacheService:cacheIdentity(epoch)
  local coordinator = self:_liveCoordinator(epoch)
  if coordinator == nil then
    return nil
  end
  local identity = coordinator:identity()
  if identity == nil then
    return nil
  end
  local copy = {}
  for field, value in pairs(identity) do
    copy[field] = value
  end
  return copy
end

---@param epoch integer
---@return boolean?
function CacheService:firstPlayReady(epoch)
  if type(epoch) ~= "number" then
    return nil
  end
  if epoch ~= self._liveEpoch or self._retiringEpoch ~= nil then
    return nil
  end
  local coordinator = self._coordinators[epoch]
  if coordinator == nil then
    return nil
  end
  local status = coordinator.session:status()
  return status ~= nil and status.firstPlayRecorded ~= nil
end

---@param epoch integer
---@return PortemonRuntimeSnapshotStatus?
function CacheService:persistenceStatus(epoch)
  local coordinator = self:_liveCoordinator(epoch)
  if coordinator == nil then
    return nil
  end
  return coordinator.session:snapshotStatus()
end

---@param epoch integer
---@return boolean?
function CacheService:recordFirstPlay(epoch)
  local coordinator = self:_liveCoordinator(epoch)
  if coordinator == nil or self._failure ~= nil then
    return nil
  end
  if self._firstPlayRequested[epoch] then
    return true
  end
  self._firstPlayRequested[epoch] = true
  coordinator.session:recordFirstPlay("first-play")
  return true
end

---@param epoch integer
---@return PortemonRuntimeStatistics?
-- Statistics intentionally read the epoch's coordinator directly rather
-- than _liveCoordinator: diagnostics for a retired epoch stay readable
-- after the live selection moves on, unlike reader/request verbs.
function CacheService:statistics(epoch)
  local retired = self._retired[epoch]
  if retired ~= nil and retired.session ~= nil then
    return retired.session:statistics()
  end
  local coordinator = self._coordinators[epoch]
  if coordinator == nil then
    return nil
  end
  return coordinator.session:statistics()
end

-- Performance-overlay projection of the native session statistics into
-- the bounded snapshot shape the overlay consumes. The native producer
-- has no worker-thread pending/receipt machinery, so snapshots are
-- sampled directly and clearing is a no-op discard.
---@param epoch integer
---@param nowSeconds number
---@return table<string, unknown>?
function CacheService:pollPerformance(epoch, nowSeconds)
  if type(epoch) ~= "number" or type(nowSeconds) ~= "number" then
    return nil
  end
  local snapshot = self:statistics(epoch)
  if snapshot == nil then
    return nil
  end
  return {
    busy = snapshot.runningJobs,
    limit = snapshot.workerCount,
    workers = snapshot.workerCount,
    requiredQueued = snapshot.queuedJobs,
    backgroundQueued = 0,
    completed = snapshot.committedJobs,
    failed = 0,
    oldestRequiredSeconds = 0,
    pendingPublications = snapshot.preparedJobs,
    readyPayloadBytes = snapshot.preparedBytes,
    activeKinds = {},
  }
end

function CacheService:clearPerformance() end

function CacheService:update()
  if self._shutdown then
    return
  end
  -- Settlement reaping runs even with no live epoch: polling the
  -- retired barrier here releases the retired session/barrier refs
  -- as soon as the native owner settles, instead of holding a whole
  -- previous generation until the next selection or import. The
  -- retired map holds at most the one superseding epoch, so this
  -- stays a single barrier read per update.
  for retiredEpoch, retired in pairs(self._retired) do
    if retired.barrier ~= nil then
      self:barrierStatus(retiredEpoch, retired.barrier)
    end
  end
  local epoch = self._liveEpoch
  if epoch == nil or self._retiringEpoch ~= nil then
    return
  end
  local coordinator = self._coordinators[epoch]
  if coordinator == nil then
    return
  end
  local now = nil
  local host = rawget(_G, "love")
  if host ~= nil and host.timer ~= nil and type(host.timer.getTime) == "function" then
    now = host.timer.getTime()
  end
  coordinator:update(now, self._loading[epoch] == true)
  local status = coordinator.session:status()
  if status ~= nil and status.state == "failed" then
    self._failure = "native production session failed"
    if status.error ~= nil then
      local message = status.error.message or status.error.code
      if message ~= nil then
        self._failure = "native production session failed: " .. tostring(message)
      end
    end
  end
end

-- Release every borrowed coordinator; the invocation producer itself is
-- owned (and shut down) by the process owner, never here.
function CacheService:shutdown()
  if self._shutdown then
    return
  end
  self._shutdown = true
  for _, coordinator in pairs(self._coordinators) do
    coordinator:close()
  end
  self._coordinators = {}
  self._retired = {}
  self._barrierEpoch = {}
  self._barrierTerminal = {}
  self._liveEpoch = nil
  self._retiringEpoch = nil
end

return CacheService
