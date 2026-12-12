-- Native step and launch bridge: platform authorization maps to the snapshot
-- vocabulary without prompting on startup, stale in-flight results never
-- publish after revocation, launch intents are consumed once, and a pin
-- request is reported as requested rather than installed. Headless: fake
-- love.system walker bindings and a fake post-mapping walker stand in for
-- the packaged native bridge.

local Assert = require("tests.support.Assert")
local FakeCache = require("tests.support.FakeCache")
local SaveFs = require("libs.storage.src.SaveFs")

local T = {}

local SYSTEM_FIELDS = {
  "getOS",
  "walkerStepStatus",
  "requestWalkerStepPermission",
  "beginWalkerStepQuery",
  "pollWalkerStepQuery",
  "takeWalkerLaunch",
  "canPinWalkerShortcut",
  "requestPinWalkerShortcut",
  "setWalkerShortcutEnabled",
}

local function nativeWalkerModule()
  local ok, module = pcall(require, "app.src.pokewalker.NativeWalker")
  Assert.isTrue(
    ok,
    "the native walker adapter must map platform results without a desktop crash: " .. tostring(module)
  )
  return module
end

local function newNativeWalker()
  local module = nativeWalkerModule()
  if type(module.new) == "function" then
    return module.new()
  end
  return module
end

local function pinStatus(result)
  if type(result) == "string" then
    return result
  end
  if type(result) == "table" then
    return result.status
  end
  return nil
end

local function withSystem(spec, fn)
  local saved = {}
  for _, field in ipairs(SYSTEM_FIELDS) do
    saved[field] = love.system[field]
  end
  local calls = { requestPermission = 0, beginQuery = 0, pinRequest = 0 }
  local launches = {}
  for _, intent in ipairs(spec.launches or {}) do
    launches[#launches + 1] = intent
  end
  love.system.getOS = function()
    return spec.os or "Android"
  end
  if spec.bridge ~= false then
    love.system.walkerStepStatus = function()
      return { status = spec.nativeStatus or "authorized" }
    end
    love.system.requestWalkerStepPermission = function()
      calls.requestPermission = calls.requestPermission + 1
      return { status = spec.grantStatus or "authorized" }
    end
    love.system.beginWalkerStepQuery = function()
      calls.beginQuery = calls.beginQuery + 1
      return true
    end
    love.system.pollWalkerStepQuery = function()
      return spec.pollResponse
    end
    love.system.takeWalkerLaunch = function()
      return table.remove(launches, 1)
    end
    love.system.canPinWalkerShortcut = function()
      return spec.canPin == true
    end
    love.system.requestPinWalkerShortcut = function()
      calls.pinRequest = calls.pinRequest + 1
      return spec.pinResult or { status = "requested" }
    end
    love.system.setWalkerShortcutEnabled = function() end
  else
    love.system.walkerStepStatus = nil
    love.system.requestWalkerStepPermission = nil
    love.system.beginWalkerStepQuery = nil
    love.system.pollWalkerStepQuery = nil
    love.system.takeWalkerLaunch = nil
    love.system.canPinWalkerShortcut = nil
    love.system.requestPinWalkerShortcut = nil
    love.system.setWalkerShortcutEnabled = nil
  end
  local ok, err = pcall(fn, calls)
  for field, value in pairs(saved) do
    love.system[field] = value
  end
  if not ok then
    error(err, 0)
  end
end

function T.missing_native_bridge_is_unavailable_without_crashing()
  withSystem({ bridge = false }, function()
    local walker = newNativeWalker()
    Assert.equal(walker:status(), "unavailable", "an absent bridge reports unavailable, never ready")
    Assert.isNil(walker:takeWalkerLaunch(), "an absent bridge delivers no launch intent")
    Assert.isFalse(walker:canPinWalkerShortcut(), "an absent bridge cannot pin a shortcut")
    Assert.equal(pinStatus(walker:requestPinWalkerShortcut()), "unsupported", "an absent bridge cannot request a pin")
    Assert.isNil(walker:pollQuery(), "an absent bridge has no query result to publish")
  end)
  withSystem({ nativeStatus = "bogus" }, function()
    local walker = newNativeWalker()
    Assert.equal(walker:status(), "error", "an unknown native authorization is a diagnosed error, not a guess")
  end)
end

function T.platform_authorization_maps_to_the_snapshot_vocabulary()
  local expectations = {
    authorized = "ready",
    not_determined = "permission_required",
    denied = "denied",
    unavailable = "unavailable",
  }
  for raw, mapped in pairs(expectations) do
    withSystem({ nativeStatus = raw }, function()
      Assert.equal(newNativeWalker():status(), mapped, "platform authorization " .. raw .. " maps truthfully")
    end)
  end
end

function T.launch_intent_is_consumed_once_and_other_routes_are_ignored()
  withSystem({ launches = { { kind = "pokewalker" } } }, function()
    local walker = newNativeWalker()
    local intent = walker:takeWalkerLaunch()
    Assert.notNil(intent, "a delivered activation reaches the app exactly once")
    Assert.equal(intent.kind, "pokewalker", "the delivered intent carries only the fixed walker route")
    Assert.isNil(walker:takeWalkerLaunch(), "the same activation is never delivered twice")
  end)
  withSystem({ launches = { { kind = "other" }, { kind = "pokewalker" } } }, function()
    local walker = newNativeWalker()
    Assert.isNil(walker:takeWalkerLaunch(), "unrelated routes are not walker activations")
    local intent = walker:takeWalkerLaunch()
    Assert.notNil(intent, "the walker activation behind another route still arrives")
    Assert.equal(intent.kind, "pokewalker")
  end)
  withSystem({ launches = { { kind = 42 }, "malformed" } }, function()
    local walker = newNativeWalker()
    Assert.isNil(walker:takeWalkerLaunch(), "a malformed intent is ignored, never routed")
    Assert.isNil(walker:takeWalkerLaunch(), "a malformed intent is ignored, never routed")
  end)
end

function T.pin_request_is_reported_as_requested_without_claiming_installation()
  withSystem({ canPin = true, pinResult = { status = "requested" } }, function()
    local walker = newNativeWalker()
    Assert.isTrue(walker:canPinWalkerShortcut(), "a capable launcher reports it can pin")
    local result = pinStatus(walker:requestPinWalkerShortcut())
    Assert.equal(result, "requested", "asking the launcher is reported as requested")
    Assert.isTrue(result ~= "installed", "a pin request never claims the shortcut was installed")
  end)
  withSystem({ canPin = false }, function()
    local walker = newNativeWalker()
    Assert.isFalse(walker:canPinWalkerShortcut())
    Assert.equal(pinStatus(walker:requestPinWalkerShortcut()), "unsupported", "an incapable launcher reports unsupported")
  end)
  withSystem({ canPin = true, pinResult = { status = "error", error = "launcher refused" } }, function()
    Assert.equal(pinStatus(newNativeWalker():requestPinWalkerShortcut()), "error", "a refused pin request is an error")
  end)
end

-- Post-mapping fake walker injected into the step source: its reported count
-- is the cumulative OS aggregate scripted by the test; permission changes
-- take effect immediately.
local function fakeWalker()
  local calls = { status = 0, requestPermission = 0, beginQuery = 0, pollQuery = 0 }
  local walker = { calls = calls, authorization = "permission_required", count = 0 }
  local pending = nil
  function walker:status()
    calls.status = calls.status + 1
    return self.authorization
  end
  function walker:requestPermission()
    calls.requestPermission = calls.requestPermission + 1
    return self.authorization
  end
  function walker:beginQuery(requestId, startMs, endMs)
    calls.beginQuery = calls.beginQuery + 1
    pending = {
      requestId = requestId,
      startMs = startMs,
      endMs = endMs,
      status = "ok",
      count = self.count,
    }
    return true
  end
  function walker:pollQuery()
    calls.pollQuery = calls.pollQuery + 1
    local response = pending
    pending = nil
    return response
  end
  function walker:hasPending()
    return pending ~= nil
  end
  return walker
end

local function settle(source, walker)
  source:refresh()
  for _ = 1, 256 do
    source:update()
    if not walker:hasPending() then
      break
    end
  end
  source:update()
end

function T.step_source_never_prompts_on_startup_and_ignores_results_after_revocation()
  local ok, StepSource = pcall(require, "app.src.pokewalker.StepSource")
  Assert.isTrue(
    ok,
    "the installation step source must track permission without prompting: " .. tostring(StepSource)
  )
  local walker = fakeWalker()
  local source = StepSource.new({
    storage = SaveFs.global(FakeCache.new()),
    nativeWalker = walker,
    simulated = false,
    now = function()
      return 1704110400
    end,
  })

  local initial = source:snapshot()
  Assert.equal(initial.status, "permission_required", "an undecided platform reports permission_required")
  Assert.isNil(initial.total, "no stream exists before explicit opt-in")
  source:update()
  source:update()
  Assert.equal(walker.calls.requestPermission, 0, "ordinary startup and ticks never prompt for permission")
  Assert.equal(walker.calls.beginQuery, 0, "no historical query runs before authorization")

  walker.authorization = "ready"
  walker.count = 60
  source:requestPermission()
  Assert.isTrue(walker.calls.requestPermission >= 1, "explicit opt-in asks the platform exactly when requested")
  settle(source, walker)
  Assert.equal(source:snapshot().status, "ready", "a granted source reports ready after a successful sample")
  Assert.equal(source:snapshot().total, 60, "the granted sample credits its count")
  local streamId = source:snapshot().streamId
  Assert.notNil(streamId, "opt-in issues the durable stream identity")

  walker.count = 90
  source:refresh()
  Assert.isTrue(walker:hasPending(), "setup holds a query in flight")
  walker.authorization = "denied"
  source:update()
  source:update()
  Assert.equal(source:snapshot().total, 60, "a response completing after revocation is stale and never publishes")
  Assert.equal(source:snapshot().status, "denied", "revocation is reported truthfully")
  Assert.equal(source:snapshot().streamId, streamId, "revocation keeps the durable stream identity")

  walker.authorization = "ready"
  walker.count = 90
  source:requestPermission()
  settle(source, walker)
  Assert.equal(source:snapshot().total, 90, "re-granting permission resumes crediting from the preserved total")
  Assert.equal(source:snapshot().status, "ready")
  source:close()
end

function T.malformed_native_query_envelopes_become_diagnosed_errors()
  withSystem({ pollResponse = { requestId = "7", startMs = 1000, endMs = 2000, status = "ok", count = 12 } }, function()
    local response = newNativeWalker():pollQuery()
    Assert.notNil(response, "a well-formed envelope polls through")
    Assert.equal(response.status, "ok")
    Assert.equal(response.count, 12, "the integer count survives normalization")
    Assert.equal(response.startMs, 1000)
    Assert.equal(response.endMs, 2000)
  end)
  withSystem({ pollResponse = { requestId = "7", startMs = 1000, endMs = 2000, status = "ok", count = 12.5 } }, function()
    local response = newNativeWalker():pollQuery()
    Assert.equal(response.status, "error", "a fractional native count is a diagnosed error, not a rounded guess")
  end)
  withSystem({ pollResponse = { status = "ok", count = 12 } }, function()
    local response = newNativeWalker():pollQuery()
    Assert.equal(response.status, "error", "an envelope without its request identity never polls through as a result")
  end)
  withSystem({ pollResponse = "garbage" }, function()
    local response = newNativeWalker():pollQuery()
    Assert.equal(response.status, "error", "a non-table envelope is a diagnosed error")
  end)
end

function T.desktop_hosts_ignore_even_present_bridge_functions()
  withSystem({ os = "Linux" }, function()
    local walker = newNativeWalker()
    Assert.equal(walker:status(), "unavailable", "desktop hosts have no production step provider")
    Assert.equal(walker:requestPermission(), "unavailable", "desktop hosts never prompt for step permission")
    Assert.isFalse(walker:beginQuery("1", 0, 1000), "desktop hosts never start a native query")
  end)
end

return { tests = T }
