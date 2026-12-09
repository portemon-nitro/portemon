-- Private Windows full-package replacement backend behind the platform
-- dispatch. Stages the verified release ZIP into an updater-owned directory
-- on a poll-budgeted stepper, launches the detached native helper with the
-- exact parent identity and stage digest, and hands off only once the helper
-- publishes its ready marker. The helper owns the directory swap, rollback,
-- and relaunch after the application quits cleanly; this adapter never
-- touches the installed tree, kills no process, and deletes only its own
-- stage when nothing was transferred.

local HashFile = require("app.src.launcher.update.HashFile")
local Release = require("app.src.launcher.update.Release")

local WindowsInstall = {}

local MANIFEST_NAME = "portemon-install.tsv"
local PRODUCT_EXE = "Portemon Nitro.exe"
local HELPER_EXE = "portemon-update.exe"
local MANIFEST_HEADER = "PORTEMON-INSTALL-1"
local MARKER_HEADER = "PORTEMON-WINDOWS-UPDATE-1"
local READY_NAME = "windows-ready.tsv"
local APPROVED_NAME = "windows-exit-approved.tsv"
local RESULT_NAME = "windows-result.tsv"
local MOUNT_PREFIX = "__portemon_update_"
local STAGE_SUFFIX = "windows-stage"

local MAX_FILES = 4096
local MAX_TOTAL_BYTES = 1024 * 1024 * 1024
local MAX_MANIFEST_BYTES = 1024 * 1024
local MAX_MARKER_BYTES = 65536
local CHUNK_BYTES = 65536
local COPY_BUDGET_PER_POLL = 32
local READY_TIMEOUT_SECONDS = 120

---@class WindowsInstallAttempt
---@field candidate ReleaseCandidate frozen release candidate carried by the attempt
---@field currentVersion string installed release version carried by the attempt
---@field packagePath UpdaterPackagePath verified package stage path
---@field phase string staging|waiting|handedoff|failed
---@field mountpoint string isolated archive mount prefix
---@field mounted boolean true while the verified archive stays mounted
---@field manifest WindowsManifestEntry[]? parsed inventory rows in canonical order
---@field entryIndex integer next inventory row to stage
---@field entryOffset integer staged bytes of the current inventory row
---@field stageManifestSha string? lowercase digest of the staged inventory
---@field manifestText string? raw target inventory bytes for the staged copy
---@field installedHelperSha string? lowercase digest of the installed helper from the installed inventory
---@field helperCopyStarted boolean true once the installed helper copy hash is in flight
---@field stageDir string updater-owned stage directory in the save root
---@field helperPath string updater-owned helper copy in the save root
---@field helperHandle unknown? live detached helper process handle
---@field deadline integer frame-clock bound for the ready marker
---@field transferred boolean true once the helper owns the stage
---@field approved boolean true once the clean-exit approval is published
---@field hasher HashFile attempt-owned digest worker
---@field hashToken string? live digest job
---@field hashExpect string? expected digest for the live job, nil when capturing
---@field hashEntry WindowsManifestEntry? staged row the live job digests
---@field stagePhase string entries|manifest|helper staging step owning the poll
---@field manifestWritten boolean true once the staged inventory is written
---@field helperVerified boolean true once the installed helper matches its inventory
---@field message string? latest human-readable detail for the operation view

local _attempts = {} ---@type table<string, WindowsInstallAttempt>

local spawnFfi = nil ---@type table?
local spawnKernel = nil ---@type table?
local spawnDeclared = false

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
---@return string? exact Windows asset file name for the version
local function assetFor(version)
  if type(version) ~= "string" or version == "" then
    return nil
  end
  return Release.assetName(version, "windows")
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
    return "the update candidate is not an exact Windows package"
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

---@param directory string native directory path
---@return string native path with a trailing separator removed
---@return integer substitution count
local function stripTrailing(directory)
  return directory:gsub("[\\/]+$", "")
end

---@param path string native path
---@return string directory portion of the path
local function parentDir(path)
  local trimmed = stripTrailing(path)
  local dir = trimmed:match("^(.*)[\\/][^\\/]*$")
  if dir == nil or dir == "" then
    return trimmed
  end
  return dir
end

---@return string? native save directory, nil when the host exposes none
local function saveDir()
  if love == nil or love.filesystem == nil or type(love.filesystem.getSaveDirectory) ~= "function" then
    return nil
  end
  local ok, dir = pcall(love.filesystem.getSaveDirectory)
  if not ok or type(dir) ~= "string" or dir == "" then
    return nil
  end
  return (stripTrailing(dir))
end

---@param native string native path with forward slashes
---@return string native path with Windows separators
---@return integer substitution count
local function toWideNative(native)
  return native:gsub("/", "\\")
end

---@class WindowsInstallFilesystem: love.filesystem
---@field getExecutablePath function? host executable path probe

---@return string? native installed root, nil when this host cannot prove one
---@return string? installed executable path beside the root
local function installFacts()
  if love == nil or love.system == nil or love.filesystem == nil then
    return nil, nil
  end
  if type(love.system.getOS) ~= "function" or love.system.getOS() ~= "Windows" then
    return nil, nil
  end
  if type(love.filesystem.isFused) ~= "function" or not love.filesystem.isFused() then
    return nil, nil
  end
  local filesystem = love.filesystem
  ---@cast filesystem WindowsInstallFilesystem
  local exe = nil
  if type(filesystem.getExecutablePath) == "function" then
    local ok, path = pcall(filesystem.getExecutablePath)
    if ok and type(path) == "string" and path ~= "" then
      exe = path:gsub("/", "\\")
    end
  end
  if exe == nil then
    return nil, nil
  end
  local root = stripTrailing(parentDir(exe))
  if root == "" or root:match("^[A-Za-z]:\\?$") ~= nil then
    return nil, nil
  end
  local manifestProbe = io.open(root .. "\\" .. MANIFEST_NAME, "rb")
  if manifestProbe == nil then
    return nil, nil
  end
  manifestProbe:close()
  local helperProbe = io.open(root .. "\\" .. HELPER_EXE, "rb")
  if helperProbe == nil then
    return nil, nil
  end
  helperProbe:close()
  local exeProbe = io.open(exe, "rb")
  if exeProbe == nil then
    return nil, nil
  end
  exeProbe:close()
  return root, exe
end

--- Reports the install capability on this host. Automatic only for a fused
--- release build running from its own inventoried root beside the detached
--- helper; every other layout stays on the release page path.
---@return string "automatic"|"manual"
function WindowsInstall.mode()
  local root, exe = installFacts()
  if root == nil or exe == nil then
    return "manual"
  end
  if exe:sub(-#PRODUCT_EXE) ~= PRODUCT_EXE then
    return "manual"
  end
  return "automatic"
end

--- Reports whether one attempt still owns installer work.
---@param attemptId unknown
---@return boolean
function WindowsInstall.handlesAttempt(attemptId)
  return type(attemptId) == "string" and _attempts[attemptId] ~= nil
end

---@param path string manifest entry path
---@return boolean
local function validEntryPath(path)
  if type(path) ~= "string" or path == "" then
    return false
  end
  if path:find("\\", 1, true) ~= nil or path:find(":", 1, true) ~= nil then
    return false
  end
  if path:sub(1, 1) == "/" then
    return false
  end
  for index = 1, #path do
    local byte = path:byte(index)
    if byte < 0x20 or byte == 0x7F then
      return false
    end
  end
  for part in path:gmatch("[^/]+") do
    if part == "" or part == "." or part == ".." then
      return false
    end
    if part:sub(-1) == " " or part:sub(-1) == "." then
      return false
    end
    local stem = part:match("^([^%.]*).*$") or part
    local upper = stem:upper()
    if
      upper == "CON"
      or upper == "PRN"
      or upper == "AUX"
      or upper == "NUL"
      or upper:match("^COM[1-9]$") ~= nil
      or upper:match("^LPT[1-9]$") ~= nil
    then
      return false
    end
  end
  if path:find("//", 1, true) ~= nil then
    return false
  end
  return true
end

---@class WindowsManifestEntry
---@field path string inventory relative path with forward slashes
---@field size integer exact byte count
---@field sha string lowercase digest

---@param text string raw manifest bytes
---@param version string expected release version
---@return WindowsManifestEntry[]? parsed rows in canonical order, nil when hostile
local function parseManifest(text, version)
  if type(text) ~= "string" or text:find("\r", 1, true) ~= nil then
    return nil
  end
  if text:sub(-1) ~= "\n" then
    return nil
  end
  local lines = {}
  for line in (text:sub(1, -2) .. "\n"):gmatch("([^\n]*)\n") do
    lines[#lines + 1] = line
  end
  if #lines < 2 or lines[1] ~= MANIFEST_HEADER then
    return nil
  end
  if lines[2] ~= "version\t" .. version then
    return nil
  end
  local entries = {}
  local total = 0
  local previous = nil
  for index = 3, #lines do
    local a, b, c, d = lines[index]:match("^([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)$")
    if a ~= "file" or b == nil or c == nil or d == nil then
      return nil
    end
    if not b:match("^%d+$") or tostring(tonumber(b)) ~= b then
      return nil
    end
    local size = tonumber(b)
    if size > MAX_TOTAL_BYTES then
      return nil
    end
    if #c ~= 64 or c:match("^[0-9a-f]+$") == nil then
      return nil
    end
    if not validEntryPath(d) then
      return nil
    end
    local fold = d:lower()
    if previous ~= nil and fold <= previous then
      return nil
    end
    previous = fold
    entries[#entries + 1] = { path = d, size = size, sha = c }
    total = total + size
  end
  if #entries > MAX_FILES or total > MAX_TOTAL_BYTES then
    return nil
  end
  local hasProduct = false
  local hasHelper = false
  for _, entry in ipairs(entries) do
    local fold = entry.path:lower()
    if fold == PRODUCT_EXE:lower() then
      hasProduct = true
    end
    if fold == HELPER_EXE:lower() then
      hasHelper = true
    end
    if fold:sub(-4) == ".exe" and fold ~= PRODUCT_EXE:lower() and fold ~= HELPER_EXE:lower() then
      return nil
    end
  end
  if not hasProduct or not hasHelper then
    return nil
  end
  return entries
end

---@param text string raw marker bytes
---@return table<string, string>? strict key map, nil when hostile
local function parseMarker(text)
  if type(text) ~= "string" or text == "" or #text > MAX_MARKER_BYTES then
    return nil
  end
  if text:find("\r", 1, true) ~= nil or text:sub(-1) ~= "\n" then
    return nil
  end
  local lines = {}
  for line in text:gmatch("([^\n]*)\n") do
    lines[#lines + 1] = line
  end
  if #lines < 2 or lines[1] ~= MARKER_HEADER then
    return nil
  end
  local marker = {}
  for index = 2, #lines do
    local key, value = lines[index]:match("^([^\t]*)\t([^\t]*)$")
    if key == nil or key == "" or value == nil then
      return nil
    end
    if marker[key] ~= nil then
      return nil
    end
    marker[key] = value
  end
  return marker
end

---@param relative string save-root relative path with forward slashes
local function ensureDir(relative)
  local parts = {}
  for part in relative:gmatch("[^/]+") do
    parts[#parts + 1] = part
  end
  local prefix = ""
  for index = 1, #parts - 1 do
    prefix = prefix .. parts[index] .. "/"
    love.filesystem.createDirectory(prefix:gsub("/$", ""))
  end
end

---@param relative string save-root relative directory with forward slashes
local function removeTree(relative)
  if relative:sub(1, 8) ~= "updates/" then
    return
  end
  local items = love.filesystem.getDirectoryItems(relative)
  for _, name in ipairs(items) do
    local path = relative .. "/" .. name
    local info = love.filesystem.getInfo(path)
    if info ~= nil and info.type == "directory" then
      removeTree(path)
    else
      love.filesystem.remove(path)
    end
  end
  love.filesystem.remove(relative)
end

---@param record WindowsInstallAttempt
local function closeHelper(record)
  local handle = record.helperHandle
  record.helperHandle = nil
  if handle ~= nil and spawnKernel ~= nil then
    pcall(spawnKernel.CloseHandle, handle)
  end
end

---@param record WindowsInstallAttempt
local function unmountArchive(record)
  if not record.mounted then
    return
  end
  record.mounted = false
  pcall(love.filesystem.unmount, record.packagePath.relative)
end

---@param record WindowsInstallAttempt
local function closeHasher(record)
  local hasher = record.hasher
  if hasher ~= nil then
    pcall(hasher.dispose, hasher)
  end
end

---@param record WindowsInstallAttempt
---@param attemptId string opaque attempt identity
local function cleanupAttempt(record, attemptId)
  unmountArchive(record)
  closeHelper(record)
  closeHasher(record)
  pcall(removeTree, record.stageDir)
  pcall(love.filesystem.remove, record.helperPath)
  _attempts[attemptId] = nil
end

---@param record WindowsInstallAttempt
---@param attemptId string opaque attempt identity
---@param message string human-readable failure detail
---@return InstallOperation terminal failure status
local function failAttempt(record, attemptId, message)
  record.phase = "failed"
  record.message = message
  unmountArchive(record)
  closeHelper(record)
  closeHasher(record)
  pcall(removeTree, record.stageDir)
  pcall(love.filesystem.remove, record.helperPath)
  _attempts[attemptId] = nil
  return { state = "error", message = message, cancellable = true }
end

---@param root string native installed root
---@param currentVersion string installed release version
---@return string? lowercase digest of the installed helper, nil when unproven
local function installedHelperDigest(root, currentVersion)
  local manifestHandle = io.open(root .. "\\" .. MANIFEST_NAME, "rb")
  if manifestHandle == nil then
    return nil
  end
  local text = manifestHandle:read("*a")
  manifestHandle:close()
  if type(text) ~= "string" or text == "" or #text > MAX_MANIFEST_BYTES then
    return nil
  end
  local manifest = parseManifest(text, currentVersion)
  if manifest == nil then
    return nil
  end
  for _, entry in ipairs(manifest) do
    if entry.path:lower() == HELPER_EXE:lower() then
      return entry.sha:lower()
    end
  end
  return nil
end

---@param value string? digest candidate
---@return boolean
local function isDigestLower(value)
  return type(value) == "string" and #value == 64 and value:match("^[0-9a-f]+$") ~= nil
end
---@param code integer Unicode code point to append
---@param out integer[] collected UTF-16 words
local function pushWide(code, out)
  if code < 0x10000 then
    out[#out + 1] = code
  else
    code = code - 0x10000
    out[#out + 1] = 0xD800 + math.floor(code / 1024)
    out[#out + 1] = 0xDC00 + (code % 1024)
  end
end

---@param text string UTF-8 bytes
---@return integer[] UTF-16 words without a terminator
local function toWideWords(text)
  local out = {}
  local index = 1
  while index <= #text do
    local byte = text:byte(index)
    if byte < 0x80 then
      pushWide(byte, out)
      index = index + 1
    elseif byte >= 0xC2 and byte < 0xE0 and index + 1 <= #text then
      local second = text:byte(index + 1)
      if second < 0x80 or second > 0xBF then
        error("the helper command is not valid UTF-8", 0)
      end
      pushWide((byte - 0xC0) * 64 + (second - 0x80), out)
      index = index + 2
    elseif byte >= 0xE0 and byte < 0xF0 and index + 2 <= #text then
      local second = text:byte(index + 1)
      local third = text:byte(index + 2)
      if second < 0x80 or second > 0xBF or third < 0x80 or third > 0xBF then
        error("the helper command is not valid UTF-8", 0)
      end
      local code = (byte - 0xE0) * 4096 + (second - 0x80) * 64 + (third - 0x80)
      if code >= 0xD800 and code <= 0xDFFF then
        error("the helper command is not valid UTF-8", 0)
      end
      pushWide(code, out)
      index = index + 3
    elseif byte >= 0xF0 and byte < 0xF5 and index + 3 <= #text then
      local second = text:byte(index + 1)
      local third = text:byte(index + 2)
      local fourth = text:byte(index + 3)
      if second < 0x80 or second > 0xBF or third < 0x80 or third > 0xBF or fourth < 0x80 or fourth > 0xBF then
        error("the helper command is not valid UTF-8", 0)
      end
      pushWide((byte - 0xF0) * 262144 + (second - 0x80) * 4096 + (third - 0x80) * 64 + (fourth - 0x80), out)
      index = index + 4
    else
      error("the helper command is not valid UTF-8", 0)
    end
  end
  return out
end

---@param argument string one command line argument
---@return string safely quoted wide argument text
local function quoteArg(argument)
  assert(type(argument) == "string" and argument ~= "", "helper arguments are never empty")
  if argument:find('[ \t"\n]', 1) == nil then
    return argument
  end
  local out = { '"' }
  local slashes = 0
  for index = 1, #argument do
    local char = argument:sub(index, index)
    if char == "\\" then
      slashes = slashes + 1
    elseif char == '"' then
      for _ = 1, slashes * 2 + 1 do
        out[#out + 1] = "\\"
      end
      out[#out + 1] = '"'
      slashes = 0
    else
      for _ = 1, slashes do
        out[#out + 1] = "\\"
      end
      out[#out + 1] = char
      slashes = 0
    end
  end
  for _ = 1, slashes * 2 do
    out[#out + 1] = "\\"
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

---@param high number unsigned high 32 bits
---@param low number unsigned low 32 bits
---@return string decimal rendering of the 64-bit value
local function u64ToDecimal(high, low)
  local words = { math.floor(high / 65536) % 65536, high % 65536, math.floor(low / 65536) % 65536, low % 65536 }
  local digits = {}
  local function live()
    for _, word in ipairs(words) do
      if word ~= 0 then
        return true
      end
    end
    return false
  end
  while live() do
    local remainder = 0
    for index = 1, 4 do
      local current = remainder * 65536 + words[index]
      words[index] = math.floor(current / 10)
      remainder = current % 10
    end
    digits[#digits + 1] = tostring(remainder)
  end
  if #digits == 0 then
    return "0"
  end
  local out = {}
  for index = #digits, 1, -1 do
    out[#out + 1] = digits[index]
  end
  return table.concat(out)
end

---@return boolean loaded
local function loadSpawn()
  if spawnDeclared then
    return spawnFfi ~= nil and spawnKernel ~= nil
  end
  spawnDeclared = true
  local ok, ffi = pcall(require, "ffi")
  if not ok or type(ffi) ~= "table" then
    return false
  end
  local declared = pcall(
    ffi.cdef,
    [[
typedef int WINBOOL;
typedef unsigned long WINDWORD;
typedef void* WINHANDLE;
typedef const wchar_t* WINLPCWSTR;
typedef wchar_t* WINLPWSTR;
typedef struct { WINDWORD dwLowDateTime; WINDWORD dwHighDateTime; } WINFILETIME;
typedef struct {
  WINDWORD cb; WINLPWSTR lpReserved; WINLPWSTR lpDesktop; WINLPWSTR lpTitle;
  WINDWORD dwX; WINDWORD dwY; WINDWORD dwXSize; WINDWORD dwYSize;
  WINDWORD dwXCountChars; WINDWORD dwYCountChars; WINDWORD dwFillAttribute;
  WINDWORD dwFlags; unsigned short wShowWindow; unsigned short cbReserved2;
  unsigned char* lpReserved2; WINHANDLE hStdInput; WINHANDLE hStdOutput; WINHANDLE hStdError;
} WINSTARTUPINFOW;
typedef struct { WINHANDLE hProcess; WINHANDLE hThread; WINDWORD dwProcessId; WINDWORD dwThreadId; } WINPROCESSINFORMATION;
WINBOOL CloseHandle(WINHANDLE hObject);
WINDWORD GetCurrentProcessId(void);
WINHANDLE GetCurrentProcess(void);
WINBOOL GetProcessTimes(WINHANDLE hProcess, WINFILETIME* lpCreationTime, WINFILETIME* lpExitTime, WINFILETIME* lpKernelTime, WINFILETIME* lpUserTime);
WINDWORD WaitForSingleObject(WINHANDLE hHandle, WINDWORD dwMilliseconds);
WINBOOL CreateProcessW(WINLPCWSTR lpApplicationName, WINLPWSTR lpCommandLine, void* lpProcessAttributes, void* lpThreadAttributes, WINBOOL bInheritHandles, WINDWORD dwCreationFlags, void* lpEnvironment, WINLPCWSTR lpCurrentDirectory, WINSTARTUPINFOW* lpStartupInfo, WINPROCESSINFORMATION* lpProcessInformation);
]]
  )
  if not declared then
    return false
  end
  local kernel = ffi.load("kernel32")
  spawnFfi = ffi
  spawnKernel = kernel
  return true
end

---@param text string UTF-8 bytes
---@return unknown NUL-terminated UTF-16 buffer owned by the caller frame
local function wideBuffer(text)
  local ffi = spawnFfi
  assert(ffi ~= nil, "the spawn bridge is loaded before any helper launch")
  local words = toWideWords(text)
  local buffer = ffi.new("uint16_t[?]", #words + 1)
  for index, word in ipairs(words) do
    buffer[index - 1] = word
  end
  buffer[#words] = 0
  return buffer
end

---@param record WindowsInstallAttempt
---@param attemptId string
---@param root string native installed root
---@param save string native save directory
---@return boolean spawned
local function spawnHelper(record, attemptId, root, save)
  if not loadSpawn() then
    return false
  end
  local ffi = spawnFfi
  local kernel = spawnKernel
  if ffi == nil or kernel == nil then
    return false
  end
  local current = kernel.GetCurrentProcess()
  local created = ffi.new("WINFILETIME[1]")
  local exited = ffi.new("WINFILETIME[1]")
  local kernelTime = ffi.new("WINFILETIME[1]")
  local userTime = ffi.new("WINFILETIME[1]")
  if kernel.GetProcessTimes(current, created, exited, kernelTime, userTime) == 0 then
    return false
  end
  local createdHigh = tonumber(created[0].dwHighDateTime)
  local createdLow = tonumber(created[0].dwLowDateTime)
  if createdHigh == nil or createdLow == nil then
    return false
  end
  local stamp = u64ToDecimal(createdHigh, createdLow)
  local helperNative = toWideNative(save .. "/" .. record.helperPath)
  local stageNative = toWideNative(save .. "/" .. record.stageDir)
  local parts = {
    quoteArg(helperNative),
    "--attempt",
    attemptId,
    "--root",
    quoteArg(toWideNative(root)),
    "--stage",
    quoteArg(stageNative),
    "--attempt-dir",
    quoteArg(toWideNative(save .. "/updates/" .. attemptId)),
    "--parent-pid",
    tostring(kernel.GetCurrentProcessId()),
    "--parent-created",
    stamp,
    "--current-version",
    record.currentVersion,
    "--target-version",
    record.candidate.version,
    "--stage-manifest-sha256",
    record.stageManifestSha,
  }
  local command = table.concat(parts, " ")
  local application = wideBuffer(helperNative)
  local line = wideBuffer(command)
  local workDir = wideBuffer(toWideNative(save .. "/updates/" .. attemptId))
  local startup = ffi.new("WINSTARTUPINFOW[1]")
  startup[0].cb = ffi.sizeof("WINSTARTUPINFOW")
  local info = ffi.new("WINPROCESSINFORMATION[1]")
  local createdProcess = kernel.CreateProcessW(
    ffi.cast("WINLPCWSTR", application),
    ffi.cast("WINLPWSTR", line),
    nil,
    nil,
    0,
    0x00000008 + 0x08000000,
    nil,
    ffi.cast("WINLPCWSTR", workDir),
    startup,
    info
  )
  if createdProcess == 0 then
    return false
  end
  kernel.CloseHandle(info[0].hThread)
  record.helperHandle = info[0].hProcess
  return true
end

--- Starts one owned staging operation for an explicit attempt. Heavy tree
--- work advances on later polls; this call only validates the handoff and
--- reserves the attempt identity.
---@param candidate ReleaseCandidate frozen release candidate
---@param packagePath UpdaterPackagePath verified package stage path
---@param attemptId string opaque attempt identity
---@return InstallOperation
function WindowsInstall.start(candidate, packagePath, attemptId)
  local failure = validateHandoff(candidate, packagePath, attemptId)
  if failure ~= nil then
    return { state = "error", message = failure, cancellable = false }
  end
  ---@cast attemptId string
  if WindowsInstall.mode() ~= "automatic" then
    return {
      state = "manual",
      message = "Reinstall from the release page; your data stays in place: " .. candidate.releaseUrl,
      cancellable = true,
    }
  end
  if _attempts[attemptId] ~= nil then
    return { state = "error", message = "the update attempt is already active", cancellable = false }
  end
  local root = installFacts()
  if root == nil then
    return {
      state = "manual",
      message = "Reinstall from the release page; your data stays in place: " .. candidate.releaseUrl,
      cancellable = true,
    }
  end
  local BuildInfo = require("app.src.BuildInfo")
  local currentVersion = type(BuildInfo) == "table" and BuildInfo.version or nil
  if type(currentVersion) ~= "string" or currentVersion == "" or currentVersion == "dev" then
    return {
      state = "manual",
      message = "Reinstall from the release page; your data stays in place: " .. candidate.releaseUrl,
      cancellable = true,
    }
  end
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
    currentVersion = currentVersion,
    packagePath = { relative = packagePath.relative, absolute = packagePath.absolute },
    phase = "staging",
    mountpoint = MOUNT_PREFIX .. attemptId,
    mounted = false,
    manifest = nil,
    entryIndex = 1,
    entryOffset = 0,
    stageManifestSha = nil,
    stageDir = "updates/" .. attemptId .. "/" .. STAGE_SUFFIX,
    helperPath = "updates/" .. attemptId .. "/portemon-update.exe",
    helperHandle = nil,
    deadline = 0,
    transferred = false,
    approved = false,
    hasher = hasher,
    hashToken = nil,
    hashExpect = nil,
    hashEntry = nil,
    stagePhase = "entries",
    manifestWritten = false,
    manifestText = nil,
    installedHelperSha = nil,
    helperCopyStarted = false,
    helperVerified = false,
    message = nil,
  }
  return { state = "working", cancellable = true }
end

---@param record WindowsInstallAttempt owning staging attempt
---@param entry WindowsManifestEntry inventory row being staged
---@param save string native save directory for the host hash path
---@param budget integer remaining fixed-chunk operations this poll
---@return boolean finished true once the entry is staged and verified
---@return integer used fixed-chunk operations consumed
---@return string? failure detail, nil unless the entry is rejected
local function stageEntry(record, entry, save, budget)
  local source = record.mountpoint .. "/Portemon Nitro/" .. entry.path
  local target = record.stageDir .. "/" .. entry.path
  ensureDir(target)
  local offset = record.entryOffset
  local reader = love.filesystem.newFile(source)
  if reader == nil or not reader:open("r") then
    return false, 0, "the staged file failed verification: " .. entry.path
  end
  if offset > 0 and not reader:seek(offset) then
    reader:close()
    return false, 0, "the staged file failed verification: " .. entry.path
  end
  local writer = love.filesystem.newFile(target)
  if writer == nil or not writer:open(offset > 0 and "a" or "w") then
    reader:close()
    return false, 0, "the update storage is unavailable"
  end
  local total = offset
  local used = 0
  local eof = false
  while used < budget do
    local chunk = reader:read(CHUNK_BYTES)
    if chunk == nil or #chunk == 0 then
      eof = true
      break
    end
    total = total + #chunk
    if total > entry.size or total > MAX_TOTAL_BYTES then
      reader:close()
      writer:close()
      return false, used, "the staged file failed verification: " .. entry.path
    end
    if not writer:write(chunk) then
      reader:close()
      writer:close()
      return false, used, "the update storage is unavailable"
    end
    used = used + 1
    if #chunk < CHUNK_BYTES then
      eof = true
      break
    end
  end
  reader:close()
  if not writer:flush() then
    writer:close()
    return false, used, "the update storage is unavailable"
  end
  writer:close()
  if total ~= entry.size then
    if not eof then
      record.entryOffset = total
      return false, used, nil
    end
    return false, used, "the staged file failed verification: " .. entry.path
  end
  -- Entry bytes complete: digest the staged file through the owned async
  -- hash worker. The poll path stays non-blocking; the digest rejoins
  -- through the pending-hash poll and only a match advances the stage.
  local hasher = assert(record.hasher, "staging owns its digest worker")
  local token = hasher:start(save .. "/" .. target)
  if token == nil then
    return false, used, "the staged file failed verification: " .. entry.path
  end
  record.hashToken = token
  record.hashExpect = entry.sha
  record.hashEntry = entry
  record.entryOffset = 0
  return false, used, nil
end

---@param record WindowsInstallAttempt owning staging attempt
---@param attemptId string
---@param manifest WindowsManifestEntry[] parsed inventory rows in canonical order
---@param save string native save directory for the host hash path
---@return InstallOperation? terminal status, nil while entries stage
local function advanceEntries(record, attemptId, manifest, save)
  local copied = 0
  while record.entryIndex <= #manifest do
    local entry = manifest[record.entryIndex]
    local finished, used, failure = stageEntry(record, entry, save, COPY_BUDGET_PER_POLL - copied)
    copied = copied + used
    if failure ~= nil then
      return failAttempt(record, attemptId, failure)
    end
    if not finished then
      record.message = "Preparing the replacement package."
      return nil
    end
    record.entryIndex = record.entryIndex + 1
    if copied >= COPY_BUDGET_PER_POLL and record.entryIndex <= #manifest then
      record.message = "Preparing the replacement package."
      return nil
    end
  end
  record.message = "Preparing the replacement package."
  return nil
end

--- Polls the live digest job without blocking and applies its terminal
--- digest to the staging step that started it. Entry digests must match
--- the target inventory; the installed helper must match the installed
--- inventory and the staged copy must match the installed bytes. The
--- manifest digest is captured for the helper launch. Any failure keeps
--- the install root untouched.
---@param record WindowsInstallAttempt owning staging attempt
---@param attemptId string
---@return InstallOperation? terminal status, nil while the digest runs
local function advancePendingHash(record, attemptId)
  local token = assert(record.hashToken, "pending digests always carry their job")
  local hasher = assert(record.hasher, "staging owns its digest worker")
  local status = hasher:poll(token)
  if status.state == "working" then
    record.message = "Preparing the replacement package."
    return nil
  end
  record.hashToken = nil
  local expect = record.hashExpect
  record.hashExpect = nil
  local entry = record.hashEntry
  record.hashEntry = nil
  local digest = type(status.digest) == "string" and status.digest:lower() or nil
  if status.state ~= "done" or digest == nil then
    if record.stagePhase == "helper" or record.stagePhase == "helperCopy" then
      return failAttempt(record, attemptId, "the installed helper does not match its inventory")
    end
    if entry ~= nil then
      return failAttempt(record, attemptId, "the staged file failed verification: " .. entry.path)
    end
    return failAttempt(record, attemptId, "the staged inventory failed verification")
  end
  if expect ~= nil then
    local want = expect:lower()
    if digest ~= want then
      if record.stagePhase == "helper" or record.stagePhase == "helperCopy" then
        return failAttempt(record, attemptId, "the installed helper does not match its inventory")
      end
      return failAttempt(
        record,
        attemptId,
        "the staged file failed verification: " .. (entry ~= nil and entry.path or "unknown")
      )
    end
  end
  if record.stagePhase == "entries" then
    record.entryIndex = record.entryIndex + 1
    if record.manifest ~= nil and record.entryIndex > #record.manifest then
      record.stagePhase = "manifest"
    end
    return nil
  end
  if record.stagePhase == "manifest" then
    record.stageManifestSha = digest
    record.stagePhase = "helper"
    return nil
  end
  if record.stagePhase == "helper" then
    record.helperVerified = true
    record.stagePhase = "helperCopy"
    return nil
  end
  if record.stagePhase == "helperCopy" then
    -- The staged copy must byte-match the installed helper: launch only
    -- after the copied bytes rejoin through the digest worker.
    local root, _ = installFacts()
    local save = saveDir()
    if root == nil or save == nil then
      return failAttempt(record, attemptId, "the installed application moved during staging")
    end
    if not spawnHelper(record, attemptId, root, save) then
      return failAttempt(record, attemptId, "the replacement helper could not start")
    end
    record.phase = "waiting"
    record.deadline = os.time() + READY_TIMEOUT_SECONDS
    record.message = "Waiting for the replacement helper."
    return nil
  end
  record.message = "Preparing the replacement package."
  return nil
end

---@param record WindowsInstallAttempt
---@param attemptId string
---@return InstallOperation? terminal status, nil while staging continues
local function advanceStaging(record, attemptId)
  local root, exe = installFacts()
  if root == nil or exe == nil or exe:sub(-#PRODUCT_EXE) ~= PRODUCT_EXE then
    return failAttempt(record, attemptId, "the installed application moved during staging")
  end
  local save = saveDir()
  if save == nil then
    return failAttempt(record, attemptId, "the update storage is unavailable")
  end
  -- The target inventory is loaded once and retained: remounting or
  -- reparsing every poll would race the unmount after the manifest copy
  -- and conflate the installed and target responsibilities.
  local manifest = record.manifest
  local manifestText = record.manifestText
  if manifest == nil or manifestText == nil then
    if not record.mounted then
      love.filesystem.createDirectory("updates/" .. attemptId)
      pcall(love.filesystem.unmount, record.packagePath.relative)
      local mounted = love.filesystem.mount(record.packagePath.relative, record.mountpoint, false)
      if not mounted then
        return failAttempt(record, attemptId, "the verified package could not be staged")
      end
      record.mounted = true
    end
    local manifestPath = record.mountpoint .. "/Portemon Nitro/" .. MANIFEST_NAME
    local info = love.filesystem.getInfo(manifestPath)
    if info == nil or info.type ~= "file" or info.size > MAX_MANIFEST_BYTES then
      return failAttempt(record, attemptId, "the staged inventory is unreadable")
    end
    local realDir = nil
    local realOk, realResult = pcall(love.filesystem.getRealDirectory, manifestPath)
    if realOk and type(realResult) == "string" then
      realDir = realResult:gsub("\\", "/")
    end
    local expectedZip = save:gsub("\\", "/") .. "/" .. record.packagePath.relative
    if
      realDir ~= expectedZip
      and (realDir == nil or realDir:sub(-#record.packagePath.relative) ~= record.packagePath.relative)
    then
      return failAttempt(record, attemptId, "the staged inventory did not come from the verified package")
    end
    local text = love.filesystem.read(manifestPath)
    if type(text) ~= "string" then
      return failAttempt(record, attemptId, "the staged inventory is unreadable")
    end
    local parsed = parseManifest(text, record.candidate.version)
    if parsed == nil then
      return failAttempt(record, attemptId, "the staged inventory failed verification")
    end
    record.manifest = parsed
    record.manifestText = text
    manifest = parsed
    manifestText = text
  end
  love.filesystem.createDirectory(record.stageDir)
  if record.hashToken ~= nil then
    return advancePendingHash(record, attemptId)
  end
  if record.stagePhase == "entries" then
    local terminal = advanceEntries(record, attemptId, manifest, save)
    if terminal ~= nil then
      return terminal
    end
    return nil
  end
  if record.stagePhase == "manifest" then
    if not record.manifestWritten then
      local stagedManifest = record.stageDir .. "/" .. MANIFEST_NAME
      if not love.filesystem.write(stagedManifest, manifestText) then
        return failAttempt(record, attemptId, "the update storage is unavailable")
      end
      unmountArchive(record)
      record.manifestWritten = true
    end
    -- Capture the staged inventory digest through the owned async hash
    -- worker; the helper launch carries it after the poll rejoins.
    local token = record.hasher:start(save .. "/" .. record.stageDir .. "/" .. MANIFEST_NAME)
    if token == nil then
      return failAttempt(record, attemptId, "the staged inventory failed verification")
    end
    record.hashToken = token
    record.hashExpect = nil
    record.hashEntry = nil
    record.message = "Preparing the replacement package."
    return nil
  end
  if record.stagePhase == "helper" then
    -- The installed helper is verified against the installed inventory
    -- for the running version, never against the target manifest. Old
    -- and new helpers are independent release artifacts.
    if record.installedHelperSha == nil then
      local digest = installedHelperDigest(root, record.currentVersion)
      if digest == nil or not isDigestLower(digest) then
        return failAttempt(record, attemptId, "the installed helper does not match its inventory")
      end
      record.installedHelperSha = digest
    end
    local token = record.hasher:start(root .. "\\" .. HELPER_EXE)
    if token == nil then
      return failAttempt(record, attemptId, "the installed helper does not match its inventory")
    end
    record.hashToken = token
    record.hashExpect = record.installedHelperSha
    record.hashEntry = nil
    record.message = "Preparing the replacement package."
    return nil
  end
  if record.stagePhase == "helperCopy" then
    if not record.helperCopyStarted then
      love.filesystem.createDirectory("updates/" .. attemptId)
      local helperSource = io.open(root .. "\\" .. HELPER_EXE, "rb")
      if helperSource == nil then
        return failAttempt(record, attemptId, "the installed helper is unreadable")
      end
      local helperTarget = io.open(save .. "/" .. record.helperPath, "wb")
      if helperTarget == nil then
        helperSource:close()
        return failAttempt(record, attemptId, "the update storage is unavailable")
      end
      local copyOk = true
      while true do
        local chunk = helperSource:read(CHUNK_BYTES)
        if chunk == nil or chunk == "" then
          break
        end
        if not helperTarget:write(chunk) then
          copyOk = false
          break
        end
      end
      helperSource:close()
      if not copyOk then
        helperTarget:close()
        return failAttempt(record, attemptId, "the update storage is unavailable")
      end
      if not helperTarget:flush() then
        helperTarget:close()
        return failAttempt(record, attemptId, "the update storage is unavailable")
      end
      helperTarget:close()
      -- Verify the copied helper bytes before launch through the owned
      -- async hash worker; the launch rejoins after the digest poll.
      local expect = assert(record.installedHelperSha, "the installed helper digest is captured first")
      local token = record.hasher:start(save .. "/" .. record.helperPath)
      if token == nil then
        return failAttempt(record, attemptId, "the installed helper does not match its inventory")
      end
      record.hashToken = token
      record.hashExpect = expect
      record.hashEntry = nil
      record.helperCopyStarted = true
      record.message = "Preparing the replacement package."
      return nil
    end
    -- Copy hash in flight: the digest poll launches the helper.
    record.message = "Preparing the replacement package."
    return nil
  end
  record.message = "Preparing the replacement package."
  return nil
end

---@param record WindowsInstallAttempt
---@param attemptId string
---@return InstallOperation
local function advanceWaiting(record, attemptId)
  local readyInfo = love.filesystem.getInfo("updates/" .. attemptId .. "/" .. READY_NAME)
  if readyInfo ~= nil and readyInfo.type == "file" and readyInfo.size <= MAX_MARKER_BYTES then
    local text = love.filesystem.read("updates/" .. attemptId .. "/" .. READY_NAME)
    local marker = type(text) == "string" and parseMarker(text) or nil
    if marker ~= nil and marker.kind == "ready" and marker.attempt == attemptId then
      record.phase = "handedoff"
      record.transferred = true
      closeHelper(record)
      return { state = "exit", cancellable = false }
    end
  end
  if record.helperHandle ~= nil and spawnKernel ~= nil then
    local kernel = spawnKernel
    local status = kernel.WaitForSingleObject(record.helperHandle, 0)
    if status == 0 then
      local detail = "the replacement helper stopped before the handoff"
      local resultText = love.filesystem.read("updates/" .. attemptId .. "/" .. RESULT_NAME)
      local result = type(resultText) == "string" and parseMarker(resultText) or nil
      if result ~= nil and type(result.detail) == "string" and result.detail ~= "" then
        detail = result.detail
      end
      return failAttempt(record, attemptId, detail)
    end
  end
  if os.time() > record.deadline then
    return failAttempt(record, attemptId, "the replacement helper did not answer in time")
  end
  return { state = "working", cancellable = true, message = record.message }
end

---@param record WindowsInstallAttempt
---@param attemptId string
---@return InstallOperation
local function advanceHandedoff(record, attemptId)
  local resultText = love.filesystem.read("updates/" .. attemptId .. "/" .. RESULT_NAME)
  local result = type(resultText) == "string" and parseMarker(resultText) or nil
  if result ~= nil and result.kind == "result" and result.attempt == attemptId then
    local phase = result.phase
    if phase == "aborted" or phase == "restored" or phase == "recovery_required" then
      local detail = "the replacement did not finish"
      if type(result.detail) == "string" and result.detail ~= "" then
        detail = result.detail
      end
      record.phase = "failed"
      record.message = detail
      _attempts[attemptId] = nil
      return { state = "error", message = detail, cancellable = true }
    end
  end
  return { state = "exit", cancellable = false }
end

--- Polls the latest status for one attempt. Staging advances in bounded
--- steps; only the helper's ready marker moves the attempt to the exit
--- handoff, and only a terminal helper result moves it past exit.
---@param attemptId string
---@return InstallOperation
function WindowsInstall.poll(attemptId)
  local record = _attempts[attemptId]
  if record == nil then
    return { state = "error", message = "no installer session owns this attempt", cancellable = false }
  end
  if record.phase == "waiting" then
    return advanceWaiting(record, attemptId)
  end
  if record.phase == "handedoff" then
    return advanceHandedoff(record, attemptId)
  end
  local terminal = advanceStaging(record, attemptId)
  if terminal ~= nil then
    return terminal
  end
  return { state = "working", cancellable = true, message = record.message }
end

--- Retires one attempt before the exit handoff. Handed-off stages belong
--- to the detached helper and can no longer be abandoned.
---@param attemptId string
---@return boolean true only when nothing native survives the cancel
function WindowsInstall.cancel(attemptId)
  local record = _attempts[attemptId]
  if record == nil then
    return false
  end
  if record.transferred or record.phase == "handedoff" then
    return false
  end
  cleanupAttempt(record, attemptId)
  return true
end

--- Retires noncommitted adapter state. Stages already handed to the
--- detached helper persist independently of this record.
function WindowsInstall.dispose()
  local owned = {}
  for attemptId, record in pairs(_attempts) do
    if not record.transferred then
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

---@param relative string save-root relative path with forward slashes
---@param bytes string marker bytes
---@return boolean published
local function publishMarker(relative, bytes)
  local dir = saveDir()
  if dir == nil then
    return false
  end
  if not love.filesystem.write(relative .. ".tmp", bytes) then
    return false
  end
  love.filesystem.remove(relative)
  local nativeTmp = (dir .. "/" .. relative .. ".tmp"):gsub("/", "\\")
  local nativeFinal = (dir .. "/" .. relative):gsub("/", "\\")
  local ok = os.rename(nativeTmp, nativeFinal)
  if not ok then
    love.filesystem.remove(relative .. ".tmp")
    return false
  end
  return true
end

--- Writes the clean-exit approval for the waiting helper. Only the exact
--- handed-off attempt is approved, and only once; anything else stays
--- silent so the helper aborts without touching the install.
---@param attemptId string
---@return boolean approved
function WindowsInstall.confirmExit(attemptId)
  local record = _attempts[attemptId]
  if record == nil or not record.transferred or record.approved then
    return false
  end
  local bytes = MARKER_HEADER .. "\nkind\texit-approved\nattempt\t" .. attemptId .. "\n"
  if not publishMarker("updates/" .. attemptId .. "/" .. APPROVED_NAME, bytes) then
    return false
  end
  record.approved = true
  return true
end

---@class WindowsInstallRecovery
---@field attemptId string handed-off attempt identity
---@field version string relaunched release version
---@field root string replaced installation root
---@field previous string? retained prior backup path

--- Reconciles a completed replacement after a new process boots from the
--- replaced root. A matching success marker only reports the retained
--- backup; the previous installation is never deleted here.
---@return WindowsInstallRecovery? completed transaction detail nil when nothing matches
function WindowsInstall.reconcile()
  local root = installFacts()
  if root == nil then
    return nil
  end
  local BuildInfo = require("app.src.BuildInfo")
  local currentVersion = type(BuildInfo) == "table" and BuildInfo.version or nil
  if type(currentVersion) ~= "string" or currentVersion == "" or currentVersion == "dev" then
    return nil
  end
  local dirsOk, dirs = pcall(love.filesystem.getDirectoryItems, "updates")
  if not dirsOk or type(dirs) ~= "table" then
    return nil
  end
  for _, attemptId in ipairs(dirs) do
    if isAttemptId(attemptId) and _attempts[attemptId] == nil then
      local text = love.filesystem.read("updates/" .. attemptId .. "/" .. RESULT_NAME)
      local marker = type(text) == "string" and parseMarker(text) or nil
      if
        marker ~= nil
        and marker.kind == "result"
        and marker.attempt == attemptId
        and marker.phase == "relaunched"
        and marker.expected == currentVersion
        and type(marker.root) == "string"
        and marker.root:gsub("/", "\\"):lower() == toWideNative(root):lower()
      then
        return {
          attemptId = attemptId,
          version = marker.expected,
          root = marker.root,
          previous = marker.previous,
        }
      end
    end
  end
  return nil
end

--- Reclaims the completed helper staging after a proven replacement.
--- Only the updater-owned stage directory, the staged helper copy, and
--- the downloaded package bytes are removed; the terminal result marker,
--- the recovery journal, and the retained previous installation stay for
--- forensics and rollback. Removal is best effort and retryable: a locked
--- helper copy or a late result marker simply leaves the attempt for the
--- next boot reconciliation to reclaim.
---@param attemptId string proven completed attempt identity
---@return boolean reclaimed true once the owned stage bytes are gone
function WindowsInstall.cleanupAfterSuccess(attemptId)
  if not isAttemptId(attemptId) then
    return false
  end
  if _attempts[attemptId] ~= nil then
    return false
  end
  pcall(removeTree, "updates/" .. attemptId .. "/" .. STAGE_SUFFIX)
  pcall(love.filesystem.remove, "updates/" .. attemptId .. "/portemon-update.exe")
  pcall(love.filesystem.remove, "updates/" .. attemptId .. "/package.part")
  local itemsOk, items = pcall(love.filesystem.getDirectoryItems, "updates/" .. attemptId)
  local zipGone = true
  if itemsOk and type(items) == "table" then
    for _, name in ipairs(items) do
      if type(name) == "string" and name:lower():match("^portemon%-nitro%-.+%-windows%-x86_64%.zip$") then
        pcall(love.filesystem.remove, "updates/" .. attemptId .. "/" .. name)
        if love.filesystem.getInfo("updates/" .. attemptId .. "/" .. name) ~= nil then
          zipGone = false
        end
      end
    end
  end
  local stageGone = love.filesystem.getInfo("updates/" .. attemptId .. "/" .. STAGE_SUFFIX) == nil
  local helperGone = love.filesystem.getInfo("updates/" .. attemptId .. "/portemon-update.exe") == nil
  local partGone = love.filesystem.getInfo("updates/" .. attemptId .. "/package.part") == nil
  return stageGone and helperGone and partGone and zipGone
end

return WindowsInstall
