-- Readonly native inspection over the same verified source used by production.

local Assert = require("tests.support.Assert")
local NdsBuilder = require("tests.support.NdsBuilder")
local NarcBuilder = require("tests.support.NarcBuilder")
local G2dBankFixture = require("tests.support.G2dBankFixture")
local Tex0Fixture = require("tests.support.Tex0Fixture")
local NsbmdFixture = require("tests.support.NsbmdFixture")
local AnimationFixture = require("tests.support.AnimationFixture")
local NdsRom = require("romdump.src.source.NdsRom")
local RomSource = require("romdump.src.source.RomSource")
local RomImage = require("romdump.src.appdiscovery.RomImage")
local ResourceCatalog = require("romdump.src.appdiscovery.ResourceCatalog")
local AppDiscovery = require("romdump.src.appdiscovery.AppDiscovery")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")

local T = {}

local function awaitVerified(ticket)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = ticket:status()
    if status.state == "verified" then
      return
    end
    Assert.isTrue(status.state ~= "failed", "the inspection source must verify: " .. tostring(status.error))
    Assert.isTrue(love.timer.getTime() < deadline, "source verification must settle before inspection")
    love.timer.sleep(0.001)
  end
end

local function awaitInspection(ticket)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = ticket:status()
    if status.state == "ready" then
      return
    end
    local diagnostic = status.error and status.error.message
    Assert.isTrue(status.state ~= "failed", "native inspection must succeed: " .. tostring(diagnostic))
    Assert.isTrue(status.state ~= "cancelled", "native file inspection must remain live")
    Assert.isTrue(love.timer.getTime() < deadline, "native file inspection must settle")
    love.timer.sleep(0.001)
  end
end

local function awaitActive(session)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = session:status()
    if status.state == "active" then
      return
    end
    Assert.isTrue(status.state ~= "failed", "inspection session activates: " .. tostring(status.error))
    Assert.isTrue(love.timer.getTime() < deadline, "inspection session activation settles")
    love.timer.sleep(0.001)
  end
end

local function nativeNarc(members)
  local archive = NarcBuilder.build(members)
  return archive:sub(1, 4) .. string.char(0xFF, 0xFE) .. archive:sub(7)
end

local function lz10Literal(bytes)
  local header = string.char(
    0x10,
    #bytes % 256,
    math.floor(#bytes / 256) % 256,
    math.floor(#bytes / 65536) % 256
  )
  local chunks = { header }
  for offset = 1, #bytes, 8 do
    chunks[#chunks + 1] = string.char(0)
    chunks[#chunks + 1] = bytes:sub(offset, offset + 7)
  end
  return table.concat(chunks)
end

local function nscrMember(entry)
  local function u16(value)
    return string.char(value % 256, math.floor(value / 256) % 256)
  end
  local function u32(value)
    return string.char(value % 256, math.floor(value / 256) % 256,
      math.floor(value / 65536) % 256, math.floor(value / 16777216) % 256)
  end
  local payload = u16(8) .. u16(8) .. u32(0) .. u32(2) .. u16(entry)
  local block = "NRCS" .. u32(8 + #payload) .. payload
  return "RCSN" .. string.char(0xFF, 0xFE) .. u16(0x0100)
    .. u32(0x10 + #block) .. u16(0x10) .. u16(1) .. block
end

local function nanrMember()
  local function u16(value)
    return string.char(value % 256, math.floor(value / 256) % 256)
  end
  local function u32(value)
    return string.char(value % 256, math.floor(value / 256) % 256,
      math.floor(value / 65536) % 256, math.floor(value / 16777216) % 256)
  end
  local payload = u16(1) .. u16(1) .. u32(0x18) .. u32(0x28) .. u32(0x30)
    .. string.rep("\0", 8)
    .. u16(1) .. u16(0) .. u32(0x00010000) .. u32(1) .. u32(0)
    .. u32(0) .. u16(6) .. u16(0)
    .. u16(4)
  local block = "KNBA" .. u32(8 + #payload) .. payload
  return "RNAN" .. string.char(0xFF, 0xFE) .. u16(0x0100)
    .. u32(0x10 + #block) .. u16(0x10) .. u16(1) .. block
end

function T.file_inspection_returns_independent_bytes_without_publishing_assets()
  local runtime = require("portemon.runtime")
  local payload = "synthetic inspection payload\0\255"
  local bytes, meta = NdsBuilder.build({
    gameCode = "TST2",
    title = "INSPECT",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = payload } } },
  })
  local sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local catalog = {
    {
      id = "inspect-fixture",
      label = "Fixture",
      displayName = "Inspection cartridge",
      sha1 = sha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }
  local producer = runtime.newProducer()
  Assert.isTrue(type(producer.beginSource) == "function", "inspection starts from native source admission")
  Assert.isTrue(type(producer.inspectSource) == "function", "the source owner exposes readonly native inspection")
  local sourceTicket = producer:beginSource({
    kind = "bytes",
    data = bytes,
    displayName = "inspection.nds",
    format = "nds",
  }, catalog, "inspect-fixture")
  awaitVerified(sourceTicket)
  local verified = sourceTicket:takeSource()

  local ticket = producer:inspectSource(verified.source, { kind = "file", fileId = 0 })
  awaitInspection(ticket)
  local result = ticket:take()
  Assert.equal(result.fileId, 0, "inspection preserves the zero-based FAT identity")
  Assert.equal(result.size, #payload, "file metadata reports the exact source span")
  Assert.equal(result.sha1, love.data.hash("sha1", payload):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end), "inspection hashes the selected source member")
  Assert.equal(result.magic, payload:sub(1, 4), "inspection projects the selected member's magic")
  Assert.keySet(result, "bytes,fileId,magic,sha1,size", "file inspection returns only the defined readonly projection")
  Assert.equal(result.bytes:getString(), payload, "the returned byte owner is independent immutable data")
  Assert.throws(function()
    ticket:take()
  end, "an inspection result transfers once")

  producer:shutdown()
  Assert.equal(result.bytes:getString(), payload, "issued inspection bytes survive producer shutdown")
end

function T.file_inspection_cancellation_never_publishes_a_result()
  local runtime = require("portemon.runtime")
  local payload = "queued inspection cancellation"
  local bytes, meta = NdsBuilder.build({
    gameCode = "TST2",
    title = "INSPECTCANCEL",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = payload } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-cancel.nds", format = "nds",
  }, {
    {
      id = "inspection-cancel",
      label = "Fixture",
      displayName = "Inspection cancellation cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-cancel")
  awaitVerified(admission)
  local verified = admission:takeSource()

  local ticket = producer:inspectSource(verified.source, { kind = "file", fileId = 0 })
  local state = ticket:status().state
  Assert.isTrue(state == "pending" or state == "running" or state == "ready",
    "inspection ticket status uses the declared lifecycle vocabulary")
  Assert.isTrue(ticket:cancel(), "an untaken inspection can be cancelled")
  local deadline = love.timer.getTime() + 15
  while ticket:status().state ~= "cancelled" do
    Assert.isTrue(ticket:status().state ~= "complete", "cancelled output cannot be published")
    Assert.isTrue(love.timer.getTime() < deadline, "inspection cancellation settles")
    love.timer.sleep(0.001)
  end
  Assert.throws(function()
    ticket:take()
  end, "a cancelled inspection result is not transferable")

  verified.source = nil
  producer:shutdown()
end

function T.resource_catalog_adapts_real_native_file_narc_and_member_inspections()
  local runtime = require("portemon.runtime")
  local malformedLz10 = string.char(0x10, 3, 0, 0, 0x80, 0, 0)
  local plausibleLz11 = string.char(0x11, 3, 0, 0, 0, 0)
  local malformedNscr = nscrMember(0xC000):sub(1, -2)
  local archive = nativeNarc({
    nscrMember(0xC000), malformedLz10, plausibleLz11, "unknown", malformedNscr,
  })
  local function u32(value)
    return string.char(value % 256, math.floor(value / 256) % 256,
      math.floor(value / 65536) % 256, math.floor(value / 16777216) % 256)
  end
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTR",
    title = "INSPECTCATALOG",
    makerCode = "00",
    arm9 = u32(0x02000001) .. u32(0x02000001) .. u32(0x02000001) .. u32(0xFFFFFFFF),
    arm9Ram = 0x02000000,
    arm9Entry = 0x02000000,
    tree = { dirs = { { name = "data", files = { { name = "sample.narc", content = archive } } } } },
  })
  local sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local version = {
    id = "inspection-catalog",
    displayName = "Inspection catalog fixture",
    sha1 = sha1,
    gameCode = meta.gameCode,
    expectedSize = meta.romSize,
  }
  local versions = {
    forGameCode = function(code)
      return code == version.gameCode and version or nil
    end,
    forSha1 = function(digest)
      return digest == version.sha1 and version or nil
    end,
  }
  local rom = assert(NdsRom.open(RomSource.fromString(bytes, "inspection-catalog.nds"), versions))

  local producer = runtime.newProducer()
  local session = producer:select({
    versionId = version.id,
    romSha1 = version.sha1,
    luaDigest = "d" .. string.rep("b", 64),
    assetContract = {
      revision = DerivedAssetContract.revision,
      scriptApi = Schema.API_VERSION,
      sourceDigest = runtime.info().assetContractSourceDigest,
      definitions = NativeAssetContract,
    },
    families = {},
  }, nil, "interactive")
  awaitActive(session)
  local baselineStorePaths = session:store():paths("")
  local baselineStoreRevision = session:snapshotStatus().revision
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-catalog.nds", format = "nds",
  }, {
    { id = version.id, label = "Fixture", displayName = version.displayName,
      sha1 = version.sha1, gameCode = version.gameCode, expectedSize = version.expectedSize },
  }, version.id)
  awaitVerified(admission)
  local verified = admission:takeSource()
  local queries = {}
  local function inspect(query)
    queries[#queries + 1] = query
    local ticket = producer:inspectSource(verified.source, query)
    awaitInspection(ticket)
    return ticket:take()
  end

  local heldInspection = inspect({ kind = "file", fileId = 0 })
  local heldBytes = heldInspection.bytes

  local evidence = ResourceCatalog.scan(rom, RomImage.new(rom, inspect), {
    { fileId = 0, memberId = 0 },
  }, inspect)
  local luaEvidence = ResourceCatalog.scan(rom, RomImage.new(rom), {
    { fileId = 0, memberId = 0 },
  })

  Assert.equal(#evidence.gaps, #luaEvidence.gaps)
  for index, nativeGap in ipairs(evidence.gaps) do
    local luaGap = luaEvidence.gaps[index]
    Assert.equal(nativeGap.kind, luaGap.kind)
    Assert.equal(nativeGap.fileId, luaGap.fileId)
    Assert.equal(nativeGap.memberId, luaGap.memberId)
    Assert.equal(nativeGap.format, luaGap.format)
    Assert.equal(nativeGap.compressionCandidate, luaGap.compressionCandidate)
    Assert.equal(nativeGap.path, luaGap.path)
    Assert.equal(nativeGap.error ~= nil, luaGap.error ~= nil)
    if nativeGap.error then
      Assert.isTrue(#nativeGap.error > 0, "native decoder diagnostics are retained")
      Assert.isTrue(#luaGap.error > 0, "Lua decoder diagnostics are retained")
      nativeGap.error = "<diagnostic>"
      luaGap.error = "<diagnostic>"
    end
  end
  Assert.deepEqual(evidence, luaEvidence, "native inspection keeps the ResourceCatalog evidence schema")
  local queryKinds = {}
  for _, query in ipairs(queries) do
    queryKinds[query.kind] = true
  end
  Assert.isTrue(queryKinds.file, "file evidence comes from native source inspection")
  Assert.isTrue(queryKinds.arm9, "main ARM9 evidence comes from native source inspection")
  Assert.isTrue(queryKinds.narc, "NARC directory evidence comes from native source inspection")
  Assert.isTrue(queryKinds.member, "member evidence comes from native source inspection")
  Assert.equal(evidence.schema, "g4-resource-evidence-1")
  Assert.equal(evidence.files[1].path, "data/sample.narc")
  Assert.equal(evidence.narcs[1].members[1].kind, "nscr")
  Assert.equal(evidence.details[1].kind, "nscr")

  queries = {}
  local target = { kind = "arm9-main", templateAddress = 0x02000000 }
  local nativeCollected = AppDiscovery.collect(rom, target, {
    { fileId = 0, memberId = 0 },
  }, inspect)
  local nativeBundle = AppDiscovery.build(nativeCollected)
  local luaBundle = AppDiscovery.build(AppDiscovery.collect(rom, target, {
    { fileId = 0, memberId = 0 },
  }))
  Assert.deepEqual(nativeBundle.summary, luaBundle.summary)
  Assert.deepEqual(nativeBundle.manifest.source, luaBundle.manifest.source)
  Assert.deepEqual(nativeBundle.manifest.target, luaBundle.manifest.target)
  Assert.deepEqual(nativeBundle.manifest.coverage, luaBundle.manifest.coverage)

  local function readLuaArtifact(bundle, path)
    local source = assert(bundle.files[path], "evidence bundle includes " .. path)
    return assert(loadstring(source, "@" .. path))()
  end
  local nativeGaps = readLuaArtifact(nativeBundle, "resources/gaps.lua")
  local luaGaps = readLuaArtifact(luaBundle, "resources/gaps.lua")
  Assert.equal(#nativeGaps, #luaGaps)
  for index, nativeGap in ipairs(nativeGaps) do
    local luaGap = luaGaps[index]
    local function withoutError(gap)
      local record = {}
      for key, value in pairs(gap) do
        if key ~= "error" then
          record[key] = value
        end
      end
      return record
    end
    Assert.deepEqual(withoutError(nativeGap), withoutError(luaGap))
    Assert.equal(nativeGap.error ~= nil, luaGap.error ~= nil)
    if nativeGap.error then
      Assert.isTrue(#nativeGap.error > 0)
      Assert.isTrue(#luaGap.error > 0)
    end
  end

  local function manifestRecord(bundle, path)
    for _, record in ipairs(bundle.manifest.files) do
      if record.path == path then
        return record
      end
    end
    error("evidence manifest omits " .. path)
  end
  local function sha1Hex(value)
    return love.data.hash("sha1", value):gsub(".", function(byte)
      return string.format("%02x", byte:byte())
    end)
  end
  for _, bundle in ipairs({ nativeBundle, luaBundle }) do
    local gapBytes = bundle.files["resources/gaps.lua"]
    local record = manifestRecord(bundle, "resources/gaps.lua")
    Assert.equal(record.size, #gapBytes, "manifest stores exact diagnostic-bearing gap bytes size")
    Assert.equal(record.sha1, sha1Hex(gapBytes), "manifest hashes exact diagnostic-bearing gap bytes")
  end

  local function withoutGapRecord(bundle)
    local manifest = {}
    for key, value in pairs(bundle.manifest) do
      if key ~= "files" then
        manifest[key] = value
      end
    end
    manifest.files = {}
    for _, record in ipairs(bundle.manifest.files) do
      if record.path ~= "resources/gaps.lua" then
        manifest.files[#manifest.files + 1] = record
      end
    end
    return manifest
  end
  Assert.deepEqual(withoutGapRecord(nativeBundle), withoutGapRecord(luaBundle))
  for path, nativeBytes in pairs(nativeBundle.files) do
    if path ~= "resources/gaps.lua" and path ~= "manifest.lua" then
      Assert.equal(nativeBytes, luaBundle.files[path], "all non-diagnostic bundle files match at " .. path)
    end
  end
  queryKinds = {}
  for _, query in ipairs(queries) do
    queryKinds[query.kind] = true
  end
  Assert.isTrue(queryKinds.arm9, "AppDiscovery forwards the inspector to RomImage")
  Assert.isTrue(queryKinds.file, "AppDiscovery forwards the inspector to ResourceCatalog")
  Assert.isTrue(queryKinds.narc, "AppDiscovery obtains NARC inventory from the inspector")
  Assert.isTrue(queryKinds.member, "AppDiscovery obtains member details from the inspector")

  local cancelled = producer:inspectSource(verified.source, { kind = "file", fileId = 0 })
  Assert.isTrue(cancelled:cancel(), "a second inspection can be cancelled")
  local cancellationDeadline = love.timer.getTime() + 15
  while cancelled:status().state ~= "cancelled" do
    Assert.isTrue(cancelled:status().state ~= "complete", "cancelled inspection cannot publish")
    Assert.isTrue(love.timer.getTime() < cancellationDeadline, "queued inspection cancellation settles")
    love.timer.sleep(0.001)
  end
  Assert.throws(function()
    cancelled:take()
  end, "cancelled inspection result is not transferable")

  rom:release()
  verified.source = nil
  producer:shutdown()
  Assert.equal(heldBytes:getString(), archive,
    "detached inspection bytes remain readable after executor settlement")
  Assert.deepEqual(session:store():paths(""), baselineStorePaths,
    "inspection and queued cancellation publish no asset paths")
  Assert.equal(session:snapshotStatus().revision, baselineStoreRevision,
    "inspection and queued cancellation leave the asset store revision unchanged")
end

function T.cartridge_inspection_projects_the_checked_header_files_overlays_and_version()
  local runtime = require("portemon.runtime")
  local RomSource = require("romdump.src.source.RomSource")
  local NdsRom = require("romdump.src.source.NdsRom")
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTC",
    title = "INSPECTCART",
    makerCode = "00",
    overlays9 = { { content = "ARM9OV", ramAddress = 0x02001000, ramSize = 6 } },
    overlays7 = { { content = "ARM7OV", ramAddress = 0x03801000, ramSize = 6 } },
    unmapped = { "UNMAPPED" },
    tree = { dirs = { { name = "data", files = { { name = "named.bin", content = "NAMED" } } } } },
  })
  local sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local version = {
    id = "inspection-cartridge",
    label = "Fixture",
    displayName = "Inspection cartridge fixture",
    sha1 = sha1,
    gameCode = meta.gameCode,
    expectedSize = meta.romSize,
  }
  local versions = {
    forGameCode = function(code)
      return code == version.gameCode and version or nil
    end,
    forSha1 = function(digest)
      return digest == version.sha1 and version or nil
    end,
  }
  local rom = assert(NdsRom.open(RomSource.fromString(bytes, "inspection-cartridge.nds"), versions))

  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-cartridge.nds", format = "nds",
  }, {
    { id = version.id, label = version.label, displayName = version.displayName,
      sha1 = version.sha1, gameCode = version.gameCode, expectedSize = version.expectedSize },
  }, version.id)
  awaitVerified(admission)
  local verified = admission:takeSource()
  local ticket = producer:inspectSource(verified.source, { kind = "cartridge" })
  awaitInspection(ticket)
  local result = ticket:take()

  Assert.deepEqual(result.header, rom:header(), "cartridge inspection preserves parsed header fields")
  Assert.equal(#result.files, meta.fileCount, "cartridge inspection enumerates every FAT file")
  for fileId = 0, meta.fileCount - 1 do
    local expected = rom:fileMap()[fileId]
    local actual = result.files[fileId + 1]
    Assert.equal(actual.fileId, fileId, "cartridge files are in ascending zero-based order")
    Assert.equal(actual.offset, expected.offset)
    Assert.equal(actual.size, expected.size)
    Assert.equal(actual.kind, expected.kind)
    Assert.equal(actual.path, expected.path)
    Assert.equal(actual.overlayId, expected.overlayId)
  end
  Assert.deepEqual(result.arm9Overlays, rom:arm9Overlays(), "ARM9 overlay table matches Cartridge")
  Assert.deepEqual(result.arm7Overlays, rom:arm7Overlays(), "ARM7 overlay table matches Cartridge")
  Assert.deepEqual(result.versionInfo, version, "version identity matches the selected NdsRom catalog record")

  rom:release()
  producer:shutdown()
end

function T.cartridge_file_mapping_prefers_arm9_when_overlay_tables_share_a_fat_file()
  local runtime = require("portemon.runtime")
  local bytes = NdsBuilder.build({
    gameCode = "TSTO",
    title = "OVERLAP",
    makerCode = "00",
    overlays9 = { { content = "ARM9", ramAddress = 0x02001000, ramSize = 4 } },
    overlays7 = { { content = "ARM7", ramAddress = 0x03801000, ramSize = 4, fileId = 0 } },
  })
  local sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local version = {
    id = "overlap-priority",
    label = "Overlap fixture",
    displayName = "Overlay overlap fixture",
    sha1 = sha1,
    gameCode = "TSTO",
    expectedSize = #bytes,
  }
  local versions = {
    forGameCode = function(code)
      return code == version.gameCode and version or nil
    end,
    forSha1 = function(digest)
      return digest == version.sha1 and version or nil
    end,
  }
  local rom = assert(NdsRom.open(RomSource.fromString(bytes, "overlap.nds"), versions))
  local file = rom:fileMap()[0]
  Assert.equal(file.kind, "overlay9", "the Lua file map gives ARM9 priority on a shared FAT file")
  Assert.equal(file.path, "system/overlay9/overlay_0.bin")

  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "overlap.nds", format = "nds",
  }, {
    { id = version.id, label = version.label, displayName = version.displayName,
      sha1 = version.sha1, gameCode = version.gameCode, expectedSize = version.expectedSize },
  }, version.id)
  awaitVerified(admission)
  local source = admission:takeSource().source
  local ticket = producer:inspectSource(source, { kind = "cartridge" })
  awaitInspection(ticket)
  local result = ticket:take()
  Assert.equal(result.files[1].fileId, 0)
  Assert.equal(result.files[1].kind, "overlay9", "native cartridge projection uses the same ARM9 priority")
  Assert.equal(result.files[1].path, file.path)

  rom:release()
  producer:shutdown()
end

function T.narc_inspection_returns_the_checked_zero_based_member_directory()
  local runtime = require("portemon.runtime")
  local first, second = "first member", "second member"
  local archive = nativeNarc({ first, second })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TST3",
    title = "INSPECTNARC",
    makerCode = "00",
    tree = { files = { { name = "archive.narc", content = archive } } },
  })
  local sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-narc.nds", format = "nds",
  }, {
    {
      id = "inspection-narc",
      label = "Fixture",
      displayName = "Inspection NARC cartridge",
      sha1 = sha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-narc")
  awaitVerified(admission)
  local verified = admission:takeSource()

  local ticket = producer:inspectSource(verified.source, { kind = "narc", fileId = 0 })
  awaitInspection(ticket)
  local result = ticket:take()
  Assert.keySet(result, "fileId,memberCount,members", "NARC inspection returns only its declared projection")
  Assert.equal(result.fileId, 0, "the NARC query retains its zero-based FAT identity")
  Assert.equal(result.memberCount, 2, "the checked NARC directory reports both members")
  Assert.equal(#result.members, 2, "the member directory is complete")
  for memberId, member in ipairs(result.members) do
    Assert.keySet(member, "memberId,offset,size", "NARC directory records have the bounded projection")
    Assert.equal(member.memberId, memberId - 1, "member identities remain zero based")
    Assert.equal(member.size, #(memberId == 1 and first or second), "member size comes from BTAF")
  end
  Assert.throws(function() ticket:take() end, "an inspection result transfers once")
  producer:shutdown()
end

function T.member_inspection_preserves_unknown_member_classification()
  local runtime = require("portemon.runtime")
  local rawMember = "opaque binary member"
  local archive = nativeNarc({ rawMember })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TST4",
    title = "INSPECTMEMBER",
    makerCode = "00",
    tree = { files = { { name = "archive.narc", content = archive } } },
  })
  local sourceSha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-member.nds", format = "nds",
  }, {
    {
      id = "inspection-member",
      label = "Fixture",
      displayName = "Inspection member cartridge",
      sha1 = sourceSha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-member")
  awaitVerified(admission)
  local verified = admission:takeSource()

  local ticket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(ticket)
  local result = ticket:take()
  Assert.equal(result.memberId, 0, "member inspection preserves its zero-based NARC identity")
  Assert.equal(result.rawSize, #rawMember, "member metadata reports the exact raw size")
  Assert.equal(result.rawSha1, love.data.hash("sha1", rawMember):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end), "member metadata hashes the selected raw payload")
  Assert.equal(result.compression, "none", "unknown bytes remain uncompressed")
  Assert.equal(result.kind, "unknown", "unrecognized bytes remain unknown")
  Assert.equal(result.status, "unknown", "unknown data is not reported as a decode failure")
  producer:shutdown()
end

function T.member_detail_inspection_projects_ncgr_and_owns_its_payload()
  local runtime = require("portemon.runtime")
  local FieldFontSourceFixture = require("tests.support.FieldFontSourceFixture")
  local member = FieldFontSourceFixture.buildFocusMember(string.rep("\0", 32))
  local archive = nativeNarc({ member })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TST8",
    title = "INSPECTDETAIL",
    makerCode = "00",
    tree = { files = { { name = "archive.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-detail.nds", format = "nds",
  }, {
    {
      id = "inspection-detail",
      label = "Fixture",
      displayName = "Inspection detail cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-detail")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local ticket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = true,
  })
  awaitInspection(ticket)
  local result = ticket:take()
  Assert.keySet(result,
    "compression,fileId,kind,memberId,narcPath,payload,payloadBasis,payloadSha1,payloadSize,rawSha1,rawSize,status,structure",
    "detailed member inspection matches the ResourceCatalog detail projection")
  Assert.equal(result.fileId, 0)
  Assert.equal(result.memberId, 0)
  Assert.equal(result.narcPath, "archive.narc")
  Assert.equal(result.kind, "ncgr")
  Assert.equal(result.status, "decoded")
  Assert.equal(result.compression, "none")
  Assert.equal(result.rawSize, #member)
  Assert.equal(result.rawSha1, love.data.hash("sha1", member):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end))
  Assert.equal(result.payloadBasis, "raw")
  Assert.equal(result.payload:getString(), member)
  Assert.equal(result.payloadSize, #member)
  Assert.equal(result.payloadSha1, result.rawSha1)
  Assert.keySet(result.structure, "depth,tileByteCount,tileCount",
    "NCGR detail contains the current bounded structure projection")
  Assert.equal(result.structure.depth, 3)
  Assert.equal(result.structure.tileByteCount, 32)
  Assert.equal(result.structure.tileCount, 1)
  producer:shutdown()
  Assert.equal(result.payload:getString(), member,
    "detailed payload remains detached after source shutdown")
end

function T.member_inspection_classifies_ncgr_and_returns_its_summary()
  local runtime = require("portemon.runtime")
  local FieldFontSourceFixture = require("tests.support.FieldFontSourceFixture")
  local member = FieldFontSourceFixture.buildFocusMember(string.rep("\0", 32))
  local archive = nativeNarc({ member })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TST9",
    title = "INSPECTSUMMARY",
    makerCode = "00",
    tree = { files = { { name = "archive.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-summary.nds", format = "nds",
  }, {
    {
      id = "inspection-summary",
      label = "Fixture",
      displayName = "Inspection summary cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-summary")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local ticket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(ticket)
  local result = ticket:take()
  Assert.keySet(result,
    "compression,fileId,kind,memberId,rawSha1,rawSize,status,summary",
    "member metadata uses the current ResourceCatalog summary projection")
  Assert.equal(result.fileId, 0)
  Assert.equal(result.memberId, 0)
  Assert.equal(result.compression, "none")
  Assert.equal(result.kind, "ncgr")
  Assert.equal(result.status, "decoded")
  Assert.equal(result.rawSize, #member)
  Assert.equal(result.rawSha1, love.data.hash("sha1", member):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end))
  Assert.keySet(result.summary, "depth,tileCount",
    "NCGR summary matches ResourceCatalog.summarizeNcgr")
  Assert.equal(result.summary.depth, 3)
  Assert.equal(result.summary.tileCount, 1)
  producer:shutdown()
end

function T.member_inspection_normalizes_lz10_for_summary_and_detail()
  local runtime = require("portemon.runtime")
  local FieldFontSourceFixture = require("tests.support.FieldFontSourceFixture")
  local decodedMember = FieldFontSourceFixture.buildFocusMember(string.rep("\0", 32))
  local rawMember = lz10Literal(decodedMember)
  local archive = nativeNarc({ rawMember })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTA",
    title = "INSPECTLZ10",
    makerCode = "00",
    tree = { files = { { name = "archive.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-lz10.nds", format = "nds",
  }, {
    {
      id = "inspection-lz10",
      label = "Fixture",
      displayName = "Inspection LZ10 cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-lz10")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local summaryTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(summaryTicket)
  local summary = summaryTicket:take()
  Assert.keySet(summary,
    "compression,decodedSha1,decodedSize,fileId,kind,memberId,rawSha1,rawSize,status,summary",
    "LZ10 member metadata keeps raw and decoded evidence")
  Assert.equal(summary.compression, "lz10")
  Assert.equal(summary.kind, "ncgr")
  Assert.equal(summary.status, "decoded")
  Assert.equal(summary.rawSize, #rawMember)
  Assert.equal(summary.rawSha1, love.data.hash("sha1", rawMember):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end))
  Assert.equal(summary.decodedSize, #decodedMember)
  Assert.equal(summary.decodedSha1, love.data.hash("sha1", decodedMember):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end))
  Assert.keySet(summary.summary, "depth,tileCount")
  Assert.equal(summary.summary.depth, 3)
  Assert.equal(summary.summary.tileCount, 1)

  local detailTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = true,
  })
  awaitInspection(detailTicket)
  local detail = detailTicket:take()
  Assert.keySet(detail,
    "compression,decodedSha1,decodedSize,fileId,kind,memberId,narcPath,payload,payloadBasis,payloadSha1,payloadSize,rawSha1,rawSize,status,structure",
    "LZ10 detail projects decoded payload while retaining raw provenance")
  Assert.equal(detail.compression, "lz10")
  Assert.equal(detail.narcPath, "archive.narc")
  Assert.equal(detail.payloadBasis, "lz10-decoded")
  Assert.equal(detail.rawSize, #rawMember)
  Assert.equal(detail.rawSha1, summary.rawSha1)
  Assert.equal(detail.decodedSize, #decodedMember)
  Assert.equal(detail.decodedSha1, summary.decodedSha1)
  Assert.equal(detail.payload:getString(), decodedMember)
  Assert.equal(detail.payloadSize, #decodedMember)
  Assert.equal(detail.payloadSha1, summary.decodedSha1)
  Assert.keySet(detail.structure, "depth,tileByteCount,tileCount")
  Assert.equal(detail.structure.depth, 3)
  Assert.equal(detail.structure.tileByteCount, 32)
  Assert.equal(detail.structure.tileCount, 1)
  producer:shutdown()
  Assert.equal(detail.payload:getString(), decodedMember,
    "decoded detail payload is detached from the source")
end

function T.member_inspection_preserves_malformed_lz10_candidates_and_marks_lz11_unsupported()
  local runtime = require("portemon.runtime")
  local malformedLz10 = string.char(0x10, 3, 0, 0, 0x80, 0, 0)
  local plausibleLz11 = string.char(0x11, 3, 0, 0, 0, 0)
  local extendedLz11 = string.char(0x11, 0, 0, 0, 1, 0, 0, 0, 0)
  local archive = nativeNarc({ malformedLz10, plausibleLz11, extendedLz11 })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTL",
    title = "INSPECTCOMPRESSION",
    makerCode = "00",
    tree = { files = { { name = "archive.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-compression.nds", format = "nds",
  }, {
    {
      id = "inspection-compression",
      label = "Fixture",
      displayName = "Inspection compression cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-compression")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local malformedTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(malformedTicket)
  local malformed = malformedTicket:take()
  Assert.keySet(malformed,
    "compression,compressionCandidate,error,fileId,kind,memberId,rawSha1,rawSize,status",
    "malformed plausible LZ10 retains a raw candidate record")
  Assert.equal(malformed.compression, "none")
  Assert.equal(malformed.compressionCandidate, "lz10")
  Assert.equal(malformed.kind, "unknown")
  Assert.equal(malformed.status, "unknown")
  Assert.equal(malformed.rawSize, #malformedLz10)
  Assert.equal(malformed.error, "LZ10 match at output byte 0 reaches before the decoded start")

  local unsupportedTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 1, detail = false,
  })
  awaitInspection(unsupportedTicket)
  local unsupported = unsupportedTicket:take()
  Assert.keySet(unsupported,
    "compression,fileId,kind,memberId,rawSha1,rawSize,status",
    "plausible LZ11 reports its unsupported status without decoded metadata")
  Assert.equal(unsupported.compression, "lz11")
  Assert.equal(unsupported.kind, "unknown")
  Assert.equal(unsupported.status, "compression-unsupported")
  Assert.equal(unsupported.rawSize, #plausibleLz11)

  local extendedTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 2, detail = false,
  })
  awaitInspection(extendedTicket)
  local extended = extendedTicket:take()
  Assert.equal(extended.compression, "lz11")
  Assert.equal(extended.status, "compression-unsupported")
  Assert.equal(extended.rawSize, #extendedLz11)
  producer:shutdown()
end

function T.member_inspection_projects_nclr_summary_and_detail()
  local runtime = require("portemon.runtime")
  local FieldFontSourceFixture = require("tests.support.FieldFontSourceFixture")
  local member = FieldFontSourceFixture.buildPalette({ 0x001F, 0x03E0, 0x7C00 })
  local archive = nativeNarc({ member })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTC",
    title = "INSPECTNCLR",
    makerCode = "00",
    tree = { files = { { name = "palette.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-nclr.nds", format = "nds",
  }, {
    {
      id = "inspection-nclr",
      label = "Fixture",
      displayName = "Inspection NCLR cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-nclr")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local summaryTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(summaryTicket)
  local summary = summaryTicket:take()
  Assert.keySet(summary,
    "compression,fileId,kind,memberId,rawSha1,rawSize,status,summary",
    "NCLR metadata uses the ResourceCatalog member projection")
  Assert.equal(summary.kind, "nclr")
  Assert.equal(summary.status, "decoded")
  Assert.keySet(summary.summary, "colorCount")
  Assert.equal(summary.summary.colorCount, 3)

  local detailTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = true,
  })
  awaitInspection(detailTicket)
  local detail = detailTicket:take()
  Assert.keySet(detail,
    "compression,fileId,kind,memberId,narcPath,payload,payloadBasis,payloadSha1,payloadSize,rawSha1,rawSize,status,structure",
    "NCLR detail matches ResourceCatalog.projectNclr")
  Assert.equal(detail.kind, "nclr")
  Assert.equal(detail.status, "decoded")
  Assert.equal(detail.narcPath, "palette.narc")
  Assert.equal(detail.payloadBasis, "raw")
  Assert.equal(detail.payload:getString(), member)
  Assert.keySet(detail.structure, "colorCount,colors")
  Assert.equal(detail.structure.colorCount, 3)
  Assert.equal(#detail.structure.colors, 3)
  Assert.keySet(detail.structure.colors[1], "b,g,r")
  producer:shutdown()
end

function T.member_inspection_projects_nscr_summary_and_detail()
  local runtime = require("portemon.runtime")
  local member = nscrMember(0x3c07)
  local archive = nativeNarc({ member })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTS",
    title = "INSPECTNSCR",
    makerCode = "00",
    tree = { files = { { name = "screen.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-nscr.nds", format = "nds",
  }, {
    {
      id = "inspection-nscr",
      label = "Fixture",
      displayName = "Inspection NSCR cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-nscr")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local summaryTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(summaryTicket)
  local summary = summaryTicket:take()
  Assert.keySet(summary,
    "compression,fileId,kind,memberId,rawSha1,rawSize,status,summary",
    "NSCR metadata uses the ResourceCatalog member projection")
  Assert.equal(summary.kind, "nscr")
  Assert.equal(summary.status, "decoded")
  Assert.keySet(summary.summary,
    "entryCount,hFlipCount,height,maxReferencedPalette,maxReferencedTile,vFlipCount,width")
  Assert.equal(summary.summary.width, 8)
  Assert.equal(summary.summary.height, 8)
  Assert.equal(summary.summary.entryCount, 1)
  Assert.equal(summary.summary.maxReferencedTile, 7)
  Assert.equal(summary.summary.maxReferencedPalette, 3)
  Assert.equal(summary.summary.hFlipCount, 1)
  Assert.equal(summary.summary.vFlipCount, 1)

  local detailTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = true,
  })
  awaitInspection(detailTicket)
  local detail = detailTicket:take()
  Assert.keySet(detail,
    "compression,fileId,kind,memberId,narcPath,payload,payloadBasis,payloadSha1,payloadSize,rawSha1,rawSize,status,structure")
  Assert.equal(detail.kind, "nscr")
  Assert.equal(detail.status, "decoded")
  Assert.equal(detail.narcPath, "screen.narc")
  Assert.equal(detail.payload:getString(), member)
  Assert.keySet(detail.structure, "entries,height,width")
  Assert.equal(detail.structure.width, 8)
  Assert.equal(detail.structure.height, 8)
  Assert.equal(#detail.structure.entries, 1)
  Assert.keySet(detail.structure.entries[1], "flipH,flipV,palette,tile")
  Assert.equal(detail.structure.entries[1].tile, 7)
  Assert.equal(detail.structure.entries[1].palette, 3)
  Assert.equal(detail.structure.entries[1].flipH, true)
  Assert.equal(detail.structure.entries[1].flipV, true)
  producer:shutdown()
end

function T.member_inspection_projects_ncer_summary_and_detail()
  local runtime = require("portemon.runtime")
  local member = G2dBankFixture.cellBank({ {
    { x = -3, y = -2, tile = 9, pal = 2, shape = 0, size = 0, flipH = true, flipV = false },
  } })
  local archive = nativeNarc({ member })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTC",
    title = "INSPECTNCER",
    makerCode = "00",
    tree = { files = { { name = "cell.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-ncer.nds", format = "nds",
  }, {
    {
      id = "inspection-ncer",
      label = "Fixture",
      displayName = "Inspection NCER cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-ncer")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local summaryTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(summaryTicket)
  local summary = summaryTicket:take()
  Assert.keySet(summary,
    "compression,fileId,kind,memberId,rawSha1,rawSize,status,summary",
    "NCER metadata uses the ResourceCatalog member projection")
  Assert.equal(summary.kind, "ncer")
  Assert.equal(summary.status, "decoded")
  Assert.keySet(summary.summary, "cellCount,objectCount")
  Assert.equal(summary.summary.cellCount, 1)
  Assert.equal(summary.summary.objectCount, 1)

  local detailTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = true,
  })
  awaitInspection(detailTicket)
  local detail = detailTicket:take()
  Assert.keySet(detail,
    "compression,fileId,kind,memberId,narcPath,payload,payloadBasis,payloadSha1,payloadSize,rawSha1,rawSize,status,structure")
  Assert.equal(detail.kind, "ncer")
  Assert.equal(detail.status, "decoded")
  Assert.equal(detail.narcPath, "cell.narc")
  Assert.equal(detail.payload:getString(), member)
  Assert.keySet(detail.structure, "cellCount,cells")
  Assert.equal(detail.structure.cellCount, 1)
  Assert.equal(#detail.structure.cells, 1)
  Assert.keySet(detail.structure.cells[1], "objectCount,objects")
  Assert.equal(detail.structure.cells[1].objectCount, 1)
  Assert.equal(#detail.structure.cells[1].objects, 1)
  Assert.keySet(detail.structure.cells[1].objects[1],
    "flipH,flipV,height,palette,shape,size,tile,width,x,y")
  local object = detail.structure.cells[1].objects[1]
  Assert.equal(object.x, -3)
  Assert.equal(object.y, -2)
  Assert.equal(object.tile, 9)
  Assert.equal(object.palette, 2)
  Assert.equal(object.shape, 0)
  Assert.equal(object.size, 0)
  Assert.equal(object.width, 8)
  Assert.equal(object.height, 8)
  Assert.equal(object.flipH, true)
  Assert.equal(object.flipV, false)
  producer:shutdown()
end

function T.member_inspection_projects_nanr_summary_and_detail()
  local runtime = require("portemon.runtime")
  local member = nanrMember()
  local archive = nativeNarc({ member })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTN",
    title = "INSPECTNANR",
    makerCode = "00",
    tree = { files = { { name = "animation.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-nanr.nds", format = "nds",
  }, {
    {
      id = "inspection-nanr",
      label = "Fixture",
      displayName = "Inspection NANR cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-nanr")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local summaryTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(summaryTicket)
  local summary = summaryTicket:take()
  Assert.keySet(summary,
    "compression,fileId,kind,memberId,rawSha1,rawSize,status,summary",
    "NANR metadata uses the ResourceCatalog member projection")
  Assert.equal(summary.kind, "nanr")
  Assert.equal(summary.status, "decoded")
  Assert.keySet(summary.summary, "animationCount,frameCount,totalDuration")
  Assert.equal(summary.summary.animationCount, 1)
  Assert.equal(summary.summary.frameCount, 1)
  Assert.equal(summary.summary.totalDuration, 6)

  local detailTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = true,
  })
  awaitInspection(detailTicket)
  local detail = detailTicket:take()
  Assert.keySet(detail,
    "compression,fileId,kind,memberId,narcPath,payload,payloadBasis,payloadSha1,payloadSize,rawSha1,rawSize,status,structure")
  Assert.equal(detail.kind, "nanr")
  Assert.equal(detail.status, "decoded")
  Assert.equal(detail.narcPath, "animation.narc")
  Assert.equal(detail.payload:getString(), member)
  Assert.keySet(detail.structure, "animationCount,animations")
  Assert.equal(detail.structure.animationCount, 1)
  Assert.keySet(detail.structure.animations[1],
    "frameCount,frames,loopStartFrameIdx,playMode,totalDuration")
  local animation = detail.structure.animations[1]
  Assert.equal(animation.playMode, "forward")
  Assert.equal(animation.loopStartFrameIdx, 0)
  Assert.equal(animation.frameCount, 1)
  Assert.equal(animation.totalDuration, 6)
  Assert.keySet(animation.frames[1],
    "cell,duration,element,rotation,scaleX,scaleY,translateX,translateY")
  Assert.equal(animation.frames[1].cell, 4)
  Assert.equal(animation.frames[1].duration, 6)
  Assert.equal(animation.frames[1].element, "none")
  producer:shutdown()
end

function T.member_inspection_projects_nsbtx_summary_and_detail()
  local runtime = require("portemon.runtime")
  local member = Tex0Fixture.btx0({ textures = { "tex0" }, palettes = { "pal0", "pal1" } })
  local archive = nativeNarc({ member })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTX",
    title = "INSPECTNSBTX",
    makerCode = "00",
    tree = { files = { { name = "texture.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-nsbtx.nds", format = "nds",
  }, {
    {
      id = "inspection-nsbtx",
      label = "Fixture",
      displayName = "Inspection NSBTX cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-nsbtx")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local summaryTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(summaryTicket)
  local summary = summaryTicket:take()
  Assert.keySet(summary,
    "compression,fileId,kind,memberId,rawSha1,rawSize,status,summary",
    "NSBTX metadata uses the ResourceCatalog member projection")
  Assert.equal(summary.kind, "nsbtx")
  Assert.equal(summary.status, "decoded")
  Assert.keySet(summary.summary, "paletteCount,textureCount")
  Assert.equal(summary.summary.textureCount, 1)
  Assert.equal(summary.summary.paletteCount, 2)

  local detailTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = true,
  })
  awaitInspection(detailTicket)
  local detail = detailTicket:take()
  Assert.keySet(detail,
    "compression,fileId,kind,memberId,narcPath,payload,payloadBasis,payloadSha1,payloadSize,rawSha1,rawSize,status,structure")
  Assert.equal(detail.kind, "nsbtx")
  Assert.equal(detail.status, "decoded")
  Assert.equal(detail.narcPath, "texture.narc")
  Assert.equal(detail.payload:getString(), member)
  Assert.keySet(detail.structure, "paletteCount,palettes,textureCount,textures")
  Assert.equal(detail.structure.textureCount, 1)
  Assert.equal(detail.structure.paletteCount, 2)
  Assert.keySet(detail.structure.textures[1],
    "color0Transparent,coordinateTransformMode,dataSize,flipX,flipY,format,height,name,repeatX,repeatY,width")
  local texture = detail.structure.textures[1]
  Assert.equal(texture.name, "tex0")
  Assert.equal(texture.format, 3)
  Assert.equal(texture.width, 8)
  Assert.equal(texture.height, 8)
  Assert.equal(texture.dataSize, 32)
  Assert.equal(texture.coordinateTransformMode, 0)
  Assert.equal(#detail.structure.palettes, 2)
  Assert.keySet(detail.structure.palettes[1], "name")
  Assert.equal(detail.structure.palettes[1].name, "pal0")
  Assert.equal(detail.structure.palettes[2].name, "pal1")
  producer:shutdown()
end

function T.member_inspection_projects_nsbmd_summary_and_detail()
  local runtime = require("portemon.runtime")
  local member = NsbmdFixture.build({ untextured = true })
  local archive = nativeNarc({ member })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTM",
    title = "INSPECTNSBMD",
    makerCode = "00",
    tree = { files = { { name = "model.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-nsbmd.nds", format = "nds",
  }, {
    {
      id = "inspection-nsbmd",
      label = "Fixture",
      displayName = "Inspection NSBMD cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-nsbmd")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local summaryTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(summaryTicket)
  local summary = summaryTicket:take()
  Assert.keySet(summary,
    "compression,fileId,kind,memberId,rawSha1,rawSize,status,summary",
    "NSBMD metadata uses the ResourceCatalog member projection")
  Assert.equal(summary.kind, "nsbmd")
  Assert.equal(summary.status, "decoded")
  Assert.keySet(summary.summary,
    "materialCount,modelCount,nodeCount,shapeCount,totalTriangles,totalVertices")
  Assert.equal(summary.summary.modelCount, 1)
  Assert.equal(summary.summary.nodeCount, 1)
  Assert.equal(summary.summary.materialCount, 1)
  Assert.equal(summary.summary.shapeCount, 1)
  Assert.equal(summary.summary.totalVertices, 3)
  Assert.equal(summary.summary.totalTriangles, 1)

  local detailTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = true,
  })
  awaitInspection(detailTicket)
  local detail = detailTicket:take()
  Assert.equal(detail.kind, "nsbmd")
  Assert.equal(detail.status, "decoded")
  Assert.equal(detail.narcPath, "model.narc")
  Assert.equal(detail.payload:getString(), member)
  Assert.keySet(detail.structure, "modelCount,models")
  Assert.equal(detail.structure.modelCount, 1)
  local model = detail.structure.models[1]
  Assert.keySet(model,
    "bounds,index,materials,name,nodeNames,paletteAssociations,shapes,textureAssociations")
  Assert.equal(model.index, 0)
  Assert.equal(model.name, "m0")
  Assert.equal(model.nodeNames[1], "root")
  Assert.equal(model.materials[1].name, "mat0")
  Assert.keySet(model.materials[1], "name")
  Assert.equal(#model.shapes, 1)
  Assert.equal(model.shapes[1].name, "shp0")
  Assert.equal(model.shapes[1].vertexCount, 3)
  Assert.equal(model.shapes[1].triangleCount, 1)
  Assert.keySet(model.shapes[1], "bounds,index,name,triangleCount,vertexCount")
  Assert.equal(model.bounds.min[1], 0)
  Assert.equal(model.bounds.min[2], 0)
  Assert.equal(model.bounds.max[1], 2)
  Assert.equal(model.bounds.max[2], 3)
  Assert.equal(#model.textureAssociations, 0)
  Assert.equal(#model.paletteAssociations, 0)
  producer:shutdown()
end

function T.member_inspection_projects_nsbca_summary_and_detail()
  local runtime = require("portemon.runtime")
  local member = AnimationFixture.jntDoor()
  local archive = nativeNarc({ member })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTA",
    title = "INSPECTNSBCA",
    makerCode = "00",
    tree = { files = { { name = "joint.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-nsbca.nds", format = "nds",
  }, {
    {
      id = "inspection-nsbca",
      label = "Fixture",
      displayName = "Inspection NSBCA cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-nsbca")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local summaryTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(summaryTicket)
  local summary = summaryTicket:take()
  Assert.keySet(summary,
    "compression,fileId,kind,memberId,rawSha1,rawSize,status,summary")
  Assert.equal(summary.kind, "nsbca")
  Assert.equal(summary.status, "decoded")
  Assert.keySet(summary.summary, "animationCount,format,frameCount,targetCount")
  Assert.equal(summary.summary.format, "NSBCA")
  Assert.equal(summary.summary.animationCount, 1)
  Assert.equal(summary.summary.frameCount, 8)
  Assert.equal(summary.summary.targetCount, 1)

  local detailTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = true,
  })
  awaitInspection(detailTicket)
  local detail = detailTicket:take()
  Assert.equal(detail.kind, "nsbca")
  Assert.equal(detail.status, "decoded")
  Assert.equal(detail.narcPath, "joint.narc")
  Assert.equal(detail.payload:getString(), member)
  Assert.keySet(detail.structure, "animationCount,animations,format")
  Assert.equal(detail.structure.format, "NSBCA")
  Assert.equal(detail.structure.animationCount, 1)
  Assert.keySet(detail.structure.animations[1], "frameCount,name,targetCount")
  Assert.equal(detail.structure.animations[1].name, "door_op")
  Assert.equal(detail.structure.animations[1].frameCount, 8)
  Assert.equal(detail.structure.animations[1].targetCount, 1)
  producer:shutdown()
end

function T.member_inspection_projects_nsbta_summary_and_detail()
  local runtime = require("portemon.runtime")
  local member = AnimationFixture.srtWater()
  local archive = nativeNarc({ member })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTB",
    title = "INSPECTNSBTA",
    makerCode = "00",
    tree = { files = { { name = "material.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-nsbta.nds", format = "nds",
  }, {
    {
      id = "inspection-nsbta",
      label = "Fixture",
      displayName = "Inspection NSBTA cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-nsbta")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local summaryTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(summaryTicket)
  local summary = summaryTicket:take()
  Assert.equal(summary.kind, "nsbta")
  Assert.equal(summary.status, "decoded")
  Assert.keySet(summary.summary, "animationCount,format,frameCount,targetCount")
  Assert.equal(summary.summary.format, "NSBTA")
  Assert.equal(summary.summary.animationCount, 1)
  Assert.equal(summary.summary.frameCount, 8)
  Assert.equal(summary.summary.targetCount, 1)

  local detailTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = true,
  })
  awaitInspection(detailTicket)
  local detail = detailTicket:take()
  Assert.equal(detail.kind, "nsbta")
  Assert.equal(detail.status, "decoded")
  Assert.equal(detail.narcPath, "material.narc")
  Assert.equal(detail.payload:getString(), member)
  Assert.keySet(detail.structure, "animationCount,animations,format")
  Assert.equal(detail.structure.format, "NSBTA")
  Assert.equal(detail.structure.animationCount, 1)
  Assert.keySet(detail.structure.animations[1], "frameCount,name,targetCount")
  Assert.equal(detail.structure.animations[1].name, "en_sp1")
  Assert.equal(detail.structure.animations[1].frameCount, 8)
  Assert.equal(detail.structure.animations[1].targetCount, 1)
  producer:shutdown()
end

function T.member_inspection_projects_nsbtp_summary_and_detail()
  local runtime = require("portemon.runtime")
  local member = AnimationFixture.patPcMb()
  local archive = nativeNarc({ member })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTP",
    title = "INSPECTNSBTP",
    makerCode = "00",
    tree = { files = { { name = "pattern.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-nsbtp.nds", format = "nds",
  }, {
    {
      id = "inspection-nsbtp",
      label = "Fixture",
      displayName = "Inspection NSBTP cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-nsbtp")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local summaryTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(summaryTicket)
  local summary = summaryTicket:take()
  Assert.equal(summary.kind, "nsbtp")
  Assert.equal(summary.status, "decoded")
  Assert.keySet(summary.summary, "animationCount,format,frameCount,targetCount")
  Assert.equal(summary.summary.format, "NSBTP")
  Assert.equal(summary.summary.animationCount, 1)
  Assert.equal(summary.summary.frameCount, 68)
  Assert.equal(summary.summary.targetCount, 1)

  local detailTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = true,
  })
  awaitInspection(detailTicket)
  local detail = detailTicket:take()
  Assert.equal(detail.kind, "nsbtp")
  Assert.equal(detail.status, "decoded")
  Assert.equal(detail.narcPath, "pattern.narc")
  Assert.equal(detail.payload:getString(), member)
  Assert.keySet(detail.structure, "animationCount,animations,format")
  Assert.equal(detail.structure.format, "NSBTP")
  Assert.equal(detail.structure.animationCount, 1)
  Assert.keySet(detail.structure.animations[1], "frameCount,name,targetCount")
  Assert.equal(detail.structure.animations[1].name, "pc_mb")
  Assert.equal(detail.structure.animations[1].frameCount, 68)
  Assert.equal(detail.structure.animations[1].targetCount, 1)
  producer:shutdown()
end

function T.member_inspection_projects_nsbma_summary_and_detail()
  local runtime = require("portemon.runtime")
  local member = AnimationFixture.matFade()
  local archive = nativeNarc({ member })
  local bytes, meta = NdsBuilder.build({
    gameCode = "TSTM",
    title = "INSPECTNSBMA",
    makerCode = "00",
    tree = { files = { { name = "material.narc", content = archive } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-nsbma.nds", format = "nds",
  }, {
    {
      id = "inspection-nsbma",
      label = "Fixture",
      displayName = "Inspection NSBMA cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-nsbma")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local summaryTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = false,
  })
  awaitInspection(summaryTicket)
  local summary = summaryTicket:take()
  Assert.equal(summary.kind, "nsbma")
  Assert.equal(summary.status, "decoded")
  Assert.keySet(summary.summary, "animationCount,format,frameCount,targetCount")
  Assert.equal(summary.summary.format, "NSBMA")
  Assert.equal(summary.summary.animationCount, 1)
  Assert.equal(summary.summary.frameCount, 60)
  Assert.equal(summary.summary.targetCount, 1)

  local detailTicket = producer:inspectSource(verified.source, {
    kind = "member", fileId = 0, memberId = 0, detail = true,
  })
  awaitInspection(detailTicket)
  local detail = detailTicket:take()
  Assert.equal(detail.kind, "nsbma")
  Assert.equal(detail.status, "decoded")
  Assert.equal(detail.narcPath, "material.narc")
  Assert.equal(detail.payload:getString(), member)
  Assert.keySet(detail.structure, "animationCount,animations,format")
  Assert.equal(detail.structure.format, "NSBMA")
  Assert.equal(detail.structure.animationCount, 1)
  Assert.keySet(detail.structure.animations[1], "frameCount,name,targetCount")
  Assert.equal(detail.structure.animations[1].name, "psentry_rode")
  Assert.equal(detail.structure.animations[1].frameCount, 60)
  Assert.equal(detail.structure.animations[1].targetCount, 1)
  producer:shutdown()
end

function T.overlay_inspection_returns_detached_normalized_overlay_bytes()
  local runtime = require("portemon.runtime")
  local packed = string.char(
    0, 0xA0, string.byte("A"), string.byte("A"), string.byte("A"), 0x10,
    0x0E, 0, 0, 0x08, 2, 0, 0, 0
  )
  local bytes, meta = NdsBuilder.build({
    gameCode = "TST5",
    title = "INSPECTOVERLAY",
    makerCode = "00",
    overlays9 = { { content = packed, ramSize = 16, flags = 0x01000000 } },
    overlays7 = { "ARM7RAW" },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-overlay.nds", format = "nds",
  }, {
    {
      id = "inspection-overlay",
      label = "Fixture",
      displayName = "Inspection overlay cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-overlay")
  awaitVerified(admission)
  local verified = admission:takeSource()

  local ticket = producer:inspectSource(verified.source, {
    kind = "overlay", cpu = "arm9", overlayId = 0,
  })
  awaitInspection(ticket)
  local result = ticket:take()
  Assert.keySet(result,
    "bytes,decodedSha1,decodedSize,id,kind,normalization,ramAddress,rawSha1,rawSize,source",
    "overlay inspection returns the RomImage record schema")
  Assert.equal(result.kind, "arm9-overlay", "overlay inspection names its record kind")
  Assert.equal(result.id, "arm9-overlay:0", "overlay inspection names its record identity")
  Assert.equal(result.normalization, "backwards-lz", "compressed overlay reports backwards-lz")
  Assert.equal(result.rawSize, #packed, "overlay inspection reports the raw stored size")
  Assert.equal(result.decodedSize, 16, "overlay inspection reports normalized size")
  local function sha1Hex(data)
    return love.data.hash("sha1", data):gsub(".", function(value)
      return string.format("%02x", value:byte())
    end)
  end
  Assert.equal(result.rawSha1, sha1Hex(packed), "overlay inspection hashes the raw stored bytes")
  Assert.equal(result.decodedSha1, sha1Hex(string.rep("A", 16)),
    "overlay inspection hashes normalized bytes")
  Assert.equal(result.bytes:getString(), string.rep("A", 16), "overlay bytes are decompressed")
  Assert.equal(result.source.cpu, "arm9", "overlay source retains the selected CPU")
  Assert.equal(result.source.overlayId, 0, "overlay source retains the zero-based overlay identity")
  Assert.equal(result.source.fileId, 0, "overlay source reports its backing FAT identity")
  Assert.equal(result.source.ramSize, 16, "overlay source preserves the declared RAM size")
  Assert.isTrue(result.source.isCompressed, "overlay source preserves the compressed flag")
  Assert.equal(result.source.compressedSize, 0, "overlay source preserves the declared compressed size")
  local missing = producer:inspectSource(verified.source, {
    kind = "overlay", cpu = "arm9", overlayId = 1,
  })
  local deadline = love.timer.getTime() + 15
  local status = missing:status()
  while status.state ~= "failed" do
    Assert.isTrue(love.timer.getTime() < deadline, "missing overlay inspection must settle")
    love.timer.sleep(0.001)
    status = missing:status()
  end
  Assert.equal(status.error.code, "OUT_OF_RANGE", "missing overlay IDs retain checked bounds errors")
  local arm7 = producer:inspectSource(verified.source, {
    kind = "overlay", cpu = "arm7", overlayId = 0,
  })
  awaitInspection(arm7)
  local arm7Result = arm7:take()
  Assert.equal(arm7Result.kind, "arm7-overlay", "inspection selects the requested ARM7 overlay table")
  Assert.equal(arm7Result.id, "arm7-overlay:0")
  Assert.equal(arm7Result.normalization, "raw", "uncompressed overlay reports raw normalization")
  Assert.equal(arm7Result.rawSize, 7, "ARM7 overlay backing identity follows the source FAT")
  Assert.equal(arm7Result.source.fileId, 1, "ARM7 overlay source reports its FAT identity")
  Assert.isFalse(arm7Result.source.isCompressed, "uncompressed overlay source clears the flag")
  Assert.equal(arm7Result.bytes:getString(), "ARM7RAW", "uncompressed ARM7 overlay bytes remain unchanged")
  local legacyVersion = {
    id = "inspection-overlay",
    label = "Fixture",
    displayName = "Inspection overlay cartridge",
    sha1 = sha1Hex(bytes),
    gameCode = meta.gameCode,
    expectedSize = meta.romSize,
  }
  local legacyRom = assert(NdsRom.open(RomSource.fromString(bytes, "inspection-overlay.nds"), {
    forGameCode = function(code)
      return code == legacyVersion.gameCode and legacyVersion or nil
    end,
    forSha1 = function()
      return legacyVersion
    end,
  }))
  local function inspectSync(query)
    local queryTicket = producer:inspectSource(verified.source, query)
    awaitInspection(queryTicket)
    return queryTicket:take()
  end
  local nativeRecord = RomImage.new(legacyRom, inspectSync):overlay("arm9", 0)
  local legacyRecord = RomImage.new(legacyRom):overlay("arm9", 0)
  Assert.deepEqual(nativeRecord, legacyRecord,
    "RomImage overlay record over native inspection equals the legacy decoder record")
  legacyRom:release()
  producer:shutdown()
  Assert.equal(result.bytes:getString(), string.rep("A", 16), "detached overlay bytes survive source shutdown")
end

function T.arm9_inspection_matches_main_image_normalization()
  local runtime = require("portemon.runtime")
  local raw = string.char(
    0, 0xA0, string.byte("A"), string.byte("A"), string.byte("A"), 0x10,
    0x0E, 0, 0, 0x08, 2, 0, 0, 0
  )
  local bytes, meta = NdsBuilder.build({
    gameCode = "TST6",
    title = "INSPECTARM9",
    makerCode = "00",
    arm9 = raw,
    arm9Ram = 0x02000000,
    arm9Entry = 0x02000008,
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-arm9.nds", format = "nds",
  }, {
    {
      id = "inspection-arm9",
      label = "Fixture",
      displayName = "Inspection ARM9 cartridge",
      sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
        return string.format("%02x", value:byte())
      end),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-arm9")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local ticket = producer:inspectSource(verified.source, { kind = "arm9" })
  awaitInspection(ticket)
  local result = ticket:take()
  Assert.keySet(result,
    "bytes,decodedSha1,decodedSize,id,kind,normalization,ramAddress,rawSha1,rawSize,source",
    "ARM9 inspection uses the RomImage record schema")
  Assert.keySet(result.source, "entryAddress,offset", "ARM9 source evidence keeps its header fields")
  Assert.equal(result.kind, "arm9-main")
  Assert.equal(result.id, "arm9-main")
  Assert.equal(result.ramAddress, 0x02000000)
  Assert.equal(result.source.entryAddress, 0x02000008)
  Assert.equal(result.source.offset, 0x200)
  Assert.equal(result.rawSize, #raw)
  Assert.equal(result.decodedSize, 16)
  Assert.equal(result.normalization, "backwards-lz")
  Assert.equal(result.rawSha1, love.data.hash("sha1", raw):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end))
  Assert.equal(result.decodedSha1, love.data.hash("sha1", string.rep("A", 16)):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end))
  Assert.equal(result.bytes:getString(), string.rep("A", 16))
  producer:shutdown()
  Assert.equal(result.bytes:getString(), string.rep("A", 16), "detached ARM9 bytes survive source shutdown")
end

function T.arm9_inspection_keeps_raw_bytes_when_normalization_does_not_expand()
  local runtime = require("portemon.runtime")
  local raw = "ARM9RAW"
  local bytes, meta = NdsBuilder.build({
    gameCode = "TST7", title = "INSPECTARM9RAW", makerCode = "00", arm9 = raw,
  })
  local digest = love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes", data = bytes, displayName = "inspection-arm9-raw.nds", format = "nds",
  }, {
    { id = "inspection-arm9-raw", label = "Fixture", displayName = "Raw ARM9",
      sha1 = digest, gameCode = meta.gameCode, expectedSize = meta.romSize },
  }, "inspection-arm9-raw")
  awaitVerified(admission)
  local verified = admission:takeSource()
  local ticket = producer:inspectSource(verified.source, { kind = "arm9" })
  awaitInspection(ticket)
  local result = ticket:take()
  Assert.equal(result.normalization, "raw", "non-expanding or invalid backwards-LZ stays raw")
  Assert.equal(result.rawSize, #raw)
  Assert.equal(result.decodedSize, #raw)
  Assert.equal(result.rawSha1, love.data.hash("sha1", raw):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end))
  Assert.equal(result.decodedSha1, result.rawSha1)
  Assert.equal(result.bytes:getString(), raw)
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
