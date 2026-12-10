-- Ownership contract of the real-dump suite adapter. It owns one RomFs per
-- ready version, including partial-acquisition cleanup.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

-- A RomFs stand-in that records how often it was closed.
local function fakeRomFs(versionId)
  return {
    versionId = versionId,
    closed = 0,
    close = function(self)
      self.closed = self.closed + 1
    end,
  }
end

local function opener(failOn)
  local opened = {}
  local open = function(versionId)
    if versionId == failOn then
      return nil, "dump unreadable"
    end
    local romFs = fakeRomFs(versionId)
    opened[#opened + 1] = romFs
    return romFs
  end
  return open, opened
end

-- An opener whose named versions are unavailable in this environment:
-- a registered source that cannot be opened here (missing file,
-- sandbox-denied path), as opposed to a present-but-wrong dump.
local function unavailableOpener(unavailable)
  local opened = {}
  local open = function(versionId)
    if unavailable[versionId] then
      return nil, Errors.new("ROM_OPEN_FAILED", "registered source is not readable here", { path = versionId })
    end
    local romFs = fakeRomFs(versionId)
    opened[#opened + 1] = romFs
    return romFs
  end
  return open, opened
end

local function build(options)
  local open, opened = opener(options.failOn)
  local suite = RomSuite.build({
    tests = options.tests,
    readyVersions = options.readyVersions or { "heartgold", "soulsilver" },
    open = open,
  })
  return suite, opened
end

function T.every_fact_runs_once_per_ready_version()
  local calls = {}
  local suite = build({
    tests = {
      checks_a_fact = function(romFs, versionId)
        calls[#calls + 1] = tostring(romFs.versionId) .. "/" .. tostring(versionId)
      end,
    },
  })

  Assert.equal(suite.metadata.capabilities[1], "rom_dump")
  Assert.deepEqual(suite.metadata.capabilities, { "rom_dump" })

  local context = {}
  suite.beforeAll(context)
  suite.tests.checks_a_fact(context)
  suite.afterAll(context)

  Assert.deepEqual(calls, { "heartgold/heartgold", "soulsilver/soulsilver" })
end

function T.a_failing_fact_names_the_version()
  local suite = build({
    tests = {
      fails_on_the_second_version = function(_, versionId)
        Assert.isTrue(versionId ~= "soulsilver", "target fact missing")
      end,
    },
  })

  local context = {}
  suite.beforeAll(context)
  local ok, err = pcall(suite.tests.fails_on_the_second_version, context)
  suite.afterAll(context)

  Assert.isFalse(ok, "the legacy failure must propagate")
  Assert.isTrue(tostring(err):find("soulsilver", 1, true) ~= nil, "the failure names the version: " .. tostring(err))
end

function T.an_unavailable_version_is_skipped_and_the_other_facts_still_run()
  local open, opened = unavailableOpener({ heartgold = true })
  local calls = {}
  local suite = RomSuite.build({
    tests = {
      checks_a_fact = function(romFs, versionId)
        calls[#calls + 1] = tostring(romFs.versionId) .. "/" .. tostring(versionId)
      end,
    },
    readyVersions = { "heartgold", "soulsilver" },
    open = open,
  })

  local context = {}
  suite.beforeAll(context)
  suite.tests.checks_a_fact(context)
  suite.afterAll(context)

  Assert.deepEqual(calls, { "soulsilver/soulsilver" }, "facts run against the version that opened")
  Assert.equal(#opened, 1)
  Assert.equal(opened[1].closed, 1, "the opened handle is closed exactly once")
end

function T.all_versions_unavailable_skips_the_suite()
  local open, opened = unavailableOpener({ heartgold = true, soulsilver = true })
  local suite = RomSuite.build({
    tests = { checks_a_fact = function() end },
    readyVersions = { "heartgold", "soulsilver" },
    open = open,
  })

  local skipped = nil
  local context = {
    skip = function(_, reason)
      skipped = reason
      error({ reason = reason }, 0)
    end,
  }
  local ok = pcall(suite.beforeAll, context)
  Assert.isFalse(ok, "the skip signal propagates out of setup")
  Assert.isTrue(
    type(skipped) == "string" and skipped:find("heartgold", 1, true) ~= nil,
    "the skip reason names the unavailable versions: " .. tostring(skipped)
  )
  Assert.equal(#opened, 0, "no handle was acquired")
  suite.afterAll(context)
end

function T.cleanup_closes_every_handle_exactly_once_and_repeats_safely()
  local suite, opened = build({ tests = {} })

  local context = {}
  suite.beforeAll(context)
  suite.afterAll(context)
  suite.afterAll(context)

  Assert.equal(#opened, 2)
  for _, romFs in ipairs(opened) do
    Assert.equal(romFs.closed, 1, "each RomFs is closed exactly once")
  end
end

function T.a_failed_acquisition_releases_the_handles_already_open()
  local suite, opened = build({ tests = {}, failOn = "soulsilver" })

  local context = {}
  local ok, err = pcall(suite.beforeAll, context)

  Assert.isFalse(ok, "an unopenable dump is a setup failure")
  Assert.isTrue(tostring(err):find("soulsilver", 1, true) ~= nil, "the failure names the version: " .. tostring(err))
  Assert.equal(#opened, 1)
  Assert.equal(opened[1].closed, 1, "the handle acquired before the failure is released")

  suite.afterAll(context)
  Assert.equal(opened[1].closed, 1, "cleanup after a failed setup must not double-close")
end

function T.cleanup_tolerates_a_setup_that_never_ran()
  local suite, opened = build({ tests = {} })

  suite.afterAll({})

  Assert.equal(#opened, 0, "nothing was acquired, so nothing is released")
end

return { tests = T }
