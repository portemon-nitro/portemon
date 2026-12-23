-- Moves the save directory below the folder RecompLauncher names in
-- RECOMPLAUNCHER_DATA. LÖVE derives its save directory from the per-platform
-- user data variable and reads it once, before love.conf runs, so the variable
-- is replaced in this process and LÖVE starts over to read it again: in place on
-- Windows and Linux, as a fresh program on macOS. The save directory is
-- <data>/portemon on every platform. Without RECOMPLAUNCHER_DATA nothing is
-- touched.

local DataRoot = {}

local SOURCE = "RECOMPLAUNCHER_DATA"
-- What LÖVE 11.5 resolves the save directory from. On macOS it appends
-- Library/Application Support itself, which linkApplicationSupport leads back to
-- the data folder.
local TARGETS = { Windows = "APPDATA", Linux = "XDG_DATA_HOME", OSX = "HOME" }

---@class DataRootWindowsC
---@field _wgetenv fun(name: ffi.cdata*): ffi.cdata*
---@field _wputenv_s fun(name: ffi.cdata*, value: ffi.cdata*): integer
---@field wcscmp fun(left: ffi.cdata*, right: ffi.cdata*): integer

---@class DataRootPosixC
---@field setenv fun(name: string, value: string, overwrite: integer): integer
---@field mkdir fun(path: string, mode: integer): integer
---@field symlink fun(target: string, path: string): integer
---@field readlink fun(path: string, buffer: ffi.cdata*, size: integer): integer
---@field execv fun(path: ffi.cdata*, argv: ffi.cdata*): integer
---@field _NSGetExecutablePath fun(buffer: ffi.cdata*?, size: ffi.cdata*): integer
---@field _NSGetArgv fun(): ffi.cdata*

-- The narrow environment is in the ANSI code page, which cannot name every
-- folder, so the value is copied as wide characters. ffi.C reaches the C
-- runtime love.dll reads its own environment from.
---@param target string
---@return boolean changed
local function moveWindows(target)
  local ffi = require("ffi")
  ffi.cdef([[
    wchar_t *_wgetenv(const wchar_t *name);
    int _wputenv_s(const wchar_t *name, const wchar_t *value);
    int wcscmp(const wchar_t *left, const wchar_t *right);
  ]])
  local C = ffi.C --[[@as DataRootWindowsC]]
  local function wide(name)
    local buffer = ffi.new("wchar_t[?]", #name + 1)
    for i = 1, #name do
      buffer[i - 1] = name:byte(i)
    end
    return buffer
  end
  local value, current = C._wgetenv(wide(SOURCE)), C._wgetenv(wide(target))
  assert(value ~= nil, SOURCE .. " is not readable")
  if current ~= nil and C.wcscmp(value, current) == 0 then
    return false
  end
  -- _wputenv_s may move the environment block, so it gets its own copy.
  local length = 0
  while value[length] ~= 0 do
    length = length + 1
  end
  local copy = ffi.new("wchar_t[?]", length + 1)
  ffi.copy(copy, value, (length + 1) * ffi.sizeof("wchar_t"))
  assert(C._wputenv_s(wide(target), copy) == 0, "could not set " .. target)
  return true
end

---@param target string
---@param value string
---@return boolean changed
local function movePosix(target, value)
  if os.getenv(target) == value then
    return false
  end
  local ffi = require("ffi")
  ffi.cdef("int setenv(const char *name, const char *value, int overwrite);")
  local C = ffi.C --[[@as DataRootPosixC]]
  assert(C.setenv(target, value, 1) == 0, "could not set " .. target)
  return true
end

-- Makes <data>/Library/Application Support a link to <data> itself, so macOS
-- keeps its files where the other platforms do. The link is relative: it stays
-- right when the folder moves.
---@param data string
function DataRoot.linkApplicationSupport(data)
  local ffi = require("ffi")
  ffi.cdef([[
    int mkdir(const char *path, uint32_t mode);
    int symlink(const char *target, const char *path);
    long readlink(const char *path, char *buffer, size_t size);
  ]])
  local C = ffi.C --[[@as DataRootPosixC]]
  local link = data .. "/Library/Application Support"
  local buffer = ffi.new("char[?]", 3)
  local function linked()
    return tonumber(C.readlink(link, buffer, 3)) == 2 and ffi.string(buffer, 2) == ".."
  end
  if linked() then
    return
  end
  C.mkdir(data, 493) -- 0755
  C.mkdir(data .. "/Library", 493)
  if C.symlink("..", link) == 0 then
    return
  end
  local exists = ffi.errno() == 17 -- EEXIST
  -- Another start of the game may have made it in the meantime.
  if linked() then
    return
  end
  if exists then
    error(
      ("%s has to be a link to %s, but something else is there. Move it away and start again."):format(link, data),
      0
    )
  end
  error(("could not create the link %s"):format(link), 0)
end

-- Runs this program again with the arguments it was started with. LÖVE keeps the
-- home folder in a static variable, so a restart in place would go on using the
-- old one. Only returns by raising.
local function startAgainMac()
  local ffi = require("ffi")
  ffi.cdef([[
    int _NSGetExecutablePath(char *buffer, uint32_t *size);
    char ***_NSGetArgv(void);
    int execv(const char *path, char *const argv[]);
  ]])
  local C = ffi.C --[[@as DataRootPosixC]]
  local size = ffi.new("uint32_t[1]")
  C._NSGetExecutablePath(nil, size) -- answers the size it needs
  local path = ffi.new("char[?]", size[0])
  assert(C._NSGetExecutablePath(path, size) == 0, "the program's own path is not readable")
  C.execv(path, C._NSGetArgv()[0])
  error("could not start again in the data folder", 0)
end

-- Answers true when LÖVE has to restart before anything uses the save
-- directory; the restarted process sees the moved variable and answers false.
-- On macOS it starts the program again itself instead of answering true.
---@return boolean restart
function DataRoot.redirect()
  local value = os.getenv(SOURCE)
  if value == nil or value == "" then
    return false
  end
  local target = assert(TARGETS[jit.os], "no user data variable is known for " .. jit.os)
  if jit.os == "Windows" then
    return moveWindows(target)
  end
  if jit.os == "OSX" then
    DataRoot.linkApplicationSupport(value)
    if movePosix(target, value) then
      startAgainMac()
    end
    return false
  end
  return movePosix(target, value)
end

return DataRoot
