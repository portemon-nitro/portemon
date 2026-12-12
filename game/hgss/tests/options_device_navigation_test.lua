-- Device rows in the scrolling Options geometry: keyboard focus walks from
-- the closing frame through every installation-wide choice before the
-- footer, the footer still wraps, choice pills hit-test their own stops
-- inside the shared 256-wide list, and the revealed list settles on its
-- closing rows without overlap. Headless: no graphics, no ROM; geometry is
-- pure and the presented plan resolves from deterministic display facts.

local Assert = require("tests.support.Assert")

local T = {
  metadata = { tags = { "options", "navigation" } },
  tests = {},
}

local function modules()
  local rowsOk, rows = pcall(require, "game.hgss.src.options.OptionsRows")
  Assert.isTrue(rowsOk, "the options row catalogue is missing: " .. tostring(rows))
  local interfaceOk, interface = pcall(require, "game.hgss.src.options.OptionsInterface")
  Assert.isTrue(interfaceOk, "the options geometry owner is missing: " .. tostring(interface))
  local stateOk, state = pcall(require, "game.hgss.src.options.OptionsScreenState")
  Assert.isTrue(stateOk, "the options screen state is missing: " .. tostring(state))
  return rows, interface, state
end

local function canonicalOptions(overrides)
  local base = {
    textSpeed = "fastest",
    battleScene = true,
    battleStyle = "shift",
    soundMode = "stereo",
    textFrame = 0,
    battleSpeed = 1,
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      base[key] = value
    end
  end
  return base
end

local function fakeVolumePort(committed)
  local port = { _committed = committed, _audible = committed }
  function port.read()
    return port._committed
  end
  function port.preview(percent)
    port._audible = percent
  end
  function port.commit(percent)
    port._committed = percent
    port._audible = percent
  end
  function port.restore()
    port._audible = port._committed
  end
  return port
end

local function fakeDevicePort()
  local port = {
    _settings = {
      schema = "portemon-device-preferences-v3",
      volumePercent = 80,
      touchMode = "tap",
      shortcuts = "auto",
      vibration = false,
      gamepadLayout = "auto",
      performanceOverlay = "off",
      uiScaling = "auto",
    },
    commits = 0,
  }
  function port.current()
    return port._settings
  end
  function port.previewVolume(_) end
  function port.commit(_)
    port.commits = port.commits + 1
  end
  function port.restore() end
  return port
end

local function label(text)
  return { text = text, tokens = { { kind = "glyph", text = text } } }
end

local function semanticLabels()
  local frameValues = {}
  for slot = 0, 19 do
    frameValues[slot] = label("TYPE " .. (slot + 1))
  end
  return {
    title = label("OPTIONS"),
    textSpeed = label("TEXT SPEED"),
    battleScene = label("BATTLE SCENE"),
    battleStyle = label("BATTLE STYLE"),
    soundMode = label("SOUND"),
    textFrame = label("FRAME"),
    volume = label("VOLUME"),
    battleSpeed = label("BATTLE SPEED"),
    touchMode = label("TOUCH"),
    shortcuts = label("SHORTCUTS"),
    vibration = label("VIBRATION"),
    gamepadLayout = label("GAMEPAD"),
    confirm = label("CONFIRM"),
    quit = label("QUIT"),
    textSpeedValues = { mid = label("MID"), fast = label("FAST"), turbo = label("TURBO") },
    battleSceneValues = { on = label("ON"), off = label("OFF") },
    battleStyleValues = { shift = label("SHIFT"), set = label("SET") },
    soundModeValues = { stereo = label("STEREO"), mono = label("MONO") },
    frameValues = frameValues,
  }
end

local function openMenu()
  local _, _, State = modules()
  local port = fakeVolumePort(80)
  local applied = 0
  local state = State.new({
    playerOptions = canonicalOptions(),
    volume = port:read(),
    preparePlayerOptions = function(_)
      local transaction = {}
      function transaction.apply()
        applied = applied + 1
      end
      function transaction.rollback() end
      return transaction
    end,
    audioPreferences = port,
    devicePreferences = fakeDevicePort(),
    applyChannelMode = function(_) end,
    effect = function(_) end,
    semantic = { labels = semanticLabels() },
  })
  Assert.equal(applied, 0, "opening the menu applies nothing")
  return state
end

local function singleMeasurement()
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  return {
    width = 512,
    height = 384,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 512, height = 384 },
      role = "world",
      touch = true,
    }),
    pixelRatio = 1,
    signature = "options-device-navigation",
  }
end

local function openPresentedMenu()
  local _, _, State = modules()
  local port = fakeVolumePort(80)
  local presentationPort = {}
  function presentationPort.prepare()
    return true
  end
  function presentationPort.dispose() end
  local state = State.new({
    playerOptions = canonicalOptions(),
    volume = port:read(),
    preparePlayerOptions = function(_)
      local transaction = {}
      function transaction.apply() end
      function transaction.rollback() end
      return transaction
    end,
    audioPreferences = port,
    devicePreferences = fakeDevicePort(),
    applyChannelMode = function(_) end,
    effect = function(_) end,
    semantic = { labels = semanticLabels() },
    measureDisplay = function()
      return singleMeasurement()
    end,
    presentationPort = presentationPort,
  })
  state:updateFixed({})
  Assert.isTrue(state:status().presentation ~= nil, "the presented menu publishes its plan")
  return state
end

local function down(state, count)
  for _ = 1, count do
    state:updateFixed({ { type = "navigate", direction = "down" } })
  end
end

local function walkDownTo(state, id)
  for _ = 1, 14 do
    if state:status().focusId == id then
      return
    end
    state:updateFixed({ { type = "navigate", direction = "down" } })
  end
  error("options never focuses " .. id, 0)
end

function T.tests.focus_walks_from_text_frame_through_every_device_row_to_confirm()
  modules()
  local state = openMenu()
  Assert.equal(state:status().focusId, "textSpeed", "the menu opens on the first row")
  for _ = 1, 8 do
    if state:status().focusId == "textFrame" then
      break
    end
    state:updateFixed({ { type = "navigate", direction = "down" } })
  end
  Assert.equal(state:status().focusId, "textFrame", "walking down reaches the closing frame")
  local expected =
    { "touchMode", "shortcuts", "vibration", "gamepadLayout", "performanceOverlay", "uiScaling", "volume", "confirm" }
  for _, rowId in ipairs(expected) do
    state:updateFixed({ { type = "navigate", direction = "down" } })
    Assert.equal(state:status().focusId, rowId, "focus walks the device group in catalogue order")
  end
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(state:status().focusId, "textSpeed", "confirm wraps to the first row")
  state:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(state:status().focusId, "quit", "the first row reaches quit going up")
  state:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(state:status().focusId, "volume", "quit returns to the last row going up")
end

function T.tests.footer_left_right_and_row_left_right_keep_their_existing_behavior()
  local _, Interface = modules()
  Assert.equal(Interface.focusNext("confirm", "right"), "quit", "confirm reaches quit going right")
  Assert.equal(Interface.focusNext("quit", "left"), "confirm", "quit returns going left")
  Assert.equal(
    Interface.focusNext("confirm", "left"),
    "return_to_title",
    "confirm reaches the return action going left"
  )
  Assert.equal(
    Interface.focusNext("return_to_title", "left"),
    "return_to_title",
    "the return action clamps going left"
  )
  Assert.equal(
    Interface.focusNext("return_to_title", "right"),
    "confirm",
    "the return action returns to confirm going right"
  )
  Assert.equal(Interface.focusNext("quit", "right"), "quit", "quit clamps going right")
  Assert.equal(Interface.focusNext("touchMode", "left"), "touchMode", "device rows never move focus sideways")
  Assert.equal(Interface.focusNext("gamepadLayout", "right"), "gamepadLayout", "device rows never move focus sideways")
end

function T.tests.device_rows_hit_test_their_own_stops_inside_the_shared_list()
  local _, Interface = modules()
  Assert.isTrue(Interface.isRow("touchMode"), "the list owns the installation touch row")
  Assert.isTrue(Interface.isRow("shortcuts"), "the list owns the installation shortcut row")
  Assert.isTrue(Interface.isRow("vibration"), "the list owns the installation vibration row")
  Assert.isTrue(Interface.isRow("gamepadLayout"), "the list owns the installation controller-family row")
  local state = openPresentedMenu()
  walkDownTo(state, "volume")
  Assert.equal(state:status().focusId, "volume", "the device group scrolls into view before tapping")
  local tapped = assert(state:status().presentation.content, "the plan carries its content")
  for _, row in ipairs(assert(tapped.rows, "the plan carries its rows")) do
    Assert.isTrue(row.rect.x == 0 and row.rect.width == 256, row.id .. " spans the shared list width")
  end
  local expectations = {
    { row = "touchMode", index = 2 },
    { row = "shortcuts", index = 3 },
    { row = "vibration", index = 1 },
    { row = "gamepadLayout", index = 3 },
  }
  for _, expected in ipairs(expectations) do
    walkDownTo(state, expected.row)
    local content = assert(state:status().presentation.content, "the plan carries its content")
    local found = nil
    for y = 0, 191 do
      for x = 0, 255 do
        local hit = Interface.hitTest(content, x, y)
        if hit ~= nil and hit.target == expected.row and hit.control == "value" and hit.index == expected.index then
          found = { x = x, y = y, hit = hit }
          break
        end
      end
      if found ~= nil then
        break
      end
    end
    Assert.notNil(found, expected.row .. " publishes a touch region for its stop " .. expected.index)
  end
end

function T.tests.presented_touch_selects_a_device_stop_without_moving_focus_away()
  local _, Interface = modules()
  Assert.isTrue(Interface.isRow("touchMode"), "the list owns the installation touch row")
  local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
  local state = openPresentedMenu()
  walkDownTo(state, "touchMode")
  Assert.equal(state:status().focusId, "touchMode", "the touch row reveals before tapping")
  local status = state:status()
  local content = assert(status.presentation.content, "the plan carries its content")
  local pane = nil
  for _, entry in ipairs(assert(status.presentation.panes, "the plan carries its panes")) do
    if entry.id == "content" then
      pane = entry
    end
  end
  Assert.notNil(pane, "the plan carries its content pane")
  local lx, ly = nil, nil
  for y = 0, 191 do
    for x = 0, 255 do
      local hit = Interface.hitTest(content, x, y)
      if hit ~= nil and hit.target == "touchMode" and hit.control == "value" and hit.index == 2 then
        lx, ly = x, y
        break
      end
    end
    if lx ~= nil then
      break
    end
  end
  Assert.notNil(lx, "the touch row publishes its second stop")
  local hx, hy = LayoutGeometry.logicalToHost(pane.placement, lx, ly)
  state:updateFixed({ { type = "pointer_down", pointerId = "touch:0", x = hx, y = hy } })
  state:updateFixed({ { type = "pointer_up", pointerId = "touch:0", x = hx, y = hy } })
  local selected = nil
  for _, row in ipairs(assert(state:status().rows, "the status publishes its rows")) do
    if row.id == "touchMode" then
      selected = row
    end
  end
  Assert.notNil(selected, "the touched installation row stays published")
  Assert.equal(selected.value, "pad", "touch on the second pill selects the pad choice")
  Assert.equal(state:status().focusId, "touchMode", "the touched row owns focus after selection")
end

function T.tests.focusing_the_last_rows_reveals_them_without_clipping_the_footer()
  local _, Interface = modules()
  Assert.isTrue(Interface.isRow("gamepadLayout"), "the list owns the installation controller-family row")
  local state = openPresentedMenu()
  walkDownTo(state, "volume")
  Assert.equal(state:status().focusId, "volume", "walking down reaches the closing volume row")
  local status = state:status()
  local content = assert(status.presentation.content, "the plan carries its content")
  Assert.isTrue(status.scrollOffset >= content.scrollMax, "focusing the last device row settles the list at its end")
  local footer = assert(content.footer, "the plan carries its footer")
  Assert.isTrue(
    footer.y + footer.height <= 192,
    "the footer stays inside the logical body beside the revealed device rows"
  )
  local extent = assert(content.listViewport.height, "the plan carries its list height")
  local total = Interface.totalHeight()
  Assert.equal(
    total,
    5 * 24 + 72 + 6 * 24 + 24,
    "the list stacks five player rows, the frame, six device rows, then volume"
  )
  Assert.equal(status.scrollOffset, total - extent, "the settled offset reveals the closing rows exactly")
end

-- The leaf gap rule follows the scrolled list: a gap inside the revealed
-- battleStyle row arms its nearer stop for a real touch or mouse press, the
-- equidistant midpoint stays a miss, and a gap scrolled out of the list
-- viewport never arms.
function T.tests.gap_assist_follows_the_scrolled_list_offset()
  local _, Interface = modules()
  local state = openPresentedMenu()
  state:updateFixed({ { type = "scroll", delta = 48 } })
  local status = state:status()
  Assert.equal(status.scrollOffset, 48, "the wheel scroll reveals the next rows")
  local plan = assert(status.presentation, "the presented menu publishes its plan")
  local content = assert(plan.content, "the plan carries its content")
  local assisted = plan.mapInput({ type = "pointer_down", pointerId = "touch:0", x = 170, y = 36 }, {}, plan)
  local hit = assert(assisted ~= nil and assisted.hit, "a gap inside the revealed row is not a miss")
  Assert.deepEqual(
    { target = hit.target, control = hit.control, index = hit.index },
    { target = "battleStyle", control = "value", index = 1 },
    "the unique nearer stop arms through the scrolled offset"
  )
  local exact = plan.mapInput({ type = "pointer_down", pointerId = "touch:0", x = 130, y = 36 }, {}, plan)
  local exactHit = assert(exact ~= nil and exact.hit, "the exact pill still answers")
  Assert.equal(exactHit.index, 1, "an exact hit wins over any nearby gap candidate")
  local tie = plan.mapInput({ type = "pointer_down", pointerId = "touch:0", x = 180, y = 36 }, {}, plan)
  Assert.isTrue(tie == nil or tie.hit == nil, "the equidistant midpoint stays a miss")
  local mouse = plan.mapInput({ type = "pointer_down", pointerId = "mouse:1", x = 170, y = 36 }, {}, plan)
  local mouseHit = assert(mouse ~= nil and mouse.hit, "a mouse press on the same gap is not a miss")
  Assert.deepEqual(
    { target = mouseHit.target, control = mouseHit.control, index = mouseHit.index },
    { target = "battleStyle", control = "value", index = 1 },
    "the unique nearer stop answers the gap click through the scrolled offset"
  )
  local scrolledAway = plan.mapInput({ type = "pointer_down", pointerId = "touch:0", x = 154, y = -12 }, {}, plan)
  Assert.isTrue(scrolledAway == nil or scrolledAway.hit == nil, "a gap scrolled out of the list viewport never arms")
end

return T
