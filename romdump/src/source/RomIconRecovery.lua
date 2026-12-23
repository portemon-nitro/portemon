-- One bounded read-only recovery job for a managed cartridge banner.
-- The job borrows the invocation producer and drives one native
-- read-only managed SourceTicket: it takes the encoded PNG once,
-- releases its source/ticket ownership, and returns the verified SHA-1
-- plus PNG body. The caller owns sidecar publication after rechecking
-- the current installation; a stale result is released, never
-- published for another cartridge.

local Errors = require("libs.errors.src.Errors")
local GameVersion = require("romdump.src.source.GameVersion")
local RomArchive = require("romdump.src.source.RomArchive")

local RomIconRecovery = {}

---@class RomIconRecovery.Job
---@field _ticket PortemonRuntimeSourceTicket?
---@field _startFailure string?
---@field private _versionId string
---@field private _terminal boolean
---@field private _disposed boolean
---@field private _png love.Data?
local Job = {}
Job.__index = Job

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

---@return nil|"pending"|"ready"|"failed" state
---@return string? romSha1 or diagnostic
---@return love.Data? pngData
function Job:poll()
  if self._disposed or self._terminal then
    return nil
  end
  if self._startFailure ~= nil then
    self._terminal = true
    return "failed", self._startFailure
  end
  local ticket = self._ticket
  if ticket == nil then
    self._terminal = true
    return "failed", "managed icon recovery has no live source ticket"
  end
  local status = ticket:status()
  if status.state == "failed" then
    self._terminal = true
    self._ticket = nil
    local cause = status.error
    local diagnostic = type(cause) == "table" and (cause.message or cause.code) or tostring(cause)
    return "failed", tostring(diagnostic)
  end
  if status.state ~= "verified" then
    return "pending"
  end
  local ok, png, diagnostic = pcall(function()
    return ticket:takeIcon()
  end)
  if not ok then
    self._terminal = true
    self._ticket = nil
    return "failed", tostring(png)
  end
  local sha1 = GameVersion.VERSIONS[self._versionId].sha1
  if status.descriptor ~= nil and status.descriptor.romSha1 ~= nil then
    sha1 = status.descriptor.romSha1
  end
  pcall(function()
    return ticket:cancel()
  end)
  self._ticket = nil
  self._terminal = true
  if png == nil then
    local message = type(diagnostic) == "table" and (diagnostic.message or diagnostic.code) or diagnostic
    return "failed", tostring(message or "managed cartridge has no recoverable icon")
  end
  -- Ownership of the PNG transfers to the caller with this result;
  -- dispose() must never release a handed-off body.
  return "ready", sha1, png
end

function Job:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  if self._ticket ~= nil then
    pcall(function()
      return self._ticket:cancel()
    end)
    self._ticket = nil
  end
  if self._png ~= nil then
    self._png:release()
    self._png = nil
  end
end

---@param versionId string
---@param producer PortemonRuntimeProducer invocation producer (borrowed)
---@return RomIconRecovery.Job
function RomIconRecovery.start(versionId, producer)
  assert(GameVersion.VERSIONS[versionId], "unknown version id: " .. tostring(versionId))
  if producer == nil then
    Errors.raise(
      "PRODUCER_REQUIRED",
      "managed icon recovery requires the invocation-owned native producer; it never creates a thread",
      {}
    )
  end
  local info = GameVersion.VERSIONS[versionId]
  local path = RomArchive.recoverablePath(info.sha1)
  local job = setmetatable({
    _ticket = nil,
    _versionId = versionId,
    _terminal = false,
    _disposed = false,
    _png = nil,
    _startFailure = nil,
  }, Job)
  if path == nil then
    job._startFailure = "no managed ROM archive is present for icon recovery"
    return job
  end
  local native_producer = assert(producer, "managed icon recovery requires the invocation producer")
  local ok, ticket = pcall(function()
    return native_producer:beginSource({
      kind = "located",
      locator = { kind = "managed_archive", relativePath = path },
      displayName = path:match("([^/]+)$") or path,
      format = "zip",
      zipEntry = "game.nds",
    }, gameCatalog(), versionId)
  end)
  if not ok then
    job._startFailure = tostring(ticket)
    return job
  end
  job._ticket = ticket
  return job
end

return RomIconRecovery
