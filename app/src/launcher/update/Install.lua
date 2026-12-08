-- Single private platform dispatch and browser fallback for updates.
-- Hosts without an automatic backend resolve to the manual path: the
-- exact selected release page opens in the browser with reinstall
-- guidance. Android dispatches to its owned package session backend when
-- the packaged host exposes the installer bridge.

local AndroidInstall = require("app.src.launcher.update.AndroidInstall")

local Install = {}

---@class InstallOperation
---@field state string working|manual|authorization|confirm|error|cancelled|complete|exit
---@field message string? human-readable detail for the operation view
---@field progress number? determinate 0..1 progress when known
---@field cancellable boolean? true while the operation can still be retired
---@field canContinue boolean? true while an explicit Continue applies
---@field committed boolean? true past the irreversible handoff point

---@param first unknown self when called as a method, the host otherwise
---@param second unknown the host when called as a method, nil otherwise
---@return string host name
local function hostOf(first, second)
  if second ~= nil then
    return second
  end
  return first
end

---@param first unknown self when called as a method, the candidate otherwise
---@param second unknown the candidate when called as a method
---@return { releaseUrl: string } candidate record
local function candidateOf(first, second)
  if second ~= nil then
    return second
  end
  return first
end

--- Reports the install capability for one host. Android is automatic only
--- when the packaged host exposes the installer bridge; every other host
--- stays manual, and Apple hosts stay manual by policy.
---@param first unknown
---@param second unknown?
---@return string "automatic"|"manual"
function Install.mode(first, second)
  if hostOf(first, second) == "android" then
    return AndroidInstall.mode()
  end
  return "manual"
end

Install.installMode = Install.mode

---@param candidate { releaseUrl: string } frozen release candidate
---@return string exact selected release page, never a different version
local function pageOf(candidate)
  assert(
    type(candidate) == "table" and type(candidate.releaseUrl) == "string",
    "the manual path needs its release page"
  )
  return candidate.releaseUrl
end

--- Opens the exact selected release page for manual reinstall.
---@param first unknown
---@param second unknown?
---@return boolean true when the browser accepted the exact page
function Install.openRelease(first, second)
  local candidate = candidateOf(first, second)
  local url = pageOf(candidate)
  if love == nil or love.system == nil or type(love.system.openURL) ~= "function" then
    return false
  end
  local ok, opened = pcall(love.system.openURL, url)
  return ok and opened == true
end

---@param a unknown self or candidate
---@param b unknown candidate or package path
---@param c unknown package path or attempt identity
---@param d unknown attempt identity when called as a method
---@return { candidate: ReleaseCandidate?, packagePath: UpdaterPackagePath?, attemptId: string? }
local function handoffOf(a, b, c, d)
  if a == Install then
    return { candidate = b, packagePath = c, attemptId = d }
  end
  return { candidate = a, packagePath = b, attemptId = c }
end

--- Starts one update operation. Android hands its verified package to the
--- owned installer session; every other host reports the manual path and
--- never downloads, verifies, or installs.
---@param a unknown self or candidate
---@param b unknown candidate or package path
---@param c unknown package path or attempt identity
---@param d unknown attempt identity when called as a method
---@return InstallOperation
function Install.start(a, b, c, d)
  local handoff = handoffOf(a, b, c, d)
  if
    type(handoff.attemptId) == "string"
    and AndroidInstall.shouldHandle(handoff.candidate)
    and AndroidInstall.bridgePresent()
  then
    local ok, result = pcall(AndroidInstall.start, handoff.candidate, handoff.packagePath, handoff.attemptId)
    if ok and type(result) == "table" and type(result.state) == "string" then
      return result
    end
    return { state = "error", message = "the installer refused the verified package", cancellable = true }
  end
  local candidate = handoff.candidate
  ---@cast candidate { releaseUrl: string }
  local url = pageOf(candidate)
  return {
    state = "manual",
    message = "Reinstall from the release page; your data stays in place: " .. url,
    cancellable = true,
  }
end

---@param a unknown self or attempt identity
---@param b unknown attempt identity when called as a method
---@return string? attempt identity
local function attemptOf(a, b)
  if a == Install then
    if type(b) == "string" then
      return b
    end
    return nil
  end
  if type(a) == "string" then
    return a
  end
  return nil
end

---@param attemptId string?
---@return boolean true while the Android backend owns the attempt
local function androidOwns(attemptId)
  if type(attemptId) ~= "string" then
    return false
  end
  if AndroidInstall.handlesAttempt(attemptId) then
    return true
  end
  return AndroidInstall.bridgePresent() and attemptId:match("^[0-9a-f]+$") ~= nil
end

--- Polls the latest status for one attempt. Android polls its owned
--- session; manual operations have no background work, so the manual
--- state simply persists.
---@param a unknown self or attempt identity
---@param b unknown attempt identity when called as a method
---@return InstallOperation
function Install.poll(a, b)
  local attemptId = attemptOf(a, b)
  if androidOwns(attemptId) then
    ---@cast attemptId string
    local ok, result = pcall(AndroidInstall.poll, attemptId)
    if ok and type(result) == "table" and type(result.state) == "string" then
      return result
    end
    return { state = "error", message = "the installer status is unavailable", cancellable = false }
  end
  return { state = "manual", cancellable = true }
end

--- Retires one attempt before any irreversible commit. Android abandons
--- its owned session while pre-commit; manual work commits nothing, so
--- cancellation always succeeds.
---@param a unknown self or attempt identity
---@param b unknown attempt identity when called as a method
---@return boolean
function Install.cancel(a, b)
  local attemptId = attemptOf(a, b)
  if androidOwns(attemptId) then
    ---@cast attemptId string
    local ok, accepted = pcall(AndroidInstall.cancel, attemptId)
    return ok and accepted == true
  end
  return true
end

--- Resumes one attempt from its authorization or confirmation state.
--- Android rechecks the authorization before anything proceeds; manual
--- work has no authorization gate, so there is nothing to resume.
---@param a unknown self or attempt identity
---@param b unknown attempt identity when called as a method
---@return InstallOperation
function Install.continue(a, b)
  local attemptId = attemptOf(a, b)
  if androidOwns(attemptId) then
    ---@cast attemptId string
    local ok, result = pcall(AndroidInstall.continue, attemptId)
    if ok and type(result) == "table" and type(result.state) == "string" then
      return result
    end
    return { state = "error", message = "the installer refused to resume this attempt", cancellable = false }
  end
  return { state = "manual", cancellable = true }
end

--- Retires noncommitted dispatcher state, including owned Android
--- sessions that never reached the system commit.
function Install.dispose()
  pcall(AndroidInstall.dispose)
end

--- Exposes an installer session that survived the process death, if any.
--- Only Android owns such a session; every other host returns nil.
---@return AndroidInstallRecord? outstanding Android attempt, nil when boot stays ordinary
function Install.recover()
  if not AndroidInstall.bridgePresent() then
    return nil
  end
  local ok, record = pcall(AndroidInstall.recover)
  if ok and type(record) == "table" then
    return record
  end
  return nil
end

--- Writes the clean-exit approval for desktop handoff. Without an
--- automatic backend there is no helper waiting on approval.
function Install.confirmExit() end

return Install
