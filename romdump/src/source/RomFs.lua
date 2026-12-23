-- Direct ROM reader over one verified cartridge: the file and overlay
-- maps derive from the native cartridge projection, and every byte
-- comes from a bounded native inspection query. Serving is by FAT
-- fileId, exact NitroFS source path, or curated alias/symbol; payloads
-- are never cached globally.

local Errors = require("libs.errors.src.Errors")
local NdsRom = require("romdump.src.source.NdsRom")
local HgssArchives = require("romdump.src.config.HgssArchives")

local METADATA_SCHEMA = 1
local ROMFS_INDEX_SCHEMA = 1
local OVERLAY_INDEX_SCHEMA = 1

---@class RomFs
---@field private _version string
---@field private _metadata table<string, unknown>?
---@field private _rom NdsRom?
---@field private _source RomSource?
---@field private _index table<string, unknown>?
---@field private _overlayIndex table<string, unknown>?
---@field private _byPath table<string, unknown>?
local RomFs = {}
RomFs.__index = RomFs

---@class RomFs.Narc
---@field readMember fun(self: RomFs.Narc, memberId: integer): love.Data?, Errors.Error?
---@field memberCount fun(self: RomFs.Narc): integer
---@field memberInfo fun(self: RomFs.Narc, memberId: integer): table<string, unknown>?, Errors.Error?

local function openDirect(versionId, romSource)
  if romSource == nil or type(romSource.inspect) ~= "function" or type(romSource.sha1) ~= "function" then
    Errors.raise(
      "ROMFS_BAD_SOURCE",
      "direct open requires a verified ROM source for version " .. tostring(versionId),
      { version = versionId }
    )
  end
  local rom, romErr = NdsRom.open(romSource)
  if not rom then
    error(romErr, 0)
  end
  assert(rom)
  local versionInfo = rom:versionInfo()
  if versionInfo.id ~= versionId then
    rom:release()
    Errors.raise(
      "ROMFS_VERSION_MISMATCH",
      "cartridge " .. versionInfo.id .. " does not match requested version " .. tostring(versionId),
      { version = versionId, cartridgeVersion = versionInfo.id }
    )
  end

  local header = rom:header()
  local map = rom:fileMap()
  local fileCount = rom:fatCount()
  local arm9Overlays, arm7Overlays = rom:arm9Overlays(), rom:arm7Overlays()
  local unmappedCount, totalBytes = 0, 0
  local files, byPath = {}, {}
  for fileId = 0, fileCount - 1 do
    local dest = map[fileId]
    assert(dest, "cartridge map missing fileId " .. fileId)
    files[fileId] = {
      fileId = fileId,
      path = dest.path,
      sourcePath = dest.sourcePath,
      offset = dest.offset,
      size = dest.size,
      kind = dest.kind,
      overlayId = dest.overlayId,
    }
    if dest.sourcePath then
      byPath[dest.sourcePath] = fileId
    end
    if dest.kind == "unmapped" then
      unmappedCount = unmappedCount + 1
    end
    totalBytes = totalBytes + dest.size
  end

  local function overlayTable(list)
    local out = {}
    for _, entry in ipairs(list) do
      out[entry.overlayId] = {
        overlayId = entry.overlayId,
        fileId = entry.fileId,
        ramAddress = entry.ramAddress,
        ramSize = entry.ramSize,
        bssSize = entry.bssSize,
        staticInitStart = entry.staticInitStart,
        staticInitEnd = entry.staticInitEnd,
        flags = entry.flags,
      }
    end
    return out
  end

  local namedFileCount = 0
  for _ in pairs(byPath) do
    namedFileCount = namedFileCount + 1
  end

  return setmetatable({
    _version = versionId,
    _rom = rom,
    _source = romSource,
    _metadata = {
      schema = METADATA_SCHEMA,
      version = versionInfo.id,
      displayName = versionInfo.displayName,
      sha1 = versionInfo.sha1,
      size = rom:size(),
      title = header.title,
      gameCode = header.gameCode,
      makerCode = header.makerCode,
      unitCode = header.unitCode,
      romVersion = header.romVersion,
      headerSize = header.headerSize,
      usedRomSize = header.usedRomSize,
      arm9 = header.arm9,
      arm7 = header.arm7,
      fnt = header.fnt,
      fat = header.fat,
      arm9Overlays = header.arm9Overlays,
      arm7Overlays = header.arm7Overlays,
    },
    _index = {
      schema = ROMFS_INDEX_SCHEMA,
      version = versionInfo.id,
      romSha1 = versionInfo.sha1,
      fileCount = fileCount,
      namedFileCount = namedFileCount,
      overlayFileCount = #arm9Overlays + #arm7Overlays,
      unmappedFileCount = unmappedCount,
      totalFileBytes = totalBytes,
      files = files,
    },
    _overlayIndex = {
      schema = OVERLAY_INDEX_SCHEMA,
      arm9 = overlayTable(arm9Overlays),
      arm7 = overlayTable(arm7Overlays),
    },
    _byPath = byPath,
  }, RomFs)
end

---@param versionId string
---@param romSource RomSource verified source facade
---@return RomFs?
---@return Errors.Error?
function RomFs.open(versionId, romSource)
  local ok, result = pcall(openDirect, versionId, romSource)
  if ok then
    return result
  end
  if Errors.is(result) then
    local failure = result --[[@as Errors.Error]]
    return nil, failure
  end
  error(result)
end

function RomFs:version()
  return self._version
end

function RomFs:metadata()
  return self._metadata
end

function RomFs:fileCount()
  return self._index.fileCount
end

function RomFs:_resolvedNarcCount()
  local count = 0
  for _, entry in ipairs(HgssArchives.aliasList()) do
    if self._byPath[entry.path] then
      count = count + 1
    end
  end
  return count
end

function RomFs:stats()
  local i = assert(self._index, "romfs view is closed")
  return {
    fileCount = i.fileCount,
    namedFileCount = i.namedFileCount,
    overlayFileCount = i.overlayFileCount,
    unmappedFileCount = i.unmappedFileCount,
    totalFileBytes = i.totalFileBytes,
    resolvedNarcCount = self:_resolvedNarcCount(),
  }
end

---@param pathOrFileId string|integer
---@return table<string, unknown>?
---@return Errors.Error?
function RomFs:info(pathOrFileId)
  local fileId = pathOrFileId
  if type(pathOrFileId) == "string" then
    fileId = self._byPath[pathOrFileId]
    if fileId == nil then
      return nil, Errors.new("ROMFS_PATH_UNKNOWN", "no NitroFS file at " .. pathOrFileId, { sourcePath = pathOrFileId })
    end
  end
  local entry = self._index.files[fileId]
  if entry == nil then
    return nil, Errors.new("ROMFS_FILE_ID_UNKNOWN", "no file for fileId " .. tostring(fileId), { fileId = fileId })
  end
  return entry
end

---@param fileId integer
---@return string?
function RomFs:pathForFileId(fileId)
  local entry = self._index.files[fileId]
  return entry and entry.path or nil
end

---@param sourcePath string
---@return integer?
function RomFs:fileIdForPath(sourcePath)
  return self._byPath[sourcePath]
end

---@param pathOrFileId string|integer
---@return love.Data?
---@return Errors.Error?
function RomFs:read(pathOrFileId)
  local entry, err = self:info(pathOrFileId)
  if entry == nil then
    return nil, err
  end
  return self._rom:readFatFile(entry.fileId)
end

---@param sourcePath string
---@return love.Data?
---@return Errors.Error?
function RomFs:readSourcePath(sourcePath)
  assert(type(sourcePath) == "string", "readSourcePath requires a string")
  return self:read(sourcePath)
end

---@return love.Data?
---@return Errors.Error?
function RomFs:readArm9()
  if self._source == nil or self._metadata == nil then
    return nil, Errors.new("ROMFS_ARM9_READ_FAILED", "romfs view is closed", { version = self._version })
  end
  local result, err = self._source:inspect({ kind = "arm9" })
  if result == nil then
    return nil, err
  end
  return result.bytes
end

---@param cpu string
---@param overlayId integer
---@return table<string, unknown>?
---@return Errors.Error?
function RomFs:overlayInfo(cpu, overlayId)
  if cpu ~= "arm9" and cpu ~= "arm7" then
    return nil,
      Errors.new(
        "ROMFS_OVERLAY_UNKNOWN_CPU",
        "unknown overlay CPU " .. tostring(cpu),
        { cpu = cpu, overlayId = overlayId }
      )
  end
  local raw = self._overlayIndex[cpu][overlayId]
  if raw == nil then
    return nil,
      Errors.new(
        "ROMFS_OVERLAY_UNKNOWN_ID",
        "no " .. cpu .. " overlay for overlayId " .. tostring(overlayId),
        { cpu = cpu, overlayId = overlayId }
      )
  end
  local file = self._index.files[raw.fileId]
  assert(file, "overlay_index references missing fileId " .. tostring(raw.fileId))
  return {
    cpu = cpu,
    overlayId = raw.overlayId,
    fileId = raw.fileId,
    path = file.path,
    ramAddress = raw.ramAddress,
    ramSize = raw.ramSize,
    bssSize = raw.bssSize,
    staticInitStart = raw.staticInitStart,
    staticInitEnd = raw.staticInitEnd,
    flags = raw.flags,
    compressedSize = raw.flags % 16777216,
    isCompressed = math.floor(raw.flags / 16777216) % 2 == 1,
  }
end

---@param cpu string
---@param overlayId integer
---@return love.Data?
---@return table<string, unknown>?
---@return Errors.Error?
function RomFs:readOverlay(cpu, overlayId)
  local info, err = self:overlayInfo(cpu, overlayId)
  if info == nil then
    return nil, nil, err
  end
  local bytes, readErr = self._rom:readOverlay(cpu, overlayId)
  if bytes == nil then
    return nil, nil, readErr
  end
  return bytes, info
end

---@param symbolOrAlias string
---@return table<string, unknown>?
function RomFs:resolvedNarc(symbolOrAlias)
  local ok, entry = pcall(HgssArchives.resolve, symbolOrAlias, self._version)
  if not (ok and entry) then
    return nil
  end
  local fileId = self._byPath[entry.path]
  if fileId == nil then
    return nil
  end
  return {
    symbol = entry.symbol,
    alias = entry.alias,
    narcId = entry.narcId,
    path = entry.path,
    fileId = fileId,
  }
end

---@param symbolOrAlias string
---@return RomFs.Narc?
---@return Errors.Error?
function RomFs:openNarc(symbolOrAlias)
  local entry = self:resolvedNarc(symbolOrAlias)
  if entry == nil then
    return nil,
      Errors.new("ROMFS_NARC_UNRESOLVED", "no resolved NARC for " .. tostring(symbolOrAlias), { name = symbolOrAlias })
  end
  local source = assert(self._source, "romfs view is closed")
  local fileId = entry.fileId
  local memberCountCache
  local narc = {
    fileId = fileId,
    narcId = entry.narcId,
    path = entry.path,
    symbol = entry.symbol,
    alias = entry.alias,
  }
  function narc:memberCount()
    if memberCountCache == nil then
      local result, err = source:inspect({ kind = "narc", fileId = fileId })
      assert(result ~= nil, tostring(err and err.message or err))
      memberCountCache = result.memberCount
    end
    return memberCountCache
  end
  function narc:memberInfo(memberId)
    return source:inspect({ kind = "member", fileId = fileId, memberId = memberId, detail = false })
  end
  function narc:readMember(memberId)
    local result, err = source:inspect({ kind = "member", fileId = fileId, memberId = memberId, detail = true })
    if result == nil then
      return nil, err
    end
    return result.payload
  end
  return narc
end

function RomFs:close()
  -- Drop only per-view state. The cartridge holds the verified source,
  -- so closing never releases it for its other borrowers.
  self._rom = nil
  self._metadata = nil
  self._index = nil
  self._overlayIndex = nil
  self._byPath = nil
end

return RomFs
