-- Shipping overlay integration through production composition: a real boot on
-- the real field map with the real selected preparation queue and the real
-- host overlay. Recording starts disabled, gameplay ticks advance through
-- the production runtime while the overlay samples real host frames and
-- drains real queue work, observed gates stay unavailable rather than
-- fabricated on a path with no gate seam, and gameplay progression is
-- unaffected. Label capture uses a stub graphics namespace so the
-- acceptance path attempts no GPU rendering.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = { "field-runtime", "map:7", "map-data:7", "audio-bank:730" },
    tags = { "field", "performance", "overlay" },
  },
  tests = {},
}

local MAP = "MAP_BURNED_TOWER_1F"

local function stubGraphics()
  local prints = {}
  local stub = {}
  function stub.getColor()
    return 1, 1, 1, 1
  end
  function stub.getBlendMode()
    return "alpha", "alphamultiply"
  end
  function stub.getShader()
    return nil
  end
  function stub.setShader() end
  function stub.getFont()
    return nil
  end
  function stub.setFont() end
  function stub.getScissor()
    return nil
  end
  function stub.setScissor() end
  function stub.push() end
  function stub.pop() end
  function stub.origin() end
  function stub.setBlendMode() end
  function stub.setColor() end
  function stub.rectangle() end
  function stub.line() end
  function stub.newFont()
    return {}
  end
  -- Colored label runs flatten to their visible text, matching the real
  -- graphics host contract that prints a color/string sequence as one row.
  function stub.print(text)
    if type(text) ~= "table" then
      prints[#prints + 1] = tostring(text)
      return
    end
    local parts = {}
    for _, part in ipairs(text) do
      if type(part) == "string" then
        parts[#parts + 1] = part
      end
    end
    prints[#prints + 1] = table.concat(parts)
  end
  return stub, prints
end

local function hasToken(text, token)
  return text:find(token, 1, true) ~= nil
end

local function lineWith(text, token)
  for entry in string.gmatch(text, "[^\n]+") do
    if entry:find(token, 1, true) then
      return entry
    end
  end
  return nil
end

function T.tests.host_overlay_and_queue_observation_follow_real_gameplay_without_driving_it()
  local overlayOk, overlayModule = pcall(require, "app.src.PerformanceOverlay")
  Assert.isTrue(
    overlayOk,
    "the host overlay module must load in the acceptance composition: " .. tostring(overlayModule)
  )
  Assert.isTrue(type(overlayModule.new) == "function", "the host overlay owns a process-lifetime constructor")
  local harness = AcceptanceHarness.new()
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = MAP,
    save = "fresh",
  })
  local overlay = nil
  local ok, err = xpcall(function()
    local runtime = assert(game.assetRuntime, "the production boot owns the selected asset runtime")
    local queue = assert(runtime.preparationQueue, "the selected runtime owns its preparation queue")
    Assert.isTrue(
      type(queue.setPerformanceRecording) == "function"
        and type(queue.performanceRecording) == "function"
        and type(queue.takePerformanceWork) == "function",
      "the selected preparation queue records bounded main-thread work beside its physical snapshot"
    )
    Assert.isFalse(queue:performanceRecording(), "ordinary gameplay starts with recording disabled")
    Assert.isNil(queue:takePerformanceWork(), "a disabled queue reports unknown work, never a fabricated zero")
    game:waitForFieldEntry()
    overlay = overlayModule.new()
    Assert.isTrue(
      type(overlay.observeAssetFrame) == "function",
      "the host overlay attaches observed foreground waits and measured main-thread work to its frame history"
    )
    overlay:setMode("full")
    queue:setPerformanceRecording(true)
    local startTick = game:snapshot().tick
    local drained = nil
    for step = 1, 30 do
      game:step()
      if step % 5 == 0 then
        overlay:sampleFrame(love.timer.getTime())
        local record = queue:takePerformanceWork()
        Assert.notNil(record, "an enabled queue drains its borrowed accumulator every frame")
        if drained == nil then
          drained = {
            preparationSeconds = record.preparationSeconds,
            preparationCount = record.preparationCount,
            preparationMaxSeconds = record.preparationMaxSeconds,
            realizationSeconds = record.realizationSeconds,
            realizationCount = record.realizationCount,
            realizationMaxSeconds = record.realizationMaxSeconds,
          }
        end
        overlay:observeAssetFrame(nil, nil, record)
      end
    end
    queue:setPerformanceRecording(false)
    Assert.isNil(queue:takePerformanceWork(), "disabling recording returns the queue to unknown work")
    Assert.notNil(drained, "real gameplay drains at least one accumulator")
    for _, key in ipairs({
      "preparationSeconds",
      "preparationCount",
      "preparationMaxSeconds",
      "realizationSeconds",
      "realizationCount",
      "realizationMaxSeconds",
    }) do
      Assert.isTrue(type(drained[key]) == "number" and drained[key] >= 0, "drained work carries a nonnegative " .. key)
    end
    Assert.isTrue(
      drained.preparationCount % 1 == 0 and drained.realizationCount % 1 == 0,
      "drained work counts whole scopes"
    )
    Assert.isTrue(
      drained.preparationMaxSeconds <= drained.preparationSeconds
        and drained.realizationMaxSeconds <= drained.realizationSeconds,
      "drained maxima never exceed their totals"
    )
    local stub, prints = stubGraphics()
    overlay:draw(stub, { x = 0, y = 0, width = 800, height = 600 }, 1)
    local full = table.concat(prints, "\n")
    Assert.notNil(lineWith(full, "FPS"), "frame pacing stays live through real gameplay")
    Assert.isTrue(hasToken(full, "Loading stalls"), "the full strip carries its observed wait section")
    local waits = assert(lineWith(full, "Loading stalls"), "the wait section publishes its headline over real gameplay")
    Assert.isTrue(
      hasToken(waits, "--"),
      "a path with no gate seam reads unavailable, never fabricated: " .. tostring(waits)
    )
    Assert.isTrue(game:snapshot().tick > startTick, "observation never stalls production progression")
    Assert.equal(game:renderAttempts(), 0, "the integration flow stops before GPU rendering")
  end, debug.traceback)
  if overlay ~= nil then
    pcall(function()
      overlay:release()
    end)
  end
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
