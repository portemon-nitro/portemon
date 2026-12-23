-- Build-only archive probe. This wrapper is copied beside a payload and is never
-- included in the product archive.

local App
local frames = 0
local complete = false

local function fail(message)
  io.stderr:write("archive smoke: " .. tostring(message) .. "\n")
  love.event.quit(1)
end

local function readMember(path)
  local bytes = love.filesystem.read(path)
  if bytes == nil then
    fail("missing packaged member " .. path)
  end
  return bytes
end

local function shutdown()
  if App then
    App.quit()
    App = nil
  end
end

local function verifySelection()
  local GameSelectState = require("app.src.launcher.GameSelectState")
  assert(App.state and getmetatable(App.state) == GameSelectState, "ROM-free boot did not reach game selection")
  local view = App.state:view()
  local BuildInfo = require("app.src.BuildInfo")
  local GameVersion = require("romdump.src.source.GameVersion")
  assert(#GameVersion.ORDER == 2, "the packaged edition catalog must contain two slots")
  assert(#view.games == #GameVersion.ORDER, "selection did not expose both edition slots")
  for index, versionId in ipairs(GameVersion.ORDER) do
    local game = view.games[index]
    assert(game.versionId == versionId, "selection changed the edition order")
    assert(game.installed == false, "ROM-free smoke found an unexpected managed source")
  end
  local validFocus = view.focusedId == view.games[1].versionId or view.focusedId == view.games[2].versionId
  assert(validFocus, "selection did not focus an edition slot")
  assert(view.version == BuildInfo.version, "selection did not expose packaged identity")
  assert(view.mode == "selection" and view.import == nil, "selection has an unexpected import operation")
  assert(App.importer == nil, "selection retained a busy ROM importer")
end

local function verifyWorkers()
  -- The packaged build exercises the one invocation producer through
  -- the App ownership seam: App creates it lazily and owns its single
  -- shutdown at quit. No second producer is created here.
  App._ensureService()
  assert(App._producer ~= nil, "the App seam did not create the invocation producer")
  local service = assert(App.service, "the App seam did not create the cache service")
  local epoch = assert(service:select({ versionId = "heartgold" }), "native selection did not start")
  local deadline = love.timer.getTime() + 30
  while service:generationId(epoch) == nil do
    service:update()
    assert(love.timer.getTime() < deadline, "native selection did not publish its generation")
    love.timer.sleep(0.001)
  end
  assert(
    tostring(service:generationId(epoch)):match("^g:[0-9a-f]+$") ~= nil,
    "selection did not publish the native generation identity"
  )
  local statistics = assert(service:statistics(epoch), "native statistics are unavailable")
  assert(type(statistics.committedJobs) == "number", "native statistics carry no job counters")

  local ProductionSession = require("romdump.src.build.ProductionSession")
  local coordinator = assert(ProductionSession.new({
    producer = App._producer,
    receipt = App._producerReceipt,
    versionId = "heartgold",
    mode = "batch",
    binding = nil,
  }))
  local flushDeadline = love.timer.getTime() + 30
  while coordinator:identity() == nil do
    coordinator:update(love.timer.getTime(), false)
    assert(love.timer.getTime() < flushDeadline, "disposable session did not activate")
    love.timer.sleep(0.001)
  end
  local identity = assert(coordinator:identity(), "disposable session exposed no identity")
  assert(
    tostring(identity.generationId):match("^g:[0-9a-f]+$") ~= nil,
    "disposable session identity carries no native generation"
  )
  assert(
    tostring(identity.producerId):match("^p:[0-9a-f]+$") ~= nil,
    "disposable session identity carries no native producer id"
  )
  -- Emit through the disposable session: flush publishes the session's
  -- snapshot into the native store and durability is part of success.
  local revision = coordinator.session:flush()
  while true do
    local status = coordinator.session:snapshotStatus()
    if status.durableRevision ~= nil and status.durableRevision >= revision then
      break
    end
    assert(status.state ~= "failed", "disposable session flush did not persist")
    assert(love.timer.getTime() < flushDeadline, "disposable session flush did not settle")
    love.timer.sleep(0.001)
  end
  local reader = assert(coordinator:reader(), "disposable session exposed no native store")
  assert(reader:exists("missing/generated.bin") == false, "the empty native store must answer honestly")
  -- Release the disposable session before App's producer shutdown (the
  -- quit path below): a warm reopen must read the flushed snapshot back
  -- through the native store under the identical recorded identity.
  coordinator:close()
  local warm = assert(ProductionSession.new({
    producer = App._producer,
    receipt = App._producerReceipt,
    versionId = "heartgold",
    mode = "batch",
    binding = nil,
  }))
  local warmDeadline = love.timer.getTime() + 30
  while warm:identity() == nil do
    warm:update(love.timer.getTime(), false)
    assert(love.timer.getTime() < warmDeadline, "warm reopen did not activate")
    love.timer.sleep(0.001)
  end
  assert(
    warm:identity().generationId == identity.generationId,
    "warm reopen did not preserve the flushed generation identity"
  )
  assert(warm:reader() ~= nil, "warm reopen exposed no native store")
  assert(
    warm:reader():exists("missing/generated.bin") == false,
    "warm native store must answer honestly after reopen"
  )
  warm:close()
end

local function verifyIosBuildOnly()
  assert(love.system.getOS() == "iOS", "iOS probe ran on the wrong platform")
  assert(jit ~= nil and jit.status() == false, "iOS shell must run without JIT")
  local ffi = require("ffi")
  local cell = ffi.new("uint8_t[4]")
  cell[0], cell[1] = 7, 3
  assert(cell[0] + cell[1] == 10, "iOS FFI roundtrip failed in main")
  local channelName = "portemon-ios-smoke"
  local channel = love.thread.getChannel(channelName)
  channel:clear()
  local workerSource = string.format(
    "local channel = love.thread.getChannel(%q)\n" ..
      "local jitOk = (jit == nil or jit.status() == false)\n" ..
      "local ffiOk = false\n" ..
      "local ok, ffi = pcall(require, %q)\n" ..
      "if ok then\n" ..
      "  local cell = ffi.new(%q)\n" ..
      "  cell[0], cell[1] = 7, 3\n" ..
      "  ffiOk = (cell[0] + cell[1] == 10)\n" ..
      "end\n" ..
      "channel:supply({ jit = jitOk, ffi = ffiOk })\n",
    channelName,
    "ffi",
    "uint8_t[4]"
  )
  local worker = love.thread.newThread(workerSource)
  worker:start()
  local report = channel:demand(20)
  assert(type(report) == "table", "iOS worker produced no JIT/FFI report")
  assert(report.jit == true, "iOS worker must run without JIT")
  assert(report.ffi == true, "iOS FFI roundtrip failed in a worker")
  local NativeRomPicker = require("app.src.launcher.NativeRomPicker")
  assert(NativeRomPicker.available() == true, "iOS native picker bridge is unavailable")
  assert(App ~= nil and App._touchGamepad ~= nil, "iOS launcher has no virtual controller")
  local opened = NativeRomPicker.openSingle()
  assert(type(opened) == "table" and opened.kind == "pending", "iOS picker open must return one pending request")
  assert(
    type(opened.requestId) == "string"
      and opened.requestId:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$"),
    "iOS picker token must be a UUID"
  )
  local settled = NativeRomPicker.poll(opened.requestId)
  local pickerNote = "pending"
  if settled ~= nil then
    assert(settled.requestId == opened.requestId, "iOS picker settled the wrong request")
    assert(settled.kind == "cancel" or settled.kind == "error", "unexpected iOS picker settlement")
    pickerNote = settled.kind
  end
  local BuildInfo = require("app.src.BuildInfo")
  print(string.format(
    "IOS_SMOKE_OK version=%s jit=off ffi=ok worker_jit=off worker_ffi=ok picker=%s controller=present frames=%d",
    BuildInfo.version,
    pickerNote,
    frames
  ))
  io.flush()
end

-- The packaged walker bridge must answer safely on every host: an absent
-- bridge reports unavailable without a prompt, and no smoke path ever
-- asks for step permission or a shortcut pin.
local function verifyWalkerBridge()
  local NativeWalker = require("app.src.pokewalker.NativeWalker")
  local walker = NativeWalker.new()
  local bridgePresent = type(love.system.walkerStepStatus) == "function"
    and type(love.system.requestWalkerStepPermission) == "function"
    and type(love.system.beginWalkerStepQuery) == "function"
    and type(love.system.pollWalkerStepQuery) == "function"
    and type(love.system.takeWalkerLaunch) == "function"
  local osName = love.system.getOS()
  if osName == "Android" or osName == "iOS" then
    -- A packaged mobile build must ship the bridge: absence here is a
    -- packaging failure, not an unsupported device (that answers
    -- unavailable through a present bridge).
    assert(bridgePresent, "packaged mobile build is missing the walker bridge")
  end
  local status = walker:status()
  assert(
    status == "ready"
      or status == "pending"
      or status == "permission_required"
      or status == "denied"
      or status == "unavailable"
      or status == "error",
    "walker bridge status is outside the snapshot vocabulary"
  )
  if not bridgePresent then
    assert(status == "unavailable", "an absent walker bridge must report unavailable")
  end
  assert(walker:pollQuery() == nil, "no step query may be outstanding at smoke boot")
  local launch = walker:takeWalkerLaunch()
  if launch ~= nil then
    assert(launch.kind == "pokewalker", "a delivered launch intent carries only the walker route")
  end
  assert(type(walker:canPinWalkerShortcut()) == "boolean", "shortcut pin capability must answer as a boolean")
  assert(App ~= nil and App.stepSource ~= nil, "the packaged app must own its step source")
  local snapshot = App.stepSource:snapshot()
  assert(type(snapshot.status) == "string", "the packaged step source must publish a snapshot status")
  assert(snapshot.simulated == false, "the non-dev packaged source must never be simulated")
end

local function finish()
  verifySelection()
  verifyWorkers()
  verifyWalkerBridge()
  local BuildInfo = require("app.src.BuildInfo")
  local mobileIos = love.system.getOS() == "iOS"
  if mobileIos then
    verifyIosBuildOnly()
  end
  shutdown()
  print(string.format("ARCHIVE_SMOKE_OK version=%s frames=%d", BuildInfo.version, frames))
  io.flush()
  complete = true
  if not mobileIos then
    love.event.quit(0)
  end
end

local function runProbe()
  package.path = "./?.lua;./?/init.lua"
  local BuildInfo = require("app.src.BuildInfo")
  assert(BuildInfo.version == os.getenv("PORTEMON_SMOKE_VERSION"), "wrong packaged version")

  for _, path in ipairs({
    "assets/fonts/galmuri/Galmuri9.ttf",
    "assets/fonts/galmuri/Galmuri11.ttf",
    "assets/fonts/galmuri/Galmuri11-Bold.ttf",
    "assets/fonts/galmuri/LICENSE.txt",
    "assets/audio/launcher/boot.ogg",
    "assets/audio/launcher/focus.ogg",
    "assets/audio/launcher/confirm.ogg",
    "assets/audio/launcher/back.ogg",
    "assets/audio/launcher/error.ogg",
    "assets/logo.png",
    "assets/ui/mainmenu/sign-out-left.png",
    "assets/ui/mainmenu/LICENSE.phosphor.txt",
    "libs/nds/src/love/shaders/map.glsl",
    "gen4/battle.lua",
    "data/scripts/overrides/common.pokecenter_pc.lua",
  }) do
    assert(#readMember(path) > 0, "empty packaged member " .. path)
  end

  for path, name in pairs({
    ["assets/fonts/galmuri/Galmuri9.ttf"] = "Galmuri9.ttf",
    ["assets/fonts/galmuri/Galmuri11.ttf"] = "Galmuri11.ttf",
  }) do
    local font = assert(love.filesystem.newFileData(readMember(path), name))
    local loadedFont = assert(love.graphics.newFont(font))
    font:release()
    loadedFont:release()
  end
  if type(love.sound) == "table" and type(love.sound.newSoundData) == "function" then
    local cue = assert(love.filesystem.newFileData(readMember("assets/audio/launcher/boot.ogg"), "boot.ogg"))
    local decoded = assert(love.sound.newSoundData(cue))
    cue:release()
    decoded:release()
  end

  local logoPath = "assets/logo.png"
  local logoData = assert(love.filesystem.newFileData(readMember(logoPath), "logo.png"))
  local logo = assert(love.graphics.newImage(logoData), "packaged boot logo must decode")
  logoData:release()
  local logoWidth, logoHeight = logo:getDimensions()
  -- Flexible artwork: prove the logo decodes to a non-degenerate image with
  -- a sane landscape aspect instead of freezing an incidental 451x115
  -- literal. Placement and centering are covered by the renderer suite.
  assert(logoWidth > 0 and logoHeight > 0, "packaged boot logo must decode to a non-empty image")
  local aspect = logoWidth / logoHeight
  assert(aspect > 1.5 and aspect < 8, "packaged boot logo must keep a landscape wordmark aspect")
  logo:release()

  local iconPath = "assets/ui/mainmenu/sign-out-left.png"
  local iconData = assert(love.filesystem.newFileData(readMember(iconPath), "sign-out-left.png"))
  local icon = assert(love.graphics.newImage(iconData), "packaged Return icon must decode")
  iconData:release()
  local iconWidth, iconHeight = icon:getDimensions()
  assert(iconWidth == 20 and iconHeight == 20, "packaged Return icon must be 20x20")
  icon:release()

  local RepoFs = require("libs.storage.src.RepoFs")
  local source = RepoFs.new("outside-checkout", love.filesystem)
  local override = "data/scripts/overrides/common.pokecenter_pc.lua"
  assert(source:read(override) == readMember(override), "archived override did not use source-first reads")
  assert(type(require("gen4.battle")) == "table", "packaged battle facade did not load")

  App = require("app.src.App")
  App.load({ dev = false })
end

function love.load()
  local ok, failure = xpcall(runProbe, debug.traceback)
  if not ok then
    fail(failure)
  end
end

function love.update()
  if App and not complete then
    App.update(1 / 60)
  end
end

function love.draw()
  if not App or complete then
    return
  end
  local ok, failure = xpcall(function()
    App.draw()
    frames = frames + 1
    local GameSelectState = require("app.src.launcher.GameSelectState")
    if App.state and getmetatable(App.state) == GameSelectState then
      finish()
    elseif frames >= 360 then
      error("ROM-free boot did not reach two-slot selection within 360 frames", 0)
    end
  end, debug.traceback)
  if not ok then
    fail(failure)
  end
end

function love.quit()
  shutdown()
end
