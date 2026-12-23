-- Supported-cartridge facade over native inspection: version identity
-- from the catalog owner plus bounded native cartridge/file/overlay
-- queries over one verified source. No cartridge parsing remains in Lua;
-- the facade retains only the verified source and the detached
-- cartridge projection, released exactly once.

local Errors = require("libs.errors.src.Errors")
local GameVersion = require("romdump.src.source.GameVersion")

---@class NdsRom
---@field _source RomSource retained verified source facade
---@field _versionInfo table<string, unknown> matched catalog record
---@field _cartridge table<string, unknown>? detached cartridge projection
---@field _released boolean
---@field size fun(self: NdsRom): integer
---@field header fun(self: NdsRom): table<string, unknown>
---@field fatCount fun(self: NdsRom): integer
---@field versionInfo fun(self: NdsRom): table<string, unknown>
---@field arm9Overlays fun(self: NdsRom): table<string, unknown>[]
---@field arm7Overlays fun(self: NdsRom): table<string, unknown>[]
---@field fileMap fun(self: NdsRom): table<integer, table<string, unknown>>
---@field nitroFs fun(self: NdsRom): table<string, unknown>
---@field readFatFile fun(self: NdsRom, fileId: integer): love.Data?, Errors.Error?
---@field overlayInfo fun(self: NdsRom, cpu: string, overlayId: integer): table<string, unknown>?, Errors.Error?
---@field readOverlay fun(self: NdsRom, cpu: string, overlayId: integer): love.Data?, table<string, unknown>?, Errors.Error?
---@field release fun(self: NdsRom)
local NdsRom = {}
NdsRom.__index = NdsRom

local COMPRESSED_SIZE_BITS = 24

local function resolveVersionInfo(source, versions)
  local sha1 = source:sha1()
  local info
  if type(versions.forSha1) == "function" then
    info = versions.forSha1(sha1)
  end
  if info == nil and type(versions.VERSIONS) == "table" then
    info = versions.VERSIONS[source:descriptor().versionId]
    if info ~= nil and info.sha1 ~= sha1 then
      info = nil
    end
  end
  return info
end

---@param source RomSource verified source facade
---@param versions table<string, unknown>|nil catalog owner (default GameVersion)
---@return NdsRom?
---@return Errors.Error?
function NdsRom.open(source, versions)
  versions = versions or GameVersion
  assert(source ~= nil and type(source.inspect) == "function", "NdsRom.open requires a verified source facade")
  local versionInfo = resolveVersionInfo(source, versions)
  if versionInfo == nil then
    return nil,
      Errors.new("NDS_UNKNOWN_ROM", "no supported version matches SHA-1 " .. source:sha1(), { sha1 = source:sha1() })
  end
  local rom = setmetatable({
    _source = source,
    _versionInfo = versionInfo,
    _cartridge = nil,
    _released = false,
  }, NdsRom)
  local cartridge, cartridgeErr = rom:_cartridgeProjection()
  if cartridge == nil then
    return nil, cartridgeErr
  end
  local header = cartridge.header
  if versionInfo.gameCode ~= nil and header ~= nil and header.gameCode ~= versionInfo.gameCode then
    return nil,
      Errors.new("NDS_GAME_CODE_MISMATCH", "header game code does not match the matched version", {
        headerGameCode = header.gameCode,
        versionGameCode = versionInfo.gameCode,
      })
  end
  return rom
end

function NdsRom:_cartridgeProjection()
  if self._cartridge ~= nil then
    return self._cartridge
  end
  local result, err = self._source:inspect({ kind = "cartridge" })
  if result == nil then
    return nil, err
  end
  self._cartridge = result
  return result
end

function NdsRom:size()
  return self._source:size()
end

function NdsRom:header()
  return self:_cartridgeProjection().header
end

function NdsRom:fatCount()
  return #(self:_cartridgeProjection().files or {})
end

function NdsRom:versionInfo()
  return self._versionInfo
end

function NdsRom:arm9Overlays()
  return self:_cartridgeProjection().arm9Overlays or {}
end

function NdsRom:arm7Overlays()
  return self:_cartridgeProjection().arm7Overlays or {}
end

-- Zero-based destination map over the cartridge files, preserving the
-- established dest shape (fileId/offset/size/kind/path/overlayId).
function NdsRom:fileMap()
  local map = {}
  for _, row in ipairs(self:_cartridgeProjection().files or {}) do
    local dest = {
      fileId = row.fileId,
      offset = row.offset,
      startOffset = row.offset,
      size = row.size,
      kind = row.kind,
      path = row.path,
      overlayId = row.overlayId,
    }
    if row.kind == "nitrofs" then
      dest.sourcePath = row.path:match("^romfs/(.+)$") or row.path
    end
    map[row.fileId] = dest
  end
  return map
end

function NdsRom:nitroFs()
  local byFileId, named = {}, 0
  for fileId, dest in pairs(self:fileMap()) do
    if dest.sourcePath ~= nil then
      byFileId[fileId] = dest.sourcePath
      named = named + 1
    end
  end
  return { byFileId = byFileId, namedFileCount = named }
end

---@param fileId integer zero-based FAT id
---@return love.Data?
---@return Errors.Error?
function NdsRom:readFatFile(fileId)
  local result, err = self._source:inspect({ kind = "file", fileId = fileId })
  if result == nil then
    return nil, err
  end
  return result.bytes
end

---@param cpu string "arm9"|"arm7"
---@param overlayId integer
---@return table<string, unknown>?
---@return Errors.Error?
function NdsRom:overlayInfo(cpu, overlayId)
  local overlays
  if cpu == "arm9" then
    overlays = self:arm9Overlays()
  elseif cpu == "arm7" then
    overlays = self:arm7Overlays()
  else
    return nil,
      Errors.new("NDS_OVERLAY_UNKNOWN_CPU", "unknown overlay CPU " .. tostring(cpu), {
        cpu = cpu,
        overlayId = overlayId,
      })
  end
  for _, entry in ipairs(overlays) do
    if entry.overlayId == overlayId then
      return {
        cpu = cpu,
        overlayId = entry.overlayId,
        fileId = entry.fileId,
        ramAddress = entry.ramAddress,
        ramSize = entry.ramSize,
        bssSize = entry.bssSize,
        staticInitStart = entry.staticInitStart,
        staticInitEnd = entry.staticInitEnd,
        flags = entry.flags,
        compressedSize = entry.flags % (2 ^ COMPRESSED_SIZE_BITS),
        isCompressed = math.floor(entry.flags / (2 ^ COMPRESSED_SIZE_BITS)) % 2 == 1,
      }
    end
  end
  return nil,
    Errors.new("NDS_OVERLAY_UNKNOWN_ID", "no " .. cpu .. " overlay for overlayId " .. tostring(overlayId), {
      cpu = cpu,
      overlayId = overlayId,
    })
end

---@param cpu string "arm9"|"arm7"
---@param overlayId integer
---@return love.Data?
---@return table<string, unknown>?
---@return Errors.Error?
function NdsRom:readOverlay(cpu, overlayId)
  local info, infoErr = self:overlayInfo(cpu, overlayId)
  if info == nil then
    return nil, nil, infoErr
  end
  local result, err = self._source:inspect({ kind = "overlay", cpu = cpu, overlayId = overlayId })
  if result == nil then
    return nil, nil, err
  end
  return result.bytes, info
end

function NdsRom:release()
  if self._released then
    return
  end
  self._released = true
  if self._source ~= nil then
    self._source:release()
    self._source = nil
  end
end

return NdsRom
