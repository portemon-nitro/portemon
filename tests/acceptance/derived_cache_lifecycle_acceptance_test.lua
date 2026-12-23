-- Cold-cache application lifecycle through production composition.
-- Continue waits for entry readiness before strict load and for location
-- geometry before field entry; New Game waits in preparation until the
-- intro closure is ready, then enters Oak, stages the real bedroom while
-- the intro runs, holds the final black handoff until that staged entry
-- is ready, and installs field directly with no post-Oak preparation
-- state; warps hold their cover while the destination compiles and commit once;
-- the starter chooser demand-loads its actual portrait pages and drops
-- closed interest. Real ROM-derived caches stay in the path; only host
-- boundaries (audio output, clocks, save-root location) are faked, and
-- nothing renders.

local Assert = require("tests.support.Assert")
local EncounterSave = require("libs.hgss.src.save.EncounterSave")
local PokedexSave = require("libs.hgss.src.save.PokedexSave")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FakeCache = require("tests.support.FakeCache")
local SaveFs = require("libs.storage.src.SaveFs")
local GameSave = require("libs.hgss.src.save.GameSave")
local GameSaveStore = require("libs.hgss.src.save.GameSaveStore")
local BagSave = require("libs.hgss.src.save.BagSave")
local MartSave = require("libs.hgss.src.save.MartSave")
local HgssGame = require("game.hgss.src.HgssGame")
local FieldMapLoader = require("libs.hgss.src.world.FieldMapLoader")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldPreparationState = require("game.hgss.src.field.FieldPreparationState")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local NewGameInitialization = require("game.hgss.src.newgame.NewGameInitialization")
local OakIntroComposition = require("game.hgss.src.newgame.OakIntroComposition")
local MonsSave = require("libs.mons.src.MonsSave")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "new-game-intro",
      "map-data:31",
      "map-data:33",
      "map-data:47",
      "map-data:48",
      "map-data:64",
      "map-data:60",
      "map-data:61",
      -- The New Bark door warp destination: the player's house (map 63) and
      -- the one cell its interior occupies.
      "map-data:63",
      "field-cell:71-0",
      "field-cell:72-0",
      "map:31",
      "map:33",
      "map:47",
      "map:48",
      "map:64",
      "map:60",
      "map:61",
      "map:63",
      -- The friend-house sign reads the counterpart-name and house-label
      -- banks, and the lab welcome scene reads its own script bank, all
      -- directly from the installed view.
      "message-bank:445",
      "message-bank:542",
      "message-bank:543",
    },
    tags = { "cache", "lifecycle", "application" },
  },
  tests = {},
}

local JOYSTICK = {
  getID = function()
    return 1
  end,
}

local function seedRecord(saveId, versionId)
  return {
    schema = GameSave.SCHEMA,
    saveId = saveId,
    versionId = versionId,
    playTimeSeconds = 61,
    mapId = 60,
    fieldX = 684,
    fieldZ = 393,
    worldY = 0,
    surfaceId = 0,
    terrainDependencyHash = "terrain-" .. versionId,
    facing = "south",
    playerData = {
      profile = {
        name = "GOLD",
        gender = 0,
        trainerId = 0,
        money = 3000,
        badges = {},
        nationalDex = false,
        runningShoes = false,
        runningShoesLock = false,
        rivalName = "Silver",
      },
      options = { textFrame = 0, textSpeed = "mid" },
    },
    fieldTravel = { lastHealSpawn = "SPAWN_NEW_BARK" },
    fashionCase = require("libs.hgss.src.save.FashionCaseState").empty(),
    world = { flags = {}, variables = {}, objects = {}, rng = { state = 1, calls = 0 } },
    scripts = {},
    auxiliaryUi = { requested = "shown", state = "shown" },
    audio = {},
    mons = MonsSave.empty(7),
    bag = BagSave.empty(),
    mart = MartSave.empty(),
    mailbox = require("libs.hgss.src.save.Mailbox").new():capture(),
    photoAlbum = require("libs.hgss.src.save.PhotoAlbum").new():capture(),
    encounters = EncounterSave.initial(),
    pokedex = PokedexSave.initial(),
  }
end

-- The selected epoch's installed generated view for a scenario that drives
-- production composition directly: the members of the runner-prepared
-- snapshot become one private resident reader, exactly the view a boot
-- installs. No loose generated file is consulted.
local preparedReader = nil

local function preparedGeneratedView(versionId)
  if preparedReader ~= nil then
    return preparedReader
  end
  local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
  preparedReader = GeneratedCacheFixture.reader(versionId)
  return preparedReader
end

-- The selected CPU runtime the route borrows, over the same installed view.
local function selectedRuntime(versionId)
  local AssetPreparationQueue = require("libs.hgss.src.presentation.AssetPreparationQueue")
  local ResidentAssetCache = require("libs.hgss.src.field.ResidentAssetCache")
  local cacheFs = preparedGeneratedView(versionId)
  local decoded = ResidentAssetCache.new({
    idleByteLimit = 64 * 1024 * 1024,
    release = function(value)
      value:release()
    end,
  })
  return cacheFs,
    {
      cacheFs = cacheFs,
      decoded = decoded,
      preparationQueue = AssetPreparationQueue.new(cacheFs, { decoded = decoded }),
    }
end

local function isolatedStore()
  return GameSaveStore.new(SaveFs.global(FakeCache.new()))
end

local function withRouteSpies(store, fieldFactory, fn)
  local original = {
    storeNew = GameSaveStore.new,
    fieldNew = FieldState.new,
    apply = NewGameInitialization.apply,
  }
  rawset(GameSaveStore, "new", function()
    return store
  end)
  FieldState.new = fieldFactory
  local ok, err = pcall(fn)
  rawset(GameSaveStore, "new", original.storeNew)
  FieldState.new = original.fieldNew
  if not ok then
    error(err, 0)
  end
end

local function withApplySpy(fn)
  local original = NewGameInitialization.apply
  local calls = {}
  rawset(NewGameInitialization, "apply", function(candidate, ...)
    calls[#calls + 1] = candidate
    return original(candidate, ...)
  end)
  local ok, err = pcall(fn, calls)
  rawset(NewGameInitialization, "apply", original)
  if not ok then
    error(err, 0)
  end
end

-- Counts production planning-loader constructions through the real
-- FieldMapLoader owner. The caller restores the constructor once its flow
-- completes; every scenario below restores on both pass and failure paths.
local function countLoaderBuilds()
  local original = FieldMapLoader.new
  local builds = 0
  rawset(FieldMapLoader, "new", function(...)
    builds = builds + 1
    return original(...)
  end)
  return function()
    rawset(FieldMapLoader, "new", original)
  end, function()
    return builds
  end
end

local function pumpGame(game, ticks)
  for _ = 1, ticks do
    game:update(1 / 60)
    game:draw()
  end
end

-- Snapshot of the Continue handoff gates for timeout diagnostics: planning
-- and runtime readiness, the drawn loader frame, and the staged
-- destination's progress (scene task vs. outdoor physical coverage).
-- Reads only, never advances, so a stalled handoff reports instead of
-- hanging silently behind a bare frame count.
local function describeContinueGates(game)
  local ok, snapshot = pcall(function()
    local state = game.state
    if type(state) ~= "table" or state.kind == nil then
      return "game is no longer in preparation"
    end
    local parts = {
      "phase=" .. tostring(state.phase),
      "planning=" .. tostring(state.planningReady),
      "runtime=" .. tostring(state.runtimeReady),
      "draw=" .. tostring(state.drawObserved),
      "loader=" .. tostring(state.loader ~= nil),
      "transferred=" .. tostring(state.transferred),
    }
    local entry = state.preparedEntry
    if entry == nil then
      parts[#parts + 1] = "entry=missing"
      return table.concat(parts, " ")
    end
    parts[#parts + 1] = "entryReady=" .. tostring(entry._ready)
    parts[#parts + 1] = "entryFailure=" .. tostring(entry._failure)
    local coverage = entry._coverageTask
    if coverage == nil then
      parts[#parts + 1] = "coverage=none"
      if entry._task ~= nil then
        parts[#parts + 1] = "sceneReady=" .. tostring(entry._task:isReady())
      end
      return table.concat(parts, " ")
    end
    local total = 0
    if type(coverage._descriptors) == "table" then
      total = #coverage._descriptors
    end
    parts[#parts + 1] = "coverage=" .. tostring(coverage._nextIndex) .. "/" .. tostring(total)
    local pending = coverage._pending
    if pending ~= nil then
      parts[#parts + 1] = "cellPhase=" .. tostring(pending.phase)
    end
    return table.concat(parts, " ")
  end)
  if not ok then
    return "gate snapshot unavailable: " .. tostring(snapshot)
  end
  return snapshot
end

function T.tests.continue_loads_early_and_overlaps_geometry_before_transfer()
  local versionId = AcceptanceHarness.defaultVersion()
  local store = isolatedStore()
  local saveId = store:reserve()
  store:publishFirst(seedRecord(saveId, versionId))
  local listedBefore = store:listMetadata()
  local loads = {}
  local originalLoad = store.load
  store.load = function(self, id)
    loads[#loads + 1] = id
    return originalLoad(self, id)
  end

  local fieldCalls = {}
  local entered = nil
  local planningReady, runtimeReady, geometryReady = false, false, false
  local requestedMaps = {}
  local requestedMilestones = {}
  local host = {
    requestStartupWalker = function(urgency)
      Assert.equal(urgency, "near")
      return false
    end,
    requestMilestone = function(name, _)
      requestedMilestones[#requestedMilestones + 1] = name
      if name == "new-game-intro" then
        -- Menu-installed speculative prefetch stays pending here: Continue
        -- must reach field on entry planning and runtime readiness alone.
        return false
      end
      Assert.isTrue(
        name == "field-planning" or name == "field-runtime",
        "Continue awaits only entry planning and the field runtime"
      )
      if name == "field-planning" then
        return planningReady
      end
      return runtimeReady
    end,
    requestField = function(mapId, urgency)
      requestedMaps[#requestedMaps + 1] = { mapId = mapId, urgency = urgency }
      if geometryReady then
        return true
      end
      return false
    end,
    requestLogicalField = function(_, _)
      if geometryReady then
        return true
      end
      return false
    end,
    ensureLogicalField = function(_, _)
      if geometryReady then
        return true
      end
      return false
    end,
    ensureField = function(_)
      return true
    end,
    requestCell = function(_)
      return true
    end,
    ensureCell = function(_)
      return true
    end,
  }
  withRouteSpies(store, function(record, _)
    fieldCalls[#fieldCalls + 1] = record
    entered = { dispose = function() end }
    return entered
  end, function()
    local stopCounting, loaderBuilds = countLoaderBuilds()
    local cacheFs, assetRuntime = selectedRuntime(versionId)
    local game = HgssGame.new({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      startupPairIndex = 1,
      entry = { kind = "continue", saveId = saveId },
      onExit = function() end,
      derivedAssets = host,
    })
    local ok, err = pcall(function()
      Assert.equal(#fieldCalls, 0, "Continue enters field only through the running state")
      Assert.deepEqual(loads, {}, "nothing loads before the first update")
      pumpGame(game, 5)
      Assert.deepEqual(loads, { saveId }, "the save loads once on early updates while entry planning is still pending")
      Assert.equal(#fieldCalls, 0, "pending entry planning does not enter field")
      Assert.equal(loaderBuilds(), 0, "pending entry planning never constructs the production planning loader")
      pumpGame(game, 5)
      Assert.deepEqual(loads, { saveId }, "pending updates never reload the save")
      Assert.equal(#fieldCalls, 0, "pending entry planning still does not enter field")
      planningReady = true
      local waited = 0
      while loaderBuilds() == 0 and waited < 60 do
        game:update(1 / 60)
        game:draw()
        waited = waited + 1
      end
      Assert.equal(loaderBuilds(), 1, "entry planning constructs the staged entry loader exactly once")
      Assert.deepEqual(loads, { saveId }, "planning readiness never reloads the save")
      Assert.equal(#fieldCalls, 0, "field begins only after location geometry and runtime are both ready")
      waited = 0
      while #requestedMaps == 0 and waited < 60 do
        game:update(1 / 60)
        game:draw()
        waited = waited + 1
      end
      Assert.isTrue(#requestedMaps >= 1, "the saved location geometry is requested once entry planning is ready")
      Assert.equal(#fieldCalls, 0, "the demanded destination waits while the field runtime is still pending")
      local requiredIds, nearIds = {}, {}
      for _, demand in ipairs(requestedMaps) do
        if demand.urgency == "required" then
          requiredIds[demand.mapId] = true
        else
          nearIds[demand.mapId] = true
        end
      end
      Assert.isTrue(requiredIds[60], "the saved destination is demanded required")
      for mapId in pairs(requiredIds) do
        Assert.equal(mapId, 60, "only the saved destination is a required transition gate")
      end
      Assert.isTrue(nearIds[60] == nil, "the destination itself is never a near prefetch")
      local nearCount = 0
      for _ in pairs(nearIds) do
        nearCount = nearCount + 1
      end
      Assert.isTrue(nearCount <= 8, "neighbor visuals stay a bounded halo, never a corpus walk")
      geometryReady = true
      runtimeReady = true
      waited = 0
      -- The staged Continue destination transfers its resident scene plus
      -- the outdoor physical coverage through the single-slot preparation
      -- worker, so the commit waits on worker-backed staging instead of a
      -- fixed frame count: worker throughput varies with machine load, so
      -- the loop holds while coverage keeps advancing and only a genuine
      -- stall (no coverage progress for 600 ticks) or an absurd total
      -- breaks it, with the diagnostics naming the pending gate.
      local function coverageProgress()
        local okProgress, progress = pcall(function()
          local coverage = game.state.preparedEntry._coverageTask
          if coverage == nil then
            return "scene"
          end
          local phase = coverage._pending and coverage._pending.phase or "none"
          return tostring(coverage._nextIndex) .. "/" .. tostring(phase)
        end)
        return okProgress and progress or "scene"
      end
      local lastProgress = coverageProgress()
      local stalled = 0
      while #fieldCalls == 0 and waited < 20000 and stalled < 600 do
        game:update(1 / 60)
        game:draw()
        waited = waited + 1
        local progress = coverageProgress()
        if progress == "scene" then
          -- The resident scene is still staging; coverage has not begun, so
          -- the stall window only applies once a coverage task exists.
          lastProgress = progress
          stalled = 0
        elseif progress ~= lastProgress then
          lastProgress = progress
          stalled = 0
        else
          stalled = stalled + 1
        end
      end
      Assert.equal(
        #fieldCalls,
        1,
        "field entry commits once geometry and runtime are both ready (" .. describeContinueGates(game) .. ")"
      )
      Assert.equal(fieldCalls[1].saveId, saveId, "field receives the early loaded record")
      Assert.equal(game.state, entered, "the committed field becomes the running state")
      Assert.deepEqual(store:listMetadata(), listedBefore, "Continue mutates neither the catalog nor any payload")
      -- One loader by design for Continue: FieldPreparationState retains a
      -- planning loader only for New Game; the staged PreparedFieldEntry
      -- owns the single loader and the transfer moves it into the field,
      -- so settling rebuilds nothing.
      Assert.equal(loaderBuilds(), 1, "settling keeps the single staged entry loader and rebuilds nothing")
    end)
    game:dispose()
    stopCounting()
    if not ok then
      error(err, 0)
    end
  end)
end

local OAK_INTERACTIVE = {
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

local function completeOak(game, oakState, onBlack)
  -- The real handoff finalizes only after its full-black frame is
  -- presented: draw calls stay stubbed at the host boundary (no GPU work)
  -- while the production renderer observes the presented frame. The
  -- optional onBlack hook runs on every black-frame tick so a caller can
  -- stage derived readiness mid-handoff and prove the gate holds first.
  local originalDraw = love.graphics.draw
  rawset(love.graphics, "draw", function()
    return nil
  end)
  local ok, completed = pcall(function()
    for _ = 1, 3600 do
      if game.state ~= oakState then
        return true
      end
      local view = oakState:view()
      if view.phase == "name_edit" then
        -- The current naming screen inserts typed glyphs and submits only
        -- on Start; confirming a cell never submits. The submit settles
        -- only after its OK press plays out, so the game keeps ticking.
        if view.name ~= "GOLD" then
          game:textinput("GOLD")
        end
        game:gamepadpressed(JOYSTICK, "start")
        game:gamepadreleased(JOYSTICK, "start")
        game:update(1 / 60)
      elseif OAK_INTERACTIVE[view.phase] then
        game:gamepadpressed(JOYSTICK, "a")
        game:gamepadreleased(JOYSTICK, "a")
      else
        if view.phase == "handoff_black" then
          game:draw()
          if onBlack ~= nil then
            onBlack()
          end
        end
        game:update(1 / 60)
      end
    end
    return false
  end)
  love.graphics.draw = originalDraw
  if not ok then
    error(completed, 0)
  end
  return completed
end

function T.tests.new_game_holds_the_finalized_handoff_until_readiness_and_geometry_are_ready()
  local versionId = AcceptanceHarness.defaultVersion()
  local store = isolatedStore()
  local fieldCalls = {}
  local requested = { milestones = {}, milestoneDemands = {}, maps = {}, pages = 0 }
  local planningReady, runtimeReady, geometryReady, introReady = false, false, false, false
  local host = {
    requestStartupWalker = function(urgency)
      Assert.equal(urgency, "near")
      return false
    end,
    requestMilestone = function(name, urgency)
      requested.milestones[#requested.milestones + 1] = name
      requested.milestoneDemands[#requested.milestoneDemands + 1] = { name = name, urgency = urgency }
      if name == "new-game-intro" and introReady then
        return true
      end
      if name == "field-planning" and planningReady then
        return true
      end
      if name == "field-runtime" and runtimeReady then
        return true
      end
      return false
    end,
    milestoneStatus = function(name, _)
      if name == "new-game-intro" and introReady then
        return { state = "ready", ready = 1, total = 1 }
      end
      return { state = "pending", ready = 0, total = nil }
    end,
    requestField = function(mapId, urgency)
      requested.maps[#requested.maps + 1] = { mapId = mapId, urgency = urgency }
      if geometryReady then
        return true
      end
      return false
    end,
    requestLogicalField = function(_, _)
      if geometryReady then
        return true
      end
      return false
    end,
    -- The staged bedroom load asserts the semantic readiness edge
    -- through the same ensure seam production cache services provide
    -- (InteractiveCacheBuild/DerivedAssetProvisioner); it follows the
    -- logical closure, never the full visual demand.
    ensureLogicalField = function(_, _)
      if geometryReady then
        return true
      end
      return false
    end,
    ensureField = function(_)
      return true
    end,
    requestCell = function(_)
      return true
    end,
    ensureCell = function(_)
      return true
    end,
    requestMonPortraitPage = function(_)
      requested.pages = requested.pages + 1
      return true
    end,
  }
  local audio = FakeAudioOutput.new()
  local originalCompose = OakIntroComposition.compose
  rawset(OakIntroComposition, "compose", function(options)
    local input = {}
    for key, value in pairs(options) do
      input[key] = value
    end
    input.audioOutput = { audio = audio.audio, sound = audio.sound }
    input.clock = {
      nowLocal = function()
        return { year = 2026, month = 8, day = 22, hour = 12, minute = 0, second = 0 }
      end,
    }
    input.randomU32 = function()
      return 0x12345678
    end
    return originalCompose(input)
  end)
  local okCompose, errCompose = pcall(function()
    withApplySpy(function(applyCalls)
      withRouteSpies(store, function(record, _)
        fieldCalls[#fieldCalls + 1] = record
        return { dispose = function() end }
      end, function()
        local stopCounting, loaderBuilds = countLoaderBuilds()
        local originalPreparationNew = FieldPreparationState.new
        local preparationBuilds = 0
        rawset(FieldPreparationState, "new", function(...)
          preparationBuilds = preparationBuilds + 1
          return originalPreparationNew(...)
        end)
        local function preparationCalls()
          return preparationBuilds
        end
        local cacheFs, assetRuntime = selectedRuntime(versionId)
        local game = HgssGame.new({
          versionId = versionId,
          cacheFs = cacheFs,
          assetRuntime = assetRuntime,
          startupPairIndex = 1,
          entry = { kind = "new_game" },
          onExit = function() end,
          derivedAssets = host,
        })
        local ok, err = pcall(function()
          game:update(1 / 60)
          Assert.deepEqual(
            requested.milestoneDemands[1],
            { name = "new-game-intro", urgency = "required" },
            "the explicit New Game entry requests its intro closure as required"
          )
          Assert.isNil(game.state.view, "New Game waits in preparation while the intro closure is pending")
          -- The entry gate covers the intro, planning, and runtime
          -- closures Oak and the handoff need eagerly; only the
          -- map-geometry edge stays pending until the black handoff.
          introReady = true
          planningReady = true
          runtimeReady = true
          local oakState = nil
          local waited = 0
          while oakState == nil and waited < 120 do
            game:update(1 / 60)
            game:draw()
            waited = waited + 1
            if game.state.view ~= nil then
              oakState = game.state
            end
          end
          oakState = assert(oakState, "New Game composes Oak once the intro closure is ready")
          Assert.equal(requested.pages, 0, "Oak starts without awaiting unrelated portrait pages")
          -- The prepared entry stages the real bedroom while the intro
          -- runs, so the derived closure is enrolled during Oak rather
          -- than after finalization. The old metadata-prewarm schedule
          -- (post-handoff planning loader, near field-planning demand)
          -- no longer exists. Readiness flips only once the handoff
          -- itself is black: the gate must hold the finalized handoff
          -- while the staged entry is pending, then release it.
          local blackTicks = 0
          local heldObserved = false
          local function onBlack()
            blackTicks = blackTicks + 1
            if blackTicks == 10 then
              Assert.equal(game.state, oakState, "the black handoff holds while the staged entry is pending")
              Assert.equal(#fieldCalls, 0, "no field constructs before the staged bedroom is resident")
              Assert.equal(loaderBuilds(), 1, "the entry owns its loader while the staged load is pending")
              heldObserved = true
              planningReady = true
              runtimeReady = true
              geometryReady = true
            end
          end
          Assert.isTrue(completeOak(game, oakState, onBlack), "the real Oak intro finalizes its candidate")
          Assert.isTrue(heldObserved, "the handoff reached black and proved the hold before release")
          Assert.equal(#applyCalls, 1, "finalization applies exactly once to the Oak candidate")
          local finalized = applyCalls[1]
          Assert.equal(assert(finalized.playerData and finalized.playerData.profile).name, "GOLD")
          Assert.equal(#fieldCalls, 1, "Oak hands directly to field with no post-Oak preparation state")
          Assert.equal(preparationCalls(), 0, "the handoff never installs a preparation state")
          Assert.equal(loaderBuilds(), 1, "the bedroom loader is built once during Oak and adopted, never rebuilt")
          local requiredMaps, nearMaps = {}, {}
          for _, demand in ipairs(requested.maps) do
            if demand.urgency == "required" then
              requiredMaps[demand.mapId] = true
            else
              nearMaps[demand.mapId] = true
            end
          end
          local requiredCount, nearCount = 0, 0
          for _ in pairs(requiredMaps) do
            requiredCount = requiredCount + 1
          end
          for _ in pairs(nearMaps) do
            nearCount = nearCount + 1
          end
          Assert.equal(requiredCount, 1, "only the initial location geometry is a required gate")
          Assert.isTrue(nearCount <= 8, "neighbor visuals stay a bounded halo, never a corpus walk")
          Assert.equal(requested.pages, 0, "unrelated portrait pages remain sweep while entering field")
          pumpGame(game, 5)
          Assert.equal(#fieldCalls, 1, "settling never constructs field again")
          Assert.equal(#applyCalls, 1, "waiting never applies initialization again")
          Assert.equal(loaderBuilds(), 1, "settling never rebuilds the production map loader")
        end)
        game:dispose()
        stopCounting()
        rawset(FieldPreparationState, "new", originalPreparationNew)
        if not ok then
          error(err, 0)
        end
      end)
    end)
  end)
  rawset(OakIntroComposition, "compose", originalCompose)
  if not okCompose then
    error(errCompose, 0)
  end
end

local function labHarness()
  return AcceptanceHarness.new({
    gameFactory = function(versionId, map)
      local location = { mapSymbol = map or "MAP_NEW_BARK_ELMS_LAB_1F", fieldX = 4, fieldZ = 13, facing = "north" }
      if map == "MAP_NEW_BARK" then
        -- Fresh-save locations are map-local: the runtime adds the scene
        -- origin, so the town door approach (global 695,397 under origin
        -- 672,384) boots as local 23,13.
        location = { mapSymbol = map, fieldX = 23, fieldZ = 13, facing = "north" }
      end
      return FinalizedGameFixture.build(versionId, { location = location })
    end,
  })
end

local function recordsNamed(game, name)
  local records = {}
  for _, record in ipairs(game:hostEvents().records) do
    if record.name == name then
      records[#records + 1] = record
    end
  end
  return records
end

-- Drives the open chooser's presentation preparation through the exact
-- production seam the running field advances once per frame
-- (FieldState:_advanceStarterPreparation ->
-- StarterChoiceState:advancePresentationPreparation): the live runtime's own
-- chooser with its borrowed queue and the semantic host that gates the
-- actual portrait pages. The graphics backend is a host-boundary placeholder;
-- headless acceptance never reaches upload (the render trap owns that
-- boundary). No field state is assembled here.
local function pumpDemand(game, host)
  local starter = game.runtime.starterChoice
  if starter == nil or not starter:isActive() or starter:isPresentationReady() then
    return
  end
  local ok, err = pcall(function()
    starter:advancePresentationPreparation({
      assetPreparation = game.runtime.assetPreparation,
      decoded = assert(game.runtime.decoded, "the chooser presentation borrows the selected decoded owner"),
      gxRenderer = {},
      derivedAssets = host,
    }, 1)
  end)
  if not ok then
    -- The headless acceptance harness owns GPU upload through its render
    -- trap, so the first mesh/image realization step always refuses here
    -- while the page poll above it has already run: page interest is
    -- observed, uploads stay blocked. Only that harness-boundary refusal is
    -- tolerated; any other preparation failure (absent page, missing bytes)
    -- still fails the journey loudly.
    Assert.isTrue(
      tostring(err):find("acceptance runtime attempted love.graphics.", 1, true) ~= nil,
      "presentation preparation fails only at the harness render boundary: " .. tostring(err)
    )
  end
end

local function pump(game, ticks, stop, modal, demandHost)
  for tick = 1, ticks do
    if game.runtime.errorText then
      return { fault = game.runtime.errorText }
    end
    if stop ~= nil and stop() then
      return { stopped = true }
    end
    local snapshot = game:snapshot()
    if snapshot.dialogue.modal then
      game.runtime:pressAction()
      game:step()
      game.runtime:releaseAction()
    elseif modal == true and snapshot.fieldLocked and tick % 3 == 0 then
      game.runtime:pressAction()
      game:step()
      game.runtime:releaseAction()
    elseif modal == true and snapshot.fieldLocked and tick % 12 == 0 then
      game:move("right")
    else
      game:step()
    end
    if demandHost ~= nil then
      pumpDemand(game, demandHost)
    end
  end
  if stop ~= nil and stop() then
    return { stopped = true }
  end
  return { stopped = false }
end

local function passHost()
  return {
    requestMilestone = function()
      return true
    end,
    requestField = function()
      return true
    end,
    ensureField = function()
      return true
    end,
    requestCell = function()
      return true
    end,
    ensureCell = function()
      return true
    end,
    requestMonPortraitPage = function()
      return true
    end,
    requestLogicalField = function()
      return true
    end,
    ensureLogicalField = function()
      return true
    end,
  }
end

function T.tests.warp_waits_under_cover_then_commits_once()
  Assert.isTrue(
    type(FieldMapLoader.requestWarp) == "function",
    "warp waits under cover while destination artifacts compile"
  )
  local versionId = AcceptanceHarness.defaultVersion()
  local pendingAll = false
  local host = passHost()
  function host.requestField(_, _)
    if pendingAll then
      return false
    end
    return true
  end
  function host.requestCell(_, _)
    if pendingAll then
      return false
    end
    return true
  end
  local game = labHarness():boot({
    versionId = versionId,
    map = "MAP_NEW_BARK",
    save = "fresh",
    fieldOptions = {
      derivedAssets = host,
      cacheFs = preparedGeneratedView(versionId),
      recordingScriptHosts = true,
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    local source = assert(game.runtime.runtimeMap, "the source map is live before the warp")
    local sourceSymbol = assert(source.mapSymbol, "the source map carries its symbol")
    game:moveTo({ fieldX = 695, fieldZ = 397 })
    game:step({ direction = "north" })
    local started = game:advanceUntil("the door warp starts", function()
      return game:snapshot().transition.phase ~= "idle"
    end, 120)
    Assert.notNil(started, "stepping into the production door starts a warp")
    pendingAll = true
    for _ = 1, 30 do
      game:step()
      Assert.equal(
        game.runtime.runtimeMap.mapSymbol,
        sourceSymbol,
        "source ownership stays live while the destination compiles"
      )
      Assert.isTrue(
        game:snapshot().transition.phase ~= "idle",
        "the covered transition holds instead of committing or aborting"
      )
    end
    pendingAll = false
    local destination = game:waitForTransition()
    Assert.notNil(destination, "the held warp commits once its destination is ready")
    Assert.isTrue(
      game.runtime.runtimeMap.mapSymbol ~= sourceSymbol,
      "the committed destination replaces the held source exactly once"
    )
    Assert.equal(game:renderAttempts(), 0, "warp acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function standNextTo(game, actorId)
  local actors = game:snapshot().actors
  local target = assert(actors[actorId], "actor is not visible: " .. actorId)
  local player = game:snapshot().player
  local function directionToward(fromX, fromZ, toX, toZ)
    if toX > fromX then
      return "east"
    end
    if toX < fromX then
      return "west"
    end
    if toZ > fromZ then
      return "south"
    end
    return "north"
  end
  local routed = false
  for _, tile in ipairs({
    { fieldX = target.fieldX + 1, fieldZ = target.fieldZ },
    { fieldX = target.fieldX - 1, fieldZ = target.fieldZ },
    { fieldX = target.fieldX, fieldZ = target.fieldZ + 1 },
    { fieldX = target.fieldX, fieldZ = target.fieldZ - 1 },
  }) do
    local ok = pcall(function()
      game:moveTo(tile)
    end)
    if ok then
      local now = game:snapshot()
      local distance = math.abs(now.player.fieldX - target.fieldX) + math.abs(now.player.fieldZ - target.fieldZ)
      if distance == 1 then
        routed = true
        player = now.player
        break
      end
    end
  end
  Assert.isTrue(routed, "production movement must reach a tile adjacent to " .. actorId)
  game:face(directionToward(player.fieldX, player.fieldZ, target.fieldX, target.fieldZ))
end

local ELM_SCRIPT = "vanilla.hgss.scr_seq.0843.script_000"
local STARTER_SCRIPT = "vanilla.hgss.scr_seq.0843.script_012"

local function openLabChooser(game)
  game:waitForFieldEntry()
  game:moveTo({ fieldX = 4, fieldZ = 10 })
  game:advanceUntil("the welcome scene starts", function()
    return #recordsNamed(game, "script.started") > 0
  end, 60)
  local starts = recordsNamed(game, "script.started")
  local welcomeScriptId = starts[#starts].payload.scriptId
  local welcome = pump(game, 1500, function()
    for _, record in ipairs(recordsNamed(game, "script.ended")) do
      if record.payload.scriptId == welcomeScriptId then
        return record.payload.completed == true
      end
    end
    return false
  end)
  Assert.isNil(welcome.fault, "the welcome scene must run without a runtime fault")
  Assert.isTrue(welcome.stopped, "the welcome scene must conclude before starter choice")
  local elmActor = nil
  do
    local actorIds = {}
    for actorId in pairs(game:snapshot().actors) do
      if not actorId:find("player", 1, true) then
        actorIds[#actorIds + 1] = actorId
      end
    end
    table.sort(actorIds)
    for _, actorId in ipairs(actorIds) do
      local ok = pcall(standNextTo, game, actorId)
      if ok then
        game:pressAction()
        if game:interaction().scriptId == ELM_SCRIPT then
          elmActor = actorId
          break
        end
        local drained = pump(game, 200, function()
          return not game:snapshot().dialogue.modal
        end)
        if drained.fault ~= nil then
          error("runtime fault while driving " .. actorId .. ": " .. tostring(drained.fault))
        end
      end
    end
  end
  Assert.notNil(elmActor, "Elm must start his generated dispatcher script")
  local elmDone = pump(game, 1500, function()
    for _, record in ipairs(recordsNamed(game, "script.ended")) do
      if record.payload.scriptId == ELM_SCRIPT then
        return record.payload.completed == true
      end
    end
    return false
  end)
  Assert.isNil(elmDone.fault, "Elm's dispatcher must run without a runtime fault")
  Assert.isTrue(elmDone.stopped, "Elm's dispatcher must conclude before the table owns the choice")
  local triggered = false
  for _, tile in ipairs({
    { fieldX = 8, fieldZ = 5 },
    { fieldX = 7, fieldZ = 4 },
    { fieldX = 9, fieldZ = 4 },
    { fieldX = 8, fieldZ = 3 },
  }) do
    if not triggered then
      local ok = pcall(function()
        game:moveTo(tile)
      end)
      if ok then
        for _, facing in ipairs({ "north", "south", "east", "west" }) do
          if not triggered then
            game:face(facing)
            game:pressAction()
            if game:interaction().scriptId == STARTER_SCRIPT then
              triggered = true
            end
          end
        end
      end
    end
  end
  Assert.isTrue(triggered, "the ball table must start the generated starter script")
  local opened = pump(game, 1200, function()
    local chooser = game.runtime.starterChoice
    return chooser ~= nil and chooser:isActive()
  end, true)
  Assert.isNil(opened.fault, "the starter flow must run without a runtime fault")
  Assert.isTrue(opened.stopped, "the starter chooser must open through the generated script")
  return assert(game.runtime.starterChoice, "the open chooser is owned by the runtime")
end

local function pageHost()
  local host = passHost()
  host.pagesPending = true
  host.pageRequests = {}
  host.pagesServed = {}
  function host.requestMonPortraitPage(pageId, _)
    host.pageRequests[#host.pageRequests + 1] = pageId
    if host.pagesPending then
      return false
    end
    host.pagesServed[pageId] = true
    return true
  end
  return host
end

local function distinctPages(requests)
  local seen, out = {}, {}
  for _, pageId in ipairs(requests) do
    if not seen[pageId] then
      seen[pageId] = true
      out[#out + 1] = pageId
    end
  end
  table.sort(out)
  return out
end

local function customizedCandidates()
  local origin = { trainerId = 1 }
  return {
    { species = "ABRA", form = 0, personality = 0x11111111, origin = origin },
    { species = "PIDGEY", form = 0, personality = 0x22222222, origin = origin },
    { species = "RATTATA", form = 0, personality = 0x33333333, origin = origin },
  }
end

function T.tests.actual_candidate_pages_are_demand_loaded_and_close_drops_interest()
  local versionId = AcceptanceHarness.defaultVersion()
  local host = pageHost()
  local game = labHarness():boot({
    versionId = versionId,
    save = "fresh",
    fieldOptions = {
      derivedAssets = host,
      cacheFs = preparedGeneratedView(versionId),
      recordingScriptHosts = true,
    },
  })
  local ok, err = xpcall(function()
    local chooser = openLabChooser(game)
    -- No modal action presses while the choice is under observation: presses
    -- would confirm the retail-timed controller and complete the choice
    -- before the close below, voiding the drop-interest premise. Demand and
    -- preparation still advance every tick.
    pump(game, 60, nil, false, host)
    Assert.isFalse(
      chooser:isPresentationReady(),
      "the chooser holds its input until the actual portrait pages are ready"
    )
    local trioPages = distinctPages(host.pageRequests)
    Assert.isTrue(#trioPages >= 1, "only the actual candidates pages are requested before presentation")
    Assert.isTrue(#trioPages <= 3, "no absent page reaches preparation")
    chooser:close()
    Assert.isFalse(chooser:isActive(), "closing the chooser releases its presentation")
    host.pagesPending = false
    -- No runtime steps while closed: the live starter task re-presents a
    -- yanked chooser on its next poll (ChooseStarterTask.poll reopens while
    -- its own close hasn't run), so stepping here would reopen the trio
    -- before the manual reopen below. Advance only preparation, exactly what
    -- production pumping does on an inactive chooser (a no-op), while the
    -- host reports the old pages ready.
    for _ = 1, 30 do
      pumpDemand(game, host)
    end
    Assert.isFalse(chooser:isPresentationReady(), "a closed chooser receives no late page resources")
    host.pagesPending = true
    local reopened = assert(game.runtime.starterChoice, "the starter choice task stays live while closed")
    reopened:open(0, customizedCandidates())
    -- Same press-free pumping as above: the reopened choice must stay
    -- pending so its page demand (not a completed dismissal) is observed.
    pump(game, 60, nil, false, host)
    Assert.isFalse(reopened:isPresentationReady(), "the reopened chooser waits for its own customized pages")
    local bothPages = distinctPages(host.pageRequests)
    Assert.isTrue(
      #bothPages > #trioPages,
      "reopening requests the new candidates pages instead of reusing closed interest"
    )
    host.pagesPending = false
    -- Drawable readiness needs GPU uploads, which this harness forbids by
    -- construction (renderAttempts stays 0 below); that gate is proved by
    -- the graphics-capable preparation suites instead. Here the journey
    -- proves every reopened demand actually served: the host serves a page
    -- exactly when the session would report it ready.
    local servedFrom = #host.pageRequests
    local ready = pump(game, 600, function()
      for index = servedFrom + 1, #host.pageRequests do
        if not host.pagesServed[host.pageRequests[index]] then
          return false
        end
      end
      return #host.pageRequests > servedFrom
    end, false, host)
    Assert.isNil(ready.fault, "page loading must resolve without a runtime fault")
    Assert.isTrue(ready.stopped, "the reopened chooser loads its actual pages without a runtime fault")
    -- No renderAttempts assertion here by construction: loading advances
    -- preparation up to GPU realization, and every love.graphics call in
    -- this harness trips the render trap (which stays installed, so no
    -- visual claim can pass silently). Drawable realization itself is
    -- proved by the graphics-capable preparation suites instead.
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

-- The selected epoch's resident bytes carry the whole playable closure while
-- the background snapshot writer cannot persist anything: the existing New
-- Game closure becomes ready, first play is recorded as an installed fact, the
-- prepared New Bark field loads, and its friend-house sign reads generated
-- message text through production message composition. Only host boundaries
-- are faked (save-root location, script/audio hosts, clock, random), the cache
-- service/controller/graph and the field are production composition, nothing
-- renders, and the main thread performs no generated write.
local SNAPSHOT_OUTPUT = "heartgold/cache.zip.new"

-- The writer's own output path, occupied by a directory that holds one file:
-- a real filesystem condition no Lua state can remove, so the block reaches the
-- controller's writer as well as this process.
local function occupySnapshotOutput()
  love.filesystem.createDirectory(SNAPSHOT_OUTPUT)
  Assert.isTrue(
    love.filesystem.write(SNAPSHOT_OUTPUT .. "/held", "the snapshot writer cannot open its output"),
    "the scenario occupies the snapshot writer's output path"
  )
end

local function releaseSnapshotOutput()
  love.filesystem.remove(SNAPSHOT_OUTPUT .. "/held")
  love.filesystem.remove(SNAPSHOT_OUTPUT)
end

local function generatedWritesSince(size, writes)
  local found = 0
  for index = size + 1, #writes do
    local path = writes[index]
    if
      type(path) == "string"
      and path:sub(1, #"heartgold") == "heartgold"
      and path:sub(1, #SNAPSHOT_OUTPUT) ~= SNAPSHOT_OUTPUT
    then
      found = found + 1
    end
  end
  return found
end

local SIGN_TEXT_SCRIPT = "vanilla.hgss.scr_seq.0842.script_016"
local TOWN = "MAP_NEW_BARK"

local function signpostGlyphText(game)
  local parts = {}
  for _, line in ipairs(game.runtime.signpost:status().visibleLines) do
    for _, token in ipairs(line) do
      if token.kind == "glyph" then
        parts[#parts + 1] = token.text
      end
    end
  end
  return table.concat(parts)
end

function T.tests.first_play_and_field_dialogue_hold_while_snapshot_persistence_is_blocked()
  local versionId = AcceptanceHarness.defaultVersion()
  local CacheService = require("app.src.CacheService")
  local DerivedAssetProvisioner = require("app.src.DerivedAssetProvisioner")
  local FieldMessageProvider = require("libs.hgss.src.interaction.FieldMessageProvider")
  local writes = {}
  local realWrite = love.filesystem.write
  love.filesystem.write = function(path, ...)
    writes[#writes + 1] = path
    return realWrite(path, ...)
  end
  occupySnapshotOutput()
  local runtime = require("portemon.runtime")
  local ProducerFingerprint = require("romdump.src.ProducerFingerprint")
  local receipt = assert(ProducerFingerprint.current(true, runtime.info()))
  local producer = runtime.newProducer()
  local service = assert(
    CacheService.new({ producer = producer, receipt = receipt }),
    "the composed service owns the native producer session"
  )
  local provisioner = DerivedAssetProvisioner.new({
    service = service,
    versionId = versionId,
    development = true,
    developmentRepositoryRoot = love.filesystem.getSourceBaseDirectory(),
  })
  local preparation = nil
  local game = nil
  local ok, err = xpcall(function()
    preparation = assert(HgssGame.newFirstPlayCachePreparation({
      versionId = versionId,
      derivedAssets = provisioner:gameHost(),
    }))
    local ready = false
    local deadline = love.timer.getTime() + 900
    while love.timer.getTime() < deadline do
      service:update()
      local settled, failure = preparation:poll()
      Assert.isNil(
        failure,
        "the New Game closure reports no failure while persistence is blocked: " .. tostring(failure)
      )
      if settled then
        ready = true
        break
      end
      love.timer.sleep(0.01)
    end
    Assert.isTrue(ready, "the New Game closure becomes ready while the snapshot writer cannot persist")
    Assert.equal(
      type(provisioner.getCacheFs),
      "function",
      "the selected epoch exposes no installed generated view, so playable assets can only come from generated disk files"
    )
    local reader = assert(provisioner:getCacheFs(), "the ready epoch exposes its installed generated view")
    service:recordFirstPlay(provisioner.epoch)
    local firstPlayRecorded = false
    local firstPlayDeadline = love.timer.getTime() + 120
    while love.timer.getTime() < firstPlayDeadline do
      service:update()
      if service:firstPlayReady(provisioner.epoch) then
        firstPlayRecorded = true
        break
      end
      love.timer.sleep(0.01)
    end
    Assert.isTrue(firstPlayRecorded, "first play is recorded while the snapshot writer remains blocked")
    local host = provisioner:gameHost()
    -- The boot below installs the field directly, so its required location and
    -- cell closures are demanded and awaited here, exactly as the production
    -- preparation states do before the field takes over.
    local function awaitRequired(request, label)
      local deadline = love.timer.getTime() + 300
      while love.timer.getTime() < deadline do
        service:update()
        local ok, ready, failure = pcall(request)
        Assert.isTrue(ok, label .. " demand is accepted: " .. tostring(ready))
        Assert.isNil(failure, label .. " reports no failure: " .. tostring(failure))
        if ready == true then
          return true
        end
        love.timer.sleep(0.01)
      end
      return false
    end
    local entryHost = {}
    for key, value in pairs(host) do
      entryHost[key] = value
    end
    function entryHost.ensureField(mapId)
      Assert.isTrue(
        awaitRequired(function()
          return host.requestField(mapId, "required")
        end, "field " .. tostring(mapId)),
        "the destination field becomes ready from the resident closure"
      )
      return true
    end
    function entryHost.ensureCell(descriptor)
      Assert.isTrue(
        awaitRequired(function()
          return host.requestCell(descriptor, "required")
        end, "cell " .. tostring(descriptor.matrixMemberId) .. ":" .. tostring(descriptor.index)),
        "the probed field cell becomes ready from the resident closure"
      )
      return true
    end
    local mark = #writes
    local harness = AcceptanceHarness.new()
    game = harness:boot({
      versionId = versionId,
      map = TOWN,
      save = "fresh",
      fieldOptions = {
        derivedAssets = entryHost,
        cacheFs = reader,
        recordingScriptHosts = true,
      },
    })
    game:startScript(SIGN_TEXT_SCRIPT)
    local printed = false
    for _ = 1, 480 do
      game:step()
      service:update()
      if #game:recordsForScript(SIGN_TEXT_SCRIPT, "script.error") > 0 then
        break
      end
      local status = game.runtime.signpost:status()
      if status.active and status.printDone then
        printed = true
        break
      end
    end
    local faults = game:recordsForScript(SIGN_TEXT_SCRIPT, "script.error")
    Assert.equal(
      #faults,
      0,
      "the signpost script resolves its generated text from the resident view; got "
        .. (faults[1] and faults[1].payload.code or "no record")
    )
    Assert.isTrue(printed, "the signpost completes its typed print from resident message bytes")
    local provider = assert(
      FieldMessageProvider.new(reader, {
        acquireSource = function(reference)
          local data = require("libs.storage.src.ResidentCache").readBlob(reference)
          return {
            value = data,
            release = function()
              if reference.method == 8 then
                data:release()
              end
            end,
          }
        end,
      }),
      "the production message provider reads the installed view"
    )
    assert(provider:acquireBank(445), "the installed view carries the counterpart name bank")
    assert(provider:acquireBank(542), "the installed view carries the house-label bank")
    local nameTemplate = assert(provider:get(445, game.runtime.playerData.profile.gender == 0 and 1 or 0))
    local houseTemplate = assert(provider:get(542, 35))
    provider:releaseBank(445)
    provider:releaseBank(542)
    local label = assert(houseTemplate.text:match("^%b{}(.*)$"), "the house label carries one substitution")
    Assert.equal(
      signpostGlyphText(game),
      nameTemplate.text .. label,
      "the signpost names the counterpart's house from the resident message banks"
    )
    Assert.isTrue(
      reader:readData("data/generated/field/messages/banks/0445.g4msg") ~= nil,
      "every exposed asset is readable from the installed view as soon as the epoch is ready"
    )
    local dismissed = false
    for _ = 1, 480 do
      game.runtime:pressAction()
      game:step()
      service:update()
      game.runtime:releaseAction()
      if not game:snapshot().fieldLocked and not game.runtime.signpost:status().active then
        dismissed = true
        break
      end
    end
    Assert.isTrue(dismissed, "the signpost dismisses through normal confirmation on resident bytes")
    Assert.equal(game:renderAttempts(), 0, "the flow stops before GPU rendering")
    Assert.equal(
      generatedWritesSince(mark, writes),
      0,
      "play performs no main-thread generated write while persistence is blocked"
    )
    Assert.notNil(
      love.filesystem.getInfo(SNAPSHOT_OUTPUT .. "/held"),
      "no snapshot succeeded while the flow played from resident bytes"
    )
  end, debug.traceback)
  love.filesystem.write = realWrite
  if game ~= nil then
    game:close()
  end
  if preparation ~= nil then
    pcall(function()
      preparation:dispose()
    end)
  end
  pcall(function()
    provisioner:dispose()
  end)
  pcall(function()
    service:shutdown()
  end)
  producer:shutdown()
  releaseSnapshotOutput()
  if not ok then
    error(err, 0)
  end
end

return T
