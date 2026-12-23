-- Runner probe and targeted-preparation contracts: the ROM probe reports
-- canonical version identity without importing or building, preparation
-- without a ready dump attempts the work and fails cold, rebuilds outside
-- the requested scope are rejected before any work, and genuine failures
-- exit nonzero.
-- Source and builder modules are faked through package.loaded; requirement
-- validation below uses the real execution owner without touching the host.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local RomImporter = require("romdump.src.source.RomImporter")
local Runner = require("romdump.src.cli.Runner")

local T = {}
local realPrint
local capturedOutput

local function captureOutput()
  realPrint = print
  capturedOutput = {}
  _G.print = function(...)
    local parts = {}
    for index = 1, select("#", ...) do
      parts[index] = tostring(select(index, ...))
    end
    capturedOutput[#capturedOutput + 1] = table.concat(parts, "\t")
  end
end

local function restoreOutput()
  _G.print = realPrint
  realPrint = nil
  capturedOutput = nil
end

local function withRunnerHarness(fn)
  local realQuit = love.event.quit
  local realOpts, realImporter = Runner.opts, Runner.importer
  local realIsReady = RomImporter.isReady
  local saved = {
    RomSource = package.loaded["romdump.src.source.RomSource"],
    NdsRom = package.loaded["romdump.src.source.NdsRom"],
    RomFs = package.loaded["romdump.src.source.RomFs"],
    CacheBuilder = package.loaded["romdump.src.CacheBuilder"],
    ProducerFingerprint = package.loaded["romdump.src.ProducerFingerprint"],
  }
  local exitCode
  love.event.quit = function(code)
    exitCode = code
  end
  local function quitCode()
    return exitCode
  end
  local ok, result = pcall(fn, quitCode)
  love.event.quit = realQuit
  Runner.opts, Runner.importer = realOpts, realImporter
  RomImporter.isReady = realIsReady
  package.loaded["romdump.src.source.RomSource"] = saved.RomSource
  package.loaded["romdump.src.source.NdsRom"] = saved.NdsRom
  package.loaded["romdump.src.source.RomFs"] = saved.RomFs
  package.loaded["romdump.src.CacheBuilder"] = saved.CacheBuilder
  package.loaded["romdump.src.ProducerFingerprint"] = saved.ProducerFingerprint
  if not ok then
    error(result, 0)
  end
  return result
end

local function fakeSource(released)
  return {
    sha1 = function()
      return string.rep("a", 40)
    end,
    release = function()
      released.released = true
    end,
  }
end

function T.probe_reports_version_identity_and_releases_the_source()
  local released = {}
  withRunnerHarness(function(quitCode)
    package.loaded["romdump.src.ProducerFingerprint"] = {
      current = function(_, info)
        return {
          luaDigest = "d" .. string.rep("1", 64),
          assetContractSourceDigest = info.assetContractSourceDigest,
        }
      end,
    }

    package.loaded["romdump.src.source.RomSource"] = {
      fromPath = function(path)
        Assert.equal(path, "/tmp/hg.nds")
        return fakeSource(released)
      end,
    }
    package.loaded["romdump.src.source.NdsRom"] = {
      open = function()
        return {
          versionInfo = function()
            return { id = "heartgold" }
          end,
          release = function()
            released.released = true
          end,
        }
      end,
    }
    capturedOutput = {}
    Runner.load({ command = "probe-rom", romPath = "/tmp/hg.nds" })
    Assert.equal(quitCode(), 0)
    Assert.deepEqual(capturedOutput, { "version=heartgold", "rom_sha1=" .. string.rep("a", 40) })
    Assert.isTrue(released.released, "the probe releases the source on every path")
    Assert.isNil(Runner.importer, "the probe never starts an import")
  end)
end

function T.probe_with_unsupported_rom_fails_without_importing()
  local released = {}
  withRunnerHarness(function(quitCode)
    package.loaded["romdump.src.ProducerFingerprint"] = {
      current = function(_, info)
        return {
          luaDigest = "d" .. string.rep("1", 64),
          assetContractSourceDigest = info.assetContractSourceDigest,
        }
      end,
    }

    package.loaded["romdump.src.source.RomSource"] = {
      fromPath = function()
        return fakeSource(released)
      end,
    }
    package.loaded["romdump.src.source.NdsRom"] = {
      open = function()
        return nil, Errors.new("NDS_UNKNOWN_ROM", "no supported version matches", {})
      end,
    }
    capturedOutput = {}
    Runner.load({ command = "probe-rom", romPath = "/tmp/unknown.nds" })
    Assert.equal(quitCode(), 1, "an unsupported ROM is a validation failure, not a usage fault")
    Assert.isTrue(released.released, "a rejected probe still releases the source")
    Assert.isNil(Runner.importer, "a rejected probe never starts an import")
  end)
end

function T.prepare_without_a_ready_dump_attempts_cold_work_and_fails()
  withRunnerHarness(function(quitCode)
    package.loaded["romdump.src.ProducerFingerprint"] = {
      current = function(_, info)
        return {
          luaDigest = "d" .. string.rep("1", 64),
          assetContractSourceDigest = info.assetContractSourceDigest,
        }
      end,
    }
    local built = false
    package.loaded["romdump.src.CacheBuilder"] = {
      prepareVersion = function(_version, options)
        built = true
        Assert.notNil(options.producer, "cold preparation still receives the invocation producer")
        return nil, Errors.new("CACHE_PREPARATION_FAILED", "source is required for the requested work", {})
      end,
    }
    Runner.load({ command = "prepare-cache", version = "heartgold", requirements = { "map:7" }, rebuild = {} })
    Assert.equal(quitCode(), 1, "cold work without a source is a preparation failure, not a usage fault")
    Assert.isTrue(built, "warm-first preparation reaches the builder before any source verdict")
  end)
end

function T.prepare_delegates_scope_and_reports_requested_readiness()
  withRunnerHarness(function(quitCode)
    RomImporter.isReady = function(version)
      Assert.equal(version, "heartgold")
      return true
    end
    -- The prepare path resolves identity from the canonical version
    -- catalog and must never open the ROM: zero source opens means zero
    -- handles to leak, so any open is a loud failure here.
    local function noSourceOpen()
      error("the source-free prepare path must not open the ROM", 0)
    end
    package.loaded["romdump.src.source.RomFs"] = { open = noSourceOpen }
    package.loaded["romdump.src.source.RomSource"] = { fromPath = noSourceOpen }
    package.loaded["romdump.src.source.NdsRom"] = { open = noSourceOpen }
    package.loaded["romdump.src.ProducerFingerprint"] = {
      current = function(_, info)
        return {
          luaDigest = "d" .. string.rep("1", 64),
          assetContractSourceDigest = info.assetContractSourceDigest,
        }
      end,
    }
    local received
    package.loaded["romdump.src.CacheBuilder"] = {
      prepareVersion = function(version, options)
        received = { version = version, options = options }
        return {
          complete = false,
          requestedReady = true,
          exclusions = {},
          failures = {},
          counts = { planned = 1, successful = 1, failed = 0, cancelled = 0, excluded = 0 },
        }
      end,
    }
    capturedOutput = {}
    Runner.load({
      command = "prepare-cache",
      version = "heartgold",
      requirements = { "map:7" },
      rebuild = {},
      dev = true,
    })
    Assert.equal(quitCode(), 0, "a prepared targeted scope succeeds without attesting completeness")
    -- No source handle was opened above, so there is none to close: the
    -- absence of any probe open is the leak discipline on this path.
    Assert.equal(received.version, "heartgold")
    Assert.deepEqual(received.options.requirements, { "map:7" })
    Assert.isTrue(received.options.dev, "the development flag reaches preparation")
    Assert.isTrue(capturedOutput[1]:find("complete=false", 1, true) ~= nil, capturedOutput[1])
  end)
end

function T.prepare_rejects_rebuild_outside_the_requested_scope()
  withRunnerHarness(function(quitCode)
    RomImporter.isReady = function()
      return true
    end
    local built = false
    package.loaded["romdump.src.CacheBuilder"] = {
      prepareVersion = function()
        built = true
      end,
    }
    Runner.load({
      command = "prepare-cache",
      version = "heartgold",
      requirements = { "map:7" },
      rebuild = { "map:9" },
      dev = true,
    })
    Assert.equal(quitCode(), 2, "a rebuild outside the requested scope is a usage fault")
    Assert.isFalse(built, "a usage fault starts no preparation")
  end)
end

function T.prepare_failure_exits_nonzero()
  withRunnerHarness(function(quitCode)
    RomImporter.isReady = function()
      return true
    end
    package.loaded["romdump.src.source.RomFs"] = {
      open = function()
        return {
          metadata = function()
            return { sha1 = string.rep("b", 40) }
          end,
          close = function() end,
        }
      end,
    }
    package.loaded["romdump.src.ProducerFingerprint"] = {
      current = function(_, info)
        return {
          luaDigest = "d" .. string.rep("1", 64),
          assetContractSourceDigest = info.assetContractSourceDigest,
        }
      end,
    }
    package.loaded["romdump.src.CacheBuilder"] = {
      prepareVersion = function()
        return nil, Errors.new("CACHE_PREPARATION_FAILED", "cache preparation failed", {})
      end,
    }
    Runner.load({
      command = "prepare-cache",
      version = "heartgold",
      requirements = { "map:7" },
      rebuild = {},
      dev = true,
    })
    Assert.equal(quitCode(), 1, "a genuine preparation failure exits nonzero")
  end)
end

-- Explicit rebuilds require development mode, enforced before any session.
function T.rebuild_without_development_mode_fails()
  local saved = package.loaded["romdump.src.CacheBuilder"]
  package.loaded["romdump.src.CacheBuilder"] = nil
  local CacheBuilder = require("romdump.src.CacheBuilder")
  local report, err = CacheBuilder.prepareVersion("heartgold", {
    producer = {},
    receipt = {
      luaDigest = "d" .. string.rep("1", 64),
      assetContractSourceDigest = string.rep("0", 64),
    },
    requirements = { "map:7" },
    rebuild = { "map:7" },
    log = function() end,
  })
  package.loaded["romdump.src.CacheBuilder"] = saved
  Assert.isNil(report)
  Assert.notNil(err)
end

-- The execution owner's request grammar accepts closed scopes and canonical
-- jobs and rejects everything else before any cache state is touched.
function T.request_grammar_matches_the_command_boundary()
  local saved = package.loaded["romdump.src.CacheBuilder"]
  package.loaded["romdump.src.CacheBuilder"] = nil
  local CacheBuilder = require("romdump.src.CacheBuilder")
  local bootstrap = assert(CacheBuilder.parseRequirement("bootstrap"))
  Assert.equal(bootstrap.scope, "bootstrap")
  local complete = assert(CacheBuilder.parseRequirement("complete"))
  Assert.equal(complete.scope, "complete")
  local job = assert(CacheBuilder.parseRequirement("map:7"))
  Assert.equal(job.jobKey, "map:7")
  local cell = assert(CacheBuilder.parseRequirement("field-cell:3-11"))
  Assert.equal(cell.jobKey, "field-cell:3-11")
  for _, text in ipairs({
    "fused:7",
    "maps/7/complete",
    "plan.lua",
    "map: 7",
    "map:7 ",
    "map:-7",
    "map:",
    ":7",
    "",
    "field-core",
  }) do
    local parsed, _ = CacheBuilder.parseRequirement(text)
    Assert.isNil(parsed, "malformed requirement must fail: " .. text)
  end
  package.loaded["romdump.src.CacheBuilder"] = saved
end

-- A read-only cache check must fail rather than pass on an empty or
-- foreign store, and it must mutate nothing: with no matching snapshot
-- facts for the current identity the audit names its failure and exits
-- nonzero, and the snapshot bytes are unchanged afterwards.
function T.check_rejects_a_foreign_generation_without_mutation()
  withRunnerHarness(function(quitCode)
    RomImporter.isReady = function(versionId)
      return versionId == "heartgold"
    end
    package.loaded["romdump.src.ProducerFingerprint"] = {
      current = function(_, info)
        return {
          luaDigest = "d" .. string.rep("1", 64),
          assetContractSourceDigest = info.assetContractSourceDigest,
        }
      end,
    }
    local function snapshotHash()
      local info = love.filesystem.getInfo("heartgold/cache.zip", "file")
      if info == nil then
        return nil
      end
      local bytes = love.filesystem.read("heartgold/cache.zip")
      local raw = love.data.hash("sha1", bytes)
      return (raw:gsub(".", function(char)
        return string.format("%02x", string.byte(char))
      end))
    end
    local before = snapshotHash()
    capturedOutput = {}
    Runner.load({ command = "check-derived-cache", dev = true })
    local output = table.concat(capturedOutput, "\n")
    Assert.isTrue(quitCode() ~= 0, "a missing or foreign snapshot must fail the read-only check")
    Assert.isTrue(output:find("FAIL", 1, true) ~= nil, "the check names its failure, got: " .. output)
    Assert.equal(snapshotHash(), before, "a read-only check performs no writes")
  end)
end

-- A present report without requested readiness still fails the command: the
-- runner maps actual scope satisfaction to its exit status instead of
-- treating any report table as success.
function T.prepare_without_requested_readiness_fails_instead_of_succeeding()
  withRunnerHarness(function(quitCode)
    RomImporter.isReady = function()
      return true
    end
    package.loaded["romdump.src.source.RomFs"] = {
      open = function()
        return {
          metadata = function()
            return { sha1 = string.rep("b", 40) }
          end,
          close = function() end,
        }
      end,
    }
    package.loaded["romdump.src.ProducerFingerprint"] = {
      current = function(_, info)
        return {
          luaDigest = "d" .. string.rep("1", 64),
          assetContractSourceDigest = info.assetContractSourceDigest,
        }
      end,
    }
    package.loaded["romdump.src.CacheBuilder"] = {
      prepareVersion = function()
        return {
          complete = false,
          requestedReady = false,
          exclusions = {},
          failures = { "map:99999: unknown canonical target" },
          counts = { planned = 1, successful = 0, failed = 1, cancelled = 0, excluded = 0 },
        }
      end,
    }
    Runner.load({
      command = "prepare-cache",
      version = "heartgold",
      requirements = { "map:99999" },
      rebuild = {},
      dev = true,
    })
    Assert.equal(quitCode(), 1, "an unreadied scope fails even when a report table exists")
  end)
end

-- Preparation consumes the one invocation producer and frozen receipt the
-- runner owns: the builder never mints a second owner or recomputes a
-- producer identity, and its report carries the native statistics.
function T.prepare_injects_the_invocation_producer_and_receipt_into_the_builder()
  withRunnerHarness(function(quitCode)
    RomImporter.isReady = function(version)
      Assert.equal(version, "heartgold")
      return true
    end
    local runtimeInfo = require("portemon.runtime").info()
    package.loaded["romdump.src.ProducerFingerprint"] = {
      checkoutBackend = function()
        return {}
      end,
      appBackend = function()
        return {}
      end,
      compute = function()
        return "d" .. string.rep("1", 64)
      end,
      current = function()
        return {
          luaDigest = "d" .. string.rep("1", 64),
          assetContractSourceDigest = runtimeInfo.assetContractSourceDigest,
        }
      end,
    }
    local received
    package.loaded["romdump.src.CacheBuilder"] = {
      prepareVersion = function(version, options)
        received = { version = version, options = options }
        return {
          complete = false,
          requestedReady = true,
          exclusions = {},
          failures = {},
          counts = { planned = 1, successful = 1, failed = 0, cancelled = 0, excluded = 0 },
          native = { committedJobs = 1, residentPackedBytes = 0 },
        }
      end,
    }
    capturedOutput = {}
    Runner.load({
      command = "prepare-cache",
      version = "heartgold",
      requirements = { "map:7" },
      rebuild = {},
      dev = true,
    })
    Assert.equal(quitCode(), 0, "a prepared targeted scope succeeds through the injected producer")
    Assert.notNil(received, "preparation reaches the builder")
    Assert.notNil(received.options.producer, "the builder receives the invocation-owned producer")
    local receipt = received.options.receipt
    Assert.notNil(receipt, "the builder receives the frozen producer receipt")
    Assert.isTrue(
      type(receipt.luaDigest) == "string" and receipt.luaDigest:match("^d[0-9a-f]+$") ~= nil and #receipt.luaDigest == 65,
      "the receipt carries the launch-recorded Lua digest"
    )
    Assert.equal(
      receipt.assetContractSourceDigest,
      runtimeInfo.assetContractSourceDigest,
      "the receipt contract digest matches the embedded runtime handshake"
    )
  end)
end

return {
  beforeAll = captureOutput,
  afterAll = restoreOutput,
  tests = T,
}
