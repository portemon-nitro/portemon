-- Recovers the host path passed to the test command's `--rom-source <path>`
-- flag for suites that must open a canonical ROM directly through
-- RomSource/NdsRom rather than through the imported derived cache. LOVE
-- preserves the raw process invocation in the global `arg` table, so this
-- reads the exact path the test runner's own Cli.parse already validated,
-- without re-deriving or duplicating that parsing. When the flag is absent,
-- a seeded plain run reopens the previously registered exact original
-- path/member for the requested version instead.

local RomSourcePath = {}

local fixtureProducerInstance

local function fixtureProducer()
  if fixtureProducerInstance == nil then
    fixtureProducerInstance = require("portemon.runtime").newProducer()
  end
  return fixtureProducerInstance
end

-- Opens one validated source and its direct reader, checking the source's
-- canonical identity before the reader ever opens. The caller owns both on
-- success; every failure releases an opened source exactly once.
---@param versionId string
---@param canonicalSha1 string
---@param path string
---@param zipEntry string?
---@return table? romFs
---@return table|string? sourceOrError owning source on success, cause otherwise
local function openValidated(versionId, canonicalSha1, path, zipEntry)
  local RomSource = require("romdump.src.source.RomSource")
  local GameVersion = require("romdump.src.source.GameVersion")
  local handle = assert(io.open(path, "rb"), "registered source must be readable: " .. path)
  local bytes = assert(handle:read("*a"), "registered source must be readable: " .. path)
  handle:close()
  local info = GameVersion.info(versionId)
  local catalog = {
    {
      id = info.id,
      label = info.label,
      displayName = info.displayName,
      sha1 = info.sha1,
      gameCode = info.gameCode,
      expectedSize = info.expectedSize,
    },
  }
  local base = path:match("([^/\\]+)$") or path
  local source, sourceErr = RomSource.fromString(bytes, base, fixtureProducer(), catalog, zipEntry)
  if source == nil then
    return nil, sourceErr
  end
  local actualSha1 = source:sha1()
  if actualSha1 ~= canonicalSha1 then
    source:release()
    local Errors = require("libs.errors.src.Errors")
    return nil,
      Errors.new(
        "ROM_SOURCE_MISMATCH",
        "source for version " .. versionId .. " does not match the canonical cartridge",
        { versionId = versionId, sha1 = actualSha1 }
      )
  end
  local RomFs = require("romdump.src.source.RomFs")
  local fs, fsErr = RomFs.open(versionId, source)
  if fs == nil then
    source:release()
    return nil, fsErr
  end
  return fs, source
end

-- Open a direct reader over the canonical --rom-source ROM for one version.
-- Returns the reader plus its owning source on success, or nil plus the
-- typed cause: close the reader and release the source when done. The
-- source must outlive the reader; the reader never owns the shared bytes.
---@param versionId string
---@return table? romFs
---@return table|string? sourceOrError owning source on success, cause otherwise
function RomSourcePath.openReader(versionId)
  local GameVersion = require("romdump.src.source.GameVersion")
  local info = GameVersion.info(versionId)
  if info == nil or type(info.sha1) ~= "string" then
    local Errors = require("libs.errors.src.Errors")
    return nil, Errors.new("ROM_SOURCE_MISMATCH", "no known version " .. tostring(versionId), { versionId = versionId })
  end
  local explicit = RomSourcePath.find()
  if explicit ~= nil then
    return openValidated(versionId, info.sha1, explicit, nil)
  end
  local CacheFs = require("libs.storage.src.CacheFs")
  local RomBinding = require("romdump.src.source.RomBinding")
  local binding, bindingErr = RomBinding.read(CacheFs.forVersion(versionId), versionId)
  if binding == nil then
    return nil, bindingErr
  end
  if binding.path == false then
    local Errors = require("libs.errors.src.Errors")
    return nil,
      Errors.new(
        "ROM_SOURCE_REQUIRED",
        "no reopenable source registered for version " .. versionId,
        { versionId = versionId }
      )
  end
  local zipEntry = nil
  if binding.kind == "zip" then
    zipEntry = binding.zipEntry
  end
  return openValidated(versionId, info.sha1, binding.path, zipEntry)
end

local function commandSucceeded(status)
  return status == 0 or status == true
end

-- The canonical cartridge bytes for one version, read from the registered
-- source file itself: the native verified source deliberately exposes no
-- raw-byte accessor, so suites that must feed the importer a dropped file
-- or parse the banner themselves read the same file openValidated opens.
-- A zip source contributes its registered entry (or its sole .nds entry),
-- extracted with python3's zipfile, which the repository scripts already
-- require.
---@param versionId string
---@return string romBytes
function RomSourcePath.readBytes(versionId)
  local path = RomSourcePath.find()
  local zipEntry = nil
  if path == nil then
    local CacheFs = require("libs.storage.src.CacheFs")
    local RomBinding = require("romdump.src.source.RomBinding")
    local binding, bindingErr = RomBinding.read(CacheFs.forVersion(versionId), versionId)
    assert(binding ~= nil, "no registered source to read: " .. tostring(bindingErr and bindingErr.message))
    assert(binding)
    path = binding.path
    if binding.kind == "zip" and type(binding.zipEntry) == "string" then
      zipEntry = binding.zipEntry
    end
  end
  assert(type(path) == "string", "registered source path is required")
  local handle = assert(io.open(path, "rb"), "registered source must be readable: " .. path)
  local header = handle:read(2)
  handle:close()
  if header ~= "PK" then
    local file = assert(io.open(path, "rb"), "registered source must be readable: " .. path)
    local bytes = assert(file:read("*a"))
    file:close()
    return bytes
  end
  local function shellQuote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
  end
  local script = "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1]); "
    .. "n=sys.argv[2] or None; n=n or next(x for x in z.namelist() if x.lower().endswith('.nds')); "
    .. "sys.stdout.buffer.write(z.read(n))"
  local command = table.concat({
    "python3 -c",
    shellQuote(script),
    shellQuote(path),
    shellQuote(zipEntry or ""),
    "2>/dev/null",
  }, " ")
  local pipe = assert(io.popen(command, "r"), "zip entry extraction could not start")
  local bytes = pipe:read("*a") or ""
  assert(commandSucceeded(pipe:close()), "zip entry extraction failed for " .. path)
  return bytes
end

---@return string|nil
function RomSourcePath.find()
  local raw = _G.arg
  if type(raw) ~= "table" then
    return nil
  end
  for i = 1, #raw do
    if raw[i] == "--rom-source" then
      return raw[i + 1]
    end
  end
  return nil
end

return RomSourcePath
