-- Release discovery and full-package update flow through the real launcher
-- composition. Only the network boundary is faked with an in-memory
-- transport; geometry, focus, staging and installer handoff use the
-- production launcher, layout and state owners. ROM-free and synthetic:
-- no production network, no real GitHub, no downloaded bytes.

local Assert = require("tests.support.Assert")
local DisplayContext = require("libs.ui.src.DisplayContext")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")

local T = {}

local function tryRequire(path)
  local ok, module = pcall(require, path)
  if ok then
    return module
  end
  return nil
end

local function editionGames(installed)
  installed = installed or {}
  return {
    { versionId = "heartgold", label = "HeartGold", installed = installed.heartgold == true },
    { versionId = "soulsilver", label = "SoulSilver", installed = installed.soulsilver == true },
  }
end

local function stubRenderer()
  local painter = { draws = 0, views = {} }
  function painter:draw(view)
    self.draws = self.draws + 1
    self.views[#self.views + 1] = view
  end
  function painter:drawDual() end
  function painter:drawButton() end
  function painter:dispose() end
  return painter
end

local function stubAudio()
  return { play = function() end, fadeBoot = function() end, update = function() end, dispose = function() end }
end

local function displayContext(width, height, ratio, safeRect)
  safeRect = safeRect or { x = 0, y = 0, width = width, height = height }
  return DisplayContext.new({
    graphics = {
      getDimensions = function()
        return width, height
      end,
      getDPIScale = function()
        return ratio or 1
      end,
    },
    topologyProvider = function()
      return {
        surfaces = {
          {
            id = "main",
            role = "world",
            rect = { x = 0, y = 0, width = width, height = height },
            safeRect = safeRect,
            touch = true,
          },
        },
      }
    end,
  })
end

local function selectionState(options)
  options = options or {}
  return require("app.src.launcher.GameSelectState").new({
    games = options.games or editionGames({ heartgold = true }),
    renderer = options.renderer or stubRenderer(),
    audio = options.audio or stubAudio(),
    onAction = options.onAction or function() end,
    getImportView = options.getImportView or function()
      return nil
    end,
    getUpdateView = options.getUpdateView or function()
      return options.updateView
    end,
    width = options.width or 320,
    height = options.height or 240,
    pixelRatio = options.pixelRatio or 1,
    safeRect = options.safeRect,
    displayContext = options.displayContext
      or displayContext(options.width or 320, options.height or 240, options.pixelRatio or 1, options.safeRect),
  })
end

local RELEASE_HOST = "https://github.com/portemon-nitro/portemon"

local function releaseRow(version, osKind, options)
  options = options or {}
  local names = {
    windows = "portemon-nitro-" .. version .. "-windows-x86_64.zip",
    linux = "portemon-nitro-" .. version .. "-linux-x86_64.AppImage",
    android = "portemon-nitro-" .. version .. "-android.apk",
    macos = "portemon-nitro-" .. version .. "-macos-universal.zip",
    ios = "portemon-nitro-" .. version .. "-ios-arm64.ipa",
  }
  local assets = {}
  for kind, name in pairs(names) do
    if options.assets == nil or options.assets[kind] ~= false then
      local digest = options.digest
      if digest == nil and kind ~= (options.digestless or "__none__") then
        digest = "sha256:" .. string.rep("a", 64)
      end
      assets[#assets + 1] = {
        name = (kind == osKind or options.crossName == true) and name or "portemon-nitro-" .. version .. "-plan9.bin",
        state = "uploaded",
        size = 1024,
        digest = digest,
        browser_download_url = RELEASE_HOST .. "/releases/download/v" .. version .. "/" .. name,
      }
    end
  end
  if options.duplicate == true then
    assets[#assets + 1] = {
      name = names[osKind],
      state = "uploaded",
      size = 2048,
      digest = "sha256:" .. string.rep("b", 64),
      browser_download_url = RELEASE_HOST .. "/releases/download/v" .. version .. "/" .. names[osKind],
    }
  end
  return {
    tag_name = (options.bareTag == true and "" or "v") .. version,
    draft = options.draft == true,
    prerelease = options.prerelease == true,
    html_url = RELEASE_HOST .. "/releases/tag/v" .. version,
    assets = assets,
  }
end

function T.newer_platform_releases_win_over_older_and_prerelease_ordering()
  local Release = tryRequire("app.src.launcher.update.Release")
  Assert.notNil(Release, "release candidate selection is missing: no selector/parser for platform releases yet")
  Assert.equal(type(Release.select), "function", "release selection exposes its candidate comparison")
  local rows = {
    releaseRow("0.1.0-alpha.2", "windows", { prerelease = true }),
    { tag_name = "not-a-version", draft = false, html_url = RELEASE_HOST .. "/releases/tag/nope", assets = {} },
    releaseRow("0.1.0-alpha.10", "windows", { prerelease = true }),
    releaseRow("0.1.0", "windows"),
    releaseRow("0.1.0-alpha.9", "windows", { prerelease = true, digestless = "windows" }),
    releaseRow("0.2.0", "windows", { draft = true }),
    releaseRow("9.9.9", "plan9"),
  }
  local candidate = Release.select("0.1.0-alpha.9", "windows", rows)
  Assert.notNil(candidate, "a newer stable platform release is a candidate")
  Assert.equal(candidate.version, "0.1.0", "the highest strictly newer platform release wins")
  Assert.equal(
    candidate.releaseUrl,
    RELEASE_HOST .. "/releases/tag/v0.1.0",
    "the release page is the exact selected tag"
  )
  Assert.equal(candidate.assetName, "portemon-nitro-0.1.0-windows-x86_64.zip", "the platform artifact is exact")
  Assert.equal(candidate.size, 1024)
  Assert.equal(candidate.sha256, string.rep("a", 64))

  local prereleaseOnly = {
    releaseRow("0.1.0-alpha.2", "windows", { prerelease = true }),
    releaseRow("0.1.0-alpha.10", "windows", { prerelease = true }),
  }
  local alpha = Release.select("0.1.0-alpha.9", "windows", prereleaseOnly)
  Assert.notNil(alpha, "prereleases participate")
  Assert.equal(alpha.version, "0.1.0-alpha.10", "numeric identifiers compare numerically, not lexically")

  Assert.isNil(Release.select("0.1.0", "windows", rows), "an installed release is never a downgrade-or-same candidate")
  local digestless = Release.select("0.1.0-alpha.9", "windows", {
    releaseRow("0.1.0-alpha.10", "windows", { prerelease = true, digestless = "windows" }),
  })
  Assert.notNil(digestless, "a platform asset without a digest stays visible")
  Assert.isNil(digestless.sha256, "a missing digest only ever permits the manual path")

  local ambiguous = Release.select("0.1.0-alpha.9", "windows", {
    releaseRow("0.1.0", "windows", { duplicate = true }),
  })
  Assert.isNil(ambiguous, "equal precedence with conflicting asset identities refuses an automatic candidate")

  local huge = Release.select("0.1.0", "windows", {
    releaseRow("0.1.0+" .. string.rep("9", 40), "windows"),
  })
  Assert.isNil(huge, "build metadata never makes a newer candidate and huge numerics never overflow")
end

local function fakeTransport(script)
  local transport = {
    starts = 0,
    cancels = 0,
    script = script or {},
    requests = {},
  }
  function transport:start(_, relativePath, _)
    self.starts = self.starts + 1
    local id = "request-" .. tostring(self.starts)
    self.requests[id] = { polls = 0, relativePath = relativePath }
    return id
  end
  function transport:poll(id)
    local request = assert(self.requests[id], "transport polls only its own request")
    request.polls = request.polls + 1
    local step = self.script[request.polls] or self.script[#self.script]
    if step == nil then
      return { state = "working", bytes = 0 }
    end
    -- Fakes stage the same real temporary bytes production would: the
    -- verified handoff requires an actual staged file, never a phantom path.
    if step.state == "done" and type(request.relativePath) == "string" and love ~= nil and love.filesystem ~= nil then
      local dir = request.relativePath:match("^(updates/[^/]+)/")
      if dir ~= nil and type(love.filesystem.createDirectory) == "function" then
        pcall(love.filesystem.createDirectory, dir)
      end
      if type(love.filesystem.write) == "function" and love.filesystem.getInfo(request.relativePath) == nil then
        pcall(love.filesystem.write, request.relativePath, "x")
      end
    end
    return step
  end
  function transport:cancel(id)
    self.cancels = self.cancels + 1
    self.requests[id] = nil
    return true
  end
  function transport:dispose() end
  return transport
end

local function fakeInstaller(mode)
  local installer = {
    modeName = mode or "manual",
    starts = {},
    openUrls = {},
    openResult = true,
  }
  function installer:mode(_)
    return self.modeName
  end
  function installer:installMode(_)
    return self:mode(_)
  end
  function installer:start(candidate, packagePath, attemptId)
    self.starts[#self.starts + 1] = { candidate = candidate, packagePath = packagePath, attemptId = attemptId }
    return { state = "working", cancellable = true }
  end
  function installer:poll(_)
    return { state = "working", progress = 0.5, cancellable = true }
  end
  function installer:cancel(_)
    return true
  end
  function installer:continue(_)
    return { state = "working" }
  end
  function installer:openRelease(candidate)
    self.openUrls[#self.openUrls + 1] = candidate.releaseUrl
    return self.openResult
  end
  function installer:dispose() end
  return installer
end

function T.release_check_runs_once_on_the_real_selector_and_never_for_source_builds()
  local Updater = tryRequire("app.src.launcher.update.Updater")
  Assert.notNil(Updater, "release check has no owner yet: no check/route integration on the real selector")
  local transport = fakeTransport({ { state = "working", bytes = 0 } })
  local disabled = Updater.new({
    installed = "dev",
    osName = "windows",
    http = transport,
    installer = fakeInstaller(),
    allowed = false,
  })
  disabled:check()
  for _ = 1, 5 do
    disabled:update(1 / 60)
  end
  Assert.equal(transport.starts, 0, "source and test contexts never touch the network")
  Assert.equal(disabled:snapshot().phase, "idle", "a disabled check stays quiet")

  local polling = fakeTransport({ { state = "working", bytes = 0 } })
  local updater = Updater.new({
    installed = "0.1.0-alpha.9",
    osName = "windows",
    http = polling,
    installer = fakeInstaller(),
    allowed = true,
  })
  updater:check()
  updater:check()
  for _ = 1, 5 do
    updater:update(1 / 60)
  end
  Assert.equal(polling.starts, 1, "one automatic check runs per process, not one per frame or reconstruction")
end

function T.selector_shows_a_regular_two_line_update_target_with_exact_geometry()
  local candidate = { version = "0.1.0-alpha.10" }
  local selection = selectionState({ updateView = { candidate = candidate } })
  local view = selection:view()
  Assert.notNil(view.update, "the selector borrows the release snapshot when a newer platform release exists")
  Assert.equal(view.update.candidate.version, "0.1.0-alpha.10")
  local layout = view.layout
  Assert.notNil(layout.updateRect, "a newer release adds a painted update target")
  Assert.notNil(layout.graph.targets.update, "the update target joins hit testing and rendering together")
  local heartgold = assert(layout.slots.heartgold, "game slots still anchor the stack")
  local soulsilver = assert(layout.slots.soulsilver, "both editions keep their slots")
  Assert.equal(layout.updateRect.height, heartgold.height, "the update row matches the game row height")
  Assert.equal(
    layout.updateRect.width,
    math.floor(heartgold.width / 2),
    "the update row is exactly half the game row width"
  )
  Assert.equal(
    layout.updateRect.x,
    math.floor((layout.viewport.width - layout.updateRect.width) / 2),
    "the update row centers above the game stack"
  )
  Assert.isTrue(
    layout.updateRect.y + layout.updateRect.height <= soulsilver.y + soulsilver.height,
    "the third row never overflows the stack"
  )
  Assert.equal(view.focusedId, "heartgold", "borrowing the snapshot never steals the remembered edition")
  selection:dispose()

  local importSelection = selectionState({
    getImportView = function()
      return {
        attemptId = "back-face-probe",
        mode = "choose",
        expectedVersionId = "soulsilver",
        pickerAvailable = true,
      }
    end,
  })
  local importView = importSelection:view()
  local renderer = require("app.src.launcher.LauncherRenderer").new()
  local graphics = love.graphics
  local originalSetFont, originalPrint = graphics.setFont, graphics.print
  local prints = {}
  local currentFont = nil
  graphics.setFont = function(font)
    currentFont = font
  end
  graphics.print = function(text, _, _)
    prints[#prints + 1] = { text = tostring(text), font = currentFont }
  end
  local ok, failure = pcall(function()
    renderer:draw(importView, {
      panes = importView.presentation.panes,
      content = { layout = importView.layout },
    })
  end)
  graphics.setFont, graphics.print = originalSetFont, originalPrint
  Assert.isTrue(ok, "the chooser paints through the public draw path")
  local backFont = nil
  for _, print in ipairs(prints) do
    if print.text == "Back" then
      backFont = print.font
    end
  end
  Assert.notNil(backFont, "the chooser paints its Back affordance")
  Assert.isTrue(backFont == renderer.fonts.body, "Back chrome uses the regular face, never bold")
  renderer:dispose()
  importSelection:dispose()
end

local function targetCenter(selection, targetId)
  local view = selection:view()
  local target = assert(view.layout.graph.targets[targetId], "the graph exposes " .. targetId)
  local placement = assert(view.presentation.panes[1].placement)
  return LayoutGeometry.logicalToHost(
    placement,
    target.rect.x + target.rect.width / 2,
    target.rect.y + target.rect.height / 2
  ),
    view
end

function T.late_availability_never_steals_edition_focus_or_a_stale_press()
  local updateView = nil
  local actions = {}
  local selection = selectionState({
    onAction = function(targetId)
      actions[#actions + 1] = targetId
    end,
    getUpdateView = function()
      return updateView
    end,
  })
  Assert.equal(selection:view().focusedId, "heartgold")
  local x, y = targetCenter(selection, "heartgold")
  selection:touchpressed("held", x, y)
  updateView = { candidate = { version = "0.1.0-alpha.10" } }
  selection:resize(320, 240)
  local _, after = targetCenter(selection, "heartgold")
  Assert.notNil(after.layout.graph.targets.update, "late availability joins the graph")
  selection:touchreleased("held", x, y)
  Assert.deepEqual(actions, {}, "a press held across the reflow cannot activate a different button")
  Assert.equal(selection:view().focusedId, "heartgold", "the remembered edition survives the arrival")
  selection:keypressed("up")
  Assert.equal(selection:view().focusId, "update", "keyboard navigation reaches the update target")
  selection:keypressed("down")
  Assert.equal(selection:view().focusId, "heartgold", "navigation returns to the edition")
  selection:dispose()
end

function T.explicit_activation_verifies_the_package_before_exactly_one_handoff()
  local Updater = tryRequire("app.src.launcher.update.Updater")
  Assert.notNil(Updater, "the update controller is missing: no verified handoff from the explicit action")
  local digest = string.rep("c", 64)
  local transport = fakeTransport({
    { state = "working", bytes = 512 },
    { state = "done", bytes = 1024, sha256 = digest },
  })
  local installer = fakeInstaller("automatic")
  local updater = Updater.new({
    installed = "0.1.0-alpha.9",
    osName = "windows",
    http = transport,
    installer = installer,
    allowed = true,
  })
  updater:saveCandidate({
    version = "0.1.0-alpha.10",
    releaseUrl = RELEASE_HOST .. "/releases/tag/v0.1.0-alpha.10",
    assetName = "portemon-nitro-0.1.0-alpha.10-windows-x86_64.zip",
    assetUrl = RELEASE_HOST .. "/releases/download/v0.1.0-alpha.10/portemon-nitro-0.1.0-alpha.10-windows-x86_64.zip",
    size = 1024,
    sha256 = digest,
  })
  Assert.equal(transport.starts, 0, "nothing downloads before the player activates the update")
  updater:activate()
  local snapshot = updater:snapshot()
  Assert.equal(snapshot.phase, "downloading", "activation starts the transfer")
  Assert.isTrue(snapshot.progress ~= nil and snapshot.progress >= 0, "download progress is observable")
  updater:update(1 / 60)
  updater:update(1 / 60)
  snapshot = updater:snapshot()
  Assert.isTrue(
    snapshot.phase == "quiescing" or snapshot.phase == "installing",
    "a verified package waits for app readiness, never for an unverified handoff"
  )
  Assert.equal(#installer.starts, 0, "no install commits before the readiness gate")
  updater:authorize(snapshot.attemptId)
  Assert.equal(#installer.starts, 1, "readiness hands the verified package off exactly once")
  local handoff = installer.starts[1]
  Assert.equal(
    handoff.packagePath.relative,
    "updates/" .. snapshot.attemptId .. "/portemon-nitro-0.1.0-alpha.10-windows-x86_64.zip",
    "the handoff path is the staged canonical asset, never a partial"
  )
  Assert.isTrue(handoff.candidate.version == "0.1.0-alpha.10", "the frozen candidate travels with the package")
  Assert.isTrue(updater:snapshot().blocksSelection ~= false, "the operation stays modal until it resolves")
  updater:update(1 / 60)
  updater:update(1 / 60)
  Assert.equal(#installer.starts, 1, "late completions never mint a second handoff")
  updater:dispose()
end

function T.bad_bytes_cancellation_and_offline_never_publish_or_mutate_user_data()
  local Updater = tryRequire("app.src.launcher.update.Updater")
  Assert.notNil(Updater, "the transfer owner is missing: no transport or cancel guards")
  local digest = string.rep("d", 64)
  local transport = fakeTransport({
    { state = "working", bytes = 100 },
    { state = "done", bytes = 101, sha256 = digest },
  })
  local installer = fakeInstaller("automatic")
  local updater = Updater.new({
    installed = "0.1.0-alpha.9",
    osName = "windows",
    http = transport,
    installer = installer,
    allowed = true,
  })
  updater:saveCandidate({
    version = "0.1.0-alpha.10",
    releaseUrl = RELEASE_HOST .. "/releases/tag/v0.1.0-alpha.10",
    assetName = "portemon-nitro-0.1.0-alpha.10-windows-x86_64.zip",
    assetUrl = RELEASE_HOST .. "/releases/download/v0.1.0-alpha.10/portemon-nitro-0.1.0-alpha.10-windows-x86_64.zip",
    size = 1024,
    sha256 = string.rep("e", 64),
  })
  updater:activate()
  updater:update(1 / 60)
  updater:update(1 / 60)
  local failed = updater:snapshot()
  Assert.equal(failed.phase, "error", "a hash mismatch surfaces instead of installing")
  Assert.equal(#installer.starts, 0, "unverified bytes never reach the installer")
  Assert.isTrue(failed.cancellable ~= false, "the failure offers a way back")
  local firstAttempt = failed.attemptId
  updater:retry()
  local retried = updater:snapshot()
  Assert.isTrue(retried.attemptId ~= firstAttempt, "retry starts a fresh attempt with a fresh download")
  updater:cancel()
  transport.script = { { state = "done", bytes = 1024, sha256 = string.rep("e", 64) } }
  updater:update(1 / 60)
  Assert.equal(#installer.starts, 0, "a stale completion after cancel never publishes")
  Assert.isTrue(
    updater:snapshot().phase == "idle" or updater:snapshot().phase == "available",
    "cancel returns to the selector without residue"
  )
  updater:dispose()
end

function T.unsupported_hosts_fall_back_to_the_exact_release_page()
  local Install = tryRequire("app.src.launcher.update.Install")
  local Updater = tryRequire("app.src.launcher.update.Updater")
  Assert.notNil(Install, "the platform dispatch is missing: no update link fallback")
  Assert.notNil(Updater, "the update controller is missing: no manual update view")
  Assert.equal(Install.mode("macos"), "manual", "the desktop fallback host stays manual")
  Assert.equal(Install.mode("ios"), "manual", "the phone fallback host stays manual")
  local transport = fakeTransport({})
  local installer = fakeInstaller("manual")
  local updater = Updater.new({
    installed = "0.1.0-alpha.9",
    osName = "macos",
    http = transport,
    installer = installer,
    allowed = true,
  })
  updater:saveCandidate({
    version = "0.1.0-alpha.10",
    releaseUrl = RELEASE_HOST .. "/releases/tag/v0.1.0-alpha.10",
    assetName = "portemon-nitro-0.1.0-alpha.10-macos-universal.zip",
    assetUrl = RELEASE_HOST .. "/releases/download/v0.1.0-alpha.10/portemon-nitro-0.1.0-alpha.10-macos-universal.zip",
    size = 2048,
    sha256 = nil,
  })
  updater:activate()
  local snapshot = updater:snapshot()
  Assert.equal(snapshot.phase, "manual", "a digest-less candidate only ever offers the manual path")
  Assert.equal(transport.starts, 0, "the manual path never downloads")
  Assert.equal(#installer.starts, 0, "the manual path never installs")
  Assert.isTrue(
    (snapshot.message or ""):find("0.1.0-alpha.10", 1, true) ~= nil,
    "the manual view names the full version for reinstall"
  )
  updater:openRelease()
  Assert.deepEqual(
    installer.openUrls,
    { RELEASE_HOST .. "/releases/tag/v0.1.0-alpha.10" },
    "activation opens the exact selected release page"
  )
  installer.openResult = false
  updater:openRelease()
  local blocked = updater:snapshot()
  Assert.isTrue(blocked.cancellable ~= false, "a refused browser still offers a way back")
  Assert.isTrue(
    (blocked.message or ""):find(RELEASE_HOST .. "/releases/tag/v0.1.0-alpha.10", 1, true) ~= nil,
    "a refused browser shows the copyable exact URL"
  )
  updater:dispose()
end

return { tests = T }
