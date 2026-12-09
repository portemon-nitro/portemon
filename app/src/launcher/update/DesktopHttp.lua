-- Private desktop transfer owner: one bounded curl child per request over
-- the operating system's HTTPS facility. Each request owns an attempt
-- directory, streams to a `.part` file, verifies size and SHA-256 through
-- OS tools only, then atomically publishes the canonical asset name.
-- No Lua crypto, no shell interpolation of network text, no UI-thread
-- waiting: completion is a marker file the frame poll reads.

---@class DesktopHttpRetired
---@field relativePath string owned stage path
---@field deadline integer operating-system time bound for the retired attempt

---@class DesktopHttp
---@field _requests table<string, DesktopHttpRequest> live transfers by attempt identity
---@field _retiring table<string, DesktopHttpRetired> retired attempts awaiting reclaim

local DesktopHttp = {}
DesktopHttp.__index = DesktopHttp

local MAX_REDIRECTS = 5
local CONNECT_TIMEOUT = 10

local USER_AGENT = "Portemon-Nitro-Updater"
local GITHUB_ACCEPT = "Accept: application/vnd.github+json"
-- The documented release API version travels on every release check and
-- package fetch, alongside the project user agent and media type.
local API_VERSION_NAME = "X-GitHub-Api-Version"
local API_VERSION = "2022-11-28"

---@class DesktopHttpRequest
---@field url string canonical transfer URL
---@field relativePath string owned stage path
---@field limitBytes integer bound for the transfer
---@field deadline integer operating-system time bound for the terminal state
---@field hashRequired boolean true when the closed file must carry a digest

---@param id string
---@return string attempt directory relative to the save root
local function attemptDir(id)
  return "updates/" .. id
end

---@param value string one fixed shell word: a local path, a number, or a validated URL
---@return string safely single-quoted shell word
local function quote(value)
  assert(type(value) == "string", "only fixed text reaches the shell")
  assert(value ~= "", "shell words are never empty")
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

---@param value string one fixed shell word: a local tool path or a local path
---@return string safely double-quoted Windows shell word
local function quoteWindows(value)
  assert(type(value) == "string", "only fixed text reaches the shell")
  assert(value ~= "", "shell words are never empty")
  assert(value:find('"', 1, true) == nil, "windows shell words never quote")
  return '"' .. value .. '"'
end

---@return string?
local function findCurl()
  local osName = love ~= nil and love.system ~= nil and type(love.system.getOS) == "function" and love.system.getOS()
    or "Linux"
  if osName == "macOS" or osName == "OS X" then
    return "/usr/bin/curl"
  end
  local probe = io.popen("command -v curl 2>/dev/null")
  if probe == nil then
    return nil
  end
  local path = probe:read("*l")
  probe:close()
  if type(path) ~= "string" or path == "" then
    return nil
  end
  return path
end

---@param path string
---@return boolean true when the path stays inside updates/<id>/
local function isStagedPath(path)
  if type(path) ~= "string" then
    return false
  end
  if path:find("%.%.", 1, true) ~= nil or path:sub(1, 1) == "/" then
    return false
  end
  return path:match("^updates/[0-9a-f]+/[^/]+$") ~= nil
end

---@param line string one host-tool output line
---@return string? strict lowercase digest, nil when the line carries none
local function strictLine(line)
  -- The POSIX summary prefixes the digest before the file name; the
  -- Windows report prints the digest alone or byte-spaced on its own line.
  local token = line:match("^%s*([0-9a-fA-F]+)")
  if token ~= nil and #token == 64 then
    return token:lower()
  end
  local compact = line:gsub("%s+", "")
  if #compact == 64 and compact:match("^[0-9a-fA-F]+$") ~= nil then
    return compact:lower()
  end
  return nil
end

-- Strict marker digest parse shared in shape with the backend hash owner.
-- It stays local so the desktop transfer never depends on backend hashing.
---@param text string raw marker bytes
---@return string? strict lowercase digest, nil when the marker is hostile
function DesktopHttp._parseDigest(text)
  if type(text) ~= "string" or text == "" then
    return nil
  end
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    local digest = strictLine(line)
    if digest ~= nil then
      return digest
    end
  end
  return nil
end

---@class DesktopPosixSpec
---@field curl string fixed local curl path
---@field url string canonical transfer URL, never UI or mod text
---@field relativePath string owned stage path
---@field dir string owned attempt directory
---@field saveDir string native save directory the child works from
---@field limitBytes integer bound for the transfer
---@field timeoutSeconds integer total deadline
---@field hashRequired boolean true when the closed file must carry a digest

--- Builds the bounded POSIX child without executing it. The child owns the
--- curl fetch, the optional digest of the staged part, and one terminal
--- marker: fixed command words are quoted, no network text reaches the
--- shell, and the marker rename publishes exactly one terminal state.
---@param spec DesktopPosixSpec
---@return string shell child command
function DesktopHttp._posixChild(spec)
  assert(type(spec) == "table", "the posix child needs its fixed words")
  assert(type(spec.curl) == "string" and spec.curl ~= "", "the posix child needs its curl")
  assert(type(spec.url) == "string" and spec.url ~= "", "the posix child needs its URL")
  assert(type(spec.relativePath) == "string" and spec.relativePath ~= "", "the posix child needs its stage")
  assert(type(spec.dir) == "string" and spec.dir ~= "", "the posix child needs its attempt directory")
  assert(type(spec.saveDir) == "string" and spec.saveDir ~= "", "the posix child needs its working directory")
  local maxBlocks = math.floor(spec.limitBytes / 512) + 1
  local maxTime = math.floor(math.min(spec.timeoutSeconds, 300))
  local fetch = table.concat({
    quote(spec.curl),
    "--fail --silent --show-error --location --max-redirs",
    tostring(MAX_REDIRECTS),
    "--proto =https --proto-redir =https",
    "--connect-timeout",
    tostring(CONNECT_TIMEOUT),
    "--max-time",
    tostring(maxTime),
    "--max-filesize",
    tostring(spec.limitBytes),
    "--user-agent",
    quote(USER_AGENT),
    "--header",
    quote(GITHUB_ACCEPT),
    "--header",
    quote(API_VERSION_NAME .. ": " .. API_VERSION),
    "--output",
    quote(spec.relativePath),
    quote(spec.url),
  }, " ")
  local chain = fetch .. " 2> " .. quote(spec.dir .. "/curl.err")
  if spec.hashRequired then
    chain = chain
      .. " && sha256sum -- "
      .. quote(spec.relativePath)
      .. ' 2>/dev/null | cut -d" " -f1 1> '
      .. quote(spec.dir .. "/sha256.tmp")
      .. " && mv "
      .. quote(spec.dir .. "/sha256.tmp")
      .. " "
      .. quote(spec.dir .. "/sha256")
  end
  chain = chain
    .. " && printf done > "
    .. quote(spec.dir .. "/complete.tmp")
    .. " && mv "
    .. quote(spec.dir .. "/complete.tmp")
    .. " "
    .. quote(spec.dir .. "/complete")
  local script = table.concat({
    "set -C",
    "cd " .. quote(spec.saveDir),
    "export LD_LIBRARY_PATH=",
    "export LD_PRELOAD=",
    "ulimit -f " .. tostring(maxBlocks),
    "rm -f " .. quote(spec.dir .. "/complete") .. " " .. quote(spec.dir .. "/error") .. " " .. quote(
      spec.dir .. "/sha256"
    ) .. " " .. quote(spec.dir .. "/curl.err") .. " " .. quote(spec.dir .. "/complete.tmp") .. " " .. quote(
      spec.dir .. "/error.tmp"
    ) .. " " .. quote(spec.dir .. "/sha256.tmp"),
    chain,
  }, " && ")
  return "( "
    .. script
    .. " ) >/dev/null 2>&1 || "
    .. "( cd "
    .. quote(spec.saveDir)
    .. " && printf failed > "
    .. quote(spec.dir .. "/error.tmp")
    .. " && mv "
    .. quote(spec.dir .. "/error.tmp")
    .. " "
    .. quote(spec.dir .. "/error")
    .. " ) >/dev/null 2>&1 &"
end

---@class DesktopWindowsSpec
---@field curlExe string fixed system curl path
---@field certutilExe string fixed system digest path
---@field url string canonical transfer URL, never UI or mod text
---@field relativePath string owned stage path with forward slashes
---@field dir string owned attempt directory with forward slashes
---@field saveDir string native save directory the child works from
---@field limitBytes integer bound for the transfer
---@field timeoutSeconds integer total deadline
---@field hashRequired boolean true when the closed file must carry a digest

--- Builds the bounded Windows child without executing it. The child runs
--- the system curl fetch followed by the system digest of the staged part
--- in the same detached flow, with the same marker protocol as POSIX:
--- cmd-compatible double quoting, fixed words only, an explicit working
--- directory outside the install, and detachment without PowerShell.
---@param spec DesktopWindowsSpec
---@return string detached child command
function DesktopHttp._windowsChild(spec)
  assert(type(spec) == "table", "the windows child needs its fixed words")
  assert(type(spec.curlExe) == "string" and spec.curlExe ~= "", "the windows child needs its curl")
  assert(type(spec.certutilExe) == "string" and spec.certutilExe ~= "", "the windows child needs its digest tool")
  assert(type(spec.url) == "string" and spec.url ~= "", "the windows child needs its URL")
  assert(type(spec.relativePath) == "string" and spec.relativePath ~= "", "the windows child needs its stage")
  assert(type(spec.dir) == "string" and spec.dir ~= "", "the windows child needs its attempt directory")
  assert(type(spec.saveDir) == "string" and spec.saveDir ~= "", "the windows child needs its working directory")
  assert(
    type(spec.limitBytes) == "number" and spec.limitBytes % 1 == 0 and spec.limitBytes > 0,
    "the windows child needs its byte bound"
  )
  local maxTime = math.floor(math.min(spec.timeoutSeconds, 300))
  local part = spec.relativePath:gsub("/", "\\")
  local dir = spec.dir:gsub("/", "\\")
  local save = spec.saveDir:gsub("/", "\\")
  local fetch = table.concat({
    quoteWindows(spec.curlExe),
    "--fail --silent --show-error --location --max-redirs",
    tostring(MAX_REDIRECTS),
    "--proto =https --proto-redir =https",
    "--connect-timeout",
    tostring(CONNECT_TIMEOUT),
    "--max-time",
    tostring(maxTime),
    "--max-filesize",
    tostring(spec.limitBytes),
    "--user-agent",
    quoteWindows(USER_AGENT),
    "--header",
    quoteWindows(GITHUB_ACCEPT),
    "--header",
    quoteWindows(API_VERSION_NAME .. ": " .. API_VERSION),
    "--output",
    quoteWindows(part),
    quoteWindows(spec.url),
  }, " ")
  local chain = fetch .. " 2> " .. quoteWindows(dir .. "\\curl.err")
  if spec.hashRequired then
    chain = chain
      .. " && "
      .. quoteWindows(spec.certutilExe)
      .. " -hashfile "
      .. quoteWindows(part)
      .. " SHA256 1> "
      .. quoteWindows(dir .. "\\sha256.tmp")
      .. " 2> NUL && move /y "
      .. quoteWindows(dir .. "\\sha256.tmp")
      .. " "
      .. quoteWindows(dir .. "\\sha256")
      .. " > NUL"
  end
  chain = chain
    .. " && echo done 1> "
    .. quoteWindows(dir .. "\\complete.tmp")
    .. " && move /y "
    .. quoteWindows(dir .. "\\complete.tmp")
    .. " "
    .. quoteWindows(dir .. "\\complete")
    .. " > NUL"
  local failed = "echo failed 1> "
    .. quoteWindows(dir .. "\\error.tmp")
    .. " && move /y "
    .. quoteWindows(dir .. "\\error.tmp")
    .. " "
    .. quoteWindows(dir .. "\\error")
    .. " > NUL"
  return "cd /d "
    .. quoteWindows(save)
    .. " && del /f /q "
    .. quoteWindows(dir .. "\\complete")
    .. " "
    .. quoteWindows(dir .. "\\error")
    .. " "
    .. quoteWindows(dir .. "\\sha256")
    .. " "
    .. quoteWindows(dir .. "\\curl.err")
    .. " "
    .. quoteWindows(dir .. "\\complete.tmp")
    .. " "
    .. quoteWindows(dir .. "\\error.tmp")
    .. " "
    .. quoteWindows(dir .. "\\sha256.tmp")
    .. ' >NUL 2>&1 & start /b "" cmd /c "('
    .. chain
    .. ") || ("
    .. failed
    .. ')" >NUL 2>&1'
end

function DesktopHttp.new()
  return setmetatable({ _requests = {}, _retiring = {} }, DesktopHttp)
end

---@param self DesktopHttp
local function sweepRetiring(self)
  -- Reclaim exactly the retired attempt directories this owner cancelled
  -- or timed out: a detached child can only write inside its own retired
  -- directory, so a late completion reclaims its own output here instead
  -- of stranding bytes with no owner. Successors use unique directories
  -- and are never scanned.
  if self._retiring == nil then
    return
  end
  local now = os.time()
  for id, retired in pairs(self._retiring) do
    local dir = attemptDir(id)
    local finished = love.filesystem.getInfo(dir .. "/complete") ~= nil
      or love.filesystem.getInfo(dir .. "/error") ~= nil
    if now > (retired.deadline or 0) or finished then
      pcall(love.filesystem.remove, retired.relativePath)
      pcall(love.filesystem.remove, dir .. "/complete")
      pcall(love.filesystem.remove, dir .. "/complete.tmp")
      pcall(love.filesystem.remove, dir .. "/error")
      pcall(love.filesystem.remove, dir .. "/error.tmp")
      pcall(love.filesystem.remove, dir .. "/sha256")
      pcall(love.filesystem.remove, dir .. "/sha256.tmp")
      pcall(love.filesystem.remove, dir .. "/curl.err")
      pcall(love.filesystem.remove, dir)
      if love.filesystem.getInfo(dir) == nil then
        self._retiring[id] = nil
      elseif now > (retired.deadline or 0) + 60 then
        self._retiring[id] = nil
      end
    end
  end
end

---@param self DesktopHttp
---@param id string
---@param request DesktopHttpRequest
local function retireRequest(self, id, request)
  self._requests[id] = nil
  self._retiring = self._retiring or {}
  self._retiring[id] = { relativePath = request.relativePath, deadline = request.deadline }
  sweepRetiring(self)
end

---@param url string canonical GitHub URL, never UI or mod text
---@param relativePath string owned stage path such as updates/<id>/package.part
---@param limitBytes integer bound for the transfer
---@param timeoutSeconds integer total deadline
---@param expectedSha256 string? digest the closed file must carry, nil for metadata
---@return string? requestId
---@return string? failure
function DesktopHttp:start(url, relativePath, limitBytes, timeoutSeconds, expectedSha256)
  if type(url) ~= "string" or url:find("^https://", 1) == nil then
    return nil, "only exact HTTPS transfers are allowed"
  end
  if
    url:find("^https://api%.github%.com/repos/portemon%-nitro/portemon/", 1) == nil
    and url:find("^https://github%.com/portemon%-nitro/portemon/", 1) == nil
  then
    return nil, "only the project release account is allowed"
  end
  if not isStagedPath(relativePath) then
    return nil, "only attempt-owned stage paths are allowed"
  end
  if type(limitBytes) ~= "number" or limitBytes % 1 ~= 0 or limitBytes <= 0 then
    return nil, "the transfer needs a positive byte bound"
  end
  if type(timeoutSeconds) ~= "number" or timeoutSeconds <= 0 or timeoutSeconds ~= timeoutSeconds then
    return nil, "the transfer needs a positive deadline"
  end
  if love == nil or love.filesystem == nil then
    return nil, "the desktop transfer needs its save root"
  end
  local id = relativePath:match("^updates/([0-9a-f]+)/")
  if id == nil then
    return nil, "the stage path needs its attempt identity"
  end
  if self._requests[id] ~= nil then
    return nil, "the attempt already owns a transfer"
  end
  local hashRequired = expectedSha256 ~= nil
  local hostOs = love.system ~= nil and type(love.system.getOS) == "function" and love.system.getOS() or "Linux"
  local saveDir = love.filesystem.getSaveDirectory()
  local dir = attemptDir(id)
  love.filesystem.createDirectory(dir)
  local command
  if hostOs == "Windows" then
    local root = type(os.getenv) == "function" and os.getenv("SystemRoot") or nil
    if type(root) ~= "string" or root == "" then
      return nil, "automatic download needs its native helper on this host"
    end
    local curlExe = root .. "\\System32\\curl.exe"
    local certutilExe = root .. "\\System32\\certutil.exe"
    local function readable(path)
      local probe = io.open(path, "rb")
      if probe == nil then
        return false
      end
      probe:close()
      return true
    end
    if not readable(curlExe) or not readable(certutilExe) then
      return nil, "automatic download needs its native helper on this host"
    end
    command = DesktopHttp._windowsChild({
      curlExe = curlExe,
      certutilExe = certutilExe,
      url = url,
      relativePath = relativePath,
      dir = dir,
      saveDir = saveDir,
      limitBytes = limitBytes,
      timeoutSeconds = timeoutSeconds,
      hashRequired = hashRequired,
    })
  else
    local curl = findCurl()
    if curl == nil or curl == "" then
      return nil, "no HTTPS transfer facility on this host"
    end
    -- The POSIX child is capped by ulimit and a scrubbed loader
    -- environment; the marker rename publishes exactly one terminal state.
    command = DesktopHttp._posixChild({
      curl = curl,
      url = url,
      relativePath = relativePath,
      dir = dir,
      saveDir = saveDir,
      limitBytes = limitBytes,
      timeoutSeconds = timeoutSeconds,
      hashRequired = hashRequired,
    })
  end
  local launched = os.execute(command)
  if launched ~= true and launched ~= 0 then
    return nil, "the transfer child could not start"
  end
  local maxTime = math.floor(math.min(timeoutSeconds, 300))
  local startedAt = os.time()
  sweepRetiring(self)
  self._requests[id] = {
    url = url,
    relativePath = relativePath,
    limitBytes = limitBytes,
    deadline = startedAt + maxTime + CONNECT_TIMEOUT,
    hashRequired = hashRequired,
  }
  return id
end

---@param id string
---@return HttpTransferStatus status with state working|done|error|cancelled
function DesktopHttp:poll(id)
  local request = self._requests[id]
  if request == nil then
    return { state = "cancelled", bytes = 0 }
  end
  if os.time() > request.deadline then
    retireRequest(self, id, request)
    return { state = "error", bytes = 0, message = "the transfer exceeded its deadline" }
  end
  local info = love.filesystem.getInfo(request.relativePath)
  local bytes = 0
  if info ~= nil and type(info.size) == "number" then
    bytes = info.size
  end
  if bytes > request.limitBytes then
    love.filesystem.remove(request.relativePath)
    retireRequest(self, id, request)
    return { state = "error", bytes = bytes, message = "the transfer exceeded its bound" }
  end
  if love.filesystem.getInfo(attemptDir(id) .. "/complete") ~= nil then
    -- Terminal consumption retires the backend request exactly when the
    -- wrapper consumes it, so sequential pages with one check identity can
    -- proceed without a second drain poll. Markers are reclaimed at the
    -- boundary; only the verified package bytes stay for the owner.
    self._requests[id] = nil
    sweepRetiring(self)
    pcall(love.filesystem.remove, attemptDir(id) .. "/complete")
    pcall(love.filesystem.remove, attemptDir(id) .. "/complete.tmp")
    pcall(love.filesystem.remove, attemptDir(id) .. "/error")
    pcall(love.filesystem.remove, attemptDir(id) .. "/error.tmp")
    pcall(love.filesystem.remove, attemptDir(id) .. "/curl.err")
    local readOk, text = pcall(love.filesystem.read, attemptDir(id) .. "/sha256")
    local digest = readOk and type(text) == "string" and DesktopHttp._parseDigest(text) or nil
    if request.hashRequired and digest == nil then
      -- A missing or malformed digest on a digest-required candidate is a
      -- verification failure, never a silent pass.
      pcall(love.filesystem.remove, attemptDir(id) .. "/sha256")
      pcall(love.filesystem.remove, attemptDir(id) .. "/sha256.tmp")
      return { state = "error", bytes = bytes, message = "the transfer failed verification" }
    end
    if digest ~= nil then
      pcall(love.filesystem.remove, attemptDir(id) .. "/sha256")
      pcall(love.filesystem.remove, attemptDir(id) .. "/sha256.tmp")
      return { state = "done", bytes = bytes, sha256 = digest }
    end
    return { state = "done", bytes = bytes }
  end
  if love.filesystem.getInfo(attemptDir(id) .. "/error") ~= nil then
    local failed = request
    retireRequest(self, id, request)
    pcall(love.filesystem.remove, attemptDir(id) .. "/error")
    pcall(love.filesystem.remove, attemptDir(id) .. "/error.tmp")
    pcall(love.filesystem.remove, attemptDir(id) .. "/complete")
    pcall(love.filesystem.remove, attemptDir(id) .. "/complete.tmp")
    pcall(love.filesystem.remove, attemptDir(id) .. "/sha256")
    pcall(love.filesystem.remove, attemptDir(id) .. "/sha256.tmp")
    pcall(love.filesystem.remove, attemptDir(id) .. "/curl.err")
    pcall(love.filesystem.remove, failed.relativePath)
    return { state = "error", bytes = bytes, message = "the transfer failed" }
  end
  return { state = "working", bytes = bytes }
end

---@param id string
---@return boolean accepted
function DesktopHttp:cancel(id)
  local request = self._requests[id]
  if request == nil then
    return false
  end
  -- Logical retirement is immediate, but physical retirement stays with
  -- the transport owner: the bounded child finishes on its own deadline
  -- while its markers are ignored. The retired directory is reclaimed by
  -- the retiring sweep (this owner only), so a still-running worker cannot
  -- strand bytes that a successor could observe and a late completion
  -- reclaims its own output instead of leaving an orphan. Unique
  -- directories still isolate the successor.
  local retired = request
  retireRequest(self, id, request)
  local dir = attemptDir(id)
  pcall(love.filesystem.remove, retired.relativePath)
  pcall(love.filesystem.remove, dir .. "/complete")
  pcall(love.filesystem.remove, dir .. "/complete.tmp")
  pcall(love.filesystem.remove, dir .. "/error")
  pcall(love.filesystem.remove, dir .. "/error.tmp")
  pcall(love.filesystem.remove, dir .. "/sha256")
  pcall(love.filesystem.remove, dir .. "/sha256.tmp")
  pcall(love.filesystem.remove, dir .. "/curl.err")
  pcall(love.filesystem.remove, dir)
  return true
end

function DesktopHttp:dispose()
  for id, request in pairs(self._requests) do
    retireRequest(self, id, request)
  end
  sweepRetiring(self)
  self._requests = {}
end

return DesktopHttp
