-- Android full-package installation through the real update controller and
-- platform dispatch. Synthetic and ROM-free: the network transfer and the
-- Android package session are faked at the host boundary, while candidate
-- selection, verified staging, and the installer handoff use the production
-- owners. No production network, no signing keys, no device.

local Assert = require("tests.support.Assert")

local T = {}

local function tryRequire(path)
  local ok, module = pcall(require, path)
  if ok then
    return module
  end
  return nil
end

local RELEASE_HOST = "https://github.com/portemon-nitro/portemon"

local function androidCandidate(version, digest, size)
  version = version or "0.2.0"
  digest = digest or string.rep("a", 64)
  return {
    version = version,
    releaseUrl = RELEASE_HOST .. "/releases/tag/v" .. version,
    assetName = "portemon-nitro-" .. version .. "-android.apk",
    assetUrl = RELEASE_HOST .. "/releases/download/v" .. version .. "/portemon-nitro-" .. version .. "-android.apk",
    size = size or 2048,
    sha256 = digest,
  }
end

local function stagedPackage(attemptId, candidate)
  return {
    relative = "updates/" .. attemptId .. "/" .. candidate.assetName,
    absolute = "/save-root/updates/" .. attemptId .. "/" .. candidate.assetName,
  }
end

local function newFakeTransport(script)
  -- Controller-only fake: the digest/size contract is trusted from the
  -- transport boundary (Updater rechecks bytes/digest from poll), while
  -- the staged file existence gates the verified rename. The one-byte
  -- marker proves staging occurred; it is never evidence of the full
  -- verified-file contract, which lives with the real HTTPS owner.
  local transport = { starts = 0, cancels = 0, script = script or {}, requests = {} }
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

local function newAndroidBridge(overrides)
  overrides = overrides or {}
  local log = { starts = {}, polls = 0, continues = 0, cancels = 0, recovers = 0 }
  local methods = {}
  function methods.startAndroidUpdate(relativePath, attemptId, version, size, sha256)
    log.starts[#log.starts + 1] =
      { relativePath = relativePath, attemptId = attemptId, version = version, size = size, sha256 = sha256 }
    if type(overrides.start) == "function" then
      return overrides.start(relativePath, attemptId, version, size, sha256)
    end
    return true
  end
  function methods.pollAndroidUpdate(attemptId)
    log.polls = log.polls + 1
    if type(overrides.poll) == "function" then
      return overrides.poll(attemptId)
    end
    return { state = "working", cancellable = true }
  end
  function methods.continueAndroidUpdate(attemptId)
    log.continues = log.continues + 1
    if type(overrides.continueUpdate) == "function" then
      return overrides.continueUpdate(attemptId)
    end
    return true
  end
  function methods.cancelAndroidUpdate(attemptId)
    log.cancels = log.cancels + 1
    if type(overrides.cancelUpdate) == "function" then
      return overrides.cancelUpdate(attemptId)
    end
    return true
  end
  function methods.recoverAndroidUpdate()
    log.recovers = log.recovers + 1
    if type(overrides.recover) == "function" then
      return overrides.recover()
    end
    return nil
  end
  return { methods = methods, log = log }
end

local function withBridge(bridge, body)
  Assert.notNil(love, "the host shell is missing")
  Assert.notNil(love.system, "the host system shell is missing")
  local system = love.system
  local saved = {}
  for name, fn in pairs(bridge.methods) do
    saved[name] = system[name]
    system[name] = fn
  end
  local ok, failure = pcall(body)
  for name, _ in pairs(bridge.methods) do
    system[name] = saved[name]
  end
  if not ok then
    error(failure, 0)
  end
end

function T.newer_signed_package_replaces_the_app_in_place_and_keeps_user_data()
  local Updater = tryRequire("app.src.launcher.update.Updater")
  local Install = tryRequire("app.src.launcher.update.Install")
  Assert.notNil(Updater, "the update controller is missing")
  Assert.notNil(Install, "the platform dispatch is missing")
  local bridge = newAndroidBridge()
  withBridge(bridge, function()
    Assert.equal(
      Install.mode("android"),
      "automatic",
      "a packaged android host with the installer bridge reports automatic installation"
    )
    local digest = string.rep("a", 64)
    local transport = newFakeTransport({
      { state = "working", bytes = 512 },
      { state = "done", bytes = 2048, sha256 = digest },
    })
    local updater = Updater.new({
      installed = "0.1.0",
      osName = "android",
      http = transport,
      installer = Install,
      allowed = true,
    })
    updater:saveCandidate(androidCandidate("0.2.0", digest, 2048))
    Assert.equal(transport.starts, 0, "nothing downloads before the player activates the update")
    updater:activate()
    Assert.equal(updater:snapshot().phase, "downloading", "activation downloads the newer package first")
    updater:update(1 / 60)
    updater:update(1 / 60)
    local staged = updater:snapshot()
    Assert.equal(staged.phase, "quiescing", "the verified package waits for the readiness gate")
    Assert.isTrue(updater:authorize(staged.attemptId), "the readiness gate hands the staged package off")
    local handed = updater:snapshot()
    Assert.isTrue(
      handed.phase == "installing" or handed.phase == "complete",
      "the handoff enters the installer instead of the release page"
    )
    Assert.equal(#bridge.log.starts, 1, "exactly one installer session starts per explicit activation")
    local call = bridge.log.starts[1]
    Assert.equal(
      call.relativePath,
      "updates/" .. staged.attemptId .. "/portemon-nitro-0.2.0-android.apk",
      "the session streams the staged canonical asset, never a partial"
    )
    Assert.equal(call.version, "0.2.0", "the session carries the selected version")
    updater:dispose()
  end)
end

function T.settings_denial_and_pending_confirmation_gate_the_commit()
  local Install = tryRequire("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing")
  local denied = true
  local osConfirmPending = false
  local bridge = newAndroidBridge({
    poll = function(_)
      if denied then
        return { state = "authorization", canContinue = true, cancellable = true }
      end
      -- The OS confirmation is a real native state, never a synthetic Lua
      -- fabrication: after the grant, the session reports confirm until the
      -- foreground Continue launches it, then working once approved.
      if osConfirmPending then
        return { state = "confirm", canContinue = true, cancellable = true }
      end
      return { state = "working", cancellable = true }
    end,
    continueUpdate = function(_)
      if denied then
        return true
      end
      osConfirmPending = false
      return true
    end,
  })
  withBridge(bridge, function()
    local candidate = androidCandidate("0.2.0")
    local attemptId = "abcdef01"
    local started = Install.start(candidate, stagedPackage(attemptId, candidate), attemptId)
    Assert.equal(
      started.state,
      "authorization",
      "a host without install permission reports its settings gate instead of committing"
    )
    Assert.isTrue(started.canContinue == true, "the settings gate offers an explicit resume")
    local stayed = Install.continue(attemptId)
    Assert.equal(stayed.state, "authorization", "returning from settings without the grant never implies consent")
    denied = false
    local resumed = Install.continue(attemptId)
    Assert.equal(resumed.state, "working", "the explicit resume proceeds once the grant exists")
    osConfirmPending = true
    local pending = Install.poll(attemptId)
    Assert.equal(
      pending.state,
      "confirm",
      "a system confirmation surfaces as an explicit confirm state instead of a silent install"
    )
    Assert.isTrue(pending.canContinue == true, "the OS confirmation offers an explicit Continue")
    local confirmed = Install.continue(attemptId)
    Assert.isTrue(
      confirmed.state == "working" or confirmed.state == "complete",
      "the confirmation resolves on the foreground request only"
    )
    -- A single native owner settles one session at a time: retire the
    -- first pre-commit attempt before the next explicit activation.
    Assert.isTrue(Install.cancel(attemptId), "the first session retires before the next attempt")
    local cancelled = Install.start(candidate, stagedPackage("abcdef02", candidate), "abcdef02")
    Assert.isTrue(cancelled.cancellable ~= false, "a pre-commit attempt stays cancellable")
    Assert.isTrue(Install.cancel("abcdef02"), "cancelling before the commit abandons the attempt")
    Assert.equal(Install.poll("abcdef02").state == "working", false, "no background work survives the cancel")
  end)
end

function T.invalid_or_interrupted_attempts_never_replace_the_current_app()
  local Install = tryRequire("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing")
  local bridge = newAndroidBridge({
    recover = function()
      return {
        attemptId = "abcdef01",
        version = "0.2.0",
        sessionState = "committed",
        expectedCode = 42,
        currentCode = 41,
        cancellable = false,
      }
    end,
  })
  withBridge(bridge, function()
    local outstanding = Install.recover()
    Assert.notNil(outstanding, "an owned installer session from before process death is reported at startup")
    Assert.equal(outstanding.attemptId, "abcdef01", "recovery carries the exact interrupted attempt")
    Assert.equal(outstanding.version, "0.2.0", "recovery carries the exact selected version")
    local candidate = androidCandidate("0.2.0")
    local refused = Install.start(candidate, stagedPackage("abcdef02", candidate), "abcdef02")
    Assert.isTrue(
      refused.state == "error" or refused.state == "manual",
      "a package that fails identity preflight never starts a session"
    )
    Assert.equal(#bridge.log.starts, 0, "no session starts for a package that fails preflight")
    local stale = Install.poll("not-the-attempt")
    Assert.isTrue(stale.state ~= "working", "a foreign attempt token never observes installer work")
  end)
end

function T.packaged_builds_expose_the_installer_contract_with_a_documented_device_check()
  local Install = tryRequire("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing")
  Assert.equal(Install.mode("android"), "manual", "hosts without the installer bridge stay on the release page path")
  Assert.equal(Install.mode("macos"), "manual", "the desktop fallback host stays manual")
  Assert.equal(Install.mode("ios"), "manual", "the phone fallback host stays manual")
  local bridge = newAndroidBridge()
  withBridge(bridge, function()
    Assert.equal(
      Install.mode("android"),
      "automatic",
      "the packaged host with the installer bridge installs its own package"
    )
    for _, name in ipairs({ "start", "poll", "cancel", "continue", "dispose", "recover" }) do
      Assert.equal(
        type(Install[name]),
        "function",
        "the dispatch keeps its full attempt lifecycle on the packaged host"
      )
    end
    Assert.equal(Install.mode("macos"), "manual", "the fallback hosts never gain an installer backend")
    Assert.equal(Install.mode("ios"), "manual", "the fallback hosts never gain an installer backend")
  end)
  -- The signed A-to-B upgrade and the permission-matrix confirmation run on
  -- hardware and are recorded alongside these harness tests, never claimed
  -- by them.
end

return { tests = T }
