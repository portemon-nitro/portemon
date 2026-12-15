-- Complete ordinary companion journey through both production
-- routes: depart over the real cache, earn Watts, play the Poké
-- Radar by reading its bubble from the published logical frame,
-- fight the walker battle with semantic edges until the opponent is
-- at one segment, spend the throw on the capture, accept the durable
-- catch, then receive-only and recall without losing custody. The
-- live PC route plays the same adaptive driver over the booted
-- field child and proves zero save writes from the child. The step
-- source is the only fixture at the host boundary; acceptance stops
-- before GPU rendering.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Fixture = require("tests.support.PokewalkerFixture")
local Journey = require("tests.support.PokewalkerJourney")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map-data:7",
      "map:7",
      "audio-bank:730",
      "pokewalker:global",
      "mon-catalog:global",
      "message-bank:546",
      "audio-bank:702",
      "message-bank:40",
      "message-bank:191",
      "map-data:64",
      "map-data:69",
      "map:64",
      "map:69",
      "pc:global",
    },
    tags = { "pokewalker", "radar", "battle", "acceptance" },
  },
  tests = {},
}

local PATCH_X = { 8, 16, 56, 64 }

local function tickUntil(io, label, predicate, maxTicks)
  for _ = 1, maxTicks or 3000 do
    io.tick()
    local status = io.status()
    if predicate(status) then
      return status
    end
  end
  error("timed out waiting for " .. label, 2)
end

-- Ticks until the predicate holds, re-issuing one edge periodically
-- (edges are spent by polls whose frame/score gates may refuse them,
-- so a single early edge is not enough, and spacing keeps the edge
-- queue from leaking clicks into later phases).
local function tickUntilWithEdge(io, label, predicate, edge, maxTicks)
  for iteration = 1, maxTicks or 6000 do
    io.tick()
    local status = io.status()
    if predicate(status) then
      return status
    end
    if iteration % 40 == 1 then
      io.edge(edge)
    end
  end
  error("timed out waiting for " .. label, 2)
end

local function activityOf(status)
  return status.activity
end

-- The patch whose bubble tile (the right half of its grass tile)
-- changed since the baseline frame: all four grass tiles are the
-- same raster, so only the active patch's bubble corner can differ.
local function bubblePatch(baseline, frame)
  if baseline == nil or frame == nil or #baseline ~= #frame then
    return nil
  end
  -- All four grass tiles are the same raster, so the active patch's
  -- right half (under its bubble) is the one region that differs
  -- from the other three identical grass right halves.
  local regions = {}
  for patch = 0, 3 do
    local x0 = PATCH_X[patch + 1] + 16
    local y0 = 24 * (patch % 2)
    local bytes = {}
    for y = y0, y0 + 23 do
      bytes[#bytes + 1] = frame:sub(y * 96 + x0 + 1, y * 96 + x0 + 16)
    end
    regions[patch] = table.concat(bytes)
  end
  for patch = 0, 3 do
    if
      regions[patch] ~= regions[(patch + 1) % 4]
      and regions[patch] ~= regions[(patch + 2) % 4]
      and regions[patch] ~= regions[(patch + 3) % 4]
    then
      return patch
    end
  end
  return nil
end

local function navigateTo(io, target)
  local activity = activityOf(io.status())
  if activity == nil or activity.selectedPatch == target then
    return activity
  end
  -- Re-issue the move edge periodically: a poll gated by the move
  -- score consumes (and loses) a single early edge.
  return tickUntilWithEdge(io, "the selection to reach the chosen patch", function(s)
    local a = activityOf(s)
    return a == nil or a.phase ~= "radar_select" or a.selectedPatch == target
  end, { type = "navigate", direction = "right" }, 1200)
end

-- One adaptive Radar attempt. Returns "battle" when the closing
-- transition is reached and "failed" when the search escapes.
local function playRadarAttempt(io)
  tickUntil(io, "radar selection to open", function(s)
    local a = activityOf(s)
    return a ~= nil and a.phase == "radar_select"
  end, 900)
  local tried = {}
  for _ = 1, 12 do
    local status = io.status()
    local activity = activityOf(status)
    if activity == nil or activity.phase ~= "radar_select" then
      break
    end
    local roundBefore = activity.round or 0
    local baseline = activity.frame
    local visible = nil
    for _ = 1, 1200 do
      io.tick()
      local current = activityOf(io.status())
      if current == nil or current.phase ~= "radar_select" then
        break
      end
      visible = bubblePatch(baseline, current.frame)
      if visible ~= nil and not tried[visible] then
        break
      end
    end
    local order = {}
    if visible ~= nil then
      order[#order + 1] = visible
    end
    for patch = 0, 3 do
      if patch ~= visible and not tried[patch] then
        order[#order + 1] = patch
      end
    end
    local progressed = false
    for _, candidate in ipairs(order) do
      navigateTo(io, candidate)
      local before = activityOf(io.status())
      if before == nil or before.phase ~= "radar_select" then
        progressed = true
        break
      end
      local outcome = nil
      for iteration = 1, 1800 do
        io.tick()
        if iteration % 40 == 1 and outcome == nil then
          local currentPhase = activityOf(io.status())
          if currentPhase ~= nil and currentPhase.phase == "radar_select" then
            io.edge({ type = "confirm" })
          end
        end
        local current = activityOf(io.status())
        if current == nil then
          outcome = "gone"
          break
        end
        if current.phase == "radar_transition" then
          outcome = "battle"
          break
        end
        if current.phase == "radar_failure" then
          outcome = "failed"
          break
        end
        if current.phase == "radar_reveal" then
          progressed = true
        end
        if progressed and current.phase == "radar_select" and (current.round or 0) > roundBefore then
          outcome = "next"
          break
        end
      end
      if outcome == "battle" or outcome == "failed" or outcome == "gone" then
        return outcome
      end
      if outcome == "next" then
        progressed = true
        break
      end
      -- A first-round wrong leaves the search in selection; the
      -- next guess tries another patch instead of re-confirming.
      tried[candidate] = true
    end
    if not progressed then
      error("the radar attempt made no round progress", 2)
    end
  end
  local activity = activityOf(io.status())
  if activity ~= nil and activity.phase == "radar_transition" then
    return "battle"
  end
  return "failed"
end

-- Adaptive battle: attack every choice until the opponent reaches
-- one segment, then throw the ball once. Returns "captured",
-- "defeated", or "left" when the attempt activity closes.
local function playBattle(io)
  local thrown = false
  local sawConfirm = false
  local sawWattsLost = false
  local sawLeaving = false
  for _ = 1, 240 do
    local status = io.status()
    local activity = activityOf(status)
    if activity == nil then
      if sawConfirm then
        return "captured"
      end
      if sawWattsLost then
        return "defeated"
      end
      return "left"
    end
    local phase = activity.phase
    if phase == "battle_choose" then
      local edge
      if activity.opponentHp == 1 and not thrown then
        thrown = true
        edge = { type = "confirm" }
      else
        edge = { type = "navigate", direction = "left" }
      end
      tickUntilWithEdge(io, "the choice to resolve", function(s)
        local a = activityOf(s)
        return a == nil or a.phase ~= "battle_choose"
      end, edge, 6000)
    elseif phase == "battle_encounter" then
      tickUntilWithEdge(io, "the encounter acknowledgement", function(s)
        local a = activityOf(s)
        return a == nil or a.phase == "battle_choose"
      end, { type = "confirm" }, 6000)
    elseif phase == "battle_capture_confirm" then
      sawConfirm = true
      tickUntilWithEdge(io, "the capture acknowledgement", function(s)
        local a = activityOf(s)
        return a == nil or a.phase == "overflow" or a.phase == "found"
      end, { type = "confirm" }, 6000)
    elseif phase == "overflow" then
      io.edge({ type = "confirm" })
      tickUntil(io, "the overflow replacement", function(s)
        return activityOf(s) == nil
      end, 3000)
    elseif phase == "battle_watts_lost" then
      sawWattsLost = true
      tickUntilWithEdge(io, "the loss acknowledgement", function(s)
        return activityOf(s) == nil
      end, { type = "confirm" }, 6000)
    elseif phase == "battle_opponent_leaving" then
      sawLeaving = true
      tickUntilWithEdge(io, "the leaving acknowledgement", function(s)
        return activityOf(s) == nil
      end, { type = "confirm" }, 6000)
    else
      local fromPhase = phase
      tickUntil(io, "the battle phase to advance", function(s)
        local a = activityOf(s)
        return a == nil or a.phase ~= fromPhase
      end, 6000)
    end
  end
  error("the battle exceeded its decision bound", 2)
end

local function playRadarBattle(io, earnMore)
  for _ = 1, 80 do
    local opened = false
    local ok, result = pcall(function()
      io.activate("radar")
      -- Effective icon pages prepare asynchronously: a confirm that
      -- lands before they arrive refuses without charging, so the
      -- driver re-confirms until the attempt actually opens.
      local attemptOpened = false
      for _ = 1, 60 do
        io.activate("confirm_radar")
        if activityOf(io.status()) ~= nil then
          attemptOpened = true
          break
        end
        io.activate("radar")
      end
      Assert.isTrue(attemptOpened, "Radar opens once its effective art is ready")
      opened = true
      local outcome = playRadarAttempt(io)
      if outcome ~= "battle" then
        tickUntilWithEdge(io, "the failed search acknowledgement", function(s)
          return activityOf(s) == nil
        end, { type = "confirm" }, 3000)
        return "failed"
      end
      tickUntil(io, "the battle to open", function(s)
        local a = activityOf(s)
        return a ~= nil and a.phase == "battle_opening"
      end, 3000)
      return playBattle(io)
    end)
    if not ok then
      if not opened then
        error(result, 0)
      end
      -- A timed-out attempt is abandoned through the host cancel
      -- question where the screen offers it, then retried afresh.
      -- One cancel edge asks once (repeated backs toggle the
      -- question instead of settling it).
      pcall(function()
        io.activate("confirm_abandon")
      end)
      tickUntil(io, "the abandoned attempt to settle", function(s)
        return activityOf(s) == nil
      end, 3000)
    elseif result == "captured" then
      return "captured"
    end
    earnMore()
  end
  error("eighty radar attempts produced no capture", 2)
end

local function totalMons(record)
  local count = 0
  for _, box in ipairs(record.mons.boxes.boxes) do
    for _, mon in ipairs(box.slots) do
      if mon ~= false then
        count = count + 1
      end
    end
  end
  return count
end

function T.tests.app_route_radar_capture_receive_and_recall()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local ok, err = xpcall(function()
    local context = Journey.contextFor(cacheFs)
    _ = context
    local source = Journey.countingSource(0, "ready")
    local store = Journey.isolatedStore()
    local saveId = Journey.seedSave(store, Journey.templateRecord(versionId), "RADAR")
    local session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    Assert.isTrue(
      session:depart(0, 0, 0, session:view().revision, { observation = source:snapshot() }).ok,
      "setup departs over the real cache"
    )
    local earnMore = function()
      source.total = source.total + 4000
      source.daySteps = source.daySteps + 4000
      Assert.isTrue(session:refresh().ok, "the stroll banks more Watts")
    end
    earnMore()
    local trioBefore = Journey.copy(session:view().active.encounters)
    local companion = Journey.copy(session:view().active.mon)
    local monsBefore = totalMons(assert(store:load(saveId)))

    local screen = Journey.openScreen({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      session = session,
      source = source,
      origin = "title",
      width = 640,
      height = 480,
    })
    Journey.tickScreen(screen, 30)
    Assert.isTrue(Journey.copy(screen:status().actions)[1] ~= nil, "the composed screen publishes its actions")
    local io = {
      status = function()
        return screen:status()
      end,
      tick = function()
        screen:updateFixed({})
      end,
      edge = function(event)
        screen:applyEvents({ event })
      end,
      activate = function(actionId)
        return Journey.activate(screen, actionId)
      end,
    }
    local outcome = playRadarBattle(io, earnMore)
    Assert.equal(outcome, "captured", "the app route completes a radar capture")
    local settled = session:view().active
    Assert.notNil(settled.catches[1], "the accepted catch is carried on the stroll")
    Assert.deepEqual(settled.encounters, trioBefore, "the trio never changes across attempts")
    local caughtSpecies = settled.catches[1].species

    -- Restart: the carry and trio survive a fresh session untouched.
    Journey.closeScreen(screen)
    session:close()
    session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    Assert.equal(session:view().active.catches[1].species, caughtSpecies, "the catch survives the restart")
    Assert.deepEqual(session:view().active.encounters, trioBefore, "the trio survives the restart")
    screen = Journey.openScreen({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      session = session,
      source = source,
      origin = "title",
      width = 640,
      height = 480,
    })
    Journey.tickScreen(screen, 30)

    -- Receive-only keeps the stroll; recall then settles the exact
    -- companion and the caught mon exactly once.
    local wattsBeforeReceive = session:view().active.watts
    local lifetimeBefore = assert(store:load(saveId)).pokewalker.lifetimeWatts
    Journey.activate(screen, "receive_gifts")
    Journey.activate(screen, "confirm_receive_gifts")
    tickUntil(io, "the receipt to settle", function(s)
      return s.phase == "home"
    end, 3000)
    io.status = function()
      return screen:status()
    end
    Assert.notNil(session:view().active, "receive-only keeps the companion away")
    Assert.deepEqual(session:view().active.catches, {}, "the received catch leaves the carry")
    local received = assert(store:load(saveId))
    Assert.equal(totalMons(received), monsBefore + 1, "the catch enters storage once")
    Assert.equal(
      received.pokewalker.lifetimeWatts,
      lifetimeBefore + wattsBeforeReceive,
      "only the net balance is received, once"
    )

    Journey.activate(screen, "recall")
    Journey.activate(screen, "confirm_recall")
    tickUntil(io, "the recall to settle", function()
      return session:view().active == nil
    end, 3000)
    local home = assert(store:load(saveId))
    Assert.isNil(home.pokewalker.active, "recall ends the stroll")
    local foundCompanion = false
    for _, box in ipairs(home.mons.boxes.boxes) do
      for _, mon in ipairs(box.slots) do
        if mon ~= false and mon.personality == companion.personality then
          foundCompanion = true
        end
      end
    end
    Assert.isTrue(foundCompanion, "the exact companion is stored once")
    Journey.closeScreen(screen)
    session:close()
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

-- Live Pokecenter PC route -------------------------------------------------

local function withPokecenter(source, fn)
  local game = Journey.bootPokecenter({ stepSource = source })
  Journey.injectStepSource(game, source)
  local ok, err = xpcall(function()
    Journey.makeLiveEligible(game)
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "the companion PC acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function walkerChild(game)
  local host = assert(game.runtime.pcApplicationHost)
  Assert.isTrue(host:isActive(), "a PC child is active")
  return host, assert(host:activeChild(), "the bound companion child exists")
end

local function walkerStatus(game)
  local _, child = walkerChild(game)
  return child:status()
end

local function walkerEvent(game, event)
  Journey.prepareWalkerChild(game)
  local host, child = walkerChild(game)
  if type(child.applyEvents) == "function" then
    child:applyEvents({ event })
  else
    local handle = assert(host:activeHandle())
    host:setPresentationReady(handle, true)
    host:step(handle, { event })
  end
  game:step()
end

local function closeWalkerToRoot(game)
  for _ = 1, 8 do
    local host = game.runtime.pcApplicationHost
    if host == nil or not host:isActive() then
      break
    end
    Journey.activateWalker(game, "back")
    game:step()
  end
  Journey.advanceUntil(game, "the PC root after the companion closes", function()
    return Journey.activeMenuTask(game) ~= nil
  end, 480)
end

function T.tests.pc_route_radar_battle_capture_and_receive_without_writes()
  local source = Journey.countingSource(0, "ready")
  withPokecenter(source, function(game)
    local runtime = game.runtime
    local baselineWrites = game.lifecycle.saveWrites
    Journey.openPcRoot(game)
    Journey.selectMenuValue(game, 4)
    Journey.waitForWalkerChild(game)
    Journey.activateWalker(game, "depart")
    Journey.activateWalker(game, "select_mon", { box = 0, slot = 0 })
    Journey.activateWalker(game, "select_course", { courseId = 0 })
    Journey.activateWalker(game, "confirm_depart")

    source.total = 40000
    source.daySteps = 40000
    closeWalkerToRoot(game)
    Journey.selectMenuValue(game, 4)
    Journey.waitForWalkerChild(game)
    tickUntil(
      {
        tick = function()
          game:step()
        end,
        status = function()
          local host = game.runtime.pcApplicationHost
          if host == nil or not host:isActive() then
            return {}
          end
          return walkerStatus(game)
        end,
      },
      "the live stroll to bank its steps",
      function()
        local banked = assert(runtime.pokewalkerState):capture()
        return banked.active ~= nil and banked.active.watts == 2000
      end,
      3000
    )

    local io = {
      status = function()
        return walkerStatus(game)
      end,
      tick = function()
        game:step()
      end,
      edge = function(event)
        walkerEvent(game, event)
      end,
      activate = function(actionId)
        return Journey.activateWalker(game, actionId)
      end,
    }
    local earnMore = function()
      source.total = source.total + 4000
      source.daySteps = source.daySteps + 4000
      local bucket = assert(runtime.pokewalkerState):capture()
      Assert.isTrue(bucket.active ~= nil, "the live stroll is still away while earning")
    end
    local outcome = playRadarBattle(io, earnMore)
    Assert.equal(outcome, "captured", "the PC route completes a radar capture")
    local bucket = assert(runtime.pokewalkerState):capture()
    Assert.notNil(bucket.active.catches[1], "the live catch is carried on the stroll")
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "live play writes no save")

    local lifetimeBefore = bucket.lifetimeWatts
    local wattsBefore = bucket.active.watts
    Journey.activateWalker(game, "receive_gifts")
    Journey.activateWalker(game, "confirm_receive_gifts")
    tickUntil(io, "the live receipt to settle", function(s)
      return s.phase == "home"
    end, 6000)
    bucket = assert(runtime.pokewalkerState):capture()
    Assert.notNil(bucket.active, "live receive-only keeps the companion away")
    Assert.deepEqual(bucket.active.catches, {}, "the live receipt empties the catch carry")
    Assert.equal(bucket.active.watts, 0, "the live receipt transfers the net balance")
    Assert.equal(bucket.lifetimeWatts, lifetimeBefore + wattsBefore, "the live receipt banks the net once")
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "the live receipt writes no save")

    closeWalkerToRoot(game)
    Journey.exitPcToField(game)
    game:waitForFieldReady()
    runtime.saveCoordinator:save()
    Assert.isTrue(game.lifecycle.saveWrites > baselineWrites, "the ordinary Save publishes after the child closes")
    local durable = assert(runtime.saveStore:load(assert(runtime.saveId)))
    Assert.deepEqual(durable.pokewalker.active.catches, {}, "the durable carry is empty after receipt")
  end)
end

-- Radar admission proves the effective icon pages (companion plus
-- encounter trio) before the fee, so the prepared snapshot must
-- carry the mon icon atlas pages the composition reads.
for pageId = 0, 33 do
  T.metadata.derivedAssets[#T.metadata.derivedAssets + 1] = "mon-icon-page:" .. pageId
end

return T
