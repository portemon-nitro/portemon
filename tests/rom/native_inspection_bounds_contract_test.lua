-- Native inspection rejects zero-based FAT IDs outside the verified source.

local Assert = require("tests.support.Assert")
local NdsBuilder = require("tests.support.NdsBuilder")

local T = {}

local function sha1(bytes)
  return love.data.hash("sha1", bytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
end

local function await(ticket, expected, message)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = ticket:status()
    if status.state == expected then
      return status
    end
    Assert.isTrue(status.state ~= "failed" or expected == "failed", message .. ": " .. tostring(status.error and status.error.message))
    Assert.isTrue(love.timer.getTime() < deadline, message .. " must settle")
    love.timer.sleep(0.001)
  end
end

function T.file_inspection_rejects_a_fat_id_outside_the_verified_source()
  local runtime = require("portemon.runtime")
  local bytes, meta = NdsBuilder.build({
    gameCode = "INSP",
    title = "INSPECTBOUNDS",
    makerCode = "00",
    tree = { files = { { name = "only.bin", content = "one file" } } },
  })
  local producer = runtime.newProducer()
  local admission = producer:beginSource({
    kind = "bytes",
    data = bytes,
    displayName = "inspection-bounds.nds",
    format = "nds",
  }, {
    {
      id = "inspection-bounds",
      label = "Fixture",
      displayName = "Inspection bounds cartridge",
      sha1 = sha1(bytes),
      gameCode = meta.gameCode,
      expectedSize = meta.romSize,
    },
  }, "inspection-bounds")
  await(admission, "verified", "the synthetic source must verify")
  local source = admission:takeSource()
  local ticket = producer:inspectSource(source.source, { kind = "file", fileId = meta.fileCount })
  local failed = await(ticket, "failed", "an out-of-range FAT query must fail")
  Assert.equal(failed.error.code, "OUT_OF_RANGE", "native inspection classifies the invalid zero-based ID")
  Assert.isTrue(failed.error.message:find("outside the verified FAT") ~= nil, "the error identifies the checked FAT bound")
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
