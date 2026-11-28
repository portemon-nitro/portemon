-- Immutable ZIP-compatible member bodies for one selected generation. Each
-- committed path owns one native STORE/raw-DEFLATE body plus logical metadata;
-- lookups never inflate it, and an explicit read materializes one logical
-- member. Batches are indexed privately before one non-yielding commit, and
-- all owners borrow the same immutable body. No physical file, eviction
-- policy, or decoded-payload cache belongs here.

local Errors = require("libs.errors.src.Errors")
local BinaryView = require("libs.codec.src.BinaryView")
local Zip32 = require("libs.codec.src.Zip32")
local ffi = require("ffi")
local StorageErrors = require("libs.storage.src.errors")

-- Logical roots a generated entry may live under. Resident bytes are the
-- generated corpus only; saves, source bindings, and other version-scoped
-- files stay physical.
local GENERATED_ROOTS = { "data/generated", "assets/generated" }

local PATH_CODES = { PATH_INVALID = StorageErrors.CACHE_PATH_INVALID }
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

---@class ResidentCache.PreparedBatch
---@field entries ResidentCache.BatchEntry[] sorted by path
---@field additions table<string, true>[]

---@class ResidentCache
---@field versionId string
---@field private _sourceId string
---@field private _entries table<string, ResidentCache.BlobRef>
---@field private _directories table<string, table<string, true>>
---@field private _closed boolean
local ResidentCache = {}
ResidentCache.__index = ResidentCache

---@param path string
---@return boolean
local function isGeneratedPath(path)
  if path:sub(-1) == "/" or path:find("\\", 1, true) ~= nil or path:find("\0", 1, true) ~= nil then
    return false
  end
  for _, root in ipairs(GENERATED_ROOTS) do
    if path:sub(1, #root + 1) == root .. "/" and #path > #root + 1 then
      return true
    end
  end
  return false
end

-- Confinement is the same rule the scoped filesystems use: normalized relative
-- components only, no alias that could address a committed entry twice.
---@param path string
---@return string
local function confinePath(path)
  assert(type(path) == "string" and path ~= "", "resident entry path is required")
  if path:find("\0", 1, true) then
    Errors.raise(PATH_CODES.PATH_INVALID, "path contains NUL", { path = path })
  end
  if path:sub(1, 1) == "/" or path:match("^%a:") then
    Errors.raise(PATH_CODES.PATH_INVALID, "path must be relative", { path = path })
  end
  for component in (path .. "/"):gmatch("(.-)/") do
    if component == "" or component == "." or component == ".." then
      Errors.raise(PATH_CODES.PATH_INVALID, "illegal path component: '" .. component .. "'", { path = path })
    end
  end
  if not isGeneratedPath(path) then
    Errors.raise(PATH_CODES.PATH_INVALID, "path is outside the generated roots", { path = path })
  end
  return path
end

---@param versionId string
---@param sourceId string opaque to storage; the generation identity of these bytes
---@return ResidentCache
function ResidentCache.new(versionId, sourceId)
  assert(type(versionId) == "string" and versionId ~= "", "resident cache requires its version id")
  assert(type(sourceId) == "string" and sourceId ~= "", "resident cache requires its source identity")
  return setmetatable({
    versionId = versionId,
    _sourceId = sourceId,
    _entries = {},
    _directories = {},
    _closed = false,
  }, ResidentCache)
end

---@return string
function ResidentCache:sourceId()
  return self._sourceId
end

---@param path string
---@return ResidentCache.BlobRef|nil
function ResidentCache:resolveAsset(path)
  if self._closed then
    return nil
  end
  return self._entries[path]
end

---@param path string
---@return love.Data|nil
function ResidentCache:readData(path)
  local reference = self:resolveAsset(path)
  if reference == nil then
    return nil
  end
  return ResidentCache.readBlob(reference)
end

-- Validate the immutable transport shape before it can enter a store. Body
-- length is physical; logical size is independent except for STORE.
---@param reference ResidentCache.BlobRef
local function validateReference(reference)
  assert(type(reference) == "table", "resident entry must be a table")
  local body = reference.body
  assert(type(body) == "userdata", "resident entry must own a member body: " .. tostring(reference.path))
  ---@cast body love.Data
  assert(type(body.getSize) == "function", "resident entry must own a member body")
  assert(
    type(reference.size) == "number" and reference.size >= 0 and reference.size % 1 == 0,
    "resident logical size is invalid"
  )
  assert(reference.method == 0 or reference.method == 8, "resident member method is unsupported")
  assert(
    type(reference.unsignedCrc32) == "number"
      and reference.unsignedCrc32 >= 0
      and reference.unsignedCrc32 <= 0xFFFFFFFF
      and reference.unsignedCrc32 % 1 == 0,
    "resident logical CRC is invalid"
  )
  assert(
    type(reference.compressedSha256) == "string"
      and #reference.compressedSha256 == 64
      and reference.compressedSha256:match("^[0-9a-f]+$") ~= nil,
    "resident body hash is invalid"
  )
  local bodySize = body:getSize()
  assert(type(bodySize) == "number" and bodySize >= 0 and bodySize % 1 == 0, "resident body size is invalid")
  if reference.method == 0 then
    assert(bodySize == reference.size, "resident STORE size contradicts its logical size")
  else
    assert(bodySize < reference.size, "resident DEFLATE body must be smaller than its logical size")
  end
end

---@return love.data
local function dataApi()
  local host = rawget(_G, "love")
  if host == nil or host.data == nil then
    pcall(require, "love.data")
    host = rawget(_G, "love")
  end
  return assert(host and host.data, "resident member operations require love.data")
end

-- Pack already validated logical output once, at the producer's completion
-- boundary. PNG keeps the existing STORE policy; other members use raw DEFLATE
-- only when it is strictly smaller. The caller retains the logical allocation.
---@param logicalData love.Data
---@param path string
---@return { size: integer, method: integer, body: love.Data, unsignedCrc32: integer, compressedSha256: string }
function ResidentCache.pack(logicalData, path)
  local data = logicalData
  assert(type(logicalData) == "userdata", "packing requires logical Data")
  ---@cast logicalData love.Data
  assert(type(logicalData.getSize) == "function", "packing requires logical Data")
  local size = data:getSize()
  assert(type(size) == "number" and size >= 0 and size % 1 == 0, "logical member size is invalid")
  local body, method = data, 0
  if size > 0 and path:sub(-4) ~= ".png" then
    local compress = dataApi().compress --[[@as fun(container: "data", format: "deflate", data: love.Data, level: integer): love.ByteData]]
    local ok, candidate = pcall(compress, "data", "deflate", data, 1)
    assert(ok, "native member compression failed: " .. tostring(candidate))
    assert(type(candidate) == "userdata", "native compression must return Data")
    ---@cast candidate love.ByteData
    assert(type(candidate.getSize) == "function", "native compression must return Data")
    if candidate:getSize() < size then
      body, method = candidate, 8
    else
      candidate:release()
    end
  end
  return {
    size = size,
    method = method,
    body = body,
    unsignedCrc32 = Zip32.crc32(BinaryView.fromData(data, path)),
    compressedSha256 = (dataApi().hash("sha256", body):gsub(".", function(char)
      return string.format("%02x", string.byte(char))
    end)),
  }
end

-- LÖVE 11.5 accepts ByteData raw DEFLATE but rejects some valid level-1
-- streams. Keep raw DEFLATE as the sole stored representation; only after that
-- native call fails, frame the same bytes as gzip for the native zlib decoder.
-- The wrapper is job-local and released before any logical bytes are returned.
---@param reference ResidentCache.BlobRef
---@param rawCause unknown
---@return love.Data
local function decompressWithGzipFallback(reference, rawCause)
  local bodySize = reference.body:getSize()
  ---@cast bodySize integer
  local allocated, wrapper = pcall(dataApi().newByteData, bodySize + 18)
  if not allocated or type(wrapper) ~= "userdata" then
    Errors.raise(READ_CODES.READ_FAILED, "resident member could not be materialized", {
      path = reference.path,
      sourceId = reference.sourceId,
      contentId = reference.contentId,
      cause = "raw DEFLATE: " .. tostring(rawCause) .. "; gzip wrapper: " .. tostring(wrapper),
    })
  end
  ---@cast wrapper love.ByteData
  local pointer = ffi.cast("uint8_t*", assert(wrapper:getFFIPointer(), "native gzip wrapper has no pointer"))
  local header = { 0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF }
  for index, byte in ipairs(header) do
    pointer[index - 1] = byte
  end
  ffi.copy(pointer + 10, reference.body:getFFIPointer(), bodySize)
  local trailer = pointer + 10 + bodySize
  local crc = reference.unsignedCrc32
  local size = reference.size % 0x100000000
  for index = 0, 3 do
    trailer[index] = math.floor(crc / (256 ^ index)) % 256
    trailer[4 + index] = math.floor(size / (256 ^ index)) % 256
  end
  local ok, logical = pcall(dataApi().decompress, "data", "gzip", wrapper)
  wrapper:release()
  if not ok or type(logical) ~= "userdata" then
    Errors.raise(READ_CODES.READ_FAILED, "resident member could not be materialized", {
      path = reference.path,
      sourceId = reference.sourceId,
      contentId = reference.contentId,
      cause = "raw DEFLATE: " .. tostring(rawCause) .. "; gzip: " .. tostring(logical),
    })
  end
  return logical --[[@as love.Data]]
end

-- Materialize exactly one logical member. STORE borrows the immutable body;
-- DEFLATE allocates native Data on the caller's worker and verifies both its
-- logical length and CRC. The result is deliberately not retained here.
---@param reference ResidentCache.BlobRef
---@return love.Data
function ResidentCache.readBlob(reference)
  validateReference(reference)
  if reference.method == 0 then
    return reference.body
  end
  local ok, logical = pcall(dataApi().decompress, "data", "deflate", reference.body)
  if not ok or type(logical) ~= "userdata" then
    logical = decompressWithGzipFallback(reference, logical)
  end
  ---@cast logical love.Data
  if logical:getSize() ~= reference.size then
    logical:release()
    Errors.raise(READ_CODES.READ_FAILED, "resident member contradicts its logical size", {
      path = reference.path,
      sourceId = reference.sourceId,
      contentId = reference.contentId,
      expected = reference.size,
    })
  end
  local crc = Zip32.crc32(BinaryView.fromData(logical, reference.path))
  if crc ~= reference.unsignedCrc32 then
    logical:release()
    Errors.raise(READ_CODES.READ_FAILED, "resident member contradicts its logical CRC", {
      path = reference.path,
      sourceId = reference.sourceId,
      contentId = reference.contentId,
    })
  end
  return logical
end

---@param prefix string
---@return string[] sortedPaths
function ResidentCache:paths(prefix)
  if self._closed then
    return {}
  end
  assert(type(prefix) == "string", "resident path prefix must be a string")
  local matched = {}
  for path in pairs(self._entries) do
    if prefix == "" or path:sub(1, #prefix) == prefix then
      matched[#matched + 1] = path
    end
  end
  table.sort(matched)
  return matched
end

-- Immediate children of a resident directory, as a diagnostic listing. Empty
-- when the directory holds nothing committed.
---@param directoryPath string
---@return string[] sortedNames
function ResidentCache:getDirectoryItems(directoryPath)
  if self._closed then
    return {}
  end
  local children = self._directories[directoryPath]
  if children == nil then
    return {}
  end
  local names = {}
  for name in pairs(children) do
    names[#names + 1] = name
  end
  table.sort(names)
  return names
end

---@param path string
---@param expectedType string?
---@return boolean
function ResidentCache:exists(path, expectedType)
  if self._closed then
    return false
  end
  if self._entries[path] ~= nil then
    return expectedType == nil or expectedType == "file"
  end
  if self._directories[path] ~= nil then
    return expectedType == nil or expectedType == "directory"
  end
  return false
end

---@param path string
---@return { path: string, type: string, size: integer }
function ResidentCache:getInfo(path)
  local reference = self:resolveAsset(path)
  if reference ~= nil then
    return { path = path, type = "file", size = reference.size }
  end
  if self._directories[path] ~= nil then
    return { path = path, type = "directory", size = 0 }
  end
  ---@type { path: string, type: string, size: integer }
  return nil
end

-- Every directory a committed path implies, deepest last: a file makes its own
-- parent chain reachable so listings and existence agree with the file map.
---@param path string
---@param additions table<string, true>
local function collectDirectories(path, additions)
  local parent = path:match("^(.*)/[^/]+$")
  while parent ~= nil and parent ~= "" do
    if additions[parent] then
      return
    end
    additions[parent] = true
    parent = parent:match("^(.*)/[^/]+$")
  end
end

-- Validate one whole batch into a private index. Nothing visible changes: a
-- violated path, size, or duplicate refuses the batch as a whole.
---@param entries ResidentCache.BatchEntry[]
---@return ResidentCache.PreparedBatch
function ResidentCache:prepare(entries)
  assert(not self._closed, "a closed resident cache accepts no new bytes")
  assert(type(entries) == "table", "resident preparation requires its entries")
  local prepared = {}
  local seen = {}
  local additions = {}
  for index, entry in ipairs(entries) do
    assert(type(entry) == "table", "resident entry must be a table")
    local path = confinePath(entry.path)
    validateReference(entry)
    assert(seen[path] == nil, "resident batch carries the same path twice: " .. path)
    seen[path] = true
    assert(entry.sourceId == self._sourceId, "resident entry source identity does not match this store: " .. path)
    assert(type(entry.contentId) == "string" and entry.contentId ~= "", "resident entry content id is required")
    prepared[index] = {
      path = path,
      body = entry.body,
      size = entry.size,
      method = entry.method,
      sourceId = entry.sourceId,
      contentId = entry.contentId,
      unsignedCrc32 = entry.unsignedCrc32,
      compressedSha256 = entry.compressedSha256,
    }
    collectDirectories(path, additions)
  end
  table.sort(prepared, function(first, second)
    return first.path < second.path
  end)
  local ordered = {}
  for directory in pairs(additions) do
    ordered[#ordered + 1] = directory
  end
  table.sort(ordered)
  return { entries = prepared, additions = ordered }
end

-- Publish an already validated batch. No user code runs and nothing yields
-- between the two maps: readers observe the previous mapping or the new one.
---@param prepared ResidentCache.PreparedBatch
---@return nil published
function ResidentCache:commit(prepared)
  assert(not self._closed, "a closed resident cache accepts no new bytes")
  assert(type(prepared) == "table" and type(prepared.entries) == "table", "resident commit requires a prepared batch")
  for _, entry in ipairs(prepared.entries) do
    assert(entry.sourceId == self._sourceId, "prepared resident entry belongs to another store")
    self._entries[entry.path] = {
      sourceId = entry.sourceId,
      contentId = entry.contentId,
      path = entry.path,
      size = entry.size,
      method = entry.method,
      body = entry.body,
      unsignedCrc32 = entry.unsignedCrc32,
      compressedSha256 = entry.compressedSha256,
    }
  end
  for _, directory in ipairs(prepared.additions) do
    if self._directories[directory] == nil then
      local children = {}
      local name = directory:match("([^/]+)$")
      assert(name ~= nil, "resident directory path has no component")
      local parent = directory:match("^(.*)/[^/]+$") or ""
      local siblings = self._directories[parent]
      if siblings == nil then
        siblings = {}
        self._directories[parent] = siblings
      end
      siblings[name] = true
      self._directories[directory] = children
    end
  end
  for _, entry in ipairs(prepared.entries) do
    local parent = entry.path:match("^(.*)/[^/]+$")
    local name = entry.path:match("([^/]+)$")
    assert(name ~= nil, "resident entry path has no component")
    local children = self._directories[parent or ""]
    if children ~= nil then
      children[name] = true
    end
  end
  return nil
end

-- Revoke new lookups. Borrowed bodies stay alive through their holders; the
-- index itself is dropped so a retired generation cannot be read again.
---@return nil
function ResidentCache:close()
  if self._closed then
    return nil
  end
  self._closed = true
  self._entries = {}
  self._directories = {}
  return nil
end

return ResidentCache
