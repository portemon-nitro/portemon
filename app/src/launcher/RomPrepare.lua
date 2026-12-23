-- Windowless ROM import behind --prepare. Drives the launcher's own background
-- importer for each named ROM and reports on stdout in the form RecompLauncher
-- reads: "progress <0-1> <text>", and "wrong-input <versionId> <reason>" for a
-- file only the player can replace.

local GameVersion = require("romdump.src.source.GameVersion")
local RomArchive = require("romdump.src.source.RomArchive")
local RomImporter = require("romdump.src.source.RomImporter")

local RomPrepare = {}

RomPrepare.EXIT_OK = 0
RomPrepare.EXIT_FAILED = 1

local POLL_SECONDS = 0.02

---@class RomPrepareHost
---@field installed fun(versionId: string): boolean
---@field newImporter fun(versionId: string): RomImporter
---@field sleep fun(seconds: number)
---@field write fun(line: string)

---@return RomPrepareHost
local function defaultHost()
  return {
    installed = function(versionId)
      return RomArchive.recoverablePath(GameVersion.info(versionId).sha1) ~= nil
    end,
    newImporter = function(versionId)
      return RomImporter.new({ expectedVersionId = versionId })
    end,
    sleep = love.timer.sleep,
    write = function(line)
      io.stdout:write(line, "\n")
      io.stdout:flush()
    end,
  }
end

local UNSUPPORTED = "This copy isn't supported. Choose an unmodified US copy of %s."
local UNREADABLE =
  "The file couldn't be opened. Check that it still exists, and try a folder and file name in plain letters."
local UNREADABLE_ZIP = "The zip couldn't be read. Choose the .nds file itself, or zip it again."
local WRONG_INPUT = {
  ROM_VERSION_MISMATCH = "This is the other game. Choose your US copy of %s.",
  ROM_OPEN_FAILED = UNREADABLE,
  ROM_READ_FAILED = UNREADABLE,
  ZIP_NO_NDS = "There is no .nds file in this zip. Choose your US copy of %s.",
}

-- Why a file has to be replaced, or nil when the failure isn't the file's.
---@param code string?
---@return string? reason with a place for the game's name
local function wrongInput(code)
  if code == nil then
    return nil
  end
  return WRONG_INPUT[code] or code:match("^NDS_") and UNSUPPORTED or code:match("^ZIP_") and UNREADABLE_ZIP or nil
end

---@param host RomPrepareHost
---@param versionId string
---@param path string
---@param report fun(progress: number, text: string)
---@return boolean imported
local function import(host, versionId, path, report)
  local name = GameVersion.info(versionId).displayName
  local importer = host.newImporter(versionId)
  importer:queuePath(path)
  local status = importer:status()
  while status.state ~= RomImporter.STATES.COMPLETE and status.state ~= RomImporter.STATES.ERROR do
    report(status.progress, name .. ": " .. (status.stageLabel or "Reading ROM"))
    host.sleep(POLL_SECONDS)
    importer:update()
    status = importer:status()
  end
  if status.state == RomImporter.STATES.COMPLETE then
    return true
  end
  local reason = wrongInput(status.errorCode)
  if reason ~= nil then
    host.write(("wrong-input %s %s"):format(versionId, reason:format(name)))
  else
    host.write(("%s could not be imported: %s"):format(name, tostring(status.error)))
  end
  return false
end

-- Imports every named ROM that isn't installed yet. With none to import the
-- run succeeds as long as a game is already installed.
---@param roms table<string, string> ROM path by version id
---@param host RomPrepareHost?
---@return integer exitStatus
function RomPrepare.run(roms, host)
  host = host or defaultHost()
  local pending, ready = {}, false
  for _, versionId in ipairs(GameVersion.ORDER) do
    if host.installed(versionId) then
      ready = true
    elseif roms[versionId] ~= nil then
      pending[#pending + 1] = versionId
    end
  end
  if #pending == 0 then
    if ready then
      host.write("progress 1 Already set up")
      return RomPrepare.EXIT_OK
    end
    host.write("No ROM was given to import.")
    return RomPrepare.EXIT_FAILED
  end

  local lastLine
  for index, versionId in ipairs(pending) do
    local imported = import(host, versionId, roms[versionId], function(progress, text)
      local line = ("progress %.2f %s"):format((index - 1 + progress) / #pending, text)
      if line ~= lastLine then
        lastLine = line
        host.write(line)
      end
    end)
    if not imported then
      return RomPrepare.EXIT_FAILED
    end
  end
  host.write("progress 1 Ready to play")
  return RomPrepare.EXIT_OK
end

return RomPrepare
