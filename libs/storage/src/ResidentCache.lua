-- Read-only facade over the native resident store for one selected
-- generation. Every lookup delegates to the injected native store
-- handle; this module keeps no entry map, packs nothing, and writes
-- nothing. Mod overlays and physical files stay with CacheFs above this
-- view. Bodies materialize only through the native body owner: STORE
-- returns the borrowed body and DEFLATE returns its owned logical
-- output, so retained references never duplicate accounting.

local Errors = require("libs.errors.src.Errors")
local StorageErrors = require("libs.storage.src.errors")

local READ_CODES = { READ_FAILED = StorageErrors.CACHE_READ_FAILED }

---@class ResidentCache.BlobRef
---@field sourceId string
---@field contentId string
---@field path string
---@field size integer logical byte count
---@field method integer 0 (STORE) or 8 (raw DEFLATE)
---@field body love.Data immutable ZIP member body
---@field unsignedCrc32 integer CRC32 of the logical bytes
---@field compressedSha256 string lowercase SHA-256 of the exact body

---@alias ResidentCache.BatchEntry ResidentCache.BlobRef

---@class ResidentCache
---@field versionId string
---@field sourceId fun(self: ResidentCache): string
---@field resolveAsset fun(self: ResidentCache, path: string): ResidentCache.BlobRef|nil
---@field readData fun(self: ResidentCache, path: string): love.Data|nil
---@field paths fun(self: ResidentCache, prefix: string): string[]
---@field getDirectoryItems fun(self: ResidentCache, directoryPath: string): string[]
---@field exists fun(self: ResidentCache, path: string, expectedType?: string): boolean
---@field getInfo fun(self: ResidentCache, path: string): { path: string, type: string, size: integer }|nil
---@field close fun(self: ResidentCache)
local ResidentCache = {}
ResidentCache.__index = ResidentCache

---@class ResidentCache.NativeStore
---@field versionId fun(self: ResidentCache.NativeStore): string
---@field sourceId fun(self: ResidentCache.NativeStore): string
---@field paths fun(self: ResidentCache.NativeStore, prefix: string): string[]
---@field resolveAsset fun(self: ResidentCache.NativeStore, path: string): ResidentCache.BlobRef|nil
---@field getDirectoryItems fun(self: ResidentCache.NativeStore, path: string): string[]
---@field exists fun(self: ResidentCache.NativeStore, path: string, expectedType: string): boolean
---@field getInfo fun(self: ResidentCache.NativeStore, path: string): { type: string, size: integer }|nil
---@field close fun(self: ResidentCache.NativeStore)

-- Read-only view over one injected native store handle. Only the handle and
-- the scalar version identity are retained; every lookup delegates per call,
-- so later native commits and epoch revocation are visible immediately and
-- no Lua path or fact map ever mirrors the native index.
---@class ResidentCache.NativeView
---@field versionId string
---@field private _nativeStore ResidentCache.NativeStore
---@field private _closed boolean
local NativeView = {}
NativeView.__index = NativeView

---@return string
function NativeView:sourceId()
  return self._nativeStore:sourceId()
end

---@param path string
---@return ResidentCache.BlobRef|nil
function NativeView:resolveAsset(path)
  if self._closed or type(path) ~= "string" then
    return nil
  end
  return self._nativeStore:resolveAsset(path)
end

---@param path string
---@return love.Data|nil
function NativeView:readData(path)
  local reference = self:resolveAsset(path)
  if reference == nil then
    return nil
  end
  return ResidentCache.readBlob(reference)
end

---@param prefix string
---@return string[] sortedPaths
function NativeView:paths(prefix)
  if self._closed then
    return {}
  end
  assert(type(prefix) == "string", "resident path prefix must be a string")
  return self._nativeStore:paths(prefix)
end

---@param directoryPath string
---@return string[] sortedNames
function NativeView:getDirectoryItems(directoryPath)
  if self._closed or type(directoryPath) ~= "string" then
    return {}
  end
  return self._nativeStore:getDirectoryItems(directoryPath)
end

---@param path string
---@param expectedType string?
---@return boolean
function NativeView:exists(path, expectedType)
  if self._closed or type(path) ~= "string" then
    return false
  end
  if expectedType == nil then
    return self._nativeStore:exists(path, "file") or self._nativeStore:exists(path, "directory")
  end
  return self._nativeStore:exists(path, expectedType)
end

---@param path string
---@return { path: string, type: string, size: integer }|nil
function NativeView:getInfo(path)
  if self._closed or type(path) ~= "string" then
    return nil
  end
  local info = self._nativeStore:getInfo(path)
  if info == nil then
    return nil
  end
  return { path = path, type = info.type, size = info.size }
end

---@return nil
function NativeView:close()
  if self._closed then
    return nil
  end
  self._closed = true
  self._nativeStore:close()
  return nil
end

---@param nativeStore ResidentCache.NativeStore
---@return ResidentCache
function ResidentCache.fromNative(nativeStore)
  assert(type(nativeStore) == "userdata", "native producer store userdata is required")
  ---@cast nativeStore ResidentCache.NativeStore
  return setmetatable({
    versionId = nativeStore:versionId(),
    _nativeStore = nativeStore,
    _closed = false,
  }, NativeView) --[[@as ResidentCache]]
end

-- Materialize exactly one logical member through its native body
-- owner. Plain Data bodies without native materialization metadata
-- (fixture-layered stores, package members) decode through the codec;
-- a member with no Data body at all is refused.
---@param reference ResidentCache.BlobRef
---@return love.Data
function ResidentCache.readBlob(reference)
  assert(type(reference) == "table", "resident entry must be a table")
  local body = reference.body
  local nativeBody = body --[[@as PortemonRuntimeData]]
  if type(body) == "userdata" and type(nativeBody.materialize) == "function" then
    local ok, logical = pcall(function()
      return nativeBody:materialize()
    end)
    if not ok or type(logical) ~= "userdata" then
      Errors.raise(READ_CODES.READ_FAILED, "resident member could not be materialized", {
        path = reference.path,
        sourceId = reference.sourceId,
        contentId = reference.contentId,
        cause = tostring(logical),
      })
    end
    ---@cast logical love.Data
    return logical
  end
  -- Plain Data bodies (fixture-layered stores and package members) carry
  -- no native materialization metadata; decode them through the codec
  -- exactly as their serving store does. Native store bodies always take
  -- the materialize path above and never reach this branch.
  if type(body) == "userdata" then
    if reference.method == 8 then
      local ok, logical = pcall(love.data.decompress, "data", "deflate", body)
      if not ok or type(logical) ~= "userdata" then
        Errors.raise(READ_CODES.READ_FAILED, "resident member could not be materialized", {
          path = reference.path,
          sourceId = reference.sourceId,
          contentId = reference.contentId,
          cause = tostring(logical),
        })
      end
      ---@cast logical love.Data
      return logical
    end
    ---@cast body love.Data
    return body
  end
  Errors.raise(READ_CODES.READ_FAILED, "resident member carries no native body to materialize", {
    path = reference.path,
    sourceId = reference.sourceId,
    contentId = reference.contentId,
  })
  return body
end

return ResidentCache
