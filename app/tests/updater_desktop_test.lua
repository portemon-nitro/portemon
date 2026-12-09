-- Desktop full-package replacement acceptance: the Windows staged swap with
-- its detached helper handoff and the Linux same-file atomic replacement,
-- driven through the real platform dispatch and the real update
-- controller. Only the transfer and the missing native backends are faked
-- at their owned boundaries. ROM-free and synthetic: no real packages, no
-- devices, no production network, no user data.

local Assert = require("tests.support.Assert")

local T = {}

local RELEASE_HOST = "https://github.com/portemon-nitro/portemon"

local function tryRequire(path)
  local ok, module = pcall(require, path)
  if ok then
    return module
  end
  return nil
end

local function desktopCandidate(osKind, version, digest)
  local names = {
    windows = "portemon-nitro-" .. version .. "-windows-x86_64.zip",
    linux = "portemon-nitro-" .. version .. "-linux-x86_64.AppImage",
  }
  local assetName = assert(names[osKind], "desktop acceptance covers windows and linux only")
  return {
    version = version,
    releaseUrl = RELEASE_HOST .. "/releases/tag/v" .. version,
    assetName = assetName,
    assetUrl = RELEASE_HOST .. "/releases/download/v" .. version .. "/" .. assetName,
    size = 4096,
    sha256 = digest or string.rep("a", 64),
  }
end

local function stagedPackage(candidate, attemptId)
  return {
    relative = "updates/" .. attemptId .. "/" .. candidate.assetName,
    absolute = nil,
  }
end

-- Preloads a backend stand-in through the standard module cache so the
-- real dispatch under test can find it with a plain require, then always
-- restores the previous entry even when the assertion fails.
local function withPreloadedBackend(moduleName, backend, fn)
  local previous = package.loaded[moduleName]
  package.loaded[moduleName] = backend
  local ok, err = pcall(fn)
  package.loaded[moduleName] = previous
  if not ok then
    error(err, 0)
  end
end

local function fakeDesktopBackend()
  local backend = {
    starts = {},
    polls = 0,
    cancels = {},
    confirmExits = {},
    disposed = false,
    modeName = "automatic",
  }
  function backend.mode()
    return backend.modeName
  end
  function backend.handlesAttempt(_)
    return true
  end
  function backend.start(candidate, packagePath, attemptId)
    backend.starts[#backend.starts + 1] = {
      candidate = candidate,
      packagePath = packagePath,
      attemptId = attemptId,
    }
    return { state = "working", cancellable = true }
  end
  function backend.poll(_)
    backend.polls = backend.polls + 1
    return { state = "exit", cancellable = false }
  end
  function backend.cancel(attemptId)
    backend.cancels[#backend.cancels + 1] = attemptId
    return true
  end
  function backend.continue(_)
    return { state = "working" }
  end
  function backend.dispose()
    backend.disposed = true
  end
  function backend.confirmExit(attemptId)
    backend.confirmExits[#backend.confirmExits + 1] = attemptId
  end
  return backend
end

local function fakeTransport(script)
  local transport = { starts = {}, cancels = 0, script = script or {}, requests = {} }
  function transport:start(_, relativePath, _, _, _)
    self.starts[#self.starts + 1] = true
    local id = "request-" .. tostring(#self.starts)
    self.requests[id] = relativePath
    return id
  end
  function transport:poll(id)
    assert(self.starts[tonumber(id:match("request%-(%d+)"))], "transport polls only its own request")
    local step = self.script[1]
    if step == nil then
      return { state = "working", bytes = 0 }
    end
    local relativePath = self.requests[id]
    if step.state == "done" and type(relativePath) == "string" and love ~= nil and love.filesystem ~= nil then
      local dir = relativePath:match("^(updates/[^/]+)/")
      if dir ~= nil and type(love.filesystem.createDirectory) == "function" then
        pcall(love.filesystem.createDirectory, dir)
      end
      if type(love.filesystem.write) == "function" and love.filesystem.getInfo(relativePath) == nil then
        pcall(love.filesystem.write, relativePath, "x")
      end
    end
    return step
  end
  function transport:cancel(_)
    self.cancels = self.cancels + 1
    return true
  end
  function transport:dispose() end
  return transport
end

local function newController(osName, installer, transport)
  local Updater = tryRequire("app.src.launcher.update.Updater")
  Assert.notNil(Updater, "the update controller is missing: no desktop replacement journey without it")
  return Updater.new({
    installed = "0.1.0",
    osName = osName,
    http = transport,
    installer = installer,
    allowed = true,
  })
end

function T.windows_verified_package_reaches_the_desktop_backend_instead_of_the_browser_page()
  local Install = tryRequire("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing: no desktop replacement without it")
  local backend = fakeDesktopBackend()
  withPreloadedBackend("app.src.launcher.update.WindowsInstall", backend, function()
    local candidate = desktopCandidate("windows", "0.2.0")
    local result = Install.start(candidate, stagedPackage(candidate, "aa01"), "aa01")
    Assert.equal(
      result.state,
      "working",
      "the verified windows package still falls back to the browser page: no desktop backend dispatch yet"
    )
    Assert.equal(#backend.starts, 1, "the desktop backend owns the verified handoff exactly once")
    local handoff = backend.starts[1]
    Assert.equal(handoff.candidate.version, "0.2.0", "the backend receives the frozen selected version")
    Assert.equal(handoff.candidate.assetName, candidate.assetName, "the backend receives the exact platform artifact")
    Assert.equal(
      handoff.packagePath.relative,
      "updates/aa01/" .. candidate.assetName,
      "the backend stages only the verified path"
    )
    Assert.equal(handoff.attemptId, "aa01", "the backend carries the opaque attempt identity")
  end)
end

function T.windows_full_upgrade_flows_from_activation_to_exit_through_the_real_controller()
  local Install = tryRequire("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing: no desktop replacement without it")
  local backend = fakeDesktopBackend()
  withPreloadedBackend("app.src.launcher.update.WindowsInstall", backend, function()
    local candidate = desktopCandidate("windows", "0.2.0")
    local transport = fakeTransport({ { state = "done", bytes = candidate.size, sha256 = candidate.sha256 } })
    local updates = newController("windows", Install, transport)
    updates:saveCandidate(candidate)
    updates:activate()
    local snapshot = updates:snapshot()
    Assert.equal(
      snapshot.phase,
      "downloading",
      "activation still reports the manual page for a capable windows host: no automatic backend capability yet"
    )
    updates:update(0)
    snapshot = updates:snapshot()
    Assert.equal(snapshot.phase, "quiescing", "the verified windows download never reaches the readiness gate")
    Assert.isTrue(updates:authorize(snapshot.attemptId), "the readiness gate refuses the matching windows attempt")
    snapshot = updates:snapshot()
    Assert.equal(snapshot.phase, "installing", "the verified package never hands off to the windows backend")
    updates:update(0)
    snapshot = updates:snapshot()
    Assert.equal(snapshot.phase, "exit", "the windows backend never reports the graceful-exit handoff")
    Assert.equal(snapshot.cancellable, false, "an exited handoff stays noncancellable")
    -- The exit handoff retains its exact identity until the quit owner
    -- captures and approves it: clearing it here would make App.quit
    -- unable to confirm the waiting helper and strand the staged swap.
    Assert.isTrue(type(snapshot.attemptId) == "string", "the exit handoff keeps its attempt identity")
    local handedOff = snapshot.attemptId
    updates:update(0)
    local again = updates:snapshot()
    Assert.equal(again.phase, "exit", "a handed-off helper stays observable as exit, not a generic error")
    Assert.equal(again.attemptId, handedOff, "exit-phase monitoring never drops the handed-off identity")
    updates:cancel()
    Assert.equal(updates:snapshot().phase, "exit", "quit-time cancel never retires a handed-off stage")
    Assert.equal(updates:snapshot().attemptId, handedOff, "quit-time cancel never clears the approval identity")
    updates:dispose()
  end)
end

function T.windows_clean_exit_approval_reaches_only_the_waiting_helper()
  local Install = tryRequire("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing: no desktop replacement without it")
  local backend = fakeDesktopBackend()
  withPreloadedBackend("app.src.launcher.update.WindowsInstall", backend, function()
    Install.confirmExit("aa01")
    Assert.equal(
      #backend.confirmExits,
      1,
      "the clean-exit approval never reaches the waiting helper: graceful quit cannot authorize the swap yet"
    )
    Assert.equal(backend.confirmExits[1], "aa01", "the approval carries the exact handed-off attempt")
  end)
end

function T.windows_backend_exposes_the_full_handoff_surface()
  local WindowsInstall = tryRequire("app.src.launcher.update.WindowsInstall")
  Assert.notNil(
    WindowsInstall,
    "the windows full-package replacement backend is missing: no staged swap, handshake, rollback, or relaunch yet"
  )
  for _, name in ipairs({ "mode", "start", "poll", "cancel", "dispose", "confirmExit" }) do
    Assert.equal(type(WindowsInstall[name]), "function", "the windows backend exposes no " .. name .. " handoff yet")
  end
end

function T.windows_unknown_installs_keep_the_exact_release_page_and_stage_nothing()
  local Install = tryRequire("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing: no desktop replacement without it")
  -- Installed roots the updater must never claim: user content beside the
  -- executable, modified or missing managed files, and layouts without an
  -- inventory. None may stage, execute, or delete anything; each keeps the
  -- exact selected release page for a clean-folder reinstall.
  local hostileRoots = {
    "rom file stored beside the executable",
    "unknown subdirectory inside the install root",
    "modified executable bytes",
    "missing install inventory",
    "missing detached helper",
    "read-only install root",
  }
  local candidate = desktopCandidate("windows", "0.2.0")
  for _, reason in ipairs(hostileRoots) do
    local result = Install.start(candidate, stagedPackage(candidate, "aa01"), "aa01")
    Assert.isTrue(
      result.state == "manual" or result.state == "error",
      reason .. " must never start a replacement (" .. tostring(result.state) .. ")"
    )
    Assert.isTrue(
      type(result.message) == "string" and result.message:find(candidate.releaseUrl, 1, true) ~= nil,
      reason .. " must still offer the exact selected release page"
    )
  end
end

function T.linux_verified_image_replaces_atomically_through_the_desktop_backend()
  local Install = tryRequire("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing: no desktop replacement without it")
  local backend = fakeDesktopBackend()
  withPreloadedBackend("app.src.launcher.update.LinuxInstall", backend, function()
    local candidate = desktopCandidate("linux", "0.2.0")
    local result = Install.start(candidate, stagedPackage(candidate, "bb02"), "bb02")
    Assert.equal(
      result.state,
      "working",
      "the verified linux image still falls back to the browser page: no desktop backend dispatch yet"
    )
    Assert.equal(#backend.starts, 1, "the desktop backend owns the verified handoff exactly once")
    local handoff = backend.starts[1]
    Assert.equal(handoff.candidate.version, "0.2.0", "the backend receives the frozen selected version")
    Assert.equal(handoff.candidate.assetName, candidate.assetName, "the backend receives the exact platform artifact")
    Assert.equal(
      handoff.packagePath.relative,
      "updates/bb02/" .. candidate.assetName,
      "the backend stages only the verified path"
    )
    Assert.equal(handoff.attemptId, "bb02", "the backend carries the opaque attempt identity")
  end)
end

function T.linux_backend_exposes_the_full_handoff_surface()
  local LinuxInstall = tryRequire("app.src.launcher.update.LinuxInstall")
  Assert.notNil(LinuxInstall, "the linux image replacement backend is missing: no atomic same-file replacement yet")
  for _, name in ipairs({ "mode", "start", "poll", "cancel", "dispose" }) do
    Assert.equal(type(LinuxInstall[name]), "function", "the linux backend exposes no " .. name .. " handoff yet")
  end
end

function T.linux_unsupported_layouts_stay_on_the_exact_release_page()
  local Install = tryRequire("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing: no desktop replacement without it")
  -- Source checkouts, foreign mounts, and images the updater cannot prove
  -- it owns must never be renamed or rewritten; each keeps the exact
  -- selected release page for a manual reinstall.
  local unsupported = {
    "source checkout without an appimage marker",
    "foreign mount outside the original image path",
    "symlinked image path",
    "read-only image parent directory",
  }
  local candidate = desktopCandidate("linux", "0.2.0")
  for _, reason in ipairs(unsupported) do
    local result = Install.start(candidate, stagedPackage(candidate, "bb02"), "bb02")
    Assert.isTrue(
      result.state == "manual" or result.state == "error",
      reason .. " must never start a replacement (" .. tostring(result.state) .. ")"
    )
    Assert.isTrue(
      type(result.message) == "string" and result.message:find(candidate.releaseUrl, 1, true) ~= nil,
      reason .. " must still offer the exact selected release page"
    )
  end
end

function T.apple_hosts_keep_the_exact_manual_release_page()
  local Install = tryRequire("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing: no desktop replacement without it")
  Assert.equal(Install.mode("macos"), "manual", "macos keeps its manual reinstall path")
  Assert.equal(Install.mode("ios"), "manual", "ios keeps its manual reinstall path")
  for _, osName in ipairs({ "macos", "ios" }) do
    local candidate = {
      version = "0.2.0",
      releaseUrl = RELEASE_HOST .. "/releases/tag/v0.2.0",
      assetName = osName == "macos" and "portemon-nitro-0.2.0-macos-universal.zip"
        or "portemon-nitro-0.2.0-ios-arm64.ipa",
      assetUrl = RELEASE_HOST .. "/releases/download/v0.2.0/package",
      size = 4096,
      sha256 = string.rep("c", 64),
    }
    local result = Install.start(candidate, stagedPackage(candidate, "cc03"), "cc03")
    Assert.equal(result.state, "manual", osName .. " never leaves the manual reinstall path")
    Assert.isTrue(
      type(result.message) == "string" and result.message:find(candidate.releaseUrl, 1, true) ~= nil,
      osName .. " still offers the exact selected release page"
    )
  end
end

function T.release_assets_keep_exact_platform_names_and_never_select_a_love_payload()
  local Release = tryRequire("app.src.launcher.update.Release")
  Assert.notNil(Release, "the release selector is missing: no platform regression without it")
  Assert.equal(Release.assetName("0.2.0", "windows"), "portemon-nitro-0.2.0-windows-x86_64.zip")
  Assert.equal(Release.assetName("0.2.0", "linux"), "portemon-nitro-0.2.0-linux-x86_64.AppImage")
  Assert.equal(Release.assetName("0.2.0", "android"), "portemon-nitro-0.2.0-android.apk")
  Assert.equal(Release.assetName("0.2.0", "macos"), "portemon-nitro-0.2.0-macos-universal.zip")
  Assert.equal(Release.assetName("0.2.0", "ios"), "portemon-nitro-0.2.0-ios-arm64.ipa")
  local loveOnly = {
    tag_name = "v0.2.0",
    draft = false,
    prerelease = false,
    html_url = RELEASE_HOST .. "/releases/tag/v0.2.0",
    assets = {
      {
        name = "portemon-nitro-0.2.0.love",
        state = "uploaded",
        size = 4096,
        digest = "sha256:" .. string.rep("a", 64),
        browser_download_url = RELEASE_HOST .. "/releases/download/v0.2.0/portemon-nitro-0.2.0.love",
      },
    },
  }
  Assert.isNil(Release.select("0.1.0", "windows", { loveOnly }), "a love-only payload is never an install candidate")
  Assert.isNil(Release.select("0.1.0", "linux", { loveOnly }), "a love-only payload is never an install candidate")
end

function T.posix_child_hashes_the_staged_part_and_publishes_the_digest_marker()
  local DesktopHttp = tryRequire("app.src.launcher.update.DesktopHttp")
  Assert.notNil(DesktopHttp, "the desktop transfer is missing: no bounded child without it")
  Assert.equal(
    type(DesktopHttp._posixChild),
    "function",
    "the bounded child needs an inspectable construction seam that never executes"
  )
  local script = DesktopHttp._posixChild({
    curl = "/usr/bin/curl",
    url = RELEASE_HOST .. "/releases/download/v0.2.0/portemon-nitro-0.2.0-windows-x86_64.zip",
    relativePath = "updates/aa01/package.part",
    dir = "updates/aa01",
    saveDir = "/tmp/portemon-save",
    limitBytes = 1073741824,
    timeoutSeconds = 300,
    hashRequired = true,
  })
  for _, fixed in ipairs({
    "sha256sum",
    "sha256",
    "complete",
    "Portemon-Nitro-Updater",
    "Accept: application/vnd.github+json",
    "X-GitHub-Api-Version",
    "2022-11-28",
  }) do
    Assert.isTrue(script:find(fixed, 1, true) ~= nil, "the bounded child carries " .. fixed)
  end
  Assert.isTrue(
    script:find("'" .. RELEASE_HOST .. "/releases/download/v0.2.0/", 1, true) ~= nil,
    "the exact release URL reaches the child as one quoted word"
  )
  Assert.isTrue(
    script:find("curl.err", 1, true) ~= nil,
    "the POSIX child reclaims its own stderr marker so page two never fails on set -C"
  )
  local metadataOnly = DesktopHttp._posixChild({
    curl = "/usr/bin/curl",
    url = "https://api.github.com/repos/portemon-nitro/portemon/releases?per_page=30&page=1",
    relativePath = "updates/aa01/releases-page-1.json",
    dir = "updates/aa01",
    saveDir = "/tmp/portemon-save",
    limitBytes = 4194304,
    timeoutSeconds = 15,
    hashRequired = false,
  })
  Assert.isTrue(metadataOnly:find("sha256sum", 1, true) == nil, "metadata-only transfers never hash on the frame path")
end

function T.windows_child_uses_system_curl_and_certutil_with_the_marker_protocol()
  local DesktopHttp = tryRequire("app.src.launcher.update.DesktopHttp")
  Assert.notNil(DesktopHttp, "the desktop transfer is missing: no bounded child without it")
  Assert.equal(
    type(DesktopHttp._windowsChild),
    "function",
    "the windows child needs an inspectable construction seam that never executes"
  )
  local command = DesktopHttp._windowsChild({
    curlExe = "C:\\Windows\\System32\\curl.exe",
    certutilExe = "C:\\Windows\\System32\\certutil.exe",
    url = RELEASE_HOST .. "/releases/download/v0.2.0/portemon-nitro-0.2.0-windows-x86_64.zip",
    relativePath = "updates/aa01/package.part",
    dir = "updates/aa01",
    saveDir = "C:\\Users\\Portemon\\AppData\\Roaming\\LOVE\\portemon",
    limitBytes = 1073741824,
    timeoutSeconds = 300,
    hashRequired = true,
  })
  for _, fixed in ipairs({
    "curl.exe",
    "certutil",
    "SHA256",
    "sha256",
    "complete",
    "error",
    "start /b",
    "X-GitHub-Api-Version",
    "2022-11-28",
  }) do
    Assert.isTrue(command:find(fixed, 1, true) ~= nil, "the windows child carries " .. fixed)
  end
  Assert.isTrue(command:find('"', 1, true) ~= nil, "the windows child quotes with double quotes")
  Assert.isTrue(command:lower():find("powershell", 1, true) == nil, "the windows child never needs powershell")
end

function T.digest_markers_parse_strict_hex_for_posix_and_windows_reports()
  local DesktopHttp = tryRequire("app.src.launcher.update.DesktopHttp")
  Assert.notNil(DesktopHttp, "the desktop transfer is missing: no marker surfacing without it")
  Assert.equal(type(DesktopHttp._parseDigest), "function", "the digest marker needs a strict parser")
  local digest = string.rep("ab", 32)
  Assert.equal(
    DesktopHttp._parseDigest(digest .. "  updates/aa01/package.part\n"),
    digest,
    "the posix summary yields its leading digest"
  )
  Assert.equal(
    DesktopHttp._parseDigest("SHA256 hash of file updates:\\aa01\\package.part:\r\n" .. digest .. "\r\n"),
    digest,
    "the windows report yields its digest line"
  )
  Assert.isNil(DesktopHttp._parseDigest(""), "an empty marker never fabricates a digest")
  Assert.isNil(DesktopHttp._parseDigest(digest:sub(1, 63) .. "\n"), "a short marker never fabricates a digest")
  Assert.isNil(DesktopHttp._parseDigest("failed\n"), "a failure marker never fabricates a digest")
end

function T.digest_required_poll_surfaces_the_marker_digest_or_fails_closed()
  local DesktopHttp = tryRequire("app.src.launcher.update.DesktopHttp")
  Assert.notNil(DesktopHttp, "the desktop transfer is missing: no marker surfacing without it")
  local digest = string.rep("cd", 32)
  local id = "aa01"
  love.filesystem.createDirectory("updates/" .. id)
  love.filesystem.write("updates/" .. id .. "/package.part", string.rep("x", 16))
  love.filesystem.write("updates/" .. id .. "/complete", "done")
  local http = DesktopHttp.new()
  http._requests[id] = {
    url = RELEASE_HOST .. "/releases/download/v0.2.0/package.zip",
    relativePath = "updates/" .. id .. "/package.part",
    limitBytes = 1024,
    deadline = os.time() + 100,
    done = false,
    hashRequired = true,
  }
  local missing = http:poll(id)
  Assert.equal(missing.state, "error", "a missing digest on a digest-required candidate is an error")
  Assert.isTrue(http._requests[id] == nil, "the failed attempt releases its record")
  http._requests[id] = {
    url = RELEASE_HOST .. "/releases/download/v0.2.0/package.zip",
    relativePath = "updates/" .. id .. "/package.part",
    limitBytes = 1024,
    deadline = os.time() + 100,
    done = false,
    hashRequired = true,
  }
  love.filesystem.write("updates/" .. id .. "/complete", "done")
  love.filesystem.write("updates/" .. id .. "/sha256", "not-a-digest\n")
  local malformed = http:poll(id)
  Assert.equal(malformed.state, "error", "a malformed digest on a digest-required candidate is an error")
  http._requests[id] = {
    url = RELEASE_HOST .. "/releases/download/v0.2.0/package.zip",
    relativePath = "updates/" .. id .. "/package.part",
    limitBytes = 1024,
    deadline = os.time() + 100,
    done = false,
    hashRequired = true,
  }
  love.filesystem.write("updates/" .. id .. "/complete", "done")
  love.filesystem.write("updates/" .. id .. "/sha256", digest .. "\n")
  local verified = http:poll(id)
  Assert.equal(verified.state, "done", "complete plus a strict digest marker verifies the transfer")
  Assert.equal(verified.sha256, digest, "the marker digest reaches the status for the size recheck")
  love.filesystem.remove("updates/" .. id .. "/package.part")
  love.filesystem.remove("updates/" .. id .. "/complete")
  love.filesystem.remove("updates/" .. id .. "/sha256")
end

function T.verified_publish_renames_the_staged_part_to_the_canonical_asset()
  local Updater = tryRequire("app.src.launcher.update.Updater")
  Assert.notNil(Updater, "the update controller is missing: no verified handoff without it")
  local digest = string.rep("ef", 32)
  local transport = fakeTransport({ { state = "done", bytes = 4096, sha256 = digest } })
  local installer = {
    starts = {},
  }
  function installer.mode()
    return "automatic"
  end
  function installer.installMode()
    return installer.mode()
  end
  function installer.openRelease(_)
    return false
  end
  function installer.start(_, _, _)
    return { state = "working", cancellable = true }
  end
  function installer.poll(_)
    return { state = "working", cancellable = true }
  end
  function installer.cancel(_)
    return true
  end
  function installer.dispose() end
  local updates = Updater.new({
    installed = "0.1.0",
    osName = "windows",
    http = transport,
    installer = installer,
    allowed = true,
  })
  local candidate = desktopCandidate("windows", "0.2.0", digest)
  updates:saveCandidate(candidate)
  updates:activate()
  local snapshot = updates:snapshot()
  Assert.equal(snapshot.phase, "downloading", "activation stages the verified download first")
  local attemptId = assert(snapshot.attemptId, "the active attempt owns its stage directory")
  love.filesystem.createDirectory("updates/" .. attemptId)
  Assert.isTrue(
    love.filesystem.write("updates/" .. attemptId .. "/package.part", string.rep("x", candidate.size)),
    "the staged part reaches the attempt directory before verification lands"
  )
  updates:update(0)
  snapshot = updates:snapshot()
  Assert.equal(snapshot.phase, "quiescing", "a verified package waits for app readiness")
  Assert.isNil(
    love.filesystem.getInfo("updates/" .. attemptId .. "/package.part"),
    "the staged part never survives under its staging name"
  )
  Assert.notNil(
    love.filesystem.getInfo("updates/" .. attemptId .. "/" .. candidate.assetName),
    "the verified package publishes under its canonical asset name"
  )
  love.filesystem.remove("updates/" .. attemptId .. "/" .. candidate.assetName)
  updates:dispose()
end

function T.sequential_metadata_pages_share_one_check_identity_without_conflict()
  local Updater = tryRequire("app.src.launcher.update.Updater")
  Assert.notNil(Updater, "the update controller is missing: pagination needs its check owner")
  -- Each physical metadata page owns its own attempt directory, so page
  -- two never reuses page one's markers or stderr. The fake transport
  -- captures the production start paths to prove isolation; no private
  -- request state is mutated and no marker is removed on its behalf.
  local paths = {}
  local bodies = {}
  local transport = {
    starts = 0,
    requests = {},
  }
  function transport:start(url, relativePath, _, _)
    self.starts = self.starts + 1
    local id = "request-" .. tostring(self.starts)
    self.requests[id] = relativePath
    paths[#paths + 1] = relativePath
    return id
  end
  function transport:poll(id)
    local relativePath = assert(self.requests[id], "transport polls only its own request")
    local dir = relativePath:match("^(updates/[^/]+)/")
    if dir ~= nil then
      pcall(love.filesystem.createDirectory, dir)
    end
    -- First page is full (30 rows) to force a second physical page; the
    -- second page is empty to terminate discovery.
    local page = #paths
    local rows = {}
    if page == 1 then
      for i = 1, 30 do
        rows[#rows + 1] = string.format(
          '{ "tag_name": "v0.0.%d", "assets": [] }',
          i
        )
      end
    end
    local body = "[" .. table.concat(rows, ",") .. "]"
    bodies[id] = body
    pcall(love.filesystem.write, relativePath, body)
    pcall(love.filesystem.write, dir .. "/complete", "done")
    -- Mimic the desktop backend terminal consumption: the controller
    -- consumes once through its own Http owner in production.
    return { state = "done", bytes = #body }
  end
  function transport:cancel(id)
    self.requests[id] = nil
    return true
  end
  function transport:dispose() end
  local installer = {
    starts = {},
  }
  function installer.mode()
    return "manual"
  end
  function installer.openRelease(_)
    return false
  end
  function installer.start(_, _, _)
    return { state = "manual", cancellable = true }
  end
  function installer.poll(_)
    return { state = "manual", cancellable = true }
  end
  function installer.cancel(_)
    return true
  end
  function installer.dispose() end
  local updates = Updater.new({
    installed = "0.0.0",
    osName = "linux",
    http = transport,
    installer = installer,
    allowed = true,
  })
  updates:check()
  for _ = 1, 10 do
    updates:update(1 / 60)
  end
  Assert.equal(#paths, 2, "a full first page drives exactly one second physical page")
  local firstDir = paths[1]:match("^(updates/[0-9a-f]+)/")
  local secondDir = paths[2]:match("^(updates/[0-9a-f]+)/")
  Assert.notNil(firstDir, "the first page stages in an attempt-owned directory")
  Assert.notNil(secondDir, "the second page stages in an attempt-owned directory")
  Assert.isTrue(firstDir ~= secondDir, "physical pages never share markers or stderr")
  -- The retired page directories carry no live markers after consumption.
  for _, dir in ipairs({ firstDir, secondDir }) do
    pcall(love.filesystem.remove, dir .. "/releases-page.json")
    pcall(love.filesystem.remove, dir .. "/complete")
    pcall(love.filesystem.remove, dir .. "/error")
    pcall(love.filesystem.remove, dir .. "/sha256")
    pcall(love.filesystem.remove, dir .. "/curl.err")
  end
  updates:dispose()
end

function T.hash_worker_builds_bounded_host_tool_commands_without_executing()
  local HashFile = tryRequire("app.src.launcher.update.HashFile")
  Assert.notNil(HashFile, "the private hash worker is missing: no off-frame digest without it")
  Assert.equal(
    type(HashFile._posixCommand),
    "function",
    "the posix digest child needs an inspectable construction seam that never executes"
  )
  Assert.equal(
    type(HashFile._windowsCommand),
    "function",
    "the windows digest child needs an inspectable construction seam that never executes"
  )
  local posix = HashFile._posixCommand({
    tool = "/usr/bin/sha256sum",
    timeout = "/usr/bin/timeout",
    path = "/tmp/portemon-hash-fixture/pkg",
    markerDir = "updates/.hash-aa01",
  })
  for _, fixed in ipairs({ "sha256sum", "digest", "error" }) do
    Assert.isTrue(posix:find(fixed, 1, true) ~= nil, "the posix digest child carries " .. fixed)
  end
  local windows = HashFile._windowsCommand({
    tool = "C:\\Windows\\System32\\certutil.exe",
    path = "C:\\Windows\\Temp\\pkg",
    markerDir = "updates/.hash-aa01",
  })
  for _, fixed in ipairs({ "certutil", "SHA256", "digest", "error", "start /b" }) do
    Assert.isTrue(windows:find(fixed, 1, true) ~= nil, "the windows digest child carries " .. fixed)
  end
  Assert.isTrue(windows:find('"', 1, true) ~= nil, "the windows digest child quotes with double quotes")
  Assert.isTrue(windows:lower():find("powershell", 1, true) == nil, "the digest child never needs powershell")
end

function T.hash_worker_lifecycle_rejoins_through_markers_without_a_child()
  local HashFile = tryRequire("app.src.launcher.update.HashFile")
  Assert.notNil(HashFile, "the private hash worker is missing: no off-frame digest without it")
  local launched = {}
  local owner = HashFile.new(function(command)
    launched[#launched + 1] = command
    return true
  end)
  Assert.notNil(owner, "the backend owns one hash worker per attempt")
  local digest = string.rep("ab", 32)
  local token = owner:start("/tmp/portemon-hash-fixture/pkg")
  Assert.isTrue(type(token) == "string" and token ~= "", "the worker accepts one digest job")
  Assert.equal(#launched, 1, "the digest runs in exactly one bounded child")
  local first = owner:poll(token)
  Assert.equal(first.state, "working", "the frame poll never blocks on the child")
  Assert.isTrue(
    love.filesystem.write("updates/.hash-" .. token .. "/digest", digest .. "\n"),
    "the child publishes its terminal marker"
  )
  local done = owner:poll(token)
  Assert.equal(done.state, "done", "the terminal marker rejoins through the poll")
  Assert.equal(done.digest, digest, "the strict digest reaches the backend for its recheck")
  local consumed = owner:poll(token)
  Assert.equal(consumed.state, "cancelled", "terminal digests are consumed exactly once")
  local failing = owner:start("/tmp/portemon-hash-fixture/other")
  Assert.isTrue(type(failing) == "string", "a second job starts after the first is consumed")
  Assert.isTrue(
    love.filesystem.write("updates/.hash-" .. failing .. "/error", "failed"),
    "the child publishes its failure marker"
  )
  local failed = owner:poll(failing)
  Assert.equal(failed.state, "error", "a failed digest never fabricates bytes")
  local retired = owner:start("/tmp/portemon-hash-fixture/retired")
  Assert.isTrue(owner:cancel(retired), "pre-commit digests stay cancellable")
  Assert.equal(owner:poll(retired).state, "cancelled", "a retired digest never publishes late")
  local expired = owner:start("/tmp/portemon-hash-fixture/expired")
  owner._jobs[expired].deadline = os.time() - 1
  Assert.equal(owner:poll(expired).state, "error", "an overrun digest fails closed instead of hanging")
  owner:dispose()
  Assert.isNil(love.filesystem.getInfo("updates/.hash-" .. token), "disposal retires only owned marker directories")
end

return { tests = T }
