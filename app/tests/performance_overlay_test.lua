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
  Assert.isTrue(
    ok,
    "the host frame overlay owns process-lifetime measurement and drawing: " .. tostring(module)
  )
  Assert.isTrue(
    type(module.new) == "function",
    "the host frame overlay exposes a process-lifetime constructor"
  )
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
  }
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
    calls.prints[#calls.prints + 1] = tostring(text)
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
    texts[#texts + 1] = tostring(text)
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
    Assert.isTrue(hasNumberNear(current, rate, rate * 0.02), rate .. " Hz reads its own rate, not an averaged reciprocal")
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
  Assert.isFalse(
    SaveFs.global(backend):exists(AUTHORITATIVE_PATH),
    "the session shortcut writes no device file"
  )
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
    type(port.performanceOverlayMode) == "function"
      and type(port.cyclePerformanceOverlay) == "function",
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
  Assert.equal(
    port.performanceOverlayMode(),
    "full",
    "a successful confirm retires the shortcut override"
  )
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
    Assert.equal(
      port.performanceOverlayMode(),
      "off",
      "a failed publication keeps the session override"
    )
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
    type(port.performanceOverlayMode) == "function"
      and type(port.cyclePerformanceOverlay) == "function",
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
    Assert.equal(
      port.performanceOverlayMode(),
      beforeShift,
      "shift plus F3 never cycles the product preset"
    )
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
  Assert.isTrue(
    dev._developmentOverlayVisible == true,
    "the developer toggle shows diagnostics in dev mode"
  )
  dev:toggleDeveloperDiagnostics()
  Assert.isFalse(
    dev._developmentOverlayVisible == true,
    "the developer toggle hides diagnostics again"
  )
  local product = setmetatable({ development = false, _developmentOverlayVisible = false }, FieldState)
  product:toggleDeveloperDiagnostics()
  Assert.isFalse(
    product._developmentOverlayVisible == true,
    "the developer toggle stays inert outside dev mode"
  )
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

return T
