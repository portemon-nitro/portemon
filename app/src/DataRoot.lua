-- Moves the save directory below the folder RecompLauncher names in
-- RECOMPLAUNCHER_DATA. LÖVE derives its save directory from the per-platform
-- user data variable and reads it once, before love.conf runs, so the variable
-- is replaced in this process and LÖVE restarts in place to read it again.
-- Without RECOMPLAUNCHER_DATA, or on a platform other than Windows and Linux,
-- nothing is touched.

local DataRoot = {}

local SOURCE = "RECOMPLAUNCHER_DATA"
-- What LÖVE 11.5 resolves the save directory from. macOS has no entry: there it
-- comes from the home folder, which LÖVE keeps in a static variable, so a restart
-- in place would not move it.
local TARGETS = { Windows = "APPDATA", Linux = "XDG_DATA_HOME" }

---@class DataRootWindowsC
---@field _wgetenv fun(name: ffi.cdata*): ffi.cdata*
---@field _wputenv_s fun(name: ffi.cdata*, value: ffi.cdata*): integer
---@field wcscmp fun(left: ffi.cdata*, right: ffi.cdata*): integer

---@class DataRootPosixC
---@field setenv fun(name: string, value: string, overwrite: integer): integer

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

-- Answers true when LÖVE has to restart before anything uses the save
-- directory; the restarted process sees the moved variable and answers false.
---@return boolean restart
function DataRoot.redirect()
  local target = TARGETS[jit.os]
  local value = os.getenv(SOURCE)
  if target == nil or value == nil or value == "" then
    return false
  end
  if jit.os == "Windows" then
    return moveWindows(target)
  end
  return movePosix(target, value)
end

return DataRoot
