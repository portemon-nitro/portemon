-- Device values inside the Options draft: edits to the installation-wide
-- choices join the detached draft beside the player fields, Confirm
-- prepares the player transaction first and publishes one whole device
-- record after it, a failed publication keeps the screen open with its
-- error and rolls the player attempt back, and Quit or disposal restores
-- the committed gain without publishing anything. Headless: no graphics,
-- no ROM; the volume port, the device port, the channel sink, and the
-- player preparation are deterministic fakes at the true host boundaries.

local Assert = require("tests.support.Assert")

local T = {
  metadata = { tags = { "options", "draft" } },
  tests = {},
}

local function stateModule()
  local ok, module = pcall(require, "game.hgss.src.options.OptionsScreenState")
  Assert.isTrue(ok, "OptionsScreenState missing: " .. tostring(module))
  return module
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

local function defaultDeviceSettings()
  return {
    schema = "portemon-device-preferences-v3",
    volumePercent = 80,
    touchMode = "tap",
    shortcuts = "auto",
    vibration = false,
    gamepadLayout = "auto",
    performanceOverlay = "off",
    uiScaling = "auto",
  }
end

local function copySettings(settings)
  local copy = {}
  for key, value in pairs(settings) do
    copy[key] = value
  end
  return copy
end

local function fakeVolumePort(committed)
  local port = { _committed = committed, _audible = committed, commits = 0, restores = 0 }
  function port.read()
    return port._committed
  end
  function port.preview(percent)
    port._audible = percent
  end
  function port.commit(percent)
    port.commits = port.commits + 1
    port._committed = percent
    port._audible = percent
  end
  function port.restore()
    port.restores = port.restores + 1
    port._audible = port._committed
  end
  return port
end

local function fakeDevicePort(overrides)
  local port = {
    _settings = defaultDeviceSettings(),
    commits = 0,
    restores = 0,
    previews = 0,
    failNextCommit = nil,
    log = {},
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      port._settings[key] = value
    end
  end
  function port.current()
    return port._settings
  end
  function port.previewVolume(percent)
    port.previews = port.previews + 1
    port._audiblePreview = percent
  end
  function port.commit(candidate)
    port.commits = port.commits + 1
    port.log[#port.log + 1] = "device.commit"
    if port.failNextCommit ~= nil then
      local failure = port.failNextCommit
      port.failNextCommit = nil
      error(failure, 0)
    end
    port._settings = copySettings(candidate)
    port._settings.schema = "portemon-device-preferences-v3"
  end
  function port.restore()
    port.restores = port.restores + 1
  end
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

local function openDeviceMenu(opts)
  opts = opts or {}
  local State = stateModule()
  local volumePort = fakeVolumePort(opts.volume == nil and 80 or opts.volume)
  local devicePort = fakeDevicePort(opts.device)
  local applied = 0
  local rolledBack = 0
  local lastCandidate = nil
  local log = devicePort.log
  local played = {}
  local channels = {}
  local prepare = opts.prepare
  if prepare == nil then
    prepare = function(values)
      lastCandidate = values
      local consumed = false
      local transaction = {}
      function transaction.apply()
        Assert.isFalse(consumed, "the prepared application applies exactly once")
        consumed = true
        applied = applied + 1
        log[#log + 1] = "player.apply"
      end
      function transaction.rollback()
        rolledBack = rolledBack + 1
        log[#log + 1] = "player.rollback"
      end
      return transaction
    end
  end
  if opts.failDeviceCommit ~= nil then
    devicePort.failNextCommit = opts.failDeviceCommit
  end
  local state = State.new({
    playerOptions = canonicalOptions(opts.playerOptions),
    volume = volumePort:read(),
    preparePlayerOptions = prepare,
    audioPreferences = volumePort,
    devicePreferences = devicePort,
    applyChannelMode = function(mode)
      channels[#channels + 1] = mode
    end,
    effect = function(sequence)
      played[#played + 1] = sequence
    end,
    semantic = { labels = semanticLabels() },
  })
  return {
    state = state,
    volumePort = volumePort,
    devicePort = devicePort,
    played = played,
    channels = channels,
    applied = function()
      return applied
    end,
    rolledBack = function()
      return rolledBack
    end,
    candidate = function()
      return lastCandidate
    end,
  }
end

local function rowById(status, id)
  for _, row in ipairs(assert(status.rows, "the status publishes its rows")) do
    if row.id == id then
      return row
    end
  end
  error("row " .. id .. " is not published", 0)
end

local function editRow(state, row, index)
  local Interface = require("game.hgss.src.options.OptionsInterface")
  Assert.isTrue(Interface.isRow(row), "the menu owns the installation " .. row .. " row")
  state:updateFixed({ { type = "direct-select", row = row, index = index } })
end

function T.tests.device_rows_publish_committed_installation_values_beside_player_rows()
  stateModule()
  local opened = openDeviceMenu({
    device = { touchMode = "pad", shortcuts = "off", vibration = true, gamepadLayout = "xbox" },
  })
  local status = opened.state:status()
  Assert.equal(rowById(status, "touchMode").value, "pad", "the touch row opens on the committed choice")
  Assert.equal(rowById(status, "shortcuts").value, "off", "the shortcut row opens on the committed choice")
  Assert.equal(rowById(status, "vibration").value, true, "the vibration row opens on the committed choice")
  Assert.equal(rowById(status, "gamepadLayout").value, "xbox", "the controller-family row opens on its choice")
  Assert.equal(rowById(status, "performanceOverlay").value, "off", "the overlay row opens on its committed default")
  Assert.equal(rowById(status, "textSpeed").value, "fastest", "the player rows keep their own values")
end

function T.tests.device_edits_commit_as_one_record_after_the_player_transaction()
  stateModule()
  local opened = openDeviceMenu()
  editRow(opened.state, "touchMode", 2)
  editRow(opened.state, "shortcuts", 2)
  editRow(opened.state, "vibration", 2)
  editRow(opened.state, "gamepadLayout", 2)
  opened.state:updateFixed({ { type = "slider-set", row = "volume", index = 82 } })
  Assert.isTrue(opened.state:status().dirty, "device edits dirty the draft")
  opened.state:updateFixed({ { type = "activate", id = "confirm" } })
  Assert.deepEqual(opened.state:takeResult(), { kind = "close" }, "the device confirm closes once")
  Assert.equal(opened.applied(), 1, "Confirm prepares and applies the player transaction first")
  Assert.equal(opened.devicePort.commits, 1, "Confirm publishes exactly one whole device record")
  Assert.deepEqual(
    opened.devicePort.log,
    { "player.apply", "device.commit" },
    "the device commit lands after the player apply"
  )
  local committed = opened.devicePort.current()
  Assert.equal(committed.volumePercent, 81, "the published record carries the edited volume")
  Assert.equal(committed.touchMode, "pad", "the published record carries the edited touch choice")
  Assert.equal(committed.shortcuts, "on", "the published record carries the edited shortcut choice")
  Assert.equal(committed.vibration, true, "the published record carries the edited vibration choice")
  Assert.equal(committed.gamepadLayout, "nds", "the published record carries the edited controller family")
  Assert.equal(committed.performanceOverlay, "off", "the published record carries the unedited overlay choice")
  Assert.equal(committed.schema, "portemon-device-preferences-v3", "the published record carries its schema")
end

function T.tests.density_edit_dirties_the_draft_and_publishes_beside_preserved_fields()
  stateModule()
  local opened = openDeviceMenu()
  Assert.isFalse(opened.state:status().dirty, "the untouched draft opens clean")
  editRow(opened.state, "uiScaling", 3)
  Assert.isTrue(opened.state:status().dirty, "the density edit dirties the draft")
  opened.state:updateFixed({ { type = "activate", id = "confirm" } })
  Assert.deepEqual(opened.state:takeResult(), { kind = "close" }, "the density confirm closes once")
  Assert.equal(opened.devicePort.commits, 1, "Confirm publishes exactly one whole device record")
  local committed = opened.devicePort.current()
  Assert.equal(committed.uiScaling, "fit", "the published record carries the edited density choice")
  Assert.equal(committed.touchMode, "tap", "the published record preserves the unedited touch choice")
  Assert.equal(committed.performanceOverlay, "off", "the published record preserves the unedited overlay choice")
  Assert.equal(committed.schema, "portemon-device-preferences-v3", "the published record carries its schema")
end

function T.tests.device_fields_never_enter_the_player_candidate()
  stateModule()
  local opened = openDeviceMenu()
  editRow(opened.state, "touchMode", 2)
  editRow(opened.state, "gamepadLayout", 3)
  opened.state:updateFixed({ { type = "slider-set", row = "volume", index = 61 } })
  opened.state:updateFixed({ { type = "activate", id = "confirm" } })
  Assert.deepEqual(opened.state:takeResult(), { kind = "close" }, "the mixed confirm closes once")
  local candidate = assert(opened.candidate(), "Confirm prepares a player candidate")
  Assert.isNil(candidate.touchMode, "the touch choice never enters the player candidate")
  Assert.isNil(candidate.shortcuts, "the shortcut choice never enters the player candidate")
  Assert.isNil(candidate.vibration, "the vibration choice never enters the player candidate")
  Assert.isNil(candidate.gamepadLayout, "the controller family never enters the player candidate")
  Assert.isNil(candidate.volume, "the volume never enters the player candidate")
  local keys = {}
  for key in pairs(candidate) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  Assert.deepEqual(
    keys,
    { "battleScene", "battleSpeed", "battleStyle", "soundMode", "textFrame", "textSpeed" },
    "the player candidate carries exactly the six player fields"
  )
end

function T.tests.failed_device_commit_keeps_the_screen_open_and_rolls_the_player_transaction_back()
  stateModule()
  local opened = openDeviceMenu({ failDeviceCommit = "injected device publication failure" })
  local committedBefore = opened.devicePort.current()
  editRow(opened.state, "touchMode", 2)
  opened.state:updateFixed({ { type = "slider-set", row = "volume", index = 62 } })
  opened.state:updateFixed({ { type = "activate", id = "confirm" } })
  Assert.isNil(opened.state:takeResult(), "a failed device publication never closes the screen")
  Assert.isTrue(opened.state:status().open, "the failed confirm leaves the screen open")
  Assert.isTrue(
    type(opened.state:status().error) == "string" and opened.state:status().error ~= "",
    "the failed confirm names its error"
  )
  Assert.equal(opened.rolledBack(), 1, "a failed device commit rolls the player transaction back")
  Assert.isTrue(
    opened.devicePort.current() == committedBefore,
    "a failed device commit keeps the committed snapshot identity"
  )
  Assert.equal(rowById(opened.state:status(), "touchMode").value, "pad", "the failed confirm keeps its draft")
  -- The kept draft retries cleanly once the store heals.
  opened.state:updateFixed({ { type = "activate", id = "confirm" } })
  Assert.deepEqual(opened.state:takeResult(), { kind = "close" }, "the healed retry closes once")
  Assert.equal(opened.devicePort.commits, 2, "the retry publishes the kept draft")
  Assert.equal(opened.devicePort.current().touchMode, "pad", "the retry publishes the kept touch choice")
end

function T.tests.quit_discards_device_edits_and_restores_the_committed_gain()
  stateModule()
  local opened = openDeviceMenu({
    device = { touchMode = "pad", shortcuts = "auto", vibration = false, gamepadLayout = "auto" },
  })
  local committedBefore = opened.devicePort.current()
  editRow(opened.state, "touchMode", 1)
  Assert.equal(rowById(opened.state:status(), "touchMode").value, "tap", "the draft carries the touch edit")
  opened.state:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(opened.state:takeResult(), { kind = "close" }, "quit closes once")
  Assert.equal(opened.devicePort.commits, 0, "quit publishes no device record")
  Assert.isTrue(opened.devicePort.current() == committedBefore, "quit keeps the committed snapshot identity")
  Assert.equal(opened.volumePort._audible, 80, "quit restores the committed gain")
  Assert.equal(opened.applied(), 0, "quit never applies the player transaction")
end

return T
