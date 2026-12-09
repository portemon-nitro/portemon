-- Private async file-hashing owner for the desktop replacement backends.
-- Exactly one bounded host-tool child per digest: sha256sum on POSIX,
-- certutil on Windows. No Lua crypto, no FFI, no new dependency; only fixed
-- command words plus one quoted absolute native path ever reach the shell.
-- The frame poll never blocks on the child: it stays working with
-- determinate byte progress owned by the backend stepper, and the terminal
-- digest rejoins through the marker poll below. Both desktop backends are
-- the only consumers; nothing else reaches this owner.

---@class HashFile
---@field _jobs table<string, HashFileJob> live digest jobs by token
---@field _sequence integer issued job counter for token uniqueness
---@field _executor fun(command: string): boolean bounded child launcher
local HashFile = {}
HashFile.__index = HashFile

local HASH_TIMEOUT_SECONDS = 120

---@class HashFileJob
---@field absolutePath string absolute native file path under digest
---@field markerDir string save-root relative marker directory
---@field deadline integer operating-system time bound for the terminal state
---@field done boolean true once the child published its terminal marker

---@param value string one fixed shell word: a local tool path or a local path
---@return string safely single-quoted POSIX shell word
local function quotePosix(value)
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

---@return string host operating system name
local function hostOs()
  if love ~= nil and love.system ~= nil and type(love.system.getOS) == "function" then
    local ok, name = pcall(love.system.getOS)
    if ok and type(name) == "string" and name ~= "" then
      return name
    end
  end
  return "Linux"
end

---@param path string native path
---@return boolean safe to quote into a host command
local function quotable(path)
  if type(path) ~= "string" or path == "" then
    return false
  end
  for index = 1, #path do
    local byte = path:byte(index)
    if byte < 0x20 or byte == 0x7F then
      return false
    end
  end
  return true
end

---@param path string native path
---@return boolean true for an absolute path on this host
local function absolute(path)
  if not quotable(path) then
    return false
  end
  if hostOs() == "Windows" then
    -- Win32 accepts both separators; LÖVE save paths use forward slashes.
    return path:match("^%a:[\\/]") ~= nil or path:match("^\\\\") ~= nil
  end
  return path:sub(1, 1) == "/"
end

---@param name string fixed tool name, never caller or release text
---@return string? native tool path, nil when the host exposes none
local function findTool(name)
  assert(type(name) == "string" and name:match("^[a-z0-9_.-]+$") ~= nil, "only fixed tool names are probed")
  if hostOs() == "Windows" then
    local root = type(os.getenv) == "function" and os.getenv("SystemRoot") or nil
    if type(root) ~= "string" or root == "" or not quotable(root) then
      return nil
    end
    return root .. "\\System32\\" .. name .. ".exe"
  end
  local probe = io.popen("command -v " .. name .. " 2>/dev/null")
  if probe == nil then
    return nil
  end
  local found = probe:read("*l")
  probe:close()
  if type(found) ~= "string" or found == "" or not quotable(found) then
    return nil
  end
  return found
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

---@param output string raw host-tool stdout
---@return string? strict lowercase digest, nil when the output is hostile
local function strictDigest(output)
  if type(output) ~= "string" or output == "" then
    return nil
  end
  for line in (output .. "\n"):gmatch("([^\n]*)\n") do
    local digest = strictLine(line)
    if digest ~= nil then
      -- The POSIX summary prefixes the digest before the file name, so the
      -- first digest-shaped line is the file digest; the Windows report
      -- prints the digest on its own line with no other digest-shaped text.
      return digest
    end
  end
  return nil
end

---@param output string raw marker bytes
---@return string? strict lowercase digest, nil when the marker is hostile
function HashFile._parseDigest(output)
  return strictDigest(output)
end

---@class HashPosixSpec
---@field tool string fixed sha256sum path
---@field timeout string? fixed timeout path, nil when the host exposes none
---@field path string absolute native file path, never release text
---@field markerDir string save-root relative marker directory

--- Builds the bounded POSIX digest child without executing it: the digest
--- of exactly one absolute path lands in the marker directory, fixed words
--- only, no network text, and the rename publishes exactly one terminal.
---@param spec HashPosixSpec
---@return string shell child command
function HashFile._posixCommand(spec)
  assert(type(spec) == "table", "the posix digest child needs its fixed words")
  assert(type(spec.tool) == "string" and spec.tool ~= "", "the posix digest child needs its tool")
  assert(type(spec.path) == "string" and spec.path ~= "", "the posix digest child needs its file")
  assert(type(spec.markerDir) == "string" and spec.markerDir ~= "", "the posix digest child needs its markers")
  local hashed = "sha256sum -- " .. quotePosix(spec.path)
  if type(spec.timeout) == "string" and spec.timeout ~= "" then
    hashed = quotePosix(spec.timeout) .. " " .. tostring(HASH_TIMEOUT_SECONDS) .. " " .. hashed
  end
  hashed = hashed
    .. ' 2>/dev/null | cut -d" " -f1 1> '
    .. quotePosix(spec.markerDir .. "/digest.tmp")
    .. " && mv "
    .. quotePosix(spec.markerDir .. "/digest.tmp")
    .. " "
    .. quotePosix(spec.markerDir .. "/digest")
  return "( "
    .. hashed
    .. " ) >/dev/null 2>&1 || "
    .. "( printf failed > "
    .. quotePosix(spec.markerDir .. "/error.tmp")
    .. " && mv "
    .. quotePosix(spec.markerDir .. "/error.tmp")
    .. " "
    .. quotePosix(spec.markerDir .. "/error")
    .. " ) >/dev/null 2>&1 &"
end

---@class HashWindowsSpec
---@field tool string fixed certutil path
---@field path string absolute native file path, never release text
---@field markerDir string save-root relative marker directory

--- Builds the bounded Windows digest child without executing it: the
--- system digest of exactly one absolute path lands in the marker
--- directory with the same temp+rename protocol, cmd-compatible double
--- quoting, fixed words only, and detachment without PowerShell.
---@param spec HashWindowsSpec
---@return string detached child command
function HashFile._windowsCommand(spec)
  assert(type(spec) == "table", "the windows digest child needs its fixed words")
  assert(type(spec.tool) == "string" and spec.tool ~= "", "the windows digest child needs its tool")
  assert(type(spec.path) == "string" and spec.path ~= "", "the windows digest child needs its file")
  assert(type(spec.markerDir) == "string" and spec.markerDir ~= "", "the windows digest child needs its markers")
  local dir = spec.markerDir:gsub("/", "\\")
  local hashed = quoteWindows(spec.tool)
    .. " -hashfile "
    .. quoteWindows(spec.path)
    .. " SHA256 1> "
    .. quoteWindows(dir .. "\\digest.tmp")
    .. " 2> NUL && move /y "
    .. quoteWindows(dir .. "\\digest.tmp")
    .. " "
    .. quoteWindows(dir .. "\\digest")
    .. " > NUL"
  return 'start /b "" cmd /c "('
    .. hashed
    .. ") || (echo failed 1> "
    .. quoteWindows(dir .. "\\error.tmp")
    .. " && move /y "
    .. quoteWindows(dir .. "\\error.tmp")
    .. " "
    .. quoteWindows(dir .. "\\error")
    .. ' > NUL)" >NUL 2>&1'
end

---@param command string complete bounded child command
---@return boolean launched
local function defaultExecutor(command)
  local launched = os.execute(command)
  return launched == true or launched == 0
end

---@param executor (fun(command: string): boolean)? test-owned child launcher, nil for the host shell
---@return HashFile? attempt-owned digest worker, nil without its save root
function HashFile.new(executor)
  if executor ~= nil and type(executor) ~= "function" then
    return nil
  end
  if love == nil or love.filesystem == nil then
    return nil
  end
  return setmetatable({
    _jobs = {},
    _sequence = 0,
    _executor = executor or defaultExecutor,
  }, HashFile)
end

local hashCounter = 0

---@return string opaque unique lowercase hex job token
local function newToken()
  hashCounter = hashCounter + 1
  local parts = {}
  for _ = 1, 8 do
    parts[#parts + 1] = string.format("%x", math.random(0, 15))
  end
  return table.concat(parts) .. string.format("%x", hashCounter % 16)
end

---@param owner HashFile
---@param token string
local function cleanupJob(owner, token)
  local job = owner._jobs[token]
  owner._jobs[token] = nil
  if job ~= nil and type(job.markerDir) == "string" and job.markerDir:match("^updates/%.hash%-[0-9a-f]+$") ~= nil then
    local items = love.filesystem.getDirectoryItems(job.markerDir)
    if type(items) == "table" then
      for _, name in ipairs(items) do
        love.filesystem.remove(job.markerDir .. "/" .. name)
      end
    end
    love.filesystem.remove(job.markerDir)
  end
end

--- Starts one bounded digest of an absolute native file. Only fixed words
--- plus the quoted path reach the shell; release text, URLs, and manifest
--- bytes never do.
---@param absolutePath string absolute native file path, never release or UI text
---@return string? job token
---@return string? failure detail, nil on launch
function HashFile:start(absolutePath)
  local owner = self
  if not absolute(absolutePath) then
    return nil, "the file path is malformed"
  end
  local osName = hostOs()
  local command
  if osName == "Windows" then
    if absolutePath:find('"', 1, true) ~= nil then
      return nil, "the file path is malformed"
    end
    local tool = findTool("certutil")
    if tool == nil then
      return nil, "no file digest facility on this host"
    end
    local token = newToken()
    local markerDir = "updates/.hash-" .. token
    love.filesystem.createDirectory(markerDir)
    command = HashFile._windowsCommand({ tool = tool, path = absolutePath, markerDir = markerDir })
    if not owner._executor(command) then
      cleanupJob(owner, token)
      return nil, "the file digest child could not start"
    end
    owner._jobs[token] = {
      absolutePath = absolutePath,
      markerDir = markerDir,
      deadline = os.time() + HASH_TIMEOUT_SECONDS,
      done = false,
    }
    return token
  end
  if absolutePath:sub(1, 1) ~= "/" then
    return nil, "the file path is malformed"
  end
  local tool = findTool("sha256sum")
  if tool == nil then
    return nil, "no file digest facility on this host"
  end
  local token = newToken()
  local markerDir = "updates/.hash-" .. token
  love.filesystem.createDirectory(markerDir)
  command = HashFile._posixCommand({
    tool = tool,
    timeout = findTool("timeout"),
    path = absolutePath,
    markerDir = markerDir,
  })
  if not owner._executor(command) then
    cleanupJob(owner, token)
    return nil, "the file digest child could not start"
  end
  owner._jobs[token] = {
    absolutePath = absolutePath,
    markerDir = markerDir,
    deadline = os.time() + HASH_TIMEOUT_SECONDS,
    done = false,
  }
  return token
end

---@class HashPollStatus
---@field state string working|done|error|cancelled
---@field digest string? strict lowercase digest on done
---@field message string? human-readable failure detail

--- Polls one digest job without blocking. The terminal marker is consumed
--- exactly once; late results after cancel or dispose never publish.
---@param token string
---@return HashPollStatus
function HashFile:poll(token)
  local owner = self
  local job = owner._jobs[token]
  if job == nil then
    return { state = "cancelled" }
  end
  if os.time() > job.deadline then
    cleanupJob(owner, token)
    return { state = "error", message = "the file digest is unavailable" }
  end
  local digestOk, digestText = pcall(love.filesystem.read, job.markerDir .. "/digest")
  if digestOk and type(digestText) == "string" then
    local digest = strictDigest(digestText)
    if digest ~= nil then
      cleanupJob(owner, token)
      return { state = "done", digest = digest }
    end
  end
  local errorOk, errorText = pcall(love.filesystem.read, job.markerDir .. "/error")
  if errorOk and type(errorText) == "string" and errorText ~= "" then
    cleanupJob(owner, token)
    return { state = "error", message = "the file digest is unavailable" }
  end
  if digestOk and type(digestText) == "string" and digestText ~= "" and strictDigest(digestText) == nil then
    -- A digest-shaped marker never arrives partially: a present but
    -- hostile digest marker is a verification failure, never a silent pass.
    cleanupJob(owner, token)
    return { state = "error", message = "the file digest is unavailable" }
  end
  return { state = "working" }
end

--- Retires one digest job before its terminal marker lands. The bounded
--- child finishes on its own deadline while its marker stays ignored.
---@param token string
---@return boolean accepted
function HashFile:cancel(token)
  local owner = self
  if owner._jobs[token] == nil then
    return false
  end
  cleanupJob(owner, token)
  return true
end

--- Retires every noncommitted digest job owned by this worker. Digests
--- already handed to a committed install never pass through here.
function HashFile:dispose()
  local owner = self
  local owned = {}
  for token in pairs(owner._jobs) do
    owned[#owned + 1] = token
  end
  for _, token in ipairs(owned) do
    cleanupJob(owner, token)
  end
end

return HashFile
