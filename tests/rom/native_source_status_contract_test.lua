-- Source ticket status is detached and retains terminal identity.

local Assert = require("tests.support.Assert")
local NdsBuilder = require("tests.support.NdsBuilder")

local T = {}

local function sha1(bytes)
  return love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
end

local function awaitVerified(ticket)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = ticket:status()
    if status.state == "verified" then
      return status
    end
    Assert.isTrue(status.state ~= "failed", "synthetic source admission must succeed")
    Assert.isTrue(love.timer.getTime() < deadline, "source verification must settle")
    love.timer.sleep(0.001)
  end
end

function T.status_progress_and_descriptor_are_detached_and_survive_transfer()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "ST01",
    title = "STATUS",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "status fixture" } } },
  })
  local digest = sha1(bytes)
  local producer = runtime.newProducer()
  local input = {
    kind = "bytes",
    data = bytes,
    displayName = "status.nds",
    format = "nds",
  }
  local versions = {
    {
      id = "status-fixture",
      label = "Fixture",
      displayName = "Status cartridge",
      sha1 = digest,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }
  local ticket = producer:beginSource(input, versions, "status-fixture")
  Assert.throws(function()
    producer:beginSource(input, versions, "status-fixture")
  end, "verifying admission retains its producer slot")

  local verified = awaitVerified(ticket)
  Assert.equal(verified.stage, "verified", "status reports the settled intake stage")
  Assert.equal(verified.sourceName, "status.nds", "status preserves the source label")
  Assert.equal(verified.progress, 1, "verified intake reports completed progress")
  verified.descriptor.versionId = "mutated"
  verified.sourceName = "mutated"
  local detached = ticket:status()
  Assert.equal(detached.descriptor.versionId, "status-fixture", "status returns a detached descriptor")
  Assert.equal(detached.sourceName, "status.nds", "status returns a detached source name")

  ticket:takeSource()
  local complete = ticket:status()
  Assert.equal(complete.state, "complete", "source transfer settles the ticket")
  Assert.equal(complete.versionId, "status-fixture", "terminal status retains the selected edition")
  Assert.equal(complete.descriptor.romSha1, digest, "terminal status retains the verified source identity")
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
