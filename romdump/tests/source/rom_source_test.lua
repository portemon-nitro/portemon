local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local RomSource = require("romdump.src.source.RomSource")

local fixtureProducerInstance

local function fixtureProducer()
  if fixtureProducerInstance == nil then
    fixtureProducerInstance = require("portemon.runtime").newProducer()
  end
  return fixtureProducerInstance
end

local function fromString(data, name)
  return RomSource.fromString(data, name, fixtureProducer())
end


local NdsRom = require("romdump.src.source.NdsRom")
local ZipBuilder = require("tests.support.ZipBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")
local DumpFixture = require("tests.support.DumpFixture")

-- One valid synthetic cartridge for facade tests that previously used tiny
-- arbitrary strings: native admission requires a real cartridge shape.
local function viewData()
  local data = NdsBuilder.build(DumpFixture.spec())
  return data
end

-- SHA-1("abc") — the canonical test vector.
local ABC_SHA1 = "a9993e364706816aba3e25717850c26c9cd0d89d"

local T = {}

-- A version catalog that recognizes exactly the given member bytes (as
-- DumpFixture does), in the GameVersion shape native admission consumes.
local function versionsForMember(data)
  local sha1 = love.data.hash("sha1", data):gsub(".", function(c)
    return string.format("%02x", string.byte(c))
  end)
  local info = {
    id = "heartgold",
    label = "HeartGold",
    displayName = "Pokemon HeartGold",
    sha1 = sha1,
    gameCode = data:sub(13, 16),
    expectedSize = #data,
  }
  return { VERSIONS = { heartgold = info }, ORDER = { "heartgold" } }
end

local function versionsFor(sha1)
  return {
    VERSIONS = {
      heartgold = {
        id = "heartgold",
        label = "HeartGold",
        displayName = "Pokemon HeartGold",
        sha1 = sha1,
        gameCode = "IPKE",
        expectedSize = 0,
      },
    },
    ORDER = { "heartgold" },
  }
end

-- The mount point RomSource mounts zip archives at (exported by RomSource so
-- a leaked mount is directly observable).

-- Run fn with target[field] temporarily replaced by makePatched(original),
-- restoring the original in all cases so a failed assertion cannot leak the
-- patch into later tests.
local function withPatched(target, field, makePatched, fn)
  local original = target[field]
  target[field] = makePatched(original)
  local ok, err = pcall(fn)
  target[field] = original
  if not ok then
    error(err, 0)
  end
end

-- One atomically acquired scratch directory per invocation holds this case's
-- fixture file. The platform grants exclusivity; no guessed or shared path is
-- used, and only the acquired root is ever removed.
local function shellQuote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function commandSucceeded(status)
  return status == 0 or status == true
end

local function acquireScratchRoot()
  local handle = assert(io.popen("mktemp -d"), "mktemp -d could not start")
  local path = (handle:read("*l") or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local closed = handle:close()
  assert(commandSucceeded(closed), "mktemp -d did not exit successfully")
  assert(path ~= "", "mktemp -d produced no path")
  return path
end

local function removeOwnedRoot(root)
  assert(root ~= "" and root ~= "/", "refusing to remove an unowned path")
  local status = os.execute("rm -rf -- " .. shellQuote(root))
  assert(commandSucceeded(status), "owned scratch cleanup failed: " .. root)
end

-- Runs fn(root) with a fresh owned scratch root, always releasing exactly
-- that root. A body failure keeps its original error; a cleanup failure
-- after a passing body fails the case.
local function withOwnedRoot(fn)
  local root = acquireScratchRoot()
  local ok, err = pcall(fn, root)
  if ok then
    removeOwnedRoot(root)
    return
  end
  pcall(removeOwnedRoot, root)
  error(err, 0)
end

function T.from_string_reports_size_and_name()
  local data = viewData()
  local s = fromString(data, "sample.nds")
  Assert.equal(s:size(), #data)
  Assert.equal(s:displayName(), "sample.nds")
end



function T.sha1_is_lowercase_hex_and_cached()
  local data = viewData()
  local s = fromString(data)
  local first = s:sha1()
  Assert.equal(first:match("^[0-9a-f]+$") ~= nil and #first == 40, true)
  Assert.equal(first, fromString(data):sha1())
  Assert.equal(s:sha1(), first)
end

function T.release_is_idempotent_and_frees_reads()
  local s = fromString(viewData())
  s:release()
  s:release()
  local ok = pcall(function()
    return s:inspect({ kind = "cartridge" })
  end)
  Assert.isFalse(ok, "a released source facade cannot be inspected")
end


-- A body failure after acquisition still releases the owned root, and the
-- original failure -- not cleanup -- is what the case reports.
function T.owned_scratch_cleanup_preserves_the_body_failure()
  local seenRoot = nil
  local err = Assert.throws(function()
    withOwnedRoot(function(root)
      seenRoot = root
      local writer = assert(io.open(root .. "/owned.txt", "w"))
      writer:write("owned")
      assert(writer:close())
      error("injected body failure")
    end)
  end)
  Assert.isTrue(tostring(err):find("injected body failure", 1, true) ~= nil, "the original error must survive")
  assert(seenRoot ~= nil, "the owned root must have been acquired")
  Assert.isNil(io.open(seenRoot .. "/owned.txt", "r"), "the owned root must be released after failure")
end

-- A cleanup failure after a passing body fails the case instead of
-- passing silently. The stranded owned root is released by the case itself
-- so the probe leaves no residue.
function T.owned_scratch_reports_cleanup_failure_after_a_passing_body()
  local realExecute = os.execute
  local failedRoot = nil
  local ok, err = pcall(function()
    local thrown = Assert.throws(function()
      withPatched(os, "execute", function()
        return function(command)
          failedRoot = command:match("^rm %-rf %-%- '(.*)'$")
          return false
        end
      end, function()
        withOwnedRoot(function(root)
          local writer = assert(io.open(root .. "/owned.txt", "w"))
          writer:write("owned")
          assert(writer:close())
        end)
      end)
    end)
    Assert.isTrue(tostring(thrown):find("owned scratch cleanup failed", 1, true) ~= nil, "cleanup failure must surface")
  end)
  if failedRoot ~= nil then
    realExecute("rm -rf -- '" .. failedRoot:gsub("'", "'\\''") .. "'")
  end
  if not ok then
    error(err, 0)
  end
end

-- A failed acquisition never invokes the body and never removes anything.
function T.owned_scratch_acquisition_failure_removes_nothing()
  local removed = {}
  withPatched(os, "execute", function(original)
    return function(command)
      removed[#removed + 1] = command
      return original(command)
    end
  end, function()
    withPatched(io, "popen", function()
      return function()
        return nil, "injected mktemp failure"
      end
    end, function()
      local err = Assert.throws(function()
        withOwnedRoot(function()
          error("the body must never run without a root")
        end)
      end)
      Assert.isTrue(tostring(err):find("mktemp", 1, true) ~= nil, "acquisition must fail loudly")
    end)
  end)
  Assert.equal(#removed, 0, "a failed acquisition must not remove anything")
end

function T.from_path_missing_returns_nil_err()
  local s, err = RomSource.fromPath("/no/such/file.nds", fixtureProducer())
  Assert.isNil(s)
  Assert.notNil(err)
end

-- Walks a zip (including nested dirs), skips non-.nds junk, and returns the
-- compatible ROM's bytes.
function T.from_zip_finds_compatible_nds()
  local nds = NdsBuilder.build(DumpFixture.spec())
  local sha1 = fromString(nds):sha1()
  local zip = ZipBuilder.build({
    { name = "Vimm's Lair.txt", data = "junk" },
    { name = "roms/Pokemon - HeartGold (USA).nds", data = nds },
  })
  local s, err = RomSource.fromZipData(zip, "rom.zip", fixtureProducer(), versionsForMember(nds))
  Assert.notNil(s, err and tostring(err))
  assert(s)
  Assert.equal(s:size(), #nds)
  Assert.equal(s:sha1(), sha1)
  Assert.equal(s:size(), #nds, "zip-extracted bytes must match the .nds size")
end

-- When several .nds are present, the SHA-1-supported one wins.
function T.from_zip_prefers_supported_nds()
  local good = NdsBuilder.build(DumpFixture.spec())
  local goodSha = fromString(good):sha1()
  local zip = ZipBuilder.build({
    { name = "patched.nds", data = "not a real rom" },
    { name = "good.nds", data = good },
  })
  local s = assert(RomSource.fromZipData(zip, "rom.zip", fixtureProducer(), versionsForMember(good)))
  Assert.equal(s:sha1(), goodSha)
end

-- No .nds inside → a structured error, not a crash.
function T.from_zip_without_nds_errors()
  local zip = ZipBuilder.build({ { name = "a.txt", data = "x" }, { name = "b.sav", data = "y" } })
  local s, err = RomSource.fromZipData(zip, "rom.zip", fixtureProducer(), versionsFor("none"))
  Assert.isNil(s)
  Assert.notNil(err, "an archive with no recognizable cartridge must fail admission")
end

-- A single unsupported .nds is still returned so NdsRom.open can report its hash.

-- Dropped files arrive as LÖVE File objects; verify the wiring against a stub.

-- A failed read of the dropped file is a structured read error, not an assert
-- from constructing a source with nil bytes.
function T.from_dropped_file_read_failure_returns_structured_error()
  local stub = {
    open = function()
      return true
    end,
    read = function()
      return nil
    end,
    close = function()
      return true
    end,
    getFilename = function()
      return "dropped.nds"
    end,
  }
  local s, err = RomSource.fromDroppedFile(stub, fixtureProducer())
  Assert.isNil(s)
  Assert.equal(assert(err).code, "ROM_READ_FAILED")
end

-- read() requires finite integer offsets and lengths: fractions, NaN,
-- infinities, negatives, and out-of-range values all return a structured read
-- error instead of reaching string.sub.

-- Scanning stops at the first supported candidate: entries after it are never
-- read, so a poisoned later entry cannot fail an import that already matched.
-- (love.filesystem lists zip entries in its own deterministic order; for this
-- exact name pair "good.nds" is listed before "poison.nds".)

-- Only the candidates up to the first supported match are read at all; the
-- rest of the archive is never pulled into memory. ("good.nds" is listed
-- first among these names, so exactly one .nds is read.)

-- Unsupported candidates are released as they are replaced; at most the
-- current candidate and the first fallback are retained.

-- A view over one immutable shared buffer must present exactly the same
-- identity, size, and slice bytes as a string view over identical bytes, and
-- must hand back the borrowed buffer itself instead of a copy.

local function sharedTestBytes()
  return NdsBuilder.build(DumpFixture.spec())
end



-- Releasing one borrowed view must never release the shared buffer: a peer
-- view over the same buffer keeps reading, while the released view reports
-- the release and no longer hands out the buffer.

local function requireOrigin()
  local probe = fromString(viewData())
  Assert.isTrue(
    type(probe.origin) == "function",
    "expected every source to describe its container without inventing a location"
  )
end

function T.origin_describes_memory_views_without_inventing_a_location()
  requireOrigin()
  local data = viewData()
  local stringOrigin = fromString(data, "label.nds"):origin()
  Assert.equal(stringOrigin.kind, "nds")
  Assert.isTrue(stringOrigin.path == false, "a string view has no durable location")
  Assert.isTrue(stringOrigin.zipEntry == false, "a string view has no archive member")
  Assert.equal(stringOrigin.displayName, "label.nds")
end


function T.size_and_identity_survive_release_when_cached()
  local data = viewData()
  local view = fromString(data, "rom.nds")
  local sha1 = view:sha1()
  view:release()
  view:release()
  Assert.equal(view:size(), #data, "a released view keeps its size")
  Assert.equal(view:sha1(), sha1, "a released view keeps its cached identity")
  local ok = pcall(function()
    return view:inspect({ kind = "cartridge" })
  end)
  Assert.isFalse(ok, "a released view must not be inspected")
end



function T.zip_origin_names_a_relative_member()
  requireOrigin()
  local good = NdsBuilder.build(DumpFixture.spec())
  local zip = ZipBuilder.build({ { name = "roms/good.nds", data = good } })
  local view = assert(RomSource.fromZipData(zip, "rom.zip", fixtureProducer(), versionsForMember(good)))
  local origin = view:origin()
  Assert.equal(origin.kind, "zip")
  Assert.isTrue(origin.path == false, "an in-memory archive has no durable location")
  Assert.isTrue(origin.zipEntry:sub(1, 1) ~= "/", "the member must stay a relative path")
  Assert.isTrue(origin.zipEntry:match("%.nds$") ~= nil, "the member must name the selected ROM")
  Assert.equal(origin.displayName, "rom.zip")
end
-- only the winning source survives the scan. ("a1.nds" lists before
-- "good.nds" for these names, so the unsupported candidate becomes the
-- fallback before the match.)

-- A saved archive location always reopens its recorded member: the bound
-- entry is served regardless of archive order, a removed entry fails instead
-- of substituting another game, unsafe names never reach the reader, and an
-- exact-member option on a bare cartridge is rejected. Failures leave no
-- mount behind, and the option-less scan keeps its current behavior.
function T.bound_zip_member_reopens_exactly_without_fallback_or_leak()
  local specA = DumpFixture.spec()
  local specB = DumpFixture.spec()
  specB.overlays9 = { "OVERLAY0-DATB" }
  local bytesA = NdsBuilder.build(specA)
  local bytesB = NdsBuilder.build(specB)
  Assert.equal(#bytesA, #bytesB, "the variants must share a size")
  Assert.isTrue(bytesA ~= bytesB, "the variants must differ")
  local shaA = fromString(bytesA):sha1()
  local shaB = fromString(bytesB):sha1()
  local infoA = { id = "variant-a", label = "variant-a", displayName = "variant-a", sha1 = shaA, gameCode = "IPKE", expectedSize = #bytesA }
  local infoB = { id = "variant-b", label = "variant-b", displayName = "variant-b", sha1 = shaB, gameCode = "IPKE", expectedSize = #bytesB }
  local catalog = {
    {
      id = "variant-a",
      label = "variant-a",
      displayName = "variant-a",
      sha1 = shaA,
      gameCode = "IPKE",
      expectedSize = #bytesA,
    },
    {
      id = "variant-b",
      label = "variant-b",
      displayName = "variant-b",
      sha1 = shaB,
      gameCode = "IPKE",
      expectedSize = #bytesB,
    },
  }
  local versions = {
    forSha1 = function(hash)
      if hash == shaA then
        return infoA
      end
      if hash == shaB then
        return infoB
      end
      return nil
    end,
    forGameCode = function()
      return nil
    end,
  }
  local zipBytes = ZipBuilder.build({
    { name = "a_first.nds", data = bytesA },
    { name = "z_second.nds", data = bytesB },
  })

  local exactB = assert(RomSource.fromString(zipBytes, "game.zip", fixtureProducer(), catalog, "z_second.nds"))
  local ok, err = pcall(function()
    Assert.equal(exactB:sha1(), shaB, "the bound member must serve its own bytes, not archive order")
    local origin = exactB:origin()
    Assert.equal(origin.kind, "zip")
    Assert.equal(origin.zipEntry, "z_second.nds")
    local rom, romErr = NdsRom.open(exactB, versions)
    Assert.notNil(rom, romErr and tostring(romErr))
    assert(rom, "the bound member must validate")
    Assert.equal(rom:versionInfo().sha1, shaB)
  end)
  exactB:release()
  if not ok then
    error(err, 0)
  end

  local exactA = assert(RomSource.fromString(zipBytes, "game.zip", fixtureProducer(), catalog, "a_first.nds"))
  local okA, errA = pcall(function()
    Assert.equal(exactA:sha1(), shaA, "each bound member must serve its own bytes")
  end)
  exactA:release()
  if not okA then
    error(errA, 0)
  end

  local missing, missingErr = RomSource.fromString(zipBytes, "game.zip", fixtureProducer(), catalog, "gone.nds")
  Assert.isNil(missing, "a removed member must not fall back to another entry")
  Assert.isTrue(Errors.is(missingErr), "a removed member must report a typed error")

  local unsafe = { "../evil.nds", "a/../b.nds", "a/./b.nds", "/abs/member.nds", "C:/win.nds", "a\\b.nds" }
  for _, member in ipairs(unsafe) do
    local rejected, rejectErr = RomSource.fromString(zipBytes, "game.zip", fixtureProducer(), catalog, member)
    Assert.isNil(rejected, "an unsafe member must never open: " .. member)
    Assert.isTrue(Errors.is(rejectErr), "an unsafe member must report a typed error: " .. member)
  end

  local badBare, badBareErr = RomSource.fromString(bytesA, "bare.nds", fixtureProducer(), catalog, "x.nds")
  Assert.isNil(badBare, "an exact member on a bare cartridge must be rejected")
  Assert.isTrue(Errors.is(badBareErr), "a bare-cartridge member option must report a typed error")

  local legacy = assert(RomSource.fromString(zipBytes, "game.zip", fixtureProducer(), catalog))
  local legacySha = legacy:sha1()
  legacy:release()
  Assert.isTrue(legacySha == shaA or legacySha == shaB, "the option-less scan still returns a member")
end

-- An exact member that names a directory or carries an embedded NUL never
-- opens, and a malformed archive fails the same way with or without the
-- option. Every failure leaves no mount behind.
function T.exact_member_rejects_directories_embedded_nul_and_malformed_archives()
  local zipBytes = ZipBuilder.build({ { name = "roms/game.nds", data = "unsupported bytes" } })

  local asDir, dirErr = RomSource.fromString(zipBytes, "game.zip", fixtureProducer(), nil, "roms")
  Assert.isNil(asDir, "an exact member naming a directory must not open")
  Assert.isTrue(Errors.is(dirErr), "a directory member must report a typed error")

  local nul, nulErr = RomSource.fromString(zipBytes, "game.zip", fixtureProducer(), nil, "a\0b.nds")
  Assert.isNil(nul, "an exact member with an embedded NUL must not open")
  Assert.isTrue(Errors.is(nulErr), "an embedded NUL must report a typed error")

  local badExact, badExactErr = RomSource.fromString("not a zip at all", "bad.zip", fixtureProducer(), nil, "game.nds")
  Assert.isNil(badExact, "a malformed archive must not open with an exact member")
  Assert.isTrue(Errors.is(badExactErr), "a malformed archive must report a typed error")
  local badScan, badScanErr = RomSource.fromString("not a zip at all", "bad.zip", fixtureProducer())
  Assert.isNil(badScan, "a malformed archive must not open on the option-less scan either")
  Assert.isTrue(Errors.is(badScanErr), "a malformed archive scan must report a typed error")
end

-- The shared test-only ROM adapter resolves an explicit --rom-source flag
-- when present and otherwise reopens the previously registered exact
-- original path/member, always checking the requested canonical identity
-- before handing out a reader. The adapter owns the opened source until it
-- returns; every failure releases it exactly once and never consults a
-- second source after an explicit choice failed.
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local GameVersion = require("romdump.src.source.GameVersion")
local RomBinding = require("romdump.src.source.RomBinding")
local RomFs = require("romdump.src.source.RomFs")
local RomSourcePath = require("tests.rom.support.RomSourcePath")

-- Run fn with _G.arg replaced, restoring it even when fn fails.
local function withArgValue(argValue, fn)
  local saved = _G.arg
  _G.arg = argValue
  local ok, err = pcall(fn)
  _G.arg = saved
  if not ok then
    error(err, 0)
  end
end

-- Catalogue one synthetic cartridge under versionId for the duration of fn.
local function withTestVersion(versionId, info, fn)
  local saved = GameVersion.VERSIONS[versionId]
  GameVersion.VERSIONS[versionId] = {
    id = versionId,
    label = "Synthetic",
    displayName = "Synthetic Cartridge",
    sha1 = info.sha1,
    gameCode = info.gameCode,
    expectedSize = info.expectedSize,
  }
  local ok, err = pcall(fn)
  GameVersion.VERSIONS[versionId] = saved
  if not ok then
    error(err, 0)
  end
end

-- Route CacheFs.forVersion(versionId) at the fake backend for fn.
local function withRoutedVersionCache(versionId, backend, fn)
  local realForVersion = CacheFs.forVersion
  CacheFs.forVersion = function(id, backendOverride)
    if id == versionId then
      return realForVersion(id, backend)
    end
    return realForVersion(id, backendOverride)
  end
  local ok, err = pcall(fn)
  CacheFs.forVersion = realForVersion
  if not ok then
    error(err, 0)
  end
end

local function synthCartridgeBytes(gameCode, overlayPayload)
  return NdsBuilder.build({
    gameCode = gameCode,
    title = "SYNTH",
    overlays9 = { overlayPayload },
    unmapped = { "UNMAPPED-DATA" },
    tree = { files = { { name = "root.bin", content = "ROOT" } }, dirs = {} },
  })
end

local function writeHostFile(path, bytes)
  local writer = assert(io.open(path, "wb"))
  writer:write(bytes)
  assert(writer:close())
end

local function recordTestBinding(versionId, backend, data, descriptor)
  local cache = CacheFs.forVersion(versionId, backend)
  local rom = assert(NdsRom.open(fromString(data)))
  local recorded, recordErr = RomBinding.record(cache, rom, descriptor)
  Assert.isTrue(recorded, "setup registration failed: " .. tostring(recordErr))
end

local function mentionsVersion(err, versionId)
  return tostring(err):find(versionId, 1, true) ~= nil
end

-- A previously registered bare cartridge reopens with no explicit flag and
-- validates against the requested canonical identity.
function T.implicit_registered_bare_cartridge_reopens_without_an_explicit_flag()
  withOwnedRoot(function(root)
    local versionId = "synthseeded01"
    local gameCode = "IXD1"
    local data = synthCartridgeBytes(gameCode, "OVERLAY0-DATAA")
    local sha1 = fromString(data):sha1()
    withTestVersion(versionId, { sha1 = sha1, gameCode = gameCode, expectedSize = #data }, function()
      local backend = FakeCache.new()
      local romPath = root .. "/game.nds"
      writeHostFile(romPath, data)
      recordTestBinding(versionId, backend, data, {
        kind = "nds",
        path = romPath,
        displayName = "game.nds",
        zipEntry = false,
      })
      withRoutedVersionCache(versionId, backend, function()
        withArgValue({}, function()
          local romFs, source = RomSourcePath.openReader(versionId)
          Assert.notNil(romFs, "the registered cartridge must reopen: " .. tostring(source))
          assert(romFs)
          assert(source)
          local ok, err = pcall(function()
            Assert.equal(romFs:version(), versionId)
            Assert.equal(source:sha1(), sha1)
          end)
          romFs:close()
          source:release()
          if not ok then
            error(err, 0)
          end
        end)
      end)
    end)
  end)
end

-- A registered archive member wins over archive order, including after the
-- archive is rewritten with its members in the opposite order.
function T.implicit_registered_archive_serves_the_recorded_member_regardless_of_order()
  withOwnedRoot(function(root)
    local versionId = "synthseeded02"
    local gameCode = "IXD2"
    local bytesA = synthCartridgeBytes(gameCode, "OVERLAY0-DATAA")
    local bytesB = synthCartridgeBytes(gameCode, "OVERLAY0-DATAB")
    Assert.isTrue(bytesA ~= bytesB, "the members must differ")
    Assert.equal(#bytesA, #bytesB, "the members must share a size")
    local shaB = fromString(bytesB):sha1()
    withTestVersion(versionId, { sha1 = shaB, gameCode = gameCode, expectedSize = #bytesB }, function()
      local backend = FakeCache.new()
      local zipPath = root .. "/game.zip"
      writeHostFile(
        zipPath,
        ZipBuilder.build({
          { name = "a_first.nds", data = bytesA },
          { name = "z_second.nds", data = bytesB },
        })
      )
      recordTestBinding(versionId, backend, bytesB, {
        kind = "zip",
        path = zipPath,
        displayName = "game.zip",
        zipEntry = "z_second.nds",
      })
      withRoutedVersionCache(versionId, backend, function()
        withArgValue({}, function()
          local romFs, source = RomSourcePath.openReader(versionId)
          Assert.notNil(romFs, "the recorded member must open: " .. tostring(source))
          assert(romFs)
          assert(source)
          Assert.equal(source:sha1(), shaB, "the recorded member must win over archive order")
          romFs:close()
          source:release()
          writeHostFile(
            zipPath,
            ZipBuilder.build({
              { name = "z_second.nds", data = bytesB },
              { name = "a_first.nds", data = bytesA },
            })
          )
          local reorderedFs, reorderedSource = RomSourcePath.openReader(versionId)
          Assert.notNil(reorderedFs, "reordering must not change the member: " .. tostring(reorderedSource))
          assert(reorderedFs)
          assert(reorderedSource)
          local ok, err = pcall(function()
            Assert.equal(reorderedSource:sha1(), shaB, "the recorded member must survive reordering")
          end)
          reorderedFs:close()
          reorderedSource:release()
          if not ok then
            error(err, 0)
          end
        end)
      end)
    end)
  end)
end

-- An explicit wrong cartridge fails before the reader opens, releases once,
-- and leaves the good registration untouched: no fallback may rescue it.
function T.explicit_wrong_cartridge_fails_before_the_reader_opens_without_fallback()
  withOwnedRoot(function(root)
    local versionId = "synthseeded03"
    local gameCode = "IXD3"
    local good = synthCartridgeBytes(gameCode, "OVERLAY0-DATAA")
    local wrong = synthCartridgeBytes(gameCode, "OVERLAY0-DATAW")
    Assert.equal(#good, #wrong, "the variants must share a size")
    local shaGood = fromString(good):sha1()
    withTestVersion(versionId, { sha1 = shaGood, gameCode = gameCode, expectedSize = #good }, function()
      local backend = FakeCache.new()
      local goodPath = root .. "/good.nds"
      local wrongPath = root .. "/wrong.nds"
      writeHostFile(goodPath, good)
      writeHostFile(wrongPath, wrong)
      recordTestBinding(versionId, backend, good, {
        kind = "nds",
        path = goodPath,
        displayName = "good.nds",
        zipEntry = false,
      })
      withRoutedVersionCache(versionId, backend, function()
        local readerOpens = 0
        withPatched(RomFs, "open", function(original)
          return function(...)
            readerOpens = readerOpens + 1
            return original(...)
          end
        end, function()
          withArgValue({ "--rom-source", wrongPath }, function()
            local romFs, cause = RomSourcePath.openReader(versionId)
            Assert.isNil(romFs, "an explicit wrong cartridge must not open")
            Assert.notNil(cause, "an explicit wrong cartridge must report its cause")
            Assert.equal(readerOpens, 0, "an identity mismatch must fail before the reader opens")
          end)
        end)
        local binding = assert(RomBinding.read(CacheFs.forVersion(versionId, backend), versionId))
        Assert.equal(binding.path, goodPath, "the good registration must survive an explicit mismatch")
      end)
    end)
  end)
end

-- Once the recorded member is gone, reopening fails instead of serving a
-- different entry, and no archive mount leaks.
function T.removed_bound_member_fails_without_serving_a_different_entry()
  withOwnedRoot(function(root)
    local versionId = "synthseeded04"
    local gameCode = "IXD4"
    local bytesA = synthCartridgeBytes(gameCode, "OVERLAY0-DATAA")
    local bytesB = synthCartridgeBytes(gameCode, "OVERLAY0-DATAB")
    local shaB = fromString(bytesB):sha1()
    withTestVersion(versionId, { sha1 = shaB, gameCode = gameCode, expectedSize = #bytesB }, function()
      local backend = FakeCache.new()
      local zipPath = root .. "/game.zip"
      writeHostFile(
        zipPath,
        ZipBuilder.build({
          { name = "a_first.nds", data = bytesA },
          { name = "z_second.nds", data = bytesB },
        })
      )
      recordTestBinding(versionId, backend, bytesB, {
        kind = "zip",
        path = zipPath,
        displayName = "game.zip",
        zipEntry = "z_second.nds",
      })
      withRoutedVersionCache(versionId, backend, function()
        withArgValue({}, function()
          local romFs, source = RomSourcePath.openReader(versionId)
          Assert.notNil(romFs, "the recorded member must open before removal: " .. tostring(source))
          assert(romFs)
          assert(source)
          romFs:close()
          source:release()
          writeHostFile(
            zipPath,
            ZipBuilder.build({
              { name = "a_first.nds", data = bytesA },
            })
          )
          local goneFs, goneErr = RomSourcePath.openReader(versionId)
          Assert.isNil(goneFs, "a removed member must not fall back to another entry")
          Assert.notNil(goneErr, "a removed member must report its cause")
        end)
      end)
    end)
  end)
end

-- An unreopenable drop and a missing registration both fail with the
-- requested version in the cause instead of opening anything.
function T.unreopenable_and_missing_registrations_fail_with_version_context()
  local ephemeralId = "synthseeded05"
  local ephemeralCode = "IXD5"
  local ephemeralData = synthCartridgeBytes(ephemeralCode, "OVERLAY0-DATAA")
  local ephemeralSha = fromString(ephemeralData):sha1()
  withTestVersion(
    ephemeralId,
    { sha1 = ephemeralSha, gameCode = ephemeralCode, expectedSize = #ephemeralData },
    function()
      local backend = FakeCache.new()
      recordTestBinding(ephemeralId, backend, ephemeralData, {
        kind = "nds",
        path = false,
        displayName = "dropped.nds",
        zipEntry = false,
      })
      withRoutedVersionCache(ephemeralId, backend, function()
        withArgValue({}, function()
          local romFs, cause = RomSourcePath.openReader(ephemeralId)
          Assert.isNil(romFs, "an unreopenable drop must not open after restart")
          Assert.notNil(cause, "an unreopenable drop must report its cause")
          Assert.isTrue(
            mentionsVersion(cause, ephemeralId),
            "the cause must name the requested version, got: " .. tostring(cause)
          )
        end)
      end)
    end
  )
  local missingId = "synthseeded06"
  local missingCode = "IXD6"
  local missingData = synthCartridgeBytes(missingCode, "OVERLAY0-DATAA")
  local missingSha = fromString(missingData):sha1()
  withTestVersion(missingId, { sha1 = missingSha, gameCode = missingCode, expectedSize = #missingData }, function()
    withRoutedVersionCache(missingId, FakeCache.new(), function()
      withArgValue({}, function()
        local romFs, cause = RomSourcePath.openReader(missingId)
        Assert.isNil(romFs, "a missing registration must not open")
        Assert.notNil(cause, "a missing registration must report its cause")
        Assert.isTrue(
          mentionsVersion(cause, missingId),
          "the cause must name the requested version, got: " .. tostring(cause)
        )
      end)
    end)
  end)
end

-- The flag lookup stays a pure explicit-argument scan: registrations never
-- answer it.
function T.flag_lookup_reports_only_the_explicit_argument()
  withArgValue({ "--rom-source", "/tmp/explicit.nds" }, function()
    Assert.equal(RomSourcePath.find(), "/tmp/explicit.nds")
  end)
  withArgValue({}, function()
    Assert.isNil(RomSourcePath.find())
  end)
  withArgValue({ "--filter", "rom_source" }, function()
    Assert.isNil(RomSourcePath.find())
  end)
  local saved = _G.arg
  _G.arg = nil
  local ok, err = pcall(function()
    Assert.isNil(RomSourcePath.find())
  end)
  _G.arg = saved
  if not ok then
    error(err, 0)
  end
end

-- Managed archives open one exact physical save-relative member into shared
-- Data. The mount is only a read window: every success and failure unmounts
-- before returning, and the returned bytes outlive that window.


return { tests = T }
