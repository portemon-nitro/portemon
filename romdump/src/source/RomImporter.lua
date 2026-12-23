-- Source import orchestration over the native intake. The importer
-- borrows the invocation producer (and an opaque physical barrier when
-- one is supplied) and drives one native SourceTicket per attempt:
-- queued interactive imports stage a verified managed archive and commit
-- through a ticket-bound native permit, while direct imports record the
-- existing external RomBinding. Progress is bounded metadata; source and
-- icon bytes move only through take-once ticket methods, and local
-- disposal never shuts down the borrowed producer.

local Errors = require("libs.errors.src.Errors")
local GameVersion = require("romdump.src.source.GameVersion")
local CacheFs = require("libs.storage.src.CacheFs")
local RomArchive = require("romdump.src.source.RomArchive")
local RomBinding = require("romdump.src.source.RomBinding")
local RomSource = require("romdump.src.source.RomSource")

---@class RomImporter
---@field state string
---@field progress number?
---@field private _producer PortemonRuntimeProducer borrowed invocation producer
---@field private _barrier userdata? opaque physical barrier for managed promotion
---@field private _onComplete (fun(versionId: string, report: table<string, unknown>?): nil)?
---@field private _onProgress (fun(progress: table<string, unknown>): nil)?
---@field private _versions table<string, unknown>
---@field private _cacheFactory (fun(versionId: string): table<string, unknown>)
---@field private _expectedVersionId string? edition required by a targeted import
---@field private _ticket PortemonRuntimeSourceTicket? live native source ticket
---@field private _ticketCanCancel boolean
---@field private _error Errors.Error?
---@field private _errorCode string?
---@field private _iconPng love.Data?
---@field private _versionId string?
---@field private _displayName string?
---@field private _sourceName string?
---@field private _report table<string, unknown>?
---@field private _stage string?
---@field private _stageLabel string?
---@field private _detail string?
---@field private _ticketMode string? "queued" or "direct"
---@field private _verifiedSource RomSource? take-once verified facade
---@field private _directSource RomSource? already-verified direct source facade
---@field private _staged boolean managed staging submitted
---@field private _committed boolean permit commit submitted
---@field private _iconTaken boolean
---@field private _temporaryPath string? accepted imports/ stage owned by this request
---@field private _completeFired boolean
local RomImporter = {}
RomImporter.__index = RomImporter

RomImporter.STATES = {
  IDLE = "idle",
  READING = "reading",
  VERIFYING = "verifying",
  REGISTERING = "registering",
  COMPLETE = "complete",
  ERROR = "error",
}

local IMPORT_ERROR_CODES = {
  BUSY = "IMPORT_BUSY",
  NOT_NDS = "IMPORT_NOT_NDS",
}

-- Cheap managed-or-legacy source readiness: metadata only, never opens
-- the ROM. A published managed archive is authoritative; the legacy
-- binding is consulted only when no recoverable managed archive exists.
---@param cacheFs table<string, function> version cache holding the registration
---@param versionId string
---@return boolean
function RomImporter.isRegistered(cacheFs, versionId)
  local info = GameVersion.VERSIONS[versionId]
  if type(info) == "table" and RomArchive.recoverablePath(info.sha1) ~= nil then
    return true
  end
  local ok, binding = pcall(RomBinding.read, cacheFs, versionId)
  return ok and binding ~= nil
end

---@param versionId string
---@param cache table<string, unknown>|nil
---@param versions table<string, unknown>|nil
---@return boolean
function RomImporter.isReady(versionId, cache, versions)
  local catalog = versions or GameVersion
  local info
  if type(catalog.info) == "function" then
    local ok, result = pcall(catalog.info, versionId)
    if ok and type(result) == "table" then
      info = result
    end
  elseif type(catalog.VERSIONS) == "table" then
    info = catalog.VERSIONS[versionId]
  end
  if not info then
    return false
  end
  cache = cache or CacheFs.forVersion(versionId)
  if RomArchive.recoverablePath(info.sha1) ~= nil then
    return true
  end
  local binding = RomBinding.read(cache, versionId, versions)
  return binding ~= nil
end

local function sourceCatalog(versions)
  local catalog = {}
  local source = versions and type(versions.VERSIONS) == "table" and versions.VERSIONS or GameVersion.VERSIONS
  local order = versions and versions.ORDER or GameVersion.ORDER
  local seen = {}
  local function add(info)
    if info ~= nil and not seen[info.id] then
      seen[info.id] = true
      catalog[#catalog + 1] = {
        id = info.id,
        label = info.label,
        displayName = info.displayName,
        sha1 = info.sha1,
        gameCode = info.gameCode,
        expectedSize = info.expectedSize,
      }
    end
  end
  if type(order) == "table" then
    for _, versionId in ipairs(order) do
      add(source[versionId])
    end
  end
  if #catalog == 0 then
    local ids = {}
    for versionId in pairs(source) do
      ids[#ids + 1] = versionId
    end
    table.sort(ids)
    for _, versionId in ipairs(ids) do
      add(source[versionId])
    end
  end
  return catalog
end

---@class RomImporterVersions
---@field info? fun(id: string): table<string, unknown>?
---@field forSha1? fun(sha1: string): table<string, unknown>?
---@field forGameCode? fun(code: string): table<string, unknown>?

---@param opts { producer: PortemonRuntimeProducer, barrier?: userdata, expectedVersionId?: string, onComplete?: function, onProgress?: function, versions?: RomImporterVersions, cacheFactory?: function }
---@return RomImporter
function RomImporter.new(opts)
  opts = opts or {}
  if opts.producer == nil then
    Errors.raise(
      "PRODUCER_REQUIRED",
      "the importer requires the invocation-owned native producer; it never creates a private worker owner",
      {}
    )
  end
  local expectedVersionId = opts.expectedVersionId
  if expectedVersionId ~= nil then
    assert(GameVersion.VERSIONS[expectedVersionId], "unknown expected game version")
  end
  return setmetatable({
    _producer = opts.producer,
    _barrier = opts.barrier,
    _onComplete = opts.onComplete,
    _onProgress = opts.onProgress,
    _versions = opts.versions or GameVersion,
    _cacheFactory = opts.cacheFactory or function(id)
      return CacheFs.forVersion(id)
    end,
    _expectedVersionId = expectedVersionId,
    _ticket = nil,
    _ticketMode = nil,
    _verifiedSource = nil,
    _directSource = nil,
    _staged = false,
    _committed = false,
    _iconTaken = false,
    _iconPng = nil,
    _temporaryPath = nil,
    _completeFired = false,
    state = RomImporter.STATES.IDLE,
    progress = 0,
  }, RomImporter)
end

function RomImporter:status()
  local canCancel = self._ticket ~= nil and self._ticketCanCancel == true and not self._committed
  return {
    state = self.state,
    versionId = self._versionId,
    displayName = self._displayName,
    sourceName = self._sourceName,
    progress = self.progress or 0,
    stage = self._stage,
    stageLabel = self._stageLabel,
    detail = self._detail,
    report = self._report,
    error = self._error,
    errorCode = self._errorCode,
    canCancel = canCancel == true,
  }
end

function RomImporter:isBusy()
  local s = RomImporter.STATES
  return self.state == s.READING or self.state == s.VERIFYING or self.state == s.REGISTERING
end

function RomImporter:_requireNotBusy()
  if self:isBusy() then
    Errors.raise(IMPORT_ERROR_CODES.BUSY, "an import is already in progress", { state = self.state })
  end
end

function RomImporter:_cleanupTemporaryInput()
  local path = self._temporaryPath
  if path == nil then
    return
  end
  local ok, removed = pcall(love.filesystem.remove, path)
  if ok and removed ~= false then
    self._temporaryPath = nil
  end
end

local function failureFromNative(errorValue, fallbackMessage)
  if type(errorValue) == "table" then
    return Errors.new(
      errorValue.code or "ROM_IMPORT_FAILED",
      errorValue.message or fallbackMessage or "ROM import failed",
      { context = errorValue.context }
    )
  end
  if errorValue ~= nil then
    return Errors.new("ROM_IMPORT_FAILED", tostring(errorValue), {})
  end
  return Errors.new("ROM_IMPORT_FAILED", fallbackMessage or "ROM import failed", {})
end

function RomImporter:_fail(err)
  self._ticketCanCancel = false
  self._ticket = nil
  self._ticketMode = nil
  if self._verifiedSource ~= nil then
    self._verifiedSource:release()
    self._verifiedSource = nil
  end
  if self._directSource ~= nil then
    self._directSource:release()
    self._directSource = nil
  end
  self:_cleanupTemporaryInput()
  self._error = err
  self._errorCode = Errors.is(err) and err.code or nil
  self.state = RomImporter.STATES.ERROR
end

function RomImporter:_complete(report)
  self._ticket = nil
  self._ticketMode = nil
  self._ticketCanCancel = false
  self:_cleanupTemporaryInput()
  self._report = report
  self.progress = 1
  self.state = RomImporter.STATES.COMPLETE
  if not self._completeFired then
    self._completeFired = true
    if self._onComplete ~= nil then
      self._onComplete(self._versionId, report)
    end
  end
end

function RomImporter:_reportProgress(stage, stageLabel, overall)
  self._stage = stage
  self._stageLabel = stageLabel
  self.progress = overall or 0
  if self._onProgress ~= nil then
    self._onProgress({ stage = stage, stageLabel = stageLabel, overall = self.progress })
  end
end

-- Hand the verified source to the caller exactly once. Queued imports
-- persist the managed archive first; direct imports persist their
-- external binding. The returned facade owns the native handle and its
-- caller releases it exactly once.
---@return RomSource?
function RomImporter:takeVerifiedSource()
  local verified = self._verifiedSource
  if verified == nil then
    return nil
  end
  self._verifiedSource = nil
  return verified
end

---@return love.Data? taken icon PNG (owner releases), nil when unavailable
function RomImporter:takeIcon()
  local png = self._iconPng
  self._iconPng = nil
  return png
end

function RomImporter:_resetAttempt()
  self._verifiedSource = nil
  self._directSource = nil
  self._iconPng = nil
  self._iconTaken = false
  self._staged = false
  self._committed = false
  self._ticketCanCancel = false
  self._completeFired = false
  self._versionId, self._displayName, self._sourceName = nil, nil, nil
  self._report, self._error, self._errorCode = nil, nil, nil
  self._stage, self._stageLabel, self._detail = nil, nil, nil
  self.progress = 0
end

function RomImporter:_beginTicket(input, mode)
  self:_resetAttempt()
  self._sourceName = input.displayName
  local ok, ticket = pcall(function()
    return self._producer:beginSource(input, sourceCatalog(self._versions), self._expectedVersionId)
  end)
  if not ok then
    -- Admission was refused (for example the producer already owns an
    -- active intake): no ticket exists, so temporary-input ownership
    -- stays with the caller and nothing is cleaned up here.
    self._temporaryPath = nil
    self._error = failureFromNative(tostring(ticket), "source intake could not start")
    self._errorCode = self._error.code
    self.state = RomImporter.STATES.ERROR
    return nil, self._error
  end
  self._ticket = ticket
  self._ticketMode = mode
  self.state = RomImporter.STATES.READING
  self:_reportProgress("reading", "Reading ROM", 0)
  return true
end

function RomImporter:_stageManagedPaths(descriptor)
  local canonical = RomArchive.path(descriptor.romSha1)
  local icon = RomArchive.iconPath(descriptor.romSha1)
  return {
    canonical = canonical,
    stage = canonical .. ".new",
    backup = canonical .. ".bak",
    member = "game.nds",
    icon = icon,
    iconStage = icon .. ".new",
    iconBackup = icon .. ".bak",
  }
end

function RomImporter:_finishDirect(descriptor)
  local cache = self._cacheFactory(descriptor.versionId)
  local function versionInfo()
    return { id = descriptor.versionId, sha1 = descriptor.romSha1 }
  end
  local validatedRom = { versionInfo = versionInfo }
  local recordOk, recorded, recordErr = pcall(RomBinding.record, cache, validatedRom, {
    kind = descriptor.kind,
    path = descriptor.path,
    displayName = descriptor.displayName,
    zipEntry = descriptor.zipEntry,
  }, self._versions)
  if not recordOk or recorded ~= true then
    return self:_fail(failureFromNative(recordErr or recorded, "source registration failed"))
  end
  local okTake, taken = pcall(function()
    return self._ticket:takeSource()
  end)
  if not okTake or taken == nil then
    return self:_fail(failureFromNative(tostring(taken), "verified source could not be taken"))
  end
  self._verifiedSource = RomSource.wrapVerified(self._producer, taken.source, taken.descriptor)
  self._versionId = descriptor.versionId
  self._displayName = descriptor.displayName
  self:_complete({
    sha1 = descriptor.romSha1,
    kind = descriptor.kind,
    path = descriptor.path,
    zipEntry = descriptor.zipEntry,
    displayName = descriptor.displayName,
  })
end

function RomImporter:_pollTicket()
  if self._ticket == nil then
    return
  end
  local status = self._ticket:status()
  self._ticketCanCancel = status.canCancel == true
  self._versionId = status.versionId or self._versionId
  if status.state == "failed" then
    return self:_fail(failureFromNative(status.error, "ROM import failed"))
  end
  if status.state == "cancelled" then
    self._ticket = nil
    self.state = RomImporter.STATES.IDLE
    self._ticketCanCancel = false
    return
  end
  if status.state == "reading" then
    self.state = RomImporter.STATES.READING
    self:_reportProgress("reading", "Reading ROM", status.progress or 0)
    return
  end
  if status.state == "verifying" or status.state == "encoding_icon" then
    self.state = RomImporter.STATES.VERIFYING
    self:_reportProgress("verifying", "Verifying ROM", status.progress or 0.25)
    return
  end
  if status.state == "staging" then
    self.state = RomImporter.STATES.REGISTERING
    self:_reportProgress("staging", "Saving ROM", status.progress or 0.75)
    return
  end
  if status.state == "verified" and self._ticketMode == "direct" then
    self.state = RomImporter.STATES.REGISTERING
    return self:_finishDirect(status.descriptor)
  end
  if status.state == "verified" and self._ticketMode == "queued" then
    if self._staged or status.descriptor == nil then
      return
    end
    self.state = RomImporter.STATES.REGISTERING
    self:_reportProgress("staging", "Saving ROM", status.progress or 0.75)
    local paths = self:_stageManagedPaths(status.descriptor)
    local ok, stageResult = pcall(function()
      return self._ticket:stageManaged(paths)
    end)
    if not ok then
      return self:_fail(failureFromNative(tostring(stageResult), "managed source staging failed"))
    end
    self._staged = true
    return
  end
  if status.state == "staged" then
    self.state = RomImporter.STATES.REGISTERING
    self:_reportProgress("staged", "Saving ROM", status.progress or 0.9)
    if not self._iconTaken then
      self._iconTaken = true
      local okIcon, png = pcall(function()
        return self._ticket:takeIcon()
      end)
      if okIcon and png ~= nil then
        self._iconPng = png
      end
    end
    local okPermit, permit = pcall(function()
      return self._producer:sourcePermit(self._ticket, self._barrier)
    end)
    if not okPermit then
      return self:_fail(failureFromNative(tostring(permit), "source publication was not permitted"))
    end
    self._committed = true
    local okCommit, commitResult = pcall(function()
      return self._ticket:commit(permit)
    end)
    if not okCommit then
      return self:_fail(failureFromNative(tostring(commitResult), "managed source publication failed"))
    end
    return
  end
  if status.state == "complete" then
    local descriptor = status.descriptor
    local okTake, taken = pcall(function()
      return self._ticket:takeSource()
    end)
    if not okTake or taken == nil then
      return self:_fail(failureFromNative(tostring(taken), "verified source could not be taken"))
    end
    self._verifiedSource = RomSource.wrapVerified(self._producer, taken.source, taken.descriptor)
    self._versionId = taken.descriptor.versionId or self._versionId
    self._displayName = taken.descriptor.displayName
    return self:_complete({
      sha1 = taken.descriptor.romSha1,
      kind = "zip",
      path = descriptor and descriptor.path or self:_stageManagedPaths(taken.descriptor).canonical,
      zipEntry = "game.nds",
      displayName = taken.descriptor.displayName,
    })
  end
  if status.state == "committing" then
    self.state = RomImporter.STATES.REGISTERING
    self:_reportProgress("committing", "Saving ROM", status.progress or 0.95)
  end
end

function RomImporter:_finishDirectSource()
  local source = self._directSource
  if source == nil then
    return
  end
  local descriptor = source:descriptor()
  self._directSource = nil
  local cache = self._cacheFactory(descriptor.versionId)
  local function versionInfo()
    return { id = descriptor.versionId, sha1 = descriptor.romSha1 }
  end
  local validatedRom = { versionInfo = versionInfo }
  local recordOk, recorded, recordErr = pcall(RomBinding.record, cache, validatedRom, {
    kind = descriptor.kind,
    path = descriptor.path,
    displayName = descriptor.displayName,
    zipEntry = descriptor.zipEntry,
  }, self._versions)
  if not recordOk or recorded ~= true then
    source:release()
    return self:_fail(failureFromNative(recordErr or recorded, "source registration failed"))
  end
  self._verifiedSource = source
  self._versionId = descriptor.versionId
  self._displayName = descriptor.displayName
  self:_complete({
    sha1 = descriptor.romSha1,
    kind = descriptor.kind,
    path = descriptor.path,
    zipEntry = descriptor.zipEntry,
    displayName = descriptor.displayName,
  })
end

function RomImporter:update()
  if self._directSource ~= nil then
    self:_finishDirectSource()
    return
  end
  if self._ticket ~= nil then
    self:_pollTicket()
  end
end

---@param source RomSource already-verified source facade (direct flow)
function RomImporter:startSource(source)
  self:_requireNotBusy()
  assert(source ~= nil and type(source.descriptor) == "function", "startSource requires a verified source facade")
  self:_resetAttempt()
  self._directSource = source
  self._sourceName = source:displayName()
  self.state = RomImporter.STATES.VERIFYING
  self:_reportProgress("verifying", "Verifying ROM", 0.25)
end

function RomImporter:startPath(path)
  self:_requireNotBusy()
  assert(type(path) == "string" and path ~= "", "startPath requires a ROM path")
  local base = path:match("([^/\\]+)$") or path
  local format = base:lower():match("%.zip$") and "zip" or "nds"
  return self:_beginTicket({
    kind = "located",
    locator = { kind = "external_path", path = path },
    displayName = base,
    format = format,
  }, "direct")
end

function RomImporter:startDroppedFile(droppedFile)
  self:_requireNotBusy()
  assert(droppedFile ~= nil, "startDroppedFile requires a dropped file")
  if type(droppedFile) == "userdata" then
    local name = droppedFile:getFilename() or "dropped.nds"
    local format = name:lower():match("%.zip$") and "zip" or "nds"
    return self:_beginTicket({
      kind = "located",
      locator = { kind = "dropped_file", file = droppedFile },
      displayName = name,
      format = format,
    }, "direct")
  end
  local opened = droppedFile:open("r")
  if not opened then
    return self:_fail(Errors.new("ROM_OPEN_FAILED", "dropped file could not be opened", {}))
  end
  local data = droppedFile:read()
  droppedFile:close()
  if data == nil then
    return self:_fail(Errors.new("ROM_READ_FAILED", "dropped file could not be read", {}))
  end
  local name = droppedFile:getFilename() or "dropped.nds"
  local format = name:lower():match("%.zip$") and "zip" or "nds"
  return self:_beginTicket({ kind = "bytes", data = data, displayName = name, format = format }, "direct")
end

function RomImporter:filedropped(droppedFile)
  self:_requireNotBusy()
  local name = ""
  if type(droppedFile) == "userdata" then
    name = droppedFile:getFilename() or ""
  elseif type(droppedFile) == "table" and type(droppedFile.getFilename) == "function" then
    name = droppedFile:getFilename() or ""
  end
  if not name:lower():match("%.nds$") and not name:lower():match("%.zip$") then
    return self:_fail(
      Errors.new(IMPORT_ERROR_CODES.NOT_NDS, "dropped file is not a .nds or .zip ROM: " .. name, { name = name })
    )
  end
  self:startDroppedFile(droppedFile)
end

function RomImporter:queuePath(path, _)
  self:_requireNotBusy()
  assert(type(path) == "string" and path ~= "", "queuePath requires a ROM path")
  local base = path:match("([^/\\]+)$") or path
  local format = base:lower():match("%.zip$") and "zip" or "nds"
  return self:_beginTicket({
    kind = "located",
    locator = { kind = "external_path", path = path },
    displayName = base,
    format = format,
  }, "queued")
end

-- Accept one completed private picker stage. Path shape, regular-file
-- existence, and busy rejection happen before ownership transfers. Once
-- true is returned, later failures and cleanup belong to the importer.
---@param relativePath string confined imports/<token>.nds|.zip path
---@param _ unknown caller correlation (discarded)
---@return boolean? accepted
---@return Errors.Error? rejection
function RomImporter:queueTemporaryPath(relativePath, _)
  if self:isBusy() then
    return nil, Errors.new(IMPORT_ERROR_CODES.BUSY, "an import is already in progress", { state = self.state })
  end
  local token, extension
  if type(relativePath) == "string" then
    token, extension = relativePath:match("^imports/([A-Za-z0-9_-]+)%.([A-Za-z]+)$")
  end
  if token == nil or (extension:lower() ~= "nds" and extension:lower() ~= "zip") then
    return nil,
      Errors.new("ROM_IMPORT_REQUEST_INVALID", "temporary import path is not an owned imports/ stage", {
        path = relativePath,
      })
  end
  local infoOk, info = pcall(love.filesystem.getInfo, relativePath)
  if not infoOk or info == nil or info.type ~= "file" then
    return nil, Errors.new("ROM_OPEN_FAILED", "temporary import stage is not a readable file", { path = relativePath })
  end
  self._temporaryPath = relativePath
  local started = self:_beginTicket({
    kind = "located",
    locator = { kind = "owned_temporary", relativePath = relativePath },
    displayName = relativePath:match("([^/]+)$") or relativePath,
    format = extension:lower(),
  }, "queued")
  if started ~= true then
    return nil, self._error
  end
  return true
end

local function queuedDropName(name)
  if type(name) ~= "string" or name == "" then
    return nil
  end
  local base = (name:gsub("\\", "/"):match("([^/]+)$")) or name
  local clean = base:gsub("[%c]", "?")
  if clean == "" then
    return nil
  end
  return clean
end

function RomImporter:queueDroppedFile(droppedFile, _)
  self:_requireNotBusy()
  assert(droppedFile ~= nil, "queueDroppedFile requires a dropped file")
  local name = ""
  if type(droppedFile) == "userdata" then
    name = droppedFile:getFilename() or ""
  elseif type(droppedFile) == "table" and type(droppedFile.getFilename) == "function" then
    name = droppedFile:getFilename() or ""
  end
  if not name:lower():match("%.nds$") and not name:lower():match("%.zip$") then
    return self:_fail(
      Errors.new(IMPORT_ERROR_CODES.NOT_NDS, "dropped file is not a .nds or .zip ROM: " .. name, { name = name })
    )
  end
  if type(droppedFile) == "userdata" then
    local format = name:lower():match("%.zip$") and "zip" or "nds"
    return self:_beginTicket({
      kind = "located",
      locator = { kind = "dropped_file", file = droppedFile },
      displayName = queuedDropName(name) or name,
      format = format,
    }, "queued")
  end
  local opened = droppedFile:open("r")
  if not opened then
    return self:_fail(Errors.new("ROM_OPEN_FAILED", "dropped file could not be opened", { name = name }))
  end
  local data = droppedFile:read()
  droppedFile:close()
  if data == nil then
    return self:_fail(Errors.new("ROM_READ_FAILED", "dropped file could not be read", { name = name }))
  end
  local format = name:lower():match("%.zip$") and "zip" or "nds"
  return self:_beginTicket({
    kind = "bytes",
    data = data,
    displayName = queuedDropName(name) or name,
    format = format,
  }, "queued")
end

-- Cancel the live ticket without blocking: the native ticket abandons
-- publication and cleans its owned stages. A committed attempt is never
-- cancellable. Direct imports and idle importers are untouched.
function RomImporter:cancelQueued()
  if self._ticket == nil then
    if self._directSource ~= nil then
      self._directSource:release()
      self._directSource = nil
    end
    self.state = RomImporter.STATES.IDLE
    return
  end
  if self._committed then
    return
  end
  pcall(function()
    return self._ticket:cancel()
  end)
  self._ticket = nil
  self._ticketMode = nil
  self._ticketCanCancel = false
  self:_cleanupTemporaryInput()
  self.state = RomImporter.STATES.IDLE
end

-- Release this facade's references. The borrowed producer is owned by
-- the process invoker and is never shut down here.
function RomImporter:close()
  if self._ticket ~= nil and not self._committed then
    pcall(function()
      return self._ticket:cancel()
    end)
  end
  self._ticket = nil
  self._ticketMode = nil
  if self._verifiedSource ~= nil then
    self._verifiedSource:release()
    self._verifiedSource = nil
  end
  if self._directSource ~= nil then
    self._directSource:release()
    self._directSource = nil
  end
  if self._iconPng ~= nil then
    self._iconPng:release()
    self._iconPng = nil
  end
  self:_cleanupTemporaryInput()
  self.state = RomImporter.STATES.IDLE
end

RomImporter.dispose = RomImporter.close

return RomImporter
