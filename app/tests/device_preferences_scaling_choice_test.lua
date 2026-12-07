-- Installation-wide display-density choice: one extra durable enum beside
-- the volume, touch, shortcut, vibration, controller-family, and overlay
-- choices. Valid older records normalize the choice to automatic in memory
-- without rewriting their file, a confirmed selection publishes it in the
-- newest record and survives restarts, and cancelled or failed
-- confirmations keep the previously committed policy. The Options catalogue
-- carries the matching three-stop row after the device rows, and the
-- Options draft carries the choice through Confirm exactly once.
-- Headless: an isolated in-memory save backend and a recording gain
-- applicator stand in for the save directory and the host master volume.

local Assert = require("tests.support.Assert")
local FakeCache = require("tests.support.FakeCache")
local SaveFs = require("libs.storage.src.SaveFs")

local T = {
  metadata = { tags = { "device", "preferences" } },
  tests = {},
}

local AUTHORITATIVE_PATH = "preferences/device.lua"

local function deviceModule()
  local ok, module = pcall(require, "app.src.DevicePreferences")
  Assert.isTrue(ok, "the installation-wide device settings record owner is missing: " .. tostring(module))
  return module
end

local function rowsModule()
  local ok, module = pcall(require, "game.hgss.src.options.OptionsRows")
  Assert.isTrue(ok, "the options row catalogue is missing: " .. tostring(module))
  return module
end

local function stateModule()
  local ok, module = pcall(require, "game.hgss.src.options.OptionsScreenState")
  Assert.isTrue(ok, "OptionsScreenState missing: " .. tostring(module))
  return module
end

local function gainRecorder()
  local calls = {}
  local function setGain(gain)
    calls[#calls + 1] = gain
  end
  return setGain, calls
end

local function storageFor(backend)
  return SaveFs.global(backend)
end

local function openPreferences(backend, setGain)
  return deviceModule().new({ storage = storageFor(backend), setGain = setGain })
end

local function authoritativeRecord(backend)
  local record, err = storageFor(backend):loadLua(AUTHORITATIVE_PATH)
  Assert.isNil(err, "the authoritative device file must decode: " .. tostring(err))
  return assert(record, "the authoritative device file must exist")
end

local function committedSettings(port)
  return port.current()
end

local function fullCandidate(overrides)
  local base = {
    volumePercent = 80,
    touchMode = "tap",
    shortcuts = "auto",
    vibration = false,
    gamepadLayout = "auto",
    performanceOverlay = "off",
    uiScaling = "auto",
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      base[key] = value
    end
  end
  return base
end

function T.tests.older_records_normalize_the_density_choice_to_automatic_without_rewriting_their_file()
  deviceModule()
  local cases = {
    {
      body = 'return { schema = "portemon-device-preferences-v1", volumePercent = 61, touchMode = "pad",'
        .. ' shortcuts = "off", vibration = true, gamepadLayout = "xbox" }',
      overlay = "off",
    },
    {
      body = 'return { schema = "portemon-device-preferences-v2", volumePercent = 61, touchMode = "pad",'
        .. ' shortcuts = "off", vibration = true, gamepadLayout = "xbox", performanceOverlay = "full" }',
      overlay = "full",
    },
  }
  for _, case in ipairs(cases) do
    local backend = FakeCache.new()
    local body = case.body
    storageFor(backend):write(AUTHORITATIVE_PATH, body)
    local setGain, gains = gainRecorder()
    local port = openPreferences(backend, setGain)
    local current = committedSettings(port)
    Assert.equal(current.uiScaling, "auto", "an older record normalizes the density choice to automatic")
    Assert.equal(current.volumePercent, 61, "normalization preserves the stored volume")
    Assert.equal(current.touchMode, "pad", "normalization preserves the stored touch choice")
    -- The older record predates the density choice, and the oldest record
    -- predates the overlay choice too: each keeps its stored values and
    -- defaults only what its schema never carried.
    Assert.equal(current.performanceOverlay, case.overlay, "normalization keeps the overlay the record carries")
    Assert.equal(
      storageFor(backend):read(AUTHORITATIVE_PATH),
      body,
      "normalization never rewrites the stored file on read"
    )
    Assert.equal(gains[1], 61 / 100, "boot applies the stored gain")
  end
end

function T.tests.confirmed_density_choice_publishes_the_newest_record_and_survives_restart()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, _ = gainRecorder()
  local port = openPreferences(backend, setGain)
  port.commit(fullCandidate({ uiScaling = "fit" }))
  Assert.equal(committedSettings(port).uiScaling, "fit", "the commit publishes the density choice")
  local record = authoritativeRecord(backend)
  Assert.equal(record.schema, "portemon-device-preferences-v3", "the commit publishes the newest schema")
  Assert.equal(record.uiScaling, "fit", "the published file carries the density choice")
  Assert.equal(record.volumePercent, 80, "the published file preserves the other device fields")
  local restartGain, restartGains = gainRecorder()
  local restarted = openPreferences(backend, restartGain)
  Assert.equal(
    committedSettings(restarted).uiScaling,
    "fit",
    "the density choice survives a restart and a version or save switch"
  )
  Assert.equal(#restartGains, 1, "restart applies the gain exactly once before any audio")
end

function T.tests.unknown_density_choices_are_rejected_without_side_effects()
  deviceModule()
  local backend = FakeCache.new()
  local setGain, gains = gainRecorder()
  local port = openPreferences(backend, setGain)
  local gainCount = #gains
  local badCandidates = {
    fullCandidate({ uiScaling = "huge" }),
    fullCandidate({ uiScaling = "" }),
    fullCandidate({ uiScaling = true }),
    fullCandidate({ uiScaling = 0 }),
  }
  local missing = fullCandidate()
  missing.uiScaling = nil
  badCandidates[#badCandidates + 1] = missing
  for _, candidate in ipairs(badCandidates) do
    Assert.throws(function()
      port.commit(candidate)
    end, "the commit must reject the malformed density choice")
  end
  Assert.equal(#gains, gainCount, "rejected density choices change no gain")
  Assert.isFalse(storageFor(backend):exists(AUTHORITATIVE_PATH), "rejected density choices write nothing")
end

function T.tests.density_row_sits_after_the_device_rows_with_three_short_labels()
  local rows = rowsModule()
  local ids = assert(rows.ROW_IDS, "the catalogue publishes its row order")
  local position = nil
  for index, rowId in ipairs(ids) do
    if rowId == "uiScaling" then
      position = index
    end
  end
  Assert.notNil(position, "the catalogue carries the density row")
  local overlayPosition = nil
  local volumePosition = nil
  for index, rowId in ipairs(ids) do
    if rowId == "performanceOverlay" then
      overlayPosition = index
    elseif rowId == "volume" then
      volumePosition = index
    end
  end
  Assert.isTrue(
    position > assert(overlayPosition, "the overlay row anchors the device group")
      and position < assert(volumePosition, "the volume slider stays last"),
    "the density row is appended after the existing device rows"
  )
  Assert.equal(rows.rowKind("uiScaling"), "choice", "the density row stays a discrete choice row")
  Assert.equal(rows.valueCount("uiScaling"), 3, "the density row derives its stop count from its declared stops")
  local stops = { "auto", "integer", "fit" }
  for index, value in ipairs(stops) do
    Assert.equal(rows.indexFor("uiScaling", value), index, "the density row keeps its stop order")
    Assert.equal(rows.valueAt("uiScaling", index), value, "the density row round-trips its stop")
  end
  Assert.deepEqual(
    rows.choiceLabels("uiScaling", nil),
    { "AUTO", "INTEGER", "FIT" },
    "the density row keeps its short authored labels"
  )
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
    uiScaling = label("UI SCALING"),
    confirm = label("CONFIRM"),
    quit = label("QUIT"),
    textSpeedValues = { mid = label("MID"), fast = label("FAST"), turbo = label("TURBO") },
    battleSceneValues = { on = label("ON"), off = label("OFF") },
    battleStyleValues = { shift = label("SHIFT"), set = label("SET") },
    soundModeValues = { stereo = label("STEREO"), mono = label("MONO") },
    frameValues = frameValues,
  }
end

local function canonicalOptions()
  return {
    textSpeed = "fastest",
    battleScene = true,
    battleStyle = "shift",
    soundMode = "stereo",
    textFrame = 0,
    battleSpeed = 1,
  }
end

local function openDensityMenu(opts)
  opts = opts or {}
  local State = stateModule()
  local deviceSettings = {
    volumePercent = 80,
    touchMode = "tap",
    shortcuts = "auto",
    vibration = false,
    gamepadLayout = "auto",
    performanceOverlay = "off",
    uiScaling = "integer",
  }
  if opts.device ~= nil then
    for key, value in pairs(opts.device) do
      deviceSettings[key] = value
    end
  end
  local committed = deviceSettings
  local port = { commits = 0, failNextCommit = opts.failDeviceCommit, log = {} }
  function port.current()
    return committed
  end
  function port.previewVolume(_) end
  function port.commit(candidate)
    port.commits = port.commits + 1
    if port.failNextCommit ~= nil then
      local failure = port.failNextCommit
      port.failNextCommit = nil
      error(failure, 0)
    end
    local published = {}
    for key, value in pairs(candidate) do
      published[key] = value
    end
    committed = published
  end
  function port.restore() end
  local applied = 0
  local prepare = function(_)
    local transaction = {}
    function transaction.apply()
      applied = applied + 1
    end
    function transaction.rollback() end
    return transaction
  end
  local volumePort = {
    _committed = 80,
    _audible = 80,
  }
  function volumePort.read()
    return volumePort._committed
  end
  function volumePort.preview(percent)
    volumePort._audible = percent
  end
  function volumePort.commit(percent)
    volumePort._committed = percent
    volumePort._audible = percent
  end
  function volumePort.restore()
    volumePort._audible = volumePort._committed
  end
  local state = State.new({
    playerOptions = canonicalOptions(),
    volume = volumePort:read(),
    preparePlayerOptions = prepare,
    audioPreferences = volumePort,
    devicePreferences = port,
    applyChannelMode = function(_) end,
    effect = function(_) end,
    semantic = { labels = semanticLabels() },
  })
  return {
    state = state,
    port = port,
    applied = function()
      return applied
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

function T.tests.density_choice_opens_in_the_draft_and_confirms_as_one_record()
  stateModule()
  local opened = openDensityMenu({ device = { uiScaling = "integer" } })
  Assert.equal(
    rowById(opened.state:status(), "uiScaling").value,
    "integer",
    "the density row opens on its committed choice"
  )
  local Interface = require("game.hgss.src.options.OptionsInterface")
  Assert.isTrue(Interface.isRow("uiScaling"), "the menu owns the installation density row")
  opened.state:updateFixed({ { type = "direct-select", row = "uiScaling", index = 3 } })
  Assert.isTrue(opened.state:status().dirty, "the density edit dirties the draft")
  opened.state:updateFixed({ { type = "activate", id = "confirm" } })
  Assert.deepEqual(opened.state:takeResult(), { kind = "close" }, "the density confirm closes once")
  Assert.equal(opened.applied(), 1, "Confirm prepares and applies the player transaction first")
  Assert.equal(opened.port.commits, 1, "Confirm publishes exactly one whole device record")
  Assert.equal(opened.port.current().uiScaling, "fit", "the published record carries the edited density choice")
  Assert.equal(opened.port.current().touchMode, "tap", "the published record preserves the other device fields")
end

function T.tests.quit_and_failed_confirm_keep_the_committed_density_policy()
  stateModule()
  local quit = openDensityMenu({ device = { uiScaling = "integer" } })
  quit.state:updateFixed({ { type = "direct-select", row = "uiScaling", index = 3 } })
  quit.state:updateFixed({ { type = "activate", id = "quit" } })
  Assert.deepEqual(quit.state:takeResult(), { kind = "close" }, "quit closes without confirming")
  Assert.equal(quit.port.commits, 0, "quit publishes nothing")
  Assert.equal(quit.port.current().uiScaling, "integer", "quit leaves the committed density policy alone")
  local failing = openDensityMenu({ device = { uiScaling = "integer" }, failDeviceCommit = "injected failure" })
  failing.state:updateFixed({ { type = "direct-select", row = "uiScaling", index = 3 } })
  failing.state:updateFixed({ { type = "activate", id = "confirm" } })
  local status = failing.state:status()
  Assert.isTrue(
    type(status.error) == "string" and status.error ~= "",
    "a failed density publication keeps the screen open with its error"
  )
  Assert.equal(failing.port.current().uiScaling, "integer", "a failed publish keeps the committed density identity")
end

return T
