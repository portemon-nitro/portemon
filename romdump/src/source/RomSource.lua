-- Verified-source facade over the native intake: one retained native
-- verified cartridge plus its detached descriptor. Every constructor
-- takes the invocation producer explicitly, waits for native
-- verification, and retains only the verified handle; inspection goes
-- through bounded native queries and release drops the handle exactly
-- once. No whole-ROM copy ever enters Lua.

local Errors = require("libs.errors.src.Errors")
local GameVersion = require("romdump.src.source.GameVersion")

---@class RomSource
---@field _producer PortemonRuntimeProducer borrowed invocation producer
---@field _verified userdata? native verified source handle, dropped on release
---@field _descriptor table<string, unknown> detached source descriptor
---@field _released boolean
---@field producer fun(self: RomSource): PortemonRuntimeProducer
---@field verifiedSource fun(self: RomSource): userdata
---@field descriptor fun(self: RomSource): table<string, unknown>
---@field sha1 fun(self: RomSource): string
---@field size fun(self: RomSource): integer
---@field displayName fun(self: RomSource): string
---@field origin fun(self: RomSource): table<string, unknown>
---@field inspect fun(self: RomSource, query: table<string, unknown>): table<string, unknown>?, Errors.Error?
---@field release fun(self: RomSource)
local RomSource = {}
RomSource.__index = RomSource

local function hexHash(algorithm, bytes)
  local raw = love.data.hash(algorithm, bytes)
  return (raw:gsub(".", function(char)
    return string.format("%02x", string.byte(char))
  end))
end

local function gameCatalog()
  local catalog = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    local info = GameVersion.VERSIONS[versionId]
    catalog[#catalog + 1] = {
      id = info.id,
      label = info.label,
      displayName = info.displayName,
      sha1 = info.sha1,
      gameCode = info.gameCode,
      expectedSize = info.expectedSize,
    }
  end
  return catalog
end

local function singleRecordCatalog(displayName, sha1, size, gameCode)
  return {
    {
      id = displayName,
      label = displayName,
      displayName = displayName,
      sha1 = sha1,
      gameCode = gameCode,
      expectedSize = size,
    },
  }
end

local function waitVerified(ticket)
  local deadline = love.timer.getTime() + 300
  while true do
    local status = ticket:status()
    if status.state == "verified" then
      return status
    end
    if status.state == "failed" or status.state == "cancelled" then
      local cause = status.error
      if type(cause) == "table" then
        cause = Errors.new(cause.code or "ROM_SOURCE_INVALID", cause.message or "source verification failed", {
          context = cause.context,
        })
      end
      return nil, cause or Errors.new("ROM_SOURCE_INVALID", "source verification failed", {})
    end
    if love.timer.getTime() >= deadline then
      return nil, Errors.new("ROM_SOURCE_TIMEOUT", "source verification did not settle", {})
    end
    love.timer.sleep(0.001)
  end
end

---@param producer PortemonRuntimeProducer invocation producer
---@param ticket PortemonRuntimeSourceTicket native source ticket
---@return RomSource?
---@return Errors.Error?
local function fromTicket(producer, ticket)
  local status, failure = waitVerified(ticket)
  if status == nil then
    return nil, failure
  end
  local ok, taken = pcall(function()
    return ticket:takeSource()
  end)
  if not ok or taken == nil then
    return nil, Errors.new("ROM_SOURCE_INVALID", "verified source could not be taken: " .. tostring(taken), {})
  end
  return RomSource.wrapVerified(producer, taken.source, taken.descriptor), nil
end

-- Wrap an already-taken verified native source. The facade takes sole
-- ownership of the handle reference; release drops it exactly once.
---@param producer PortemonRuntimeProducer invocation producer
---@param verified userdata native verified source handle
---@param descriptor table<string, unknown> detached source descriptor
---@return RomSource
function RomSource.wrapVerified(producer, verified, descriptor)
  assert(type(producer) == "userdata", "source facade requires the invocation producer")
  assert(type(verified) == "userdata", "source facade requires the verified native handle")
  assert(type(descriptor) == "table", "source facade requires its descriptor")
  return setmetatable({
    _producer = producer,
    _verified = verified,
    _descriptor = descriptor,
    _released = false,
  }, RomSource)
end

---@param producer PortemonRuntimeProducer invocation producer
---@param input table<string, unknown> source intake request
---@param catalog table<string, unknown> version catalog records
---@param expectedVersionId string|nil required version when the intake must match one
---@return RomSource?
---@return Errors.Error?
local function beginAndTake(producer, input, catalog, expectedVersionId)
  local ok, ticket = pcall(function()
    return producer:beginSource(input, catalog, expectedVersionId)
  end)
  if not ok then
    return nil, Errors.new("ROM_SOURCE_INVALID", tostring(ticket), {})
  end
  return fromTicket(producer, ticket)
end

---@param path string absolute external path
---@param producer PortemonRuntimeProducer invocation producer
---@return RomSource?
---@return Errors.Error?
function RomSource.fromPath(path, producer)
  assert(type(path) == "string" and path ~= "", "source path is required")
  local base = path:match("([^/\\]+)$") or path
  local format = base:lower():match("%.zip$") and "zip" or "nds"
  return beginAndTake(producer, {
    kind = "located",
    locator = { kind = "external_path", path = path },
    displayName = base,
    format = format,
  }, gameCatalog())
end

---@param data string raw cartridge or archive bytes (synthetic/test seam)
---@param displayName string
---@param producer PortemonRuntimeProducer invocation producer
---@param catalog table<string, unknown>|nil explicit native catalog records
---@param zipEntry string|nil exact archive member for zip bytes
---@return RomSource?
---@return Errors.Error?
function RomSource.fromString(data, displayName, producer, catalog, zipEntry)
  assert(type(data) == "string", "source bytes are required")
  local name = displayName or "source.nds"
  local format = name:lower():match("%.zip$") and "zip" or "nds"
  if catalog == nil then
    local sha1 = hexHash("sha1", data)
    local gameCode = data:sub(13, 16)
    catalog = singleRecordCatalog(name, sha1, #data, gameCode)
    -- A synthetic container may not carry a retail game code at the
    -- header offset; native admission identifies by the exact SHA-1 in
    -- the supplied record, and the recorded game code is provenance.
    if #gameCode ~= 4 then
      catalog[1].gameCode = "    "
    end
  end
  return beginAndTake(producer, {
    kind = "bytes",
    data = data,
    displayName = name,
    format = format,
    zipEntry = zipEntry,
  }, catalog)
end

-- Duck-typed resident byte carrier: the native ByteData userdata API
-- surface this facade consumes (the Pcm16 precedent for love.Data data).
---@class RomSourceByteData
---@field getFFIPointer fun(self: RomSourceByteData): ffi.cdata*
---@field getSize fun(self: RomSourceByteData): integer

---@param byteData RomSourceByteData resident immutable bytes
---@param displayName string
---@param producer PortemonRuntimeProducer invocation producer
---@return RomSource?
---@return Errors.Error?
function RomSource.fromByteData(byteData, displayName, producer)
  assert(type(byteData) == "userdata", "source byte data is required")
  local name = displayName or "source.nds"
  local format = name:lower():match("%.zip$") and "zip" or "nds"
  local sha1 = hexHash("sha1", byteData)
  local ffi = require("ffi")
  local carrier = byteData --[[@as RomSourceByteData]]
  local pointer = ffi.cast("const char*", carrier:getFFIPointer())
  local gameCode = ffi.string(pointer + 12, 4)
  return beginAndTake(producer, {
    kind = "bytes",
    data = byteData,
    displayName = name,
    format = format,
  }, singleRecordCatalog(name, sha1, carrier:getSize(), gameCode))
end

---@param relativePath string save-confined managed archive path
---@param exactMember string required archive member
---@param producer PortemonRuntimeProducer invocation producer
---@return RomSource?
---@return Errors.Error?
function RomSource.fromManagedZip(relativePath, exactMember, producer)
  assert(type(relativePath) == "string" and relativePath ~= "", "managed source path is required")
  local base = relativePath:match("([^/\\]+)$") or relativePath
  return beginAndTake(producer, {
    kind = "located",
    locator = { kind = "managed_archive", relativePath = relativePath },
    displayName = base,
    format = "zip",
    zipEntry = exactMember,
  }, gameCatalog())
end

---@param zipBytes string|love.Data resident archive bytes
---@param displayName string
---@param producer PortemonRuntimeProducer invocation producer
---@param versions table<string, unknown>|nil version catalog owner
---@return RomSource?
---@return Errors.Error?
function RomSource.fromZipData(zipBytes, displayName, producer, versions)
  local name = displayName or "source.zip"
  local catalog
  if versions ~= nil and type(versions.VERSIONS) == "table" then
    catalog = {}
    for _, versionId in ipairs(versions.ORDER or {}) do
      local info = versions.VERSIONS[versionId]
      catalog[#catalog + 1] = {
        id = info.id,
        label = info.label,
        displayName = info.displayName,
        sha1 = info.sha1,
        gameCode = info.gameCode,
        expectedSize = info.expectedSize,
      }
    end
    if #catalog == 0 then
      catalog = gameCatalog()
    end
  else
    catalog = gameCatalog()
  end
  return beginAndTake(producer, {
    kind = "bytes",
    data = zipBytes,
    displayName = name,
    format = "zip",
  }, catalog)
end

-- The dropped-file seam: a love.FileData handle natively, or the plain
-- table stand-in tests drive through open/read/close.
---@class RomSourceDroppedFile
---@field getFilename fun(self: RomSourceDroppedFile): string?
---@field open fun(self: RomSourceDroppedFile, mode: string): boolean?
---@field read fun(self: RomSourceDroppedFile): string?
---@field close fun(self: RomSourceDroppedFile): boolean?

---@param droppedFile love.FileData|RomSourceDroppedFile dropped file handle
---@param producer PortemonRuntimeProducer invocation producer
---@return RomSource?
---@return Errors.Error?
function RomSource.fromDroppedFile(droppedFile, producer)
  assert(droppedFile ~= nil, "dropped source is required")
  if type(droppedFile) == "userdata" then
    local file = droppedFile --[[@as love.FileData]]
    local name = file:getFilename() or "dropped.nds"
    local format = name:lower():match("%.zip$") and "zip" or "nds"
    return beginAndTake(producer, {
      kind = "located",
      locator = { kind = "dropped_file", file = file },
      displayName = name,
      format = format,
    }, gameCatalog())
  end
  local file = droppedFile --[[@as RomSourceDroppedFile]]
  local opened = file:open("r")
  if not opened then
    return nil, Errors.new("ROM_OPEN_FAILED", "dropped file could not be opened", {})
  end
  local data = file:read()
  file:close()
  if data == nil then
    return nil, Errors.new("ROM_READ_FAILED", "dropped file could not be read", {})
  end
  return RomSource.fromString(data, file:getFilename() or "dropped.nds", producer, gameCatalog())
end

---@return PortemonRuntimeProducer invocation producer (borrowed)
function RomSource:producer()
  return self._producer
end

---@return userdata verified native handle (borrowed; do not release)
function RomSource:verifiedSource()
  assert(not self._released, "source facade is released")
  return self._verified
end

---@return table<string, unknown> detached descriptor copy
function RomSource:descriptor()
  local copy = {}
  for field, value in pairs(self._descriptor) do
    copy[field] = value
  end
  return copy
end

---@return string
function RomSource:sha1()
  return self._descriptor.romSha1
end

---@return integer
function RomSource:size()
  return self._descriptor.size
end

---@return string
function RomSource:displayName()
  return self._descriptor.displayName
end

---@return table<string, unknown> origin projection of the descriptor
function RomSource:origin()
  return {
    kind = self._descriptor.kind,
    path = self._descriptor.path,
    zipEntry = self._descriptor.zipEntry,
    displayName = self._descriptor.displayName,
  }
end

-- One bounded native inspection query, waited out explicitly in this
-- headless/head-test seam. Returns the detached result table.
---@param query table<string, unknown>
---@return table<string, unknown>?
---@return Errors.Error?
function RomSource:inspect(query)
  assert(not self._released, "source facade is released")
  local ok, ticket = pcall(function()
    return self._producer:inspectSource(self._verified, query)
  end)
  if not ok then
    return nil, Errors.new("ROM_INSPECTION_FAILED", tostring(ticket), {})
  end
  local deadline = love.timer.getTime() + 300
  while true do
    local status = ticket:status()
    if status.state == "ready" then
      local takeOk, result = pcall(function()
        return ticket:take()
      end)
      if not takeOk then
        return nil, Errors.new("ROM_INSPECTION_FAILED", tostring(result), {})
      end
      return result
    end
    if status.state == "failed" or status.state == "cancelled" then
      local cause = status.error
      local failure = Errors.new("ROM_INSPECTION_FAILED", "inspection failed", {})
      if type(cause) == "table" then
        failure = Errors.new(cause.code or "ROM_INSPECTION_FAILED", cause.message or "inspection failed", {
          context = cause.context,
        })
      end
      return nil, failure
    end
    if love.timer.getTime() >= deadline then
      ticket:cancel()
      return nil, Errors.new("ROM_INSPECTION_TIMEOUT", "source inspection did not settle", {})
    end
    love.timer.sleep(0.001)
  end
end

function RomSource:release()
  if self._released then
    return
  end
  self._released = true
  self._verified = nil
end

return RomSource
