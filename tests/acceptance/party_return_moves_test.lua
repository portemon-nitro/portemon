-- Production-composed Dig/Teleport returns and the checked Fly boundary:
-- real special-spawn recording through genuine map transitions, Dig exit
-- through the composed field runtime/task/world/maps owners, Teleport
-- through saved spawn history, failed-warp fault containment, and the
-- checked Fly handoff inside the real menu flow. Stops before GPU rendering like
-- every acceptance path. Return-point facts ride the durable travel record;
-- no destination is ever derived from the live player position. Teleport
-- resolves through the compiled spawn landing index behind a port the
-- test wires to the version cache, and set_spawn legs update travel
-- through the script travel service; the red names a missing datum,
-- never infrastructure.

local Errors = require("libs.errors.src.Errors")
local Assert = require("tests.support.Assert")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local RomSourcePath = require("tests.rom.support.RomSourcePath")
local NavigationFacts = require("tests.rom.support.NavigationFacts")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local OpeningLifecycle = require("tests.acceptance.support.OpeningLifecycle")
local FieldMovePolicy = require("libs.hgss.src.field.FieldMovePolicy")
local FieldMoveRuntime = require("libs.hgss.src.field.FieldMoveRuntime")
local FieldMoveWorld = require("game.hgss.src.field.FieldMoveWorld")
local FieldMoveTask = require("libs.hgss.src.script.tasks.FieldMoveTask")
local PartyActions = require("libs.hgss.src.field.PartyActions")
local MailActions = require("libs.hgss.src.field.MailActions")
local PlayerProgression = require("libs.hgss.src.save.PlayerProgression")
local PartyMenuFlow = require("game.hgss.src.field.PartyMenuFlow")
local PartyCache = require("libs.assets.src.PartyCache")
local PcCache = require("libs.assets.src.PcCache")
local FieldUiFixture = require("tests.support.FieldUiFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "audio-bank:702",
      "audio-bank:709",
      "audio-bank:728",
      "map-data:31",
      "map-data:33",
      "map-data:34",
      "map-data:35",
      "map-data:47",
      "map-data:48",
      "map-data:60",
      "map-data:67",
      "map-data:134",
      "map-data:176",
      "map:33",
      "map:48",
      "map:60",
      "map:67",
      "map:134",
      "map:176",
    },
    tags = { "field", "return" },
  },
  tests = {},
}

local function freezeAutonomousActors(game)
  local runtime = game.runtime
  for mapId in pairs(runtime.actors.maps) do
    for _, actor in ipairs(runtime.actors:actorsOf(mapId)) do
      runtime.actors:setMovementType(actor.actorId, "stationary")
    end
  end
end

local function withGame(fn, map)
  local harness = AcceptanceHarness.new()
  local versionId = AcceptanceHarness.defaultVersion()
  local romFs, romSource = RomSourcePath.openReader(versionId)
  assert(romFs, tostring(romSource))
  local facts = NavigationFacts.discover(GeneratedCacheFixture.reader(versionId), romFs)
  romFs:close()
  romSource:release()
  -- Route 46 boots fresh at its own default spawn a short walk from the
  -- Dark Cave mouth. A New Bark start would trek through north Route 29,
  -- whose wandering NPC faults on missing seam surface data (an autonomy
  -- robustness defect outside this deliverable); the cave-entry behavior
  -- under test is identical from either start.
  local game = harness:boot({ versionId = versionId, map = map or "MAP_NEW_BARK", save = "fresh" })
  OpeningLifecycle.seedNewBarkWestExitScene(game)
  OpeningLifecycle.settleNewBarkFriendScene(game)
  freezeAutonomousActors(game)
  local ok, failure = xpcall(function()
    fn(game, facts)
    Assert.equal(game:renderAttempts(), 0, "return-move acceptance must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(failure, 0)
  end
end

local function awardBadge(game, key)
  local profile = assert(game.runtime.playerData and game.runtime.playerData.profile, "live profile required")
  PlayerProgression.new(profile):awardBadge(key)
  Assert.isTrue(PlayerProgression.new(profile):hasBadge(key), "badge award must persist on the live profile")
end

-- Party membership is seeded through the real script-gift operation: wild
-- encounters do not exist yet, and gifts are the source mechanic for new
-- party members.
local function giftMon(game, species)
  local mons = assert(game.runtime.monService, "live mon service required")
  Assert.isTrue(
    mons:giveMon({ species = species, level = 5, heldItem = "NONE", form = 0, location = 7 }),
    "setup gift must enter the party: " .. species
  )
  return mons:partyCount() - 1
end

local function teachMove(game, slot, itemKey)
  local runtime = game.runtime
  local mons = assert(runtime.monService, "live mon service required")
  local bag = assert(runtime.bagService, "live bag service required")
  Assert.isTrue(bag:add(itemKey, 1), "setup must stock " .. itemKey)
  local actions = PartyActions.new({ mons = mons, bag = bag })
  local outcome = actions:commit({
    kind = "teach_move",
    slot = slot,
    partyRevision = mons:partyRevision(),
    bagRevision = bag:revision(),
    item = itemKey,
  })
  Assert.equal(outcome.kind, "changed", itemKey .. " must teach, got " .. tostring(outcome.kind))
end

local function livePlayerPort(game)
  local runtime = game.runtime
  local avatar = assert(runtime.playerAvatar, "live avatar transition owner required")
  -- The map swap replaces the player, so every call reads the live one.
  local function live()
    return assert(runtime.player, "live player required")
  end
  local port = {}
  function port:position()
    local player = live()
    return { fieldX = player.fieldX, fieldZ = player.fieldZ, worldY = player.worldY }
  end
  function port:facing()
    return live().facing
  end
  function port:beginScriptedAction(action, advancement)
    return live():beginScriptedAction(action, advancement)
  end
  function port:advanceScriptedAction(progress, duration)
    return live():advanceScriptedAction(progress, duration)
  end
  function port:commitScriptedAction()
    return live():commitScriptedAction()
  end
  function port:cancelScriptedMovement()
    return live():cancelScriptedMovement()
  end
  function port:isScriptedMoving()
    return live():isScriptedMoving()
  end
  function port:queueAvatarTransition(name)
    return avatar:queueTransition(name)
  end
  function port:applyAvatarTransitions()
    return runtime:applyAvatarTransitions()
  end
  return port
end

-- The field-move warp port over one menu-lane maps service, with the same
-- shape the production menu composition binds: the lane owns the warp
-- lifecycle and the runtime owns the source fly-warp mark and the live map.
local function returnWarpsPort(game, lane)
  local runtime = game.runtime
  return {
    startWarp = function(_, target)
      lane:setSourceMap(assert(runtime.runtimeMap, "return warps require the active map"))
      return lane:startWarp(target)
    end,
    beginFlyWarp = function()
      runtime:beginFlyWarp()
    end,
    beginTeleportWarp = function()
      runtime:beginTeleportWarp()
    end,
    warpDone = function()
      return lane:warpDone()
    end,
    pendingError = function()
      return lane:pendingError()
    end,
    placement = function(_, ref)
      return lane:placement(ref)
    end,
  }
end

-- Menu-lane maps service: menu-origin returns cover the swap with the
-- move's own screen fade. It borrows the live transition/loader and the
-- current source map; callers rebuild it after any map change. Production
-- composition owns the equivalent long-lived wiring.
local function menuLaneWarps(game)
  local runtime = game.runtime
  local MapsService = require("libs.hgss.src.script.ScriptMapsService")
  return returnWarpsPort(game, MapsService.new({
    transition = assert(runtime.transition, "live transition required"),
    loader = assert(runtime.mapLoader, "live map loader required"),
    sourceMap = assert(runtime.runtimeMap, "live source map required"),
    screen = assert(runtime.screenFade, "live screen fade required"),
  }))
end

local function liveWorld(game, warpsOverride, effects)
  local runtime = game.runtime
  local versionId = AcceptanceHarness.defaultVersion()
  local spawnCache = GeneratedCacheFixture.reader(versionId)
  local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
  local spawns = {
    destinationFor = function(_, spawnKey)
      return FieldMapDataCache.spawnDestination(spawnCache, spawnKey)
    end,
    specialFor = function(_, spawnKey)
      return FieldMapDataCache.specialSpawnDestination(spawnCache, spawnKey)
    end,
  }
  return FieldMoveWorld.new({
    actors = assert(runtime.actors, "live actor manager required"),
    events = assert(runtime.eventState, "live event state required"),
    maps = {
      current = function()
        local map = runtime.runtimeMap
        return { symbol = map.mapSymbol, id = map.mapId, fieldUse = map.fieldData.fieldUse }
      end,
      runtimeMap = function()
        return runtime.runtimeMap
      end,
    },
    player = livePlayerPort(game),
    profile = assert(runtime.playerData and runtime.playerData.profile, "live profile required"),
    weather = {
      change = function(_, _)
        error("return-move acceptance covers no weather change", 2)
      end,
    },
    reactions = {
      dispatch = function(_, _)
        error("return-move acceptance covers no reaction dispatch", 2)
      end,
    },
    warps = warpsOverride or menuLaneWarps(game),
    spawns = spawns,
    audio = {
      play = function(_, sequence)
        if effects ~= nil then
          effects[#effects + 1] = sequence
        end
      end,
    },
    camera = function()
      return assert(runtime.camera, "live camera required")
    end,
    screen = assert(runtime.screenFade, "live screen fade required"),
    travel = assert(runtime.fieldTravel, "live travel state required"),
  })
end

-- Structural port for the return runtime under test: names exactly the
-- exercised boundary so helper-built subjects resolve their methods.
---@class ReturnRuntimePort
---@field queue fun(self: ReturnRuntimePort, request: table<string, unknown>): table<string, unknown>

local function liveRuntime(world)
  local runtime = FieldMoveRuntime.new({ policy = FieldMovePolicy, world = world })
  return runtime --[[@as ReturnRuntimePort]]
end

local function returnContext(game)
  local runtime = game.runtime
  local profile = assert(runtime.playerData and runtime.playerData.profile, "live profile required")
  return {
    badges = assert(profile.badges, "live badge set required"),
    mapSymbol = runtime.runtimeMap.mapSymbol,
    mapId = runtime.runtimeMap.mapId,
    fieldUse = runtime.runtimeMap.fieldData.fieldUse,
    avatarMode = "walking",
    humanFollower = false,
    followingMon = false,
    rocketCostume = false,
    safari = false,
    palPark = false,
    surfEdge = false,
    facingWaterfall = false,
    facingWhirlpool = false,
    climbTile = false,
    headbuttTree = false,
    fishingWater = false,
    bikeHostileGround = false,
    bikeLocked = false,
    alphFlashSpot = false,
    alphEscapeRopeSpot = false,
  }
end

local function liveTravel(game)
  return assert(game.runtime.fieldTravel, "live travel state required")
end

local function driveTask(game, runtime, state)
  local ctx = { services = { fieldMoves = runtime } }
  local result = nil
  game:advanceUntil("field task settles", function()
    local outcome = FieldMoveTask.poll(state, ctx)
    if outcome.complete then
      result = outcome.result
      return true
    end
    game:step()
    return false
  end, 1200)
  return assert(result, "field task must report a result")
end

local function runReturnPlan(game, runtime, move, slot, travel)
  local context = returnContext(game)
  local queued = runtime:queue({ move = move, slot = slot, context = context, travel = travel:capture() })
  Assert.equal(queued.kind, "accepted", move .. " admission must accept, got " .. tostring(queued.kind))
  local state = FieldMoveTask.create({ source = "pending" }, { services = { fieldMoves = runtime } })
  Assert.isNil(state.refused, move .. " planning must produce an executable plan")
  return driveTask(game, runtime, state)
end

-- Warp-tile discovery from generated warp data: the tile on the given
-- map whose warp leads to the given destination symbol. Discovery only
-- reads compiled records; every step after it is production movement.
local function findWarpTile(game, fromSymbol, toSymbol)
  local runtime = game.runtime
  local loader = assert(runtime.mapLoader, "live map loader required")
  local source = assert(loader:load(fromSymbol), fromSymbol .. " must load")
  local warps = assert(source.fieldData.events.warps, fromSymbol .. " needs warp events")
  for _, warp in ipairs(warps) do
    if warp.destinationMapId ~= nil then
      local target = loader:load(warp.destinationMapId)
      if target ~= nil and target.mapSymbol == toSymbol then
        return { tile = { fieldX = warp.x, fieldZ = warp.z }, destinationSymbol = toSymbol }
      end
    end
  end
  error("no warp from " .. fromSymbol .. " to " .. toSymbol, 0)
end

local function findDarkCaveMouth(game)
  return findWarpTile(game, "MAP_ROUTE_46", "MAP_DARK_CAVE_ROUTE_31_SIDE")
end

local function stepOnto(game, tile)
  game:moveTo(tile)
  freezeAutonomousActors(game)
  game:step()
end

local function waitForMap(game, symbol)
  game:advanceUntil("map swap to " .. symbol, function()
    freezeAutonomousActors(game)
    return game.runtime.runtimeMap.mapSymbol == symbol
  end, 600)
  freezeAutonomousActors(game)
end

local function settlePlayer(game)
  game:advanceUntil("field settles save-stable", function()
    local runtime = game.runtime
    local session = runtime.session
    local transitionIdle = session.transition == nil or session.transition.phase == "idle"
    local dialogueClear = session.dialogue == nil or not session.dialogue:isModal()
    local signpostClear = session.signpost == nil or not session.signpost:isModal()
    local hostClear = session.applicationHost == nil or not session.applicationHost:isActive()
    local avatar = runtime.playerAvatar
    local avatarClear = avatar == nil or avatar:isStableForSave()
    local entryClear = session.mapEntryController == nil or not session.mapEntryController:isActive()
    if
      runtime.player.motion == "idle"
      and transitionIdle
      and dialogueClear
      and signpostClear
      and hostClear
      and avatarClear
      and entryClear
    then
      return true
    end
    return false
  end, 1200)
end

function T.tests.dig_exits_to_the_recorded_special_spawn()
  withGame(function(game)
    local geodude = giftMon(game, "GEODUDE")
    teachMove(game, geodude, "TM28")
    local mouth = findDarkCaveMouth(game)
    stepOnto(game, mouth.tile)
    waitForMap(game, mouth.destinationSymbol)
    local special = liveTravel(game):capture().specialSpawn
    Assert.notNil(special, "entering the cave must record the special spawn")
    settlePlayer(game)
    game:restart()
    freezeAutonomousActors(game)
    local reloaded = liveTravel(game):capture().specialSpawn
    Assert.deepEqual(reloaded, special, "save/reload must preserve the recorded special spawn")
    local effects = {}
    local mover = liveRuntime(liveWorld(game, nil, effects))
    local result = runReturnPlan(game, mover, "dig", geodude, liveTravel(game))
    Assert.equal(result.kind, "field_move_done", "dig must run to done")
    Assert.deepEqual(effects, { "SEQ_SE_DP_KAIDAN2" }, "dig plays its source effect exactly once")
    local settled = game:snapshot()
    Assert.equal(settled.mapSymbol, special.map, "dig must exit to the recorded special spawn map")
    Assert.equal(settled.player.fieldX, special.fieldX, "dig must exit to the recorded special spawn tile")
    Assert.equal(settled.player.fieldZ, special.fieldZ, "dig must exit to the recorded special spawn tile")
    Assert.isFalse(game.runtime.screenFade:isOpaque(), "the move's cover is gone after arrival")
  end, "MAP_ROUTE_46")
end

function T.tests.teleport_uses_explicit_heal_spawn_history()
  withGame(function(game)
    local geodude = giftMon(game, "GEODUDE")
    teachMove(game, geodude, "TM28")
    local travel = liveTravel(game)
    local before = travel:capture()
    Assert.equal(before.lastHealSpawn, "SPAWN_NEW_BARK", "fresh boot starts at the mother spawn")
    -- Medicine never writes respawn history, even when invoked: the
    -- use_item path executes fully and leaves the travel record alone.
    local runtime = game.runtime
    local mons = assert(runtime.monService, "live mon service required")
    local bag = assert(runtime.bagService, "live bag service required")
    Assert.isTrue(bag:add("POTION", 1), "setup must stock a potion")
    local actions = PartyActions.new({ mons = mons, bag = bag })
    local healing = actions:commit({
      kind = "use_item",
      slot = geodude,
      partyRevision = mons:partyRevision(),
      bagRevision = bag:revision(),
      item = "POTION",
    })
    Assert.equal(healing.kind, "no_effect", "a healthy mon needs no healing")
    Assert.deepEqual(travel:capture(), before, "medicine use must not rewrite respawn history")
    local effects = {}
    local mover = liveRuntime(liveWorld(game, nil, effects))
    local result = runReturnPlan(game, mover, "teleport", geodude, travel)
    Assert.equal(result.kind, "field_move_done", "teleport to the recorded mother spawn must run to done")
    Assert.deepEqual(effects, { "SEQ_SE_DP_TELE" }, "teleport plays its source effect exactly once")
    local settled = game:snapshot()
    Assert.equal(settled.mapSymbol, "MAP_NEW_BARK", "mother-spawn teleport must land in New Bark")
    local special = assert(travel:capture().specialSpawn, "teleport rewrites the special spawn")
    Assert.equal(special.map, "MAP_NEW_BARK", "the special spawn names the spawn teleport left for")
    Assert.equal(special.direction, "south", "rewritten special spawns face south")
  end, "MAP_ROUTE_46")
end

function T.tests.failed_return_warp_fabricates_nothing()
  withGame(function(game)
    local geodude = giftMon(game, "GEODUDE")
    teachMove(game, geodude, "TM28")
    local mouth = findDarkCaveMouth(game)
    stepOnto(game, mouth.tile)
    waitForMap(game, mouth.destinationSymbol)
    local runtime = game.runtime
    local realLoader = assert(runtime.mapLoader, "live map loader required")
    local placementCalls = 0
    local faultingLoader = setmetatable({
      mapPlacement = function(_, symbol)
        placementCalls = placementCalls + 1
        Errors.raise("FIELD_MAP_UNKNOWN", "injected destination failure: " .. tostring(symbol), {})
      end,
    }, { __index = realLoader })
    local MapsService = require("libs.hgss.src.script.ScriptMapsService")
    local faultingService = MapsService.new({
      transition = runtime.transition,
      loader = faultingLoader,
      sourceMap = runtime.runtimeMap,
      screen = runtime.screenFade,
    })
    local mover = liveRuntime(liveWorld(game, returnWarpsPort(game, faultingService)))
    local travel = liveTravel(game)
    local special = assert(travel:capture().specialSpawn, "cave entry must record the special spawn")
    local before = game:snapshot()
    local context = returnContext(game)
    local queued = mover:queue({ move = "dig", slot = geodude, context = context, travel = travel:capture() })
    Assert.equal(queued.kind, "accepted", "dig admission must accept before the injected failure")
    local state = FieldMoveTask.create({ source = "pending" }, { services = { fieldMoves = mover } })
    Assert.isNil(state.refused, "dig planning must produce an executable plan")
    local result = driveTask(game, mover, state)
    Assert.equal(result.kind, "field_move_failed", "the failed warp must fault the task, not succeed")
    Assert.equal(placementCalls, 1, "the failed warp must start exactly once")
    local settled = game:snapshot()
    Assert.equal(settled.mapSymbol, before.mapSymbol, "failure must not move the player")
    Assert.equal(settled.player.fieldX, before.player.fieldX, "failure must not jump position")
    Assert.equal(settled.player.fieldZ, before.player.fieldZ, "failure must not jump position")
    Assert.deepEqual(travel:capture().specialSpawn, special, "failure must leave travel intact")
    Assert.isFalse(runtime.screenFade:isOpaque(), "a failed warp never strands the covered screen")
    Assert.equal(
      runtime.camera:distanceTiles(),
      assert(runtime.cameraProfiles[runtime.runtimeMap.cameraType]).distanceTiles,
      "a failed warp restores the camera"
    )
  end, "MAP_ROUTE_46")
end

local function stubMeasurement()
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  return {
    width = 256,
    height = 192,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      touch = true,
      role = "world",
    }),
    pixelRatio = 1,
    signature = "return-flow-test:256x192",
  }
end

local function recordingIcons()
  local function prepare(_)
    return true, nil
  end
  local function cancel() end
  return { prepare = prepare, cancel = cancel }
end

local function openPartyFlow(game, checkDouble)
  local runtime = game.runtime
  local icons = recordingIcons()
  local mons = assert(runtime.monService, "live mon service required")
  local bag = assert(runtime.bagService, "live bag service required")
  local profile = assert(runtime.playerData and runtime.playerData.profile, "live profile required")
  local mailbox = assert(runtime.mailbox, "live Mailbox required")
  local pcManifest = PcCache.loadManifest(GeneratedCacheFixture.reader(AcceptanceHarness.defaultVersion()))
  local actions = PartyActions.new({ mons = mons, bag = bag })
  local mailActions = MailActions.new({ mons = mons, mailbox = mailbox, bag = bag, manifest = pcManifest })
  return PartyMenuFlow.new({
    evolutionWorld = function()
      return nil
    end,
    makeEvolutionScene = function()
      error("this test opens no evolution scene", 0)
    end,
    root = "party",
    mons = mons,
    bag = bag,
    bagCursor = assert(runtime.bagCursor, "live bag cursor required"),
    partyActions = actions,
    mailActions = mailActions,
    mailbox = mailbox,
    makeMailComposer = function()
      error("flow tests open no Mail composer", 0)
    end,
    prepareMail = function()
      return true
    end,
    pcManifest = pcManifest,
    fieldMoves = checkDouble,
    assets = {
      bagManifest = {},
      partyManifest = PartyCache.loadManifest(GeneratedCacheFixture.reader(AcceptanceHarness.defaultVersion())),
      uiManifest = FieldUiFixture.manifest(),
      monCatalog = {
        moveByNativeId = function()
          error("fly acceptance needs no move catalog lookup", 0)
        end,
      },
      itemCatalog = bag:catalog(),
      heroGender = (profile.gender == 0) and "male" or "female",
    },
    measureDisplay = stubMeasurement,
    prepareIcons = icons.prepare,
    cancelIconPreparation = icons.cancel,
  })
end

-- Graph-exploring menu drivers: menus are FocusGraph-navigated, so these
-- seekers read live status and backtrack instead of assuming a layout.
local function childView(flow)
  local status = flow:status()
  Assert.isTrue(status.open, "the party flow stays open")
  return assert(status.child, "the party flow holds a live child")
end

-- A fresh party page clears its open before input: wait for the leaf
-- to turn interactive, then run out the handover ticks that still drop
-- input so the first navigation acts.
local function drainOpen(flow)
  for _ = 1, 30 do
    local child = childView(flow)
    if child.phase == "interactive" then
      break
    end
    flow:updateFixed({})
  end
  flow:updateFixed({})
  flow:updateFixed({})
end

local function focusSlot(flow, slot)
  for _ = 1, 12 do
    local child = childView(flow)
    if child.cursorNode == slot then
      return
    end
    flow:updateFixed({ { type = "navigate", direction = "down" } })
  end
  error("slot focus never settled on " .. tostring(slot), 0)
end

local function activateMenuMove(flow, move)
  flow:updateFixed({ { type = "confirm" } })
  -- Source menus place later entries laterally: a down-only walk cycles
  -- the first column forever, so explored rows rotate an escape direction
  -- whenever focus revisits a row. Activation rides the visual press
  -- cadence before its single dispatch.
  local seen = {}
  local escapes = { "right", "left", "up" }
  local escapeNext = 1
  for _ = 1, 40 do
    local child = childView(flow)
    local menu = assert(child.menu, "slot confirm must open the action menu")
    local index = assert(child.menuIndex, "the open menu carries focus")
    local current = menu[index]
    if current ~= nil and current.move == move then
      flow:updateFixed({ { type = "confirm" } })
      for _ = 1, 10 do
        local status = flow:status()
        if not status.open then
          return
        end
        local settled = assert(status.child, "the party flow holds a live child")
        if settled.menuPress == nil then
          return
        end
        flow:updateFixed({})
      end
      error("the gated menu move never dispatched " .. move, 0)
    end
    local direction = "down"
    if seen[index] then
      direction = escapes[escapeNext]
      escapeNext = escapeNext % #escapes + 1
    end
    seen[index] = true
    flow:updateFixed({ { type = "navigate", direction = direction } })
  end
  error("the action menu never offered " .. move, 0)
end

function T.tests.fly_hands_its_checked_request_to_the_field_move_owner()
  withGame(function(game)
    local pidgey = giftMon(game, "PIDGEY")
    teachMove(game, pidgey, "HM02")
    local runtime = game.runtime
    local context = returnContext(game)
    local probe = liveRuntime(liveWorld(game))
    local refused = probe:queue({ move = "fly", slot = pidgey, context = context })
    Assert.equal(refused.kind, "need_badge", "fly without the storm badge must fail the real check")
    awardBadge(game, "storm")
    local mons = assert(runtime.monService, "live mon service required")
    local bag = assert(runtime.bagService, "live bag service required")
    local monRevision = mons:partyRevision()
    local bagRevision = bag:revision()
    local flyPpBefore = nil
    for _, entry in ipairs(assert(mons:partyMon(pidgey).moves, "fly mon carries moves")) do
      if entry.move == "FLY" then
        flyPpBefore = entry.pp
      end
    end
    Assert.notNil(flyPpBefore, "the setup must teach fly before the handoff leg")
    local playerBefore = game:snapshot().player
    local flow = openPartyFlow(game, {
      check = function(_)
        return { kind = "ok" }
      end,
    })
    local status = flow:status()
    Assert.isTrue(status.open, "the party flow opens")
    Assert.equal(status.page, "party_browse", "a party root opens the party page")
    drainOpen(flow)
    focusSlot(flow, pidgey)
    activateMenuMove(flow, "FLY")
    local handoff = nil
    for _ = 1, 10 do
      handoff = flow:takeResult()
      if handoff ~= nil then
        break
      end
      flow:updateFixed({})
    end
    Assert.notNil(handoff, "checked fly hands its request to the field-move owner")
    assert(type(handoff) == "table", "handoff terminal validated above")
    Assert.equal(handoff.kind, "field_action", "the handoff carries the typed field action")
    Assert.equal(handoff.actionId, "pokemon.field_move", "the host receives the field-action id")
    local request = assert(handoff.request, "the handoff carries its field request")
    Assert.equal(request.move, "fly", "the handoff names its field move")
    Assert.equal(request.slot, pidgey, "the handoff names the selected party slot")
    Assert.isNil(flow:takeResult(), "the handoff terminal drains exactly once")
    local after = game:snapshot()
    Assert.equal(after.player.fieldX, playerBefore.fieldX, "checked fly must not move the player")
    Assert.equal(after.player.fieldZ, playerBefore.fieldZ, "checked fly must not move the player")
    Assert.equal(mons:partyRevision(), monRevision, "checked fly must not publish mon changes")
    Assert.equal(bag:revision(), bagRevision, "checked fly must not consume items")
    if flyPpBefore ~= nil then
      local flyPpAfter = nil
      for _, entry in ipairs(assert(mons:partyMon(pidgey).moves, "fly mon carries moves")) do
        if entry.move == "FLY" then
          flyPpAfter = entry.pp
        end
      end
      Assert.equal(flyPpAfter, flyPpBefore, "checked fly must not spend move PP")
    end
    flow:dispose()
  end)
end

return { tests = T.tests, metadata = T.metadata }
