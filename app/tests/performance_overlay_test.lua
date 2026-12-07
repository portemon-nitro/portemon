-- Host performance overlay: one process-owned strip that samples real host
-- frame intervals, publishes current/average/reciprocal-low pacing labels
-- over rolling windows with a peak-preserving graph, and stays inert when
-- off. The installation-wide device record owns the persisted preset beside
-- a session-only shortcut override; the host consumes the shortcut before
-- boot interruption or game routing; developer diagnostics travel a separate
-- gated command and never duplicate frame sampling. Headless except for the
-- real offscreen graphics host, which is spied and restored on every path.

local Assert = require("tests.support.Assert")
local FakeCache = require("tests.support.FakeCache")
local SaveFs = require("libs.storage.src.SaveFs")

local T = {
  metadata = { tags = { "performance", "overlay" } },
  tests = {},
}

local AUTHORITATIVE_PATH = "preferences/device.lua"

local function overlayModule()
  local ok, module = pcall(require, "app.src.PerformanceOverlay")
  Assert.isTrue(ok, "the host frame overlay owns process-lifetime measurement and drawing: " .. tostring(module))
  Assert.isTrue(type(module.new) == "function", "the host frame overlay exposes a process-lifetime constructor")
  return module
end

local function preferencesModule()
  local ok, module = pcall(require, "app.src.DevicePreferences")
  Assert.isTrue(ok, "the installation-wide device settings record owner is missing: " .. tostring(module))
  return module
end

local function openPort()
  local backend = FakeCache.new()
  local gains = {}
  local port = preferencesModule().new({
    storage = SaveFs.global(backend),
    setGain = function(gain)
      gains[#gains + 1] = gain
    end,
  })
  return port, backend, gains
end

local function fullCandidate(overlay)
  return {
    volumePercent = 80,
    touchMode = "tap",
    shortcuts = "auto",
    vibration = false,
    gamepadLayout = "auto",
    performanceOverlay = overlay,
    uiScaling = "auto",
  }
end

-- Colored label runs flatten to their visible text so row assertions keep
-- reading labels and numbers while the driver still receives the styling.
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

-- Records real host graphics calls through the offscreen host, restoring
-- every replaced entry on every path. Text and geometry calls are recorded
-- without painting; color and font calls pass through so state restoration
-- stays genuinely observable.
local function withGraphicsSpy(fn)
  local graphics = love.graphics
  local calls = { prints = {}, rectangles = 0, lines = {}, colors = {}, fonts = 0 }
  local originalPrint, originalRectangle, originalLine = graphics.print, graphics.rectangle, graphics.line
  local originalColor, originalFont = graphics.setColor, graphics.newFont
  graphics.print = function(text)
    calls.prints[#calls.prints + 1] = flattenPrint(text)
  end
  graphics.rectangle = function()
    calls.rectangles = calls.rectangles + 1
  end
  graphics.line = function(...)
    calls.lines[#calls.lines + 1] = { ... }
  end
  graphics.setColor = function(r, g, b, a)
    calls.colors[#calls.colors + 1] = { r, g, b, a }
    return originalColor(r, g, b, a)
  end
  graphics.newFont = function(...)
    calls.fonts = calls.fonts + 1
    return originalFont(...)
  end
  local ok, err = pcall(fn, calls)
  graphics.print, graphics.rectangle, graphics.line = originalPrint, originalRectangle, originalLine
  graphics.setColor, graphics.newFont = originalColor, originalFont
  if not ok then
    error(err, 0)
  end
  return calls
end

local function captureHostState()
  local graphics = love.graphics
  local r, g, b, a = graphics.getColor()
  local blend, blendAlpha = graphics.getBlendMode()
  local depth, depthWrite = graphics.getDepthMode()
  return {
    color = { r, g, b, a },
    blend = { blend, blendAlpha },
    depth = { depth, depthWrite },
    shader = graphics.getShader(),
    font = graphics.getFont(),
    canvas = graphics.getCanvas(),
    stack = graphics.getStackDepth and graphics.getStackDepth() or nil,
  }
end

local function assertHostStateEqual(before, after, what)
  Assert.deepEqual(after.color, before.color, what .. " restores the color")
  Assert.deepEqual(after.blend, before.blend, what .. " restores the blend mode")
  Assert.deepEqual(after.depth, before.depth, what .. " restores the depth state")
  Assert.isTrue(after.shader == before.shader, what .. " restores the shader")
  Assert.isTrue(after.font == before.font, what .. " restores the font")
  Assert.isTrue(after.canvas == before.canvas, what .. " never retargets the canvas")
  if before.stack ~= nil then
    Assert.equal(after.stack, before.stack, what .. " balances its graphics stack")
  end
end

local function seedScissor()
  love.graphics.setScissor(10, 10, 100, 100)
end

local function scissorOf()
  local x, y, w, h = love.graphics.getScissor()
  if x == nil then
    return nil
  end
  return { x, y, w, h }
end

-- Feeds evenly spaced frame endpoints and returns the final time.
local function feed(overlay, start, dt, count)
  local now = start
  for _ = 1, count do
    now = now + dt
    overlay:sampleFrame(now)
  end
  return now
end

local function drawString(overlay, width, height)
  local graphics = love.graphics
  local originalPrint = graphics.print
  local texts = {}
  graphics.print = function(text)
    texts[#texts + 1] = flattenPrint(text)
  end
  local ok, err = pcall(function()
    overlay:draw(graphics, { x = 0, y = 0, width = width, height = height }, 1)
  end)
  graphics.print = originalPrint
  if not ok then
    error(err, 0)
  end
  return table.concat(texts, "\n")
end

local function hasToken(text, token)
  return text:find(token, 1, true) ~= nil
end

local function hasPattern(text, pattern)
  return text:find(pattern) ~= nil
end

local function lineWith(text, token)
  for entry in string.gmatch(text, "[^\n]+") do
    if entry:find(token, 1, true) then
      return entry
    end
  end
  return nil
end

local function numbersIn(text)
  local values = {}
  for digits in string.gmatch(text, "%d+%.?%d*") do
    values[#values + 1] = tonumber(digits)
  end
  return values
end

local function hasNumberNear(text, expected, tolerance)
  for _, value in ipairs(numbersIn(text)) do
    if math.abs(value - expected) <= tolerance then
      return true
    end
  end
  return false
end

local function newOverlay()
  return overlayModule().new()
end

local function enabledOverlay(mode)
  local overlay = newOverlay()
  Assert.isTrue(type(overlay.setMode) == "function", "the overlay owns its effective preset")
  overlay:setMode(mode or "simple")
  return overlay
end

function T.tests.steady_frame_rates_report_count_over_time()
  for _, rate in ipairs({ 30, 60, 120 }) do
    local overlay = enabledOverlay("simple")
    feed(overlay, 1000, 1 / rate, rate * 2)
    local text = drawString(overlay, 800, 600)
    local current = lineWith(text, "FPS")
    Assert.notNil(current, rate .. " Hz publishes its current frame-rate line")
    Assert.isTrue(
      hasNumberNear(current, rate, rate * 0.02),
      rate .. " Hz reads its own rate, not an averaged reciprocal"
    )
    local average = lineWith(text, "AVG")
    Assert.notNil(average, rate .. " Hz publishes its rolling average line")
    Assert.isTrue(hasNumberNear(average, rate, rate * 0.02), "the average divides valid partial history by time")
    overlay:release()
  end
end

function T.tests.slow_frames_move_the_reciprocal_low_and_the_worst_frame()
  local overlay = enabledOverlay("full")
  local now = 2000
  for _ = 1, 49 do
    for _ = 1, 49 do
      now = now + 1 / 60
      overlay:sampleFrame(now)
    end
    now = now + 0.1
    overlay:sampleFrame(now)
  end
  local text = drawString(overlay, 800, 600)
  local low = lineWith(text, "1% LOW")
  Assert.notNil(low, "the strip labels the reciprocal 1% low")
  Assert.isTrue(hasNumberNear(low, 10, 0.5), "two percent slow frames quantize the low near the slow bin")
  local worst = lineWith(text, "worst")
  Assert.notNil(worst, "the full strip carries the worst raw frame")
  Assert.isTrue(hasNumberNear(worst, 100, 1), "the worst frame reports the exact slow sample in ms")
  local simple = enabledOverlay("simple")
  local simpleText = drawString(simple, 800, 600)
  Assert.isNil(lineWith(simpleText, "worst"), "the simple strip carries no worst-frame line")
  overlay:release()
  simple:release()
end

function T.tests.long_freezes_count_once_without_clamping()
  local overlay = enabledOverlay("full")
  local now = feed(overlay, 3000, 1 / 60, 120)
  now = now + 3
  overlay:sampleFrame(now)
  now = feed(overlay, now, 1 / 60, 180)
  _ = now
  local text = drawString(overlay, 800, 600)
  local worst = lineWith(text, "worst")
  Assert.notNil(worst, "a genuine loader freeze survives on the worst line")
  Assert.isTrue(hasNumberNear(worst, 3000, 5), "legitimate long foreground freezes are never clamped")
  overlay:release()
end

function T.tests.rolling_windows_expire_old_samples_and_stay_honest_while_warming_up()
  local overlay = enabledOverlay("simple")
  local now = feed(overlay, 4000, 1 / 60, 60 * 30)
  now = feed(overlay, now, 1 / 30, 30 * 30)
  local text = drawString(overlay, 800, 600)
  local average = lineWith(text, "AVG")
  Assert.notNil(average, "the average line names its window")
  Assert.isTrue(hasNumberNear(average, 45, 1.5), "the sixty-second average expires samples by endpoint time")
  overlay:release()

  local warming = enabledOverlay("simple")
  feed(warming, 5000, 1 / 60, 50)
  local warmingText = drawString(warming, 800, 600)
  local low = lineWith(warmingText, "1% LOW")
  Assert.notNil(low, "the low line exists before the percentile warms up")
  Assert.isTrue(hasToken(warmingText, "--"), "short history shows no fabricated low value")
  local warmingAverage = lineWith(warmingText, "AVG")
  Assert.notNil(warmingAverage, "partial history still averages what exists")
  Assert.isTrue(hasNumberNear(warmingAverage, 60, 2), "partial averages use actual history, never zero-fill")
  warming:release()

  local fresh = enabledOverlay("simple")
  local freshText = drawString(fresh, 800, 600)
  Assert.isTrue(hasToken(freshText, "--"), "the first draw anchors instead of fabricating a zero rate")
  for _, value in ipairs(numbersIn(freshText)) do
    Assert.isTrue(value ~= 0, "no artificial zero frame rate appears on the first draw")
  end
  fresh:release()
end

function T.tests.invalid_intervals_reanchor_without_poisoning_statistics()
  local overlay = enabledOverlay("simple")
  local now = feed(overlay, 6000, 1 / 60, 120)
  overlay:sampleFrame(now)
  overlay:sampleFrame(0 / 0)
  overlay:sampleFrame(-5)
  overlay:sampleFrame(math.huge)
  now = feed(overlay, now + 10, 1 / 60, 120)
  local text = drawString(overlay, 800, 600)
  local average = lineWith(text, "AVG")
  Assert.notNil(average, "statistics survive invalid clock samples")
  Assert.isTrue(hasNumberNear(average, 60, 2), "rejected samples never feed arithmetic")
  overlay:release()
end

function T.tests.capacity_overflow_keeps_a_short_window_marker()
  local overlay = enabledOverlay("simple")
  local now = 7000
  for _ = 1, 100000 do
    now = now + 0.0001
    overlay:sampleFrame(now)
  end
  local text = drawString(overlay, 800, 600)
  local average = lineWith(text, "AVG")
  Assert.notNil(average, "capacity overflow still publishes finite statistics")
  Assert.isTrue(hasNumberNear(average, 10000, 200), "overflowed statistics average the retained window")
  Assert.isTrue(average:find("%*") ~= nil, "a short sixty-second window carries its marker until coverage returns")
  overlay:release()

  local covered = enabledOverlay("simple")
  feed(covered, 9000, 1 / 60, 3600)
  local coveredText = drawString(covered, 800, 600)
  local coveredAverage = lineWith(coveredText, "AVG")
  Assert.notNil(coveredAverage, "full coverage publishes the average line")
  Assert.isNil(coveredAverage:find("%*"), "full sixty-second coverage carries no short-window marker")
  covered:release()
end

function T.tests.back_to_back_draws_share_one_label_refresh()
  local overlay = enabledOverlay("simple")
  feed(overlay, 10000, 1 / 60, 300)
  local first = drawString(overlay, 800, 600)
  local second = drawString(overlay, 800, 600)
  Assert.equal(second, first, "label and graph refreshes pace at the tick cadence, not per draw")
  overlay:release()
end

function T.tests.off_discards_history_and_draws_nothing()
  local overlay = newOverlay()
  Assert.equal(overlay:mode(), "off", "the overlay starts off")
  withGraphicsSpy(function(calls)
    overlay:sampleFrame(11000)
    overlay:sampleFrame(11000 + 1 / 60)
    overlay:draw(love.graphics, { x = 0, y = 0, width = 800, height = 600 }, 1)
    Assert.equal(#calls.prints, 0, "off performs no overlay text work")
    Assert.equal(calls.rectangles, 0, "off draws no overlay geometry")
    Assert.equal(#calls.lines, 0, "off draws no overlay graph")
    Assert.equal(calls.fonts, 0, "off performs no overlay font work")
  end)
  overlay:setMode("simple")
  local text = drawString(overlay, 800, 600)
  Assert.isTrue(hasToken(text, "--"), "off discards history instead of retaining it")
  overlay:release()
  local ok, err = pcall(function()
    overlay:release()
  end)
  Assert.isTrue(ok, "release stays idempotent: " .. tostring(err))
  local invalid = newOverlay()
  Assert.throws(function()
    invalid:setMode("turbo")
  end, "an unknown preset is a programming invariant")
  invalid:release()
end

function T.tests.invalid_drawables_skip_paint_without_losing_history()
  local overlay = enabledOverlay("simple")
  feed(overlay, 18000, 1 / 60, 600)
  local calls = withGraphicsSpy(function(inner)
    overlay:draw(love.graphics, { x = 0, y = 0, width = 0, height = 600 }, 1)
    Assert.equal(#inner.prints, 0, "an invalid drawable skips overlay paint")
    Assert.equal(inner.rectangles, 0, "an invalid drawable draws no overlay geometry")
  end)
  _ = calls
  local text = drawString(overlay, 800, 600)
  local average = lineWith(text, "AVG")
  Assert.notNil(average, "history survives the skipped draw")
  Assert.isTrue(hasNumberNear(average, 60, 2), "the preserved history still averages the sampled rate")
  overlay:release()
end

function T.tests.suspend_excludes_covered_time_without_a_fake_spike()
  local overlay = enabledOverlay("simple")
  local now = feed(overlay, 12000, 1 / 60, 600)
  overlay:suspend()
  now = feed(overlay, now + 3600, 1 / 60, 600)
  local text = drawString(overlay, 800, 600)
  local current = lineWith(text, "FPS")
  Assert.notNil(current, "sampling resumes after the discontinuity")
  Assert.isTrue(hasNumberNear(current, 60, 2), "the covered gap never feeds the frame statistics")
  overlay:release()
end

function T.tests.enabled_presets_share_history_while_off_clears_it()
  local overlay = enabledOverlay("simple")
  feed(overlay, 13000, 1 / 60, 600)
  overlay:setMode("full")
  Assert.equal(overlay:mode(), "full", "the full preset reports itself")
  local text = drawString(overlay, 800, 600)
  local average = lineWith(text, "AVG")
  Assert.notNil(average, "switching presets retains the shared frame history")
  Assert.isTrue(hasNumberNear(average, 60, 2), "the retained history survives the preset switch")
  overlay:setMode("simple")
  local back = drawString(overlay, 800, 600)
  Assert.isTrue(hasNumberNear(assert(lineWith(back, "AVG")), 60, 2), "switching back retains history too")
  overlay:setMode("off")
  overlay:setMode("simple")
  local cleared = drawString(overlay, 800, 600)
  Assert.isTrue(hasToken(cleared, "--"), "leaving the overlay drops its histories")
  overlay:release()
end

local function isAmber(color)
  return color[1] ~= nil
    and color[1] > 0.85
    and color[2] ~= nil
    and color[2] > 0.35
    and color[2] < 0.9
    and color[3] ~= nil
    and color[3] < 0.45
end

local function hasAmber(colors)
  for _, color in ipairs(colors) do
    if isAmber(color) then
      return true
    end
  end
  return false
end

function T.tests.slow_points_mark_the_graph_without_averaging_them_away()
  local overlay = enabledOverlay("simple")
  local now = feed(overlay, 15000, 1 / 60, 600)
  now = now + 0.08
  overlay:sampleFrame(now)
  feed(overlay, now, 1 / 60, 120)
  local spiked = withGraphicsSpy(function(calls)
    overlay:draw(love.graphics, { x = 0, y = 0, width = 800, height = 600 }, 1)
    Assert.isTrue(#calls.lines > 0, "the enabled overlay draws its graph line")
    Assert.isTrue(hasAmber(calls.colors), "an observed slow point marks the graph in amber")
  end)
  _ = spiked
  overlay:release()
  local flat = enabledOverlay("simple")
  feed(flat, 16000, 1 / 60, 720)
  withGraphicsSpy(function(calls)
    flat:draw(love.graphics, { x = 0, y = 0, width = 800, height = 600 }, 1)
    Assert.isFalse(hasAmber(calls.colors), "steady pacing keeps the neutral graph color")
  end)
  flat:release()
end

function T.tests.enabled_draws_preserve_host_graphics_state()
  local overlay = enabledOverlay("simple")
  feed(overlay, 17000, 1 / 60, 300)
  seedScissor()
  love.graphics.setColor(0.2, 0.4, 0.6, 1)
  local before = captureHostState()
  local beforeScissor = scissorOf()
  withGraphicsSpy(function()
    overlay:draw(love.graphics, { x = 0, y = 0, width = 800, height = 600 }, 1)
  end)
  assertHostStateEqual(before, captureHostState(), "an enabled overlay draw")
  Assert.deepEqual(scissorOf(), beforeScissor, "an enabled overlay draw restores the scissor")
  local proxy = setmetatable({
    print = function()
      error("injected overlay paint failure")
    end,
  }, { __index = love.graphics })
  local paintErr = Assert.throws(function()
    overlay:draw(proxy, { x = 0, y = 0, width = 800, height = 600 }, 1)
  end, "overlay paint failures propagate instead of vanishing")
  Assert.notNil(paintErr, "the injected paint failure surfaces")
  assertHostStateEqual(before, captureHostState(), "a failed overlay draw")
  Assert.deepEqual(scissorOf(), beforeScissor, "a failed overlay draw restores the scissor")
  while love.graphics.getStackDepth and love.graphics.getStackDepth() > (before.stack or 0) do
    love.graphics.pop()
  end
  love.graphics.setScissor()
  overlay:release()
end

function T.tests.session_shortcut_cycles_the_effective_mode_without_persistence_or_gain_changes()
  local port, backend, gains = openPort()
  Assert.isTrue(
    type(port.performanceOverlayMode) == "function",
    "the device port owns the session overlay mode beside the committed record"
  )
  Assert.isTrue(
    type(port.cyclePerformanceOverlay) == "function",
    "the device port owns the session-only shortcut cycle"
  )
  local committed = port.current()
  local gainCount = #gains
  Assert.equal(port.performanceOverlayMode(), "off", "a fresh installation starts with the overlay off")
  Assert.equal(port.cyclePerformanceOverlay(), "simple", "the shortcut steps off to simple")
  Assert.equal(port.cyclePerformanceOverlay(), "full", "the shortcut steps simple to full")
  Assert.equal(port.cyclePerformanceOverlay(), "off", "the shortcut wraps full back to off")
  Assert.equal(port.performanceOverlayMode(), "off", "the cycle lands back on the committed preset")
  Assert.isTrue(port.current() == committed, "the shortcut never publishes a new committed snapshot")
  Assert.equal(#gains, gainCount, "the shortcut changes no audible gain")
  Assert.isFalse(SaveFs.global(backend):exists(AUTHORITATIVE_PATH), "the session shortcut writes no device file")
end

local function openOptionsState(State, port, edits)
  local prepared = nil
  local applied, rolledBack = 0, 0
  local function preparePlayer(values)
    prepared = values
    return {
      apply = function()
        applied = applied + 1
      end,
      rollback = function()
        rolledBack = rolledBack + 1
      end,
    }
  end
  local volume = { _committed = 80, _audible = 80 }
  function volume.read()
    return volume._committed
  end
  function volume.preview(percent)
    volume._audible = percent
  end
  function volume.commit(percent)
    volume._committed = percent
    volume._audible = percent
  end
  function volume.restore()
    volume._audible = volume._committed
  end
  local function text(value)
    return { text = value, tokens = { { kind = "glyph", text = value } } }
  end
  local frameValues = {}
  for slot = 0, 19 do
    frameValues[slot] = text("TYPE " .. (slot + 1))
  end
  local state = State.new({
    playerOptions = {
      textSpeed = "fastest",
      battleScene = true,
      battleStyle = "shift",
      soundMode = "stereo",
      textFrame = 0,
      battleSpeed = 1,
    },
    volume = volume:read(),
    preparePlayerOptions = preparePlayer,
    audioPreferences = volume,
    devicePreferences = port,
    applyChannelMode = function() end,
    effect = function() end,
    semantic = {
      labels = {
        title = text("OPTIONS"),
        textSpeed = text("TEXT SPEED"),
        battleScene = text("BATTLE SCENE"),
        battleStyle = text("BATTLE STYLE"),
        soundMode = text("SOUND"),
        textFrame = text("FRAME"),
        volume = text("VOLUME"),
        battleSpeed = text("BATTLE SPEED"),
        touchMode = text("TOUCH"),
        shortcuts = text("SHORTCUTS"),
        vibration = text("VIBRATION"),
        gamepadLayout = text("GAMEPAD"),
        performanceOverlay = text("PERF. OVERLAY"),
        confirm = text("CONFIRM"),
        quit = text("QUIT"),
      },
    },
  })
  if edits ~= nil then
    edits(state)
  end
  return state
end

local function optionsModules()
  local rowsOk, rows = pcall(require, "game.hgss.src.options.OptionsRows")
  Assert.isTrue(rowsOk, "the options row catalogue is missing: " .. tostring(rows))
  local interfaceOk, Interface = pcall(require, "game.hgss.src.options.OptionsInterface")
  Assert.isTrue(interfaceOk, "the options geometry owner is missing: " .. tostring(Interface))
  local stateOk, State = pcall(require, "game.hgss.src.options.OptionsScreenState")
  Assert.isTrue(stateOk, "the options screen state is missing: " .. tostring(State))
  return rows, Interface, State
end

local function publishesOverlayRow(state)
  for _, row in ipairs(assert(state:status().rows, "the options status publishes its rows")) do
    if row.id == "performanceOverlay" then
      return true
    end
  end
  return false
end

local function overlayRowValue(state)
  for _, row in ipairs(assert(state:status().rows, "the options status publishes its rows")) do
    if row.id == "performanceOverlay" then
      return row.value
    end
  end
  error("row performanceOverlay is not published", 0)
end

function T.tests.successful_menu_confirm_clears_the_session_override()
  local _, Interface, State = optionsModules()
  Assert.isTrue(type(Interface.isRow) == "function", "the options geometry owns its row catalogue")
  local port = openPort()
  Assert.isTrue(
    type(port.performanceOverlayMode) == "function" and type(port.cyclePerformanceOverlay) == "function",
    "the device port owns the session overlay mode beside the committed record"
  )
  -- Changed draft: park a session override, edit the row, confirm.
  Assert.equal(port.cyclePerformanceOverlay(), "simple", "setup parks a session override")
  local changed = openOptionsState(State, port)
  Assert.isTrue(publishesOverlayRow(changed), "the options menu publishes the installation overlay row")
  Assert.equal(overlayRowValue(changed), "off", "the draft opens on the committed preset")
  Assert.isTrue(Interface.isRow("performanceOverlay"), "the menu owns the installation overlay row")
  changed:updateFixed({ { type = "direct-select", row = "performanceOverlay", index = 3 } })
  Assert.equal(overlayRowValue(changed), "full", "the draft carries the edited preset")
  changed:updateFixed({ { type = "activate", id = "confirm" } })
  Assert.deepEqual(changed:takeResult(), { kind = "close" }, "the overlay confirm closes once")
  Assert.equal(port.current().performanceOverlay, "full", "the confirm publishes the edited preset")
  Assert.equal(port.performanceOverlayMode(), "full", "a successful confirm retires the shortcut override")
  -- Unchanged draft: park another override, confirm without edits.
  Assert.equal(port.cyclePerformanceOverlay(), "off", "setup parks a second session override")
  local unchanged = openOptionsState(State, port)
  Assert.equal(overlayRowValue(unchanged), "full", "the reopened draft observes the committed preset")
  unchanged:updateFixed({ { type = "activate", id = "confirm" } })
  Assert.deepEqual(unchanged:takeResult(), { kind = "close" }, "an unchanged confirm still closes once")
  Assert.equal(
    port.performanceOverlayMode(),
    "full",
    "a successful confirm clears the override even when stored values were unchanged"
  )
end

function T.tests.failed_publication_and_cancel_keep_the_session_override()
  local _, _, State = optionsModules()
  local port, backend = openPort()
  Assert.isTrue(
    type(port.performanceOverlayMode) == "function",
    "the device port owns the session overlay mode beside the committed record"
  )
  port.commit(fullCandidate("full"))
  Assert.equal(port.cyclePerformanceOverlay(), "off", "setup parks a session override")
  local rawReplace = backend.replace
  backend.replace = function()
    return nil, "injected replace failure"
  end
  local failed = openOptionsState(State, port)
  if publishesOverlayRow(failed) then
    failed:updateFixed({ { type = "direct-select", row = "performanceOverlay", index = 1 } })
    failed:updateFixed({ { type = "activate", id = "confirm" } })
    Assert.isNil(failed:takeResult(), "a failed publication never closes the screen")
    Assert.isTrue(failed:status().open, "the failed confirm leaves the screen open")
    Assert.equal(port.performanceOverlayMode(), "off", "a failed publication keeps the session override")
    Assert.equal(port.current().performanceOverlay, "full", "a failed publication keeps the committed preset")
  end
  backend.replace = rawReplace
  local healed = openOptionsState(State, port)
  if publishesOverlayRow(healed) then
    healed:updateFixed({ { type = "direct-select", row = "performanceOverlay", index = 1 } })
    healed:updateFixed({ { type = "activate", id = "confirm" } })
    Assert.deepEqual(healed:takeResult(), { kind = "close" }, "the healed retry closes once")
    Assert.equal(port.performanceOverlayMode(), "off", "the healed confirm publishes and retires the override")
  end
  Assert.equal(port.cyclePerformanceOverlay(), "simple", "setup parks an override before quit")
  local quitting = openOptionsState(State, port)
  quitting:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(quitting:takeResult(), { kind = "close" }, "quit closes once")
  Assert.equal(port.performanceOverlayMode(), "simple", "cancel leaves the effective mode as before cancellation")
end

function T.tests.app_consumes_the_shortcut_before_boot_and_game_routing()
  local ok, App = pcall(require, "app.src.App")
  Assert.isTrue(ok, "the app shell must provide app.src.App: " .. tostring(App))
  local port = openPort()
  Assert.isTrue(
    type(port.performanceOverlayMode) == "function" and type(port.cyclePerformanceOverlay) == "function",
    "the device port owns the session overlay mode beside the committed record"
  )
  local saved = {}
  for _, key in ipairs({
    "state",
    "devicePreferences",
    "inputProfile",
    "opts",
    "_bootSwallowedInputs",
    "_touchGamepadSuspended",
    "_touchGamepad",
    "_bootIntro",
    "_importAttempt",
    "importer",
    "drawableWidth",
    "drawableHeight",
    "pixelRatio",
    "_safeRect",
  }) do
    saved[key] = App[key]
  end
  local forwarded, devCalls = {}, 0
  local restoreKeyboard = nil
  local okRun, runErr = pcall(function()
    App.state = {
      keypressed = function(_, key)
        forwarded[#forwarded + 1] = { "key", key }
      end,
      keyreleased = function(_, key)
        forwarded[#forwarded + 1] = { "release", key }
      end,
      toggleDeveloperDiagnostics = function()
        devCalls = devCalls + 1
      end,
    }
    App.devicePreferences = port
    App.inputProfile = {
      observeKeyboard = function() end,
    }
    App.opts = { dev = true }
    App._bootSwallowedInputs = {}
    App._touchGamepadSuspended = false
    App._touchGamepad = nil
    App._bootIntro = nil
    App._importAttempt = nil
    App.importer = nil
    local width, height = love.graphics.getDimensions()
    App.drawableWidth, App.drawableHeight = width, height
    App.pixelRatio = love.graphics.getDPIScale()
    App._safeRect = { x = 0, y = 0, width = width, height = height }
    App.keypressed("f3", "f3", false)
    Assert.equal(#forwarded, 0, "the host shortcut is consumed before game routing")
    Assert.equal(devCalls, 0, "the plain shortcut never reaches developer diagnostics")
    Assert.equal(port.performanceOverlayMode(), "simple", "F3 steps the effective preset off to simple")
    App.keypressed("f3", "f3", true)
    Assert.equal(port.performanceOverlayMode(), "simple", "autorepeat never cycles the preset")
    App.keypressed("f3", "f3", false)
    Assert.equal(port.performanceOverlayMode(), "full", "F3 steps simple to full")
    App.keyreleased("f3", "f3")
    Assert.equal(#forwarded, 0, "the shortcut release is consumed with the press")
    local keyboard = love.keyboard
    if type(keyboard) == "table" and type(keyboard.isDown) == "function" then
      local originalIsDown = keyboard.isDown
      keyboard.isDown = function(...)
        for index = 1, select("#", ...) do
          local name = select(index, ...)
          if name == "lshift" or name == "rshift" or name == "shift" then
            return true
          end
        end
        return false
      end
      restoreKeyboard = function()
        keyboard.isDown = originalIsDown
      end
    end
    local beforeShift = port.performanceOverlayMode()
    App.keypressed("f3", "f3", false)
    Assert.equal(devCalls, 1, "shift plus F3 reaches the gated developer command in dev mode")
    Assert.equal(port.performanceOverlayMode(), beforeShift, "shift plus F3 never cycles the product preset")
    Assert.equal(#forwarded, 0, "shift plus F3 is consumed before game routing")
    App.opts = { dev = false }
    App.keypressed("f3", "f3", false)
    Assert.equal(devCalls, 1, "shift plus F3 stays inert outside dev mode")
  end)
  if restoreKeyboard ~= nil then
    restoreKeyboard()
  end
  for key, value in pairs(saved) do
    App[key] = value
  end
  if not okRun then
    error(runErr, 0)
  end
end

function T.tests.developer_diagnostics_forward_once_and_stay_gated()
  local ok, Game = pcall(require, "game.src.Game")
  Assert.isTrue(ok, "the running-game host must provide game.src.Game: " .. tostring(Game))
  local host = Game.new({ onExit = function() end })
  host:setState({ dispose = function() end })
  Assert.isTrue(
    type(host.toggleDeveloperDiagnostics) == "function",
    "the running-game host forwards the developer-only diagnostics command"
  )
  host:toggleDeveloperDiagnostics()
  local calls = 0
  host:setState({
    dispose = function() end,
    toggleDeveloperDiagnostics = function()
      calls = calls + 1
    end,
  })
  host:toggleDeveloperDiagnostics()
  Assert.equal(calls, 1, "the host forwards the diagnostics toggle to the active child exactly once")
  host:dispose()
end

function T.tests.developer_hud_keeps_failures_without_a_frame_rate_line()
  local ok, FieldState = pcall(require, "game.hgss.src.field.FieldState")
  Assert.isTrue(ok, "the field state is missing: " .. tostring(FieldState))
  Assert.isTrue(
    type(FieldState.toggleDeveloperDiagnostics) == "function",
    "the field keeps its own developer toggle off the product shortcut"
  )
  local dev = setmetatable({ development = true, _developmentOverlayVisible = false }, FieldState)
  dev:toggleDeveloperDiagnostics()
  Assert.isTrue(dev._developmentOverlayVisible == true, "the developer toggle shows diagnostics in dev mode")
  dev:toggleDeveloperDiagnostics()
  Assert.isFalse(dev._developmentOverlayVisible == true, "the developer toggle hides diagnostics again")
  local product = setmetatable({ development = false, _developmentOverlayVisible = false }, FieldState)
  product:toggleDeveloperDiagnostics()
  Assert.isFalse(product._developmentOverlayVisible == true, "the developer toggle stays inert outside dev mode")
  local AssetNeedsRegistry = require("libs.hgss.src.field.AssetNeedsRegistry")
  local hud = setmetatable({
    development = true,
    _developmentOverlayVisible = true,
    _fps = 0,
    runtime = {
      assetNeeds = AssetNeedsRegistry.new(),
      runtimeMap = { mapId = 61, mapSymbol = "MAP_NEW_BARK" },
      player = {
        fieldX = 3,
        fieldZ = 7,
        worldY = 1.5,
        surfaceId = 0,
        facing = "east",
        motion = "idle",
      },
    },
  }, FieldState)
  hud.runtime.assetNeeds:register("probe", {
    start = function()
      return {
        step = function()
          error("boom", 0)
        end,
        cancel = function() end,
      }
    end,
  })
  hud.runtime.assetNeeds:enroll("probe:x")
  hud.runtime.assetNeeds:step(1)
  local calls = withGraphicsSpy(function()
    hud:_drawHud()
  end)
  local sawFailure, sawFps = false, false
  for _, text in ipairs(calls.prints) do
    if text:find("asset need failed", 1, true) and text:find("probe:x", 1, true) then
      sawFailure = true
    end
    if text:find("fps", 1, true) then
      sawFps = true
    end
  end
  Assert.isTrue(sawFailure, "the developer HUD still lists failed background asset needs")
  Assert.isFalse(sawFps, "the retired frame-rate line stays out of the developer HUD")
end

-- Full-preset worker telemetry composition: the app layer polls the selected
-- compiler service and snapshots the selected preparation queue at most
-- every quarter-second, then hands both snapshots to the frame overlay
-- stamped with the local receipt time. These tests drive the real overlay
-- beside scripted service/queue stand-ins through the app's own sampling
-- seam on a scripted host clock. Simpler presets stay silent; turnover
-- clears worker history while the shared frame history survives.

local function scriptedCompilerSnapshot(busy, limit)
  local kinds = {}
  if busy > 0 then
    kinds.map = busy
  end
  return {
    busy = busy,
    limit = limit,
    workers = busy,
    requiredQueued = 1,
    backgroundQueued = 2,
    activeKinds = kinds,
    completed = 0,
    failed = 0,
    oldestRequiredSeconds = 1.4,
    pendingPublications = 0,
  }
end

local function scriptedPreparationSnapshot(busy, limit)
  local kinds = {}
  if busy > 0 then
    kinds.mesh = busy
  end
  return {
    busy = busy,
    limit = limit,
    workers = busy,
    requiredQueued = 0,
    backgroundQueued = 3,
    activeKinds = kinds,
    completed = 0,
    failed = 0,
    oldestRequiredSeconds = nil,
    readyPayloadBytes = 2 * 1048576,
  }
end

local function scriptedService(liveEpoch, log)
  local service = {
    liveEpoch = liveEpoch,
    answer = nil,
    pollCalls = {},
    clearCalls = 0,
    updateCalls = 0,
    gameplayCalls = {},
    outbox = {},
    controllerInbox = {},
    controllerWakeups = 0,
  }
  function service:pollPerformance(epoch, now)
    self.pollCalls[#self.pollCalls + 1] = { epoch = epoch, now = now }
    if log ~= nil then
      log[#log + 1] = "poll"
    end
    if epoch ~= self.liveEpoch then
      return nil
    end
    self.outbox[#self.outbox + 1] = { op = "performance-query", epoch = epoch }
    return self.answer
  end
  function service:clearPerformance()
    self.clearCalls = self.clearCalls + 1
    self.outbox = {}
    self.answer = nil
  end
  function service:pump()
    for _, command in ipairs(self.outbox) do
      self.controllerInbox[#self.controllerInbox + 1] = command
      self.controllerWakeups = self.controllerWakeups + 1
    end
    self.outbox = {}
  end
  function service:update()
    self.updateCalls = self.updateCalls + 1
    if log ~= nil then
      log[#log + 1] = "serviceUpdate"
    end
  end
  function service:setExecutionPolicy(epoch, loading)
    self.gameplayCalls[#self.gameplayCalls + 1] = { epoch = epoch, loading = loading }
  end
  return service
end

local function scriptedQueue(record, log)
  local queue = { snapshotCalls = 0, record = record }
  function queue:performanceSnapshot()
    self.snapshotCalls = self.snapshotCalls + 1
    return self.record
  end
  function queue:workerSlotBudget()
    if log ~= nil then
      log[#log + 1] = "budget"
    end
    return 1
  end
  return queue
end

local TELEMETRY_APP_KEYS = {
  "state",
  "devicePreferences",
  "inputProfile",
  "opts",
  "_bootSwallowedInputs",
  "_touchGamepadSuspended",
  "_touchGamepad",
  "_bootIntro",
  "_importAttempt",
  "importer",
  "drawableWidth",
  "drawableHeight",
  "pixelRatio",
  "_safeRect",
  "_foreground",
  "service",
  "epoch",
  "selectedVersionId",
  "_assetRuntime",
  "_cacheLoading",
  "_performanceOverlay",
  "_perfArmed",
  "_perfNextAt",
  "_perfEpoch",
  "_perfQueue",
  "provisioner",
  "launcherAudio",
  "hapticFeedback",
  "_startupWarmup",
  "_saveLocationWarmup",
  "_bootPending",
  "_realTouches",
  "_suspendedTouchIds",
  "_iconRecovery",
  "_pendingIconData",
  "startupAudioSession",
}

-- Runs a worker telemetry composition with a fully stubbed app shell: the
-- real overlay, a scripted host clock, and fixed host geometry. The port
-- publishes the mode the test selects. Everything touched is restored, and
-- an overlay created by the test is released.
local function withTelemetryApp(fn)
  local ok, App = pcall(require, "app.src.App")
  Assert.isTrue(ok, "the app shell must provide app.src.App: " .. tostring(App))
  Assert.isTrue(love.timer ~= nil, "the host timer owns the telemetry clock")
  local saved = {}
  for _, key in ipairs(TELEMETRY_APP_KEYS) do
    saved[key] = App[key]
  end
  local graphics = love.graphics
  local savedPrint = graphics.print
  local savedDimensions = graphics.getDimensions
  local savedScale = graphics.getDPIScale
  local savedActive = graphics.isActive
  local savedSafeArea = love.window ~= nil and love.window.getSafeArea or nil
  local savedGetOS = love.system ~= nil and love.system.getOS or nil
  local savedGetTime = love.timer.getTime
  local overlayMode = { value = "full" }
  local fakeNow = { value = 1000 }
  graphics.print = function() end
  graphics.getDimensions = function()
    return 800, 600
  end
  graphics.getDPIScale = function()
    return 1
  end
  graphics.isActive = function()
    return true
  end
  if love.window ~= nil then
    love.window.getSafeArea = function()
      return 0, 0, 800, 600
    end
  end
  if love.system ~= nil then
    love.system.getOS = function()
      return "Linux"
    end
  end
  love.timer.getTime = function()
    return fakeNow.value
  end
  App.state = nil
  App.devicePreferences = {
    performanceOverlayMode = function()
      return overlayMode.value
    end,
  }
  App.inputProfile = {
    clear = function() end,
    observeKeyboard = function() end,
  }
  App.opts = { dev = false }
  App._bootSwallowedInputs = {}
  App._touchGamepadSuspended = false
  App._touchGamepad = nil
  App._bootIntro = nil
  App._importAttempt = nil
  App.importer = nil
  App.drawableWidth, App.drawableHeight, App.pixelRatio = 800, 600, 1
  App._safeRect = { x = 0, y = 0, width = 800, height = 600 }
  App._foreground = true
  App.service = nil
  App.epoch = 0
  App.selectedVersionId = nil
  App._assetRuntime = nil
  App._cacheLoading = false
  App._performanceOverlay = nil
  App._perfArmed = false
  App._perfNextAt = nil
  App._perfEpoch = nil
  App._perfQueue = nil
  App.provisioner = nil
  App.launcherAudio = nil
  App.hapticFeedback = nil
  App._startupWarmup = nil
  App._saveLocationWarmup = nil
  App._bootPending = false
  App._realTouches = {}
  App._suspendedTouchIds = {}
  App._iconRecovery = nil
  App._pendingIconData = nil
  App.startupAudioSession = nil
  local okRun, runErr = pcall(fn, App, fakeNow, overlayMode)
  local created = App._performanceOverlay
  for _, key in ipairs(TELEMETRY_APP_KEYS) do
    App[key] = saved[key]
  end
  if created ~= nil and created ~= saved._performanceOverlay then
    pcall(function()
      created:release()
    end)
  end
  graphics.print = savedPrint
  graphics.getDimensions = savedDimensions
  graphics.getDPIScale = savedScale
  graphics.isActive = savedActive
  if love.window ~= nil then
    love.window.getSafeArea = savedSafeArea
  end
  if love.system ~= nil then
    love.system.getOS = savedGetOS
  end
  love.timer.getTime = savedGetTime
  if not okRun then
    error(runErr, 0)
  end
end

function T.tests.full_samples_the_selected_owners_at_most_every_quarter_second_starting_at_once()
  withTelemetryApp(function(App, fakeNow)
    local overlay = newOverlay()
    overlay:setMode("full")
    App._performanceOverlay = overlay
    local service = scriptedService(7)
    service.answer = scriptedCompilerSnapshot(3, 4)
    local queue = scriptedQueue(scriptedPreparationSnapshot(1, 1))
    App.service = service
    App.epoch = 7
    App.selectedVersionId = "heartgold"
    App._assetRuntime = { epoch = 7, preparationQueue = queue }
    fakeNow.value = 1000
    App._updateWorkerTelemetry()
    Assert.equal(#service.pollCalls, 1, "the first full tick samples at once")
    Assert.equal(service.pollCalls[1].epoch, 7, "the compiler poll names the selected epoch")
    Assert.equal(service.pollCalls[1].now, 1000, "the compiler poll carries the local receipt time")
    Assert.equal(queue.snapshotCalls, 1, "the first full tick snapshots the selected queue")
    fakeNow.value = 1000.1
    App._updateWorkerTelemetry()
    Assert.equal(#service.pollCalls, 1, "a faster tick sends no second query")
    Assert.equal(queue.snapshotCalls, 1, "a faster tick takes no second queue snapshot")
    fakeNow.value = 1000.25
    App._updateWorkerTelemetry()
    Assert.equal(#service.pollCalls, 2, "the quarter-second tick samples again")
    Assert.equal(queue.snapshotCalls, 2, "the quarter-second tick snapshots the queue again")
    fakeNow.value = 1010
    App._updateWorkerTelemetry()
    Assert.equal(#service.pollCalls, 3, "a long gap samples exactly once with no catch-up backlog")
    Assert.equal(queue.snapshotCalls, 3, "a long gap snapshots the queue exactly once")
    fakeNow.value = 1010.1
    App._updateWorkerTelemetry()
    Assert.equal(#service.pollCalls, 3, "the tick after a jump stays paced")
    local text = drawString(overlay, 800, 600)
    Assert.isTrue(hasPattern(text, "Compiler%s+3/4"), "the compiler snapshot reaches the full panel")
    Assert.isTrue(hasPattern(text, "Prep%s+1/1"), "the matching queue snapshot reaches the full panel")
    Assert.isTrue(hasToken(text, "Lua heap"), "the full panel carries the sampled host memory row")
  end)
end

function T.tests.simpler_presets_never_query_nor_wake_the_controller()
  withTelemetryApp(function(App, fakeNow, overlayMode)
    local overlay = newOverlay()
    overlay:setMode("simple")
    overlayMode.value = "simple"
    App._performanceOverlay = overlay
    local service = scriptedService(7)
    service.answer = scriptedCompilerSnapshot(3, 4)
    local queue = scriptedQueue(scriptedPreparationSnapshot(1, 1))
    App.service = service
    App.epoch = 7
    App.selectedVersionId = "heartgold"
    App._assetRuntime = { epoch = 7, preparationQueue = queue }
    for step = 1, 8 do
      fakeNow.value = 1000 + step * 0.25
      App._updateWorkerTelemetry()
    end
    service:pump()
    Assert.equal(#service.pollCalls, 0, "the simple preset never polls the compiler service")
    Assert.equal(queue.snapshotCalls, 0, "the simple preset never snapshots the queue")
    Assert.equal(service.clearCalls, 0, "an idle simple preset needs no observation reset")
    Assert.equal(#service.outbox, 0, "no observational query waits for the controller")
    Assert.equal(service.controllerWakeups, 0, "a settled controller sleeps through the simple preset")
    local text = drawString(overlay, 800, 600)
    Assert.isTrue(hasToken(text, "FPS"), "the simple preset keeps its frame row")
    Assert.isFalse(hasToken(text, "Compiler"), "the simple preset carries no compiler row")
    Assert.isFalse(hasToken(text, "Prep"), "the simple preset carries no preparation row")
    Assert.isFalse(hasToken(text, "Lua heap"), "the simple preset carries no memory row")
    overlay:setMode("off")
    overlayMode.value = "off"
    for step = 9, 12 do
      fakeNow.value = 1000 + step * 0.25
      App._updateWorkerTelemetry()
    end
    service:pump()
    Assert.equal(#service.pollCalls, 0, "the off preset never polls the compiler service")
    Assert.equal(queue.snapshotCalls, 0, "the off preset never snapshots the queue")
    Assert.equal(service.controllerWakeups, 0, "a settled controller sleeps through the off preset")
  end)
end

function T.tests.leaving_full_clears_worker_history_and_stales_the_observation()
  withTelemetryApp(function(App, fakeNow, overlayMode)
    local overlay = newOverlay()
    overlay:setMode("full")
    App._performanceOverlay = overlay
    local service = scriptedService(7)
    service.answer = scriptedCompilerSnapshot(3, 4)
    local queue = scriptedQueue(scriptedPreparationSnapshot(1, 1))
    App.service = service
    App.epoch = 7
    App.selectedVersionId = "heartgold"
    App._assetRuntime = { epoch = 7, preparationQueue = queue }
    fakeNow.value = 1000
    App._updateWorkerTelemetry()
    Assert.isTrue(hasPattern(drawString(overlay, 800, 600), "Compiler%s+3/4"), "setup shows live rows")
    overlay:setMode("simple")
    overlayMode.value = "simple"
    fakeNow.value = 1000.5
    App._updateWorkerTelemetry()
    Assert.equal(service.clearCalls, 1, "leaving full invalidates the service observation")
    Assert.equal(#service.pollCalls, 1, "leaving full sends no fresh query")
    overlay:setMode("full")
    local text = drawString(overlay, 800, 600)
    Assert.isTrue(hasPattern(text, "Compiler%s+%-%-"), "the cleared compiler history reads unavailable, not idle zero")
    Assert.isTrue(hasPattern(text, "Prep%s+%-%-"), "the cleared preparation history reads unavailable, not idle zero")
  end)
end

function T.tests.brief_snapshot_gaps_hold_the_last_display()
  local overlay = enabledOverlay("full")
  local base = 30000
  local now = feed(overlay, base, 1 / 60, 600)
  local function compilerSample(completed)
    return {
      busy = 3,
      limit = 4,
      workers = 4,
      requiredQueued = 1,
      backgroundQueued = 2,
      activeKinds = { map = 3 },
      completed = completed,
      failed = 0,
      oldestRequiredSeconds = 1.4,
      pendingPublications = 0,
    }
  end
  local function preparationSample()
    return {
      busy = 1,
      limit = 1,
      workers = 1,
      requiredQueued = 0,
      backgroundQueued = 3,
      activeKinds = { mesh = 1 },
      completed = 0,
      failed = 0,
      oldestRequiredSeconds = nil,
      readyPayloadBytes = 2 * 1048576,
    }
  end
  for step = 0, 8 do
    now = feed(overlay, now, 1 / 60, 15)
    overlay:setWorkerSnapshots(compilerSample(step), preparationSample(), now)
  end
  Assert.isTrue(hasPattern(drawString(overlay, 800, 600), "Compiler%s+3/4"), "setup shows live rows")
  now = feed(overlay, now, 1 / 60, 15)
  overlay:setWorkerSnapshots(nil, nil, now)
  local held = drawString(overlay, 800, 600)
  Assert.isTrue(
    hasPattern(held, "Compiler%s+3/4"),
    "a single missed receipt holds the last compiler display"
  )
  Assert.isFalse(hasPattern(held, "Compiler%s+%-%-"), "a query round-trip never flashes unavailable")
  Assert.isFalse(hasPattern(held, "Prep%s+%-%-"), "a query round-trip never flashes the preparation row")
  now = feed(overlay, now, 1 / 60, 90)
  overlay:setWorkerSnapshots(nil, nil, now)
  local stale = drawString(overlay, 800, 600)
  Assert.isTrue(hasPattern(stale, "Compiler%s+%-%-"), "a long absence retires to unavailable, not a held stale value")
  Assert.isTrue(hasPattern(stale, "Prep%s+%-%-"), "a long absence retires the preparation row too")
  overlay:release()
end

function T.tests.graph_floats_narrow_on_the_first_line_with_grouped_values()
  local overlay = enabledOverlay("simple")
  feed(overlay, 50000, 1 / 60, 600)
  local text = drawString(overlay, 800, 600)
  local first = lineWith(text, "FPS")
  Assert.notNil(first, "the strip labels its frame pacing")
  Assert.isTrue(first:find("|", 1, true) ~= nil, "paced values separate into groups")
  local full = enabledOverlay("full")
  feed(full, 51000, 1 / 60, 600)
  -- Row-leading titles share one value column, and header prints travel
  -- as styled label runs instead of flat strings.
  local raw = {}
  do
    local graphics = love.graphics
    local originalPrint = graphics.print
    graphics.print = function(printable)
      raw[#raw + 1] = printable
    end
    local ok, err = pcall(function()
      full:draw(graphics, { x = 0, y = 0, width = 800, height = 600 }, 1)
    end)
    graphics.print = originalPrint
    Assert.isTrue(ok, "the styled draw must not throw: " .. tostring(err))
  end
  Assert.isTrue(type(raw[1]) == "table", "header rows print styled label runs")
  local seenTitle, seenLabel, seenValue = false, false, false
  for _, part in ipairs(raw[1]) do
    if type(part) == "table" then
      if part[1] == 0.55 then
        seenTitle = true
      elseif part[1] == 1 then
        seenValue = true
      else
        seenLabel = true
      end
    elseif part == "FPS" then
      seenLabel = true
    end
  end
  Assert.isTrue(seenLabel, "metric names travel dim")
  Assert.isTrue(seenValue, "metric values travel bright")
  local flatRows = {}
  for _, printable in ipairs(raw) do
    flatRows[#flatRows + 1] = flattenPrint(printable)
  end
  local fullText = table.concat(flatRows, "\n")
  local compilerRow = lineWith(fullText, "Compiler")
  local prepRow = lineWith(fullText, "Prep")
  Assert.notNil(compilerRow, "the compiler row exists")
  Assert.notNil(prepRow, "the preparation row exists")
  Assert.equal(
    compilerRow:find("%-%-"),
    prepRow:find("%-%-"),
    "row-leading titles share one value column"
  )
  withGraphicsSpy(function(calls)
    full:draw(love.graphics, { x = 0, y = 0, width = 800, height = 600 }, 1)
    Assert.isTrue(#calls.lines > 0, "the enabled overlay draws its graph line")
    local maxY, minX = 0, math.huge
    local function note(x, y)
      if type(x) == "number" and x < minX then
        minX = x
      end
      if type(y) == "number" and y > maxY then
        maxY = y
      end
    end
    for _, args in ipairs(calls.lines) do
      if #args == 1 and type(args[1]) == "table" then
        local flat = args[1]
        for index = 1, #flat, 2 do
          note(flat[index], flat[index + 1])
        end
      else
        for index = 1, #args, 2 do
          note(args[index], args[index + 1])
        end
      end
    end
    Assert.isTrue(maxY <= 48, "the taller frametime graph still rides the header rows")
    Assert.isTrue(maxY > 20, "the graph grew past its old single-line height")
    Assert.isTrue(minX >= 600, "the frametime graph is much narrower, floating right")
  end)
  overlay:release()
  full:release()
end

function T.tests.focus_loss_clears_worker_history_and_stales_the_observation()
  withTelemetryApp(function(App, fakeNow)
    local overlay = newOverlay()
    overlay:setMode("full")
    App._performanceOverlay = overlay
    local service = scriptedService(7)
    service.answer = scriptedCompilerSnapshot(3, 4)
    local queue = scriptedQueue(scriptedPreparationSnapshot(1, 1))
    App.service = service
    App.epoch = 7
    App.selectedVersionId = "heartgold"
    App._assetRuntime = { epoch = 7, preparationQueue = queue }
    fakeNow.value = 1000
    App._updateWorkerTelemetry()
    Assert.isTrue(hasPattern(drawString(overlay, 800, 600), "Compiler%s+3/4"), "setup shows live rows")
    App.focus(false)
    Assert.equal(service.clearCalls, 1, "suspension invalidates the service observation")
    Assert.equal(#service.pollCalls, 1, "suspension sends no fresh query")
    local text = drawString(overlay, 800, 600)
    Assert.isTrue(hasPattern(text, "Compiler%s+%-%-"), "suspended worker history reads unavailable")
    App.focus(true)
    Assert.isTrue(App._foreground, "focus returns to the foreground")
  end)
end

function T.tests.epoch_and_queue_turnover_resample_the_new_identity_from_clean_history()
  withTelemetryApp(function(App, fakeNow)
    local overlay = newOverlay()
    overlay:setMode("full")
    App._performanceOverlay = overlay
    local service = scriptedService(7)
    service.answer = scriptedCompilerSnapshot(1, 1)
    local first = scriptedQueue(scriptedPreparationSnapshot(1, 1))
    App.service = service
    App.epoch = 7
    App.selectedVersionId = "heartgold"
    App._assetRuntime = { epoch = 7, preparationQueue = first }
    for step = 0, 4 do
      fakeNow.value = 1000 + step * 0.25
      App._updateWorkerTelemetry()
    end
    Assert.equal(#service.pollCalls, 5, "setup paces five paced samples")
    Assert.equal(first.snapshotCalls, 5, "setup snapshots the first queue five times")
    local replacement = scriptedQueue(scriptedPreparationSnapshot(2, 1))
    service.liveEpoch = 8
    App.epoch = 8
    App._assetRuntime = { epoch = 8, preparationQueue = replacement }
    fakeNow.value = 1001.25
    App._updateWorkerTelemetry()
    Assert.equal(service.clearCalls, 1, "epoch turnover invalidates the service observation")
    Assert.equal(#service.pollCalls, 6, "epoch turnover samples the new identity at once")
    Assert.equal(service.pollCalls[6].epoch, 8, "the fresh poll names the new epoch")
    Assert.equal(first.snapshotCalls, 5, "the retired queue is never sampled again")
    Assert.equal(replacement.snapshotCalls, 1, "turnover snapshots the replacement queue")
    local text = drawString(overlay, 800, 600)
    Assert.isTrue(hasPattern(text, "Prep%s+2/1"), "the replacement queue snapshot reaches the full panel")
    Assert.isTrue(hasPattern(text, "Busy%s+%-%-"), "rates re-anchor instead of blending retired history")
    local follower = scriptedQueue(scriptedPreparationSnapshot(0, 1))
    App._assetRuntime = { epoch = 8, preparationQueue = follower }
    fakeNow.value = 1001.5
    App._updateWorkerTelemetry()
    Assert.equal(service.clearCalls, 2, "queue replacement invalidates the service observation")
    Assert.equal(replacement.snapshotCalls, 1, "the replaced queue is never sampled again")
    Assert.equal(follower.snapshotCalls, 1, "queue replacement snapshots the new queue")
    Assert.isTrue(hasPattern(drawString(overlay, 800, 600), "Prep%s+0/1"), "the new queue snapshot reaches the full panel")
  end)
end

function T.tests.telemetry_borrows_owners_without_creating_them_and_leaves_readiness_alone()
  withTelemetryApp(function(App, fakeNow)
    local overlay = newOverlay()
    overlay:setMode("full")
    App._performanceOverlay = overlay
    App.epoch = 7
    App.selectedVersionId = "heartgold"
    fakeNow.value = 1000
    App._updateWorkerTelemetry()
    Assert.isNil(App.service, "observation without a service creates no service")
    Assert.isNil(App._assetRuntime, "observation without a runtime creates no runtime")
    local text = drawString(overlay, 800, 600)
    Assert.isTrue(hasPattern(text, "Compiler%s+%-%-"), "a missing compiler reads unavailable")
    Assert.isTrue(hasPattern(text, "Prep%s+%-%-"), "a missing queue reads unavailable")
    local service = scriptedService(7)
    service.answer = scriptedCompilerSnapshot(3, 4)
    local queue = scriptedQueue(scriptedPreparationSnapshot(1, 1))
    App.service = service
    App._assetRuntime = { epoch = 7, preparationQueue = queue }
    for step = 1, 4 do
      fakeNow.value = 1000 + step * 0.25
      App._updateWorkerTelemetry()
    end
    Assert.isTrue(App.service == service, "telemetry keeps the borrowed service")
    Assert.isTrue(App._assetRuntime.preparationQueue == queue, "telemetry keeps the borrowed queue")
    Assert.equal(#service.gameplayCalls, 0, "telemetry never touches readiness or admission paths")
    Assert.isFalse(App._cacheLoading, "telemetry never flips the execution policy")
  end)
end

function T.tests.the_production_update_polls_full_after_the_service_and_policy_work()
  withTelemetryApp(function(App, fakeNow, overlayMode)
    overlayMode.value = "full"
    local overlay = newOverlay()
    overlay:setMode("full")
    App._performanceOverlay = overlay
    local log = {}
    local service = scriptedService(7, log)
    service.answer = scriptedCompilerSnapshot(3, 4)
    local queue = scriptedQueue(scriptedPreparationSnapshot(1, 1), log)
    App.service = service
    App.epoch = 7
    App.selectedVersionId = "heartgold"
    App._assetRuntime = { epoch = 7, preparationQueue = queue }
    fakeNow.value = 1000
    App.update(1 / 60)
    Assert.deepEqual(log, { "serviceUpdate", "budget", "poll" }, "full polls after the service pump and policy sync")
    Assert.equal(#service.pollCalls, 1, "one production update takes one paced sample")
    Assert.equal(queue.snapshotCalls, 1, "one production update snapshots the queue once")
    Assert.equal(#service.gameplayCalls, 0, "the policy sync reports no change for steady gameplay")
    App.update(1 / 60)
    Assert.equal(#service.pollCalls, 1, "a back-to-back production update stays paced")
    local text = drawString(overlay, 800, 600)
    Assert.isTrue(hasPattern(text, "Compiler%s+3/4"), "production sampling reaches the full panel")
    Assert.isTrue(hasPattern(text, "Prep%s+1/1"), "the matching queue reaches the full panel")
    overlay:setMode("simple")
    overlayMode.value = "simple"
    App.update(1 / 60)
    Assert.equal(#service.pollCalls, 1, "the simpler preset stops production sampling")
    Assert.equal(queue.snapshotCalls, 1, "the simpler preset stops queue snapshots")
  end)
end

-- Foreground gate forwarding: the running-game host exposes the actual
-- currently blocked asset requirement beside its broad throughput
-- predicate. Only a pending requirement that truly prevents foreground
-- advance projects a gate with its fixed category and static label; ready,
-- authored-only, cancelled, and terminal states project nothing, an
-- uncertain phase never claims compilation, and forwarding observes the
-- child exactly once without polling readiness or changing progression.
function T.tests.foreground_gate_forwarding_reports_only_true_blockage()
  local ok, Game = pcall(require, "game.src.Game")
  Assert.isTrue(ok, "the running-game host must provide game.src.Game: " .. tostring(Game))
  Assert.isTrue(
    type(Game.performanceWait) == "function",
    "the running-game host forwards the actual foreground asset gate beside its throughput predicate"
  )
  local host = Game.new({ onExit = function() end })
  local idleCategory, idleLabel = host:performanceWait()
  Assert.isNil(idleCategory, "no state means no observed gate")
  Assert.isNil(idleLabel, "no state means no observed gate label")
  local observations = 0
  host:setState({
    dispose = function() end,
    isPreparingAssets = function()
      return true
    end,
    performanceWait = function()
      observations = observations + 1
      return "compilation", "New Game"
    end,
  })
  local pendingCategory, pendingLabel = host:performanceWait()
  Assert.equal(pendingCategory, "compilation", "a pending required milestone projects its proven phase")
  Assert.equal(pendingLabel, "New Game", "a pending required milestone projects its static context")
  Assert.equal(observations, 1, "forwarding observes the child exactly once without polling readiness")
  Assert.isTrue(host:isPreparingAssets(), "the throughput predicate stays independent of the gate projection")
  host:setState({
    dispose = function() end,
    performanceWait = function()
      return nil, nil
    end,
  })
  local readyCategory, readyLabel = host:performanceWait()
  Assert.isNil(readyCategory, "a ready loader awaiting its first draw is not blocked")
  Assert.isNil(readyLabel, "a ready loader awaiting its first draw carries no label")
  host:setState({
    dispose = function() end,
    performanceWait = function()
      return "assets", "Field entry"
    end,
  })
  local mixedCategory, mixedLabel = host:performanceWait()
  Assert.equal(mixedCategory, "assets", "a staged phase that is not proven never claims compilation")
  Assert.equal(mixedLabel, "Field entry", "an uncertain stage still names its static context")
  host:setState({ dispose = function() end })
  local bareCategory, bareLabel = host:performanceWait()
  Assert.isNil(bareCategory, "a state without the seam projects no gate")
  Assert.isNil(bareLabel, "a state without the seam projects no label")
  host:dispose()
end

return T
