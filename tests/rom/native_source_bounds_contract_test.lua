-- Checked native admission rejects malformed cartridge tables.

local Assert = require("tests.support.Assert")
local NdsBuilder = require("tests.support.NdsBuilder")

local T = {}

local function sha1(bytes)
  return love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
end

local function catalog(bytes, meta)
  return {
    {
      id = "malformed",
      label = "Fixture",
      displayName = "Malformed synthetic cartridge",
      sha1 = sha1(bytes),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }
end

local function awaitFailed(ticket)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = ticket:status()
    if status.state == "failed" then
      return status
    end
    Assert.isTrue(love.timer.getTime() < deadline, "malformed cartridge admission must settle")
    love.timer.sleep(0.001)
  end
end

local function rejects(runtime, corrupt, label)
  local bytes, meta = NdsBuilder.build({
    gameCode = "BD01",
    title = label,
    makerCode = "00",
    tree = { files = { { name = "sample.bin", content = "table fixture" } } },
    corrupt = corrupt,
  })
  local producer = runtime.newProducer()
  local ticket = producer:beginSource({
    kind = "bytes",
    data = bytes,
    displayName = label .. ".nds",
    format = "nds",
  }, catalog(bytes, meta), "malformed")
  local status = awaitFailed(ticket)
  Assert.equal(status.error.code, "CODEC", "malformed native cartridge tables map to codec errors")
  producer:shutdown()
end

function T.fat_and_fnt_section_bounds_are_validated_before_index_publication()
  local runtime = require("portemon.runtime")
  rejects(runtime, { sectionOutOfRange = true }, "FNT bounds")
  rejects(runtime, { fatNotDiv8 = true }, "FAT bounds")
end

return { metadata = { capabilities = {} }, tests = T }
