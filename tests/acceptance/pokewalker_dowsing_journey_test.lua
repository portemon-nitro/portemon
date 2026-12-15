-- Dowsing through both production routes: the standalone composition
-- over a real save (paid entry, adaptive play to a find, close and
-- resume of the pending result, receive-only, recall, and a full-PC
-- refusal with retry) and the live Pokecenter PC child over the
-- booted field (same owner semantics, zero save writes from the
-- child). The step source is the only fixture at the host boundary;
-- sessions, screens, Bag, PC, and Dex are production composition over
-- the ready cartridge cache. Acceptance stops before GPU rendering.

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
    tags = { "pokewalker", "dowsing", "acceptance" },
  },
  tests = {},
}

local function bagQuantity(context, record, itemKey)
  local HgssBagService = require("libs.hgss.src.items.HgssBagService")
  return HgssBagService.new({ catalog = context.itemCatalog, bag = Journey.copy(record.bag) }):quantity(itemKey)
end

local function tickScreenUntil(screen, label, predicate, ticks)
  for _ = 1, ticks or 900 do
    screen:updateFixed({})
    local status = screen:status()
    if predicate(status) then
      return status
    end
  end
  error("timed out waiting for " .. label, 2)
end

local function edge(screen, event)
  screen:applyEvents({ event })
end

local function navigateTo(screen, target)
  local status = tickScreenUntil(screen, "the selection to publish", function(s)
    return s.activity ~= nil and s.activity.phase == "select"
  end, 120)
  local guard = 0
  while status.activity.selectedPatch ~= target do
    guard = guard + 1
    Assert.isTrue(guard <= 6, "navigation reaches the chosen patch")
    edge(screen, { type = "navigate", direction = "right" })
    local from = status.activity.selectedPatch
    status = tickScreenUntil(screen, "the selection to move", function(s)
      return s.activity ~= nil and s.activity.phase == "select" and s.activity.selectedPatch ~= from
    end, 300)
  end
  return status
end

-- One adaptive attempt: confirm the current patch, then the next one
-- around, until the patch pays out or both attempts miss. The driver
-- reads only semantic state, so any source-faithful poll schedule
-- reaches the same terminal outcomes.
local function playAttempt(screen, session)
  local wattsBefore = session:view().active.watts
  Journey.activate(screen, "dowsing")
  Journey.activate(screen, "confirm_dowsing")
  tickScreenUntil(screen, "the attempt to open", function(s)
    return s.phase == "dowsing" and s.activity ~= nil
  end, 300)
  Assert.equal(session:view().active.watts, wattsBefore - 3, "each attempt debits the fee once")

  for attempt = 1, 2 do
    local status = screen:status()
    local target = attempt == 1 and status.activity.selectedPatch or (status.activity.selectedPatch + 1) % 6
    navigateTo(screen, target)
    edge(screen, { type = "confirm" })
    status = tickScreenUntil(screen, "the reveal to resolve", function(s)
      return s.activity ~= nil and (s.activity.phase == "found" or s.activity.phase == "empty")
    end, 1200)
    if status.activity.phase == "found" then
      Assert.notNil(session:view().active.pendingReward, "the find persists its pending result")
      return "found"
    end
    if status.activity.attemptsLeft == 0 then
      edge(screen, { type = "confirm" })
      tickScreenUntil(screen, "the final miss to close the attempt", function(s)
        return s.phase == "home" and s.activity == nil
      end, 600)
      Assert.isNil(session:view().active.pendingReward, "a final miss offers nothing")
      Assert.isNil(session:view().active.activity, "a final miss clears the attempt")
      return "miss"
    end
    edge(screen, { type = "confirm" })
    tickScreenUntil(screen, "the hint to show", function(s)
      return s.activity ~= nil and s.activity.phase == "hint"
    end, 600)
    edge(screen, { type = "confirm" })
    tickScreenUntil(screen, "selection to resume", function(s)
      return s.activity ~= nil and s.activity.phase == "select"
    end, 600)
  end
  error("the attempt ended without a terminal phase", 0)
end

local function playUntilFound(screen, session, earnMore)
  for _ = 1, 25 do
    if playAttempt(screen, session) == "found" then
      return
    end
    earnMore()
  end
  error("twenty-five attempts produced no find", 0)
end

function T.tests.app_route_find_resume_receive_and_recall()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local ok, err = xpcall(function()
    local context = Journey.contextFor(cacheFs)
    local source = Journey.countingSource(0, "ready")
    local store = Journey.isolatedStore()
    local saveId = Journey.seedSave(store, Journey.templateRecord(versionId), "DOWSEAPP")
    local session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    Assert.isTrue(
      session:depart(0, 0, 0, session:view().revision, { observation = source:snapshot() }).ok,
      "setup departs over the real cache"
    )
    local earnMore = function()
      source.total = source.total + 60
      source.daySteps = source.daySteps + 60
      Assert.isTrue(session:refresh().ok, "the stroll banks more Watts")
    end
    earnMore()
    earnMore()
    local companion = Journey.copy(session:view().active.mon)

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
    Journey.assertOnlyRealActions(screen:status())
    Assert.isTrue(screen:status().actions ~= nil, "the composed screen publishes its actions")
    playUntilFound(screen, session, earnMore)
    local pendingBeforeClose = Journey.copy(session:view().active.pendingReward)
    local itemKey = pendingBeforeClose.itemKey
    Assert.isTrue(Journey.copy(session:view().active.items)[1] == nil, "the find is pending, not yet carried")

    -- Leaving with the result pending stores the decision; reopening
    -- through the same route resumes the saved item exactly.
    Journey.closeScreen(screen)
    session:close()
    session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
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
    Assert.deepEqual(
      Journey.copy(session:view().active.pendingReward),
      pendingBeforeClose,
      "the pending result survives the route change untouched"
    )
    Journey.activate(screen, "resume_reward")
    tickScreenUntil(screen, "the resumed result to show", function(s)
      return s.activity ~= nil and s.activity.phase == "found"
    end, 600)
    edge(screen, { type = "confirm" })
    tickScreenUntil(screen, "the resumed accept to settle", function(s)
      return s.phase == "home" and s.activity == nil
    end, 600)
    Assert.deepEqual(session:view().active.items, { itemKey }, "the resumed accept carries the saved item")

    -- Receive-only: net balance and the item land while the stroll
    -- continues; recall then settles the exact companion once.
    local wattsBeforeReceive = session:view().active.watts
    local lifetimeBefore = assert(store:load(saveId)).pokewalker.lifetimeWatts
    Journey.activate(screen, "receive_gifts")
    Journey.activate(screen, "confirm_receive_gifts")
    tickScreenUntil(screen, "the receipt to settle", function(s)
      return s.phase == "home"
    end, 900)
    Assert.notNil(session:view().active, "receive-only keeps the companion away")
    Assert.equal(session:view().active.watts, 0, "the received balance leaves the stroll")
    Assert.deepEqual(session:view().active.items, {}, "the received item leaves the carry")
    local received = assert(store:load(saveId))
    Assert.equal(bagQuantity(context, received, itemKey), 1, "the found item reaches the real Bag")
    Assert.equal(
      received.pokewalker.lifetimeWatts,
      lifetimeBefore + wattsBeforeReceive,
      "only the net balance is received, once"
    )

    Journey.activate(screen, "recall")
    Journey.activate(screen, "confirm_recall")
    local settled = false
    for _ = 1, 900 do
      screen:updateFixed({})
      if session:view().active == nil then
        settled = true
        break
      end
    end
    Assert.isTrue(settled, "the recall settles through the screen")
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

function T.tests.app_route_full_pc_refuses_the_receipt_until_it_fits()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local ok, err = xpcall(function()
    local context = Journey.contextFor(cacheFs)
    local course = Journey.coursesFor(cacheFs)[0]
    local itemKey = course.items[1].item
    local source = Journey.countingSource(0, "ready")
    local store = Journey.isolatedStore()
    local saveId = Journey.seedSave(store, Journey.templateRecord(versionId), "FULLPC")
    local session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    Assert.isTrue(
      session:depart(0, 0, 0, session:view().revision, { observation = source:snapshot() }).ok,
      "setup departs"
    )
    source.total = source.total + 400
    source.daySteps = source.daySteps + 400
    Assert.isTrue(session:refresh().ok, "setup banks Watts")
    local dowsing = Fixture.activityDescriptor(Fixture.beginActivity(session, "dowsing", session:view().revision))
    Assert.isTrue(
      Fixture.applyActivity(session, dowsing.id, { kind = "offer_item", index = 1 }, session:view().revision).ok,
      "setup banks a found item"
    )
    Assert.isTrue(
      Fixture.applyActivity(
        session,
        dowsing.id,
        { kind = "resolve_reward", choice = "accept" },
        session:view().revision
      ).ok,
      "setup carries the item"
    )
    local radar = Fixture.activityDescriptor(Fixture.beginActivity(session, "radar", session:view().revision))
    Assert.isTrue(
      Fixture.applyActivity(session, radar.id, { kind = "offer_catch", index = 1 }, session:view().revision).ok,
      "setup banks a seen catch"
    )
    Assert.isTrue(
      Fixture.applyActivity(session, radar.id, { kind = "resolve_reward", choice = "accept" }, session:view().revision).ok,
      "setup carries the catch"
    )
    session:close()

    local filled = assert(store:load(saveId))
    local filler = Journey.copy(filled.pokewalker.active.mon)
    for box = 1, #filled.mons.boxes.boxes do
      for slot = 1, #filled.mons.boxes.boxes[box].slots do
        filled.mons.boxes.boxes[box].slots[slot] = Journey.copy(filler)
      end
    end
    Assert.isTrue(store:save(filled), "the full PC publishes")

    local function openApp()
      local reopened = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
      local opened = Journey.openScreen({
        versionId = versionId,
        cacheFs = cacheFs,
        assetRuntime = assetRuntime,
        session = reopened,
        source = source,
        origin = "title",
        width = 640,
        height = 480,
      })
      Journey.tickScreen(opened, 30)
      return reopened, opened
    end

    session, screen = openApp()
    local screenRef = screen
    local sessionRef = session
    Journey.activate(screenRef, "receive_gifts")
    Journey.activate(screenRef, "confirm_receive_gifts")
    local refused = tickScreenUntil(screenRef, "the capacity refusal to surface", function(s)
      return type(s.error) == "string" and #s.error > 0
    end, 900)
    Assert.isTrue(refused.error ~= nil, "the refusal is diagnosed on the screen")
    Assert.notNil(sessionRef:view().active, "the refused receipt keeps the stroll")
    Assert.equal(#sessionRef:view().active.catches, 1, "the refused receipt retains the catch")
    Assert.equal(bagQuantity(context, assert(store:load(saveId)), itemKey), 0, "the refused receipt banks no item")
    Assert.equal(assert(store:load(saveId)).pokewalker.lifetimeWatts, 0, "the refused receipt banks no Watts")
    Journey.closeScreen(screenRef)
    sessionRef:close()

    local freed = assert(store:load(saveId))
    freed.mons.boxes.boxes[1].slots[2] = false
    Assert.isTrue(store:save(freed), "freeing a slot publishes")
    session, screen = openApp()
    Journey.activate(screen, "receive_gifts")
    Journey.activate(screen, "confirm_receive_gifts")
    tickScreenUntil(screen, "the retried receipt to settle", function(s)
      return s.phase == "home" and s.error == nil
    end, 900)
    Assert.notNil(session:view().active, "the retried receipt keeps the stroll away")
    Assert.equal(
      bagQuantity(context, assert(store:load(saveId)), itemKey),
      1,
      "the retried receipt banks the item once"
    )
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

local function tickWalkerUntil(game, label, predicate, ticks)
  for _ = 1, ticks or 1200 do
    game:step()
    local host = game.runtime.pcApplicationHost
    if host ~= nil and host:isActive() then
      local status = walkerStatus(game)
      if predicate(status) then
        return status
      end
    end
  end
  error("timed out waiting for " .. label, 2)
end

local function closeWalkerToRoot(game)
  for _ = 1, 8 do
    local host = game.runtime.pcApplicationHost
    if not host:isActive() then
      break
    end
    Journey.activateWalker(game, "back")
    game:step()
  end
  Journey.advanceUntil(game, "the PC root after the companion closes", function()
    return Journey.activeMenuTask(game) ~= nil
  end, 480)
end

local function playLiveAttempt(game, bucketBefore)
  Journey.activateWalker(game, "dowsing")
  Journey.activateWalker(game, "confirm_dowsing")
  tickWalkerUntil(game, "the live attempt to open", function(s)
    return s.activity ~= nil and s.activity.phase == "select"
  end)
  local bucket = assert(game.runtime.pokewalkerState):capture()
  Assert.equal(bucket.active.watts, bucketBefore - 3, "the live fee debits once")
  for attempt = 1, 2 do
    local status = walkerStatus(game)
    local target = attempt == 1 and status.activity.selectedPatch or (status.activity.selectedPatch + 1) % 6
    local guard = 0
    while walkerStatus(game).activity.selectedPatch ~= target do
      guard = guard + 1
      Assert.isTrue(guard <= 6, "live navigation reaches the chosen patch")
      walkerEvent(game, { type = "navigate", direction = "right" })
      tickWalkerUntil(game, "the live selection to move", function(s)
        return s.activity ~= nil and s.activity.phase == "select"
      end, 300)
    end
    walkerEvent(game, { type = "confirm" })
    status = tickWalkerUntil(game, "the live reveal to resolve", function(s)
      return s.activity ~= nil and (s.activity.phase == "found" or s.activity.phase == "empty")
    end, 1800)
    if status.activity.phase == "found" then
      return "found"
    end
    if status.activity.attemptsLeft == 0 then
      walkerEvent(game, { type = "confirm" })
      tickWalkerUntil(game, "the live final miss to close", function(s)
        return s.activity == nil
      end, 900)
      return "miss"
    end
    walkerEvent(game, { type = "confirm" })
    tickWalkerUntil(game, "the live hint to show", function(s)
      return s.activity ~= nil and s.activity.phase == "hint"
    end, 900)
    walkerEvent(game, { type = "confirm" })
    tickWalkerUntil(game, "live selection to resume", function(s)
      return s.activity ~= nil and s.activity.phase == "select"
    end, 900)
  end
  error("the live attempt ended without a terminal phase", 0)
end

function T.tests.pc_route_plays_dowsing_and_receives_without_writes()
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

    source.total = 4000
    source.daySteps = 4000
    closeWalkerToRoot(game)
    Journey.selectMenuValue(game, 4)
    Journey.waitForWalkerChild(game)
    tickWalkerUntil(game, "the live stroll to bank its steps", function()
      local banked = assert(runtime.pokewalkerState):capture()
      return banked.active ~= nil and banked.active.watts == 200
    end, 1200)

    local found = false
    for _ = 1, 25 do
      if playLiveAttempt(game, assert(runtime.pokewalkerState:capture()).active.watts) == "found" then
        found = true
        break
      end
    end
    Assert.isTrue(found, "the live child reaches a find within the attempt bound")
    local bucket = assert(runtime.pokewalkerState):capture()
    local itemKey = bucket.active.pendingReward.itemKey
    Assert.notNil(itemKey, "the live find persists its pending item")

    walkerEvent(game, { type = "confirm" })
    tickWalkerUntil(game, "the live accept to settle", function(s)
      return s.activity == nil
    end, 900)
    bucket = assert(runtime.pokewalkerState):capture()
    Assert.deepEqual(bucket.active.items, { itemKey }, "the live accept carries the found item")
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "live play writes no save")

    local lifetimeBefore = bucket.lifetimeWatts
    local wattsBefore = bucket.active.watts
    Journey.activateWalker(game, "receive_gifts")
    Journey.activateWalker(game, "confirm_receive_gifts")
    tickWalkerUntil(game, "the live receipt to settle", function(s)
      return s.phase == "home"
    end, 1200)
    bucket = assert(runtime.pokewalkerState):capture()
    Assert.notNil(bucket.active, "live receive-only keeps the companion away")
    Assert.equal(bucket.active.watts, 0, "the live receipt transfers the net balance")
    Assert.equal(bucket.lifetimeWatts, lifetimeBefore + wattsBefore, "the live receipt banks the net once")
    Assert.equal(runtime.bagService:quantity(itemKey), 1, "the found item reaches the borrowed live Bag")
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "the live receipt writes no save")

    closeWalkerToRoot(game)
    Journey.exitPcToField(game)
    game:waitForFieldReady()
    runtime.saveCoordinator:save()
    Assert.isTrue(game.lifecycle.saveWrites > baselineWrites, "the ordinary Save publishes after the child closes")
    local durable = assert(runtime.saveStore:load(assert(runtime.saveId)))
    Assert.equal(durable.pokewalker.active.watts, 0, "the durable bucket records the settled receipt")
    Assert.deepEqual(durable.pokewalker.active.items, {}, "the durable carry is empty after receipt")
  end)
end

return T
