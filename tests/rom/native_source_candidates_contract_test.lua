-- Automatic native selection among safe synthetic ZIP ROM candidates.

local Assert = require("tests.support.Assert")
local NdsBuilder = require("tests.support.NdsBuilder")
local ZipBuilder = require("tests.support.ZipBuilder")

local T = {}

local function sha1(bytes)
  return love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
end

local function awaitState(ticket, expected)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = ticket:status()
    if status.state == expected then
      return status
    end
    Assert.isTrue(status.state ~= "failed" or expected == "failed", "ZIP candidate intake must settle: " .. tostring(status.error and status.error.message))
    Assert.isTrue(love.timer.getTime() < deadline, "ZIP candidate selection must settle")
    love.timer.sleep(0.001)
  end
end

local function sourceInput(archive)
  return {
    kind = "bytes",
    data = archive,
    displayName = "candidates.zip",
    format = "zip",
  }
end

function T.unsupported_candidate_is_skipped_and_safe_names_choose_the_first_catalog_match()
  local runtime = require("portemon.runtime")
  local expected, meta = NdsBuilder.build({
    gameCode = "CA01",
    title = "CANDIDATE",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "accepted member" } } },
  })
  local archive = ZipBuilder.build({
    { name = "z-valid.nds", data = expected },
    { name = "0-unsupported.nds", data = "unsupported ROM" },
    { name = "unsafe/../ignored.nds", data = expected },
    { name = "notes.txt", data = "not a ROM" },
  })
  local producer = runtime.newProducer()
  local ticket = producer:beginSource(sourceInput(archive), {
    {
      id = "candidate",
      label = "Candidate",
      displayName = "Synthetic cartridge",
      sha1 = sha1(expected),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "candidate")
  local verified = awaitState(ticket, "verified")
  Assert.equal(verified.descriptor.zipEntry, "z-valid.nds", "selection skips unknown and unsafe names")
  Assert.equal(verified.descriptor.romSha1, sha1(expected), "the catalog hash selects the source")
  producer:shutdown()
end

function T.no_catalog_match_fails_without_accepting_an_unknown_member()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "CA02",
    title = "UNKNOWN",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "unknown member" } } },
  })
  local archive = ZipBuilder.build({
    { name = "z-unknown.nds", data = bytes },
    { name = "a-unknown.nds", data = bytes .. "different" },
  })
  local producer = runtime.newProducer()
  local ticket = producer:beginSource(sourceInput(archive), {
    {
      id = "unknown",
      label = "Unknown",
      displayName = "Unknown cartridge",
      sha1 = string.rep("0", 40),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, nil)
  local failed = awaitState(ticket, "failed")
  Assert.equal(failed.error.code, "SOURCE_MISMATCH", "an unknown member remains a rejected source")
  Assert.isTrue(failed.error.message:find("no NDS member") ~= nil, "the rejection identifies catalog mismatch")
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
