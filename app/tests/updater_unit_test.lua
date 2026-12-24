-- Focused unit coverage for the release selector, the manual platform
-- dispatch, and the update controller edges. ROM-free and synthetic: no
-- network, no real GitHub, no downloaded bytes.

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

local function windowsRow(version, options)
  options = options or {}
  local name = "portemon-nitro-" .. version .. "-windows-x86_64.zip"
  local digest = options.digest
  if digest == nil and options.digestless ~= true then
    digest = "sha256:" .. string.rep("a", 64)
  end
  return {
    tag_name = "v" .. version,
    draft = options.draft == true,
    prerelease = options.prerelease == true,
    html_url = RELEASE_HOST .. "/releases/tag/v" .. version,
    assets = {
      {
        name = name,
        state = "uploaded",
        size = options.size or 1024,
        digest = digest,
        browser_download_url = RELEASE_HOST .. "/releases/download/v" .. version .. "/" .. name,
      },
    },
  }
end

function T.strict_precedence_orders_numeric_identifiers_and_ignores_build_metadata()
  local Release = tryRequire("app.src.launcher.update.Release")
  Assert.notNil(Release, "the release selector is missing")
  Assert.equal(Release.compare("1.0.0-alpha.2", "1.0.0-alpha.10"), -1, "numeric identifiers compare numerically")
  Assert.equal(Release.compare("1.0.0-alpha.10", "1.0.0-alpha.2"), 1)
  Assert.equal(Release.compare("1.0.0", "1.0.0-alpha.99"), 1, "a final release outranks its prereleases")
  Assert.equal(Release.compare("1.0.0-alpha", "1.0.0"), -1)
  Assert.equal(Release.compare("1.0.0-alpha.1", "1.0.0-alpha"), 1, "a longer prerelease outranks its prefix")
  Assert.equal(Release.compare("1.0.0-1", "1.0.0-alpha"), -1, "numeric identifiers rank below nonnumeric ones")
  Assert.equal(Release.compare("1.0.0+b1", "1.0.0+b2"), 0, "build metadata never orders versions")
  Assert.equal(Release.compare("1.0.0", "1.0.0+anything"), 0)
  Assert.equal(Release.compare("9.9.9", "10.0.0"), -1, "longer digit runs outrank shorter ones without floats")
  Assert.equal(Release.compare("1.0.0", "1.0.0"), 0)
  Assert.isNil(Release.compare("1.0.0-alpha.01", "1.0.0"), "leading-zero numerics are invalid")
  Assert.isNil(Release.compare("1.0", "1.0.0"), "a missing core field is invalid")
  Assert.isNil(Release.compare("v1.0.0", "1.0.0"), "the tag prefix never reaches the comparator")
  Assert.isNil(Release.compare("1.0.0-", "1.0.0"), "an empty prerelease is invalid")
end

function T.page_decoding_rejects_non_array_trailing_text_and_oversize_bodies()
  local Release = tryRequire("app.src.launcher.update.Release")
  Assert.notNil(Release, "the release selector is missing")
  local rows, failure = Release.decodePage('[{"tag_name":"v1.0.0"}]')
  Assert.isNil(failure)
  Assert.equal(#rows, 1)
  Assert.equal(rows[1].tag_name, "v1.0.0")
  Assert.isNil(Release.decodePage('{"tag_name":"v1.0.0"}'), "a release object is not a release list")
  Assert.isNil(Release.decodePage("[] trailing"), "trailing text is not a clean page")
  Assert.isNil(Release.decodePage(""), "an empty body is not a page")
  Assert.isNil(Release.decodePage(42), "a non-string body is not a page")
  Assert.isNil(Release.decodePage("[]", 1), "a page larger than the caller bound is not a page")
end

function T.asset_mapping_uses_exact_platform_suffixes()
  local Release = tryRequire("app.src.launcher.update.Release")
  Assert.notNil(Release, "the release selector is missing")
  Assert.equal(Release.assetName("0.1.0", "windows"), "portemon-nitro-0.1.0-windows-x86_64.zip")
  Assert.equal(Release.assetName("0.1.0", "linux"), "portemon-nitro-0.1.0-linux-x86_64.AppImage")
  Assert.equal(Release.assetName("0.1.0", "android"), "portemon-nitro-0.1.0-android.apk")
  Assert.equal(Release.assetName("0.1.0", "macos"), "portemon-nitro-0.1.0-macos-universal.zip")
  Assert.equal(Release.assetName("0.1.0", "ios"), "portemon-nitro-0.1.0-ios-arm64.ipa")
  Assert.isNil(Release.assetName("0.1.0", "plan9"), "unknown hosts have no package")
end

function T.candidate_selection_keeps_only_exact_matching_platform_assets()
  local Release = tryRequire("app.src.launcher.update.Release")
  Assert.notNil(Release, "the release selector is missing")
  local good = windowsRow("0.1.0")
  local candidate = Release.select("0.1.0-alpha.9", "windows", { good })
  Assert.notNil(candidate, "an exact platform asset is a candidate")
  Assert.equal(candidate.assetUrl, good.assets[1].browser_download_url)
  Assert.equal(candidate.size, 1024)
  Assert.equal(#candidate.version, #"0.1.0")

  local wrongUrl = windowsRow("0.2.0")
  wrongUrl.assets[1].browser_download_url = RELEASE_HOST .. "/releases/download/v0.2.0/other.zip"
  Assert.isNil(
    Release.select("0.1.0", "windows", { wrongUrl }),
    "a download link that does not name the platform asset is unusable"
  )

  local wrongHost = windowsRow("0.2.0")
  wrongHost.assets[1].browser_download_url = "https://example.com/releases/download/v0.2.0/" .. wrongHost.assets[1].name
  Assert.isNil(Release.select("0.1.0", "windows", { wrongHost }), "an off-repo download link is unusable")

  local malformedDigest = windowsRow("0.2.0", { digest = "sha256:zzz" })
  local manual = Release.select("0.1.0", "windows", { malformedDigest })
  Assert.notNil(manual, "a malformed digest still shows the release for manual reinstall")
  Assert.isNil(manual.sha256)

  local badSize = windowsRow("0.2.0", { size = -4 })
  Assert.isNil(Release.select("0.1.0", "windows", { badSize }), "a non-positive size is unusable")

  local draft = windowsRow("0.2.0", { draft = true })
  Assert.isNil(Release.select("0.1.0", "windows", { draft }), "drafts never surface")

  Assert.isNil(Release.select("dev", "windows", { good }), "a source checkout version is never a comparison base")
  Assert.isNil(Release.select("0.1.0", "plan9", { good }), "unknown hosts have no candidate")

  local runtimeOnly = {
    tag_name = "runtime-v1",
    draft = false,
    prerelease = true,
    html_url = RELEASE_HOST .. "/releases/tag/runtime-v1",
    assets = {
      {
        name = "runtime-windows-x86_64.tar.gz",
        state = "uploaded",
        size = 1024,
        digest = "sha256:" .. string.rep("b", 64),
        browser_download_url = RELEASE_HOST .. "/releases/download/runtime-v1/runtime-windows-x86_64.tar.gz",
      },
      {
        name = "runtime-linux-x86_64.tar.gz",
        state = "uploaded",
        size = 1024,
        digest = "sha256:" .. string.rep("b", 64),
        browser_download_url = RELEASE_HOST .. "/releases/download/runtime-v1/runtime-linux-x86_64.tar.gz",
      },
      {
        name = "canonical.tsv",
        state = "uploaded",
        size = 512,
        digest = "sha256:" .. string.rep("b", 64),
        browser_download_url = RELEASE_HOST .. "/releases/download/runtime-v1/canonical.tsv",
      },
    },
  }
  Assert.isNil(
    Release.select("0.1.0", "windows", { runtimeOnly }),
    "a native runtime release is never a product update"
  )
  Assert.isNil(
    Release.select("0.1.0", "linux", { runtimeOnly }),
    "a native runtime release is never a product update on any platform"
  )
  local besideRuntime = Release.select("0.1.0-alpha.9", "windows", { runtimeOnly, good })
  Assert.notNil(besideRuntime, "a product release beside a runtime release stays selectable")
  Assert.equal(besideRuntime.version, "0.1.0")
  Assert.equal(besideRuntime.assetUrl, good.assets[1].browser_download_url)

  local sameBuildA = windowsRow("0.3.0")
  local sameBuildB = windowsRow("0.3.0")
  sameBuildB.tag_name = "v0.3.0+other"
  sameBuildB.html_url = RELEASE_HOST .. "/releases/tag/v0.3.0+other"
  local renamed = "portemon-nitro-0.3.0+other-windows-x86_64.zip"
  sameBuildB.assets[1].name = renamed
  sameBuildB.assets[1].browser_download_url = RELEASE_HOST .. "/releases/download/v0.3.0+other/" .. renamed
  Assert.isNil(
    Release.select("0.1.0", "windows", { sameBuildA, sameBuildB }),
    "equal precedence with distinct version tags stays manual"
  )
end

local function fakeTransport(script)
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

local function fakeInstaller(mode)
  local installer = { modeName = mode or "manual", starts = {}, openUrls = {}, openResult = true }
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

local function candidateFor(version)
  return {
    version = version,
    releaseUrl = RELEASE_HOST .. "/releases/tag/v" .. version,
    assetName = "portemon-nitro-" .. version .. "-windows-x86_64.zip",
    assetUrl = RELEASE_HOST
      .. "/releases/download/v"
      .. version
      .. "/portemon-nitro-"
      .. version
      .. "-windows-x86_64.zip",
    size = 1024,
    sha256 = string.rep("c", 64),
  }
end

function T.operation_lifecycle_rejects_stale_authorization_and_repeated_handoff()
  local Updater = tryRequire("app.src.launcher.update.Updater")
  Assert.notNil(Updater, "the update controller is missing")
  local transport = fakeTransport({
    { state = "working", bytes = 512 },
    { state = "done", bytes = 1024, sha256 = string.rep("c", 64) },
  })
  local installer = fakeInstaller("automatic")
  local updater = Updater.new({
    installed = "0.1.0-alpha.9",
    osName = "windows",
    http = transport,
    installer = installer,
    allowed = true,
  })
  updater:saveCandidate(candidateFor("0.1.0-alpha.10"))
  updater:activate()
  updater:update(1 / 60)
  updater:update(1 / 60)
  local snapshot = updater:snapshot()
  Assert.equal(snapshot.phase, "quiescing")
  updater:authorize("not-the-attempt")
  Assert.equal(#installer.starts, 0, "a foreign readiness claim never hands anything off")
  Assert.equal(updater:snapshot().phase, "quiescing")
  updater:authorize(snapshot.attemptId)
  updater:authorize(snapshot.attemptId)
  Assert.equal(#installer.starts, 1, "readiness hands the verified package off exactly once")
  updater:cancel()
  updater:update(1 / 60)
  Assert.equal(#installer.starts, 1, "cancelling after handoff never mints a second handoff")
  updater:dispose()
end

function T.check_stays_quiet_without_a_candidate_and_never_retries()
  local Updater = tryRequire("app.src.launcher.update.Updater")
  Assert.notNil(Updater, "the update controller is missing")
  local transport = fakeTransport({ { state = "error", message = "offline" } })
  local updater = Updater.new({
    installed = "0.1.0-alpha.9",
    osName = "windows",
    http = transport,
    installer = fakeInstaller(),
    allowed = true,
  })
  updater:check()
  for _ = 1, 3 do
    updater:update(1 / 60)
  end
  Assert.equal(updater:snapshot().phase, "idle", "a failed check stays quiet")
  updater:check()
  updater:update(1 / 60)
  Assert.equal(transport.starts, 1, "a failed check never retries on its own")
  updater:dispose()
end

function T.installer_dispatch_stays_manual_until_a_backend_lands()
  local Install = tryRequire("app.src.launcher.update.Install")
  Assert.notNil(Install, "the platform dispatch is missing")
  for _, osName in ipairs({ "windows", "linux", "android", "macos", "ios" }) do
    Assert.equal(Install.mode(osName), "manual", osName .. " has no automatic backend at this commit")
  end
  local system = love.system
  local original = system.openURL
  local opened = {}
  system.openURL = function(url)
    opened[#opened + 1] = url
    return true
  end
  local ok, openedOk = pcall(function()
    return Install.openRelease({
      version = "0.1.0-alpha.10",
      releaseUrl = RELEASE_HOST .. "/releases/tag/v0.1.0-alpha.10",
    })
  end)
  system.openURL = original
  Assert.isTrue(ok, "opening the exact release page never throws")
  Assert.isTrue(openedOk, "opening the exact release page succeeds")
  Assert.deepEqual(opened, { RELEASE_HOST .. "/releases/tag/v0.1.0-alpha.10" })
end

return { tests = T }
