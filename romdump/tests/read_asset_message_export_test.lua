-- The read-asset tooling against the runner-prepared snapshot: raw
-- extraction of a compact message bank, the authoritative human-readable
-- export, and the shell's output-mode rules. Every child is a windowless
-- LÖVE process against the prepared data home, so the reader answers from
-- exactly the native snapshot the next boot hydrates.

local Assert = require("tests.support.Assert")
local GameVersion = require("romdump.src.source.GameVersion")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local LuaWriter = require("libs.codec.src.LuaWriter")

local EXPORTED_BANK_ID = 219
local TRUNCATED_BANK_ID = 544

local READER_DIR = ".agents/skills/read-asset/reader"
local HELPER = ".agents/skills/read-asset/scripts/read-asset.sh"
local LOVE_RUNNER = "scripts/lib/love.sh"

local T = {}

-- Owned per-suite state: one scratch root holds the fake LÖVE recorder
-- and every child output; the prepared snapshot itself is read-only.
local owned = { root = nil, seeded = false }

local function shellQuote(value)
  return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

local function commandSucceeded(status)
  return status == 0 or status == true
end

-- Runs one shell command, returning its combined output and exit status.
local function run(command)
  local handle = assert(io.popen(command .. ' 2>&1; echo "__exit=$?"', "r"), "could not start: " .. command)
  local output = handle:read("*a") or ""
  handle:close()
  local exit = output:match("__exit=(%d+)%s*$")
  Assert.notNil(exit, "the command reported no exit status: " .. command .. "\n" .. output)
  return (output:gsub("__exit=%d+%s*$", "")), tonumber(assert(exit))
end

local function projectRoot()
  return love.filesystem.getSourceBaseDirectory()
end

local function ensureRoot()
  if owned.root ~= nil then
    return owned.root
  end
  local handle = assert(io.popen("mktemp -d", "r"), "mktemp -d could not start")
  local path = (handle:read("*l") or ""):gsub("^%s+", ""):gsub("%s+$", "")
  Assert.isTrue(commandSucceeded(handle:close()), "mktemp -d did not exit successfully")
  Assert.isTrue(path ~= "", "mktemp -d produced no path")
  os.execute("mkdir -p -- " .. shellQuote(path .. "/data"))
  owned.root = path
  return path
end

local function writeFile(path, content)
  local file = assert(io.open(path, "wb"), "could not create " .. path)
  file:write(content)
  file:close()
end

local function readFile(path)
  local file = io.open(path, "rb")
  if file == nil then
    return nil
  end
  local content = file:read("*a")
  file:close()
  return content
end

local function sha1hex(bytes)
  local digest = love.data.hash("sha1", bytes)
  return (digest:gsub(".", function(char)
    return string.format("%02x", char:byte())
  end))
end

-- No seeding: the runner's scoped preparation already produced the
-- snapshot this suite reads (see the suite metadata requirement).
local function ensureSeeded()
  return nil
end

-- The real reader, launched the way the helper launches it: a windowless LÖVE
-- process reading the private data home.
local function readerCommand(dataHome, versionId, modeArgs)
  local parts = { "env" }
  -- The child reads the runner-prepared snapshot: without an explicit
  -- data home it inherits this process's prepared XDG root, never the
  -- developer default save root.
  local effectiveDataHome = dataHome or os.getenv("XDG_DATA_HOME")
  if effectiveDataHome ~= nil then
    parts[#parts + 1] = "XDG_DATA_HOME=" .. shellQuote(effectiveDataHome)
  end
  parts[#parts + 1] = LOVE_RUNNER
  parts[#parts + 1] = READER_DIR
  parts[#parts + 1] = "--repo-root"
  parts[#parts + 1] = shellQuote(projectRoot())
  parts[#parts + 1] = "--version"
  parts[#parts + 1] = versionId
  for _, arg in ipairs(modeArgs) do
    parts[#parts + 1] = arg
  end
  return table.concat(parts, " ")
end

local function bankPath(bankId)
  return string.format("data/generated/field/messages/banks/%04d.g4msg", bankId)
end

-- Loads a generated Lua export in an empty environment, proving the output is
-- inert data rather than a chunk with hidden requirements.
local function loadInert(path)
  local chunk = assert(loadfile(path), "the export must be a loadable Lua chunk: " .. path)
  setfenv(chunk, {})
  return chunk()
end

local function contains(text, needle, label)
  Assert.isTrue(
    tostring(text):find(needle, 1, true) ~= nil,
    label .. " must mention " .. string.format("%q", needle) .. ", got:\n" .. tostring(text)
  )
end

-- The runner prepares exactly the selected source for its invocation, so
-- these tests read whichever version the prepared snapshot carries rather
-- than naming a version the selected ROM may not provide.
local function preparedVersion()
  for _, candidate in ipairs(GameVersion.ORDER) do
    if GeneratedCacheFixture.isPrepared(candidate) then
      return candidate
    end
  end
  error("the runner prepares one version's snapshot for this suite", 0)
end

function T.raw_extraction_returns_the_exact_compact_bytes()
  local root = ensureRoot()
  local dataHome = ensureSeeded()
  local versionId = preparedVersion()
  local expected =
    assert(GeneratedCacheFixture.reader(versionId):read(bankPath(EXPORTED_BANK_ID)), "the prepared bank bytes are available")
  local outputPath = root .. "/raw-bank.g4msg"
  local output, exit = run(
    readerCommand(dataHome, versionId, { "--path", bankPath(EXPORTED_BANK_ID), "--output", shellQuote(outputPath) })
  )

  Assert.equal(exit, 0, "raw extraction must succeed: " .. output)
  Assert.equal(readFile(outputPath), expected, "raw extraction returns the stored compact bytes")
  contains(output, "decoded_file=" .. outputPath, "the reader")
  contains(output, "cache_path=" .. bankPath(EXPORTED_BANK_ID), "the reader")
  contains(output, "bytes=" .. tostring(#expected), "the reader")
  contains(output, "sha1=" .. sha1hex(expected), "the reader")
end

function T.message_text_export_carries_normalized_messages_and_rejects_truncated_input()
  local root = ensureRoot()
  local dataHome = ensureSeeded()
  local versionId = preparedVersion()
  local outputPath = root .. "/bank.messages.lua"
  local output, exit = run(
    readerCommand(
      dataHome,
      versionId,
      { "--message-text", bankPath(EXPORTED_BANK_ID), "--output", shellQuote(outputPath) }
    )
  )
  Assert.equal(exit, 0, "message-text export must succeed: " .. output)
  contains(output, "decoded_file=" .. outputPath, "the reader")

  local exported = loadInert(outputPath)
  Assert.equal(exported.bankId, EXPORTED_BANK_ID)
  local FieldMessageAsset = require("libs.assets.src.field.FieldMessageAsset")
  local preparedBytes = assert(GeneratedCacheFixture.reader(versionId):read(bankPath(EXPORTED_BANK_ID)))
  local view = FieldMessageAsset.open(preparedBytes, EXPORTED_BANK_ID)
  Assert.equal(exported.messageCount, view.messageCount, "the export carries every prepared message")
  for messageId = 0, view.messageCount - 1 do
    local template = FieldMessageAsset.message(view, messageId)
    local message = assert(exported.messages[messageId], "the export must include message " .. messageId)
    Assert.equal(message.text, template.text, "message " .. messageId .. " display text")
    Assert.deepEqual(message.tokens, template.tokens, "message " .. messageId .. " tokens")
  end

  -- Repeating the export produces the same chunk: nothing depends on run order.
  local secondPath = root .. "/bank-again.messages.lua"
  local again, againExit = run(
    readerCommand(
      dataHome,
      versionId,
      { "--message-text", bankPath(EXPORTED_BANK_ID), "--output", shellQuote(secondPath) }
    )
  )
  Assert.equal(againExit, 0, "a repeated export must succeed: " .. again)
  Assert.equal(readFile(secondPath), readFile(outputPath), "the export is deterministic")

  -- A truncated compact payload is an error, never a partial export.
  local truncatedPath = root .. "/truncated.messages.lua"
  local _, truncatedExit = run(
    readerCommand(
      dataHome,
      versionId,
      { "--message-text", bankPath(TRUNCATED_BANK_ID), "--output", shellQuote(truncatedPath) }
    )
  )
  Assert.isTrue(truncatedExit ~= 0, "a truncated bank must fail the export")
  Assert.isNil(readFile(truncatedPath), "a failed export leaves no partial output file")
end

-- The shell owns mode selection: it accepts exactly one output mode, and a
-- rejected combination never starts a preparation or reader process.
local function shellCommand(extraEnv, argv)
  local parts = {
    "env",
    "PORTEMON_FAKE_LOVE=" .. shellQuote(extraEnv.fakeLovePath),
    "PATH=" .. shellQuote(extraEnv.fakeBinPath .. ":" .. (os.getenv("PATH") or "")),
  }
  parts[#parts + 1] = "PORTEMON_SAVE_DIR=" .. shellQuote(extraEnv.dataHome)
  parts[#parts + 1] = "TMPDIR=" .. shellQuote(extraEnv.tempDir)
  parts[#parts + 1] = HELPER
  parts[#parts + 1] = "--version"
  parts[#parts + 1] = "heartgold"
  parts[#parts + 1] = "--require"
  parts[#parts + 1] = "message-bank:219"
  for _, arg in ipairs(argv) do
    parts[#parts + 1] = arg
  end
  return table.concat(parts, " ")
end

-- A recording fake love at the scripts/lib/love.sh seam: every shell
-- launch appends its arguments to a log file instead of building anything,
-- which proves the routing without resolving a runtime.
local function ensureFakeLove()
  local root = ensureRoot()
  local binPath = root .. "/bin"
  local logPath = root .. "/love.log"
  if owned.fakeLove == nil then
    os.execute("mkdir -p -- " .. shellQuote(binPath))
    writeFile(
      binPath .. "/fake-love",
      table.concat({
        "#!/bin/sh",
        "printf '%s\\n' \"$*\" >> " .. shellQuote(logPath),
        "exit 0",
        "",
      }, "\n")
    )
    os.execute("chmod +x " .. shellQuote(binPath .. "/fake-love"))
    owned.fakeLove = { binPath = binPath, fakeLovePath = binPath .. "/fake-love", logPath = logPath }
  end
  writeFile(logPath, "")
  return owned.fakeLove
end

local function recordedInvocations(fakeLove)
  local log = readFile(fakeLove.logPath) or ""
  local lines = {}
  for line in log:gmatch("[^\n]+") do
    lines[#lines + 1] = line
  end
  return lines
end

-- The helper writes into its own ignored scratch directory under the project;
-- only directories this test created are removed afterwards.
local function scratchDirectories()
  local found = {}
  local handle = io.popen("ls -1 .agents/tmp 2>/dev/null")
  if handle == nil then
    return found
  end
  for name in handle:lines() do
    if name:match("^read%-asset%.") then
      found[name] = true
    end
  end
  handle:close()
  return found
end

local function removeNewScratchDirectories(before)
  for name in pairs(scratchDirectories()) do
    if not before[name] then
      os.execute("rm -rf -- " .. shellQuote(".agents/tmp/" .. name))
    end
  end
end

function T.output_modes_are_mutually_exclusive_before_any_preparation()
  local root = ensureRoot()
  local fakeLove = ensureFakeLove()
  local env = { fakeBinPath = fakeLove.binPath, dataHome = root .. "/data", tempDir = root .. "/tmp" }
  local bank = bankPath(EXPORTED_BANK_ID)
  local before = scratchDirectories()

  env.fakeLovePath = fakeLove.fakeLovePath
  local output, exit = run(shellCommand(env, { "--path", bank, "--message-text", bank }))
  Assert.equal(exit, 2, "both file modes together must be a usage error, got:\n" .. output)
  contains(output, "--message-text", "the usage")

  local listed, listExit = run(shellCommand(env, { "--list", "data/generated/field/messages", "--message-text", bank }))
  Assert.equal(listExit, 2, "listing with a message export must be a usage error, got:\n" .. listed)
  contains(listed, "--message-text", "the usage")

  Assert.equal(#recordedInvocations(fakeLove), 0, "a rejected mode combination must not prepare anything")
  removeNewScratchDirectories(before)
end

function T.message_text_mode_routes_through_targeted_preparation()
  local root = ensureRoot()
  local fakeLove = ensureFakeLove()
  local env = { fakeBinPath = fakeLove.binPath, fakeLovePath = fakeLove.fakeLovePath, dataHome = root .. "/data", tempDir = root .. "/tmp" }
  local bank = bankPath(EXPORTED_BANK_ID)
  local before = scratchDirectories()

  local output, exit = run(shellCommand(env, { "--message-text", bank }))
  local invocations = recordedInvocations(fakeLove)
  removeNewScratchDirectories(before)

  Assert.equal(exit, 0, "the shell must accept the message-text mode, got:\n" .. output)
  Assert.equal(#invocations, 2, "the shell prepares the requested job and then runs the reader, got:\n" .. output)
  local preparation, reader = invocations[1], invocations[2]
  contains(preparation, "romdump/", "targeted preparation")
  contains(preparation, "--prepare-cache", "targeted preparation")
  contains(preparation, "--dev", "targeted preparation")
  contains(preparation, "--version heartgold", "targeted preparation")
  contains(preparation, "--require message-bank:219", "targeted preparation")
  contains(reader, READER_DIR, "the reader")
  contains(reader, "--message-text " .. bank, "the reader")
  local exportedPath = reader:match("%-%-output (%S+)")
  Assert.notNil(exportedPath, "the reader receives an output file: " .. reader)
  Assert.isTrue(
    assert(exportedPath):sub(-#"/0219.messages.lua") == "/0219.messages.lua",
    "a message export writes beside the compact bank as 0219.messages.lua, got: " .. tostring(exportedPath)
  )
  -- The helper prefers its project-ignored scratch (.agents/tmp) when writable
  -- and falls back to TMPDIR otherwise: accept either scratch parent while
  -- still proving the export lands in an isolated read-asset directory.
  local exportPath = assert(exportedPath)
  local inTempDir = exportPath:find(env.tempDir .. "/read-asset.", 1, true) ~= nil
  local inProjectScratch = exportPath:find(".agents/tmp/read-asset.", 1, true) ~= nil
  Assert.isTrue(
    inTempDir or inProjectScratch,
    "the export must mention " .. string.format("%q", env.tempDir .. "/read-asset.") .. " or .agents/tmp/read-asset., got:\n" .. tostring(exportPath)
  )
end

-- Removes exactly the scratch root this suite acquired. A test failure is
-- reported by the runner independently, so cleanup only reports its own
-- failure.
local function removeOwnedRoot()
  if owned.root == nil then
    return
  end
  local root = owned.root
  owned.root = nil
  owned.seeded = false
  owned.fakeLove = nil
  Assert.isTrue(
    commandSucceeded(os.execute("rm -rf -- " .. shellQuote(root))),
    "owned scratch cleanup failed: " .. root
  )
end

-- The prepared cache this process runs against: the runner's scoped
-- preparation leaves one snapshot archive under the process's own data home,
-- and a separate reader process must read exactly those members. The proof runs
-- against an owned copy of that archive beside a stale loose generated member
-- whose bytes contradict it, so the bytes the inspector serves show which
-- source it read. The prepared root itself is shared and stays untouched: an
-- older producer's loose files there are neither a fallback nor cleaned up.
function T.the_inspector_serves_members_from_the_prepared_snapshot()
  Assert.notNil(os.getenv("XDG_DATA_HOME"), "the scoped preparation runs against a private data home")
  local versionId = nil
  for _, candidate in ipairs(GameVersion.ORDER) do
    if versionId == nil and GeneratedCacheFixture.isPrepared(candidate) then
      versionId = candidate
    end
  end
  assert(versionId ~= nil, "the runner prepares the selected version's snapshot")
  local preparedReader = GeneratedCacheFixture.reader(versionId)
  local preparedBank = nil
  for _, name in ipairs(preparedReader:getDirectoryItems("data/generated/field/messages/banks")) do
    if name:match("^%d+%.g4msg$") ~= nil then
      preparedBank = "data/generated/field/messages/banks/" .. name
      break
    end
  end
  Assert.notNil(preparedBank, "the prepared snapshot carries the requested message bank")
  local archiveBytes = assert(love.filesystem.read(versionId .. "/cache.zip"))
  local expectedBytes = assert(preparedReader:read(preparedBank))
  local root = ensureRoot()
  local dataHome = root .. "/snapshot-cache"
  local saveDir = dataHome .. "/love/portemon/" .. versionId
  local loosePath = saveDir .. "/" .. preparedBank
  os.execute("mkdir -p -- " .. shellQuote(loosePath:gsub("/[^/]+$", "")))
  writeFile(saveDir .. "/cache.zip", archiveBytes)
  writeFile(loosePath, "stale-loose-bank-bytes")
  local decoded = root .. "/snapshot-bank.g4msg"
  local output, exit = run(readerCommand(dataHome, versionId, {
    "--path",
    shellQuote(preparedBank),
    "--output",
    shellQuote(decoded),
  }))
  Assert.equal(exit, 0, "the inspector reads a prepared snapshot member, got:\n" .. output)
  Assert.equal(readFile(decoded), expectedBytes, "the inspector returns the snapshot member's bytes")
  Assert.isTrue(
    readFile(decoded) ~= "stale-loose-bank-bytes",
    "the inspector answers from the snapshot, never from the stale loose member beside it"
  )
  Assert.equal(
    readFile(loosePath),
    "stale-loose-bank-bytes",
    "reading a snapshot member leaves a loose generated file untouched"
  )
  local listed, listExit =
    run(readerCommand(dataHome, versionId, { "--list", shellQuote("data/generated/field/messages") }))
  Assert.equal(listExit, 0, "the inspector lists the prepared snapshot, got:\n" .. listed)
  Assert.isTrue(
    listed:find(preparedBank, 1, true) ~= nil,
    "the listing reaches the snapshot member path: " .. preparedBank
  )
end

-- A generated root that only carries old loose files is not a cache: the
-- inspector reports the missing snapshot instead of exporting from it.
function T.the_inspector_refuses_a_loose_bank_without_a_snapshot()
  local root = ensureRoot()
  local dataHome = root .. "/loose-cache"
  local saveDir = dataHome .. "/love/portemon"
  local loosePath = saveDir .. "/heartgold/" .. bankPath(EXPORTED_BANK_ID)
  os.execute("mkdir -p -- " .. shellQuote((loosePath:gsub("/[^/]+$", ""))))
  writeFile(loosePath, "legacy-loose-bank-bytes")
  local decoded = root .. "/loose-bank.g4msg"
  local output, exit = run(readerCommand(dataHome, "heartgold", {
    "--path",
    shellQuote(bankPath(EXPORTED_BANK_ID)),
    "--output",
    shellQuote(decoded),
  }))
  Assert.isTrue(exit ~= 0, "a loose generated file is not a readable cache, got:\n" .. output)
  Assert.isNil(readFile(decoded), "a refused read writes no decoded output")
  Assert.equal(readFile(loosePath), "legacy-loose-bank-bytes", "a refused read leaves the loose file untouched")
end

return {
  tests = T,
  afterAll = removeOwnedRoot,
  metadata = { tags = { "messages", "tooling" }, derivedAssets = { "message-bank:219" } },
}
