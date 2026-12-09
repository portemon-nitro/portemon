-- Private Linux single-file replacement backend behind the platform
-- dispatch. Prepares an exclusive sibling temporary beside the running
-- AppImage on a poll-budgeted stepper, verifies its bytes, header, and
-- mode, rechecks the original identity, and only then performs the one
-- same-directory atomic rename. The running process keeps its mapped inode
-- until it quits; the user reopens the same file, so nothing relaunches
-- anything and nothing ever touches the mount or the source checkout.

local HashFile = require("app.src.launcher.update.HashFile")
local Release = require("app.src.launcher.update.Release")

local LinuxInstall = {}

local CHUNK_BYTES = 65536
local COPY_BUDGET_PER_POLL = 32

---@class LinuxInstallAttempt
---@field candidate ReleaseCandidate frozen release candidate carried by the attempt
---@field packagePath UpdaterPackagePath verified package stage path
---@field phase string preparing|ready|committed|failed
---@field original string native original AppImage path
---@field identity string captured device, inode, size, and time fact
---@field temp string native sibling temporary path
---@field madeTemp boolean true once the exclusive temporary exists
---@field offset integer bytes already copied
---@field digest string lowercase digest of the verified temporary
---@field hasher HashFile attempt-owned digest worker
---@field hashToken string? live digest job
---@field message string? latest human-readable detail for the operation view

local _attempts = {} ---@type table<string, LinuxInstallAttempt>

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
---@return string? exact Linux asset file name for the version
local function assetFor(version)
  if type(version) ~= "string" or version == "" then
    return nil
  end
  return Release.assetName(version, "linux")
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
    return "the update candidate is not an exact Linux package"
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
    return "the installer only stages its own verified package"
  end
  if packagePath.absolute ~= nil and type(packagePath.absolute) ~= "string" then
    return "the verified package path is malformed"
  end
  return nil
end

---@param value string one fixed shell word: a local path or a number
---@return string safely single-quoted shell word
local function quote(value)
  assert(type(value) == "string", "only fixed text reaches the shell")
  assert(value ~= "", "shell words are never empty")
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

---@param path string native path without control characters
---@return boolean safe to quote into a host command
local function quotable(path)
  return type(path) == "string" and path ~= "" and path:find("[\0-\31\127]", 1) == nil
end

---@param command string complete host command with quoted words only
---@return string? first output line, nil when the host tool failed
local function captureLine(command)
  local pipe = io.popen(command .. " 2>/dev/null")
  if pipe == nil then
    return nil
  end
  local line = pipe:read("*l")
  pipe:close()
  if type(line) ~= "string" or line == "" then
    return nil
  end
  return line
end

---@return string? native original AppImage path, nil when this host cannot prove one
local function originalFacts()
  if love == nil or love.system == nil or love.filesystem == nil then
    return nil
  end
  if type(love.system.getOS) ~= "function" or love.system.getOS() ~= "Linux" then
    return nil
  end
  if type(os.getenv) ~= "function" then
    return nil
  end
  local image = os.getenv("APPIMAGE")
  local dir = os.getenv("APPDIR")
  if type(image) ~= "string" or image == "" or type(dir) ~= "string" or dir == "" then
    return nil
  end
  if not quotable(image) or image:sub(1, 1) ~= "/" then
    return nil
  end
  if type(love.filesystem.getSource) ~= "function" then
    return nil
  end
  local ok, source = pcall(love.filesystem.getSource)
  if not ok or source ~= dir .. "/game.love" then
    return nil
  end
  return image
end

--- Reports the install capability on this host. Automatic only for the
--- supported packaged AppImage at its own original path; source
--- checkouts, foreign mounts, and unproven layouts stay manual.
---@return string "automatic"|"manual"
function LinuxInstall.mode()
  if originalFacts() == nil then
    return "manual"
  end
  return "automatic"
end

--- Reports whether one attempt still owns installer work.
---@param attemptId unknown
---@return boolean
function LinuxInstall.handlesAttempt(attemptId)
  return type(attemptId) == "string" and _attempts[attemptId] ~= nil
end

---@param path string native file path
---@return string? stat identity fact nil when unproven
local function identityOf(path)
  if not quotable(path) then
    return nil
  end
  return captureLine("stat -c '%d %i %s %Y %F' -- " .. quote(path))
end

---@param identity string? stat fact line
---@return boolean true only for a regular file
local function isRegularFile(identity)
  return type(identity) == "string" and identity:match(" regular file$") ~= nil
end

---@param path string native file path
---@return boolean true for the expected 64-bit type-2 AppImage header
local function validImageHeader(path)
  local handle = io.open(path, "rb")
  if handle == nil then
    return false
  end
  local head = handle:read(20)
  handle:close()
  if type(head) ~= "string" or #head < 20 then
    return false
  end
  if head:sub(1, 4) ~= "\127ELF" then
    return false
  end
  if head:byte(5) ~= 2 or head:byte(6) ~= 1 then
    return false
  end
  if head:sub(9, 11) ~= "AI\2" then
    return false
  end
  local machine = head:byte(19) + head:byte(20) * 256
  if machine ~= 62 then
    return false
  end
  return true
end

---@param path string native file path
---@return boolean executable by the owner, group, or others
local function isExecutable(path)
  if not quotable(path) then
    return false
  end
  local mode = captureLine("stat -c '%a' -- " .. quote(path))
  if mode == nil then
    return false
  end
  local tail = mode:sub(-3)
  if #tail ~= 3 then
    return false
  end
  for index = 1, 3 do
    local digit = tonumber(tail:sub(index, index))
    if digit ~= nil and digit % 2 == 1 then
      return true
    end
  end
  return false
end

---@param identity string? stat fact line
---@return number? byte count carried by the fact nil when malformed
local function identitySize(identity)
  if type(identity) ~= "string" then
    return nil
  end
  local size = identity:match("^%d+ %d+ (%d+) %d+ regular file$")
  if size == nil then
    return nil
  end
  return tonumber(size)
end

---@param record LinuxInstallAttempt
---@param attemptId string
local function cleanupAttempt(record, attemptId)
  if record.madeTemp and record.temp ~= "" then
    os.remove(record.temp)
    record.madeTemp = false
  end
  local hasher = record.hasher
  if hasher ~= nil then
    pcall(hasher.dispose, hasher)
  end
  _attempts[attemptId] = nil
end

---@param record LinuxInstallAttempt
---@param attemptId string
---@param message string
---@return InstallOperation
local function failAttempt(record, attemptId, message)
  cleanupAttempt(record, attemptId)
  return { state = "error", message = message, cancellable = true }
end

---@param record LinuxInstallAttempt
---@return string? failure reason, nil when the original is still proven
local function recheckOriginal(record)
  local identity = identityOf(record.original)
  if identity == nil or identity ~= record.identity then
    return "the original image changed during staging"
  end
  return nil
end

--- Starts one owned replacement operation for an explicit attempt. Heavy
--- copy and hash work advances on later polls; this call only validates
--- the handoff and captures the original identity.
---@param candidate ReleaseCandidate frozen release candidate
---@param packagePath UpdaterPackagePath verified package stage path
---@param attemptId string opaque attempt identity
---@return InstallOperation
function LinuxInstall.start(candidate, packagePath, attemptId)
  local failure = validateHandoff(candidate, packagePath, attemptId)
  if failure ~= nil then
    return { state = "error", message = failure, cancellable = false }
  end
  ---@cast attemptId string
  if LinuxInstall.mode() ~= "automatic" then
    return {
      state = "manual",
      message = "Reinstall from the release page; your data stays in place: " .. candidate.releaseUrl,
      cancellable = true,
    }
  end
  if _attempts[attemptId] ~= nil then
    return { state = "error", message = "the update attempt is already active", cancellable = false }
  end
  local original = originalFacts()
  if original == nil or not validImageHeader(original) then
    return {
      state = "manual",
      message = "Reinstall from the release page; your data stays in place: " .. candidate.releaseUrl,
      cancellable = true,
    }
  end
  local identity = identityOf(original)
  if not isRegularFile(identity) then
    return {
      state = "manual",
      message = "Reinstall from the release page; your data stays in place: " .. candidate.releaseUrl,
      cancellable = true,
    }
  end
  ---@cast identity string
  -- Digests rejoin through the owned async worker; without it no staged
  -- byte can be verified, so the release page stays the only path.
  local hasher = HashFile.new()
  if hasher == nil then
    return {
      state = "manual",
      message = "Reinstall from the release page; your data stays in place: " .. candidate.releaseUrl,
      cancellable = true,
    }
  end
  _attempts[attemptId] = {
    candidate = {
      version = candidate.version,
      releaseUrl = candidate.releaseUrl,
      assetName = candidate.assetName,
      assetUrl = candidate.assetUrl,
      size = candidate.size,
      sha256 = candidate.sha256,
    },
    packagePath = { relative = packagePath.relative, absolute = packagePath.absolute },
    phase = "preparing",
    original = original,
    identity = identity,
    temp = "",
    madeTemp = false,
    offset = 0,
    digest = "",
    hasher = hasher,
    hashToken = nil,
    message = "Preparing the replacement image.",
  }
  return { state = "working", cancellable = true }
end

---@param record LinuxInstallAttempt
---@param attemptId string
---@return InstallOperation? terminal status, nil while preparation continues
local function advancePreparing(record, attemptId)
  local moved = recheckOriginal(record)
  if moved ~= nil then
    return failAttempt(record, attemptId, moved)
  end
  local dir = record.original:match("^(.*)/[^/]*$") or "."
  if not quotable(dir) then
    return failAttempt(record, attemptId, "the original image path is unsupported")
  end
  if not record.madeTemp then
    local temp = captureLine("mktemp -- " .. quote(dir .. "/.portemon-update-" .. attemptId .. ".XXXXXX"))
    if temp == nil or temp:sub(1, #dir + 1) ~= dir .. "/" then
      return failAttempt(record, attemptId, "the update storage is unavailable")
    end
    record.temp = temp
    record.madeTemp = true
  end
  local save = nil
  if love ~= nil and love.filesystem ~= nil and type(love.filesystem.getSaveDirectory) == "function" then
    local ok, root = pcall(love.filesystem.getSaveDirectory)
    if ok and type(root) == "string" and root ~= "" then
      save = root
    end
  end
  if save == nil then
    return failAttempt(record, attemptId, "the update storage is unavailable")
  end
  local source = io.open(save .. "/" .. record.packagePath.relative, "rb")
  if source == nil then
    return failAttempt(record, attemptId, "the verified package is unreadable")
  end
  if record.offset > 0 and source:seek("set", record.offset) == nil then
    source:close()
    return failAttempt(record, attemptId, "the verified package is unreadable")
  end
  local target = io.open(record.temp, "ab")
  if target == nil then
    source:close()
    return failAttempt(record, attemptId, "the update storage is unavailable")
  end
  local copied = 0
  local complete = false
  while copied < COPY_BUDGET_PER_POLL do
    local chunk = source:read(CHUNK_BYTES)
    if chunk == nil or chunk == "" then
      complete = true
      break
    end
    record.offset = record.offset + #chunk
    if not target:write(chunk) then
      source:close()
      target:close()
      return failAttempt(record, attemptId, "the update storage is unavailable")
    end
    copied = copied + 1
  end
  source:close()
  if not target:flush() then
    target:close()
    return failAttempt(record, attemptId, "the update storage is unavailable")
  end
  target:close()
  if not complete then
    record.message = "Preparing the replacement image."
    return nil
  end
  -- The staged image digest runs in the owned async hash worker; the poll
  -- path stays non-blocking and the digest rejoins here before any commit.
  if record.hashToken == nil then
    local hasher = assert(record.hasher, "staging owns its digest worker")
    local token = hasher:start(record.temp)
    if token == nil then
      return failAttempt(record, attemptId, "the staged image failed verification")
    end
    record.hashToken = token
    record.message = "Preparing the replacement image."
    return nil
  end
  local waiter = assert(record.hasher, "staging owns its digest worker")
  local status = waiter:poll(record.hashToken)
  if status.state == "working" then
    record.message = "Preparing the replacement image."
    return nil
  end
  record.hashToken = nil
  if status.state ~= "done" or type(status.digest) ~= "string" then
    return failAttempt(record, attemptId, "the staged image failed verification")
  end
  record.digest = status.digest
  if record.offset ~= record.candidate.size or record.digest ~= record.candidate.sha256:lower() then
    return failAttempt(record, attemptId, "the staged image failed verification")
  end
  if not validImageHeader(record.temp) then
    return failAttempt(record, attemptId, "the staged image failed verification")
  end
  if quotable(record.original) and quotable(record.temp) then
    os.execute("chmod --reference " .. quote(record.original) .. " " .. quote(record.temp) .. " >/dev/null 2>&1")
  end
  if not isExecutable(record.temp) then
    return failAttempt(record, attemptId, "the staged image lost its executable mode")
  end
  local tempIdentity = identityOf(record.temp)
  if not isRegularFile(tempIdentity) then
    return failAttempt(record, attemptId, "the staged image failed verification")
  end
  local movedAgain = recheckOriginal(record)
  if movedAgain ~= nil then
    return failAttempt(record, attemptId, movedAgain)
  end
  record.phase = "ready"
  record.message = "The replacement is ready; quitting applies it."
  return nil
end

---@param record LinuxInstallAttempt
---@param attemptId string
---@return InstallOperation
local function commitReplacement(record, attemptId)
  local moved = recheckOriginal(record)
  if moved ~= nil then
    return failAttempt(record, attemptId, moved)
  end
  local tempIdentity = identityOf(record.temp)
  if not isRegularFile(tempIdentity) or identitySize(tempIdentity) ~= record.candidate.size then
    return failAttempt(record, attemptId, "the staged image failed verification")
  end
  local ok = os.rename(record.temp, record.original)
  if not ok then
    return failAttempt(record, attemptId, "the replacement could not be applied")
  end
  record.madeTemp = false
  record.phase = "committed"
  -- The consumed download is reclaimed once the single atomic rename owns the
  -- original path; the installed image itself is never deleted here.
  if type(record.packagePath) == "table" and type(record.packagePath.relative) == "string" then
    pcall(love.filesystem.remove, record.packagePath.relative)
    if type(record.packagePath.absolute) == "string" then
      pcall(os.remove, record.packagePath.absolute)
    end
  end
  return { state = "exit", message = "Update installed. Close and reopen Portémon.", cancellable = false }
end

--- Polls the latest status for one attempt. Preparation advances in bounded
--- steps; only the single same-directory rename commits, and only once.
---@param attemptId string
---@return InstallOperation
function LinuxInstall.poll(attemptId)
  local record = _attempts[attemptId]
  if record == nil then
    return { state = "error", message = "no installer session owns this attempt", cancellable = false }
  end
  if record.phase == "committed" then
    return { state = "exit", message = "Update installed. Close and reopen Portémon.", cancellable = false }
  end
  if record.phase == "ready" then
    return commitReplacement(record, attemptId)
  end
  local terminal = advancePreparing(record, attemptId)
  if terminal ~= nil then
    return terminal
  end
  if record.phase == "ready" then
    return commitReplacement(record, attemptId)
  end
  return { state = "working", cancellable = true, message = record.message }
end

--- Retires one attempt before the atomic rename. The committed original
--- belongs to the user and can no longer be abandoned.
---@param attemptId string
---@return boolean true only when nothing native survives the cancel
function LinuxInstall.cancel(attemptId)
  local record = _attempts[attemptId]
  if record == nil then
    return false
  end
  if record.phase == "committed" then
    return false
  end
  cleanupAttempt(record, attemptId)
  return true
end

--- Retires noncommitted adapter state. The committed original is the
--- user's file and persists independently of this record.
function LinuxInstall.dispose()
  local owned = {}
  for attemptId, record in pairs(_attempts) do
    if record.phase ~= "committed" then
      owned[#owned + 1] = attemptId
    end
  end
  for _, attemptId in ipairs(owned) do
    local record = _attempts[attemptId]
    if record ~= nil then
      cleanupAttempt(record, attemptId)
    end
  end
end

return LinuxInstall
