-- Low-level mechanics shared by the two version-scoped filesystem types
-- (SaveFs, CacheFs): version-root validation, path confinement, the love
-- backend wrapper, parent-directory creation, backend failure translation,
-- and the Lua load plumbing. Not a capability surface: each scoped type
-- keeps its own root, mutation set, and error namespace, and only the truly
-- identical parts live here. Pure domain module: no love dependency (love
-- is captured lazily by loveBackend, so requiring this module is safe under
-- bare LuaJIT).

local Errors = require("libs.errors.src.Errors")

---@alias ScopedFs.Info { type: string, size: number, modtime: number }

---@class ScopedFs.Backend
---@field write fun(self: ScopedFs.Backend, path: string, data: string|love.Data): boolean, string?
---@field read fun(self: ScopedFs.Backend, path: string): string?, number|string?
---@field getInfo fun(self: ScopedFs.Backend, path: string): ScopedFs.Info?
---@field createDirectory fun(self: ScopedFs.Backend, path: string): boolean, string?
---@field remove fun(self: ScopedFs.Backend, path: string): boolean, string?
---@field replace fun(self: ScopedFs.Backend, sourcePath: string, destinationPath: string): boolean?, string?
---@field getDirectoryItems fun(self: ScopedFs.Backend, path: string): string[], string?
---@field compress (fun(self: ScopedFs.Backend, format: string, bytes: string): string)?
---@field decompress (fun(self: ScopedFs.Backend, format: string, bytes: string): string)?
---@field hashSha1 (fun(self: ScopedFs.Backend, bytes: string): string)?
---@field _filesystem table<string, unknown>

---@alias ScopedFs.ErrorCodes table<string, string>

local ScopedFs = {}

-- A version id is a structural path component: it must be able to name
-- exactly one namespace below a scoped root. Catalog membership (which ids
-- exist) is validated by the ROM catalog, not here.
function ScopedFs.validateVersionId(versionId)
  assert(type(versionId) == "string", "version id must be a string")
  assert(
    versionId:match("^[%w%-_]+$") ~= nil,
    "version id must be a single safe path component: " .. tostring(versionId)
  )
end

-- love.filesystem-backed backend, constructed lazily so requiring this
-- module never touches love. Mutating backend operations report failure by
-- returning falsy (optionally with an error string); the scoped wrappers
-- translate that into structured errors. read preserves the backend's
-- (data, size) / (nil, errorMessage) two-value shape so a read failure
-- stays distinguishable from a missing file at the load boundary.
---@param backend ScopedFs.Backend
---@param path string
---@param data string|love.Data
---@return boolean, string?
local function loveWrite(backend, path, data)
  return backend._filesystem.write(path, data)
end

---@param backend ScopedFs.Backend
---@param path string
---@return string?, number|string?
local function loveRead(backend, path)
  return backend._filesystem.read(path)
end

---@param backend ScopedFs.Backend
---@param path string
---@return ScopedFs.Info?
local function loveGetInfo(backend, path)
  return backend._filesystem.getInfo(path)
end

---@param backend ScopedFs.Backend
---@param path string
---@return boolean, string?
local function loveCreateDirectory(backend, path)
  return backend._filesystem.createDirectory(path)
end

---@param backend ScopedFs.Backend
---@param path string
---@return boolean, string?
local function loveRemove(backend, path)
  return backend._filesystem.remove(path)
end

-- The Windows C runtime's rename refuses an existing destination and reads
-- paths in the ANSI code page, so Windows replaces through the Win32 calls.
local replaceFile = os.rename
if jit.os == "Windows" then
  local ffi = require("ffi")
  ffi.cdef([[
int MultiByteToWideChar(unsigned int codePage, unsigned long flags, const char *text, int size, wchar_t *wide, int wideSize);
void *CreateFileW(const wchar_t *path, unsigned long access, unsigned long share, void *security, unsigned long disposition, unsigned long flags, void *template);
int FlushFileBuffers(void *handle);
int CloseHandle(void *handle);
int MoveFileExW(const wchar_t *source, const wchar_t *destination, unsigned long flags);
unsigned long GetLastError(void);
]])
  local CP_UTF8, MB_ERR_INVALID_CHARS = 65001, 0x8
  local GENERIC_WRITE, FILE_SHARE_ALL, OPEN_EXISTING = 0x40000000, 0x7, 3
  local FILE_FLAG_BACKUP_SEMANTICS = 0x02000000 -- also opens directories
  local INVALID_HANDLE = ffi.cast("void *", -1)
  local MOVEFILE_REPLACE_EXISTING, MOVEFILE_WRITE_THROUGH = 0x1, 0x8

  ---@param operation string
  ---@return nil, string
  local function failure(operation)
    return nil, ("%s failed (Windows error %d)"):format(operation, tonumber(ffi.C.GetLastError()))
  end

  ---@param path string UTF-8 path
  ---@return ffi.cdata*?, string?
  local function widePath(path)
    -- The size includes the terminator, so the result is terminated too.
    local size = ffi.C.MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, #path + 1, nil, 0)
    if size == 0 then
      return failure("path conversion")
    end
    local wide = ffi.new("wchar_t[?]", size)
    ffi.C.MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, #path + 1, wide, size)
    return wide
  end

  ---@param sourcePath string
  ---@param destinationPath string
  ---@return boolean?, string?
  local function replaceThroughWin32(sourcePath, destinationPath)
    local source, sourceError = widePath(sourcePath)
    local destination, destinationError = widePath(destinationPath)
    if source == nil or destination == nil then
      return nil, sourceError or destinationError
    end
    -- The new bytes must reach the disk before the name points at them, or a
    -- power cut could leave the destination renamed but unwritten.
    local handle =
      ffi.C.CreateFileW(source, GENERIC_WRITE, FILE_SHARE_ALL, nil, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nil)
    if handle == INVALID_HANDLE then
      return failure("open")
    end
    if ffi.C.FlushFileBuffers(handle) == 0 then
      local _, flushError = failure("flush")
      ffi.C.CloseHandle(handle)
      return nil, flushError
    end
    ffi.C.CloseHandle(handle)
    if ffi.C.MoveFileExW(source, destination, MOVEFILE_REPLACE_EXISTING + MOVEFILE_WRITE_THROUGH) == 0 then
      return failure("replace")
    end
    return true
  end
  replaceFile = replaceThroughWin32
end

---@param backend ScopedFs.Backend
---@param sourcePath string
---@param destinationPath string
---@return boolean?, string?
local function loveReplace(backend, sourcePath, destinationPath)
  local root = backend._filesystem.getSaveDirectory()
  return replaceFile(root .. "/" .. sourcePath, root .. "/" .. destinationPath)
end

---@param backend ScopedFs.Backend
---@param path string
---@return string[], string?
local function loveGetDirectoryItems(backend, path)
  return backend._filesystem.getDirectoryItems(path)
end

-- Host compression through LÖVE 11.5's data module. The signatures mirror
-- the existing backend methods (self first, colon-called); test fakes may
-- accept both call shapes, but production always calls with the backend.
---@param format string
---@param bytes string
---@return string
local function loveCompress(_, format, bytes)
  assert(type(format) == "string" and type(bytes) == "string", "host compress takes a format and bytes")
  local compressed = love.data.compress("string", format, bytes)
  assert(type(compressed) == "string", "host compression must return a string")
  return compressed
end

---@param format string
---@param bytes string
---@return string
local function loveDecompress(_, format, bytes)
  assert(type(format) == "string" and type(bytes) == "string", "host decompress takes a format and bytes")
  local decompressed = love.data.decompress("string", format, bytes)
  assert(type(decompressed) == "string", "host decompression must return a string")
  return decompressed
end

---@param bytes string
---@return string
local function loveHashSha1(_, bytes)
  assert(type(bytes) == "string", "host hashing takes bytes")
  local digest = love.data.hash("sha1", bytes)
  assert(type(digest) == "string" and #digest == 20, "host sha1 must be a 20-byte binary digest")
  return digest
end

---@return ScopedFs.Backend
function ScopedFs.loveBackend()
  local fs = love.filesystem
  return {
    _filesystem = fs,
    write = loveWrite,
    read = loveRead,
    getInfo = loveGetInfo,
    createDirectory = loveCreateDirectory,
    remove = loveRemove,
    replace = loveReplace,
    getDirectoryItems = loveGetDirectoryItems,
    compress = loveCompress,
    decompress = loveDecompress,
    hashSha1 = loveHashSha1,
  }
end

-- Raise a structured error when a backend mutation reported failure (falsy
-- result, optionally with an error string). The one place the wrapper layer
-- converts backend-reported failures into structured scoped-filesystem
-- errors.
---@param ok boolean?
---@param err string?
---@param code string
---@param message string
---@param context Errors.Context
---@return true
function ScopedFs.ensureBackend(ok, err, code, message, context)
  if not ok then
    Errors.raise(code, err or message, context)
  end
  return true
end

-- Normalize and confine a relative path, returning the full scoped path.
-- Raises a structured error on any escape attempt. "" means the scoped
-- root. `codes` is the caller's per-type error-code table.
---@param root string
---@param relativePath string
---@param codes ScopedFs.ErrorCodes
---@return string
function ScopedFs.resolve(root, relativePath, codes)
  assert(type(relativePath) == "string", "path must be a string")
  local path = relativePath:gsub("\\", "/")
  if path:find("\0", 1, true) then
    Errors.raise(codes.PATH_INVALID, "path contains NUL", { path = relativePath })
  end
  if path == "" then
    return root
  end
  if path:sub(1, 1) == "/" or path:match("^%a:") then
    Errors.raise(codes.PATH_INVALID, "path must be relative", { path = relativePath })
  end
  for component in (path .. "/"):gmatch("(.-)/") do
    if component == "" or component == "." or component == ".." then
      Errors.raise(
        codes.PATH_INVALID,
        "illegal path component: '" .. component .. "'",
        { path = relativePath, component = component }
      )
    end
  end
  return root .. "/" .. path
end

-- Write a file below the scoped root, materializing the parent chain first
-- (the love backend's createDirectory is mkdir -p, so one call creates every
-- intermediate directory). A backend-reported failure raises MKDIR_FAILED or
-- WRITE_FAILED.
---@param backend ScopedFs.Backend
---@param fullPath string
---@param data string|love.Data
---@param codes ScopedFs.ErrorCodes
---@return true
function ScopedFs.write(backend, fullPath, data, codes)
  local parent = fullPath:match("^(.*)/[^/]+$")
  if parent then
    local ok, err = backend:createDirectory(parent)
    ScopedFs.ensureBackend(ok, err, codes.MKDIR_FAILED, "could not create directory", { path = parent })
  end
  local ok, err = backend:write(fullPath, data)
  return ScopedFs.ensureBackend(ok, err, codes.WRITE_FAILED, "write failed", { path = fullPath })
end

-- Removing an absent path is a no-op; removing an existing path that the
-- backend cannot remove raises REMOVE_FAILED.
---@param backend ScopedFs.Backend
---@param fullPath string
---@param codes ScopedFs.ErrorCodes
---@return true
function ScopedFs.remove(backend, fullPath, codes)
  if not backend:getInfo(fullPath) then
    return true
  end
  local ok, err = backend:remove(fullPath)
  return ScopedFs.ensureBackend(ok, err, codes.REMOVE_FAILED, "could not remove", { path = fullPath })
end

-- Renames an already-written path using the host primitive inside LÖVE's save
-- directory; publication callers own destination and parent constraints.
---@param backend ScopedFs.Backend
---@param sourcePath string
---@param destinationPath string
---@param codes ScopedFs.ErrorCodes
---@return true
function ScopedFs.replace(backend, sourcePath, destinationPath, codes)
  assert(backend.replace, "backend does not support atomic replacement")
  local ok, err = backend:replace(sourcePath, destinationPath)
  return ScopedFs.ensureBackend(ok, err, codes.REPLACE_FAILED, "replace failed", {
    sourcePath = sourcePath,
    destinationPath = destinationPath,
  })
end

-- Read and evaluate a persisted Lua data file in the given environment.
-- Returns (result, nil) or (nil, structured error). A file the backend
-- reports absent is FILE_MISSING; a file that exists but cannot be read is
-- READ_FAILED with the backend's error message preserved -- the two must
-- stay distinguishable at the load boundary. Chunk failures raise
-- LUA_PARSE_FAILED / LUA_EVAL_FAILED. Must never be pointed at raw ROM file
-- contents.
---@param backend ScopedFs.Backend
---@param fullPath string
---@param relativePath string
---@param codes ScopedFs.ErrorCodes
---@param env table<string, function>?
---@param decode (fun(physical: string): string)?
---@return table<string, unknown>?, Errors.Error?
function ScopedFs.loadChunk(backend, fullPath, relativePath, codes, env, decode)
  if not backend:getInfo(fullPath) then
    return nil, Errors.new(codes.FILE_MISSING, "no such file", { path = relativePath })
  end
  local data, readErr = backend:read(fullPath)
  if data == nil then
    local message = type(readErr) == "string" and readErr or "read failed"
    return nil, Errors.new(codes.READ_FAILED, message, { path = relativePath })
  end
  if decode ~= nil then
    data = decode(data)
  end
  local chunk, loadErr = loadstring(data, "@" .. relativePath)
  if not chunk then
    return nil, Errors.new(codes.LUA_PARSE_FAILED, assert(loadErr), { path = relativePath })
  end
  setfenv(chunk, env or {})
  local ok, result = pcall(chunk)
  if not ok then
    return nil, Errors.new(codes.LUA_EVAL_FAILED, tostring(result), { path = relativePath })
  end
  return result
end

return ScopedFs
