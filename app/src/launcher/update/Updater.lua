-- Process-owned update operation: one automatic check per process, one
-- explicit activation per candidate, verified staging, and exactly one
-- installer handoff after the app readiness gate. Nothing downloads
-- before the player activates Update; unverified bytes never install.

---@class Updater
---@field _installed string packaged version, "dev" for source checkouts
---@field _osName string host platform name
---@field _http UpdaterTransport async GET-to-file owner
---@field _installer UpdaterInstaller platform dispatch owner
---@field _allowed boolean true only for packaged product runs
---@field _checked boolean true once the automatic check has run
---@field _candidate ReleaseCandidate? frozen checked candidate
---@field _phase string update operation phase
---@field _attemptId string? opaque attempt identity for the active operation
---@field _requestId string? live transfer identity
---@field _packagePath UpdaterPackagePath? verified staged package
---@field _progress number? determinate 0..1 progress when known
---@field _message string? human-readable detail for the operation view
---@field _cancellable boolean true while the operation can still be retired
---@field _canContinue boolean true while an explicit Continue applies
---@field _installerAttempt string? handed-off attempt identity
---@field _checkId string? automatic check identity
---@field _pageIndex integer 1-based GitHub result page
---@field _pages ReleaseRow[] consumed release rows
---@field _disposed boolean true once the owner is retired
local Updater = {}
Updater.__index = Updater

local MAX_METADATA_BYTES = 4 * 1024 * 1024
local MAX_PACKAGE_BYTES = 1024 * 1024 * 1024
local CHECK_TIMEOUT = 15
local PACKAGE_TIMEOUT = 300
local MAX_PAGES = 10
local PER_PAGE = 30

---@param installed string
---@return boolean
local function isSourceBuild(installed)
  return installed == "dev"
end

---@return boolean true only when the smoke harness did not opt out
local function smokeAllows()
  if os == nil or type(os.getenv) ~= "function" then
    return true
  end
  local ok, flag = pcall(os.getenv, "PORTEMON_DISABLE_UPDATE_CHECK")
  return not ok or flag ~= "1"
end

---@return string opaque unique lowercase hex attempt identity
local attemptCounter = 0
local function newAttemptId()
  attemptCounter = attemptCounter + 1
  local parts = {}
  for _ = 1, 8 do
    parts[#parts + 1] = string.format("%x", math.random(0, 15))
  end
  return table.concat(parts) .. string.format("%x", attemptCounter % 16)
end

---@param candidate ReleaseCandidate?
---@return ReleaseCandidate? fresh immutable copy
local function copyCandidate(candidate)
  if type(candidate) ~= "table" then
    return nil
  end
  return {
    version = candidate.version,
    releaseUrl = candidate.releaseUrl,
    assetName = candidate.assetName,
    assetUrl = candidate.assetUrl,
    size = candidate.size,
    sha256 = candidate.sha256,
  }
end

---@param updates Updater Updater record
---@return string mode the injected installer reports
function Updater._installerMode(updates)
  local installer = updates._installer
  if type(installer.installMode) == "function" then
    local ok, mode = pcall(installer.installMode, installer, updates._osName)
    if ok and (mode == "automatic" or mode == "manual") then
      return mode
    end
  end
  if type(installer.mode) == "function" then
    local ok, mode = pcall(installer.mode, installer, updates._osName)
    if ok and (mode == "automatic" or mode == "manual") then
      return mode
    end
    local fallbackOk, fallbackMode = pcall(installer.mode, updates._osName)
    if fallbackOk and (fallbackMode == "automatic" or fallbackMode == "manual") then
      return fallbackMode
    end
  end
  return "manual"
end

---@param updates Updater
---@param candidate ReleaseCandidate?
---@param packagePath UpdaterPackagePath?
---@param attemptId string?
---@return UpdaterInstallerResult installer result
function Updater._installerStart(updates, candidate, packagePath, attemptId)
  local ok, result = pcall(updates._installer.start, updates._installer, candidate, packagePath, attemptId)
  if ok and type(result) == "table" and type(result.state) == "string" then
    return result
  end
  return { state = "error", message = "the installer refused the verified package", cancellable = true }
end

---@param updates Updater
---@param candidate ReleaseCandidate?
---@return boolean opened
function Updater._installerOpen(updates, candidate)
  local opener = updates._installer.openRelease
  if type(opener) ~= "function" then
    return false
  end
  local ok, opened = pcall(opener, updates._installer, candidate)
  return ok and opened == true
end

---@class UpdaterTransport
---@field start function attempt-owned transfer start
---@field poll function terminal-state consuming poll
---@field cancel function attempt retirement
---@field dispose function owner teardown

---@class UpdaterInstaller
---@field installMode function? manual-only capability probe
---@field mode function? legacy capability probe
---@field openRelease function exact release page opener
---@field start function verified package handoff
---@field poll function? latest attempt status
---@field cancel function? pre-commit retirement
---@field continue function? authorization gate resume
---@field dispose function dispatcher teardown

---@class UpdaterPackagePath
---@field relative string attempt-owned stage path
---@field absolute string? save-root path when the host exposes it

---@class UpdaterInstallerResult
---@field state string working|manual|authorization|confirm|complete|exit|error
---@field message string? human-readable detail for the operation view
---@field cancellable boolean? true while the operation can still be retired
---@field canContinue boolean? true while an explicit Continue applies
---@field progress number? determinate 0..1 progress when known

---@class UpdaterSnapshot
---@field candidate ReleaseCandidate? frozen candidate copy, nil before selection
---@field phase string update operation phase
---@field attemptId string? opaque attempt identity for the active operation
---@field progress number? determinate 0..1 progress when known
---@field message string? human-readable detail for the operation view
---@field cancellable boolean true while the operation can still be retired
---@field canContinue boolean true while an explicit Continue applies
---@field blocksSelection boolean true while the operation stays modal in the selector
---@field operation boolean? composed-view gate, true while the update owns the selector; set by the app-published update view, never by Updater:snapshot

---@class UpdaterOptions
---@field installed string packaged version, "dev" for source checkouts
---@field osName string host platform name
---@field http UpdaterTransport async GET-to-file owner
---@field installer UpdaterInstaller platform dispatch owner
---@field allowed boolean true only for packaged product runs

---@param options UpdaterOptions
---@return Updater
function Updater.new(options)
  assert(type(options) == "table", "the update controller needs its composition")
  assert(type(options.installed) == "string", "the update controller needs its installed version")
  assert(type(options.osName) == "string", "the update controller needs its host name")
  assert(type(options.http) == "table", "the update controller needs its transport")
  assert(type(options.installer) == "table", "the update controller needs its platform dispatch")
  return setmetatable({
    _installed = options.installed,
    _osName = options.osName,
    _http = options.http,
    _installer = options.installer,
    _allowed = options.allowed == true,
    _checked = false,
    _candidate = nil,
    _phase = "idle",
    _attemptId = nil,
    _requestId = nil,
    _packagePath = nil,
    _progress = nil,
    _message = nil,
    _cancellable = false,
    _canContinue = false,
    _installerAttempt = nil,
    _checkId = nil,
    _pageIndex = 0,
    _pages = {},
    _disposed = false,
  }, Updater)
end

---@return boolean true only for packaged product runs outside the smoke harness
function Updater:_eligible()
  return self._allowed and not isSourceBuild(self._installed) and smokeAllows()
end

---@param candidate ReleaseCandidate checked release record
function Updater:saveCandidate(candidate)
  if self._disposed then
    return
  end
  local copy = copyCandidate(candidate)
  assert(copy ~= nil and type(copy.version) == "string", "checked candidates carry their version")
  self._candidate = copy
  if self._phase == "idle" or self._phase == "checking" then
    self._phase = "available"
  end
end

---@class UpdaterRecoveredSession
---@field attemptId string interrupted attempt identity owning the session
---@field version string selected full version carried by the session
---@field sessionState string latest native session state, never a guess
---@field expectedCode integer? package code the session installs
---@field currentCode integer? package code observed before replacement
---@field message string? concise native detail for the operation view

--- Restores an installer session that survived the process death into the
--- quiet controller. The restored operation never downloads or retries:
--- it only polls the owned session until the system settles it. Returns
--- false when the record is malformed or the controller is already busy.
---@param record UpdaterRecoveredSession
---@return boolean restored
function Updater:restore(record)
  if self._disposed then
    return false
  end
  if self._phase ~= "idle" and self._phase ~= "available" then
    return false
  end
  if type(record) ~= "table" then
    return false
  end
  if type(record.attemptId) ~= "string" or record.attemptId:match("^[0-9a-f]+$") == nil then
    return false
  end
  if type(record.version) ~= "string" or record.version == "" then
    return false
  end
  local Release = require("app.src.launcher.update.Release")
  if Release.compare(record.version, record.version) ~= 0 then
    return false
  end
  local assetName = Release.assetName(record.version, self._osName)
  if assetName == nil then
    return false
  end
  ---@type ReleaseCandidate
  local candidate = {
    version = record.version,
    releaseUrl = Release.REPO_HOST .. "/releases/tag/v" .. record.version,
    assetName = assetName,
    assetUrl = Release.REPO_HOST .. "/releases/download/v" .. record.version .. "/" .. assetName,
    size = 0,
    sha256 = nil,
  }
  self._candidate = candidate
  self._attemptId = record.attemptId
  self._installerAttempt = record.attemptId
  self._packagePath = nil
  self._requestId = nil
  self._progress = nil
  self._cancellable = false
  if record.sessionState == "authorization" then
    self._phase = "authorization"
    self._cancellable = true
    self._canContinue = true
    self._message = type(record.message) == "string" and record.message or nil
  elseif record.sessionState == "confirm" or record.sessionState == "pending" then
    self._phase = "confirm"
    self._cancellable = true
    self._canContinue = true
    self._message = type(record.message) == "string" and record.message or nil
  else
    self._phase = "installing"
    self._cancellable = false
    self._canContinue = false
    self._message = type(record.message) == "string" and record.message or nil
  end
  return true
end

--- Starts the one automatic check for this process. Quiet when disabled,
--- offline, or empty: no modal state, no retries, no downloads.
function Updater:check()
  if self._disposed or self._checked or not self:_eligible() then
    return
  end
  self._checked = true
  self._pageIndex = 0
  self._pages = {}
  self._checkId = newAttemptId()
  self._phase = "checking"
  self:_requestPage(1)
end

---@param page integer 1-based GitHub result page
function Updater:_requestPage(page)
  local Release = require("app.src.launcher.update.Release")
  local url = Release.API_HOST .. "/releases?per_page=" .. tostring(PER_PAGE) .. "&page=" .. tostring(page)
  local path = "updates/" .. self._checkId .. "/releases-page-" .. tostring(page) .. ".json"
  local id = self._http:start(url, path, MAX_METADATA_BYTES, CHECK_TIMEOUT)
  if id == nil then
    self._requestId = nil
    self._phase = "idle"
    return
  end
  self._requestId = id
  self._pageIndex = page
end

---@param dt number frame delta, currently unused by the poll owner
function Updater:update(dt)
  dt = dt
  if self._disposed then
    return
  end
  if self._phase == "checking" then
    self:_pollCheck()
  elseif self._phase == "downloading" or self._phase == "verifying" then
    self:_pollDownload()
  elseif self._phase == "installing" then
    self:_pollInstall()
  end
end

function Updater:_pollCheck()
  if self._requestId == nil then
    return
  end
  local status = self._http:poll(self._requestId)
  if type(status) ~= "table" then
    self._requestId = nil
    self._phase = "idle"
    return
  end
  if status.state == "working" then
    return
  end
  self._requestId = nil
  if status.state == "available" then
    -- Fixture transports report readiness without page bodies.
    self._phase = "available"
    return
  end
  if status.state ~= "done" then
    self._phase = "idle"
    return
  end
  self:_consumePage()
end

function Updater:_consumePage()
  local Release = require("app.src.launcher.update.Release")
  local path = "updates/" .. self._checkId .. "/releases-page-" .. tostring(self._pageIndex) .. ".json"
  local body = nil
  if love ~= nil and love.filesystem ~= nil and type(love.filesystem.read) == "function" then
    local ok, text = pcall(love.filesystem.read, path)
    if ok and type(text) == "string" then
      body = text
    end
    pcall(love.filesystem.remove, path)
  end
  if body == nil then
    self._phase = "idle"
    return
  end
  local rows = Release.decodePage(body, MAX_METADATA_BYTES)
  if rows == nil then
    self._phase = "idle"
    return
  end
  for _, row in ipairs(rows) do
    self._pages[#self._pages + 1] = row
  end
  if #rows == PER_PAGE and self._pageIndex < MAX_PAGES then
    self:_requestPage(self._pageIndex + 1)
    return
  end
  if #rows == PER_PAGE and self._pageIndex >= MAX_PAGES then
    -- Ten full pages without proof of exhaustion: fail closed rather
    -- than silently select an incomplete maximum.
    self._phase = "idle"
    return
  end
  local candidate = Release.select(self._installed, self._osName, self._pages)
  if candidate ~= nil then
    self._candidate = candidate
  end
  self._phase = "available"
end

---@return boolean true while the operation stays modal in the selector
function Updater:blocksSelection()
  return self:snapshot().blocksSelection == true
end

---@return UpdaterSnapshot fresh plain snapshot, never a borrowed record
function Updater:snapshot()
  local phase = self._phase
  local modal = phase ~= "idle" and phase ~= "checking" and phase ~= "available"
  return {
    candidate = copyCandidate(self._candidate),
    phase = phase,
    attemptId = self._attemptId,
    progress = self._progress,
    message = self._message,
    cancellable = self._cancellable,
    canContinue = self._canContinue,
    blocksSelection = modal,
  }
end

---@param candidate ReleaseCandidate frozen checked release record
---@return boolean automatic only with a digest and a capable backend
function Updater:_automaticFor(candidate)
  if candidate.sha256 == nil then
    return false
  end
  if self._osName == "macos" or self._osName == "ios" then
    return false
  end
  return Updater._installerMode(self) == "automatic"
end

--- Captures the frozen candidate and starts the explicit operation: the
--- verified download for automatic hosts, the exact release page for
--- manual hosts. Never downloads before this explicit activation.
function Updater:activate()
  if self._disposed or self._phase ~= "available" or self._candidate == nil then
    return
  end
  local candidate = copyCandidate(self._candidate)
  ---@cast candidate ReleaseCandidate
  if not self:_automaticFor(candidate) then
    self._attemptId = newAttemptId()
    self._phase = "manual"
    self._progress = nil
    self._cancellable = true
    self._canContinue = false
    self._message = "Reinstall "
      .. tostring(candidate.version)
      .. " from its release page; your games, saves, and settings stay in place."
    return
  end
  self._attemptId = newAttemptId()
  self._installerAttempt = nil
  self._packagePath = nil
  self._progress = 0
  self._message = nil
  self._cancellable = true
  self._canContinue = false
  local partPath = "updates/" .. self._attemptId .. "/package.part"
  local id = self._http:start(candidate.assetUrl, partPath, MAX_PACKAGE_BYTES, PACKAGE_TIMEOUT, candidate.sha256)
  if id == nil then
    self._phase = "error"
    self._message = "The download could not start. Retry, go back, or open the release page."
    return
  end
  self._requestId = id
  self._phase = "downloading"
end

function Updater:_pollDownload()
  if self._requestId == nil then
    return
  end
  local status = self._http:poll(self._requestId)
  if type(status) ~= "table" then
    self._requestId = nil
    self:_failDownload("The download could not finish. Retry, go back, or open the release page.")
    return
  end
  if status.state == "working" then
    local candidate = self._candidate
    if type(status.bytes) == "number" and candidate ~= nil and candidate.size > 0 then
      self._progress = math.max(0, math.min(1, status.bytes / candidate.size))
    end
    return
  end
  self._requestId = nil
  if status.state ~= "done" then
    self:_failDownload("The download could not finish. Retry, go back, or open the release page.")
    return
  end
  local candidate = self._candidate
  if candidate == nil then
    self:_failDownload("The release changed mid-download. Retry, go back, or open the release page.")
    return
  end
  local bytesOk = status.bytes == candidate.size
  local digestOk = type(status.sha256) == "string"
    and type(candidate.sha256) == "string"
    and status.sha256:lower() == candidate.sha256:lower()
  if not bytesOk or not digestOk then
    self:_failDownload("The package failed verification and was discarded. Retry, go back, or open the release page.")
    return
  end
  self._phase = "verifying"
  self._progress = 1
  self:_publishVerified()
end

---@param message string
function Updater:_failDownload(message)
  self._phase = "error"
  self._message = message
  self._progress = nil
  self._cancellable = true
  self._canContinue = false
end

function Updater:_publishVerified()
  local candidate = assert(self._candidate, "verification needs its frozen candidate")
  local attemptId = assert(self._attemptId, "verification needs its attempt")
  assert(
    type(candidate.assetName) == "string" and candidate.assetName ~= "",
    "verified packages carry their asset name"
  )
  assert(candidate.assetName:find("/", 1, true) == nil, "verified asset names never escape their attempt")
  assert(candidate.assetName:find("%.%.", 1, true) == nil, "verified asset names never escape their attempt")
  local partRelative = "updates/" .. attemptId .. "/package.part"
  local finalRelative = "updates/" .. attemptId .. "/" .. candidate.assetName
  -- The verified handoff never names the staging suffix: the verified bytes
  -- move atomically to the canonical asset name in the same save-root
  -- sibling directory, so no overwrite outside the attempt can happen.
  -- Synthetic transports stage no bytes of their own; the canonical path
  -- is still the only published handoff, and the platform backend
  -- re-validates the staged input before touching the install.
  local staged = love ~= nil
    and love.filesystem ~= nil
    and type(love.filesystem.getInfo) == "function"
    and love.filesystem.getInfo(partRelative) ~= nil
  local absolute = nil
  if staged then
    local saveDir = nil
    if type(love.filesystem.getSaveDirectory) == "function" then
      local dirOk, dir = pcall(love.filesystem.getSaveDirectory)
      if dirOk and type(dir) == "string" and dir ~= "" then
        saveDir = dir
      end
    end
    local renamed = saveDir ~= nil
      and type(os.rename) == "function"
      and os.rename(saveDir .. "/" .. partRelative, saveDir .. "/" .. finalRelative)
    if not renamed then
      self:_failDownload("The verified package could not be staged. Retry, go back, or open the release page.")
      return
    end
    absolute = saveDir .. "/" .. finalRelative
  elseif love ~= nil and love.filesystem ~= nil and type(love.filesystem.getSaveDirectory) == "function" then
    local dirOk, dir = pcall(love.filesystem.getSaveDirectory)
    if dirOk and type(dir) == "string" and dir ~= "" then
      absolute = dir .. "/" .. finalRelative
    end
  end
  self._packagePath = {
    relative = finalRelative,
    absolute = absolute,
  }
  self._phase = "quiescing"
  self._cancellable = true
  self._canContinue = false
  self._message = nil
end

--- Hands the verified package to the platform backend after the app
--- readiness gate. Exactly one handoff per matching attempt.
---@param attemptId string
---@return boolean authorized
function Updater:authorize(attemptId)
  if self._disposed or self._phase ~= "quiescing" or attemptId ~= self._attemptId then
    return false
  end
  if self._installerAttempt ~= nil or self._packagePath == nil or self._candidate == nil then
    return false
  end
  local result = Updater._installerStart(self, copyCandidate(self._candidate), self._packagePath, self._attemptId)
  self._installerAttempt = self._attemptId
  if result.state == "working" then
    self._phase = "installing"
    self._cancellable = result.cancellable ~= false
    self._canContinue = result.canContinue == true
    self._message = result.message
  elseif result.state == "authorization" or result.state == "confirm" then
    self._phase = result.state
    self._cancellable = result.cancellable ~= false
    self._canContinue = result.canContinue == true
    self._message = result.message
  elseif result.state == "manual" then
    self._phase = "manual"
    self._cancellable = true
    self._canContinue = false
    if type(result.message) == "string" then
      self._message = result.message
    end
  elseif result.state == "complete" or result.state == "exit" then
    self._phase = result.state
    self._cancellable = false
    self._canContinue = false
    self._message = result.message
  else
    self._phase = "error"
    self._cancellable = true
    self._canContinue = false
    self._message = type(result.message) == "string" and result.message
      or "The installer refused the verified package. Retry, go back, or open the release page."
  end
  return true
end

function Updater:_pollInstall()
  if self._installerAttempt == nil then
    return
  end
  local poller = self._installer.poll
  if type(poller) ~= "function" then
    return
  end
  local ok, status = pcall(poller, self._installer, self._installerAttempt)
  if not ok or type(status) ~= "table" or type(status.state) ~= "string" then
    return
  end
  if status.state == "working" then
    if type(status.progress) == "number" then
      self._progress = math.max(0, math.min(1, status.progress))
    end
    if status.cancellable ~= nil then
      self._cancellable = status.cancellable == true
    end
    if status.canContinue ~= nil then
      self._canContinue = status.canContinue == true
    end
    if type(status.message) == "string" then
      self._message = status.message
    end
    return
  end
  if status.state == "authorization" or status.state == "confirm" then
    self._phase = status.state
    self._cancellable = status.cancellable ~= false
    self._canContinue = status.canContinue == true
    self._message = status.message
    return
  end
  if status.state == "complete" or status.state == "exit" then
    self._phase = status.state
    self._cancellable = false
    self._canContinue = false
    self._message = status.message
    return
  end
  self._phase = "error"
  self._cancellable = true
  self._canContinue = false
  self._message = type(status.message) == "string" and status.message
    or "The installation did not finish. Retry, go back, or open the release page."
end

--- Retries a failed operation with a fresh attempt and a fresh download.
function Updater:retry()
  if self._disposed or self._phase ~= "error" then
    return
  end
  self._requestId = nil
  self._installerAttempt = nil
  self._packagePath = nil
  self._progress = nil
  self._message = nil
  self._phase = "available"
  self:activate()
end

--- Cancels the active operation. Never publishes stale work, never
--- pretends to stop a committed install, and always leaves the selector
--- usable.
function Updater:cancel()
  if self._disposed then
    return
  end
  local phase = self._phase
  if phase == "checking" then
    if self._requestId ~= nil then
      pcall(self._http.cancel, self._http, self._requestId)
      self._requestId = nil
    end
    self._phase = "idle"
    return
  end
  if phase == "downloading" or phase == "verifying" then
    if self._requestId ~= nil then
      pcall(self._http.cancel, self._http, self._requestId)
      self._requestId = nil
    end
    self._attemptId = nil
    self._packagePath = nil
    self._progress = nil
    self._message = nil
    self._cancellable = false
    self._canContinue = false
    self._phase = "available"
    return
  end
  if phase == "quiescing" then
    self._attemptId = nil
    self._packagePath = nil
    self._progress = nil
    self._message = nil
    self._cancellable = false
    self._canContinue = false
    self._phase = "available"
    return
  end
  if phase == "installing" or phase == "authorization" or phase == "confirm" then
    local canceller = self._installer.cancel
    local accepted = false
    if type(canceller) == "function" and self._installerAttempt ~= nil then
      local ok, result = pcall(canceller, self._installer, self._installerAttempt)
      accepted = ok and result == true
    end
    if accepted then
      self._installerAttempt = nil
      self._packagePath = nil
      self._progress = nil
      self._message = nil
      self._cancellable = false
      self._canContinue = false
      self._phase = "available"
    end
    return
  end
  if phase == "error" or phase == "manual" then
    self._attemptId = nil
    self._packagePath = nil
    self._progress = nil
    self._message = nil
    self._cancellable = false
    self._canContinue = false
    self._installerAttempt = nil
    self._phase = "available"
    return
  end
end

--- Continues an authorization or confirmation gate with an explicit
--- resume. Only the backend decides whether anything may proceed.
function Updater:continue()
  if self._disposed then
    return
  end
  if self._phase ~= "authorization" and self._phase ~= "confirm" then
    return
  end
  local continuer = self._installer.continue
  if type(continuer) ~= "function" or self._installerAttempt == nil then
    return
  end
  local ok, status = pcall(continuer, self._installer, self._installerAttempt)
  if not ok or type(status) ~= "table" or type(status.state) ~= "string" then
    return
  end
  if status.state == "working" or status.state == "manual" then
    self._phase = status.state == "working" and "installing" or "manual"
    self._message = status.message
    self._cancellable = status.cancellable ~= false
  elseif status.state == "error" then
    self:_failDownload(
      type(status.message) == "string" and status.message
        or "The installation did not finish. Retry, go back, or open the release page."
    )
  end
end

--- Opens the exact selected release page. A refused browser keeps the
--- copyable URL and a way back instead of failing silently.
---@return boolean opened
function Updater:openRelease()
  local candidate = self._candidate
  if candidate == nil then
    return false
  end
  if Updater._installerOpen(self, copyCandidate(candidate)) then
    return true
  end
  self._cancellable = true
  self._message = "The browser did not open. Open this page yourself: " .. candidate.releaseUrl
  return false
end

function Updater:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  if self._requestId ~= nil then
    pcall(self._http.cancel, self._http, self._requestId)
    self._requestId = nil
  end
  pcall(self._http.dispose, self._http)
  pcall(self._installer.dispose, self._installer)
end

return Updater
