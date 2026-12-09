-- Focused adapter coverage for the Android package session backend. These
-- tests own the details the harness tests borrow: the native state mapping,
-- malformed bridge answers, commit-vs-cancel ordering, a changed staged
-- package, session record recovery, startup admission, and the preflight
-- gate that keeps invalid handoffs away from the bridge. ROM-free and
-- synthetic: the installer bridge is faked at the host boundary, no
-- production network, no signing keys, no device.

local Assert = require("tests.support.Assert")

local T = {}

local RELEASE_HOST = "https://github.com/portemon-nitro/portemon"

local function androidCandidate(version, digest, size)
  version = version or "0.2.0"
  return {
    version = version,
    releaseUrl = RELEASE_HOST .. "/releases/tag/v" .. version,
    assetName = "portemon-nitro-" .. version .. "-android.apk",
    assetUrl = RELEASE_HOST .. "/releases/download/v" .. version .. "/portemon-nitro-" .. version .. "-android.apk",
    size = size or 2048,
    sha256 = digest or string.rep("a", 64),
  }
end

local function stagedPackage(attemptId, candidate)
  return {
    relative = "updates/" .. attemptId .. "/" .. candidate.assetName,
    absolute = "/save-root/updates/" .. attemptId .. "/" .. candidate.assetName,
  }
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

local function uniqueAttempt(prefix)
  return string.format("%s%04x", prefix, math.random(0, 0xffff))
end

function T.installer_status_mapping_covers_every_terminal_reason()
  local AndroidInstall = require("app.src.launcher.update.AndroidInstall")
  Assert.notNil(AndroidInstall, "the android installer adapter is missing")
  local cases = {
    working = "working",
    authorization = "authorization",
    confirm = "confirm",
    pending = "confirm",
    complete = "complete",
    success = "complete",
    cancelled = "cancelled",
    aborted = "cancelled",
    error = "error",
    blocked = "error",
    conflict = "error",
    incompatible = "error",
    invalid = "error",
    storage = "error",
    failure = "error",
  }
  for native, expected in pairs(cases) do
    Assert.equal(
      AndroidInstall.mapStatus(native),
      expected,
      "the native " .. native .. " state maps onto the shared contract"
    )
  end
  Assert.equal(AndroidInstall.mapStatus(nil), "error", "a missing state fails closed")
  Assert.equal(AndroidInstall.mapStatus("sideloaded"), "error", "an unknown state fails closed")
  Assert.equal(AndroidInstall.mapStatus(""), "error", "an empty state fails closed")
end

function T.foreign_or_missing_native_answers_never_publish_work()
  local Install = require("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing")
  Install.dispose()
  local bridge = newAndroidBridge({
    poll = function(_)
      return nil
    end,
  })
  withBridge(bridge, function()
    local candidate = androidCandidate("0.2.0")
    local attemptId = uniqueAttempt("b")
    local started = Install.start(candidate, stagedPackage(attemptId, candidate), attemptId)
    Assert.equal(started.state, "working", "a silent native poll reads as staging work, never a guess")
    local foreign = Install.poll("deadbeef")
    Assert.isTrue(foreign.state ~= "working", "a foreign attempt token never observes installer work")
    local continued = Install.continue("deadbeef")
    Assert.isTrue(continued.state ~= "working", "a foreign attempt token never resumes installer work")
    Assert.isFalse(Install.cancel("deadbeef"), "cancelling a foreign attempt reports that nothing retired")
    Install.dispose()
  end)
end

function T.cancellation_only_retires_before_the_commit()
  local Install = require("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing")
  Install.dispose()
  local committed = false
  local bridge = newAndroidBridge({
    poll = function(_)
      if committed then
        return { state = "working", committed = true, cancellable = false }
      end
      return { state = "working", cancellable = true }
    end,
  })
  withBridge(bridge, function()
    local candidate = androidCandidate("0.2.0")
    local attemptId = uniqueAttempt("c")
    local started = Install.start(candidate, stagedPackage(attemptId, candidate), attemptId)
    Assert.isTrue(started.cancellable ~= false, "a staging attempt stays cancellable")
    Assert.isTrue(Install.cancel(attemptId), "cancelling before the commit abandons the attempt")
    local retired = Install.poll(attemptId)
    Assert.isTrue(retired.state ~= "working", "no background work survives the cancel")
    local secondId = uniqueAttempt("d")
    Install.start(candidate, stagedPackage(secondId, candidate), secondId)
    committed = true
    local settled = Install.poll(secondId)
    Assert.isTrue(settled.committed == true, "the irreversible handoff marks the operation committed")
    Assert.isFalse(Install.cancel(secondId), "a committed installation no longer belongs to the cancel path")
    local blocked = Install.start(candidate, stagedPackage(uniqueAttempt("e"), candidate), uniqueAttempt("e"))
    Assert.isTrue(
      blocked.state == "error" or blocked.state == "manual",
      "a fresh attempt waits while the committed installation settles"
    )
    Install.dispose()
  end)
end

function T.a_changed_package_never_commits()
  local Install = require("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing")
  Install.dispose()
  local attemptId = uniqueAttempt("f")
  local bridge = newAndroidBridge({
    poll = function(id)
      if id == attemptId then
        return { state = "error", message = "the staged bytes changed during the copy" }
      end
      return { state = "working", cancellable = true }
    end,
  })
  withBridge(bridge, function()
    local candidate = androidCandidate("0.2.0")
    -- attemptId is captured above so the fake models per-session state.
    Install.start(candidate, stagedPackage(attemptId, candidate), attemptId)
    local failed = Install.poll(attemptId)
    Assert.equal(failed.state, "error", "a copy whose bytes changed reports its failure")
    Assert.isTrue((failed.message or "") ~= "", "the copy failure stays explainable without leaking a path")
    local retryId = uniqueAttempt("1")
    local retried = Install.start(candidate, stagedPackage(retryId, candidate), retryId)
    Assert.equal(
      retried.state,
      "working",
      "the failed attempt releases its claim so an explicit retry starts a live session"
    )
    Install.dispose()
  end)
end

function T.a_committed_terminal_denial_releases_its_claim_for_a_retry_in_the_same_process()
  local Install = require("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing")
  Install.dispose()
  local denied = false
  local attemptId2 = uniqueAttempt("a")
  local bridge = newAndroidBridge({
    poll = function(id)
      if id == attemptId2 and denied then
        return { state = "blocked", message = "the system refused the install", committed = true }
      end
      return { state = "working", cancellable = true }
    end,
  })
  withBridge(bridge, function()
    local candidate = androidCandidate("0.2.0")
    local attemptId = attemptId2
    Install.start(candidate, stagedPackage(attemptId, candidate), attemptId)
    denied = true
    local terminal = Install.poll(attemptId)
    Assert.equal(terminal.state, "error", "an OS denial after commit reports its terminal failure")
    Assert.isTrue(terminal.committed == true, "the historical commit boundary is preserved")
    local retryId = uniqueAttempt("b")
    local retried = Install.start(candidate, stagedPackage(retryId, candidate), retryId)
    Assert.equal(
      retried.state,
      "working",
      "a terminal committed denial never blocks a fresh attempt in the same process"
    )
    local live = Install.poll(retryId)
    Assert.equal(live.state, "working", "the retry owns a live session")
    Install.dispose()
  end)
end

function T.a_committed_confirmation_keeps_its_owner_until_settlement()
  local Install = require("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing")
  Install.dispose()
  local bridge = newAndroidBridge({
    poll = function(_)
      return { state = "confirm", committed = true, canContinue = true, cancellable = false }
    end,
  })
  withBridge(bridge, function()
    local candidate = androidCandidate("0.2.0")
    local attemptId = uniqueAttempt("c")
    Install.start(candidate, stagedPackage(attemptId, candidate), attemptId)
    local pending = Install.poll(attemptId)
    Assert.equal(pending.state, "confirm", "a committed confirmation stays explicit")
    Assert.isTrue(pending.committed == true, "the commit boundary survives the confirmation")
    Assert.isFalse(Install.cancel(attemptId), "a committed confirmation no longer belongs to cancel")
    Install.dispose()
  end)
end

function T.an_interrupted_session_restores_without_downloading()
  local Updater = require("app.src.launcher.update.Updater")
  local Install = require("app.src.launcher.update.Install")
  Assert.notNil(Updater, "the update controller is missing")
  Assert.notNil(Install, "the platform dispatch is missing")
  Install.dispose()
  local bridge = newAndroidBridge({
    recover = function()
      return {
        attemptId = "abc123",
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
    Assert.notNil(outstanding, "the owned session from before process death is reported")
    Assert.equal(outstanding.version, "0.2.0", "the recovery carries the selected version")
    local transport = {
      starts = 0,
      requests = {},
    }
    function transport:start(_, _, _)
      self.starts = self.starts + 1
      return "request-" .. tostring(self.starts)
    end
    function transport:poll(_)
      return { state = "working", bytes = 0 }
    end
    function transport:cancel(_)
      return true
    end
    function transport:dispose() end
    local updater = Updater.new({
      installed = "0.1.0",
      osName = "android",
      http = transport,
      installer = Install,
      allowed = true,
    })
    Assert.isTrue(updater:restore(outstanding), "the quiet controller adopts the interrupted session")
    local snapshot = updater:snapshot()
    Assert.equal(snapshot.phase, "installing", "the restored session stays an installation, not a download")
    Assert.equal(snapshot.attemptId, "abc123", "the restored operation keeps its attempt identity")
    Assert.isTrue(snapshot.blocksSelection, "the restored session stays modal in the selector")
    Assert.isFalse(updater:authorize("abc123"), "the restored session never hands off twice")
    updater:retry()
    Assert.equal(transport.starts, 0, "a committed session never restarts its download")
    Assert.equal(updater:snapshot().phase, "installing", "an explicit retry never disturbs the live session")
    updater:dispose()
    Install.dispose()
  end)
end

function T.session_records_resolve_once_the_system_settles_them()
  local Install = require("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing")
  Install.dispose()
  local bridge = newAndroidBridge({
    recover = function()
      return nil
    end,
  })
  withBridge(bridge, function()
    Assert.isNil(Install.recover(), "a settled system reports no outstanding session")
    local Updater = require("app.src.launcher.update.Updater")
    local transport = {
      starts = 0,
    }
    function transport:start(_, _, _)
      self.starts = self.starts + 1
      return "request-" .. tostring(self.starts)
    end
    function transport:poll(_)
      return { state = "working", bytes = 0 }
    end
    function transport:cancel(_)
      return true
    end
    function transport:dispose() end
    local updater = Updater.new({
      installed = "0.1.0",
      osName = "android",
      http = transport,
      installer = Install,
      allowed = true,
    })
    Assert.isFalse(
      updater:restore({ attemptId = "nope", version = "0.2.0", sessionState = "committed" }),
      "a malformed recovery never enters the quiet controller"
    )
    Assert.isFalse(
      updater:restore({ attemptId = "abc123", version = "not-a-version", sessionState = "committed" }),
      "an unversioned recovery never enters the quiet controller"
    )
    Assert.equal(updater:snapshot().phase, "idle", "a refused recovery leaves the controller quiet")
    updater:dispose()
    Install.dispose()
  end)
end

function T.preflight_failures_never_reach_the_bridge()
  local Install = require("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing")
  Install.dispose()
  local bridge = newAndroidBridge()
  withBridge(bridge, function()
    local candidate = androidCandidate("0.2.0")
    local cases = {
      {
        candidate = {
          version = "0.2.0",
          releaseUrl = RELEASE_HOST .. "/releases/tag/v0.2.0",
        },
        path = stagedPackage("aa01", candidate),
        attempt = "aa01",
      },
      { candidate = candidate, path = { relative = "updates/aa02/other.apk" }, attempt = "aa02" },
      { candidate = candidate, path = { relative = "updates/aa03/package.part" }, attempt = "aa03" },
      { candidate = androidCandidate("0.2.0", "short"), path = stagedPackage("aa04", candidate), attempt = "aa04" },
      { candidate = candidate, path = stagedPackage("ZZ", candidate), attempt = "ZZ" },
    }
    for _, case in ipairs(cases) do
      local refused = Install.start(case.candidate, case.path, case.attempt)
      Assert.isTrue(refused.state == "error" or refused.state == "manual", "an invalid handoff never starts a session")
    end
    Assert.equal(#bridge.log.starts, 0, "no invalid handoff reaches the packaged host")
    Install.dispose()
  end)
end

function T.ordinary_boot_ignores_an_absent_session()
  local App = require("app.src.App")
  local Install = require("app.src.launcher.update.Install")
  Assert.notNil(App, "the app shell is missing")
  Assert.notNil(Install, "the platform dispatch is missing")
  Install.dispose()
  local savedUpdater = App._updater
  App._updater = nil
  local bridge = newAndroidBridge({
    recover = function()
      return nil
    end,
  })
  withBridge(bridge, function()
    Assert.isNil(App._restorePendingUpdate(), "an absent session leaves boot ordinary")
    Assert.isNil(App._updater, "an absent session never creates an update owner")
  end)
  App._updater = savedUpdater
  Install.dispose()
end

function T.a_live_session_holds_boot_on_the_selector()
  local App = require("app.src.App")
  local Install = require("app.src.launcher.update.Install")
  Assert.notNil(App, "the app shell is missing")
  Assert.notNil(Install, "the platform dispatch is missing")
  Install.dispose()
  local savedUpdater = App._updater
  App._updater = nil
  local bridge = newAndroidBridge({
    recover = function()
      return {
        attemptId = "abc123",
        version = "0.2.0",
        sessionState = "committed",
        expectedCode = 42,
        currentCode = 41,
        cancellable = false,
      }
    end,
  })
  withBridge(bridge, function()
    local outstanding = App._restorePendingUpdate()
    Assert.notNil(outstanding, "a live session is restored before boot admission")
    Assert.equal(outstanding.attemptId, "abc123", "the restored session keeps its attempt identity")
    Assert.notNil(App._updater, "the restored session owns an update controller")
    local snapshot = App._updater:snapshot()
    Assert.equal(snapshot.phase, "installing", "the restored session stays an installation")
    Assert.isTrue(snapshot.blocksSelection, "the restored session blocks game admission")
    App._updater:dispose()
    App._updater = nil
  end)
  App._updater = savedUpdater
  Install.dispose()
end

function T.a_committed_terminal_denial_surfaces_as_an_error_through_the_real_controller()
  local Updater = require("app.src.launcher.update.Updater")
  local Install = require("app.src.launcher.update.Install")
  Assert.notNil(Updater, "the update controller is missing")
  Assert.notNil(Install, "the platform dispatch is missing")
  Install.dispose()
  local bridge = newAndroidBridge({
    poll = function(_)
      return { state = "blocked", message = "the system refused the install", committed = true }
    end,
  })
  withBridge(bridge, function()
    local candidate = androidCandidate("0.2.0")
    local attemptId = uniqueAttempt("d")
    local transport = {
      starts = 0,
    }
    function transport:start(_, relativePath, _, _, _)
      self.starts = self.starts + 1
      if love ~= nil and love.filesystem ~= nil and type(love.filesystem.createDirectory) == "function" then
        local dir = relativePath:match("^(updates/[^/]+)/")
        if dir ~= nil then
          pcall(love.filesystem.createDirectory, dir)
        end
      end
      if love ~= nil and love.filesystem ~= nil and type(love.filesystem.write) == "function" then
        pcall(love.filesystem.write, relativePath, "x")
      end
      return "request-" .. tostring(self.starts)
    end
    function transport:poll(_)
      return { state = "done", bytes = candidate.size, sha256 = candidate.sha256 }
    end
    function transport:cancel(_)
      return true
    end
    function transport:dispose() end
    local updater = Updater.new({
      installed = "0.1.0",
      osName = "android",
      http = transport,
      installer = Install,
      allowed = true,
    })
    updater:saveCandidate(candidate)
    updater:activate()
    updater:update(0)
    Assert.equal(updater:snapshot().phase, "quiescing", "the verified package reaches the readiness gate")
    local gated = updater:snapshot().attemptId
    Assert.isTrue(updater:authorize(gated), "the readiness gate hands the package to the session owner")
    updater:update(0)
    local snapshot = updater:snapshot()
    -- A historically committed denial is terminal: the controller must
    -- surface it as an error with retry/Back, never as perpetual
    -- installing with no cancellable path.
    Assert.equal(snapshot.phase, "error", "a committed OS denial settles as an error, not installing")
    Assert.equal(snapshot.cancellable, true, "a terminal denial stays retirable")
    updater:dispose()
    Install.dispose()
  end)
end

return { tests = T }
