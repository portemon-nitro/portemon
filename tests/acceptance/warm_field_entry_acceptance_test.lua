-- Warm first entry after a production fresh import: raw ROM import drives
-- the mandatory first-play preparation before the Main Menu, and the
-- first New Game after that preparation is the measured warm pass. The
-- Oak-handoff to usable-bedroom interval is timed from the Oak -> FieldState
-- ownership transfer (before the first final handoff work) and ends only at
-- an acknowledged, unlocked, controllable bedroom. It must complete in
-- under 2.0 seconds with no whole-corpus milestone demand and no
-- whole-family map enumeration. A deterministic regression proves the timer
-- includes pre-runtime readiness delay. Boots
-- the real application with the real cache service and records demand
-- through pass-through recorders.

local Assert = require("tests.support.Assert")
local App = require("app.src.App")
local FieldState = require("game.hgss.src.field.FieldState")
local PreparedFieldEntry = require("game.hgss.src.field.PreparedFieldEntry")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local GameSaveStore = require("libs.hgss.src.save.GameSaveStore")
local SaveFs = require("libs.storage.src.SaveFs")
local OakIntroComposition = require("game.hgss.src.newgame.OakIntroComposition")
local FieldMapLoader = require("libs.hgss.src.world.FieldMapLoader")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local ProducerFingerprint = require("romdump.src.ProducerFingerprint")
local DerivedAssetProvisioner = require("app.src.DerivedAssetProvisioner")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = { "bootstrap" },
    tags = { "product", "opening", "warm-entry" },
    fullCorpus = true,
  },
  tests = {},
}

local JOYSTICK = {
  getID = function()
    return 1
  end,
}

local HOUSE_2F = "MAP_NEW_BARK_PLAYER_HOUSE_2F"

-- The warm contract: Oak handoff to usable bedroom frame, seconds.
local WARM_ENTRY_BUDGET_SECONDS = 2.0
-- Demand fan-out bound for one warm entry: the destination full/logical
-- closure, footprint neighbors, and one level of warp exits. Whole-corpus
-- enumeration would enroll hundreds of map ids; this bound admits the
-- bounded closure with margin while failing any family-wide walk.
local WARM_ENTRY_DISTINCT_MAP_BOUND = 12

-- Test-local clock indirection: every handoff measurement reads
-- testClock.now(). It delegates to the wall clock by default; the
-- deterministic timing regression swaps in a manual clock. Production is
-- never touched.
local testClock = {
  now = function()
    return love.timer.getTime()
  end,
}
local wallNow = testClock.now

local function isolatedBackend(namespace)
  local fs = love.filesystem
  local function map(path)
    return namespace .. "/" .. path:gsub("^saves/", "")
  end
  return {
    write = function(_, path, data)
      return fs.write(map(path), data)
    end,
    read = function(_, path)
      return fs.read(map(path))
    end,
    getInfo = function(_, path)
      return fs.getInfo(map(path))
    end,
    createDirectory = function(_, path)
      return fs.createDirectory(map(path))
    end,
    remove = function(_, path)
      return fs.remove(map(path))
    end,
    replace = function(_, source, destination)
      return os.rename(fs.getSaveDirectory() .. "/" .. map(source), fs.getSaveDirectory() .. "/" .. map(destination))
    end,
  }
end

local function clearCheckpoints(saveStore)
  for _, entry in ipairs(saveStore:listMetadata()) do
    saveStore:delete(entry.saveId)
  end
end

local function press(button)
  App.gamepadpressed(JOYSTICK, button)
  App.gamepadreleased(JOYSTICK, button)
end

local function tick(frames)
  for _ = 1, frames do
    App.update(1 / 60)
  end
end

-- A pass-through recorder around the real provisioner host: every demand is
-- logged with its urgency and then served by the real controller, so the
-- recorded trace proves which closures production actually enrolled.
local function recordingHost(realHost, trace)
  local recorded = {}
  for key, value in pairs(realHost) do
    if type(value) == "function" then
      recorded[key] = function(...)
        local arguments = { ... }
        trace.calls[#trace.calls + 1] = { op = key, arguments = arguments, ts = testClock.now() }
        return value(...)
      end
    else
      recorded[key] = value
    end
  end
  return recorded
end

-- Demand-timing boundary used by the later-New-Game ordering tests: every
-- provisioner demand and every loader location demand carries the test
-- clock timestamp taken at the call, so assertions can split the trace at
-- the Oak -> FieldState ownership-transfer timestamp.
local function callsBefore(calls, handoffTime)
  local earlier = {}
  for _, call in ipairs(calls) do
    if call.ts ~= nil and call.ts < handoffTime then
      earlier[#earlier + 1] = call
    end
  end
  return earlier
end

local function nearBedroomEnrollments(locationCalls, handoffTime)
  local matching = {}
  for _, entry in ipairs(callsBefore(locationCalls, handoffTime)) do
    if entry.urgency == "near" and entry.symbol == HOUSE_2F then
      matching[#matching + 1] = entry
    end
  end
  return matching
end

local handoffPhases = {
  final_dialogue = true,
  final_fade_out = true,
  final_full_art_fade_in = true,
  final_full_art_hold = true,
  shrink_animation = true,
  shrink_handoff_cover = true,
  handoff_black = true,
}

-- Observes the Oak -> FieldState ownership transfer without answering
-- readiness differently: wraps FieldState.new, latches the first field
-- construction with a testClock timestamp taken before the constructor does
-- any handoff work, then delegates to production. Every construction is
-- counted so a double handoff cannot pass the single-entry assertion;
-- production no longer routes the Oak handoff through
-- FieldPreparationState, so watching that state would observe a route the
-- game never takes. The user-observed handoff intent is earlier: the first
-- required-urgency PreparedFieldEntry poll from the final black cover (see
-- installCommonStubs), which precedes this construction while the cover
-- stays presented. Timing assertions must anchor at that intent timestamp,
-- not here.
local function watchHandoff(onHandoff)
  local originalNew = FieldState.new
  local handoff = { count = 0, ts = nil }
  FieldState.new = function(game, fieldOptions)
    handoff.count = handoff.count + 1
    if handoff.ts == nil then
      handoff.ts = testClock.now()
      if onHandoff ~= nil then
        onHandoff(handoff.count)
      end
    end
    return originalNew(game, fieldOptions)
  end
  handoff.restore = function()
    FieldState.new = originalNew
  end
  return handoff
end

-- Drives the Oak intro from the installed Main Menu with genuine frames:
-- every update is followed by a draw so cover frames are actually
-- presented while pending (the handoff cover must stay visible during the
-- readiness wait) and the later FieldState draw can acknowledge the
-- destination through its real owner. With exitOnHandoff the driver
-- returns as soon as the field constructs; otherwise it drives until the
-- live runtime exists. Wall-clock update/draw durations accumulate into
-- context.maxUpdateMs/maxDrawMs for the performance run.
local function driveOak(handoff, exitOnHandoff, context)
  local interactive = {
    greeting = true,
    oak_welcome = true,
    oak_world_inhabited = true,
    oak_live_alongside = true,
    oak_tell_about_yourself = true,
    gender_question = true,
    gender_select = true,
    gender_confirm = true,
    name_prompt = true,
    name_confirm = true,
    final_dialogue = true,
  }
  local deadline = love.timer.getTime() + 900
  while love.timer.getTime() < deadline do
    Assert.notNil(App.state and App.state.state, "Oak must remain active until the profile is finalized")
    if exitOnHandoff and handoff.count >= 1 then
      return
    end
    if App.state.state.runtime ~= nil then
      return
    end
    local current = assert(App.state and App.state.state, "Oak must remain active until the profile is finalized")
    if current.runtime ~= nil then
      return
    end
    local view = current.view and current:view() or nil
    local updateStart = love.timer.getTime()
    if view == nil then
      tick(1)
    elseif view.phase == "name_edit" then
      App.textinput("GOLD")
      App.keypressed("left")
      App.keypressed("up")
      App.keypressed("return")
    elseif interactive[view.phase] then
      press("a")
    else
      tick(1)
    end
    if context ~= nil then
      local updateMs = (love.timer.getTime() - updateStart) * 1000
      context.maxUpdateMs = math.max(context.maxUpdateMs or 0, updateMs)
    end
    local drawStart = love.timer.getTime()
    App.draw()
    if context ~= nil then
      local drawMs = (love.timer.getTime() - drawStart) * 1000
      context.maxDrawMs = math.max(context.maxDrawMs or 0, drawMs)
    end
  end
  error("Oak did not reach the opening field")
end

local function waitForMenu(deadlineSeconds)
  local deadline = love.timer.getTime() + (deadlineSeconds or 120)
  while love.timer.getTime() < deadline do
    local menu = App.state
    local view = menu and menu.view and menu:view() or nil
    if view ~= nil and view.kind == "main_menu" then
      return
    end
    App.update(1 / 60)
  end
  error("the Main Menu did not install")
end

local function menuInstalled()
  local menu = App.state
  local view = menu and menu.view and menu:view() or nil
  return view ~= nil and view.kind == "main_menu"
end

local function waitForRuntime()
  local deadline = love.timer.getTime() + 600
  while love.timer.getTime() < deadline do
    local state = App.state and App.state.state or nil
    if state ~= nil and state.runtime ~= nil then
      return state.runtime
    end
    tick(1)
  end
  error("New Game must enter the real field")
end

-- Settles the transferred field to the usable-bedroom end condition:
-- House 2F active, no runtime error, destination presentation acknowledged
-- by the real draw owner, map-entry initialization done, explicit lock
-- released, and the covered-entry reveal finished. Each stage asserts it
-- was actually reached instead of merely exhausting its loop. Real updates
-- and draws drive every stage: the test never acknowledges presentation
-- itself, so a broken draw owner or an incomplete world cannot pass.
-- Returns the testClock end timestamp.
local function settleBedroom()
  local runtime = waitForRuntime()
  for _ = 1, 240 do
    tick(1)
    App.draw()
    if runtime.runtimeMap.mapSymbol == HOUSE_2F then
      break
    end
  end
  Assert.equal(runtime.runtimeMap.mapSymbol, HOUSE_2F, "the opening must land in Player's House 2F")
  Assert.isNil(runtime.errorText)
  -- The real FieldState draw acknowledges the destination once the world
  -- presents (see FieldState:draw -> acknowledgeDestinationPresentation).
  -- Poll for the map-entry controller leaving its presentation gate via
  -- genuine frames instead of acknowledging from the test.
  local presented = false
  for _ = 1, 480 do
    tick(1)
    App.draw()
    local stage = runtime.session.mapEntryStage
    if stage == nil or stage ~= "await_presentation" then
      presented = true
      break
    end
    if runtime.errorText ~= nil then
      break
    end
  end
  Assert.isTrue(presented, "the bedroom destination must present through real draws")
  local unlocked = false
  for _ = 1, 480 do
    if runtime.session.mapEntryStage == nil and not runtime.scripts.scheduler:explicitPlayerLocked() then
      -- One more genuine presented frame after control unlocks: an
      -- acknowledged-but-never-drawn bedroom cannot pass.
      tick(1)
      App.draw()
      if runtime.session.mapEntryStage == nil and not runtime.scripts.scheduler:explicitPlayerLocked() then
        unlocked = true
        break
      end
    end
    tick(1)
    App.draw()
  end
  Assert.isTrue(unlocked, "the bedroom must reach controllable state with map entry done and no explicit lock")
  Assert.isNil(runtime.errorText, "the bedroom entry must complete without a readiness failure")
  return testClock.now()
end

local function callsFor(calls, op, first, urgency)
  local matching = {}
  for _, call in ipairs(calls) do
    if
      call.op == op
      and (first == nil or call.arguments[1] == first)
      and (urgency == nil or call.arguments[2] == urgency)
    then
      matching[#matching + 1] = call
    end
  end
  return matching
end

local function distinctRequiredMapIds(calls)
  local seen = {}
  for _, call in ipairs(calls) do
    if (call.op == "requestLogicalField" or call.op == "requestField") and call.arguments[2] == "required" then
      seen[call.arguments[1]] = true
    end
  end
  local count = 0
  for _ in pairs(seen) do
    count = count + 1
  end
  return count
end

local FIRST_PLAY_MILESTONES = {
  "bootstrap",
  "new-game-intro",
  "field-planning",
  "field-runtime",
}

local function installCommonStubs(context, original)
  local oakHost = {
    audioOutput = { audio = context.audio.audio, sound = context.audio.sound },
    clock = {
      nowLocal = function()
        return { year = 2026, month = 8, day = 22, hour = 12, minute = 0, second = 0 }
      end,
    },
    randomU32 = function()
      return 0x12345678
    end,
  }
  rawset(GameSaveStore, "new", function()
    return context.saveStore
  end)
  rawset(OakIntroComposition, "compose", function(options)
    local input = {}
    for key, value in pairs(options) do
      input[key] = value
    end
    for key, value in pairs(oakHost) do
      input[key] = value
    end
    return original.oakCompose(input)
  end)
  rawset(DerivedAssetProvisioner, "gameHost", function(self)
    local host = recordingHost(original.gameHost(self), context.trace)
    return host
  end)
  -- Location-demand tracing for the ordering tests: every metadata-loader
  -- location enrollment is logged with its urgency and timestamp, then
  -- served by production. The recorder forwards every argument
  -- (including the neighbor options table) so Continue urgency cannot be
  -- silently dropped. Pre-handoff "near" entries prove speculative
  -- enrollment; post-handoff "required" entries prove the authoritative
  -- transfer gate still promotes the same closure.
  FieldMapLoader.requestLocation = function(loader, idOrSymbol, fieldX, fieldZ, urgency, options)
    context.locationCalls = context.locationCalls or {}
    context.locationCalls[#context.locationCalls + 1] = {
      symbol = idOrSymbol,
      urgency = urgency,
      options = options,
      ts = testClock.now(),
    }
    return original.locationRequest(loader, idOrSymbol, fieldX, fieldZ, urgency, options)
  end
  -- Handoff-intent timestamp and deterministic delay gate. The first
  -- required-urgency entry poll is the observable handoff intent: Oak holds
  -- the final black cover and polls required only from there (the intro
  -- polls near otherwise). Latch the intent timestamp before delegating so
  -- the measured interval includes the readiness wait that follows; the
  -- delayed test's injected clock advance lands here, not at FieldState.new.
  local innerEntryPoll = PreparedFieldEntry.poll
  local innerFieldNew = FieldState.new
  PreparedFieldEntry.poll = function(entry, urgency, ...)
    if urgency == "required" and context.handoffIntentTs == nil then
      context.handoffIntentTs = testClock.now()
    end
    if context.gateScene and urgency == "required" and (context.requiredPollsHeld or 0) < 3 then
      context.requiredPollsHeld = (context.requiredPollsHeld or 0) + 1
      return false
    end
    return innerEntryPoll(entry, urgency, ...)
  end
  FieldState.new = function(game, fieldOptions)
    context.fieldConstructions = context.fieldConstructions + 1
    local input = {}
    for key, value in pairs(fieldOptions or {}) do
      input[key] = value
    end
    input.audioOutput = { audio = context.audio.audio, sound = context.audio.sound }
    -- Chain onto the installing wrapper (the handoff latch when armed)
    -- instead of the bare original, so readiness observation survives the
    -- audio injection.
    return innerFieldNew(game, input)
  end
  App.opts = {
    test = false,
    actors = false,
    dev = true,
  }
  ProducerFingerprint.appBackend = function()
    return ProducerFingerprint.checkoutBackend(love.filesystem.getSourceBaseDirectory())
  end
end

local function captureOriginals()
  return {
    opts = App.opts,
    state = App.state,
    fieldNew = FieldState.new,
    entryPoll = PreparedFieldEntry.poll,
    storeNew = GameSaveStore.new,
    oakCompose = OakIntroComposition.compose,
    appBackend = ProducerFingerprint.appBackend,
    gameHost = DerivedAssetProvisioner.gameHost,
    provisionerNew = DerivedAssetProvisioner.new,
    locationRequest = FieldMapLoader.requestLocation,
  }
end

local function restoreOriginals(original)
  rawset(GameSaveStore, "new", original.storeNew)
  rawset(OakIntroComposition, "compose", original.oakCompose)
  rawset(DerivedAssetProvisioner, "gameHost", original.gameHost)
  rawset(DerivedAssetProvisioner, "new", original.provisionerNew)
  FieldMapLoader.requestLocation = original.locationRequest
  PreparedFieldEntry.poll = original.entryPoll
  App.setState(nil)
  App.opts = original.opts
  App.state = original.state
  FieldState.new = original.fieldNew
  ProducerFingerprint.appBackend = original.appBackend
  testClock.now = wallNow
end

-- Drives the real production post-extraction import path
-- (App._onImported -> mandatory first-play preparation -> menu) on an
-- isolated save namespace with a sparse derived root, and proves the import
-- gate: the first-play preparation installs before the menu, requests the
-- exact first-play milestone set at required urgency, requests no corpus
-- work, and authorizes no background sweep before the menu installs.
local function driveImportToMenu(context, versionId)
  App.state = nil
  App._onImported(versionId)
  local sawFirstPlay = false
  local deadline = love.timer.getTime() + 1500
  while love.timer.getTime() < deadline do
    local state = App.state
    if state ~= nil and state.kind == "first-play" then
      sawFirstPlay = true
    end
    if menuInstalled() then
      break
    end
    App.update(1 / 60)
  end
  Assert.isTrue(menuInstalled(), "the Main Menu must install after production first-play preparation")
  Assert.isTrue(sawFirstPlay, "a fresh import must enter production first-play preparation before the menu")
  for _, name in ipairs(FIRST_PLAY_MILESTONES) do
    Assert.isTrue(
      #callsFor(context.trace.calls, "requestMilestone", name, "required") >= 1,
      "import preparation must request " .. name .. " at required urgency"
    )
  end
  for _, call in ipairs(context.trace.calls) do
    if call.op == "requestMilestone" then
      Assert.isTrue(
        call.arguments[1] ~= "complete",
        "mandatory import preparation must never request whole-corpus work"
      )
    end
  end
  Assert.isFalse(context.sweepCalls.beforeMenu, "background sweep must not authorize before the menu installs")
  Assert.equal(context.fieldConstructions, 0, "import preparation reserves no game candidate and constructs no field")
end

function T.tests.warm_new_game_entry_reaches_the_bedroom_without_a_corpus_build()
  local namespace = "acceptance/warm-field-entry-import"
  local audio = FakeAudioOutput.new()
  local saveStore = GameSaveStore.new(SaveFs.global(isolatedBackend(namespace)))
  clearCheckpoints(saveStore)
  local context = {
    audio = audio,
    saveStore = saveStore,
    trace = { calls = {} },
    sweepCalls = { beforeMenu = false, total = 0 },
    fieldConstructions = 0,
  }
  local original = captureOriginals()
  local handoff = watchHandoff(nil)
  local ok, err = xpcall(function()
    installCommonStubs(context, original)
    rawset(DerivedAssetProvisioner, "new", function(...)
      local provisioner = original.provisionerNew(...)
      local realWarmup = provisioner.startBackgroundWarmup
      provisioner.startBackgroundWarmup = function(self)
        context.sweepCalls.total = context.sweepCalls.total + 1
        if not menuInstalled() then
          context.sweepCalls.beforeMenu = true
        end
        return realWarmup(self)
      end
      return provisioner
    end)
    local versionId = AcceptanceHarness.defaultVersion()
    -- Phase 1: production fresh-import preparation warms the first-play
    -- closure. This is the only warm-up mechanism for the measured run:
    -- no prior New Game gameplay pass populates this namespace.
    driveImportToMenu(context, versionId)
    -- Phase 2: the first and only New Game gameplay run for this
    -- namespace, measured from the preparation handoff.
    context.trace.calls = {}
    context.fieldConstructions = 0
    waitForMenu()
    press("a")
    driveOak(handoff, true, context)
    Assert.equal(handoff.count, 1, "the handoff observation must fire exactly once per entry")
    -- Observable handoff intent: the first required-urgency entry poll from
    -- the final black cover, which precedes FieldState construction while
    -- the cover stays presented. The interval must include this wait.
    local handoffTime =
      assert(context.handoffIntentTs, "the handoff intent timestamp must precede the first required readiness check")
    Assert.isTrue(
      handoff.ts == nil or handoffTime <= handoff.ts,
      "handoff intent precedes field construction while the cover stays presented"
    )
    local endTime = settleBedroom()
    local entrySeconds = endTime - handoffTime
    Assert.isTrue(
      entrySeconds < WARM_ENTRY_BUDGET_SECONDS,
      "warm Oak handoff to usable bedroom frame must complete in under 2.0 seconds, measured "
        .. string.format("%.2f", entrySeconds)
        .. string.format(" (max update %.1fms, max draw %.1fms)", context.maxUpdateMs or 0, context.maxDrawMs or 0)
    )
    Assert.equal(
      context.fieldConstructions,
      1,
      "the measured pass must be the first and only New Game gameplay run for this namespace"
    )
    -- Only bounded milestones may fire on the warm first game: planning,
    -- runtime, intro, and bootstrap. Polling repeats them while it waits,
    -- so repetition is accepted but anything outside the set fails.
    for _, call in ipairs(context.trace.calls) do
      if call.op == "requestMilestone" then
        local name = call.arguments[1]
        Assert.isTrue(
          name == "field-planning" or name == "field-runtime" or name == "new-game-intro" or name == "bootstrap",
          "no whole-corpus milestone demand may fire on the warm path: " .. tostring(name)
        )
      end
    end
    local distinctMaps = distinctRequiredMapIds(context.trace.calls)
    Assert.isTrue(
      distinctMaps <= WARM_ENTRY_DISTINCT_MAP_BOUND,
      "the warm entry must not enumerate whole map families, saw "
        .. tostring(distinctMaps)
        .. " distinct required map closures"
    )
  end, debug.traceback)
  handoff.restore()
  restoreOriginals(original)
  if not ok then
    error(err, 0)
  end
end

-- Deterministic timing-boundary regression: a test-local manual clock and
-- an injected readiness delay D prove the measured interval starts at handoff
-- intent (the first required-urgency entry poll from the final black cover),
-- not at FieldState construction. The manual clock advances by D at the
-- construction latch; the intent timestamp precedes it, so a timer anchored
-- at intent measures D while a post-runtime timer measures ~0. No real
-- sleeping, no production API.
function T.tests.handoff_timer_includes_pre_runtime_readiness_delay()
  local injectedDelay = 120.0
  local manual = { now = 1000.0 }
  testClock.now = function()
    return manual.now
  end
  local namespace = "acceptance/warm-field-entry-timer"
  local audio = FakeAudioOutput.new()
  local saveStore = GameSaveStore.new(SaveFs.global(isolatedBackend(namespace)))
  clearCheckpoints(saveStore)
  local context = {
    audio = audio,
    saveStore = saveStore,
    trace = { calls = {} },
    sweepCalls = { beforeMenu = false, total = 0 },
    fieldConstructions = 0,
  }
  local original = captureOriginals()
  local handoff = watchHandoff(function()
    manual.now = manual.now + injectedDelay
  end)
  local ok, err = xpcall(function()
    installCommonStubs(context, original)
    rawset(DerivedAssetProvisioner, "new", function(...)
      local provisioner = original.provisionerNew(...)
      local realWarmup = provisioner.startBackgroundWarmup
      provisioner.startBackgroundWarmup = function(self)
        context.sweepCalls.total = context.sweepCalls.total + 1
        if not menuInstalled() then
          context.sweepCalls.beforeMenu = true
        end
        return realWarmup(self)
      end
      return provisioner
    end)
    App.state = nil
    -- Reproduce the completed first-play prerequisite independently of
    -- another suite's persisted attestation. The manual clock injection
    -- remains the only pre-runtime delay measured by this regression.
    driveImportToMenu(context, AcceptanceHarness.defaultVersion())
    context.trace.calls = {}
    press("a")
    driveOak(handoff, false, context)
    Assert.equal(handoff.count, 1, "the handoff observation must fire exactly once per entry")
    local handoffTime =
      assert(context.handoffIntentTs, "the handoff intent timestamp must precede the first required readiness check")
    Assert.isTrue(
      handoffTime <= assert(handoff.ts, "construction must follow handoff intent"),
      "a broken timer anchored at construction would start after the injected readiness wait"
    )
    local oldStyleTime = testClock.now()
    local endTime = settleBedroom()
    -- Corrected measurement boundary (handoff intent before the first
    -- required readiness check): it includes the injected pre-runtime
    -- delay by construction.
    local newDuration = endTime - handoffTime
    Assert.isTrue(
      newDuration >= injectedDelay,
      "the handoff timer must include the injected pre-runtime delay, measured " .. string.format("%.2f", newDuration)
    )
    -- The old post-runtime boundary excludes the same delay: keeping the
    -- timer there would fail the bound above, which is the reviewed defect.
    local oldDuration = endTime - oldStyleTime
    Assert.isTrue(
      oldDuration < injectedDelay,
      "the post-runtime timer must exclude the injected pre-runtime delay, measured "
        .. string.format("%.2f", oldDuration)
    )
  end, debug.traceback)
  handoff.restore()
  restoreOriginals(original)
  if not ok then
    error(err, 0)
  end
end

-- Later New Game ordering: after the fresh first-play closure, the Oak
-- intro enrolls field planning, field runtime, and the exact opening
-- bedroom closure at near urgency before handing off to field
-- preparation, which then promotes the same work to required and
-- transfers. Boots the real application, timestamps every demand
-- against the handoff ownership transfer, and keeps the existing warm
-- timing and bounded-sweep contract on the measured pass.
function T.tests.later_new_game_enrolls_opening_closure_during_oak_before_handoff()
  local namespace = "acceptance/warm-field-entry-prewarm"
  local audio = FakeAudioOutput.new()
  local saveStore = GameSaveStore.new(SaveFs.global(isolatedBackend(namespace)))
  clearCheckpoints(saveStore)
  local context = {
    audio = audio,
    saveStore = saveStore,
    trace = { calls = {} },
    sweepCalls = { beforeMenu = false, total = 0 },
    fieldConstructions = 0,
    locationCalls = {},
  }
  local original = captureOriginals()
  local handoff = watchHandoff(nil)
  local ok, err = xpcall(function()
    installCommonStubs(context, original)
    local versionId = AcceptanceHarness.defaultVersion()
    driveImportToMenu(context, versionId)
    context.trace.calls = {}
    context.locationCalls = {}
    waitForMenu()
    press("a")
    driveOak(handoff, true, context)
    Assert.equal(handoff.count, 1, "the handoff observation must fire exactly once per entry")
    local handoffTime =
      assert(context.handoffIntentTs, "the handoff intent timestamp must precede the first required readiness check")
    local early = callsBefore(context.trace.calls, handoffTime)
    Assert.isTrue(
      #callsFor(early, "requestMilestone", "field-planning", "near") >= 1,
      "Oak must enroll field planning at near urgency before handing off to field preparation"
    )
    Assert.isTrue(
      #callsFor(early, "requestMilestone", "field-runtime", "near") >= 1,
      "Oak must keep field runtime enrolled at near urgency before handing off to field preparation"
    )
    Assert.isTrue(
      #nearBedroomEnrollments(context.locationCalls, handoffTime) >= 1,
      "Oak must enroll the exact opening bedroom closure at near urgency before handing off"
    )
    local endTime = settleBedroom()
    local entrySeconds = endTime - handoffTime
    Assert.isTrue(
      entrySeconds < WARM_ENTRY_BUDGET_SECONDS,
      "warm Oak handoff to usable bedroom frame must complete in under 2.0 seconds, measured "
        .. string.format("%.2f", entrySeconds)
    )
    for _, call in ipairs(context.trace.calls) do
      if call.op == "requestMilestone" then
        Assert.isTrue(call.arguments[1] ~= "complete", "the measured pass must never request whole-corpus work")
      end
    end
    local distinctMaps = distinctRequiredMapIds(context.trace.calls)
    Assert.isTrue(
      distinctMaps <= WARM_ENTRY_DISTINCT_MAP_BOUND,
      "the measured pass must not enumerate whole map families, saw "
        .. tostring(distinctMaps)
        .. " distinct required map closures"
    )
  end, debug.traceback)
  handoff.restore()
  restoreOriginals(original)
  if not ok then
    error(err, 0)
  end
end

-- Handoff fallback guard: when the staged bedroom scene stays pending
-- through the final black handoff, Oak keeps presenting its cover and the
-- handoff transfers once the scene preparation completes. The gate holds
-- the prepared entry's first required-urgency polls pending -- a legal
-- during-handoff dependency, since the intro only polls at required
-- urgency from the black handoff -- instead of withholding mandatory
-- pre-Oak planning metadata, which NewGamePreparationState requires before
-- Oak can even be composed and would describe an unreachable route.
function T.tests.pending_scene_preparation_during_handoff_still_transfers_without_freezing()
  local namespace = "acceptance/warm-field-entry-prewarm-delayed"
  local audio = FakeAudioOutput.new()
  local saveStore = GameSaveStore.new(SaveFs.global(isolatedBackend(namespace)))
  clearCheckpoints(saveStore)
  local context = {
    audio = audio,
    saveStore = saveStore,
    trace = { calls = {} },
    sweepCalls = { beforeMenu = false, total = 0 },
    fieldConstructions = 0,
    locationCalls = {},
  }
  local original = captureOriginals()
  local handoff = watchHandoff(nil)
  local ok, err = xpcall(function()
    installCommonStubs(context, original)
    local versionId = AcceptanceHarness.defaultVersion()
    driveImportToMenu(context, versionId)
    context.trace.calls = {}
    context.locationCalls = {}
    context.gateScene = true
    context.requiredPollsHeld = 0
    waitForMenu()
    press("a")
    driveOak(handoff, true, context)
    Assert.equal(handoff.count, 1, "Oak must complete and transfer despite the held scene preparation")
    Assert.equal(context.requiredPollsHeld, 3, "the injected handoff delay must have engaged before the transfer")
    -- The intent timestamp precedes the held readiness wait, so the
    -- interval proves the cover stayed presented through the delay instead
    -- of freezing: driveOak drew genuine frames on every update above.
    local handoffTime =
      assert(context.handoffIntentTs, "the handoff intent timestamp must precede the held readiness wait")
    local endTime = settleBedroom()
    local entrySeconds = endTime - handoffTime
    Assert.isTrue(
      entrySeconds < WARM_ENTRY_BUDGET_SECONDS,
      "the delayed-scene pass must still reach the usable bedroom frame in under 2.0 seconds, measured "
        .. string.format("%.2f", entrySeconds)
    )
    for _, call in ipairs(context.trace.calls) do
      if call.op == "requestMilestone" then
        Assert.isTrue(call.arguments[1] ~= "complete", "the delayed pass must never request whole-corpus work")
      end
    end
  end, debug.traceback)
  handoff.restore()
  restoreOriginals(original)
  if not ok then
    error(err, 0)
  end
end

return T
