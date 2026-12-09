-- Single private platform dispatch and browser fallback for updates.
-- Hosts without an automatic backend resolve to the manual path: the
-- exact selected release page opens in the browser with reinstall
-- guidance. Android dispatches to its owned package session backend when
-- the packaged host exposes the installer bridge; Windows stages its full
-- package for the detached helper and Linux replaces its own AppImage.

local AndroidInstall = require("app.src.launcher.update.AndroidInstall")
local Release = require("app.src.launcher.update.Release")

local Install = {}

---@class InstallOperation
---@field state string working|manual|authorization|confirm|error|cancelled|complete|exit
---@field message string? human-readable detail for the operation view
---@field progress number? determinate 0..1 progress when known
---@field cancellable boolean? true while the operation can still be retired
---@field canContinue boolean? true while an explicit Continue applies
---@field committed boolean? true past the irreversible handoff point

---@class InstallBackend
---@field mode function backend capability probe
---@field start function verified package handoff
---@field handlesAttempt function? attempt ownership probe
---@field poll function? latest attempt status poll
---@field cancel function? pre-commit attempt retirement
---@field dispose function? backend teardown
---@field confirmExit function? clean-exit approval publisher

-- Canonical dispatch convention is function-style: Install.mode(host),
-- Install.start(candidate, packagePath, attemptId), and so on. Method
-- calls with a leading self are accepted once here and stripped, so every
-- backend below sees exactly one typed convention.
---@param selfOrFirst unknown dispatch table when called as a method, first real arg otherwise
---@param second unknown first real arg when called as a method, second real arg otherwise
---@return unknown first real arg
---@return unknown second real arg
local function stripSelf(selfOrFirst, second)
  if selfOrFirst == Install then
    return second, nil
  end
  return selfOrFirst, second
end

---@param a unknown self or first handoff arg
---@param b unknown second handoff arg
---@param c unknown third handoff arg
---@param d unknown fourth handoff arg
---@return { candidate: ReleaseCandidate?, packagePath: UpdaterPackagePath?, attemptId: string? }
local function handoffOf(a, b, c, d)
  if a == Install then
    return { candidate = b, packagePath = c, attemptId = d }
  end
  return { candidate = a, packagePath = b, attemptId = c }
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

---@param backend InstallBackend backend module value
---@param attemptId unknown
---@return boolean true while the backend owns the attempt
local function backendOwns(backend, attemptId)
  if type(backend) ~= "table" or type(backend.handlesAttempt) ~= "function" then
    return false
  end
  local ownsOk, owns = pcall(backend.handlesAttempt, attemptId)
  return ownsOk and owns == true
end

---@param attemptId unknown
---@return InstallBackend? backend owning the attempt nil when desktops own nothing
local function desktopOwner(attemptId)
  if type(attemptId) ~= "string" then
    return nil
  end
  local windowsOk, windows = pcall(require, "app.src.launcher.update.WindowsInstall")
  if windowsOk and backendOwns(windows, attemptId) then
    return windows
  end
  local linuxOk, linux = pcall(require, "app.src.launcher.update.LinuxInstall")
  if linuxOk and backendOwns(linux, attemptId) then
    return linux
  end
  return nil
end

---@param candidate unknown
---@return boolean true for the exact Windows full-package asset
local function isWindowsCandidate(candidate)
  if type(candidate) ~= "table" or type(candidate.version) ~= "string" then
    return false
  end
  return candidate.assetName == Release.assetName(candidate.version, "windows")
end

---@param candidate unknown
---@return boolean true for the exact Linux full-package asset
local function isLinuxCandidate(candidate)
  if type(candidate) ~= "table" or type(candidate.version) ~= "string" then
    return false
  end
  return candidate.assetName == Release.assetName(candidate.version, "linux")
end

---@param backend InstallBackend backend module value
---@return string "automatic"|"manual" capability the backend reports
local function backendMode(backend)
  if type(backend) ~= "table" or type(backend.mode) ~= "function" then
    return "manual"
  end
  local modeOk, mode = pcall(backend.mode)
  if modeOk and mode == "automatic" then
    return "automatic"
  end
  return "manual"
end

---@return string "automatic"|"manual" capability the Windows backend reports
local function windowsMode()
  local ok, backend = pcall(require, "app.src.launcher.update.WindowsInstall")
  if not ok then
    return "manual"
  end
  return backendMode(backend)
end

---@return string "automatic"|"manual" capability the Linux backend reports
local function linuxMode()
  local ok, backend = pcall(require, "app.src.launcher.update.LinuxInstall")
  if not ok then
    return "manual"
  end
  return backendMode(backend)
end

--- Reports the install capability for one host. Android is automatic only
--- when the packaged host exposes the installer bridge; Windows and Linux
--- are automatic only when their backends prove the packaged layout; Apple
--- hosts stay manual by policy.
---@param first unknown host name, or the dispatch table for a method call
---@param second unknown? host name for a method call
---@return string "automatic"|"manual"
function Install.mode(first, second)
  local host = stripSelf(first, second)
  if host == "android" then
    return AndroidInstall.mode()
  end
  if host == "windows" then
    return windowsMode()
  end
  if host == "linux" then
    return linuxMode()
  end
  return "manual"
end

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
---@param first unknown candidate, or the dispatch table for a method call
---@param second unknown? candidate for a method call
---@return boolean true when the browser accepted the exact page
function Install.openRelease(first, second)
  local candidate = stripSelf(first, second)
  local url = pageOf(candidate)
  if love == nil or love.system == nil or type(love.system.openURL) ~= "function" then
    return false
  end
  local ok, opened = pcall(love.system.openURL, url)
  return ok and opened == true
end

---@param backend InstallBackend backend module value
---@param handoff { candidate: ReleaseCandidate?, packagePath: UpdaterPackagePath?, attemptId: string? }
---@return InstallOperation? backend result, nil when this backend does not apply
local function startBackend(backend, handoff)
  if type(backend) ~= "table" or type(backend.mode) ~= "function" or type(backend.start) ~= "function" then
    return nil
  end
  local modeOk, mode = pcall(backend.mode)
  if not modeOk or mode ~= "automatic" then
    return nil
  end
  local startOk, result = pcall(backend.start, handoff.candidate, handoff.packagePath, handoff.attemptId)
  if startOk and type(result) == "table" and type(result.state) == "string" then
    return result
  end
  return { state = "error", message = "the installer refused the verified package", cancellable = true }
end

---@param handoff { candidate: ReleaseCandidate?, packagePath: UpdaterPackagePath?, attemptId: string? }
---@return InstallOperation? Windows result, nil when the Windows asset does not apply
local function startWindows(handoff)
  if type(handoff.attemptId) ~= "string" or not isWindowsCandidate(handoff.candidate) then
    return nil
  end
  local ok, backend = pcall(require, "app.src.launcher.update.WindowsInstall")
  if not ok then
    return nil
  end
  return startBackend(backend, handoff)
end

---@param handoff { candidate: ReleaseCandidate?, packagePath: UpdaterPackagePath?, attemptId: string? }
---@return InstallOperation? Linux result, nil when the Linux asset does not apply
local function startLinux(handoff)
  if type(handoff.attemptId) ~= "string" or not isLinuxCandidate(handoff.candidate) then
    return nil
  end
  local ok, backend = pcall(require, "app.src.launcher.update.LinuxInstall")
  if not ok then
    return nil
  end
  return startBackend(backend, handoff)
end

--- Starts one update operation. Android hands its verified package to the
--- owned installer session; Windows stages its full package for the
--- detached helper and Linux prepares its own image; every other host
--- reports the manual path and never downloads, verifies, or installs.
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
  local desktop = startWindows(handoff)
  if desktop ~= nil then
    return desktop
  end
  desktop = startLinux(handoff)
  if desktop ~= nil then
    return desktop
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

---@param backend InstallBackend backend owning the attempt
---@param attemptId string
---@return InstallOperation
local function pollBackend(backend, attemptId)
  if type(backend.poll) ~= "function" then
    return { state = "manual", cancellable = true }
  end
  local ok, result = pcall(backend.poll, attemptId)
  if ok and type(result) == "table" and type(result.state) == "string" then
    return result
  end
  return { state = "error", message = "the installer status is unavailable", cancellable = false }
end

--- Polls the latest status for one attempt. Android polls its owned
--- session and each desktop backend polls its owned attempt; manual
--- operations have no background work, so the manual state persists.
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
  local backend = desktopOwner(attemptId)
  if backend ~= nil then
    ---@cast attemptId string
    return pollBackend(backend, attemptId)
  end
  return { state = "manual", cancellable = true }
end

--- Retires one attempt before any irreversible commit. Android abandons
--- its owned session while pre-commit and each desktop backend retires
--- only its uncommitted work; manual work commits nothing, so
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
  local backend = desktopOwner(attemptId)
  if backend ~= nil and type(backend.cancel) == "function" then
    ---@cast attemptId string
    local ok, accepted = pcall(backend.cancel, attemptId)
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
--- sessions that never reached the system commit. Handed-off desktop
--- stages belong to the native helper or the committed file and survive.
function Install.dispose()
  pcall(AndroidInstall.dispose)
  local ok, backend = pcall(require, "app.src.launcher.update.WindowsInstall")
  if ok and type(backend) == "table" and type(backend.dispose) == "function" then
    pcall(backend.dispose)
  end
  local linuxOk, linux = pcall(require, "app.src.launcher.update.LinuxInstall")
  if linuxOk and type(linux) == "table" and type(linux.dispose) == "function" then
    pcall(linux.dispose)
  end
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

--- Writes the clean-exit approval for the waiting Windows helper. Only
--- the Windows backend owns such an approval; every other host is a
--- silent no-op so ordinary quits never publish anything. Returns true
--- only when the waiting helper was approved; a vetoed quit never
--- becomes a falsely successful update.
---@param a unknown self or attempt identity
---@param b unknown attempt identity when called as a method
---@return boolean approved
function Install.confirmExit(a, b)
  local attemptId = attemptOf(a, b)
  if type(attemptId) ~= "string" then
    return false
  end
  local ok, backend = pcall(require, "app.src.launcher.update.WindowsInstall")
  if not ok or type(backend) ~= "table" or type(backend.confirmExit) ~= "function" then
    return false
  end
  local approvedOk, approved = pcall(backend.confirmExit, attemptId)
  return approvedOk and approved == true
end

return Install
