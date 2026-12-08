-- Private Android full-package installation adapter behind the platform
-- dispatch. It maps the narrow packaged-host installer bridge exposed
-- through love.system onto the shared installer status contract. The
-- operating system owns package replacement and signature enforcement;
-- this adapter only starts one owned session per explicit attempt, polls
-- its latest status, and reports an interrupted session at startup. It
-- never installs into a debug host, never touches user data, and never
-- commits a package that failed identity preflight.

local AndroidInstall = {}

---@class AndroidInstallRecord
---@field attemptId string opaque attempt identity owning the session
---@field version string selected full version carried by the session
---@field sessionState string latest native session state, never a guess
---@field expectedCode integer? package code the session installs
---@field currentCode integer? package code observed before replacement
---@field cancellable boolean? true while the session can still be abandoned
---@field canContinue boolean? true while an explicit Continue applies
---@field message string? concise native detail for the operation view

---@class AndroidInstallAttempt
---@field candidate { version: string, assetName: string, size: integer, sha256: string } frozen release candidate carried by the attempt
---@field relativePath string attempt-owned stage path streamed to the session
---@field version string selected full version carried by the session
---@field size integer exact staged byte count streamed to the session
---@field sha256 string lowercase digest verified while streaming
---@field seenAuth boolean true once the host demanded its settings gate
---@field confirmShown boolean true once the system confirmation surfaced
---@field confirmed boolean true once the foreground confirmation resolved
---@field committed boolean true past the irreversible handoff point

local _attempts = {} ---@type table<string, AndroidInstallAttempt>
local _recovered = nil ---@type AndroidInstallRecord?

-- Failure reasons the system installer reports for one session. Aborted work
-- reads as an explicit cancellation; every other refusal stays recoverable
-- with a retry, a return, or the release page.
local FAILURE_STATES = {
  aborted = "cancelled",
  blocked = "error",
  conflict = "error",
  incompatible = "error",
  invalid = "error",
  storage = "error",
  failure = "error",
}

-- Session states that still own installer work. Terminal states clear the
-- outstanding record instead of blocking later attempts.
local LIVE_STATES = {
  authorization = true,
  working = true,
  confirm = true,
  committed = true,
  pending = true,
}

---@class AndroidInstallSystem: love.system
---@field startAndroidUpdate function packaged session start
---@field pollAndroidUpdate function latest session status poll
---@field continueAndroidUpdate function authorization gate resume
---@field cancelAndroidUpdate function pre-commit session retirement
---@field recoverAndroidUpdate function outstanding session recovery

---@return AndroidInstallSystem? packaged-host bridge when every installer entrypoint exists
local function bridge()
  if love == nil or love.system == nil then
    return nil
  end
  local system = love.system
  ---@cast system AndroidInstallSystem
  if type(system.startAndroidUpdate) ~= "function" then
    return nil
  end
  if type(system.pollAndroidUpdate) ~= "function" then
    return nil
  end
  if type(system.continueAndroidUpdate) ~= "function" then
    return nil
  end
  if type(system.cancelAndroidUpdate) ~= "function" then
    return nil
  end
  if type(system.recoverAndroidUpdate) ~= "function" then
    return nil
  end
  return system
end

--- Reports whether the packaged host exposes the installer bridge.
---@return boolean
function AndroidInstall.bridgePresent()
  return bridge() ~= nil
end

--- Reports the install capability on this host. Automatic only when the
--- packaged host exposes every installer entrypoint; anything else stays
--- on the release page path.
---@return string "automatic"|"manual"
function AndroidInstall.mode()
  if bridge() == nil then
    return "manual"
  end
  return "automatic"
end

---@param value unknown
---@return boolean
local function isAttemptId(value)
  return type(value) == "string" and #value >= 2 and value:match("^[0-9a-f]+$") ~= nil
end

---@param value unknown
---@return boolean
local function isDigest(value)
  return type(value) == "string" and #value == 64 and value:match("^[0-9a-fA-F]+$") ~= nil
end

---@param version unknown
---@return string? exact Android asset file name for the version
local function assetFor(version)
  if type(version) ~= "string" or version == "" then
    return nil
  end
  return "portemon-nitro-v" .. version .. "-android.apk"
end

--- Reports whether one candidate belongs to the Android installer. Other
--- platform assets never enter this backend.
---@param candidate unknown
---@return boolean
function AndroidInstall.shouldHandle(candidate)
  if type(candidate) ~= "table" then
    return false
  end
  local asset = assetFor(candidate.version)
  return asset ~= nil and candidate.assetName == asset
end

---@param candidate unknown
---@param packagePath unknown
---@param attemptId unknown
---@return string? failure reason, nil when the handoff arguments are exact
local function validateHandoff(candidate, packagePath, attemptId)
  if not isAttemptId(attemptId) then
    return "the update attempt identity is malformed"
  end
  if type(candidate) ~= "table" then
    return "the update candidate is malformed"
  end
  local expected = assetFor(candidate.version)
  if expected == nil or candidate.assetName ~= expected then
    return "the update candidate is not an exact Android package"
  end
  if type(candidate.size) ~= "number" or candidate.size % 1 ~= 0 or candidate.size <= 0 then
    return "the update candidate carries no exact byte count"
  end
  if not isDigest(candidate.sha256) then
    return "the update candidate carries no exact digest"
  end
  if type(packagePath) ~= "table" then
    return "the verified package path is malformed"
  end
  if packagePath.relative ~= "updates/" .. attemptId .. "/" .. expected then
    return "the installer only streams its own staged package"
  end
  if packagePath.absolute ~= nil and type(packagePath.absolute) ~= "string" then
    return "the verified package path is malformed"
  end
  return nil
end

---@param sessionState unknown
---@return boolean true while the session still owns installer work
local function isLive(sessionState)
  return type(sessionState) == "string" and LIVE_STATES[sessionState] == true
end

--- Maps one native installer state onto the shared attempt contract.
--- Unknown states fail closed as errors, never as silent progress.
---@param nativeState unknown
---@return string working|authorization|confirm|error|cancelled|complete
function AndroidInstall.mapStatus(nativeState)
  if nativeState == "working" then
    return "working"
  end
  if nativeState == "authorization" then
    return "authorization"
  end
  if nativeState == "confirm" or nativeState == "pending" then
    return "confirm"
  end
  if nativeState == "complete" or nativeState == "success" then
    return "complete"
  end
  if nativeState == "cancelled" or nativeState == "aborted" then
    return "cancelled"
  end
  if nativeState == "error" then
    return "error"
  end
  if type(nativeState) == "string" and FAILURE_STATES[nativeState] ~= nil then
    return FAILURE_STATES[nativeState]
  end
  return "error"
end

---@param record AndroidInstallAttempt
---@param native unknown latest native poll result, nil while staging runs
---@return InstallOperation shared operation for the native result
local function operationFor(record, native)
  if type(native) ~= "table" then
    return { state = "working", cancellable = true }
  end
  local state = AndroidInstall.mapStatus(native.state)
  local message = nil
  if type(native.message) == "string" and native.message ~= "" then
    message = native.message
  end
  local committed = native.committed == true
  if committed then
    record.committed = true
  end
  local operation = {
    state = state,
    message = message,
    cancellable = native.cancellable ~= false and not committed and not record.committed,
    canContinue = native.canContinue == true or state == "authorization" or state == "confirm",
    committed = committed or record.committed or nil,
  }
  if type(native.progress) == "number" and native.progress == native.progress then
    operation.progress = math.max(0, math.min(1, native.progress))
  end
  if state == "authorization" then
    record.seenAuth = true
    operation.canContinue = true
  end
  return operation
end

--- Starts one owned installer session for an explicit attempt. Exactly one
--- bridge session starts per call; identity preflight or an outstanding
--- committed session refuses before anything native begins.
---@param candidate { version: string, assetName: string, size: integer, sha256: string }
---@param packagePath { relative: string, absolute: string? }
---@param attemptId string
---@return InstallOperation
function AndroidInstall.start(candidate, packagePath, attemptId)
  local failure = validateHandoff(candidate, packagePath, attemptId)
  if failure ~= nil then
    return { state = "error", message = failure, cancellable = false }
  end
  ---@cast attemptId string
  -- Reconcile the cached recovery against the live native record before
  -- refusing: a process that died and came back with no outstanding
  -- session must never block a fresh explicit attempt on stale memory.
  if _recovered ~= nil and _recovered.attemptId ~= attemptId then
    local fresh = bridge()
    if fresh ~= nil then
      local freshOk, freshRecord = pcall(fresh.recoverAndroidUpdate)
      if freshOk and type(freshRecord) == "table" and isAttemptId(freshRecord.attemptId) then
        _recovered = {
          attemptId = freshRecord.attemptId,
          version = type(freshRecord.version) == "string" and freshRecord.version or _recovered.version,
          sessionState = type(freshRecord.sessionState) == "string" and freshRecord.sessionState or "working",
          expectedCode = freshRecord.expectedCode,
          currentCode = freshRecord.currentCode,
          cancellable = freshRecord.cancellable,
          canContinue = freshRecord.canContinue,
          message = type(freshRecord.message) == "string" and freshRecord.message or nil,
        }
      else
        _recovered = nil
      end
    end
  end
  if _recovered ~= nil and _recovered.attemptId ~= attemptId and isLive(_recovered.sessionState) then
    return {
      state = "error",
      message = "an installed update is still settling; wait for the system to finish it",
      cancellable = false,
    }
  end
  for otherId, other in pairs(_attempts) do
    if otherId ~= attemptId and other.committed then
      return {
        state = "error",
        message = "an installed update is still settling; wait for the system to finish it",
        cancellable = false,
      }
    end
  end
  local system = bridge()
  if system == nil then
    return { state = "manual", message = "the packaged host installs this release", cancellable = true }
  end
  local start = system.startAndroidUpdate
  local ok, accepted =
    pcall(start, packagePath.relative, attemptId, candidate.version, candidate.size, candidate.sha256)
  if not ok or accepted ~= true then
    local detail = "the installer refused the verified package"
    if ok and type(accepted) == "string" and accepted ~= "" then
      detail = accepted
    end
    return { state = "error", message = detail, cancellable = true }
  end
  local record = {
    candidate = candidate,
    relativePath = packagePath.relative,
    version = candidate.version,
    size = candidate.size,
    sha256 = candidate.sha256,
    seenAuth = false,
    confirmShown = false,
    confirmed = false,
    committed = false,
  }
  _attempts[attemptId] = record
  local poll = system.pollAndroidUpdate
  local pollOk, native = pcall(poll, attemptId)
  if not pollOk then
    _attempts[attemptId] = nil
    return { state = "error", message = "the installer status is unavailable", cancellable = true }
  end
  return operationFor(record, native)
end

--- Polls the latest status for one attempt. Unknown attempts fail closed;
--- they never observe another attempt's work.
---@param attemptId string
---@return InstallOperation
function AndroidInstall.poll(attemptId)
  local record = _attempts[attemptId]
  if record == nil then
    if _recovered ~= nil and _recovered.attemptId == attemptId then
      return {
        state = AndroidInstall.mapStatus(_recovered.sessionState),
        message = _recovered.message,
        cancellable = _recovered.cancellable ~= false,
        canContinue = _recovered.canContinue == true,
      }
    end
    return { state = "error", message = "no installer session owns this attempt", cancellable = false }
  end
  local system = bridge()
  if system == nil then
    return { state = "error", message = "the packaged host installs this release", cancellable = false }
  end
  local ok, native = pcall(system.pollAndroidUpdate, attemptId)
  if not ok then
    return { state = "error", message = "the installer status is unavailable", cancellable = not record.committed }
  end
  local operation = operationFor(record, native)
  if operation.committed then
    return operation
  end
  -- The system confirmation follows a granted settings gate and a staged
  -- session. The adapter surfaces it exactly once as an explicit confirm
  -- state; the foreground request that resolves it runs through continue.
  if operation.state == "working" and record.seenAuth and not record.confirmShown and not record.confirmed then
    record.confirmShown = true
    return {
      state = "confirm",
      message = operation.message or "the system asks to confirm the installation",
      cancellable = true,
      canContinue = true,
    }
  end
  if operation.state == "complete" or operation.state == "cancelled" or operation.state == "error" then
    _attempts[attemptId] = nil
    if _recovered ~= nil and _recovered.attemptId == attemptId then
      _recovered = nil
    end
  end
  return operation
end

--- Resumes one attempt from its settings gate or its system confirmation.
--- Returning from settings never implies the grant; the authorization is
--- rechecked before anything proceeds.
---@param attemptId string
---@return InstallOperation
function AndroidInstall.continue(attemptId)
  local record = _attempts[attemptId]
  if record == nil then
    return { state = "error", message = "no installer session owns this attempt", cancellable = false }
  end
  local system = bridge()
  if system == nil then
    return { state = "error", message = "the packaged host installs this release", cancellable = false }
  end
  local ok, accepted = pcall(system.continueAndroidUpdate, attemptId)
  if not ok or accepted ~= true then
    local detail = "the installer refused to resume this attempt"
    if ok and type(accepted) == "string" and accepted ~= "" then
      detail = accepted
    end
    return { state = "error", message = detail, cancellable = not record.committed }
  end
  local pollOk, native = pcall(system.pollAndroidUpdate, attemptId)
  if not pollOk then
    return { state = "error", message = "the installer status is unavailable", cancellable = not record.committed }
  end
  local operation = operationFor(record, native)
  if operation.committed then
    return operation
  end
  if record.confirmShown and not record.confirmed and operation.state == "working" then
    record.confirmed = true
  end
  if operation.state == "complete" or operation.state == "cancelled" or operation.state == "error" then
    _attempts[attemptId] = nil
    if _recovered ~= nil and _recovered.attemptId == attemptId then
      _recovered = nil
    end
  end
  return operation
end

--- Retires one attempt before its irreversible commit. Committed sessions
--- belong to the operating system and can no longer be abandoned.
---@param attemptId string
---@return boolean true only when nothing native survives the cancel
function AndroidInstall.cancel(attemptId)
  local record = _attempts[attemptId]
  if record == nil then
    return false
  end
  if record.committed then
    return false
  end
  local system = bridge()
  if system == nil then
    return false
  end
  local ok, accepted = pcall(system.cancelAndroidUpdate, attemptId)
  if not ok or accepted ~= true then
    return false
  end
  _attempts[attemptId] = nil
  if _recovered ~= nil and _recovered.attemptId == attemptId and not isLive(_recovered.sessionState) then
    _recovered = nil
  end
  return true
end

--- Reports whether one attempt still owns installer work.
---@param attemptId unknown
---@return boolean
function AndroidInstall.handlesAttempt(attemptId)
  if type(attemptId) ~= "string" then
    return false
  end
  if _attempts[attemptId] ~= nil then
    return true
  end
  return _recovered ~= nil and _recovered.attemptId == attemptId
end

--- Exposes an installer session that survived the process death, if any.
--- Terminal records resolve to nil so ordinary boots never stall on a
--- session the system already settled.
---@return AndroidInstallRecord?
function AndroidInstall.recover()
  local system = bridge()
  if system == nil then
    return nil
  end
  local ok, record = pcall(system.recoverAndroidUpdate)
  if not ok or type(record) ~= "table" then
    return nil
  end
  if not isAttemptId(record.attemptId) then
    return nil
  end
  if type(record.version) ~= "string" or record.version == "" then
    return nil
  end
  local copy = {
    attemptId = record.attemptId,
    version = record.version,
    sessionState = type(record.sessionState) == "string" and record.sessionState or "working",
    expectedCode = record.expectedCode,
    currentCode = record.currentCode,
    cancellable = record.cancellable,
    canContinue = record.canContinue,
    message = type(record.message) == "string" and record.message or nil,
  }
  if not isLive(copy.sessionState) then
    if _recovered ~= nil and _recovered.attemptId == copy.attemptId then
      _recovered = nil
    end
    return nil
  end
  _recovered = copy
  return {
    attemptId = copy.attemptId,
    version = copy.version,
    sessionState = copy.sessionState,
    expectedCode = copy.expectedCode,
    currentCode = copy.currentCode,
    cancellable = copy.cancellable,
    canContinue = copy.canContinue,
    message = copy.message,
  }
end

--- Retires noncommitted adapter state. Native sessions owned by the
--- operating system persist independently of this record.
function AndroidInstall.dispose()
  _attempts = {}
  _recovered = nil
end

return AndroidInstall
