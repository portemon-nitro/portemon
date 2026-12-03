-- The generated fresh-game startup initializer is a fresh-New-Game-only
-- transition: the HGSS game entry must invoke it on the Oak completion handoff
-- and must never invoke it on Continue.

local SourceTick = require("libs.hgss.src.field.SourceTick")
local Assert = require("tests.support.Assert")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local FieldPreparationState = require("game.hgss.src.field.FieldPreparationState")
local HgssGame = require("game.hgss.src.HgssGame")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local GameSaveStore = require("libs.hgss.src.save.GameSaveStore")
local NewGame = require("game.hgss.src.newgame.NewGame")
local OakIntroComposition = require("game.hgss.src.newgame.OakIntroComposition")
local OakIntroController = require("game.hgss.src.newgame.OakIntroController")
local OakIntroState = require("game.hgss.src.newgame.OakIntroState")

local T = {}

-- A ready staged entry for the direct FieldPreparationState scenarios
-- below: the real staging behavior is covered in prepared_field_entry_test,
-- so these scenarios stub the collaborator with save/restore scoping and
-- assert on the transfer contract instead of the scene build.
local function withReadyEntry(fn)
  local PreparedFieldEntry = require("game.hgss.src.field.PreparedFieldEntry")
  local originalNew = PreparedFieldEntry.new
  rawset(PreparedFieldEntry, "new", function(options)
    local entry = { polls = 0, takes = 0, disposals = 0, options = options }
    function entry:poll(urgency)
      self.polls = self.polls + 1
      self.lastUrgency = urgency
      return true
    end
    function entry:take()
      self.takes = self.takes + 1
      local transfer = { claims = 0, disposals = 0, savedTarget = options.savedTarget, location = options.location }
      function transfer:claim(_)
        self.claims = self.claims + 1
        return { mapLoader = {}, assetPreparation = {}, decoded = {}, imageAssets = {}, coverage = nil }
      end
      function transfer:dispose()
        self.disposals = self.disposals + 1
      end
      entry.transfer = transfer
      return transfer
    end
    function entry:dispose()
      self.disposals = self.disposals + 1
    end
    return entry
  end)
  local ok, err = pcall(fn)
  rawset(PreparedFieldEntry, "new", originalNew)
  if not ok then
    error(err, 0)
  end
end

-- The selected epoch's shared CPU runtime every route borrows. The composition
-- spies stub the field/title consumers, so one resident reader plus one
-- kernel/queue pair answers every construction in this suite.
local sharedCacheFs, sharedRuntime
local function residentCacheFs()
  if sharedCacheFs == nil then
    sharedCacheFs = GeneratedCacheFixture.resident("heartgold", {}).reader
  end
  return sharedCacheFs
end
local function residentAssetRuntime()
  if sharedRuntime == nil then
    local AssetPreparationQueue = require("libs.hgss.src.presentation.AssetPreparationQueue")
    local ResidentAssetCache = require("libs.hgss.src.field.ResidentAssetCache")
    local decoded = ResidentAssetCache.new({
      idleByteLimit = 64 * 1024 * 1024,
      release = function(value)
        value:release()
      end,
    })
    sharedRuntime = {
      cacheFs = residentCacheFs(),
      decoded = decoded,
      preparationQueue = AssetPreparationQueue.new(residentCacheFs(), { decoded = decoded }),
    }
  end
  return sharedRuntime
end

local function controllerFor(candidate)
  local controller = { phase = "opening_wait", started = 0, disposed = 0 }
  function controller:start()
    self.started = self.started + 1
  end
  function controller:tick() end
  function controller:press() end
  function controller:inputText() end
  function controller:deleteGlyph() end
  function controller:dispose()
    self.disposed = self.disposed + 1
  end
  function controller:view()
    return {
      phase = self.phase,
      name = "GOLD",
      message = "generated",
      visual = "background",
      genderFocus = 0,
      nameInputEnabled = false,
    }
  end
  function controller:result()
    return candidate
  end
  return controller
end

local function readyPreparedEntry(location, savedTarget)
  local entry = { polls = 0, disposals = 0, takes = 0, location = location, savedTarget = savedTarget }
  function entry:poll()
    self.polls = self.polls + 1
    return true
  end
  function entry:dispose()
    self.disposals = self.disposals + 1
  end
  function entry:isReady()
    return true
  end
  function entry:take()
    self.takes = self.takes + 1
    local transfer = { claims = 0, disposals = 0, location = self.location, savedTarget = self.savedTarget }
    function transfer:claim(_)
      self.claims = self.claims + 1
      return { mapLoader = {}, assetPreparation = {} }
    end
    function transfer:dispose()
      self.disposals = self.disposals + 1
    end
    entry.transfer = transfer
    return transfer
  end
  return entry
end

local function withSpies(fn)
  local PreparedFieldEntry = require("game.hgss.src.field.PreparedFieldEntry")
  local originalPreparedNew = PreparedFieldEntry.new
  local preparedEntries = {}
  rawset(PreparedFieldEntry, "new", function(options)
    local entry = readyPreparedEntry(options.location, options.savedTarget)
    preparedEntries[#preparedEntries + 1] = entry
    return entry
  end)
  local NewGameInitialization = require("game.hgss.src.newgame.NewGameInitialization")
  local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
  local MainMenuRenderer = require("app.src.mainmenu.MainMenuRenderer")
  local originalApply = NewGameInitialization.apply
  local originalInitialLocation = NewGameInitialization.initialLocation
  local originalFieldStateNew = FieldState.new
  local originalStoreNew = GameSaveStore.new
  local originalCandidate = NewGame.createCandidate
  local originalOakCompose = OakIntroComposition.compose
  local originalTextNew = FieldTextRenderer.new
  local originalMenuRendererNew = MainMenuRenderer.new
  local applyCalls = {}
  local fieldStateCalls = {}
  local context = { stores = {}, candidates = {}, oakStates = {}, fieldOptions = {}, texts = {}, menuRenderers = {} }
  rawset(NewGameInitialization, "apply", function(candidate, _)
    applyCalls[#applyCalls + 1] = candidate
    local artifact = {
      schema = DerivedAssetContract.newGameInit.schema,
      versionId = candidate.versionId or "heartgold",
      operations = {
        {
          op = "set_flag",
          id = FieldScriptSymbols.flagsByName.FLAG_HIDE_PLAYERS_ROOM_BRONZE_TROPHY,
          symbol = "FLAG_HIDE_PLAYERS_ROOM_BRONZE_TROPHY",
        },
        {
          op = "set_flag",
          id = FieldScriptSymbols.flagsByName.FLAG_HIDE_NEW_BARK_FRIEND,
          symbol = "FLAG_HIDE_NEW_BARK_FRIEND",
        },
      },
      sourceDependency = { standardScriptMember = 0, sha1 = "0000000000000000000000000000000000000000" },
      initialLocation = {
        mapSymbol = "MAP_NEW_BARK_PLAYER_HOUSE_2F",
        fieldX = 6,
        fieldZ = 6,
        facing = "south",
      },
    }
    return originalApply(candidate, artifact)
  end)
  -- Same fake-ready-host seam as the routing suite: candidate reservation
  -- observes the generated start location without touching the real cache.
  rawset(NewGameInitialization, "initialLocation", function(_)
    return {
      mapSymbol = "MAP_NEW_BARK_PLAYER_HOUSE_2F",
      fieldX = 6,
      fieldZ = 6,
      facing = "south",
    }
  end)
  FieldState.new = function(game, options)
    fieldStateCalls[#fieldStateCalls + 1] = game
    context.fieldOptions[#context.fieldOptions + 1] = options
    return { dispose = function() end }
  end
  rawset(GameSaveStore, "new", function()
    return assert(context.store, "test save store not configured")
  end)
  rawset(NewGame, "createCandidate", function()
    return assert(context.candidate, "test candidate not configured")
  end)
  rawset(OakIntroComposition, "compose", function(options)
    local state = assert(context.oakState, "test Oak state not configured")
    state.onComplete = options.onComplete
    return state
  end)
  -- Headless composition never loads generated presentation assets: the
  -- required text/renderer constructors are replaced with strict fakes that
  -- observe wiring and ownership instead.
  FieldTextRenderer.new = function()
    local text = { releases = 0 }
    function text:drawText() end
    function text:release()
      self.releases = self.releases + 1
    end
    context.texts[#context.texts + 1] = text
    return text
  end
  MainMenuRenderer.new = function(options)
    Assert.equal(options.text, context.texts[#context.texts], "the menu renderer must own the composed menu text")
    local renderer = { text = options.text, disposed = 0 }
    function renderer:draw() end
    function renderer:dispose()
      self.disposed = self.disposed + 1
      if self.text and self.text.release then
        self.text:release()
      end
      self.text = nil
    end
    context.menuRenderers[#context.menuRenderers + 1] = renderer
    return renderer
  end

  local ok, err = pcall(function()
    fn(applyCalls, fieldStateCalls, context)
  end)
  rawset(PreparedFieldEntry, "new", originalPreparedNew)
  rawset(NewGameInitialization, "apply", originalApply)
  rawset(NewGameInitialization, "initialLocation", originalInitialLocation)
  FieldState.new = originalFieldStateNew
  rawset(GameSaveStore, "new", originalStoreNew)
  rawset(NewGame, "createCandidate", originalCandidate)
  rawset(OakIntroComposition, "compose", originalOakCompose)
  FieldTextRenderer.new = originalTextNew
  MainMenuRenderer.new = originalMenuRendererNew
  if not ok then
    error(err, 0)
  end
end

local function readyHost()
  return {
    requestStartupWalker = function()
      return false
    end,
    requestMilestone = function()
      return true
    end,
    milestoneStatus = function()
      return { state = "ready", ready = 1, total = 1 }
    end,
    requestField = function()
      return true
    end,
    ensureField = function()
      return true
    end,
    ensureLogicalField = function()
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
    status = function()
      return {}
    end,
  }
end

local function planningLoader()
  return {
    requestLocation = function()
      return true
    end,
    globalPosition = function(_, _, fieldX, fieldZ)
      return { x = fieldX, z = fieldZ }
    end,
  }
end

local function settle(game)
  -- The production frame loop draws every frame, so the settle helper
  -- pumps the draw seam as well: readiness can only transfer after one
  -- genuine loader frame.
  for _ = 1, 10 do
    game:update(1 / 60)
    game:draw()
  end
end

local function newGame(context, candidate)
  local controller = controllerFor(candidate)
  context.candidate = candidate
  context.oakState = { controller = controller, completed = false }
  function context.oakState:keypressed() end
  function context.oakState:update()
    if controller.phase == "complete" and not self.completed then
      self.completed = true
      self.onComplete(candidate)
    end
  end
  function context.oakState:dispose() end
  local game = HgssGame.new({
    versionId = "heartgold",
    startupPairIndex = 1,
    entry = { kind = "new_game" },
    onExit = function() end,
    derivedAssets = readyHost(),
    cacheFs = residentCacheFs(),
    assetRuntime = residentAssetRuntime(),
    fieldMapLoader = planningLoader(),
  })
  return game, controller
end

function T.fresh_oak_completion_applies_startup_initialization_before_field_state()
  withSpies(function(applyCalls, fieldStateCalls, context)
    local worldState = FieldEventState.new()
    local candidate = {
      saveId = "save-00000001",
      versionId = "heartgold",
      playerData = {},
      worldState = worldState,
      location = { mapSymbol = "MAP_NEW_BARK_PLAYER_HOUSE_2F", fieldX = 6, fieldZ = 6 },
    }
    context.store = {
      listMetadata = function()
        return {}
      end,
    }
    local game, controller = newGame(context, candidate)
    controller.phase = "complete"
    game:update(0)
    settle(game)
    Assert.equal(#applyCalls, 1, "fresh Oak completion must apply generated startup initialization exactly once")
    Assert.equal(applyCalls[1], candidate)
    Assert.equal(#fieldStateCalls, 1)
    Assert.equal(fieldStateCalls[1], candidate, "field construction must receive the initialized candidate")
    Assert.isTrue(
      fieldStateCalls[1].worldState:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_HIDE_PLAYERS_ROOM_BRONZE_TROPHY),
      "source startup hide flag must be established before first FieldState.new"
    )
    Assert.isTrue(
      fieldStateCalls[1].worldState:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_HIDE_NEW_BARK_FRIEND),
      "New Bark friend hide flag must be established before first FieldState.new"
    )
    game:dispose()
  end)
end

function T.continue_never_reapplies_fresh_startup_initialization()
  withSpies(function(applyCalls, fieldStateCalls, context)
    local clearedFlagGame = {
      saveId = "save-00000002",
      versionId = "heartgold",
      playerData = { profile = { name = "GOLD" } },
      playTimeSeconds = 0,
      mapId = 60,
      fieldX = 684,
      fieldZ = 393,
      world = { flags = { [FieldScriptSymbols.flagsByName.FLAG_HIDE_NEW_BARK_FRIEND] = false } },
    }
    local store = {
      listMetadata = function()
        return { clearedFlagGame }
      end,
      load = function()
        return clearedFlagGame
      end,
    }
    context.store = store
    local derivedAssets = readyHost()
    derivedAssets.requestStartupWalker = function()
      return false, "optional walking art unavailable"
    end
    local game = HgssGame.new({
      versionId = "heartgold",
      startupPairIndex = 1,
      entry = { kind = "continue", saveId = clearedFlagGame.saveId },
      onExit = function() end,
      derivedAssets = derivedAssets,
      cacheFs = residentCacheFs(),
      assetRuntime = residentAssetRuntime(),
      fieldMapLoader = planningLoader(),
    })
    settle(game)
    Assert.equal(#applyCalls, 0, "Continue must never invoke fresh startup initialization")
    Assert.equal(#fieldStateCalls, 1)
    Assert.equal(fieldStateCalls[1], clearedFlagGame)
    Assert.isFalse(
      fieldStateCalls[1].world.flags[FieldScriptSymbols.flagsByName.FLAG_HIDE_NEW_BARK_FRIEND],
      "a cleared progression flag must survive Continue unchanged"
    )
    game:dispose()
  end)
end

function T.fresh_oak_completion_requests_the_covered_field_entry()
  withSpies(function(_, fieldStateCalls, context)
    local worldState = FieldEventState.new()
    local candidate = {
      saveId = "save-00000001",
      versionId = "heartgold",
      playerData = {},
      worldState = worldState,
      location = { mapSymbol = "MAP_NEW_BARK_PLAYER_HOUSE_2F", fieldX = 6, fieldZ = 6 },
    }
    context.store = {
      listMetadata = function()
        return {}
      end,
    }
    local game, controller = newGame(context, candidate)
    controller.phase = "complete"
    game:update(0)
    settle(game)
    Assert.equal(#fieldStateCalls, 1)
    local options = assert(context.fieldOptions[1], "a new-game field entry must carry presentation options")
    Assert.isTrue(options.initialFadeIn == true, "a new-game Oak handoff must request the covered field entry")
    Assert.isTrue(
      fieldStateCalls[1].worldState:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_HIDE_PLAYERS_ROOM_BRONZE_TROPHY),
      "startup initialization is still applied before covered field construction"
    )
    game:dispose()
  end)
end

function T.continue_enters_the_field_without_the_covered_entry()
  withSpies(function(_, fieldStateCalls, context)
    local clearedFlagGame = {
      saveId = "save-00000002",
      versionId = "heartgold",
      playerData = { profile = { name = "GOLD" } },
      playTimeSeconds = 0,
      mapId = 60,
      fieldX = 684,
      fieldZ = 393,
      world = { flags = { [FieldScriptSymbols.flagsByName.FLAG_HIDE_NEW_BARK_FRIEND] = false } },
    }
    local store = {
      listMetadata = function()
        return { clearedFlagGame }
      end,
      load = function()
        return clearedFlagGame
      end,
    }
    context.store = store
    local game = HgssGame.new({
      versionId = "heartgold",
      startupPairIndex = 1,
      entry = { kind = "continue", saveId = clearedFlagGame.saveId },
      onExit = function() end,
      derivedAssets = readyHost(),
      cacheFs = residentCacheFs(),
      assetRuntime = residentAssetRuntime(),
      fieldMapLoader = planningLoader(),
    })
    settle(game)
    Assert.equal(#fieldStateCalls, 1)
    local options = context.fieldOptions[1] or {}
    Assert.isTrue(options.initialFadeIn ~= true, "an ordinary Continue must never request the new-game covered entry")
    game:dispose()
  end)
end

-- Fixtures below drive a real Oak controller/state pair through the production
-- HgssGame handoff route, so the ordering proof uses the same composition the
-- running game uses: Oak draws, the completion callback, startup
-- initialization, field construction, and the first field draw.

local HANDOFF_MANIFEST = {
  schemaVersion = 7,
  sourceReference = { width = 256, height = 192 },
  background = { width = 256, height = 192, sampling = "linear" },
  widgets = {
    oak = {
      width = 80,
      height = 100,
      anchor = { x = 20, y = 100 },
      sourceBounds = { x = 40, y = 30, width = 80, height = 100 },
    },
    gender_male = {
      width = 64,
      height = 96,
      anchor = { x = 32, y = 48 },
      sourceBounds = { x = 0, y = 0, width = 64, height = 96 },
    },
    gender_female = {
      width = 64,
      height = 96,
      anchor = { x = 32, y = 48 },
      sourceBounds = { x = 0, y = 0, width = 64, height = 96 },
    },
    male = {
      width = 96,
      height = 120,
      anchor = { x = 48, y = 120 },
      sourceBounds = { x = 36, y = 24, width = 96, height = 120 },
    },
    shrink_male = {
      width = 44,
      height = 68,
      anchor = { x = 22, y = 68 },
      sourceBounds = { x = 142, y = 70, width = 44, height = 68 },
    },
  },
}

local HANDOFF_MESSAGES = {
  ["greeting.day"] = "greeting.day",
  ["oak.welcome"] = "oak.welcome",
  ["oak.world_inhabited"] = "oak.world_inhabited",
  ["oak.live_alongside"] = "oak.live_alongside",
  ["oak.tell_about_yourself"] = "oak.tell_about_yourself",
  ["profile.gender_question"] = "profile.gender_question",
  ["profile.gender_confirm.male"] = "profile.gender_confirm.male",
  ["profile.name_prompt"] = "profile.name_prompt",
  ["profile.name_confirm.male"] = "profile.name_confirm.male",
  ["profile.final"] = "profile.final",
}

local HANDOFF_PLAYER_DATA_CONTEXT = {
  charmap = {
    A = 1,
    B = 2,
    C = 3,
    D = 4,
    E = 5,
    F = 6,
    G = 7,
    O = 8,
    L = 9,
    [" "] = 10,
    S = 11,
    e = 12,
    i = 13,
    l = 14,
    r = 15,
    v = 16,
  },
  frameIndexes = { [0] = true },
}

local function handoffAudio()
  return {
    playMusic = function() end,
    stopMusic = function() end,
    fadeMusicOut = function() end,
    play = function() end,
    playCry = function() end,
    updateSoundFrame = function() end,
    isMusicFadeActive = function()
      return false
    end,
  }
end

local function handoffClock()
  return {
    nowLocal = function()
      return { year = 2026, month = 8, day = 22, hour = 12, minute = 0, second = 0 }
    end,
  }
end

local function handoffShrinkFrames(duration, count)
  local frames = {}
  for index = 1, count do
    frames[index] = { duration = duration }
  end
  return { frames = frames }
end

local function buildHandoffOak(timeline, candidate, preparedEntry)
  local controller = OakIntroController.new({
    candidate = candidate,
    clock = handoffClock(),
    audio = handoffAudio() --[[@as GameSound]],
    messages = HANDOFF_MESSAGES,
    assets = {
      marill = { playMode = "forward_loop", loopStartFrameIdx = 0, frames = { { duration = 1 } } },
      marill_appear = { playMode = "forward", loopStartFrameIdx = 0, frames = { { duration = 1 } } },
      ball_open = { playMode = "forward", loopStartFrameIdx = 0, frames = { { duration = 1 } } },
      male = { frames = { { duration = 1 } } },
      shrink_male = handoffShrinkFrames(9, 4),
    },
    playerDataContext = HANDOFF_PLAYER_DATA_CONTEXT,
    randomU32 = function()
      return 0x12345678
    end,
  })
  local renderer = {
    draw = function(_, view)
      timeline[#timeline + 1] = { kind = "oak_draw", phase = view.phase, alpha = view.finalFadeAlpha }
    end,
    dispose = function() end,
  }
  local choiceText = {
    release = function() end,
  }
  local state = OakIntroState.new({
    controller = controller,
    preparedEntry = preparedEntry,
    manifest = HANDOFF_MANIFEST,
    textRenderer = {},
    choiceText = choiceText,
    renderer = renderer,
    textInputHost = {
      setTextInput = function() end,
    },
    glyphs = { "A", "B", "C", "D", "E", "F", "G", "O", "L" },
    width = 640,
    height = 480,
  })
  return state, controller
end

local function completeHandoffMessage(controller)
  local key = assert(controller:view().messageKey, "the Oak handoff drive expected an active message")
  return controller:messageCompleted(key)
end

local function driveToFreshFullArtHold(state, controller)
  state:tick(40)
  completeHandoffMessage(controller)
  state:tick(6 + 30)
  completeHandoffMessage(controller)
  state:tick(26)
  completeHandoffMessage(controller)
  while controller:view().phase ~= "oak_live_alongside" do
    state:tick(1)
  end
  completeHandoffMessage(controller)
  while controller:view().phase ~= "oak_tell_about_yourself" do
    state:tick(1)
  end
  completeHandoffMessage(controller)
  completeHandoffMessage(controller)
  state:tick(26)
  controller:press("confirm")
  completeHandoffMessage(controller)
  controller:press("confirm")
  completeHandoffMessage(controller)
  state:tick(40)
  controller:inputText("GOLD")
  controller:press("submit")
  state:tick(26)
  completeHandoffMessage(controller)
  controller:press("confirm")
  completeHandoffMessage(controller)
  Assert.equal(controller:view().phase, "final_fade_out")
  state:tick(1)
  Assert.equal(controller:view().phase, "final_full_art_fade_in")
  state:tick(1)
  Assert.equal(controller:view().phase, "final_full_art_hold")
end

local function timelineKindCount(timeline, kind)
  local total = 0
  for _, entry in ipairs(timeline) do
    if entry.kind == kind then
      total = total + 1
    end
  end
  return total
end

local function firstTimelineIndex(timeline, kind, predicate)
  for index, entry in ipairs(timeline) do
    if entry.kind == kind and (predicate == nil or predicate(entry)) then
      return index
    end
  end
  return nil
end

-- Destination construction must wait for an actually presented full-black Oak
-- frame: the recorded timeline has to show the black Oak draw before the
-- completion callback, startup initialization, field construction, and the
-- first field draw, in that order.
function T.presented_oak_black_draw_precedes_field_construction()
  local partialCandidate = NewGame.createCandidate({
    saveService = {
      reserve = function()
        return "save-00000017"
      end,
    },
    versionId = "heartgold",
    eventState = FieldEventState.new(),
    scriptSymbols = FieldScriptSymbols,
    mapIdentity = {
      mapSymbol = "MAP_NEW_BARK_PLAYER_HOUSE_2F",
      fieldX = 6,
      fieldZ = 6,
      facing = "south",
    },
  })
  withSpies(function(applyCalls, fieldStateCalls, context)
    local timeline = {}
    local preparedEntry = readyPreparedEntry({
      mapSymbol = "MAP_NEW_BARK_PLAYER_HOUSE_2F",
      fieldX = 6,
      fieldZ = 6,
      facing = "south",
    })
    local oakState, oakController = buildHandoffOak(timeline, partialCandidate, preparedEntry)
    context.candidate = partialCandidate
    context.oakState = oakState
    context.store = {
      listMetadata = function()
        return {}
      end,
    }
    local NewGameInitialization = require("game.hgss.src.newgame.NewGameInitialization")
    local spiedApply = NewGameInitialization.apply
    rawset(NewGameInitialization, "apply", function(candidate, artifact)
      timeline[#timeline + 1] = { kind = "apply" }
      return spiedApply(candidate, artifact)
    end)
    local spiedFieldNew = FieldState.new
    FieldState.new = function(record, options)
      local field = spiedFieldNew(record, options)
      timeline[#timeline + 1] = { kind = "field_new" }
      field.draw = function()
        timeline[#timeline + 1] = { kind = "field_draw" }
      end
      field.update = function() end
      return field
    end
    local game = HgssGame.new({
      versionId = "heartgold",
      startupPairIndex = 1,
      entry = { kind = "new_game" },
      onExit = function() end,
      derivedAssets = readyHost(),
      cacheFs = residentCacheFs(),
      assetRuntime = residentAssetRuntime(),
      fieldMapLoader = planningLoader(),
    })
    settle(game)
    local routedComplete = assert(oakState.onComplete, "the Oak handoff must carry the production completion route")
    oakState.onComplete = function(result)
      timeline[#timeline + 1] = { kind = "oak_complete" }
      return routedComplete(result)
    end
    driveToFreshFullArtHold(oakState, oakController)
    for _ = 1, 300 do
      game:update(SourceTick.DT)
      game:draw()
      if timelineKindCount(timeline, "field_draw") >= 1 then
        break
      end
    end
    Assert.equal(#applyCalls, 1, "the Oak handoff must apply startup initialization exactly once")
    Assert.equal(#fieldStateCalls, 1, "the Oak handoff must construct the destination field exactly once")
    local blackDraw = firstTimelineIndex(timeline, "oak_draw", function(entry)
      return entry.alpha >= 1 - 1e-9 and entry.phase ~= "complete"
    end)
    Assert.notNil(blackDraw, "a presented full-black Oak frame must be drawn before field construction")
    local completed = firstTimelineIndex(timeline, "oak_complete")
    local applied = firstTimelineIndex(timeline, "apply")
    local constructed = firstTimelineIndex(timeline, "field_new")
    local revealed = firstTimelineIndex(timeline, "field_draw")
    Assert.notNil(completed, "the Oak completion callback must run")
    Assert.notNil(applied, "startup initialization must run")
    Assert.notNil(constructed, "field construction must run")
    Assert.notNil(revealed, "the constructed field must draw its first frame")
    Assert.isTrue(assert(blackDraw) < assert(completed), "the full-black Oak draw must precede the completion callback")
    Assert.isTrue(assert(completed) < assert(applied), "completion must precede startup initialization")
    Assert.isTrue(assert(applied) < assert(constructed), "startup initialization must precede field construction")
    Assert.isTrue(assert(constructed) < assert(revealed), "field construction must precede the first field draw")
    game:dispose()
  end)
end

-- Continue carries no Oak handoff: the field is constructed immediately on the
-- menu result, without composing the intro, presenting any black frame, or
-- running fresh-game initialization.
function T.continue_constructs_the_field_without_the_oak_handoff()
  withSpies(function(applyCalls, fieldStateCalls, context)
    local clearedFlagGame = {
      saveId = "save-00000002",
      versionId = "heartgold",
      playerData = { profile = { name = "GOLD" } },
      playTimeSeconds = 0,
      mapId = 60,
      fieldX = 684,
      fieldZ = 393,
      world = { flags = { [FieldScriptSymbols.flagsByName.FLAG_HIDE_NEW_BARK_FRIEND] = false } },
    }
    context.store = {
      listMetadata = function()
        return { clearedFlagGame }
      end,
      load = function()
        return clearedFlagGame
      end,
    }
    context.oakState = { dispose = function() end }
    local spiedCompose = OakIntroComposition.compose
    local composeCalls = 0
    rawset(OakIntroComposition, "compose", function(options)
      composeCalls = composeCalls + 1
      return spiedCompose(options)
    end)
    local game = HgssGame.new({
      versionId = "heartgold",
      startupPairIndex = 1,
      entry = { kind = "continue", saveId = clearedFlagGame.saveId },
      onExit = function() end,
      derivedAssets = readyHost(),
      cacheFs = residentCacheFs(),
      assetRuntime = residentAssetRuntime(),
      fieldMapLoader = planningLoader(),
    })
    settle(game)
    Assert.equal(composeCalls, 0, "Continue must never compose the Oak handoff")
    Assert.equal(#applyCalls, 0, "Continue must never invoke fresh startup initialization")
    Assert.equal(#fieldStateCalls, 1, "Continue must construct the field immediately without the handoff barrier")
    game:dispose()
  end)
end

-- The temporary loading cover is decorative for Continue: a throwing optional
-- art demand must be recorded once while the saved game still enters its
-- field exactly once with the original record and the cover released once.
function T.continue_enters_field_when_optional_loading_art_throws()
  withReadyEntry(function()
    local artRequests = 0
    local requiredReady = false
    local transfers = {}
    local state = FieldPreparationState.new({
      kind = "continue",
      saveId = "save-00000002",
      versionId = "heartgold",
      startupPairIndex = 1,
      -- The decorative cover adopts the epoch's installed pair art; these
      -- scenarios stub or complete that adoption, so an empty resident view is
      -- the whole generated surface they read.
      cacheFs = residentCacheFs(),
      assetRuntime = residentAssetRuntime(),
      derivedAssets = {
        requestStartupWalker = function(urgency)
          artRequests = artRequests + 1
          Assert.equal(urgency, "near", "the decorative demand stays nonblocking")
          error("synthetic loader art failure", 0)
        end,
        requestMilestone = function(_, urgency)
          Assert.equal(urgency, "required")
          return requiredReady
        end,
      },
      saveStore = {
        load = function(_, saveId)
          Assert.equal(saveId, "save-00000002")
          return { mapId = 60, fieldX = 684, fieldZ = 393 }
        end,
      },
      createLoader = function()
        local loader = {}
        function loader:globalPosition(_, fieldX, fieldZ)
          return { x = fieldX, z = fieldZ }
        end
        function loader:requestLocation(_, _, _, _)
          return true
        end
        return loader
      end,
      enterField = function(record)
        transfers[#transfers + 1] = record
      end,
      onCancel = function() end,
    })
    Assert.equal(state.loading.versionId, "heartgold", "the loading cover uses the selected edition")
    Assert.equal(state.loading.pairIndex, 1, "the loading cover names the selected pair")
    local view = assert(state.loading, "the decorative cover is present while required work is pending")
    local releaseCount = 0
    local releaseView = view.dispose
    function view:dispose()
      releaseCount = releaseCount + 1
      return releaseView(self)
    end
    state:update(1 / 60)
    Assert.isTrue(state.loaderArtObserved, "the cosmetic failure latches instead of blocking required work")
    Assert.isTrue(
      string.find(tostring(state.loaderArtFailure), "synthetic loader art failure", 1, true) ~= nil,
      "the cosmetic diagnostic is recorded"
    )
    Assert.notNil(state.loading, "the fallback cover stays live while required work is pending")
    Assert.equal(#transfers, 0, "pending required closures never transfer early")
    requiredReady = true
    state:update(1 / 60)
    Assert.equal(#transfers, 0, "an otherwise-ready entry never transfers before its first loader draw")
    state:draw()
    for _ = 1, 10 do
      state:update(1 / 60)
    end
    Assert.equal(#transfers, 1, "a failed decorative cover never blocks Continue field entry")
    Assert.equal(transfers[1].mapId, 60, "the transfer carries the original saved record")
    Assert.equal(transfers[1].fieldX, 684)
    Assert.equal(transfers[1].fieldZ, 393)
    Assert.equal(artRequests, 2, "initialization plus the latching update enroll the demand; never rerequested after")
    Assert.isNil(state.loading, "the temporary cover is released on transfer")
    Assert.equal(releaseCount, 1, "the temporary cover is released exactly once")
    state:dispose()
  end)
end

-- A pending decorative demand stays retryable and never blocks the required
-- path: the field transfers while art is still pending, and art that only
-- becomes ready after the transfer is never adopted late.
function T.continue_pending_loader_art_never_blocks_transfer_and_is_never_adopted_late()
  withReadyEntry(function()
    local artRequests = 0
    local loaderReady = false
    local transfers = {}
    local state = FieldPreparationState.new({
      kind = "continue",
      saveId = "save-00000002",
      versionId = "heartgold",
      startupPairIndex = 1,
      -- The decorative cover adopts the epoch's installed pair art; these
      -- scenarios stub or complete that adoption, so an empty resident view is
      -- the whole generated surface they read.
      cacheFs = residentCacheFs(),
      assetRuntime = residentAssetRuntime(),
      derivedAssets = {
        requestStartupWalker = function(urgency)
          artRequests = artRequests + 1
          Assert.equal(urgency, "near", "the decorative demand stays nonblocking")
          if loaderReady then
            return true
          end
          return false
        end,
        requestMilestone = function(_, urgency)
          Assert.equal(urgency, "required")
          return false
        end,
      },
      saveStore = {
        load = function(_, saveId)
          Assert.equal(saveId, "save-00000002")
          return { mapId = 60, fieldX = 684, fieldZ = 393 }
        end,
      },
      createLoader = function()
        local loader = {}
        function loader:globalPosition(_, fieldX, fieldZ)
          return { x = fieldX, z = fieldZ }
        end
        function loader:requestLocation(_, _, _, _)
          return true
        end
        return loader
      end,
      enterField = function(record)
        transfers[#transfers + 1] = record
      end,
      onCancel = function() end,
    })
    local view = assert(state.loading, "the decorative cover is present while required work is pending")
    local releaseCount = 0
    local releaseView = view.dispose
    function view:dispose()
      releaseCount = releaseCount + 1
      return releaseView(self)
    end
    state:update(1 / 60)
    state:update(1 / 60)
    Assert.equal(artRequests, 3, "initialization plus one rerequest per update enroll the pending demand")
    Assert.isFalse(state.loaderArtObserved, "pending art never latches")
    Assert.isNil(state.loaderArtFailure, "pending art records no diagnostic")
    Assert.notNil(state.loading, "the fallback cover stays live while required work is pending")
    Assert.equal(#transfers, 0, "a pending runtime never transfers early")
    local adoptCalls = 0
    function view:adoptGeneratedAssets(_)
      adoptCalls = adoptCalls + 1
      return true
    end
    loaderReady = true
    state.derivedAssets = {
      requestStartupWalker = function(urgency)
        artRequests = artRequests + 1
        Assert.equal(urgency, "near", "the decorative demand stays nonblocking")
        return true
      end,
      requestMilestone = function(_, urgency)
        Assert.equal(urgency, "required")
        return true
      end,
    }
    state:update(1 / 60)
    Assert.equal(#transfers, 0, "an otherwise-ready entry never transfers before its first loader draw")
    state:draw()
    for _ = 1, 10 do
      state:update(1 / 60)
    end
    Assert.equal(#transfers, 1, "pending art never blocks Continue field entry")
    Assert.isNil(state.loading, "the temporary cover is released on transfer")
    Assert.equal(releaseCount, 1, "the temporary cover is released exactly once")
    Assert.isTrue(state.loaderArtObserved, "the ready demand is observed exactly once")
    Assert.equal(adoptCalls, 1, "the ready demand is adopted exactly once")
    Assert.isNil(state.loaderArtFailure, "a clean adoption records no diagnostic")
    local frozenRequests = artRequests
    for _ = 1, 4 do
      state:update(1 / 60)
    end
    Assert.equal(artRequests, frozenRequests, "art that arrives after the transfer is never adopted late")
    state:dispose()
  end)
end

-- A malformed decorative image latches once without blocking cancellation:
-- escape still releases the fallback cover exactly once and no late field
-- entry can follow the cancelled preparation.
function T.continue_malformed_loader_art_latches_once_and_cancel_releases_cover_once()
  withReadyEntry(function()
    local artRequests = 0
    local adoptCalls = 0
    local requiredReady = false
    local transfers = {}
    local cancelled = 0
    local state = FieldPreparationState.new({
      kind = "continue",
      saveId = "save-00000002",
      versionId = "heartgold",
      startupPairIndex = 1,
      -- The decorative cover adopts the epoch's installed pair art; these
      -- scenarios stub or complete that adoption, so an empty resident view is
      -- the whole generated surface they read.
      cacheFs = residentCacheFs(),
      assetRuntime = residentAssetRuntime(),
      derivedAssets = {
        requestStartupWalker = function(urgency)
          artRequests = artRequests + 1
          Assert.equal(urgency, "near", "the decorative demand stays nonblocking")
          return true
        end,
        requestMilestone = function(_, urgency)
          Assert.equal(urgency, "required")
          return requiredReady
        end,
      },
      saveStore = {
        load = function(_, saveId)
          Assert.equal(saveId, "save-00000002")
          return { mapId = 60, fieldX = 684, fieldZ = 393 }
        end,
      },
      createLoader = function()
        local loader = {}
        function loader:globalPosition(_, fieldX, fieldZ)
          return { x = fieldX, z = fieldZ }
        end
        function loader:requestLocation(_, _, _, _)
          return true
        end
        return loader
      end,
      enterField = function(record)
        transfers[#transfers + 1] = record
      end,
      onCancel = function()
        cancelled = cancelled + 1
      end,
    })
    local view = assert(state.loading, "the decorative cover is present while required work is pending")
    function view:adoptGeneratedAssets(_)
      adoptCalls = adoptCalls + 1
      return false, "synthetic malformed art"
    end
    local releaseCount = 0
    local releaseView = view.dispose
    function view:dispose()
      releaseCount = releaseCount + 1
      return releaseView(self)
    end
    state:update(1 / 60)
    Assert.isTrue(state.loaderArtObserved, "the malformed image latches instead of blocking required work")
    Assert.equal(state.loaderArtFailure, "synthetic malformed art", "the cosmetic diagnostic is recorded")
    Assert.equal(adoptCalls, 1, "the decorative adoption runs once before latching")
    state:keypressed("escape")
    Assert.equal(cancelled, 1, "cancellation still returns to the menu")
    Assert.equal(releaseCount, 1, "cancellation releases the fallback cover exactly once")
    Assert.isNil(state.loading, "the cancelled preparation keeps no cover")
    requiredReady = true
    for _ = 1, 10 do
      state:update(1 / 60)
    end
    Assert.equal(#transfers, 0, "a cancelled preparation never transfers on late readiness")
    Assert.equal(artRequests, 2, "initialization plus the latching update enroll the demand; never rerequested after")
    Assert.equal(adoptCalls, 1, "a latched cosmetic failure is never readopted")
    state:keypressed("escape")
    Assert.equal(cancelled, 1, "a second escape never cancels twice")
    Assert.equal(releaseCount, 1, "a second escape never rereleases the cover")
    state:dispose()
  end)
end

return { tests = T }
