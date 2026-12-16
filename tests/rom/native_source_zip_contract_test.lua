-- Exact-member source intake over synthetic ZIP archives.

local Assert = require("tests.support.Assert")
local NdsBuilder = require("tests.support.NdsBuilder")
local ZipBuilder = require("tests.support.ZipBuilder")

local T = {}

local function sha1(bytes)
  return love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
end

local function catalog(bytes, meta)
  return {
    {
      id = "zip-fixture",
      label = "Fixture",
      displayName = "Synthetic ZIP cartridge",
      sha1 = sha1(bytes),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }
end

local function awaitState(ticket, expected, message)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = ticket:status()
    if status.state == expected then
      return status
    end
    Assert.isTrue(status.state ~= "failed" or expected == "failed", message .. ": " .. tostring(status.error))
    Assert.isTrue(love.timer.getTime() < deadline, message .. " must settle")
    love.timer.sleep(0.001)
  end
end

local function failureMessage(status)
  Assert.notNil(status.error, "failed source admission returns a structured error")
  Assert.equal(type(status.error.message), "string", "source admission error includes its context")
  return status.error.message
end

local function beginZip(producer, archive, entries, sourceCatalog)
  return producer:beginSource({
    kind = "bytes",
    data = archive,
    displayName = "fixture.zip",
    format = "zip",
    zipEntry = entries,
  }, sourceCatalog, "zip-fixture")
end

function T.exact_zip_member_verifies_and_transfers_the_selected_cartridge()
  local runtime = require("portemon.runtime")
  local nds, meta = NdsBuilder.build({
    gameCode = "ZP01",
    title = "ZIPFIXTURE",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "selected member" } } },
  })
  local archive = ZipBuilder.build({
    { name = "notes.txt", data = "not a cartridge" },
    { name = "nested/accepted.nds", data = nds },
    { name = "other.nds", data = "unsupported candidate" },
  })
  local producer = runtime.newProducer()
  local ticket = beginZip(producer, archive, "nested/accepted.nds", catalog(nds, meta))

  local verified = awaitState(ticket, "verified", "the exact ZIP member must verify")
  Assert.equal(verified.versionId, "zip-fixture", "the full member SHA-1 selects the catalog record")
  Assert.equal(verified.descriptor.kind, "zip", "the detached descriptor preserves ZIP intake")
  Assert.equal(verified.descriptor.zipEntry, "nested/accepted.nds", "the descriptor records the selected member")
  Assert.equal(verified.descriptor.size, meta.romSize, "the descriptor reports the uncompressed cartridge size")
  local taken = ticket:takeSource()
  Assert.equal(taken.descriptor.romSha1, sha1(nds), "the transferred descriptor carries the verified member hash")
  Assert.equal(ticket:status().state, "complete", "source ownership transfer settles the ticket")
  producer:shutdown()
end

function T.zip_hash_crc_duplicate_and_missing_member_errors_do_not_select_a_fallback()
  local runtime = require("portemon.runtime")
  local nds, meta = NdsBuilder.build({
    gameCode = "ZP02",
    title = "ZIPERRORS",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "hash fixture" } } },
  })
  local sourceCatalog = catalog(nds, meta)
  local producer = runtime.newProducer()

  local wrongHashCatalog = catalog(nds, meta)
  wrongHashCatalog[1].sha1 = string.rep("0", 40)
  local wrongHash = beginZip(
    producer,
    ZipBuilder.build({ { name = "selected.nds", data = nds }, { name = "fallback.nds", data = nds } }),
    "selected.nds",
    wrongHashCatalog
  )
  local hashFailure = awaitState(wrongHash, "failed", "a mismatched member hash must fail")
  Assert.isTrue(failureMessage(hashFailure):find("SHA%-1") ~= nil, "hash rejection names the mismatched SHA-1")

  local duplicate = beginZip(
    producer,
    ZipBuilder.build({
      { name = "selected.nds", data = nds },
      { name = "selected.nds", data = nds },
    }),
    "selected.nds",
    sourceCatalog
  )
  local duplicateFailure = awaitState(duplicate, "failed", "duplicate selected member names must fail")
  Assert.isTrue(failureMessage(duplicateFailure):find("duplicate selected") ~= nil, "ambiguous member rejection is reported")

  local archive = ZipBuilder.build({ { name = "selected.nds", data = nds } })
  local centralOffset = 30 + #"selected.nds" + #nds
  local crcByte = archive:byte(centralOffset + 17)
  local badCrc = archive:sub(1, centralOffset + 16)
    .. string.char((crcByte + 1) % 256)
    .. archive:sub(centralOffset + 18)
  local crcFailure = awaitState(
    beginZip(producer, badCrc, "selected.nds", sourceCatalog),
    "failed",
    "a corrupt ZIP CRC must fail"
  )
  Assert.isTrue(failureMessage(crcFailure):find("checksum") ~= nil, "CRC rejection is reported as an integrity failure")

  local missingFailure = awaitState(
    beginZip(producer, ZipBuilder.build({ { name = "fallback.nds", data = nds } }), "selected.nds", sourceCatalog),
    "failed",
    "a missing exact ZIP member must fail"
  )
  Assert.isTrue(failureMessage(missingFailure):find("missing") ~= nil, "missing-member rejection does not pick a fallback")
  producer:shutdown()
end

function T.live_verified_admission_rejects_a_second_source_until_transfer()
  local runtime = require("portemon.runtime")
  local nds, meta = NdsBuilder.build({
    gameCode = "ZP03",
    title = "ZIPBUSY",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "busy fixture" } } },
  })
  local producer = runtime.newProducer()
  local live = producer:beginSource({
    kind = "bytes",
    data = nds,
    displayName = "live.nds",
    format = "nds",
  }, catalog(nds, meta), "zip-fixture")
  awaitState(live, "verified", "the first admission must verify")

  local secondError = Assert.throws(function()
    producer:beginSource({
      kind = "bytes",
      data = nds,
      displayName = "second.nds",
      format = "nds",
    }, catalog(nds, meta), "zip-fixture")
  end, "a verified but untransferred source keeps source intake busy")
  Assert.isTrue(tostring(secondError):find("another source admission is still live") ~= nil, "busy admission reports the live owner")

  live:takeSource()
  Assert.equal(live:status().state, "complete", "taking the source releases the admission occupancy")
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
