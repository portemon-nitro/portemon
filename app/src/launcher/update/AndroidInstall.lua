-- Private Android full-package installation adapter behind the platform
-- dispatch. It maps the narrow packaged-host installer bridge exposed
-- through love.system onto the shared installer status contract. The
-- operating system owns package replacement and signature enforcement;
-- this adapter only starts one owned session per explicit attempt, polls
-- its latest status, and reports an interrupted session at startup. It
-- never installs into a debug host, never touches user data, and never
-- commits a package that failed identity preflight.

local AndroidInstall = {}

local Release = require("app.src.launcher.update.Release")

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
---@field candidate { version: string, assetName: string, size: integer, sha256: string }? frozen release candidate carried by the attempt, nil for a recovered native session
---@field relativePath string attempt-owned stage path streamed to the session
---@field version string selected full version carried by the session
---@field size integer exact staged byte count streamed to the session, 0 when unknown after recovery
---@field sha256 string lowercase digest verified while streaming, zeros when unknown after recovery
---@field committed boolean true past the irreversible handoff point (historical fact, never a live-ownership proof)
---@field recovered boolean? true for a process-death recovery stub that owns no staged bytes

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
  return Release.assetName(version, "android")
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
  if nativeState == "working" or nativeState == "committed" then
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
  -- Committed is a historical irreversible-boundary fact, never a
  -- live-ownership proof: terminal states still retire the owner below.
  local committed = native.committed == true or record.committed == true
  if native.committed == true then
    record.committed = true
  end
  local live = state == "working" or state == "authorization" or state == "confirm"
  local operation = {
    state = state,
    message = message,
    cancellable = live and native.cancellable ~= false and not committed,
    -- Continue is offered only when the native owner reports an explicit
    -- resume; the authorization gate is the only Lua-inferred exception.
    canContinue = native.canContinue == true or state == "authorization",
    committed = committed or nil,
  }
  if type(native.progress) == "number" and native.progress == native.progress then
    operation.progress = math.max(0, math.min(1, native.progress))
  end
  return operation
end

---@param state string mapped contract state
---@return boolean true while the attempt still owns installer work
local function isTerminalState(state)
  return state == "complete" or state == "cancelled" or state == "error"
end

---@param attemptId string
---@param operation InstallOperation
local function retireIfTerminal(attemptId, operation)
  if isTerminalState(operation.state) then
    _attempts[attemptId] = nil
    if _recovered ~= nil and _recovered.attemptId == attemptId then
      _recovered = nil
    end
  end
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
    local staleId = _recovered.attemptId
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
        -- Drop the recovery-owned stub for the stale attempt so a settled
        -- record never blocks a fresh install. Live sessions keep their
        -- _attempts owner; only recovery stubs carry the marker.
        local stale = _attempts[staleId]
        if stale ~= nil and stale.recovered == true then
          _attempts[staleId] = nil
        end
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
  -- Only a live owned session blocks a fresh attempt; terminal owners are
  -- retired on poll/continue, so a denied or failed install never blocks
  -- its retry in the same process.
  for otherId, _ in pairs(_attempts) do
    if otherId ~= attemptId then
      local liveSystem = bridge()
      local liveNative = nil
      if liveSystem ~= nil then
        local liveOk, polled = pcall(liveSystem.pollAndroidUpdate, otherId)
        if liveOk then
          liveNative = polled
        end
      end
      local liveState = type(liveNative) == "table" and AndroidInstall.mapStatus(liveNative.state) or "working"
      if liveNative == nil or liveState == "working" or liveState == "authorization" or liveState == "confirm" then
        return {
          state = "error",
          message = "an installed update is still settling; wait for the system to finish it",
          cancellable = false,
        }
      end
      -- A terminal native record the Lua owner has not retired yet still
      -- releases its claim so the retry below can proceed.
      _attempts[otherId] = nil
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
    committed = false,
    recovered = false,
  }
  _attempts[attemptId] = record
  local poll = system.pollAndroidUpdate
  local pollOk, native = pcall(poll, attemptId)
  if not pollOk then
    _attempts[attemptId] = nil
    return { state = "error", message = "the installer status is unavailable", cancellable = true }
  end
  local first = operationFor(record, native)
  retireIfTerminal(attemptId, first)
  return first
end

--- Polls the latest status for one attempt. Unknown attempts fail closed;
--- they never observe another attempt's work.
---@param attemptId string
---@return InstallOperation
function AndroidInstall.poll(attemptId)
  local record = _attempts[attemptId]
  if record == nil then
    -- No static replay: the live owner is the single authority. A cached
    -- recovery without its owner is stale, so release it and fail closed.
    if _recovered ~= nil and _recovered.attemptId == attemptId then
      _recovered = nil
    end
    return { state = "error", message = "no installer session owns this attempt", cancellable = false }
  end
  local system = bridge()
  if system == nil then
    return { state = "error", message = "the packaged host installs this release", cancellable = false }
  end
  local ok, native = pcall(system.pollAndroidUpdate, attemptId)
  if not ok then
    -- A transient bridge failure never settles or releases live ownership:
    -- keep polling the owned session instead of discarding its denial
    -- reason or permitting a conflicting retry.
    return { state = "working", cancellable = true }
  end
  if type(native) ~= "table" then
    return { state = "working", cancellable = true }
  end
  -- Terminal settlement retires the Lua owner even for a historically
  -- committed session; only live work keeps its claim for a retry gate.
  if type(native) == "table" then
    local mapped = AndroidInstall.mapStatus(native.state)
    if isTerminalState(mapped) then
      local terminal = operationFor(record, native)
      retireIfTerminal(attemptId, terminal)
      return terminal
    end
  end
  local operation = operationFor(record, native)
  retireIfTerminal(attemptId, operation)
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
    -- A refused resume never retires live ownership: re-read the native
    -- owner and preserve its live state so the controller keeps polling
    -- the still-owned session instead of deleting its bytes. Only an
    -- authoritatively terminal owner releases the claim below.
    local liveSystem = bridge()
    local liveNative = nil
    if liveSystem ~= nil then
      local liveOk, polled = pcall(liveSystem.pollAndroidUpdate, attemptId)
      if liveOk then
        liveNative = polled
      end
    end
    if type(liveNative) == "table" then
      local liveMapped = AndroidInstall.mapStatus(liveNative.state)
      if liveMapped == "working" or liveMapped == "authorization" or liveMapped == "confirm" then
        local preserved = operationFor(record, liveNative)
        if preserved.message == nil then
          preserved.message = detail
        end
        return preserved
      end
      if liveMapped == "complete" or liveMapped == "cancelled" or liveMapped == "error" then
        local terminal = operationFor(record, liveNative)
        retireIfTerminal(attemptId, terminal)
        return terminal
      end
    end
    return { state = "error", message = detail, cancellable = true }
  end
  local pollOk, native = pcall(system.pollAndroidUpdate, attemptId)
  if not pollOk then
    return { state = "error", message = "the installer status is unavailable", cancellable = true }
  end
  local operation = operationFor(record, native)
  retireIfTerminal(attemptId, operation)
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
  local sessionState = type(record.sessionState) == "string" and record.sessionState or "working"
  -- A committed native session outlives the Lua process: own it by ID and
  -- reconcile through live native status, never through a frozen snapshot.
  -- Committed is historical; cancellability is derived explicitly so an
  -- explicit false is never replaced by a fallback true.
  local committed = sessionState == "committed" or record.committed == true
  local resolvedState = committed and "committed" or sessionState
  local cancellable
  if committed then
    cancellable = false
  elseif record.cancellable == false then
    cancellable = false
  elseif record.cancellable == true then
    cancellable = true
  else
    cancellable = resolvedState == "authorization" or resolvedState == "confirm"
  end
  -- Continue is offered only when the native owner reports an explicit
  -- resume; the bridge already withholds it for a confirm whose system
  -- intent was lost across process death.
  local canContinue = record.canContinue == true and resolvedState ~= "committed"
  local copy = {
    attemptId = record.attemptId,
    version = record.version,
    sessionState = resolvedState,
    expectedCode = record.expectedCode,
    currentCode = record.currentCode,
    cancellable = cancellable,
    canContinue = canContinue,
    message = type(record.message) == "string" and record.message or nil,
  }
  if not isLive(copy.sessionState) then
    if _recovered ~= nil and _recovered.attemptId == copy.attemptId then
      _recovered = nil
    end
    return nil
  end
  _recovered = copy
  -- Restore the live owner by ID so poll/continue/cancel query the native
  -- session instead of replaying a static snapshot indefinitely. The stub
  -- carries no invented package bytes: the native session owns its bytes
  -- and the committed flag is historical, not a live-ownership proof.
  if _attempts[copy.attemptId] == nil then
    _attempts[copy.attemptId] = {
      candidate = nil,
      relativePath = "",
      version = copy.version,
      size = 0,
      sha256 = string.rep("0", 64),
      committed = committed,
      recovered = true,
    }
  else
    _attempts[copy.attemptId].committed = _attempts[copy.attemptId].committed or committed
    _attempts[copy.attemptId].recovered = true
  end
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
