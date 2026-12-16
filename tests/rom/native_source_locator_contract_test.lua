-- Located source reads use the native host adapter before cartridge admission.

local Assert = require("tests.support.Assert")
local BannerIconFixture = require("tests.support.BannerIconFixture")
local NdsBuilder = require("tests.support.NdsBuilder")
local ZipBuilder = require("tests.support.ZipBuilder")

local T = {}

local function sha1(bytes)
  return love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
end

local function awaitVerified(ticket, label)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = ticket:status()
    if status.state == "verified" then
      return status
    end
    Assert.isTrue(
      status.state ~= "failed",
      label .. " verifies through host I/O: " .. tostring(status.error and status.error.message)
    )
    Assert.isTrue(love.timer.getTime() < deadline, label .. " read settles")
    love.timer.sleep(0.001)
  end
end

local function beginVerifiedSource(producer, bytes, meta, id)
  local ticket = producer:beginSource({
    kind = "bytes", data = bytes, displayName = id .. ".nds", format = "nds",
  }, {
    { id = id, label = "Fixture", displayName = id, sha1 = sha1(bytes),
      gameCode = meta.gameCode, expectedSize = meta.romSize },
  }, id)
  awaitVerified(ticket, id)
  return ticket
end

function T.external_path_reads_through_the_host_and_transfers_verified_source()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "LP01",
    title = "LOCATED",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "external locator" } } },
  })
  local digest = sha1(bytes)
  local path = love.filesystem.getSaveDirectory() .. "/source-locator-fixture.nds"
  Assert.isTrue(love.filesystem.write("source-locator-fixture.nds", bytes), "fixture write succeeds")
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({
    kind = "located",
    locator = { kind = "external_path", path = path },
    displayName = "locator.nds",
    format = "nds",
  }, {
    {
      id = "locator-fixture",
      label = "Fixture",
      displayName = "Locator cartridge",
      sha1 = digest,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "locator-fixture")
  awaitVerified(ticket, "external source")
  local taken = ticket:takeSource()
  Assert.equal(taken.descriptor.romSha1, digest, "external path preserves catalog identity")
  producer:shutdown()
  love.filesystem.remove("source-locator-fixture.nds")
end

function T.dropped_file_is_retained_after_the_callers_reference_is_released()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "DRP1",
    title = "DROPPED",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "dropped file lifetime" } } },
  })
  local digest = sha1(bytes)
  local path = "source-locator-dropped.nds"
  Assert.isTrue(love.filesystem.write(path, bytes), "dropped-file fixture is written")
  local file = love.filesystem.newFile(path)
  local producer = runtime.newProducer()
  Assert.throws(function()
    producer:beginSource({ kind = "bytes", data = file, displayName = "wrong.nds", format = "nds" }, {})
  end, "dropped File is rejected from a generic byte field")
  Assert.throws(function()
    producer:beginSource({ kind = "bytes", data = bytes, displayName = "wrong.nds", format = "nds" }, {
      { id = file, label = "Fixture", displayName = "Wrong", sha1 = digest, gameCode = meta.gameCode, expectedSize = meta.romSize },
    })
  end, "dropped File is rejected from the catalog")
  local ticket = producer:beginSource({
    kind = "located",
    locator = { kind = "dropped_file", file = file },
    displayName = "dropped.nds",
    format = "nds",
  }, {
    {
      id = "dropped-fixture",
      label = "Fixture",
      displayName = "Dropped cartridge",
      sha1 = digest,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "dropped-fixture")
  file = nil
  collectgarbage("collect")
  awaitVerified(ticket, "dropped-file source")
  Assert.equal(ticket:takeSource().descriptor.versionId, "dropped-fixture", "retained dropped file verifies after caller release")
  producer:shutdown()
  love.filesystem.remove(path)
end

function T.owned_temporary_reads_in_bounded_chunks_before_verifying()
  local runtime = require("portemon.runtime")
  local payload = string.rep("bounded source chunk", 9000)
  local bytes, meta = NdsBuilder.build({
    gameCode = "OT01",
    title = "OWNEDTEMP",
    makerCode = "00",
    tree = { files = { { name = "large.bin", content = payload } } },
  })
  local digest = sha1(bytes)
  Assert.isTrue(love.filesystem.write("owned-source-fixture.nds", bytes), "owned fixture write succeeds")
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({
    kind = "located",
    locator = { kind = "owned_temporary", relativePath = "owned-source-fixture.nds" },
    displayName = "owned.nds",
    format = "nds",
  }, {
    {
      id = "owned-fixture",
      label = "Fixture",
      displayName = "Owned cartridge",
      sha1 = digest,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "owned-fixture")
  awaitVerified(ticket, "owned temporary source")
  Assert.equal(ticket:takeSource().descriptor.romSha1, digest, "owned temporary preserves identity")
  producer:shutdown()
  love.filesystem.remove("owned-source-fixture.nds")
end

function T.managed_archive_uses_the_exact_member_from_the_selected_path()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "MA01",
    title = "MANAGED",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "managed archive" } } },
  })
  local digest = sha1(bytes)
  local archive = ZipBuilder.build({
    { name = "unrelated.nds", data = "not the cartridge" },
    { name = "game.nds", data = bytes },
  })
  Assert.isTrue(love.filesystem.write("managed-source-fixture.zip", archive), "managed fixture write succeeds")
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({
    kind = "located",
    locator = { kind = "managed_archive", relativePath = "managed-source-fixture.zip" },
    displayName = "managed.zip",
    format = "zip",
    zipEntry = "game.nds",
  }, {
    {
      id = "managed-fixture",
      label = "Fixture",
      displayName = "Managed cartridge",
      sha1 = digest,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "managed-fixture")
  awaitVerified(ticket, "managed archive source")
  local taken = ticket:takeSource()
  Assert.equal(taken.descriptor.romSha1, digest, "managed archive preserves identity")
  Assert.equal(taken.descriptor.zipEntry, "game.nds", "managed archive records exact member")
  producer:shutdown()
  love.filesystem.remove("managed-source-fixture.zip")
end

function T.locator_errors_do_not_delete_or_open_paths_outside_owned_root()
  local runtime = require("portemon.runtime")
  local path = love.filesystem.getSaveDirectory() .. "/source-locator-unowned.nds"
  Assert.isTrue(love.filesystem.write("source-locator-unowned.nds", "preserve"), "sentinel write succeeds")
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({
    kind = "located",
    locator = { kind = "owned_temporary", relativePath = "../source-locator-unowned.nds" },
    displayName = "bad.nds",
    format = "nds",
  }, {
    {
      id = "unused-fixture",
      label = "Fixture",
      displayName = "Fixture cartridge",
      sha1 = string.rep("0", 40),
      gameCode = "XX00",
      expectedSize = 512,
    },
  }, "unused-fixture")
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "failed" and love.timer.getTime() < deadline do
    love.timer.sleep(0.001)
  end
  Assert.equal(ticket:status().state, "failed", "unsafe owned path fails through the host port")
  local file = assert(io.open(path, "rb"))
  Assert.equal(file:read("*a"), "preserve", "unsafe owned path cannot touch the external file")
  file:close()
  producer:shutdown()
  love.filesystem.remove("source-locator-unowned.nds")
end

function T.managed_stage_is_closed_and_stream_verified_before_status_changes()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "STG1",
    title = "STAGE",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "stage verification" } } },
  })
  local digest = sha1(bytes)
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({
    kind = "bytes",
    data = bytes,
    displayName = "stage.nds",
    format = "nds",
  }, {
    {
      id = "stage-fixture",
      label = "Fixture",
      displayName = "Stage cartridge",
      sha1 = digest,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "stage-fixture")
  awaitVerified(ticket, "stage source")
  Assert.throws(function()
    producer:sourcePermit(ticket, nil)
  end, "permit cannot be issued before managed verification")
  love.filesystem.remove("managed-stage-test/rom.stage")
  love.filesystem.remove("managed-stage-test/rom.zip")
  love.filesystem.remove("managed-stage-test/rom.backup")
  love.filesystem.remove("managed-stage-test/foreign.stage")
  love.filesystem.remove("managed-stage-test/foreign.zip")
  love.filesystem.remove("managed-stage-test/foreign.backup")
  love.filesystem.createDirectory("managed-stage-test")
  Assert.isTrue(love.filesystem.write("managed-stage-test/rom.zip", "previous canonical"), "canonical fixture write succeeds")
  Assert.isTrue(ticket:stageManaged({
    canonical = "managed-stage-test/rom.zip",
    stage = "managed-stage-test/rom.stage",
    backup = "managed-stage-test/rom.backup",
    member = "game.nds",
    icon = false,
    iconStage = false,
    iconBackup = false,
  }), "managed staging is accepted")
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "staged" do
    local status = ticket:status()
    Assert.isTrue(
      status.state ~= "failed",
      "closed managed stage verifies: " .. tostring(status.error and status.error.message)
    )
    Assert.isTrue(love.timer.getTime() < deadline, "managed stage work settles")
    love.timer.sleep(0.001)
  end
  Assert.isTrue(love.filesystem.getInfo("managed-stage-test/rom.stage") ~= nil, "closed stage exists")
  Assert.equal(ticket:status().progress, 1, "verified stage reports complete progress")
  local canonical = assert(love.filesystem.read("managed-stage-test/rom.zip"))
  Assert.equal(canonical, "previous canonical", "staging preserves the previous canonical state")
  local archive = assert(love.filesystem.read("managed-stage-test/rom.stage"))
  local archiveProducer = runtime.newProducer()
  local archiveTicket = archiveProducer:beginSource({
    kind = "bytes",
    data = archive,
    displayName = "verified-stage.zip",
    format = "zip",
    zipEntry = "game.nds",
  }, {
    {
      id = "stage-fixture",
      label = "Fixture",
      displayName = "Stage cartridge",
      sha1 = digest,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "stage-fixture")
  awaitVerified(archiveTicket, "closed stage ZIP")
  Assert.equal(archiveTicket:status().descriptor.romSha1, digest, "closed stage contains the verified member")
  archiveProducer:shutdown()

  local foreignProducer = runtime.newProducer()
  local foreignTicket = foreignProducer:beginSource({
    kind = "bytes",
    data = bytes,
    displayName = "foreign-stage.nds",
    format = "nds",
  }, {
    {
      id = "stage-fixture",
      label = "Fixture",
      displayName = "Stage cartridge",
      sha1 = digest,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "stage-fixture")
  awaitVerified(foreignTicket, "foreign stage source")
  Assert.isTrue(foreignTicket:stageManaged({
    canonical = "managed-stage-test/foreign.zip",
    stage = "managed-stage-test/foreign.stage",
    backup = "managed-stage-test/foreign.backup",
    member = "game.nds",
    icon = false,
    iconStage = false,
    iconBackup = false,
  }), "foreign managed stage is accepted")
  local foreignDeadline = love.timer.getTime() + 15
  while foreignTicket:status().state ~= "staged" do
    local status = foreignTicket:status()
    Assert.isTrue(status.state ~= "failed", "foreign stage verifies: " .. tostring(status.error and status.error.message))
    Assert.isTrue(love.timer.getTime() < foreignDeadline, "foreign stage settles")
    love.timer.sleep(0.001)
  end
  local foreignPermit = foreignProducer:sourcePermit(foreignTicket, nil)
  local permit = producer:sourcePermit(ticket, nil)
  Assert.throws(function()
    ticket:commit(foreignPermit)
  end, "ticket rejects a permit issued to another source")
  Assert.isTrue(ticket:commit(permit), "ticket accepts its own verified commit permit")
  local commitDeadline = love.timer.getTime() + 15
  while ticket:status().state ~= "complete" do
    local status = ticket:status()
    Assert.isTrue(status.state ~= "failed", "managed archive promotion succeeds")
    Assert.isTrue(love.timer.getTime() < commitDeadline, "managed archive promotion settles")
    love.timer.sleep(0.001)
  end
  Assert.isTrue(love.filesystem.getInfo("managed-stage-test/rom.zip") ~= nil, "promotion installs the managed canonical archive")
  Assert.isNil(love.filesystem.getInfo("managed-stage-test/rom.backup"), "successful promotion removes its recovery backup")
  Assert.isNil(love.filesystem.getInfo("managed-stage-test/rom.stage"), "promotion consumes the stage")
  Assert.equal(ticket:takeSource().descriptor.romSha1, digest, "managed commit transfers its verified source once")
  Assert.throws(function()
    ticket:takeSource()
  end, "managed verified source cannot be transferred twice")
  Assert.throws(function()
    ticket:commit(permit)
  end, "commit permit cannot be consumed twice")
  foreignProducer:shutdown()
  producer:shutdown()
  love.filesystem.remove("managed-stage-test/rom.stage")
  love.filesystem.remove("managed-stage-test/rom.zip")
  love.filesystem.remove("managed-stage-test/rom.backup")
  love.filesystem.remove("managed-stage-test/foreign.zip")
  love.filesystem.remove("managed-stage-test/foreign.stage")
  love.filesystem.remove("managed-stage-test/foreign.backup")
  love.filesystem.remove("managed-stage-test")
end

function T.managed_stage_cancellation_waits_for_physical_cleanup_before_admission()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "SCA1", title = "STAGECANCEL", makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "cancel while staging" } } },
  })
  local producer = runtime.newProducer()
  local ticket = beginVerifiedSource(producer, bytes, meta, "stage-cancel-inflight")
  local paths = {
    canonical = "managed-stage-cancel-inflight/rom.zip",
    stage = "managed-stage-cancel-inflight/rom.stage",
    backup = "managed-stage-cancel-inflight/rom.backup",
    member = "game.nds",
    icon = false, iconStage = false, iconBackup = false,
  }
  love.filesystem.createDirectory("managed-stage-cancel-inflight")
  for _, path in ipairs({ paths.canonical, paths.stage, paths.backup }) do love.filesystem.remove(path) end
  Assert.isTrue(ticket:stageManaged(paths), "managed source staging starts")
  Assert.equal(ticket:status().state, "staging")
  Assert.isTrue(ticket:status().canCancel, "a physical stage can be cancelled")
  ticket:cancel()
  Assert.equal(ticket:status().state, "cancelling", "cancellation waits for stage I/O to settle")
  local busyError = Assert.throws(function()
    beginVerifiedSource(producer, bytes, meta, "stage-cancel-busy")
  end, "admission remains busy while the stage cancellation is unsettled")
  Assert.isTrue(tostring(busyError):find("another source admission is still live") ~= nil)

  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "cancelled" do
    local status = ticket:status()
    Assert.isTrue(status.state ~= "failed", "stage cancellation settles without failure")
    Assert.isTrue(love.timer.getTime() < deadline, "stage cancellation cleanup settles")
    love.timer.sleep(0.001)
  end
  Assert.isNil(love.filesystem.getInfo(paths.stage), "cancelled stage is removed")
  Assert.isNil(love.filesystem.getInfo(paths.canonical), "cancellation publishes no canonical archive")
  Assert.isNil(love.filesystem.getInfo(paths.backup), "cancellation creates no recovery backup")
  Assert.throws(function() producer:sourcePermit(ticket, nil) end,
    "a cancelled source cannot receive an import permit")
  Assert.throws(function() ticket:takeSource() end, "cancelled source ownership is not transferable")

  local nextTicket = beginVerifiedSource(producer, bytes, meta, "stage-cancel-next")
  nextTicket:cancel()
  producer:shutdown()
  for _, path in ipairs({ paths.canonical, paths.stage, paths.backup }) do love.filesystem.remove(path) end
  love.filesystem.remove("managed-stage-cancel-inflight")
end

function T.staged_source_cancellation_revokes_permit_and_removes_stage_before_admission()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "SCA2", title = "STAGEDCANCEL", makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "cancel after stage" } } },
  })
  local producer = runtime.newProducer()
  local ticket = beginVerifiedSource(producer, bytes, meta, "stage-cancel-ready")
  local paths = {
    canonical = "managed-stage-test/cancel.zip",
    stage = "managed-stage-test/cancel.stage",
    backup = "managed-stage-test/cancel.backup",
    member = "game.nds",
    icon = false, iconStage = false, iconBackup = false,
  }
  love.filesystem.createDirectory("managed-stage-test")
  for _, path in ipairs({ paths.canonical, paths.stage, paths.backup }) do love.filesystem.remove(path) end
  Assert.isTrue(ticket:stageManaged(paths), "managed source staging starts")
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "staged" do
    local status = ticket:status()
    Assert.isTrue(status.state ~= "failed",
      "stage verification succeeds: " .. tostring(status.error and status.error.message))
    Assert.isTrue(love.timer.getTime() < deadline, "stage verification settles")
    love.timer.sleep(0.001)
  end
  Assert.isTrue(ticket:status().canCancel, "a closed but unpublished stage remains cancellable")
  local permit = producer:sourcePermit(ticket, nil)
  ticket:cancel()
  Assert.equal(ticket:status().state, "cancelling", "staged cancellation starts physical cleanup")
  local busyError = Assert.throws(function()
    beginVerifiedSource(producer, bytes, meta, "stage-cancel-ready-busy")
  end, "staged cancellation retains source admission until cleanup")
  Assert.isTrue(tostring(busyError):find("another source admission is still live") ~= nil)
  Assert.throws(function() ticket:commit(permit) end,
    "cancellation revokes an issued permit before physical cleanup")

  while ticket:status().state ~= "cancelled" do
    local status = ticket:status()
    Assert.isTrue(status.state ~= "failed", "staged cancellation settles without failure")
    Assert.isTrue(love.timer.getTime() < deadline, "staged cleanup settles")
    love.timer.sleep(0.001)
  end
  Assert.isNil(love.filesystem.getInfo(paths.stage), "cancelled closed stage is removed")
  Assert.isNil(love.filesystem.getInfo(paths.canonical), "staged cancellation publishes no archive")
  Assert.isNil(love.filesystem.getInfo(paths.backup), "staged cancellation leaves no backup")
  local nextTicket = beginVerifiedSource(producer, bytes, meta, "stage-cancel-ready-next")
  nextTicket:cancel()
  producer:shutdown()
  for _, path in ipairs({ paths.canonical, paths.stage, paths.backup }) do love.filesystem.remove(path) end
  love.filesystem.remove("managed-stage-test")
end

function T.select_supersession_invalidates_a_staged_source_permit()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "STL1",
    title = "STALE",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "stale permit" } } },
  })
  local digest = sha1(bytes)
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({
    kind = "bytes",
    data = bytes,
    displayName = "stale.nds",
    format = "nds",
  }, {
    {
      id = "stale-fixture",
      label = "Fixture",
      displayName = "Stale cartridge",
      sha1 = digest,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "stale-fixture")
  awaitVerified(ticket, "stale source")
  love.filesystem.remove("managed-stale-test/stale.stage")
  love.filesystem.createDirectory("managed-stale-test")
  Assert.isTrue(ticket:stageManaged({
    canonical = "managed-stale-test/stale.zip",
    stage = "managed-stale-test/stale.stage",
    backup = "managed-stale-test/stale.backup",
    member = "game.nds",
    icon = false,
    iconStage = false,
    iconBackup = false,
  }), "stale permit stage is accepted")
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "staged" do
    local status = ticket:status()
    Assert.isTrue(status.state ~= "failed", "stale permit stage verifies")
    Assert.isTrue(love.timer.getTime() < deadline, "stale permit stage settles")
    love.timer.sleep(0.001)
  end
  local permit = producer:sourcePermit(ticket, nil)
  local session = producer:select({
    versionId = "permit-supersession",
    romSha1 = digest,
    luaDigest = "d" .. string.rep("1", 64),
    assetContract = {
      revision = require("libs.assets.src.DerivedAssetContract").revision,
      scriptApi = require("libs.script.src.Schema").API_VERSION,
      sourceDigest = runtime.info().assetContractSourceDigest,
      definitions = require("libs.assets.src.NativeAssetContract"),
    },
    families = {
      {
        name = "permit-supersession",
        operation = "emit.bytes",
        sources = { bytes = "x" },
        parameters = {},
        outputs = { file = { kind = "file", path = "data/generated/permit-stale.bin" } },
        size = "normal",
      },
    },
  }, nil, "interactive")
  local activationDeadline = love.timer.getTime() + 15
  while session:status().state ~= "active" do
    Assert.isTrue(session:status().state ~= "failed", "superseding session activates")
    Assert.isTrue(love.timer.getTime() < activationDeadline, "superseding session settles")
    love.timer.sleep(0.001)
  end
  Assert.throws(function()
    ticket:commit(permit)
  end, "a new selection invalidates the staged source permit")
  session:retire()
  local barrier = session:quiesce()
  Assert.isTrue(session:barrierStatus(barrier).state == "ready", "superseding session retires cleanly")
  producer:shutdown()
  love.filesystem.remove("managed-stale-test/stale.stage")
  love.filesystem.remove("managed-stale-test/stale.zip")
  love.filesystem.remove("managed-stale-test/stale.backup")
  love.filesystem.remove("managed-stale-test")
end

function T.failed_managed_promotion_restores_the_previous_canonical()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "RBK1",
    title = "ROLLBACK",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "promotion rollback" } } },
  })
  local digest = sha1(bytes)
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({
    kind = "bytes",
    data = bytes,
    displayName = "rollback.nds",
    format = "nds",
  }, {
    {
      id = "rollback-fixture",
      label = "Fixture",
      displayName = "Rollback cartridge",
      sha1 = digest,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "rollback-fixture")
  awaitVerified(ticket, "rollback source")
  love.filesystem.remove("managed-rollback-test/rom.stage")
  love.filesystem.remove("managed-rollback-test/rom.zip")
  love.filesystem.remove("managed-rollback-test/rom.backup")
  love.filesystem.createDirectory("managed-rollback-test")
  Assert.isTrue(love.filesystem.write("managed-rollback-test/rom.zip", "previous canonical"), "previous canonical fixture is written")
  Assert.isTrue(ticket:stageManaged({
    canonical = "managed-rollback-test/rom.zip",
    stage = "managed-rollback-test/rom.stage",
    backup = "managed-rollback-test/rom.backup",
    member = "game.nds",
    icon = false,
    iconStage = false,
    iconBackup = false,
  }), "rollback stage is accepted")
  local stageDeadline = love.timer.getTime() + 15
  while ticket:status().state ~= "staged" do
    local status = ticket:status()
    Assert.isTrue(status.state ~= "failed", "rollback stage verifies: " .. tostring(status.error and status.error.message))
    Assert.isTrue(love.timer.getTime() < stageDeadline, "rollback stage settles")
    love.timer.sleep(0.001)
  end
  Assert.isTrue(love.filesystem.remove("managed-rollback-test/rom.stage"), "injected missing-stage failure is prepared")
  local permit = producer:sourcePermit(ticket, nil)
  Assert.isTrue(ticket:commit(permit), "rollback commit is accepted for asynchronous promotion")
  local commitDeadline = love.timer.getTime() + 15
  while ticket:status().state ~= "failed" do
    Assert.isTrue(love.timer.getTime() < commitDeadline, "failed promotion settles")
    love.timer.sleep(0.001)
  end
  Assert.equal(assert(love.filesystem.read("managed-rollback-test/rom.zip")), "previous canonical", "failed promotion restores the previous canonical bytes")
  Assert.isNil(love.filesystem.getInfo("managed-rollback-test/rom.backup"), "rollback consumes the temporary backup")
  producer:shutdown()
  love.filesystem.remove("managed-rollback-test/rom.zip")
  love.filesystem.remove("managed-rollback-test/rom.stage")
  love.filesystem.remove("managed-rollback-test/rom.backup")
  love.filesystem.remove("managed-rollback-test")
end

function T.cancelled_verified_source_releases_admission()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "CNL1",
    title = "CANCEL",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "cancel verified source" } } },
  })
  local digest = sha1(bytes)
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({
    kind = "bytes",
    data = bytes,
    displayName = "cancel.nds",
    format = "nds",
  }, {
    {
      id = "cancel-fixture",
      label = "Fixture",
      displayName = "Cancel cartridge",
      sha1 = digest,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "cancel-fixture")
  awaitVerified(ticket, "cancel source")
  Assert.isTrue(ticket:status().canCancel, "verified source remains cancellable")
  ticket:cancel()
  Assert.equal(ticket:status().state, "cancelled", "verified source cancellation reaches terminal state")
  Assert.isFalse(ticket:status().canCancel, "terminal source cannot be cancelled again")
  Assert.throws(function()
    ticket:takeSource()
  end, "cancelled source ownership cannot be transferred")
  local next_ticket = producer:beginSource({
    kind = "bytes",
    data = bytes,
    displayName = "next.nds",
    format = "nds",
  }, {
    {
      id = "cancel-fixture",
      label = "Fixture",
      displayName = "Cancel cartridge",
      sha1 = digest,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "cancel-fixture")
  Assert.isTrue(next_ticket ~= nil, "terminal cancellation releases source admission")
  awaitVerified(next_ticket, "second intake after cancellation")
  Assert.equal(next_ticket:takeSource().descriptor.romSha1, digest,
    "a second intake completes in the same producer after cancellation settlement")
  producer:shutdown()
end

function T.staged_source_admission_is_busy_until_terminal_settlement()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "BUS1", title = "STAGEDBUSY", makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "staged busy" } } },
  })
  local producer = runtime.newProducer()
  local ticket = beginVerifiedSource(producer, bytes, meta, "stage-busy")
  local paths = {
    canonical = "managed-stage-busy-test/rom.zip",
    stage = "managed-stage-busy-test/rom.stage",
    backup = "managed-stage-busy-test/rom.backup",
    member = "game.nds",
    icon = false, iconStage = false, iconBackup = false,
  }
  love.filesystem.createDirectory("managed-stage-busy-test")
  for _, path in ipairs({ paths.canonical, paths.stage, paths.backup }) do love.filesystem.remove(path) end
  Assert.isTrue(ticket:stageManaged(paths), "managed source staging starts")
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "staged" do
    local status = ticket:status()
    Assert.isTrue(status.state ~= "failed",
      "stage verification succeeds: " .. tostring(status.error and status.error.message))
    Assert.isTrue(love.timer.getTime() < deadline, "stage verification settles")
    love.timer.sleep(0.001)
  end
  local busyError = Assert.throws(function()
    beginVerifiedSource(producer, bytes, meta, "stage-busy-second")
  end, "a staged managed ticket retains source admission")
  Assert.isTrue(tostring(busyError):find("another source admission is still live") ~= nil)
  ticket:cancel()
  while ticket:status().state ~= "cancelled" do
    local status = ticket:status()
    Assert.isTrue(status.state ~= "failed", "staged cancellation settles without failure")
    Assert.isTrue(love.timer.getTime() < deadline, "staged cancellation settles")
    love.timer.sleep(0.001)
  end
  local nextTicket = beginVerifiedSource(producer, bytes, meta, "stage-busy-next")
  nextTicket:cancel()
  producer:shutdown()
  for _, path in ipairs({ paths.canonical, paths.stage, paths.backup }) do love.filesystem.remove(path) end
  love.filesystem.remove("managed-stage-busy-test")
end

function T.failed_promotion_rollback_revokes_permit_and_releases_admission()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "CRP1", title = "CORRUPTSTAGE", makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "corrupt stage" } } },
  })
  local digest = sha1(bytes)
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "corrupt.nds", format = "nds",
  }, {
    {
      id = "corrupt-fixture", label = "Fixture", displayName = "Corrupt cartridge",
      sha1 = digest, gameCode = meta.gameCode, expectedSize = meta.romSize,
    },
  }, "corrupt-fixture")
  awaitVerified(ticket, "corrupt-stage source")
  love.filesystem.remove("managed-corrupt-test/rom.stage")
  love.filesystem.remove("managed-corrupt-test/rom.zip")
  love.filesystem.remove("managed-corrupt-test/rom.backup")
  love.filesystem.createDirectory("managed-corrupt-test")
  Assert.isTrue(love.filesystem.write("managed-corrupt-test/rom.zip", "previous canonical"),
    "previous canonical fixture is written")
  Assert.isTrue(ticket:stageManaged({
    canonical = "managed-corrupt-test/rom.zip",
    stage = "managed-corrupt-test/rom.stage",
    backup = "managed-corrupt-test/rom.backup",
    member = "game.nds",
    icon = false, iconStage = false, iconBackup = false,
  }), "corrupt-stage staging is accepted")
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "staged" do
    local status = ticket:status()
    Assert.isTrue(status.state ~= "failed",
      "stage verifies: " .. tostring(status.error and status.error.message))
    Assert.isTrue(love.timer.getTime() < deadline, "stage settles")
    love.timer.sleep(0.001)
  end
  Assert.isTrue(love.filesystem.remove("managed-corrupt-test/rom.stage"),
    "missing-stage promotion failure is injected")
  local permit = producer:sourcePermit(ticket, nil)
  Assert.isTrue(ticket:commit(permit), "failed promotion commit is accepted for promotion")
  while ticket:status().state ~= "failed" do
    Assert.isTrue(love.timer.getTime() < deadline, "failed promotion settles")
    love.timer.sleep(0.001)
  end
  Assert.equal(assert(love.filesystem.read("managed-corrupt-test/rom.zip")), "previous canonical",
    "failed promotion restores the previous canonical bytes")
  Assert.isNil(love.filesystem.getInfo("managed-corrupt-test/rom.backup"),
    "failed promotion consumes the temporary backup")
  Assert.throws(function()
    ticket:commit(permit)
  end, "a failed promotion revokes its commit permit")
  local nextTicket = beginVerifiedSource(producer, bytes, meta, "corrupt-next")
  Assert.equal(nextTicket:takeSource().descriptor.romSha1, digest,
    "a second intake completes in the same producer after failure settlement")
  producer:shutdown()
  love.filesystem.remove("managed-corrupt-test/rom.zip")
  love.filesystem.remove("managed-corrupt-test/rom.stage")
  love.filesystem.remove("managed-corrupt-test/rom.backup")
  love.filesystem.remove("managed-corrupt-test")
end

function T.static_banner_icon_matches_the_source_reader_pixel_contract()
  local runtime = require("portemon.runtime")
  local banner = BannerIconFixture.staticBanner()
  local bytes, meta = NdsBuilder.build(BannerIconFixture.spec("ICN1", banner.block, "ICON"))
  local digest = sha1(bytes)
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({
    kind = "bytes",
    data = bytes,
    displayName = "icon.nds",
    format = "nds",
  }, {
    {
      id = "icon-fixture",
      label = "Fixture",
      displayName = "Icon cartridge",
      sha1 = digest,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "icon-fixture")
  awaitVerified(ticket, "banner source")
  Assert.isTrue(ticket:status().iconAvailable, "a valid static banner is encoded as PNG")
  local png, diagnostic = ticket:takeIcon()
  Assert.isNil(diagnostic, "valid banner encoding has no diagnostic")
  Assert.isTrue(png ~= nil, "valid banner returns PNG bytes")
  local decoded = love.image.newImageData(png)
  Assert.equal(decoded:getString(), banner.rgba, "PNG pixels match the independent banner oracle")
  Assert.throws(function()
    ticket:takeIcon()
  end, "PNG icon ownership transfers once")
  producer:shutdown()
end

function T.managed_commit_publishes_the_optional_banner_icon()
  local runtime = require("portemon.runtime")
  local banner = BannerIconFixture.staticBanner()
  local bytes, meta = NdsBuilder.build(BannerIconFixture.spec("ICP1", banner.block, "ICON-COMMIT"))
  local digest = sha1(bytes)
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({
    kind = "bytes",
    data = bytes,
    displayName = "icon-commit.nds",
    format = "nds",
  }, {
    { id = "icon-commit", label = "Fixture", displayName = "Icon commit", sha1 = digest,
      gameCode = meta.gameCode, expectedSize = meta.romSize },
  }, "icon-commit")
  awaitVerified(ticket, "managed icon source")
  local icon, diagnostic = ticket:takeIcon()
  Assert.isNil(diagnostic, "valid source icon has no diagnostic")
  local expectedPixels = love.image.newImageData(icon):getString()
  local paths = {
    canonical = "managed-icon-test/game.zip",
    stage = "managed-icon-test/game.stage",
    backup = "managed-icon-test/game.backup",
    member = "game.nds",
    icon = "managed-icon-test/icon.png",
    iconStage = "managed-icon-test/icon.stage",
    iconBackup = "managed-icon-test/icon.backup",
  }
  love.filesystem.createDirectory("managed-icon-test")
  for _, path in ipairs({ paths.canonical, paths.stage, paths.backup, paths.icon,
    paths.iconStage, paths.iconBackup }) do
    love.filesystem.remove(path)
  end
  Assert.isTrue(ticket:stageManaged(paths), "managed ROM and icon staging is accepted")
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "staged" do
    local status = ticket:status()
    Assert.isTrue(status.state ~= "failed", "managed icon stage settles: " .. tostring(status.error and status.error.message))
    Assert.isTrue(love.timer.getTime() < deadline, "managed icon stage completes")
    love.timer.sleep(0.001)
  end
  Assert.isTrue(ticket:commit(producer:sourcePermit(ticket, nil)), "managed icon commit is accepted")
  while ticket:status().state ~= "complete" do
    local status = ticket:status()
    Assert.isTrue(status.state ~= "failed", "managed icon publication is nonfatal: " .. tostring(status.error and status.error.message))
    Assert.isTrue(love.timer.getTime() < deadline, "managed icon commit completes")
    love.timer.sleep(0.001)
  end
  local published = assert(love.filesystem.read(paths.icon))
  Assert.equal(love.image.newImageData(love.filesystem.newFileData(published, "icon.png")):getString(), expectedPixels,
    "published icon keeps the banner pixels")
  Assert.isNil(love.filesystem.getInfo(paths.iconStage), "published icon consumes its stage")
  Assert.isNil(love.filesystem.getInfo(paths.iconBackup), "published icon consumes its backup")
  producer:shutdown()
  for _, path in ipairs({ paths.canonical, paths.stage, paths.backup, paths.icon,
    paths.iconStage, paths.iconBackup }) do
    love.filesystem.remove(path)
  end
  love.filesystem.remove("managed-icon-test")
end

function T.icon_rotation_failure_keeps_archive_commit_and_cleans_icon_stage()
  local runtime = require("portemon.runtime")
  local banner = BannerIconFixture.staticBanner()
  local bytes, meta = NdsBuilder.build(BannerIconFixture.spec("ICF1", banner.block, "ICON-FAIL"))
  local digest = sha1(bytes)
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({ kind = "bytes", data = bytes, displayName = "icon-fail.nds", format = "nds" }, {
    { id = "icon-fail", label = "Fixture", displayName = "Icon failure", sha1 = digest,
      gameCode = meta.gameCode, expectedSize = meta.romSize },
  }, "icon-fail")
  awaitVerified(ticket, "icon failure source")
  love.filesystem.createDirectory("managed-icon-failure")
  local paths = {
    canonical = "managed-icon-failure/game.zip",
    stage = "managed-icon-failure/game.stage",
    backup = "managed-icon-failure/game.backup",
    member = "game.nds",
    icon = "managed-icon-failure/missing/icon.png",
    iconStage = "managed-icon-failure/icon.stage",
    iconBackup = "managed-icon-failure/icon.backup",
  }
  Assert.isTrue(ticket:stageManaged(paths), "managed source staging is accepted")
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "staged" do
    local status = ticket:status()
    Assert.isTrue(status.state ~= "failed", "managed source stage succeeds: " .. tostring(status.error and status.error.message))
    Assert.isTrue(love.timer.getTime() < deadline, "managed source stage completes")
    love.timer.sleep(0.001)
  end
  Assert.isTrue(ticket:commit(producer:sourcePermit(ticket, nil)), "archive commit is accepted")
  while ticket:status().state ~= "complete" do
    local status = ticket:status()
    Assert.isTrue(status.state ~= "failed", "icon failure does not fail archive commit: " .. tostring(status.error and status.error.message))
    Assert.isTrue(love.timer.getTime() < deadline, "archive and optional icon work settles")
    love.timer.sleep(0.001)
  end
  local status = ticket:status()
  Assert.isTrue(status.diagnostic ~= nil, "failed optional icon publication is diagnostic")
  Assert.isTrue(love.filesystem.getInfo(paths.canonical) ~= nil, "archive canonical is published")
  Assert.isNil(love.filesystem.getInfo(paths.iconStage), "failed icon stage is removed")
  Assert.isNil(love.filesystem.getInfo(paths.iconBackup), "failed icon rotation leaves no backup")
  producer:shutdown()
  for _, path in ipairs({ paths.canonical, paths.stage, paths.backup, paths.iconStage, paths.iconBackup }) do
    love.filesystem.remove(path)
  end
  love.filesystem.remove("managed-icon-failure")
end

function T.missing_static_banner_is_nonfatal_and_diagnostic()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "NBI1",
    title = "NO ICON",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "no banner" } } },
  })
  local digest = sha1(bytes)
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({ kind = "bytes", data = bytes, displayName = "no-icon.nds", format = "nds" }, {
    { id = "no-icon-fixture", label = "Fixture", displayName = "No icon", sha1 = digest, gameCode = meta.gameCode, expectedSize = meta.romSize },
  }, "no-icon-fixture")
  awaitVerified(ticket, "source without banner")
  Assert.equal(ticket:status().state, "verified", "missing banner does not reject the ROM")
  Assert.isFalse(ticket:status().iconAvailable, "missing banner provides no PNG")
  local png, diagnostic = ticket:takeIcon()
  Assert.isNil(png, "missing banner does not fabricate a PNG")
  Assert.isTrue(diagnostic ~= nil, "missing banner reports a nonfatal diagnostic")
  Assert.equal(ticket:takeSource().descriptor.versionId, "no-icon-fixture", "verified source transfers despite missing icon")
  producer:shutdown()
end

function T.invalid_static_banner_is_nonfatal_and_diagnostic()
  local runtime = require("portemon.runtime")
  local banner = BannerIconFixture.staticBanner()
  local bytes, meta = NdsBuilder.build(BannerIconFixture.spec("IVB1", banner.block:sub(1, -2), "SHORT-ICON"))
  local digest = sha1(bytes)
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({ kind = "bytes", data = bytes, displayName = "short-icon.nds", format = "nds" }, {
    { id = "invalid-icon-fixture", label = "Fixture", displayName = "Short icon", sha1 = digest, gameCode = meta.gameCode, expectedSize = meta.romSize },
  }, "invalid-icon-fixture")
  awaitVerified(ticket, "source with truncated banner")
  Assert.equal(ticket:status().state, "verified", "invalid banner does not reject the ROM")
  Assert.isFalse(ticket:status().iconAvailable, "invalid banner provides no PNG")
  local png, diagnostic = ticket:takeIcon()
  Assert.isNil(png, "invalid banner does not fabricate a PNG")
  Assert.isTrue(diagnostic ~= nil, "invalid banner reports a nonfatal diagnostic")
  Assert.equal(ticket:takeSource().descriptor.versionId, "invalid-icon-fixture", "verified source transfers despite invalid icon")
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
