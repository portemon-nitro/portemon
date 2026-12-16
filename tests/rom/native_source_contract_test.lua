-- Native admission of a caller-owned synthetic cartridge.

local Assert = require("tests.support.Assert")
local NdsBuilder = require("tests.support.NdsBuilder")

local T = {}

local function awaitVerified(ticket)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = ticket:status()
    if status.state == "verified" then
      return status
    end
    Assert.isTrue(status.state ~= "failed", "synthetic cartridge verification must succeed: " .. tostring(status.error))
    Assert.isTrue(status.state ~= "cancelled", "synthetic cartridge verification must remain live")
    Assert.isTrue(love.timer.getTime() < deadline, "native cartridge verification must settle")
    love.timer.sleep(0.001)
  end
end

function T.direct_source_intake_verifies_and_transfers_one_immutable_cartridge()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "TST1",
    title = "SYNTHETIC",
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "inspection fixture" } } },
  })
  local sha1 = love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local catalog = {
    {
      id = "fixture",
      label = "Fixture",
      displayName = "Synthetic cartridge",
      sha1 = sha1,
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }
  local producer = runtime.newProducer()
  Assert.isTrue(type(producer.beginSource) == "function", "the runtime producer admits a direct source ticket")
  local ticket = producer:beginSource({
    kind = "bytes",
    data = bytes,
    displayName = "synthetic.nds",
    format = "nds",
  }, catalog, "fixture")

  local verified = awaitVerified(ticket)
  Assert.equal(verified.versionId, "fixture", "the catalog's full digest selects the synthetic edition")
  Assert.equal(verified.descriptor.romSha1, sha1, "the detached source descriptor reports the verified digest")
  Assert.equal(verified.descriptor.size, meta.romSize, "the descriptor reports the checked source size")
  local taken = ticket:takeSource()
  Assert.equal(taken.descriptor.versionId, "fixture", "direct source transfer retains its selected identity")
  Assert.equal(taken.descriptor.kind, "nds", "the descriptor preserves the original source kind")
  Assert.equal(ticket:status().state, "complete", "taking a direct source settles its ticket")
  Assert.throws(function()
    ticket:takeSource()
  end, "verified source ownership transfers once")

  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
