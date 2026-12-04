-- Host overlay rendering through the real offscreen graphics host: one top
-- safe-area strip at wide sizes, a compact two-line wrap on narrow screens,
-- paint confined to the published safe rectangle on every layout, host
-- color/scissor/font/canvas state usable after every draw, nothing painted
-- while off or while the drawable is invalid, and one overlay instance
-- serving every layout from its shared history.

local Assert = require("tests.support.Assert")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")

local T = {}

local function overlayModule()
  local ok, module = pcall(require, "app.src.PerformanceOverlay")
  Assert.isTrue(ok, "the host frame overlay owns process-lifetime measurement and drawing: " .. tostring(module))
  Assert.isTrue(type(module.new) == "function", "the host frame overlay exposes a process constructor")
  return module
end

local function feed(overlay, start, dt, count)
  local now = start
  for _ = 1, count do
    now = now + dt
    overlay:sampleFrame(now)
  end
  return now
end

local function quantize(value)
  return math.floor(value * 255 + 0.5)
end

-- Records overlay text calls while letting them reach the driver, so the
-- same draw feeds both the label and the pixel confinement scan. Colored
-- label runs flatten to their visible text; geometry still reaches the
-- driver untouched.
local function flattenPrint(text)
  if type(text) ~= "table" then
    return tostring(text)
  end
  local parts = {}
  for _, part in ipairs(text) do
    if type(part) == "string" then
      parts[#parts + 1] = part
    end
  end
  return table.concat(parts)
end

local function paintLabels(fn)
  local graphics = love.graphics
  local texts = {}
  local originalPrint = graphics.print
  graphics.print = function(text, x, y, ...)
    texts[#texts + 1] = flattenPrint(text)
    return originalPrint(text, x, y, ...)
  end
  local ok, err = pcall(fn)
  graphics.print = originalPrint
  if not ok then
    error(err, 0)
  end
  return texts
end

local function numbersIn(text)
  local values = {}
  for digits in string.gmatch(text, "%d+%.?%d*") do
    values[#values + 1] = tonumber(digits)
  end
  return values
end

local function labelsHaveNumberNear(texts, expected, tolerance)
  for _, text in ipairs(texts) do
    for _, value in ipairs(numbersIn(text)) do
      if math.abs(value - expected) <= tolerance then
        return true
      end
    end
  end
  return false
end

local function drawToCanvas(scope, overlay, rect, canvasWidth, canvasHeight, clear)
  local canvas = scope:own(love.graphics.newCanvas(canvasWidth, canvasHeight))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(clear[1], clear[2], clear[3], clear[4])
  local ok, err = pcall(function()
    overlay:draw(love.graphics, rect, 1)
  end)
  love.graphics.setCanvas()
  Assert.isTrue(ok, "the overlay draw must not throw: " .. tostring(err))
  return scope:own(canvas:newImageData())
end

-- Counts painted pixels on a coarse grid: every painted sample must lie
-- inside the published safe rectangle, and the painted row band measures
-- the strip layout (one row wide, two short lines narrow).
local function scanPaint(image, canvasWidth, canvasHeight, clear, rect, step)
  local background = { quantize(clear[1]), quantize(clear[2]), quantize(clear[3]) }
  local minY, maxY, count, leaks = nil, nil, 0, 0
  for y = 0, canvasHeight - 1, step do
    for x = 0, canvasWidth - 1, step do
      local r, g, b = image:getPixel(x, y)
      if quantize(r) ~= background[1] or quantize(g) ~= background[2] or quantize(b) ~= background[3] then
        count = count + 1
        if minY == nil or y < minY then
          minY = y
        end
        if maxY == nil or y > maxY then
          maxY = y
        end
        if x < rect.x or y < rect.y or x >= rect.x + rect.width or y >= rect.y + rect.height then
          leaks = leaks + 1
        end
      end
    end
  end
  return { minY = minY, maxY = maxY, count = count, leaks = leaks }
end

local CLEAR = { 0.35, 0.11, 0.55, 1 }

function T.wide_safe_area_confines_one_native_strip(scope)
  local overlay = overlayModule().new()
  overlay:setMode("simple")
  feed(overlay, 20000, 1 / 60, 600)
  local rect = { x = 0, y = 0, width = 800, height = 600 }
  local texts = paintLabels(function()
    local image = drawToCanvas(scope, overlay, rect, 800, 600, CLEAR)
    local painted = scanPaint(image, 800, 600, CLEAR, rect, 2)
    Assert.isTrue(painted.count > 200, "the enabled overlay paints its strip and graph")
    Assert.equal(painted.leaks, 0, "all overlay paint stays inside the published safe rectangle")
    Assert.notNil(painted.minY, "painted rows exist")
    Assert.notNil(painted.maxY, "painted rows exist")
    Assert.isTrue(painted.minY <= 20, "the strip rides the top safe area")
    Assert.isTrue(painted.maxY - painted.minY <= 44, "a wide safe area carries one strip row with its graph")
  end)
  Assert.isTrue(#texts > 0, "the wide strip labels its frame pacing")
  Assert.isTrue(labelsHaveNumberNear(texts, 60, 2), "the wide strip averages the sampled rate")
  overlay:release()
end

function T.narrow_portrait_wraps_without_clipping(scope)
  local overlay = overlayModule().new()
  overlay:setMode("simple")
  feed(overlay, 21000, 1 / 60, 600)
  local rect = { x = 0, y = 0, width = 320, height = 480 }
  local texts = paintLabels(function()
    local image = drawToCanvas(scope, overlay, rect, 320, 480, CLEAR)
    local painted = scanPaint(image, 320, 480, CLEAR, rect, 2)
    Assert.isTrue(painted.count > 100, "the narrow layout still paints metrics and graph")
    Assert.equal(painted.leaks, 0, "wrapped paint stays inside the narrow safe rectangle")
    Assert.notNil(painted.minY, "painted rows exist")
    Assert.notNil(painted.maxY, "painted rows exist")
    Assert.isTrue(painted.maxY - painted.minY <= 100, "a narrow safe area wraps to two short lines at most")
  end)
  Assert.isTrue(#texts > 0, "the narrow layout keeps its labels")
  Assert.isTrue(labelsHaveNumberNear(texts, 60, 2), "the narrow layout averages the sampled rate")
  overlay:release()
end

function T.offset_safe_rect_confines_all_paint(scope)
  local overlay = overlayModule().new()
  overlay:setMode("simple")
  feed(overlay, 22000, 1 / 60, 600)
  local rect = { x = 64, y = 40, width = 512, height = 300 }
  local image = drawToCanvas(scope, overlay, rect, 800, 600, CLEAR)
  local painted = scanPaint(image, 800, 600, CLEAR, rect, 3)
  Assert.isTrue(painted.count > 100, "the offset layout paints its strip and graph")
  Assert.equal(painted.leaks, 0, "no overlay paint escapes an offset safe rectangle")
  overlay:release()
end

function T.host_color_and_scissor_stay_usable_after_overlay_paint(scope)
  local overlay = overlayModule().new()
  overlay:setMode("full")
  feed(overlay, 23000, 1 / 60, 600)
  local rect = { x = 0, y = 0, width = 800, height = 600 }
  local canvas = scope:own(love.graphics.newCanvas(800, 600))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(CLEAR[1], CLEAR[2], CLEAR[3], CLEAR[4])
  love.graphics.setColor(1, 0, 0, 1)
  love.graphics.setScissor(0, 0, 800, 600)
  local beforeFont = love.graphics.getFont()
  local beforeStack = love.graphics.getStackDepth and love.graphics.getStackDepth() or nil
  local ok, err = pcall(function()
    overlay:draw(love.graphics, rect, 1)
  end)
  Assert.isTrue(ok, "the overlay draw must not throw: " .. tostring(err))
  -- The host continues without resetting anything: the surviving color and
  -- scissor are the driver's own, not remembered values.
  love.graphics.rectangle("fill", 0, 0, 800, 600)
  love.graphics.setCanvas()
  Assert.isTrue(love.graphics.getFont() == beforeFont, "the overlay draw restores the host font")
  if beforeStack ~= nil then
    Assert.equal(love.graphics.getStackDepth(), beforeStack, "the overlay draw balances the host graphics stack")
  end
  local image = scope:own(canvas:newImageData())
  local r, g, b = image:getPixel(2, 2)
  Assert.equal(quantize(r), 255, "the host color survives overlay paint at the driver level")
  Assert.equal(quantize(g), 0, "the host color survives overlay paint at the driver level")
  Assert.equal(quantize(b), 0, "the host color survives overlay paint at the driver level")
  local fr, fg, fb = image:getPixel(798, 598)
  Assert.equal(quantize(fr), 255, "the host scissor survives overlay paint at the driver level")
  Assert.equal(quantize(fg), 0, "the host scissor survives overlay paint at the driver level")
  Assert.equal(quantize(fb), 0, "the host scissor survives overlay paint at the driver level")
  love.graphics.setScissor()
  overlay:release()
end

function T.off_and_invalid_drawables_paint_nothing(scope)
  local overlay = overlayModule().new()
  local rect = { x = 0, y = 0, width = 800, height = 600 }
  local dark = drawToCanvas(scope, overlay, rect, 800, 600, CLEAR)
  local idle = scanPaint(dark, 800, 600, CLEAR, rect, 4)
  Assert.equal(idle.count, 0, "off paints no overlay geometry or text")
  overlay:setMode("simple")
  local invalid = { x = 0, y = 0, width = 0, height = 600 }
  local texts = paintLabels(function()
    local skipped = drawToCanvas(scope, overlay, invalid, 800, 600, CLEAR)
    local blank = scanPaint(skipped, 800, 600, CLEAR, rect, 4)
    Assert.equal(blank.count, 0, "an invalid drawable skips overlay paint without throwing")
  end)
  Assert.equal(#texts, 0, "an invalid drawable publishes no overlay labels")
  overlay:release()
end

function T.suspension_keeps_the_gap_off_the_timeline(scope)
  local overlay = overlayModule().new()
  overlay:setMode("full")
  local now = feed(overlay, 24000, 1 / 60, 600)
  overlay:suspend()
  now = now + 3600
  overlay:sampleFrame(now)
  now = now + 1 / 60
  overlay:sampleFrame(now)
  feed(overlay, now, 1 / 60, 120)
  local rect = { x = 0, y = 0, width = 800, height = 600 }
  local texts = paintLabels(function()
    local image = drawToCanvas(scope, overlay, rect, 800, 600, CLEAR)
    local painted = scanPaint(image, 800, 600, CLEAR, rect, 4)
    Assert.isTrue(painted.count > 100, "the overlay keeps painting after the discontinuity")
  end)
  Assert.isFalse(labelsHaveNumberNear(texts, 3600 * 1000, 3600 * 500), "the covered gap never becomes a frame sample")
  overlay:release()
end

-- The full preset extends the shared frame strip with worker and resource
-- rows: current occupancy, queue urgency, sampled utilization, throughput,
-- oldest wait, failures, held payload, and labeled memory, all bounded and
-- confined to the safe rectangle on every layout. Stale or missing snapshots
-- read as unavailable, never as idle zero, and sampling never fabricates
-- history.
function T.full_worker_rows_report_bounded_labels_over_shared_history(scope)
  local overlay = overlayModule().new()
  Assert.isTrue(
    type(overlay.setWorkerSnapshots) == "function",
    "the overlay owns worker snapshot intake beside its frame history"
  )
  overlay:setMode("full")
  local base = love.timer.getTime()
  feed(overlay, base, 1 / 60, 600)
  local rect = { x = 0, y = 0, width = 800, height = 600 }
  local function joinedTexts()
    local texts = paintLabels(function()
      drawToCanvas(scope, overlay, rect, 800, 600, CLEAR)
    end)
    return table.concat(texts, "\n")
  end
  local function lineWith(text, token)
    local needle = token:lower()
    for entry in string.gmatch(text:lower(), "[^\n]+") do
      if entry:find(needle, 1, true) then
        return entry
      end
    end
    return nil
  end
  local function hasToken(text, token)
    return text:lower():find(token:lower(), 1, true) ~= nil
  end
  local function lineNumbers(text, token)
    local line = lineWith(text, token)
    Assert.notNil(line, "the full strip labels " .. token)
    local values = numbersIn(line)
    Assert.isTrue(#values > 0, "the " .. token .. " line carries numbers")
    return line, values
  end
  local function compilerSample(now, completed, failed)
    return {
      busy = 3,
      limit = 4,
      workers = 4,
      requiredQueued = 1,
      backgroundQueued = 11,
      activeKinds = { map = 2, intro = 1 },
      completed = completed,
      failed = failed,
      oldestRequiredSeconds = 1.4,
      pendingPublications = 0,
    }
  end
  local function preparationSample()
    return {
      busy = 6,
      limit = 8,
      workers = 6,
      requiredQueued = 0,
      backgroundQueued = 3,
      activeKinds = { mesh = 2, image = 1, ["image-derivative"] = 1, g4tx = 1, source = 1 },
      completed = 0,
      failed = 0,
      oldestRequiredSeconds = nil,
      readyPayloadBytes = 2 * 1024 * 1024,
    }
  end
  overlay:setWorkerSnapshots(nil, nil, base + 10)
  local missing = joinedTexts()
  Assert.isTrue(hasToken(missing, "compiler"), "the compiler row exists before any snapshot")
  Assert.isTrue(hasToken(missing, "prep"), "the preparation row exists before any snapshot")
  local missingCompiler = assert(lineWith(missing, "compiler"), "the compiler row exists")
  Assert.isTrue(hasToken(missingCompiler, "--"), "missing snapshots read as unavailable")
  Assert.equal(#numbersIn(missingCompiler), 0, "missing snapshots never fabricate idle zero")
  local graphics = love.graphics
  local originalStats = graphics.getStats
  graphics.getStats = function()
    return { texturememory = 4 * 1024 * 1024 }
  end
  local memoryOk, memoryErr = pcall(function()
    local memory = joinedTexts()
    local heapLine = assert(lineWith(memory, "lua heap"), "the full strip labels the main heap")
    local heapNumbers = numbersIn(heapLine)
    Assert.isTrue(#heapNumbers > 0 and heapNumbers[1] > 0, "the heap label carries a positive size")
    local textureLine = assert(lineWith(memory, "texture"), "the full strip labels texture memory")
    Assert.isTrue(labelsHaveNumberNear({ textureLine }, 4, 0.3), "the texture label reports the sampled estimate")
    graphics.getStats = function()
      return { texturememory = 8 * 1024 * 1024 }
    end
    local cached = joinedTexts()
    local cachedLine = assert(lineWith(cached, "texture"), "the texture label persists")
    Assert.isTrue(labelsHaveNumberNear({ cachedLine }, 4, 0.3), "memory resamples at most once per second")
    feed(overlay, base + 10, 1 / 60, 90)
    local refreshed = joinedTexts()
    local refreshedLine = assert(lineWith(refreshed, "texture"), "the texture label refreshes")
    Assert.isTrue(labelsHaveNumberNear({ refreshedLine }, 8, 0.3), "the texture label follows the next sample")
  end)
  graphics.getStats = originalStats
  if not memoryOk then
    error(memoryErr, 0)
  end
  for step = 0, 20 do
    local now = base + step * 0.5
    overlay:setWorkerSnapshots(compilerSample(now, 5 * step, step >= 10 and 7 or 0), preparationSample(), now)
  end
  local full = joinedTexts()
  local compilerLine = assert(lineWith(full, "compiler"), "the full strip carries the compiler row")
  Assert.isTrue(hasToken(compilerLine, "busy"), "the compiler row carries sampled occupancy")
  Assert.isTrue(hasToken(compilerLine, "/s"), "the compiler row carries throughput")
  Assert.isTrue(hasToken(compilerLine, "fail"), "the compiler row carries failures")
  Assert.isTrue(hasToken(compilerLine, "oldest"), "the compiler row carries the oldest wait")
  Assert.isTrue(labelsHaveNumberNear({ compilerLine }, 75, 2), "constant load weights to its share")
  Assert.isTrue(labelsHaveNumberNear({ compilerLine }, 10, 0.5), "completions over covered time pace")
  Assert.isTrue(labelsHaveNumberNear({ compilerLine }, 1.4, 0.2), "the oldest wait survives sampling")
  Assert.isTrue(labelsHaveNumberNear({ compilerLine }, 7, 0.5), "failures count over the window")
  local preparationLine = assert(lineWith(full, "prep"), "the full strip carries the preparation row")
  Assert.isTrue(hasToken(preparationLine, "ready"), "the preparation row carries held payload bytes")
  Assert.isTrue(labelsHaveNumberNear({ preparationLine }, 2, 0.5), "held payload reports in whole units")
  Assert.isTrue(hasToken(full, "+2"), "more than three kinds collapse with a remainder")
  local lowLine = assert(lineWith(full, "p99"), "the full strip labels the high percentile")
  Assert.isTrue(labelsHaveNumberNear({ lowLine }, 16.7, 1), "the percentile tracks the sampled frame time")
  Assert.isTrue(hasToken(full, "worst"), "the full strip keeps the worst raw frame")
  Assert.isFalse(hasToken(full, ".lua"), "no worker label leaks a file path")
  Assert.isFalse(hasToken(full, "data/"), "no worker label leaks a generated path")
  Assert.isFalse(hasToken(full, "heartgold"), "no worker label leaks an installed identity")
  local probe = compilerSample(base + 10, 100, 7)
  overlay:setWorkerSnapshots(probe, preparationSample(), base + 10)
  probe.busy = 99
  probe.completed = 999
  local copied = joinedTexts()
  local copiedCompiler = assert(lineWith(copied, "compiler"), "the compiler row persists")
  Assert.isFalse(
    labelsHaveNumberNear({ copiedCompiler }, 99, 0.5),
    "later caller mutations never rewrite received snapshots"
  )
  Assert.isTrue(
    labelsHaveNumberNear({ copiedCompiler }, 10, 1),
    "a repeated receipt at the same time keeps the paced rate"
  )
  local tall = overlayModule().new()
  tall:setMode("full")
  feed(tall, base, 1 / 60, 600)
  tall:setWorkerSnapshots(compilerSample(base + 10, 100, 7), preparationSample(), base + 10)
  local function geometryCalls(limit, busy)
    local lines, rectangles = 0, 0
    local originalLine, originalRectangle = graphics.line, graphics.rectangle
    graphics.line = function(...)
      lines = lines + 1
      return originalLine(...)
    end
    graphics.rectangle = function(...)
      rectangles = rectangles + 1
      return originalRectangle(...)
    end
    local ok, err = pcall(function()
      tall:setWorkerSnapshots({
        busy = busy,
        limit = limit,
        workers = limit,
        requiredQueued = 0,
        backgroundQueued = 0,
        activeKinds = { mesh = busy },
        completed = 0,
        failed = 0,
        oldestRequiredSeconds = nil,
        pendingPublications = 0,
      }, nil, base + 10)
      local image = drawToCanvas(scope, tall, rect, 800, 600, CLEAR)
      local painted = scanPaint(image, 800, 600, CLEAR, rect, 3)
      Assert.equal(painted.leaks, 0, "all full-strip paint stays inside the safe rectangle")
      Assert.isTrue(painted.count > 100, "the full strip paints its rows and graph")
    end)
    graphics.line, graphics.rectangle = originalLine, originalRectangle
    if not ok then
      error(err, 0)
    end
    return lines + rectangles
  end
  Assert.equal(geometryCalls(64, 64), geometryCalls(128, 128), "slot bars stay bounded while the worker budget grows")
  tall:release()
  overlay:setWorkerSnapshots(nil, nil, base + 12)
  feed(overlay, base + 11.5, 1 / 60, 360)
  local stale = joinedTexts()
  Assert.isTrue(hasToken(stale, "compiler"), "stale snapshots keep their rows")
  Assert.isTrue(hasToken(lineWith(stale, "compiler"), "--"), "stale snapshots read as unavailable")
  Assert.isTrue(labelsHaveNumberNear({ stale }, 60, 2), "the frame strip survives stale worker data")
  local narrow = { x = 0, y = 0, width = 320, height = 480 }
  overlay:setWorkerSnapshots(compilerSample(base + 20, 200, 7), preparationSample(), base + 20)
  feed(overlay, base + 17.5, 1 / 60, 180)
  local narrowTexts = paintLabels(function()
    local image = drawToCanvas(scope, overlay, narrow, 320, 480, CLEAR)
    local painted = scanPaint(image, 320, 480, CLEAR, narrow, 3)
    Assert.isTrue(painted.count > 100, "the narrow layout still paints worker rows and graph")
    Assert.equal(painted.leaks, 0, "wrapped paint stays inside the narrow safe rectangle")
  end)
  Assert.isTrue(#narrowTexts > 0, "the narrow layout keeps its labels")
  Assert.isTrue(hasToken(table.concat(narrowTexts, "\n"), "compiler"), "the narrow layout keeps worker rows")
  local simple = overlayModule().new()
  simple:setMode("simple")
  feed(simple, base, 1 / 60, 600)
  local simpleTexts = paintLabels(function()
    local image = drawToCanvas(scope, simple, rect, 800, 600, CLEAR)
    local painted = scanPaint(image, 800, 600, CLEAR, rect, 3)
    Assert.isTrue(painted.count > 100, "the simple strip still paints")
    Assert.equal(painted.leaks, 0, "simple paint stays inside the safe rectangle")
  end)
  local simpleJoined = table.concat(simpleTexts, "\n")
  Assert.isFalse(hasToken(simpleJoined, "compiler"), "worker rows never leak into the simple preset")
  Assert.isFalse(hasToken(simpleJoined, "busy"), "worker occupancy never leaks into the simple preset")
  Assert.isFalse(hasToken(simpleJoined, "lua heap"), "resource rows never leak into the simple preset")
  simple:release()
  overlay:release()
end

function T.one_instance_paints_every_layout_from_shared_history(scope)
  local overlay = overlayModule().new()
  overlay:setMode("simple")
  feed(overlay, 25000, 1 / 60, 600)
  local wide = { x = 0, y = 0, width = 800, height = 600 }
  local narrow = { x = 0, y = 0, width = 320, height = 480 }
  local wideTexts = paintLabels(function()
    local image = drawToCanvas(scope, overlay, wide, 800, 600, CLEAR)
    local painted = scanPaint(image, 800, 600, CLEAR, wide, 4)
    Assert.isTrue(painted.count > 100, "the shared instance paints the wide layout")
  end)
  Assert.isTrue(labelsHaveNumberNear(wideTexts, 60, 2), "the wide layout averages the shared history")
  local narrowTexts = paintLabels(function()
    local image = drawToCanvas(scope, overlay, narrow, 320, 480, CLEAR)
    local painted = scanPaint(image, 320, 480, CLEAR, narrow, 4)
    Assert.isTrue(painted.count > 50, "the same instance paints the narrow layout")
  end)
  Assert.isTrue(labelsHaveNumberNear(narrowTexts, 60, 2), "the narrow layout averages the same history")
  overlay:setMode("full")
  paintLabels(function()
    local image = drawToCanvas(scope, overlay, wide, 800, 600, CLEAR)
    local painted = scanPaint(image, 800, 600, CLEAR, wide, 4)
    Assert.isTrue(painted.count > 100, "the full preset paints from the shared history")
  end)
  overlay:setMode("off")
  local dark = drawToCanvas(scope, overlay, wide, 800, 600, CLEAR)
  local idle = scanPaint(dark, 800, 600, CLEAR, wide, 4)
  Assert.equal(idle.count, 0, "leaving the overlay stops all layouts at once")
  overlay:release()
end

-- Observed foreground waits form rolling episodes with measured work
-- marks: one contiguous blocked span counts once even across category
-- changes, cumulative and longest clip exactly to the trailing minute, an
-- unrelated slow frame stays unattributed, measured realization work stays
-- independent of gate time, and suspension, preset exit, and window expiry
-- all retire the wait readout instead of retaining stale marks.
local function lineWith(text, token)
  for entry in string.gmatch(text, "[^\n]+") do
    if entry:find(token, 1, true) then
      return entry
    end
  end
  return nil
end

local function hasToken(text, token)
  return text:find(token, 1, true) ~= nil
end

local function lineHasNumberNear(line, expected, tolerance)
  for _, value in ipairs(numbersIn(line)) do
    if math.abs(value - expected) <= tolerance then
      return true
    end
  end
  return false
end

local function isAmberMark(color)
  return color[1] ~= nil
    and color[1] > 0.85
    and color[2] ~= nil
    and color[2] > 0.35
    and color[2] < 0.9
    and color[3] ~= nil
    and color[3] < 0.45
end

local function isVioletMark(color)
  return color[1] ~= nil
    and color[1] > 0.4
    and color[2] ~= nil
    and color[3] ~= nil
    and color[3] > 0.5
    and (color[3] - color[2]) > 0.15
end

function T.observed_waits_form_single_episodes_with_measured_work_marks(scope)
  local overlay = overlayModule().new()
  Assert.isTrue(
    type(overlay.observeAssetFrame) == "function",
    "the host overlay attaches observed foreground gates and measured main-thread work to its frame history"
  )
  overlay:setMode("full")
  local now = 30000
  local function frame(category, label, work)
    now = now + 1 / 60
    overlay:sampleFrame(now)
    overlay:observeAssetFrame(category, label, work)
  end
  for _ = 1, 60 do
    frame("compilation", "Opening scenes", nil)
  end
  for _ = 1, 60 do
    frame("preparation", "Field entry", nil)
  end
  for _ = 1, 30 do
    frame(nil, nil, nil)
  end
  now = now + 0.5
  overlay:sampleFrame(now)
  overlay:observeAssetFrame(nil, nil, nil)
  for _ = 1, 30 do
    frame(nil, nil, nil)
  end
  local realized = {
    preparationSeconds = 0,
    preparationCount = 0,
    preparationMaxSeconds = 0,
    realizationSeconds = 0.004,
    realizationCount = 1,
    realizationMaxSeconds = 0.004,
  }
  now = now + 1 / 60
  overlay:sampleFrame(now)
  overlay:observeAssetFrame(nil, nil, realized)
  for _ = 1, 30 do
    frame(nil, nil, nil)
  end
  local function labels(width, height)
    local texts = paintLabels(function()
      drawToCanvas(scope, overlay, { x = 0, y = 0, width = width, height = height }, width, height, CLEAR)
    end)
    return table.concat(texts, "\n")
  end
  local full = labels(800, 600)
  Assert.isTrue(hasToken(full, "Loading stalls"), "the full strip carries its observed wait section")
  local waits = lineWith(full, "Loading stalls")
  Assert.notNil(waits, "the wait section publishes its headline")
  Assert.isTrue(hasToken(waits, "60s"), "wait labels carry their trailing window, never a cause")
  Assert.isTrue(
    lineHasNumberNear(waits, 2, 0.3),
    "one contiguous two-second blockage accumulates its exact clipped span: " .. tostring(waits)
  )
  Assert.isTrue(hasToken(waits, "mixed"), "category changes inside one blockage share one episode")
  local worst = lineWith(full, "worst")
  Assert.notNil(worst, "the full strip keeps the worst raw frame")
  Assert.isTrue(
    lineHasNumberNear(worst, 500, 5),
    "the unrelated slow frame survives on the worst line: " .. tostring(worst)
  )
  local realize = lineWith(full, "Apply")
  Assert.notNil(realize, "measured main-thread work has its own row")
  Assert.isTrue(
    lineHasNumberNear(realize, 4, 1),
    "realization work reports in milliseconds, apart from gate time: " .. tostring(realize)
  )
  local narrow = labels(320, 480)
  Assert.isTrue(hasToken(narrow, "Loading stalls"), "the narrow layout keeps the wait section")
  local marked = overlayModule().new()
  marked:setMode("full")
  local markNow = 40000
  for _ = 1, 120 do
    markNow = markNow + 1 / 60
    marked:sampleFrame(markNow)
    marked:observeAssetFrame("compilation", "Opening scenes", nil)
  end
  for _ = 1, 30 do
    markNow = markNow + 1 / 60
    marked:sampleFrame(markNow)
    marked:observeAssetFrame(nil, nil, realized)
  end
  local graphics = love.graphics
  local originalSetColor = graphics.setColor
  local seen = {}
  graphics.setColor = function(r, g, b, a)
    seen[#seen + 1] = { r, g, b, a }
    return originalSetColor(r, g, b, a)
  end
  local colorOk, colorErr = pcall(function()
    marked:draw(graphics, { x = 0, y = 0, width = 800, height = 600 }, 1)
  end)
  graphics.setColor = originalSetColor
  Assert.isTrue(colorOk, "the marked draw must not throw: " .. tostring(colorErr))
  local amber, violet = false, false
  for _, color in ipairs(seen) do
    if isAmberMark(color) then
      amber = true
    end
    if isVioletMark(color) then
      violet = true
    end
  end
  Assert.isTrue(amber, "an observed compilation interval marks the timeline in amber")
  Assert.isTrue(violet, "measured realization work marks the timeline in violet")
  marked:setMode("simple")
  local simpleSeen = {}
  graphics.setColor = function(r, g, b, a)
    simpleSeen[#simpleSeen + 1] = { r, g, b, a }
    return originalSetColor(r, g, b, a)
  end
  local simpleOk, simpleErr = pcall(function()
    marked:draw(graphics, { x = 0, y = 0, width = 800, height = 600 }, 1)
  end)
  graphics.setColor = originalSetColor
  Assert.isTrue(simpleOk, "the simple draw must not throw: " .. tostring(simpleErr))
  for _, color in ipairs(simpleSeen) do
    Assert.isFalse(isAmberMark(color), "steady pacing in the simple preset keeps the neutral graph")
    Assert.isFalse(isVioletMark(color), "measured work never marks the simple preset")
  end
  marked:release()
  overlay:suspend()
  now = now + 3600
  overlay:sampleFrame(now)
  overlay:observeAssetFrame(nil, nil, nil)
  for _ = 1, 30 do
    frame(nil, nil, nil)
  end
  local resumed = labels(800, 600)
  local resumedWaits = lineWith(resumed, "Loading stalls")
  Assert.notNil(resumedWaits, "the wait section survives suspension")
  Assert.isTrue(hasToken(resumedWaits, "--"), "suspended time contributes no episode: " .. tostring(resumedWaits))
  for _ = 1, 120 do
    frame("compilation", "Opening scenes", nil)
  end
  Assert.isTrue(
    lineHasNumberNear(assert(lineWith(labels(800, 600), "Loading stalls")), 2, 0.3),
    "a fresh blockage reads again after the discontinuity"
  )
  overlay:setMode("simple")
  local simpleLabels = paintLabels(function()
    drawToCanvas(scope, overlay, { x = 0, y = 0, width = 800, height = 600 }, 800, 600, CLEAR)
  end)
  local simpleJoined = table.concat(simpleLabels, "\n")
  Assert.isFalse(hasToken(simpleJoined, "Loading stalls"), "leaving full drops the wait section")
  Assert.isFalse(hasToken(simpleJoined, "Apply"), "leaving full drops the work rows")
  overlay:setMode("full")
  for _ = 1, 30 do
    frame(nil, nil, nil)
  end
  local cleared = lineWith(labels(800, 600), "Loading stalls")
  Assert.notNil(cleared, "the wait section returns with full")
  Assert.isTrue(hasToken(cleared, "--"), "exiting full retires the previous episode: " .. tostring(cleared))
  for _ = 1, 120 do
    frame("assets", "Field warp", nil)
  end
  for _ = 1, 3660 do
    frame(nil, nil, nil)
  end
  local expired = lineWith(labels(800, 600), "Loading stalls")
  Assert.notNil(expired, "the wait section outlives its window")
  Assert.isTrue(
    hasToken(expired, "--"),
    "an episode fully outside the trailing minute reads unavailable: " .. tostring(expired)
  )
  overlay:release()
end

return GraphicsSmoke.suite(T)
