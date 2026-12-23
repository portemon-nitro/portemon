-- Real managed-banner recovery through the native producer: the job reads
-- one verified managed archive and returns one tiny PNG; publication and
-- all persistent side effects stay with the caller.

local Assert = require("tests.support.Assert")
local ManagedRomIconFixture = require("tests.support.ManagedRomIconFixture")
local PngReader = require("tests.support.PngReader")
local RomArchive = require("romdump.src.source.RomArchive")
local SaveFs = require("libs.storage.src.SaveFs")
local CacheFs = require("libs.storage.src.CacheFs")
local ZipBuilder = require("tests.support.ZipBuilder")

local T = {}

local fixtureProducerInstance

local function fixtureProducer()
  if fixtureProducerInstance == nil then
    fixtureProducerInstance = require("portemon.runtime").newProducer()
  end
  return fixtureProducerInstance
end

local function recoveryModule()
  local module = require("romdump.src.source.RomIconRecovery")
  Assert.equal(type(module.start), "function", "recovery must expose one scoped start operation")
  return module
end

local function readIfPresent(path)
  return love.filesystem.getInfo(path) and love.filesystem.read(path) or nil
end

local function waitTerminal(job)
  local deadline = love.timer.getTime() + 20
  while love.timer.getTime() < deadline do
    local state, value, png = job:poll()
    if state ~= nil and state ~= "pending" then
      return state, value, png
    end
    love.timer.sleep(0.002)
  end
  error("timed out waiting for a terminal icon recovery result", 0)
end

function T.recovery_returns_one_verified_png_without_mutating_managed_data()
  local Recovery = recoveryModule()
  ManagedRomIconFixture.with(function(fixture)
    Assert.equal(type(RomArchive.publishIcon), "function", "caller-owned sidecar publication is required")
    local edition = fixture.heartgold
    ManagedRomIconFixture.installManaged(edition)
    local saveRoot = assert(love.filesystem.getSaveDirectory())
    Assert.isTrue(
      os.rename(saveRoot .. "/" .. edition.canonical, saveRoot .. "/" .. edition.backup),
      "backup-only managed source setup failed"
    )
    local sourceBefore = readIfPresent(edition.backup)
    Assert.isTrue(
      love.filesystem.write(fixture.soulsilver.canonical, "OTHER-EDITION-SOURCE"),
      "other edition setup failed"
    )
    Assert.isTrue(
      love.filesystem.write(fixture.soulsilver.icon, "OTHER-EDITION-ICON"),
      "other edition icon setup failed"
    )
    SaveFs.forVersion("heartgold"):write("sentinel.lua", "SAVE-SENTINEL")
    CacheFs.forVersion("heartgold"):write("derived/sentinel.lua", "CACHE-SENTINEL")

    local job = assert(Recovery.start("heartgold", fixtureProducer()))
    local state, romSha1, png = waitTerminal(job)
    Assert.equal(state, "ready")
    Assert.equal(romSha1, edition.cart.sha1)
    Assert.notNil(png, "a ready recovery result owns one encoded PNG")
    assert(png)
    local width, height, rgba = PngReader.rgba(png:getString())
    Assert.equal(width, 32)
    Assert.equal(height, 32)
    Assert.equal(rgba, fixture.heartGoldBanner.rgba)
    Assert.isNil(job:poll(), "a terminal result is delivered exactly once")
    Assert.equal(
      readIfPresent(edition.backup),
      sourceBefore,
      "recovery never rewrites or recompresses managed source"
    )
    Assert.isNil(readIfPresent(edition.canonical), "read-only recovery does not promote a source")
    Assert.isNil(readIfPresent(edition.icon), "recovery cannot publish its sidecar")
    Assert.equal(readIfPresent(fixture.soulsilver.canonical), "OTHER-EDITION-SOURCE")
    Assert.equal(readIfPresent(fixture.soulsilver.icon), "OTHER-EDITION-ICON")
    Assert.equal(SaveFs.forVersion("heartgold"):read("sentinel.lua"), "SAVE-SENTINEL")
    Assert.equal(CacheFs.forVersion("heartgold"):read("derived/sentinel.lua"), "CACHE-SENTINEL")

    Assert.isTrue(RomArchive.publishIcon(romSha1, png), "the caller can publish the matching recovered PNG")
    local publishedWidth, publishedHeight, publishedRgba = PngReader.rgba(assert(readIfPresent(edition.icon)))
    Assert.equal(publishedWidth, width)
    Assert.equal(publishedHeight, height)
    Assert.equal(publishedRgba, rgba)
    png:release()
    job:dispose()
    job:dispose()
    Assert.isNil(job:poll(), "disposal cannot redeliver a consumed result")

    local otherData = fixture.soulsilver.cart.data
    Assert.isTrue(
      love.filesystem.write(edition.backup, ZipBuilder.build({ { name = "game.nds", data = otherData } })),
      "mismatched source setup failed"
    )
    local mismatchedBefore = readIfPresent(edition.backup)
    local publishedBefore = readIfPresent(edition.icon)
    local failedJob = assert(Recovery.start("heartgold", fixtureProducer()))
    local failedState, diagnostic, failedPng = waitTerminal(failedJob)
    Assert.equal(failedState, "failed")
    Assert.notNil(diagnostic, "identity failure returns a diagnostic")
    Assert.isNil(failedPng, "failed recovery returns no PNG")
    Assert.isNil(failedJob:poll(), "failure is also a one-shot terminal result")
    Assert.equal(readIfPresent(edition.backup), mismatchedBefore)
    Assert.equal(readIfPresent(edition.icon), publishedBefore)
    failedJob:dispose()

    local disposedJob = assert(Recovery.start("heartgold", fixtureProducer()))
    disposedJob:dispose()
    Assert.isNil(disposedJob:poll(), "dispose before consumption drops the result")

    Assert.isTrue(love.filesystem.remove(edition.backup), "missing-source fixture setup failed")
    local missingJob = assert(Recovery.start("heartgold", fixtureProducer()))
    local missingState, missingDiagnostic, missingPng = waitTerminal(missingJob)
    Assert.equal(missingState, "failed")
    Assert.notNil(missingDiagnostic)
    Assert.isNil(missingPng)
    Assert.isNil(missingJob:poll())
    Assert.equal(readIfPresent(edition.icon), publishedBefore, "missing-source recovery keeps the published icon")
    missingJob:dispose()
  end)
end

function T.dispose_releases_a_running_recovery_before_delivery()
  local Recovery = recoveryModule()
  ManagedRomIconFixture.with(function(fixture)
    local edition = fixture.heartgold
    ManagedRomIconFixture.installManaged(edition)
    local job = assert(Recovery.start("heartgold", fixtureProducer()))
    job:dispose()
    job:dispose()
    Assert.isNil(job:poll(), "dispose drops the result instead of delivering it twice")
  end)
end

function T.unknown_edition_is_rejected_before_any_source_opens()
  local Recovery = recoveryModule()
  Assert.throws(function()
    Recovery.start("unknown-edition", fixtureProducer())
  end, "recovery accepts only supported edition identities")
end

return { tests = T }
