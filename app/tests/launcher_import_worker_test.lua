-- The queued importer borrows the invocation producer: construction without
-- it is refused, and native ticket outcomes stay truthful.

local Assert = require("tests.support.Assert")
local RomImporter = require("romdump.src.source.RomImporter")

local T = {}

function T.importer_requires_the_injected_native_producer()
  local admitted, importer = pcall(function()
    return RomImporter.new({ expectedVersionId = "soulsilver" })
  end)
  Assert.isTrue(not admitted or importer == nil, "the importer refuses construction without its producer")
end

function T.queued_unreadable_source_fails_terminally_through_the_native_ticket()
  local producer = require("portemon.runtime").newProducer()
  local ok, err = pcall(function()
    local importer = RomImporter.new({ producer = producer, expectedVersionId = "soulsilver" })
    importer:queuePath("/definitely/missing/portemon-import.nds")
    local deadline = love.timer.getTime() + 30
    while true do
      importer:update()
      local status = importer:status()
      if status.state == RomImporter.STATES.ERROR then
        Assert.isFalse(status.canCancel, "a terminal import failure is not cancellable")
        break
      end
      Assert.isTrue(
        status.state ~= RomImporter.STATES.COMPLETE,
        "an unreadable source never completes or publishes"
      )
      Assert.isTrue(love.timer.getTime() < deadline, "the queued import settles")
      love.timer.sleep(0.001)
    end
    if type(importer.close) == "function" then
      importer:close()
    elseif type(importer.dispose) == "function" then
      importer:dispose()
    end
  end)
  producer:shutdown()
  if not ok then
    error(err, 0)
  end
end

return { tests = T }
