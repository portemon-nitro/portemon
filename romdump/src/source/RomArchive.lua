-- Managed-source naming and reopen policy. This owner names the
-- canonical archive and icon sidecar, chooses the native
-- source-selection record (managed canonical, then backup, then a
-- validated external binding), and publishes recovered icon PNGs. It
-- never compresses, parses, hashes, mounts, or verifies archive
-- payloads in Lua: native intake owns source bytes and staging.

local Errors = require("libs.errors.src.Errors")
local GameVersion = require("romdump.src.source.GameVersion")
local RomBinding = require("romdump.src.source.RomBinding")
local CacheFs = require("libs.storage.src.CacheFs")

local RomArchive = {}

local MEMBER = "game.nds"
local ROOT = "roms"
local CANONICAL_SUFFIX = ".zip"
local ICON_SUFFIX = ".png"
local STAGE_SUFFIX = ".new"
local BACKUP_SUFFIX = ".bak"

local ARCHIVE_CODES = {
  WRITE_FAILED = "ROM_ARCHIVE_WRITE_FAILED",
  INVALID = "ROM_ARCHIVE_INVALID",
  PUBLISH_FAILED = "ROM_ARCHIVE_PUBLISH_FAILED",
  ICON_INVALID = "ROM_ICON_INVALID",
  ICON_PUBLISH_FAILED = "ROM_ICON_PUBLISH_FAILED",
  SOURCE_REQUIRED = "ROM_SOURCE_REQUIRED",
}

local function archiveFailure(code, message, context)
  return Errors.new(code, message, context or {})
end

---@param romSha1 string
---@param suffix string
---@return string
local function managedPath(romSha1, suffix)
  assert(
    type(romSha1) == "string" and romSha1:match("^[0-9a-f]+$") ~= nil and #romSha1 == 40,
    "managed ROM identity must be lowercase 40-hex"
  )
  return ROOT .. "/" .. romSha1 .. suffix
end

---@param romSha1 string
---@return string
function RomArchive.path(romSha1)
  return managedPath(romSha1, CANONICAL_SUFFIX)
end

---@param romSha1 string
---@return string
function RomArchive.iconPath(romSha1)
  return managedPath(romSha1, ICON_SUFFIX)
end

---@param romSha1 string
---@return string? path
function RomArchive.recoverablePath(romSha1)
  local canonical = RomArchive.path(romSha1)
  if love.filesystem.getInfo(canonical, "file") ~= nil then
    return canonical
  end
  local backup = canonical .. BACKUP_SUFFIX
  if love.filesystem.getInfo(backup, "file") ~= nil then
    return backup
  end
  return nil
end

-- The native source-selection record for one version: the managed
-- canonical archive when present, otherwise its backup, otherwise a
-- validated durable external binding. Absent or corrupt registration
-- metadata yields nil plus its diagnostic; the caller defers that
-- diagnostic until native work actually requires the source, so a
-- matching warm snapshot stays usable without registration metadata.
---@param versionId string
---@return PortemonRuntimeBinding?
---@return Errors.Error?
function RomArchive.sourceSelection(versionId)
  local info = GameVersion.VERSIONS[versionId]
  if info == nil then
    return nil,
      archiveFailure(ARCHIVE_CODES.INVALID, "unknown version for source selection: " .. tostring(versionId), {
        versionId = tostring(versionId),
      })
  end
  local canonical = RomArchive.path(info.sha1)
  if love.filesystem.getInfo(canonical, "file") ~= nil then
    return { kind = "managed_archive", relativePath = canonical, romSha1 = info.sha1, zipEntry = MEMBER }
  end
  local backup = canonical .. BACKUP_SUFFIX
  if love.filesystem.getInfo(backup, "file") ~= nil then
    return { kind = "managed_archive", relativePath = backup, romSha1 = info.sha1, zipEntry = MEMBER }
  end
  local binding, bindingError = RomBinding.read(CacheFs.forVersion(versionId), versionId)
  if binding == nil then
    return nil, bindingError
  end
  if binding.path == false then
    return nil,
      archiveFailure(ARCHIVE_CODES.SOURCE_REQUIRED, "registered source has no reopenable path", {
        versionId = versionId,
      })
  end
  return { kind = "external_path", path = binding.path, zipEntry = binding.zipEntry }
end

local function exists(path)
  return love.filesystem.getInfo(path) ~= nil
end

local function removeOwned(path)
  if not exists(path) then
    return true
  end
  return love.filesystem.remove(path) == true
end

---@param source string
---@param destination string
---@return boolean
---@return string?
local function renameOwned(source, destination)
  local root = love.filesystem.getSaveDirectory()
  local ok, moved, message = pcall(os.rename, root .. "/" .. source, root .. "/" .. destination)
  if not ok then
    return false, tostring(moved)
  end
  return moved == true, message
end

---@param prepared { stage: string }
---@param parts (string|love.Data)[]
---@return Errors.Error?
local function writeStage(prepared, parts)
  local handle, openError = love.filesystem.newFile(prepared.stage, "w")
  if handle == nil then
    return archiveFailure(ARCHIVE_CODES.WRITE_FAILED, "managed ROM archive could not be opened", {
      path = prepared.stage,
      cause = tostring(openError),
    })
  end
  local ok, failure = pcall(function()
    for _, bytes in ipairs(parts) do
      local length
      if type(bytes) == "string" then
        length = #bytes
      else
        local data = bytes --[[@as love.Data]]
        length = data:getSize()
      end
      local written, message = handle:write(bytes, length)
      if not written then
        Errors.raise(ARCHIVE_CODES.WRITE_FAILED, "managed ROM archive write failed", {
          path = prepared.stage,
          cause = tostring(message),
        })
      end
    end
  end)
  local closed, closeError = handle:close()
  if not closed then
    return archiveFailure(ARCHIVE_CODES.WRITE_FAILED, "managed ROM archive could not be closed", {
      path = prepared.stage,
      cause = tostring(closeError),
    })
  end
  if not ok then
    return Errors.is(failure) and failure
      or archiveFailure(ARCHIVE_CODES.WRITE_FAILED, "managed ROM archive write failed", {
        path = prepared.stage,
        cause = tostring(failure),
      })
  end
  return nil
end

---@param romSha1 string
---@param pngFileData love.FileData borrowed encoded PNG
---@return true?
---@return Errors.Error?
function RomArchive.publishIcon(romSha1, pngFileData)
  local canonical = RomArchive.iconPath(romSha1)
  assert(type(pngFileData) == "userdata", "managed icon publication requires encoded PNG data")
  ---@cast pngFileData love.FileData
  assert(type(pngFileData.getSize) == "function", "managed icon publication requires encoded PNG data")
  if RomArchive.recoverablePath(romSha1) == nil then
    return nil,
      archiveFailure(ARCHIVE_CODES.SOURCE_REQUIRED, "cannot publish an icon without its managed ROM", {
        romSha1 = romSha1,
      })
  end
  local stage = canonical .. STAGE_SUFFIX
  local backup = canonical .. BACKUP_SUFFIX
  local removed, removeError = removeOwned(stage)
  if not removed then
    return nil,
      archiveFailure(ARCHIVE_CODES.ICON_PUBLISH_FAILED, "abandoned managed icon stage could not be removed", {
        path = stage,
        cause = tostring(removeError),
      })
  end

  if love.filesystem.getInfo(canonical, "file") == nil and love.filesystem.getInfo(backup, "file") ~= nil then
    local restored, restoreError = renameOwned(backup, canonical)
    if not restored then
      return nil,
        archiveFailure(ARCHIVE_CODES.ICON_PUBLISH_FAILED, "previous managed icon backup could not be restored", {
          path = canonical,
          cause = tostring(restoreError),
        })
    end
  end

  local writeError = writeStage({ stage = stage }, { pngFileData })
  if writeError then
    removeOwned(stage)
    return nil, writeError
  end
  if love.filesystem.getInfo(canonical, "file") ~= nil then
    if not removeOwned(backup) then
      removeOwned(stage)
      return nil,
        archiveFailure(ARCHIVE_CODES.ICON_PUBLISH_FAILED, "previous managed icon backup could not be removed", {
          path = backup,
        })
    end
    local moved, moveError = renameOwned(canonical, backup)
    if not moved then
      removeOwned(stage)
      return nil,
        archiveFailure(ARCHIVE_CODES.ICON_PUBLISH_FAILED, "previous managed icon could not be moved aside", {
          path = canonical,
          cause = tostring(moveError),
        })
    end
  end
  local promoted, promoteError = renameOwned(stage, canonical)
  if not promoted then
    if love.filesystem.getInfo(canonical, "file") == nil and love.filesystem.getInfo(backup, "file") ~= nil then
      renameOwned(backup, canonical)
    end
    removeOwned(stage)
    return nil,
      archiveFailure(ARCHIVE_CODES.ICON_PUBLISH_FAILED, "managed icon stage could not be promoted", {
        path = canonical,
        cause = tostring(promoteError),
      })
  end
  -- Readers use the promoted canonical PNG, so a stale backup left by a
  -- failed cleanup is not a publication failure and must not report one.
  removeOwned(backup)
  return true
end

return RomArchive
