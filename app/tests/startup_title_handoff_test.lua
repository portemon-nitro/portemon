-- Exercise startup through App's source gate and selected epoch. Presentation
-- objects are recorded at their graphics boundary; cache readiness, state
-- ownership, and the staged menu path remain production-composed.

local Assert = require("tests.support.Assert")
local App = require("app.src.App")
local LauncherLoadingPresentation = require("app.src.launcher.LauncherLoadingPresentation")
local MainMenuComposition = require("app.src.mainmenu.MainMenuComposition")
local HgssGame = require("game.hgss.src.HgssGame")
local StartupAudioSession = require("app.src.audio.StartupAudioSession")
local SourceTick = require("libs.hgss.src.field.SourceTick")

-- The selected epoch's installed generated view for one construction: these
-- cases stub the movie, title and menu consumers, so one reader object stands
-- in for the epoch's resident bytes.
---@return table<string, unknown> generatedView
local sharedView
local function generatedView()
  if sharedView == nil then
    local view = { versionId = "heartgold" }
    function view:resolveAsset(_)
      return nil
    end
    function view:loadLua(_)
      return nil, "the startup harness carries no generated payloads"
    end
    sharedView = view
  end
  return sharedView
end

-- The borrowed selected CPU runtime each launcher state composes over. The
-- title/movie consumers are stubbed here, so identity is the contract.
local sharedRuntime
local function selectedRuntime()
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
      cacheFs = generatedView(),
      decoded = decoded,
      preparationQueue = AssetPreparationQueue.new(generatedView(), { decoded = decoded }),
    }
  end
  return sharedRuntime
end

local TITLE_SCENE_MODULE = "libs.hgss.src.presentation.HgssTitleScene"
local titleSceneModule = require(TITLE_SCENE_MODULE)
local MOVIE_MODULE = "libs.hgss.src.presentation.HgssOpeningMovie"
local movieModule = require(MOVIE_MODULE)
local StartupAssetCache = require("libs.assets.src.StartupAssetCache")

local T = { tests = {} }
local active

local function newLoadingPresentation(options)
  return {
    inputs = {},
    disposals = 0,
    update = function() end,
    resize = function() end,
    draw = function() end,
    keypressed = function(self, key)
      self.inputs[#self.inputs + 1] = { kind = "key", key = key }
      if options and options.onCancel and (key == "escape" or key == "return" or key == "space") then
        options.onCancel()
      end
    end,
    gamepadpressed = function(self, _, button)
      self.inputs[#self.inputs + 1] = { kind = "gamepad", button = button }
      if options and options.onCancel and (button == "a" or button == "b") then
        options.onCancel()
      end
    end,
    touchpressed = function(self, id, x, y)
      self.inputs[#self.inputs + 1] = { kind = "touch-down", id = id, x = x, y = y }
    end,
    touchreleased = function(self, id, x, y)
      self.inputs[#self.inputs + 1] = { kind = "touch-up", id = id, x = x, y = y }
      if options and options.onCancel then
        options.onCancel()
      end
    end,
    dispose = function(self)
      self.disposals = self.disposals + 1
    end,
    adoptGeneratedAssets = function()
      return true
    end,
  }
end

local function fakeMenu(options)
  active.menuAttempts = (active.menuAttempts or 0) + 1
  if active.failMenuConstruction then
    active.failMenuConstruction = false
    error("synthetic staged menu construction failure")
  end
  local menu = {
    options = options,
    disposed = 0,
    inputs = 0,
  }
  function menu:update() end
  function menu:draw()
    active.drawEvents[#active.drawEvents + 1] = "menu"
  end
  function menu:resize() end
  function menu:keypressed()
    self.inputs = self.inputs + 1
  end
  function menu:mousereleased()
    self.releases = (self.releases or 0) + 1
  end
  function menu:dispose()
    self.disposed = self.disposed + 1
  end
  active.menus[#active.menus + 1] = menu
  return menu
end

-- The launcher stages the title through a build task: the fake scene realizes
-- on the first advance and transfers exactly like the production build.
local function fakeTitleBuild(scene)
  local build = { _ready = false }
  function build:advance(maxWorkUnits)
    if maxWorkUnits == 0 or self._ready then
      return 0
    end
    self._ready = true
    return 1
  end
  function build:isReady()
    return self._ready
  end
  function build:takeResult()
    return scene
  end
  function build:release()
    scene:dispose()
  end
  return build
end

-- Replaces the staged title presentation for launcher tests that model the
-- movie and loader beats rather than the title content: the build stub plus the
-- preparation worker the launcher borrows for it. Returns the restore function.
local function stubTitleAssets()
  local AssetPreparationQueue = require("libs.hgss.src.presentation.AssetPreparationQueue")
  local savedBegin, savedQueueNew = titleSceneModule.begin, AssetPreparationQueue.new
  titleSceneModule.begin = function(_)
    local scene = { bundle = { crySpeciesId = 25 } }
    function scene:updateFixed() end
    function scene:update() end
    function scene:draw() end
    function scene:resize() end
    function scene:beginProceed() end
    function scene:dispose() end
    return fakeTitleBuild(scene)
  end
  AssetPreparationQueue.new = function()
    return { release = function() end }
  end
  return function()
    titleSceneModule.begin = savedBegin
    AssetPreparationQueue.new = savedQueueNew
  end
end

local function withStartup(fn)
  local saved = {
    state = App.state,
    importer = App.importer,
    provisioner = App.provisioner,
    service = App.service,
    epoch = App.epoch,
    pairIndex = App.pairIndex,
    pendingQuiesce = App.pendingQuiesce,
    selectedVersionId = App.selectedVersionId,
    opts = App.opts,
    drawableWidth = App.drawableWidth,
    drawableHeight = App.drawableHeight,
    pixelRatio = App.pixelRatio,
    safeRect = App._safeRect,
    bootSwallowed = App._bootSwallowedInputs,
    realTouches = App._realTouches,
    suspendedTouches = App._suspendedTouchIds,
    foreground = App._foreground,
    importAttempt = App._importAttempt,
    bootIntro = App._bootIntro,
    displayContext = App._displayContext,
    iconRepairAttempted = App._iconRepairAttempted,
    touchSuspended = App._touchGamepadSuspended,
    forceDisplayPublication = App._forceDisplayPublication,
    managedPath = require("romdump.src.source.RomArchive").recoverablePath,
    loadingNew = LauncherLoadingPresentation.new,
    menuNew = MainMenuComposition.new,
    graphicsDimensions = love.graphics.getDimensions,
    graphicsDpi = love.graphics.getDPIScale,
    graphicsSetColor = love.graphics.setColor,
    graphicsRectangle = love.graphics.rectangle,
    romIsReady = require("romdump.src.source.RomImporter").isReady,
    titleSceneNew = titleSceneModule.new,
    titleSceneBegin = titleSceneModule.begin,
    movieNew = movieModule.new,
    loadOpeningScene = StartupAssetCache.loadOpeningScene,
    firstPlayFactory = HgssGame.newFirstPlayCachePreparation,
    startupAudioFactory = HgssGame.newStartupAudio,
    startupAudioNew = StartupAudioSession.new,
    gameFactory = HgssGame.new,
  }

  active = {
    requests = {},
    executionPolicies = {},
    scenes = {},
    menus = {},
    epochs = {},
    drawEvents = {},
    graphicsEvents = {},
    audioSessions = {},
  }
  local nextEpoch = 0
  local service = {}
  function service:select(_)
    nextEpoch = nextEpoch + 1
    active.epochs[#active.epochs + 1] = nextEpoch
    return nextEpoch
  end
  function service:request(epoch, selector)
    active.requests[#active.requests + 1] = { epoch = epoch, selector = selector }
  end
  function service:observe(epoch, selector)
    -- The cinematic scenes are ready by default behind these title-first
    -- compositions: the instant movie below hands off to the legendary
    -- title within the same selection updates, preserving every title,
    -- menu, and audio ownership assertion.
    if selector.requestKind == "opening-scene" then
      return true, nil
    end
    if selector.requestKind ~= "milestone" then
      return nil, nil
    end
    if selector.name == "startup-title" then
      return active.titleAssetsReady ~= false, nil
    end
    -- Movie admission acknowledges the opening soundtrack; the harness models
    -- the selected edition's milestone as ready unless a case holds it back.
    if selector.name == "startup-audio" then
      return active.audioReady ~= false, active.audioReady == false and "synthetic audio bank failure" or nil
    end
    if selector.name == "bootstrap" then
      return active.bootstrapReady == true, nil
    end
    return true, nil
  end
  function service:requestBootSource(_) end
  function service:bootSourceStatus(_)
    return "ready", nil
  end
  function service:update() end
  function service:retire(epoch)
    active.retired = active.retired or {}
    active.retired[#active.retired + 1] = epoch
  end
  function service:enableSweep(_)
    active.sweeps = (active.sweeps or 0) + 1
  end
  function service:setExecutionPolicy(epoch, loading)
    active.executionPolicies[#active.executionPolicies + 1] = { epoch = epoch, loading = loading }
  end
  function service:generationId(_)
    return "startup-test-generation"
  end
  -- The selected epoch's installed generated view: these suites stub every
  -- generated consumer, so one shared reader object stands in for it. The
  -- selection's overlay is a second reader over that same view, as the App
  -- composes one per selected epoch.
  local serviceView = { versionId = "heartgold" }
  function serviceView:resolveAsset(_)
    return nil
  end
  function serviceView:loadLua(_)
    return nil, "the startup harness carries no generated payloads"
  end
  local selectedView = { versionId = "heartgold", base = serviceView }
  function selectedView:resolveAsset(path)
    return serviceView:resolveAsset(path)
  end
  function selectedView:loadLua(path)
    return serviceView:loadLua(path)
  end
  function serviceView:withPackages(packageSet)
    active.packageSets = active.packageSets or {}
    active.packageSets[#active.packageSets + 1] = packageSet
    return selectedView
  end
  function service:getCacheFs(_)
    return serviceView
  end
  -- The identity the installed bytes were produced under, which a selected
  -- package manifest must match.
  function service:cacheIdentity(_)
    return {
      schema = "derived-cache",
      versionId = "heartgold",
      romSha1 = string.rep("0", 40),
      mode = "release",
      producerId = "startup-harness",
      assetRevision = 19,
      scriptApi = 1,
      generationId = "startup-test-generation",
    }
  end
  function service:firstPlayReady(_)
    return active.firstPlayReady == true
  end
  function service:recordFirstPlay(_) end
  function service:shutdown() end
  function service:quiesce(_)
    return nil
  end

  App.state = nil
  App.importer = nil
  App.provisioner = nil
  App.service = service
  App.epoch = 0
  -- The harness stands in for the selection flow's chosen walking pair (the
  -- selection flow owns the production assignment): the game handoff forwards it.
  App.pairIndex = 1
  App.pendingQuiesce = nil
  App.selectedVersionId = nil
  App.opts = { dev = false }
  App.drawableWidth, App.drawableHeight, App.pixelRatio = 800, 600, 1
  App._safeRect = { x = 0, y = 0, width = 800, height = 600 }
  App._bootSwallowedInputs = {}
  App._realTouches = {}
  App._suspendedTouchIds = {}
  App._foreground = true
  App._importAttempt = nil
  App._bootIntro = nil
  App._displayContext = nil
  App._iconRepairAttempted = {}
  App._touchGamepadSuspended = false
  App._forceDisplayPublication = false
  require("romdump.src.source.RomArchive").recoverablePath = function(sha1)
    for _, versionId in ipairs({ "heartgold", "soulsilver" }) do
      local info = require("romdump.src.source.GameVersion").info(versionId)
      if info ~= nil and info.sha1 == sha1 then
        return "managed/" .. sha1 .. ".zip"
      end
    end
    return nil
  end
  StartupAudioSession.new = function()
    return {
      beginOpening = function()
        return active.openingStartAcknowledged ~= false
      end,
      bindTitleRecord = function(self, record)
        assert(type(record) == "table" and type(record.crySpeciesId) == "number")
        if self.titleRecord ~= nil then
          assert(self.titleRecord.crySpeciesId == record.crySpeciesId)
          return
        end
        self.titleRecord = { crySpeciesId = record.crySpeciesId }
      end,
      beginMovieCycle = function() end,
      beginTitle = function() end,
      notifySkip = function() end,
      beginFade = function() end,
      playMenuCue = function() end,
      update = function() end,
      dispose = function() end,
    }
  end
  LauncherLoadingPresentation.new = newLoadingPresentation
  movieModule.new = function(options)
    assert(type(options.scenes) == "table" and #options.scenes == 5)
    local movie = { draws = 0, disposed = 0, ticks = 0 }
    function movie:updateFixed() end
    function movie:draw()
      self.draws = self.draws + 1
      active.drawEvents[#active.drawEvents + 1] = "movie"
    end
    function movie:resize() end
    function movie:skipAllowed()
      return false
    end
    function movie:requestSkip()
      return false
    end
    function movie:isFinished()
      return true
    end
    function movie:sceneNumber()
      return 1
    end
    function movie:dispose()
      self.disposed = self.disposed + 1
    end
    return movie
  end
  StartupAssetCache.loadOpeningScene = function(_, sceneNumber, versionId)
    return { sceneNumber = sceneNumber, versionId = versionId, generationId = "startup-test-generation" }
  end
  -- The launcher stages the title through its build task: the fake scene
  -- realizes on the first advance and transfers like the real build.
  titleSceneModule.begin = function(options)
    local scene = {
      versionId = options.versionId,
      bundle = { crySpeciesId = 25 },
      ticks = 0,
      draws = 0,
      disposed = 0,
      proceeds = 0,
    }
    function scene:beginProceed()
      self.proceeds = self.proceeds + 1
    end
    function scene:updateFixed()
      self.ticks = self.ticks + 1
    end
    function scene:update()
      self.ticks = self.ticks + 1
    end
    function scene:draw()
      if active.failTitleDraw then
        error("synthetic title renderer draw failure")
      end
      self.draws = self.draws + 1
      active.drawEvents[#active.drawEvents + 1] = "title"
    end
    function scene:resize(width, height)
      self.resizes = self.resizes or {}
      self.resizes[#self.resizes + 1] = { width, height }
    end
    function scene:dispose()
      self.disposed = self.disposed + 1
    end
    active.scenes[#active.scenes + 1] = scene
    return fakeTitleBuild(scene)
  end
  MainMenuComposition.new = fakeMenu
  love.graphics.getDimensions = function()
    return 800, 600
  end
  love.graphics.getDPIScale = function()
    return 1
  end
  love.graphics.setColor = function(r, g, b, a)
    active.color = { r, g, b, a }
  end
  love.graphics.rectangle = function(mode, x, y, width, height)
    local color = active.color
    if color ~= nil and color[1] == 1 and color[2] == 1 and color[3] == 1 and (color[4] or 1) > 0 then
      active.whiteOverlayDrawn = true
    end
    active.graphicsEvents[#active.graphicsEvents + 1] = {
      kind = "rectangle",
      mode = mode,
      color = color,
      x = x,
      y = y,
      width = width,
      height = height,
    }
  end

  local ok, err = xpcall(fn, debug.traceback)
  if App.state ~= nil then
    App.setState(nil)
  end
  if App.provisioner ~= nil then
    App._retireSelection()
  end
  active = nil

  App.state = saved.state
  App.importer = saved.importer
  App.provisioner = saved.provisioner
  App.service = saved.service
  App.epoch = saved.epoch
  App.pairIndex = saved.pairIndex
  App.pendingQuiesce = saved.pendingQuiesce
  App.selectedVersionId = saved.selectedVersionId
  App.opts = saved.opts
  App.drawableWidth = saved.drawableWidth
  App.drawableHeight = saved.drawableHeight
  App.pixelRatio = saved.pixelRatio
  App._safeRect = saved.safeRect
  App._bootSwallowedInputs = saved.bootSwallowed
  App._realTouches = saved.realTouches
  App._suspendedTouchIds = saved.suspendedTouches
  App._foreground = saved.foreground
  App._importAttempt = saved.importAttempt
  App._bootIntro = saved.bootIntro
  App._displayContext = saved.displayContext
  App._iconRepairAttempted = saved.iconRepairAttempted
  App._touchGamepadSuspended = saved.touchSuspended
  App._forceDisplayPublication = saved.forceDisplayPublication
  LauncherLoadingPresentation.new = saved.loadingNew
  MainMenuComposition.new = saved.menuNew
  love.graphics.getDimensions = saved.graphicsDimensions
  love.graphics.getDPIScale = saved.graphicsDpi
  love.graphics.setColor = saved.graphicsSetColor
  love.graphics.rectangle = saved.graphicsRectangle
  require("romdump.src.source.RomImporter").isReady = saved.romIsReady
  require("romdump.src.source.RomArchive").recoverablePath = saved.managedPath
  titleSceneModule.new = saved.titleSceneNew
  titleSceneModule.begin = saved.titleSceneBegin
  movieModule.new = saved.movieNew
  StartupAssetCache.loadOpeningScene = saved.loadOpeningScene
  HgssGame.newFirstPlayCachePreparation = saved.firstPlayFactory
  HgssGame.newStartupAudio = saved.startupAudioFactory
  StartupAudioSession.new = saved.startupAudioNew
  HgssGame.new = saved.gameFactory
  if not ok then
    error(err, 0)
  end
end

local function startTitle(versionId)
  App._selectVersion(versionId or "heartgold")
  App.update(1 / 60)
  App.update(SourceTick.DT)
  -- The adopted title spends the retail start-up calls behind white before
  -- its first animation call reads input.
  local state = App.state
  for _ = 1, 10 do
    if state == nil or state.titleAnimating then
      break
    end
    App.update(SourceTick.DT)
  end
  return state
end

local function isStartupTitle(state)
  return state ~= nil and state.phase == "title" and state.title ~= nil
end

function T.tests.title_is_presented_while_menu_and_first_play_are_pending()
  withStartup(function()
    local state = startTitle()

    Assert.isTrue(
      isStartupTitle(state),
      "the selected App epoch must present its ready title while bootstrap and first-play remain pending"
    )
    Assert.equal(#active.scenes, 1, "the selected edition constructs one title scene")
    Assert.equal(active.scenes[1].versionId, "heartgold")
    Assert.equal(#active.menus, 0, "pending bootstrap has not constructed a menu")
    Assert.isTrue(active.scenes[1].ticks > 0, "the active title advances while menu readiness is pending")
    local startupRequests = {}
    for _, request in ipairs(active.requests) do
      local selector = request.selector
      if selector.requestKind == "milestone" then
        startupRequests[#startupRequests + 1] = selector.name
      end
      Assert.isFalse(
        selector.name == "new-game-intro" and selector.urgency == "required",
        "first-play work cannot become a required menu gate"
      )
    end
    Assert.deepEqual(
      { startupRequests[1], startupRequests[2], startupRequests[3] },
      { "startup-title", "bootstrap", "startup-audio" },
      "the first startup demand batch prioritizes title before broad bootstrap"
    )
  end)
end

-- The opening movie queues the shared battle core once at title entry:
-- exactly one near-priority demand for the selected epoch, no per-leaf
-- bulk requests, and the pending core never gates the title journey.
function T.tests.opening_movie_queues_only_the_shared_battle_core_once()
  withStartup(function()
    local state = startTitle()
    Assert.isTrue(isStartupTitle(state), "the title journey reaches its movie while the shared core stays pending")
    local shared, sharedUrgency, leaves = 0, nil, {}
    local dex, dexUrgency = 0, nil
    for _, request in ipairs(active.requests) do
      local selector = request.selector
      if selector.requestKind == "battle-presentation" then
        shared = shared + 1
        sharedUrgency = selector.urgency
      elseif selector.requestKind == "pokedex" then
        dex = dex + 1
        dexUrgency = selector.urgency
      elseif
        selector.requestKind == "battle-trainer-picture"
        or selector.requestKind == "battle-ball"
        or selector.requestKind == "battle-evolution"
      then
        leaves[#leaves + 1] = selector.requestKind
      end
    end
    Assert.equal(shared, 1, "the opening movie queues the shared battle core exactly once")
    Assert.equal(sharedUrgency, "near", "the startup core demand never outranks title work")
    Assert.equal(dex, 1, "the opening movie enrolls the pokedex presentation scope once")
    Assert.equal(dexUrgency, "near", "the pokedex presentation compiles behind title and field work")
    Assert.deepEqual(leaves, {}, "the opening never bulk-enqueues leaf art")
    Assert.equal(#active.menus, 0, "the core demand precedes any menu transfer")
    Assert.equal(active.sweeps or 0, 1, "the title entry authorizes background completion once")
    for _ = 1, 10 do
      App.update(SourceTick.DT)
    end
    local reselected = 0
    for _, request in ipairs(active.requests) do
      if request.selector.requestKind == "battle-presentation" then
        reselected = reselected + 1
      end
    end
    Assert.equal(reselected, 1, "repeated movie ticks issue no duplicate global interest")
  end)
end

-- The title journey enrolls the loading stage's walking sprites with its
-- first demand batch: the small shared walker catalog queues ahead of the
-- heavy scene compiles, so the later field entry adopts ready art instead
-- of popping sprites in mid-load.
function T.tests.opening_entry_enrolls_the_loading_stage_walking_sprites_first()
  withStartup(function()
    local state = startTitle()
    Assert.isTrue(isStartupTitle(state), "the title journey reaches its movie")
    local walker, walkerUrgency, walkerAt = 0, nil, nil
    local firstNearSceneAt = nil
    for index, request in ipairs(active.requests) do
      local selector = request.selector
      if selector.requestKind == "startup-walker" then
        walker = walker + 1
        walkerUrgency = selector.urgency
        if walkerAt == nil then
          walkerAt = index
        end
      elseif selector.requestKind == "opening-scene" and selector.urgency == "near" and firstNearSceneAt == nil then
        firstNearSceneAt = index
      end
    end
    Assert.equal(walker, 1, "the opening entry enrolls the shared walking visuals once")
    Assert.equal(walkerUrgency, "near", "the walker catalog compiles behind title-critical work")
    Assert.notNil(firstNearSceneAt, "the entry still queues its near scene batch")
    Assert.isTrue(walkerAt < firstNearSceneAt, "the walking sprites queue ahead of the heavy scene compiles")
  end)
end

-- A failed save-agnostic warmup request stays a diagnostic: the title
-- journey still presents while the failure is recorded.
function T.tests.failed_core_warmup_keeps_the_title_journey()
  withStartup(function()
    active.firstPlayReady = true
    local baseRequest = App.service.request
    App.service.request = function(self, epoch, selector)
      if selector.requestKind == "battle-presentation" then
        error("synthetic battle core warmup failure")
      end
      return baseRequest(self, epoch, selector)
    end
    local state = startTitle()
    Assert.isTrue(isStartupTitle(state), "a failed core warmup never stalls the title movie")
    Assert.isTrue(
      tostring(App.startupWarmupError):find("synthetic battle core warmup failure", 1, true) ~= nil,
      "the failed warmup is preserved for the diagnostic surface: " .. tostring(App.startupWarmupError)
    )
    local leaves = {}
    for _, request in ipairs(active.requests) do
      local kind = request.selector.requestKind
      if kind == "battle-trainer-picture" or kind == "battle-ball" or kind == "battle-evolution" then
        leaves[#leaves + 1] = kind
      end
    end
    Assert.deepEqual(leaves, {}, "a failed core warmup enrolls no leaf art")
  end)
end

function T.tests.early_skip_waits_on_the_title_then_transfers_the_staged_menu_once()
  withStartup(function()
    local state = startTitle()
    Assert.isTrue(isStartupTitle(state), "the production App path reaches the title before input")

    App.keypressed("return", "return", false)
    Assert.isTrue(state.skipRequested, "the title press latches skip intent immediately")
    for _ = 1, 150 do
      App.update(SourceTick.DT)
    end
    Assert.equal(App.state, state, "pending menu readiness keeps the title installed")
    Assert.isTrue(active.scenes[1].ticks >= 150, "the title keeps animating while skip is pending")
    Assert.equal(#active.menus, 0, "a pending bootstrap has no staged menu to receive input")

    active.bootstrapReady = true
    App.update(SourceTick.DT)
    Assert.equal(#active.menus, 1, "bootstrap constructs the real menu owner through App's composition seam")
    local stagedMenu = active.menus[1]
    Assert.equal(state.stagedMenu, stagedMenu, "the title owns the menu instance it will transfer")
    Assert.isTrue(state.phase == "fadeOut" or state.phase == "fadeIn", "latched intent starts the fade automatically")
    Assert.equal(stagedMenu.inputs, 0, "the title press never reaches the staged menu")

    for _ = 1, 100 do
      if App.state == stagedMenu then
        break
      end
      App.update(SourceTick.DT)
    end
    Assert.equal(App.state, stagedMenu, "the exact staged menu becomes App's active state")
    Assert.equal(#active.menus, 1, "handoff does not reconstruct the menu")
    Assert.equal(stagedMenu.disposed, 0, "transferred ownership leaves the menu alive")
    Assert.equal(active.scenes[1].disposed, 1, "the title scene is released at handoff")
    Assert.equal(stagedMenu.inputs, 0, "no title input is replayed after transfer")
  end)
end

function T.tests.menu_readiness_does_not_skip_a_title_without_user_intent()
  withStartup(function()
    local state = startTitle()
    Assert.isTrue(isStartupTitle(state), "the production App path presents the title")
    active.bootstrapReady = true
    App.update(SourceTick.DT)
    for _ = 1, 150 do
      App.update(SourceTick.DT)
    end

    Assert.equal(App.state, state, "a ready menu does not bypass the unpressed title")
    Assert.isFalse(state.skipRequested, "menu readiness does not synthesize user intent")
    Assert.equal(#active.menus, 1, "the usable menu remains staged once")
  end)
end

function T.tests.retired_title_epoch_cannot_replace_the_new_edition()
  withStartup(function()
    local oldState = startTitle()
    Assert.isTrue(isStartupTitle(oldState), "the first selected edition reaches its title")
    local oldEpoch = App.epoch

    App._selectVersion("soulsilver")
    Assert.equal(active.scenes[1].disposed, 1, "switching retires the previous title scene")
    Assert.equal(App.selectedVersionId, "soulsilver")
    Assert.isTrue(App.epoch > oldEpoch, "edition switch owns a new selection epoch")

    active.bootstrapReady = false
    App.update(1 / 60)
    App.update(SourceTick.DT)
    Assert.isTrue(
      App.state == nil or App.state.versionId == "soulsilver" or App.state.phase == "title",
      "the retired HeartGold completion cannot replace the SoulSilver selection"
    )
    Assert.equal(active.scenes[#active.scenes].versionId, "soulsilver")
    Assert.equal(#active.menus, 0, "no late old-epoch result stages a menu into the new edition")
  end)
end

function T.tests.menu_is_staged_before_first_play_without_claiming_entry_readiness()
  withStartup(function()
    local state = startTitle()
    Assert.isTrue(isStartupTitle(state), "the source-admitted selection reaches the title before field closure")
    active.bootstrapReady = true
    App.update(SourceTick.DT)

    Assert.equal(#active.menus, 1, "bootstrap readiness stages the actual menu while field milestones remain pending")
    Assert.isFalse(App.service:firstPlayReady(App.epoch) == true, "menu readiness does not install the first-play fact")
    for _, request in ipairs(active.requests) do
      local selector = request.selector
      Assert.isFalse(
        selector.name == "new-game-intro" and selector.urgency == "required",
        "menu admission does not turn New Game's intro into a required startup gate"
      )
    end
    Assert.equal(App.state, state, "staging a menu does not replace the still-unskipped title")
  end)
end

function T.tests.white_handoff_draws_owned_frames_and_consumes_the_title_pointer_release()
  withStartup(function()
    local state = startTitle()
    Assert.isTrue(isStartupTitle(state), "the production App path presents a title before drawing")
    active.bootstrapReady = true
    App.update(SourceTick.DT)
    local menu = assert(state.stagedMenu, "the exact menu is staged under title ownership")

    App.mousepressed(400, 300, 1, false, 1)
    for _ = 1, 80 do
      active.drawEvents = {}
      active.graphicsEvents = {}
      App.draw()
      Assert.isTrue(
        #active.drawEvents > 0,
        "each transition frame draws the title or the staged menu behind its white veil"
      )
      App.update(SourceTick.DT)
    end

    Assert.equal(App.state, menu, "the white transition transfers the same staged menu")
    Assert.isTrue(active.whiteOverlayDrawn, "the title-to-menu handoff draws a white veil")
    Assert.equal(#active.menus, 1, "handoff never reconstructs the staged menu")
    Assert.equal(active.scenes[1].disposed, 1, "the title owner releases its scene once after transfer")
    App.mousereleased(790, 590, 1, false, 1)
    Assert.equal(menu.releases or 0, 0, "a pointer release captured by the title cannot click through")
    App.keypressed("n", "n", false)
    Assert.equal(menu.inputs, 1, "new input after transfer reaches the active menu")
  end)
end

function T.tests.title_and_staged_menu_dispose_once_when_the_selection_quits()
  withStartup(function()
    local state = startTitle()
    Assert.isTrue(isStartupTitle(state), "the selected App path owns a title scene before quit")
    active.bootstrapReady = true
    App.update(SourceTick.DT)
    local menu = assert(state.stagedMenu, "the menu remains staged under the title")

    App.quit()
    Assert.equal(active.scenes[1].disposed, 1, "quit disposes the title scene once")
    Assert.equal(menu.disposed, 1, "quit disposes the untransferred staged menu once")
    Assert.isTrue(active.retired ~= nil and #active.retired == 1, "quit retires the selected cache epoch")
  end)
end

function T.tests.menu_construction_failure_keeps_title_and_skip_owned_by_current_epoch()
  withStartup(function()
    local state = startTitle()
    Assert.isTrue(isStartupTitle(state), "the current epoch owns the title before menu construction")
    App.keypressed("return", "return", false)
    active.failMenuConstruction = true
    active.bootstrapReady = true
    App.update(SourceTick.DT)

    Assert.equal(App.state, state, "a failed menu constructor cannot replace the active title")
    Assert.isTrue(state.skipRequested, "menu failure preserves the user's pending skip intent")
    Assert.equal(#active.menus, 0, "a partial failed menu is never exposed as ready")
    for _ = 1, 5 do
      App.update(SourceTick.DT)
    end
    Assert.equal(active.menuAttempts, 1, "a transient construction error does not create an automatic retry loop")

    App.keypressed("r", "r", false)
    Assert.equal(active.menuAttempts, 2, "R deliberately retries staged menu construction")
    local menu = assert(state.stagedMenu, "a successful retry stages the real menu under the title")
    Assert.isTrue(state.phase == "fadeOut" or state.phase == "fadeIn", "the preserved skip begins handoff after retry")
    for _ = 1, 80 do
      if App.state == menu then
        break
      end
      App.update(SourceTick.DT)
    end
    Assert.equal(App.state, menu, "the retried staged menu receives the existing skip intent")
    Assert.equal(active.menuAttempts, 2, "retry transfers the same menu without reconstructing it")

    App.quit()
    Assert.equal(menu.disposed, 1, "quit disposes the transferred menu once")
    Assert.equal(active.scenes[1].disposed, 1, "quitting after a constructor failure disposes title resources once")
    Assert.isTrue(active.retired ~= nil and #active.retired == 1, "failure cleanup retires only the selected epoch")
  end)
end

function T.tests.title_draw_failure_shows_diagnostic_and_keeps_escape_recovery()
  withStartup(function()
    local state = startTitle()
    active.failTitleDraw = true
    local ok, failure = pcall(App.draw)

    Assert.isTrue(ok, "renderer failure is contained at the title boundary: " .. tostring(failure))
    Assert.equal(App.state, state, "a draw failure does not replace the selected title state")
    Assert.equal(state.phase, "error", "the title enters its explicit recoverable error phase")
    Assert.isTrue(
      tostring(state.titleError):match("synthetic title renderer draw failure") ~= nil,
      "the draw failure is preserved for the diagnostic surface"
    )
    App.keypressed("escape", "escape", false)
    Assert.isTrue(App.state ~= state, "Escape can leave the failed title without a renderer retry")
    Assert.equal(active.scenes[1].disposed, 1, "leaving releases the failed renderer once")
  end)
end

function T.tests.title_owned_prewarm_uses_near_priority_and_disposes_with_selection()
  withStartup(function()
    local preparation = { disposed = 0, polls = 0 }
    function preparation:poll()
      self.polls = self.polls + 1
      return false, nil
    end
    function preparation:dispose()
      self.disposed = self.disposed + 1
    end
    HgssGame.newFirstPlayCachePreparation = function(options)
      Assert.equal(options.urgency, "near", "optional startup warmup cannot outrank title work")
      return preparation
    end

    App._selectVersion("heartgold")
    App.update(1 / 60)
    App.update(SourceTick.DT)
    App.update(SourceTick.DT)
    Assert.equal(preparation.polls, 1, "title availability starts the optional first-play poll")
    Assert.equal(preparation.disposed, 0, "pending first-play work remains owned by the selected epoch")
    App.quit()
    Assert.equal(
      preparation.disposed,
      1,
      "retiring the selected epoch disposes its pending first-play preparation once"
    )
  end)
end

function T.tests.title_audio_events_use_the_bounded_borrowed_callbacks()
  withStartup(function()
    local events = { opening = 0, titleReady = 0, prompt = 0, skip = 0 }
    StartupAudioSession.new = function()
      return {
        beginOpening = function()
          events.opening = events.opening + 1
          return true
        end,
        bindTitleRecord = function(self, record)
          assert(type(record) == "table" and type(record.crySpeciesId) == "number")
          if self.titleRecord ~= nil then
            assert(self.titleRecord.crySpeciesId == record.crySpeciesId)
            return
          end
          self.titleRecord = { crySpeciesId = record.crySpeciesId }
        end,
        beginTitle = function()
          events.titleReady = events.titleReady + 1
        end,
        notifySkip = function()
          events.prompt = events.prompt + 1
        end,
        beginFade = function()
          events.skip = events.skip + 1
        end,
        update = function() end,
        dispose = function() end,
      }
    end

    local state = startTitle()
    Assert.isTrue(isStartupTitle(state), "the acknowledged opening hands off to the realized title")
    Assert.equal(events.opening, 1, "one acknowledgement starts the opening soundtrack")
    Assert.equal(events.titleReady, 1, "the title theme starts once at title entry")
    App.keypressed("return", "return", false)
    Assert.equal(events.prompt, 1, "the first title press emits the prompt/cry event")
    Assert.equal(events.skip, 0, "the transition cue waits for actual menu readiness")
    active.bootstrapReady = true
    App.update(SourceTick.DT)
    Assert.equal(events.skip, 1, "the skip fade emits one cue only after staging")
    App.keypressed("return", "return", false)
    Assert.equal(events.titleReady, 1, "later input never replays title startup audio")
    Assert.equal(events.prompt, 1, "repeat skip intent never replays the prompt event")
    Assert.equal(events.skip, 1, "the fade-start event is emitted once")
    Assert.isTrue(state.phase == "fadeOut" or state.phase == "fadeIn", "audio does not bypass the visual handoff")
  end)
end

function T.tests.transferred_loading_routes_touch_cancel_without_skipping_the_movie()
  withStartup(function()
    active.titleAssetsReady = false
    local waiting = startTitle()
    -- The finished movie is held while the title builds: no loader frame
    -- appears between them, so Cancel leaves from the held movie phase.
    Assert.equal(waiting.phase, "movie", "pending title work holds the movie frame, never the loader")
    local loading = assert(waiting.loading, "the transferred loader remains owned by startup")
    local movie = assert(waiting.movie, "the finished movie is retained while the title builds")
    Assert.isFalse(waiting.skipRequested, "holding never latches a title skip")
    Assert.isFalse(waiting.movieSkipRequested, "holding without input latches no movie skip")
    App.keypressed("escape", "escape", false)
    Assert.isNil(App.selectedVersionId, "the held-movie Cancel route retires the selected epoch")
    Assert.equal(loading.disposals, 1, "returning to selection disposes the transferred loader once")
    Assert.equal(movie.disposed, 1, "returning to selection disposes the held movie once")
    Assert.equal(
      getmetatable(App.state).__index,
      require("app.src.launcher.GameSelectState"),
      "Cancel restores game selection"
    )
  end)
end

function T.tests.startup_audio_has_one_app_owner_through_title_menu_game_return_and_quit()
  withStartup(function()
    local function newSession(options)
      Assert.isTrue(
        options.versionId == "heartgold" or options.versionId == "soulsilver",
        "the session is bound to the selected edition"
      )
      local session = { versionId = options.versionId, events = {}, updates = 0, disposals = 0 }
      function session:beginOpening()
        self.events[#self.events + 1] = "opening"
        return true
      end
      function session:bindTitleRecord(record)
        assert(type(record) == "table" and type(record.crySpeciesId) == "number")
        if self.titleRecord ~= nil then
          assert(self.titleRecord.crySpeciesId == record.crySpeciesId)
          return
        end
        self.titleRecord = { crySpeciesId = record.crySpeciesId }
      end
      function session:beginMovieCycle() end
      function session:beginTitle()
        self.events[#self.events + 1] = "title"
      end
      function session:notifySkip()
        self.events[#self.events + 1] = "cry"
      end
      function session:beginFade()
        self.events[#self.events + 1] = "fade"
      end
      function session:playMenuCue()
        self.events[#self.events + 1] = "menu"
      end
      function session:update()
        self.updates = self.updates + 1
      end
      function session:dispose()
        self.disposals = self.disposals + 1
      end
      active.audioSessions[#active.audioSessions + 1] = session
      return session
    end
    StartupAudioSession.new = newSession

    local baseObserve = App.service.observe
    App.service.observe = function(self, epoch, selector)
      if selector.requestKind == "milestone" and selector.name == "startup-audio" then
        return active.audioReady == true, nil
      end
      return baseObserve(self, epoch, selector)
    end
    active.audioReady = true
    active.titleAssetsReady = false
    local waiting = startTitle()
    Assert.equal(waiting.phase, "movie", "pending title assets hold the finished movie frame, never the loader")
    Assert.isTrue(
      waiting.movie ~= nil and waiting.movie:isFinished(),
      "the instant movie is retained while the title builds"
    )
    Assert.isNil(waiting.title, "no title presents before its geometry is ready")
    Assert.equal(#active.audioSessions, 1, "movie admission constructs audio independently of title geometry")
    active.titleAssetsReady = true
    local title = waiting
    for _ = 1, 20 do
      App.update(SourceTick.DT)
      if title.phase == "title" then
        break
      end
    end
    Assert.isTrue(isStartupTitle(title), "acknowledged visual and soundtrack readiness present the title")
    Assert.equal(#active.audioSessions, 1, "movie admission creates one app-owned audio session")
    local session = active.audioSessions[1]
    Assert.deepEqual(session.events, { "opening" }, "movie admission starts the opening without a title cue")
    -- The title theme starts on the last retail title start-up call.
    for _ = 1, 10 do
      if title.titleAnimating then
        break
      end
      App.update(SourceTick.DT)
    end
    Assert.deepEqual(session.events, { "opening", "title" }, "the title theme starts once after title readiness")
    local menuUpdateCount = session.updates
    App.update(1 / 60)
    Assert.equal(session.updates, menuUpdateCount + 1, "each App host update pumps the one session once")

    App.keypressed("return", "return", false)
    Assert.deepEqual(session.events, { "opening", "title", "cry" }, "the first valid skip requests one legendary cry")
    for _ = 1, 75 do
      App.update(SourceTick.DT)
    end
    Assert.deepEqual(
      session.events,
      { "opening", "title", "cry" },
      "the title remains audible and unfaded while the menu is still pending"
    )

    active.bootstrapReady = true
    App.update(SourceTick.DT)
    local stagedMenu = assert(title.stagedMenu)
    local menuAudio = assert(stagedMenu.options.audio, "the staged menu receives a borrowed cue callback")
    Assert.isTrue(type(menuAudio.playMenuCue) == "function", "the staged menu has only its semantic cue operation")
    Assert.deepEqual(session.events, { "opening", "title", "cry", "fade" }, "staging alone emits no menu audio")
    for _ = 1, 80 do
      if App.state == stagedMenu then
        break
      end
      App.update(SourceTick.DT)
    end
    Assert.equal(App.state, stagedMenu, "the same staged menu receives the title handoff")
    Assert.equal(#active.audioSessions, 1, "the title/menu handoff does not construct another sink")
    Assert.equal(session.disposals, 0, "the transferred menu retains its borrowed session")
    menuAudio.playMenuCue()
    Assert.deepEqual(
      session.events,
      { "opening", "title", "cry", "fade", "menu" },
      "the active menu routes its semantic cue through the original session"
    )

    local gameOptions
    HgssGame.new = function(options)
      gameOptions = options
      Assert.equal(session.disposals, 1, "startup output closes before the retail game takes ownership")
      return {
        dispose = function() end,
      }
    end
    App._launchGameWithProvisioner("heartgold", { kind = "new_game" })
    Assert.equal(session.disposals, 1, "entering the game releases the startup session exactly once")
    assert(gameOptions, "the production game handoff is composed")
    local profile = App.inputProfile
    Assert.equal(
      gameOptions.inputProfile.current().family,
      profile:current().family,
      "the game port reads the live profile snapshot through its narrow convention"
    )
    profile:observePointer()
    Assert.isTrue(
      gameOptions.inputProfile.current().family == "pointer",
      "the read-only game port reflects later host observations"
    )
    gameOptions.onExit({ kind = "main_menu" })
    Assert.equal(#active.audioSessions, 2, "returning to the menu creates an effects-capable session")
    Assert.deepEqual(active.audioSessions[2].events, {}, "returning from gameplay does not replay title music or cry")

    App._selectVersion("soulsilver")
    Assert.equal(active.audioSessions[2].disposals, 1, "edition selection releases the previous menu session once")
    App.update(SourceTick.DT)
    App.update(SourceTick.DT)
    -- The title theme, and its session, start on the last title start-up call.
    for _ = 1, 10 do
      if App.state ~= nil and App.state.titleAnimating then
        break
      end
      App.update(SourceTick.DT)
    end
    Assert.equal(
      #active.audioSessions,
      3,
      "the new selected edition obtains one audio session after its title is ready"
    )
    Assert.equal(active.audioSessions[3].versionId, "soulsilver")
    App.quit()
    Assert.equal(active.audioSessions[3].disposals, 1, "quit releases the current edition session once")
  end)
end

function T.tests.post_install_warmup_failure_keeps_the_single_installed_menu()
  withStartup(function()
    local state = startTitle()
    Assert.isTrue(isStartupTitle(state), "the selected title is active before the skip")
    local provisioner = assert(App.provisioner, "the selection owns its provisioner through handoff")
    local epoch = App.epoch
    provisioner.startBackgroundWarmup = function(_)
      error("synthetic post-install warmup failure")
    end

    App.keypressed("return", "return", false)
    Assert.isTrue(state.skipRequested, "the press latches skip intent before menu readiness")
    for _ = 1, 30 do
      App.update(SourceTick.DT)
    end
    Assert.equal(App.state, state, "pending menu readiness keeps the title installed")

    active.bootstrapReady = true
    for _ = 1, 120 do
      App.update(SourceTick.DT)
      if App.state ~= state then
        break
      end
    end
    local menu = App.state
    Assert.equal(#active.menus, 1, "the failed warmup never reconstructs the menu")
    Assert.equal(menu, active.menus[1], "exactly the staged menu installs despite the post-install failure")
    Assert.equal(menu.disposed, 0, "the installed menu stays alive")
    Assert.equal(active.scenes[1].disposed, 1, "the title scene releases once at handoff")
    Assert.equal(state.phase, "transferred", "a committed handoff never returns to the title phase")
    Assert.isNil(state.stagedMenu, "the committed title holds no menu to resurrect")
    Assert.equal(App.epoch, epoch, "the selected epoch survives the optional failure")
    Assert.isTrue(App.provisioner == provisioner, "the selected provisioner survives the optional failure")
    Assert.equal(#active.epochs, 1, "no replacement selection is minted by the failure")
    for _ = 1, 30 do
      App.update(SourceTick.DT)
    end
    Assert.equal(App.state, menu, "later updates keep the single installed menu")
  end)
end

function T.tests.soundtrack_readiness_gates_movie_then_title_and_menu()
  withStartup(function()
    local baseObserve = App.service.observe
    App.service.observe = function(self, epoch, selector)
      if selector.requestKind == "milestone" and selector.name == "startup-audio" then
        return active.audioReady == true, nil
      end
      return baseObserve(self, epoch, selector)
    end
    App._selectVersion("heartgold")
    for _ = 1, 5 do
      App.update(SourceTick.DT)
    end
    local waiting = assert(App.state, "the selected startup remains owned while audio is pending")
    Assert.equal(waiting.phase, "loading", "pending soundtrack banks hold the movie and title")
    Assert.equal(waiting.audioReady, false, "the startup owner has not observed soundtrack readiness")
    Assert.equal(App.startupAudioSession, nil, "pending soundtrack banks construct no session")
    Assert.notNil(waiting.movie, "the complete visual closure stages behind the pending soundtrack")
    Assert.equal(waiting.movie.ticks, 0, "no movie tick advances before soundtrack acknowledgment")
    Assert.equal(#active.menus, 0)

    active.audioReady = true
    for _ = 1, 20 do
      App.update(SourceTick.DT)
      if App.state ~= nil and App.state.phase == "title" then
        break
      end
    end
    local state = assert(App.state, "acknowledged audio admits the ordinary startup journey")
    Assert.equal(state.phase, "title", "the instant fixture movie hands off to the visual title")
    Assert.equal(#active.menus, 0, "the title still waits for explicit input")
    active.bootstrapReady = true
    for _ = 1, 10 do
      if state.titleAnimating then
        break
      end
      App.update(SourceTick.DT)
    end
    App.keypressed("return", "return", false)
    for _ = 1, 120 do
      App.update(SourceTick.DT)
      if App.state ~= state then
        break
      end
    end
    Assert.equal(App.state, active.menus[1], "explicit title input reaches the staged menu")
  end)
end

function T.tests.failed_soundtrack_keeps_the_loader_until_escape()
  withStartup(function()
    local baseObserve = App.service.observe
    App.service.observe = function(self, epoch, selector)
      if selector.requestKind == "milestone" and selector.name == "startup-audio" then
        return false, "synthetic soundtrack failure"
      end
      return baseObserve(self, epoch, selector)
    end
    App._selectVersion("heartgold")
    for _ = 1, 5 do
      App.update(SourceTick.DT)
    end
    local state = assert(App.state, "required soundtrack failure keeps the startup owner installed")
    Assert.equal(state.phase, "loading", "failed soundtrack readiness never admits the movie")
    Assert.notNil(state.movie, "the visual closure remains staged behind the failed soundtrack")
    Assert.equal(state.movie.ticks, 0)
    Assert.notNil(state.audioError, "the required audio failure stays diagnostic")
    Assert.equal(#active.menus, 0)
    App.keypressed("escape")
    Assert.isNil(App.provisioner, "escape retires the failed selected epoch")
    Assert.equal(type(App.state.view), "function", "recovery returns to game selection")
  end)
end

function T.tests.throwing_transfer_callback_propagates_without_resurrecting_the_title()
  withStartup(function()
    local StartupTitleState = require("app.src.launcher.StartupTitleState")
    local host = {
      requestMilestone = function(name, _)
        return true, nil
      end,
      requestOpeningScene = function(_sceneNumber, _urgency)
        return true, nil
      end,
      milestoneStatus = function(_)
        return { state = "ready", ready = 1, total = 1, failure = nil }
      end,
    }
    local transfers = 0
    local menu = {
      draw = function() end,
      dispose = function() end,
    }
    local state = StartupTitleState.new({
      versionId = "heartgold",
      epoch = 7,
      cacheFs = generatedView(),
      assetRuntime = selectedRuntime(),
      derivedAssets = host,
      stageMenu = function()
        return menu
      end,
      onFinished = function(_)
        transfers = transfers + 1
        error("synthetic commit failure after install")
      end,
      isCurrent = function()
        return true
      end,
      width = 800,
      height = 600,
      loading = newLoadingPresentation(),
      audio = {
        openingReady = function()
          return true
        end,
      },
    })
    for _ = 1, 5 do
      state:update(SourceTick.DT)
    end
    Assert.equal(state.phase, "title", "visual readiness presents the title before input")
    state:keypressed("return", "return", false)
    Assert.isTrue(state.skipRequested, "the press latches skip intent")
    local failure = nil
    for _ = 1, 120 do
      local ok, err = pcall(state.update, state, 1 / 30)
      if not ok then
        failure = err
        break
      end
    end
    Assert.isTrue(failure ~= nil, "a true commit failure propagates to the caller")
    Assert.equal(transfers, 1, "the transfer callback runs exactly once")
    Assert.isTrue(state.transferred, "the transfer stays committed")
    Assert.equal(state.phase, "transferred", "a failed callback never returns the title phase")
    Assert.isNil(state.stagedMenu, "the committed title holds no menu to resurrect")
    state:update(SourceTick.DT)
    Assert.equal(transfers, 1, "later updates never re-enter the transfer")
    state:dispose()
  end)
end

-- An already renderable opening starts on the next eligible update once all
-- five scenes and the soundtrack are ready; import origin adds no dwell.
function T.tests.renderable_movie_waits_for_opening_admission_then_starts_without_dwell()
  local StartupTitleState = require("app.src.launcher.StartupTitleState")
  local CacheFs = require("libs.storage.src.CacheFs")
  local MovieModule = require("libs.hgss.src.presentation.HgssOpeningMovie")
  local saved = {
    forVersion = CacheFs.forVersion,
    loadScenes = MovieModule.loadValidatedScenes,
    movieNew = MovieModule.new,
  }
  local restoreTitle = stubTitleAssets()
  local function fakeLoading()
    local presentation = {}
    function presentation:update() end
    function presentation:resize() end
    function presentation:draw() end
    function presentation:dispose() end
    function presentation:adoptGeneratedAssets()
      return true
    end
    return presentation
  end
  local function fakeHost()
    local host = {}
    function host.requestMilestone(name, _)
      if name == "startup-loader" or name == "startup-title" or name == "startup-audio" then
        return true, nil
      end
      return false, nil
    end
    function host.requestOpeningScene(_, _)
      return true, nil
    end
    function host.milestoneStatus(_)
      return { state = "ready", ready = 1, total = 1, failure = nil }
    end
    return host
  end
  local function fakeMovie()
    local movie = { draws = 0, ticks = 0 }
    function movie:updateFixed()
      self.ticks = self.ticks + 1
    end
    function movie:draw()
      self.draws = self.draws + 1
    end
    function movie:resize() end
    function movie:skipAllowed()
      return false
    end
    function movie:requestSkip()
      return false
    end
    function movie:isFinished()
      return false
    end
    function movie:sceneNumber()
      return 1
    end
    function movie:dispose() end
    return movie
  end
  local function build(admitOpening)
    local staged = fakeMovie()
    CacheFs.forVersion = function(_)
      return {}
    end
    MovieModule.loadValidatedScenes = function()
      return { {}, {}, {}, {}, {} }
    end
    MovieModule.new = function(_)
      return staged
    end
    local state = StartupTitleState.new({
      versionId = "soulsilver",
      epoch = 7,
      cacheFs = generatedView(),
      assetRuntime = selectedRuntime(),
      derivedAssets = fakeHost(),
      stageMenu = function()
        error("the movie beat test never stages a menu")
      end,
      onFinished = function()
        error("the movie beat test never finishes")
      end,
      isCurrent = function()
        return true
      end,
      width = 800,
      height = 600,
      loading = fakeLoading(),
      admitOpening = admitOpening,
      beginWarmup = function()
        staged.warmups = (staged.warmups or 0) + 1
      end,
      audio = {
        openingReady = function()
          staged.sounds = (staged.sounds or 0) + 1
          return true
        end,
      },
    })
    return state, staged
  end
  local function restore()
    CacheFs.forVersion = saved.forVersion
    MovieModule.loadValidatedScenes = saved.loadScenes
    MovieModule.new = saved.movieNew
    restoreTitle()
  end
  local ok, err = xpcall(function()
    local state, staged = build()
    state:update(SourceTick.DT)
    Assert.notNil(state.movie, "the five ready scenes stage the movie behind the loader")
    state:update(SourceTick.DT)
    Assert.equal(state.phase, "movie", "the ready entry starts without a decorative dwell")
    for _ = 1, 2 do
      state:update(SourceTick.DT)
    end
    state:draw()
    Assert.isTrue(staged.draws >= 1, "the entered movie paints its first frame")
    state:dispose()

    local admitted = false
    local gated, gatedMovie = build(function()
      return admitted
    end)
    Assert.equal(type(gated.isAwaitingOpening), "function", "startup publishes its pre-opening query")
    Assert.isTrue(gated:isAwaitingOpening())
    gated:update(SourceTick.DT)
    Assert.notNil(gated.movie, "the complete opening stages while admission is closed")
    gated:update(SourceTick.DT)
    Assert.equal(gated.phase, "loading", "closed foreground admission keeps the neutral loader visible")
    Assert.equal(gatedMovie.ticks, 0, "no hidden movie tick advances")
    Assert.equal(gatedMovie.sounds or 0, 0, "no hidden retail soundtrack starts")
    Assert.equal(gatedMovie.warmups or 0, 0, "warmup waits for actual entry")
    admitted = true
    gated:update(SourceTick.DT)
    Assert.equal(gated.phase, "movie")
    Assert.equal(gatedMovie.sounds, 1, "admission acknowledges the soundtrack once")
    Assert.equal(gatedMovie.warmups, 1, "actual entry fires warmup once")
    Assert.isFalse(gated:isAwaitingOpening())
    gated:dispose()
  end, debug.traceback)
  restore()
  if not ok then
    error(err, 0)
  end
end

-- A staged opening movie waits behind the visible loader while its
-- soundtrack banks are still pending: no source tick advances and no
-- movie frame draws until the selected audio session confirms the start.
function T.tests.movie_holds_loader_until_soundtrack_start_is_confirmed()
  local StartupTitleState = require("app.src.launcher.StartupTitleState")
  local CacheFs = require("libs.storage.src.CacheFs")
  local MovieModule = require("libs.hgss.src.presentation.HgssOpeningMovie")
  local saved = {
    forVersion = CacheFs.forVersion,
    loadScenes = MovieModule.loadValidatedScenes,
    movieNew = MovieModule.new,
  }
  local restoreTitle = stubTitleAssets()
  local audioPending = true
  local audioUrgencies = {}
  local order = {}
  local sounds = 0
  local ticks = 0
  local draws = 0
  local function fakeLoading()
    local presentation = {}
    function presentation:update() end
    function presentation:resize() end
    function presentation:draw() end
    function presentation:dispose() end
    function presentation:adoptGeneratedAssets()
      return true
    end
    return presentation
  end
  local host = {}
  function host.requestMilestone(name, urgency)
    if name == "startup-audio" then
      audioUrgencies[#audioUrgencies + 1] = urgency
      if audioPending then
        return false, nil
      end
      return true, nil
    end
    if name == "startup-loader" or name == "startup-title" then
      return true, nil
    end
    return false, nil
  end
  function host.requestOpeningScene(_, _)
    return true, nil
  end
  local movie = { disposed = 0 }
  function movie:updateFixed()
    ticks = ticks + 1
    order[#order + 1] = "tick"
  end
  function movie:draw()
    draws = draws + 1
  end
  function movie:resize() end
  function movie:skipAllowed()
    return false
  end
  function movie:requestSkip()
    return false
  end
  function movie:isFinished()
    return false
  end
  function movie:sceneNumber()
    return 1
  end
  function movie:dispose()
    self.disposed = self.disposed + 1
  end
  local audio = {}
  function audio.openingReady()
    sounds = sounds + 1
    order[#order + 1] = "sound"
    return true
  end
  CacheFs.forVersion = function(_)
    return {}
  end
  MovieModule.loadValidatedScenes = function()
    return { {}, {}, {}, {}, {} }
  end
  MovieModule.new = function(_)
    return movie
  end
  local ok, err = xpcall(function()
    local state = StartupTitleState.new({
      versionId = "heartgold",
      epoch = 7,
      cacheFs = generatedView(),
      assetRuntime = selectedRuntime(),
      derivedAssets = host,
      stageMenu = function()
        error("the soundtrack hold test never stages a menu")
      end,
      onFinished = function()
        error("the soundtrack hold test never finishes")
      end,
      isCurrent = function()
        return true
      end,
      width = 800,
      height = 600,
      loading = fakeLoading(),
      audio = audio,
    })
    for _ = 1, 5 do
      state:update(SourceTick.DT)
    end
    Assert.notNil(state.movie, "the five ready scenes stage the movie behind the loader")
    Assert.equal(state.phase, "loading", "pending soundtrack banks keep the loader visible")
    Assert.equal(ticks, 0, "no source tick advances while the soundtrack is pending")
    Assert.equal(sounds, 0, "no soundtrack start is confirmed while its banks are pending")
    local required = false
    for _, urgency in ipairs(audioUrgencies) do
      if urgency == "required" then
        required = true
      end
    end
    Assert.isTrue(required, "the staged movie demands its soundtrack banks ahead of visuals")
    state:draw()
    Assert.equal(draws, 0, "the loader draw shows no movie frame while the soundtrack is pending")
    audioPending = false
    for _ = 1, 5 do
      state:update(SourceTick.DT)
    end
    Assert.equal(sounds, 1, "readiness confirms exactly one soundtrack start")
    Assert.equal(state.phase, "movie", "the confirmed soundtrack admits the staged movie")
    local firstSound, firstTick = nil, nil
    for index, kind in ipairs(order) do
      if kind == "sound" and firstSound == nil then
        firstSound = index
      end
      if kind == "tick" and firstTick == nil then
        firstTick = index
      end
    end
    Assert.notNil(firstSound, "the soundtrack start is recorded")
    Assert.notNil(firstTick, "the admitted movie advances")
    Assert.isTrue(firstSound < firstTick, "the soundtrack start precedes the first movie tick")
    for _ = 1, 5 do
      state:update(SourceTick.DT)
    end
    Assert.equal(sounds, 1, "later updates never restart the admitted soundtrack")
    state:dispose()
  end, debug.traceback)
  CacheFs.forVersion = saved.forVersion
  MovieModule.loadValidatedScenes = saved.loadScenes
  MovieModule.new = saved.movieNew
  restoreTitle()
  if not ok then
    error(err, 0)
  end
end

-- A terminal soundtrack failure and a rejected soundtrack start both keep
-- the loader visible with an explicit diagnostic: the movie never plays
-- silently and the selection can still be cancelled.
function T.tests.audio_failure_keeps_loader_visible_instead_of_silent_movie()
  local StartupTitleState = require("app.src.launcher.StartupTitleState")
  local CacheFs = require("libs.storage.src.CacheFs")
  local MovieModule = require("libs.hgss.src.presentation.HgssOpeningMovie")
  local saved = {
    forVersion = CacheFs.forVersion,
    loadScenes = MovieModule.loadValidatedScenes,
    movieNew = MovieModule.new,
  }
  local restoreTitle = stubTitleAssets()
  local function runCase(mode)
    local ticks = 0
    local statuses = {}
    local cancelled = false
    local function fakeLoading()
      local presentation = {}
      function presentation:update() end
      function presentation:resize() end
      function presentation:draw(status)
        statuses[#statuses + 1] = status
      end
      function presentation:dispose() end
      function presentation:adoptGeneratedAssets()
        return true
      end
      return presentation
    end
    local host = {}
    function host.requestMilestone(name, _)
      if name == "startup-audio" then
        if mode == "bank failure" then
          return false, "synthetic bank failure"
        end
        return true, nil
      end
      if name == "startup-loader" or name == "startup-title" then
        return true, nil
      end
      return false, nil
    end
    function host.requestOpeningScene(_, _)
      return true, nil
    end
    local movie = {}
    function movie:updateFixed()
      ticks = ticks + 1
    end
    function movie:draw() end
    function movie:resize() end
    function movie:skipAllowed()
      return false
    end
    function movie:requestSkip()
      return false
    end
    function movie:isFinished()
      return false
    end
    function movie:sceneNumber()
      return 1
    end
    function movie:dispose() end
    local audio = {}
    function audio.openingReady()
      if mode == "rejected start" then
        return false, "synthetic play failure"
      end
      error("the " .. mode .. " case never confirms a soundtrack start")
    end
    CacheFs.forVersion = function(_)
      return {}
    end
    MovieModule.loadValidatedScenes = function()
      return { {}, {}, {}, {}, {} }
    end
    MovieModule.new = function(_)
      return movie
    end
    local ok, err = xpcall(function()
      local state = StartupTitleState.new({
        versionId = "heartgold",
        epoch = 7,
        cacheFs = generatedView(),
        assetRuntime = selectedRuntime(),
        derivedAssets = host,
        stageMenu = function()
          error("the " .. mode .. " case never stages a menu")
        end,
        onFinished = function()
          error("the " .. mode .. " case never finishes")
        end,
        onCancel = function()
          cancelled = true
        end,
        isCurrent = function()
          return true
        end,
        width = 800,
        height = 600,
        loading = fakeLoading(),
        audio = audio,
      })
      for _ = 1, 5 do
        state:update(SourceTick.DT)
      end
      Assert.isFalse(state.phase == "movie", "the " .. mode .. " never admits a silent movie")
      Assert.equal(ticks, 0, "the " .. mode .. " advances no source tick")
      state:draw()
      Assert.notNil(statuses[#statuses], "the " .. mode .. " stays visible with a diagnostic")
      state:keypressed("escape", "escape", false)
      Assert.isTrue(cancelled, "the " .. mode .. " still honours selection cancel")
      state:dispose()
    end, debug.traceback)
    CacheFs.forVersion = saved.forVersion
    MovieModule.loadValidatedScenes = saved.loadScenes
    MovieModule.new = saved.movieNew
    restoreTitle()
    if not ok then
      error(err, 0)
    end
  end
  runCase("bank failure")
  runCase("rejected start")
end

-- Primed host output precedes the first movie tick: the admitted voice
-- queues and starts before any source tick, a refused first queue holds
-- the loader without a tick, and the retry reuses the accepted voice.
function T.tests.primed_output_precedes_first_tick_and_refusal_holds_loader()
  local StartupTitleState = require("app.src.launcher.StartupTitleState")
  local CacheFs = require("libs.storage.src.CacheFs")
  local MovieModule = require("libs.hgss.src.presentation.HgssOpeningMovie")
  local LoveAudioSink = require("game.src.audio.LoveAudioSink")
  local saved = {
    forVersion = CacheFs.forVersion,
    loadScenes = MovieModule.loadValidatedScenes,
    movieNew = MovieModule.new,
  }
  local restoreTitle = stubTitleAssets()
  local function fakeLoading()
    local presentation = {}
    function presentation:update() end
    function presentation:resize() end
    function presentation:draw() end
    function presentation:dispose() end
    function presentation:adoptGeneratedAssets()
      return true
    end
    return presentation
  end
  local function fakeHostDrained(order)
    local ffi = require("ffi")
    local host = { sources = {}, soundData = {}, refuseQueue = false }
    function host.newSoundData(frames, sampleRate, bitDepth, channels)
      local backing = ffi.new("int16_t[?]", frames * channels)
      local data = {
        frames = frames,
        released = 0,
      }
      function data:getSample()
        return 0
      end
      function data:getSampleCount()
        return frames
      end
      function data:getChannelCount()
        return channels
      end
      function data:getSize()
        return frames * channels * 2
      end
      function data:getFFIPointer()
        return backing
      end
      function data:setSample() end
      function data:release()
        self.released = self.released + 1
      end
      host.soundData[#host.soundData + 1] = data
      return data
    end
    function host.newQueueableSource(sampleRate, bitDepth, channels, bufferCount)
      local source = {
        queueCalls = {},
        playCalls = 0,
        playing = false,
        free = bufferCount,
        released = 0,
      }
      function source:queue(data)
        if host.refuseQueue then
          return false
        end
        self.queueCalls[#self.queueCalls + 1] = data
        order[#order + 1] = "primed"
        self.free = self.free - 1
      end
      function source:play()
        self.playCalls = self.playCalls + 1
        self.playing = true
        return true
      end
      function source:isPlaying()
        return self.playing
      end
      function source:getFreeBufferCount()
        return self.free
      end
      function source:release()
        self.released = self.released + 1
      end
      host.sources[#host.sources + 1] = source
      return source
    end
    return host
  end
  local function buildSession(host, playCounter)
    local sound = {}
    function sound:playMusic(_)
      playCounter.count = playCounter.count + 1
      return true
    end
    function sound:play() end
    function sound:playCry() end
    function sound:fadeMusicOut() end
    function sound:stopMusic() end
    function sound:updateSoundFrame() end
    local renderer = {}
    function renderer:renderIntoInt16(ptr, frames)
      local ffi = require("ffi")
      ffi.fill(ptr, frames * 2 * 2, 0)
    end
    local sink = LoveAudioSink.new({
      audio = host,
      sound = host,
      renderer = renderer,
      sampleRate = 32768,
    })
    return StartupAudioSession.new({
      versionId = "heartgold",
      titleRecord = { crySpeciesId = 250 },
      audioComposition = { sound = sound, sink = sink },
    }),
      sink
  end
  local function fakeHostMilestones()
    local host = {}
    function host.requestMilestone(name, _)
      if name == "startup-audio" or name == "startup-loader" or name == "startup-title" then
        return true, nil
      end
      return false, nil
    end
    function host.requestOpeningScene(_, _)
      return true, nil
    end
    return host
  end
  local ok, err = xpcall(function()
    -- Refused first queue holds the loader without a tick and without a
    -- duplicated voice on retry.
    do
      local order = {}
      local ticks = 0
      local host = fakeHostDrained(order)
      host.refuseQueue = true
      local playCounter = { count = 0 }
      local session, _ = buildSession(host, playCounter)
      local movie = {}
      function movie:updateFixed()
        ticks = ticks + 1
        order[#order + 1] = "tick"
      end
      function movie:draw() end
      function movie:resize() end
      function movie:skipAllowed()
        return false
      end
      function movie:requestSkip()
        return false
      end
      function movie:isFinished()
        return false
      end
      function movie:sceneNumber()
        return 1
      end
      function movie:dispose() end
      CacheFs.forVersion = function(_)
        return {}
      end
      MovieModule.loadValidatedScenes = function()
        return { {}, {}, {}, {}, {} }
      end
      MovieModule.new = function(_)
        return movie
      end
      local state = StartupTitleState.new({
        versionId = "heartgold",
        epoch = 11,
        cacheFs = generatedView(),
        assetRuntime = selectedRuntime(),
        derivedAssets = fakeHostMilestones(),
        stageMenu = function()
          error("refused queue never stages a menu")
        end,
        onFinished = function()
          error("refused queue never finishes")
        end,
        isCurrent = function()
          return true
        end,
        width = 800,
        height = 600,
        loading = fakeLoading(),
        audio = {
          openingReady = function()
            return session:beginOpening()
          end,
        },
      })
      for _ = 1, 5 do
        state:update(SourceTick.DT)
      end
      Assert.isFalse(state.phase == "movie", "a refused first queue never admits the movie")
      Assert.equal(ticks, 0, "a refused first queue advances no source tick")
      Assert.equal(playCounter.count, 1, "the refused priming still accepts the voice once")
      host.refuseQueue = false
      for _ = 1, 5 do
        state:update(SourceTick.DT)
      end
      Assert.isTrue(state.phase == "movie", "the retry primes and admits the movie")
      Assert.isTrue(ticks > 0, "the admitted movie ticks")
      Assert.equal(playCounter.count, 1, "the retry must not restart the accepted voice")
      local firstPrimed, firstTick = nil, nil
      for index, kind in ipairs(order) do
        if kind == "primed" and firstPrimed == nil then
          firstPrimed = index
        end
        if kind == "tick" and firstTick == nil then
          firstTick = index
        end
      end
      Assert.notNil(firstPrimed, "the retry queues host output")
      Assert.notNil(firstTick, "the admitted movie ticks")
      Assert.isTrue(firstPrimed < firstTick, "queue and start precede the first movie tick")
      state:dispose()
      session:dispose()
    end
  end, debug.traceback)
  CacheFs.forVersion = saved.forVersion
  MovieModule.loadValidatedScenes = saved.loadScenes
  MovieModule.new = saved.movieNew
  restoreTitle()
  if not ok then
    error(err, 0)
  end
end

-- Output loss during an active movie is visible and bounded: the active
-- movie stops ticking with its diagnostic, releases once, leaves other
-- phases alone, and a replay primes a fresh track.
function T.tests.active_movie_output_loss_is_visible_and_replay_primes_fresh_track()
  local StartupTitleState = require("app.src.launcher.StartupTitleState")
  local CacheFs = require("libs.storage.src.CacheFs")
  local MovieModule = require("libs.hgss.src.presentation.HgssOpeningMovie")
  local LoveAudioSink = require("game.src.audio.LoveAudioSink")
  local saved = {
    forVersion = CacheFs.forVersion,
    loadScenes = MovieModule.loadValidatedScenes,
    movieNew = MovieModule.new,
    appState = App.state,
    appAudio = App.startupAudioSession,
    appError = App.startupAudioError,
    appEpoch = App.epoch,
    appVersion = App.selectedVersionId,
    appService = App.service,
    appImporter = App.importer,
    appWarmup = App._startupWarmup,
    appProvisioner = App.provisioner,
  }
  local restoreTitle = stubTitleAssets()
  local function fakeLoading()
    local presentation = {}
    function presentation:update() end
    function presentation:resize() end
    function presentation:draw() end
    function presentation:dispose() end
    function presentation:adoptGeneratedAssets()
      return true
    end
    return presentation
  end
  local ok, err = xpcall(function()
    -- Direct movie loss stops ticks and shows the movie diagnostic while a
    -- title phase ignores the same signal.
    local ticks = 0
    local movie = {}
    function movie:updateFixed()
      ticks = ticks + 1
    end
    function movie:draw() end
    function movie:resize() end
    function movie:skipAllowed()
      return false
    end
    function movie:requestSkip()
      return false
    end
    function movie:isFinished()
      return false
    end
    function movie:sceneNumber()
      return 1
    end
    function movie:dispose() end
    local milestones = {}
    function milestones.requestMilestone(name, _)
      if name == "startup-audio" or name == "startup-loader" or name == "startup-title" then
        return true, nil
      end
      return false, nil
    end
    function milestones.requestOpeningScene(_, _)
      return true, nil
    end
    CacheFs.forVersion = function(_)
      return {}
    end
    MovieModule.loadValidatedScenes = function()
      return { {}, {}, {}, {}, {} }
    end
    MovieModule.new = function(_)
      return movie
    end
    local state = StartupTitleState.new({
      versionId = "heartgold",
      epoch = 23,
      cacheFs = generatedView(),
      assetRuntime = selectedRuntime(),
      derivedAssets = milestones,
      stageMenu = function()
        error("loss test never stages a menu")
      end,
      onFinished = function()
        error("loss test never finishes")
      end,
      isCurrent = function()
        return true
      end,
      width = 800,
      height = 600,
      loading = fakeLoading(),
      audio = {
        openingReady = function()
          return true
        end,
      },
    })
    for _ = 1, 5 do
      state:update(SourceTick.DT)
    end
    Assert.equal(state.phase, "movie", "the movie admits before output loss")
    local admittedTicks = ticks
    Assert.isTrue(admittedTicks > 0, "the admitted movie ticks")
    state:openingAudioFailed("synthetic output loss")
    Assert.notNil(state.audioError, "the active movie records its output diagnostic")
    for _ = 1, 5 do
      state:update(SourceTick.DT)
    end
    Assert.equal(ticks, admittedTicks, "no further movie ticks follow output loss")
    local status = state:_status()
    Assert.notNil(status, "the lost movie keeps a visible diagnostic")
    -- A title phase never adopts a movie-phase loss.
    local titleState = StartupTitleState.new({
      versionId = "heartgold",
      epoch = 24,
      cacheFs = generatedView(),
      assetRuntime = selectedRuntime(),
      derivedAssets = milestones,
      stageMenu = function()
        return { draw = function() end, dispose = function() end }
      end,
      onFinished = function() end,
      isCurrent = function()
        return true
      end,
      width = 800,
      height = 600,
      loading = fakeLoading(),
      audio = {
        openingReady = function()
          return true
        end,
      },
    })
    titleState.phase = "title"
    titleState:openingAudioFailed("synthetic output loss")
    Assert.isNil(titleState.audioError, "title and menu never adopt a movie output loss")
    state:dispose()
    titleState:dispose()
    -- Replay from title discards prior title output before priming the new movie track.
    local host = {
      sources = {},
      refuseQueue = false,
    }
    function host.newSoundData(frames, sampleRate, bitDepth, channels)
      local ffi = require("ffi")
      local backing = ffi.new("int16_t[?]", frames * channels)
      local data = {}
      function data:getSample()
        return 0
      end
      function data:getSampleCount()
        return frames
      end
      function data:getChannelCount()
        return channels
      end
      function data:getSize()
        return frames * channels * 2
      end
      function data:getFFIPointer()
        return backing
      end
      function data:setSample() end
      function data:release() end
      return data
    end
    function host.newQueueableSource(sampleRate, bitDepth, channels, bufferCount)
      local source = { queueCalls = {}, playCalls = 0, playing = false, free = bufferCount, released = 0 }
      function source:queue(data)
        if host.refuseQueue then
          host.refuseQueue = false
          return false
        end
        self.queueCalls[#self.queueCalls + 1] = data
        self.free = self.free - 1
      end
      function source:play()
        self.playCalls = self.playCalls + 1
        self.playing = true
        return true
      end
      function source:isPlaying()
        return self.playing
      end
      function source:getFreeBufferCount()
        return self.free
      end
      function source:release()
        self.released = self.released + 1
      end
      host.sources[#host.sources + 1] = source
      return source
    end
    local playCalls = 0
    local sound = {}
    function sound:playMusic(_)
      playCalls = playCalls + 1
      return true
    end
    function sound:play() end
    function sound:playCry() end
    function sound:fadeMusicOut() end
    function sound:stopMusic() end
    function sound:updateSoundFrame() end
    local renderer = {}
    function renderer:renderIntoInt16(ptr, frames)
      local ffi = require("ffi")
      ffi.fill(ptr, frames * 2 * 2, 0)
    end
    local sink = LoveAudioSink.new({ audio = host, sound = host, renderer = renderer, sampleRate = 32768 })
    local session = StartupAudioSession.new({
      versionId = "heartgold",
      titleRecord = { crySpeciesId = 250 },
      audioComposition = { sound = sound, sink = sink },
    })
    Assert.isTrue(session:beginOpening(), "the first movie track primes")
    local firstSource = host.sources[1]
    Assert.notNil(firstSource, "the first track owns a host queue")
    Assert.isTrue(#firstSource.queueCalls > 0, "the first track queues")
    session:beginMovieCycle()
    Assert.isTrue(firstSource.released == 1, "replay discards the prior title output queue")
    host.refuseQueue = true
    do
      local ok, acknowledged = pcall(session.beginOpening, session)
      Assert.isFalse(ok and acknowledged == true, "a refused new queue never inherits old buffers")
    end
    Assert.isTrue(session:beginOpening(), "the fresh track primes after its retry")
    Assert.isTrue(#host.sources >= 2, "the fresh track owns a new host queue")
    Assert.equal(playCalls, 2, "the replayed entry admits its own voice once despite the refused retry")
    session:dispose()
    -- App routes a failing sink only to its active movie epoch.
    local releases = 0
    local failingSink = {
      updates = 0,
    }
    function failingSink:update()
      self.updates = self.updates + 1
      error("synthetic later output failure")
    end
    function failingSink:release()
      releases = releases + 1
    end
    function failingSink:resetForNewTrack() end
    local appSound = {}
    function appSound:playMusic(_)
      return true
    end
    function appSound:play() end
    function appSound:playCry() end
    function appSound:fadeMusicOut() end
    function appSound:stopMusic() end
    function appSound:updateSoundFrame() end
    local appSession = StartupAudioSession.new({
      versionId = "soulsilver",
      titleRecord = { crySpeciesId = 249 },
      audioComposition = { sound = appSound, sink = failingSink },
    })
    local appTicks = 0
    local appMovie = {}
    function appMovie:updateFixed()
      appTicks = appTicks + 1
    end
    function appMovie:draw() end
    function appMovie:resize() end
    function appMovie:skipAllowed()
      return false
    end
    function appMovie:requestSkip()
      return false
    end
    function appMovie:isFinished()
      return false
    end
    function appMovie:sceneNumber()
      return 1
    end
    function appMovie:dispose() end
    MovieModule.new = function(_)
      return appMovie
    end
    local appState = StartupTitleState.new({
      versionId = "soulsilver",
      epoch = 31,
      cacheFs = generatedView(),
      assetRuntime = selectedRuntime(),
      derivedAssets = milestones,
      stageMenu = function()
        error("app routing test never stages a menu")
      end,
      onFinished = function()
        error("app routing test never finishes")
      end,
      isCurrent = function(epoch)
        return epoch == 31
      end,
      width = 800,
      height = 600,
      loading = fakeLoading(),
      audio = {
        openingReady = function()
          return true
        end,
      },
    })
    for _ = 1, 5 do
      appState:update(SourceTick.DT)
    end
    Assert.equal(appState.phase, "movie", "the app movie admits before routing")
    local ticksBeforeFailure = appTicks
    App.state = appState
    App.startupAudioSession = appSession
    App.startupAudioError = nil
    App.epoch = 31
    App.selectedVersionId = "soulsilver"
    App.service = nil
    App.importer = nil
    App._startupWarmup = nil
    App.provisioner = nil
    App.update(SourceTick.DT)
    Assert.notNil(appState.audioError, "the active movie adopts the routed failure")
    Assert.isNil(App.startupAudioSession, "the failed session releases exactly once")
    Assert.equal(releases, 1, "the failed sink releases exactly once")
    local ticksAfterFailure = appTicks
    App.update(SourceTick.DT)
    Assert.equal(appTicks, ticksAfterFailure, "no further movie ticks follow the routed loss")
    Assert.isTrue(ticksAfterFailure >= ticksBeforeFailure, "routing never rewinds admitted ticks")
    appState:dispose()
    if App.state == appState then
      App.state = nil
    end
    App.startupAudioSession = nil
  end, debug.traceback)
  CacheFs.forVersion = saved.forVersion
  MovieModule.loadValidatedScenes = saved.loadScenes
  MovieModule.new = saved.movieNew
  restoreTitle()
  App.state = saved.appState
  App.startupAudioSession = saved.appAudio
  App.startupAudioError = saved.appError
  App.epoch = saved.appEpoch
  App.selectedVersionId = saved.appVersion
  App.service = saved.appService
  App.importer = saved.appImporter
  App._startupWarmup = saved.appWarmup
  App.provisioner = saved.appProvisioner
  if not ok then
    error(err, 0)
  end
end

-- A rejected or missing soundtrack never strands the loader: first entry
-- and attract-loop reentry stay escapable through the indicated
-- keyboard/controller/touch routes even though the neutral loader
-- declines cancellation, and a missing session moves to the recoverable
-- error path with the same recovery.
function T.tests.soundtrack_failures_stay_escapable_without_stranding_the_loader()
  local StartupTitleState = require("app.src.launcher.StartupTitleState")
  local CacheFs = require("libs.storage.src.CacheFs")
  local MovieModule = require("libs.hgss.src.presentation.HgssOpeningMovie")
  local saved = {
    forVersion = CacheFs.forVersion,
    loadScenes = MovieModule.loadValidatedScenes,
    movieNew = MovieModule.new,
  }
  local restoreTitle = stubTitleAssets()
  -- Models the real neutral loader: it records presses but never invokes
  -- cancellation while selectionInterrupt is set.
  local function decliningLoading(inputs)
    local presentation = {}
    function presentation:update() end
    function presentation:resize() end
    function presentation:draw() end
    function presentation:dispose() end
    function presentation:keypressed(_, key)
      inputs[#inputs + 1] = { kind = "key", key = key }
    end
    function presentation:gamepadpressed(_, _, button)
      inputs[#inputs + 1] = { kind = "gamepad", button = button }
    end
    function presentation:touchpressed() end
    function presentation:touchreleased() end
    function presentation:mousepressed() end
    function presentation:mousereleased() end
    function presentation:adoptGeneratedAssets()
      return true
    end
    return presentation
  end
  local function fakeHost()
    local host = {}
    function host.requestMilestone(name, _)
      if name == "startup-audio" or name == "startup-loader" or name == "startup-title" then
        return true, nil
      end
      return false, nil
    end
    function host.requestOpeningScene(_, _)
      return true, nil
    end
    return host
  end
  local function fakeMovie()
    local movie = {}
    function movie:updateFixed() end
    function movie:draw() end
    function movie:resize() end
    function movie:skipAllowed()
      return false
    end
    function movie:requestSkip()
      return false
    end
    function movie:isFinished()
      return false
    end
    function movie:sceneNumber()
      return 1
    end
    function movie:dispose() end
    return movie
  end
  local ok, err = xpcall(function()
    CacheFs.forVersion = function(_)
      return {}
    end
    MovieModule.loadValidatedScenes = function()
      return { {}, {}, {}, {}, {} }
    end
    -- First entry: a rejected acknowledgement holds the loader with a
    -- visible diagnostic instead of admitting the movie.
    do
      local staged = fakeMovie()
      MovieModule.new = function(_)
        return staged
      end
      local inputs, recovered = {}, 0
      local state = StartupTitleState.new({
        versionId = "heartgold",
        epoch = 41,
        cacheFs = generatedView(),
        assetRuntime = selectedRuntime(),
        derivedAssets = fakeHost(),
        stageMenu = function()
          error("rejected soundtrack never stages a menu")
        end,
        onFinished = function()
          error("rejected soundtrack never finishes")
        end,
        onCancel = function()
          recovered = recovered + 1
        end,
        isCurrent = function()
          return true
        end,
        width = 800,
        height = 600,
        loading = decliningLoading(inputs),
        admitOpening = function()
          return true
        end,
        audio = {
          openingReady = function()
            return false, "synthetic soundtrack rejection"
          end,
        },
      })
      for _ = 1, 5 do
        state:update(SourceTick.DT)
      end
      Assert.equal(state.phase, "loading", "a rejected first soundtrack holds the loader for retry")
      Assert.notNil(state.audioError, "the rejected soundtrack records its diagnostic")
      local status = state:_status()
      Assert.notNil(status, "the rejected soundtrack keeps a visible diagnostic")
      Assert.equal(#inputs, 0, "no loader input precedes recovery")
      state:keypressed("escape")
      Assert.equal(recovered, 1, "keyboard escapes a persistent rejected soundtrack")
      Assert.equal(state.phase, "cancelled", "the keyboard press is consumed as recovery")
      state:dispose()
    end
    -- Attract-loop reentry: no opening admission remains, yet the same
    -- rejected soundtrack stays escapable through all three routes.
    for _, route in ipairs({ "key", "gamepad", "touch" }) do
      local staged = fakeMovie()
      MovieModule.new = function(_)
        return staged
      end
      local inputs, recovered = {}, 0
      local state = StartupTitleState.new({
        versionId = "heartgold",
        epoch = 42,
        cacheFs = generatedView(),
        assetRuntime = selectedRuntime(),
        derivedAssets = fakeHost(),
        stageMenu = function()
          error("reentry rejection never stages a menu")
        end,
        onFinished = function()
          error("reentry rejection never finishes")
        end,
        onCancel = function()
          recovered = recovered + 1
        end,
        isCurrent = function()
          return true
        end,
        width = 800,
        height = 600,
        loading = decliningLoading(inputs),
        audio = {
          openingReady = function()
            return false, "synthetic attract soundtrack rejection"
          end,
        },
      })
      for _ = 1, 5 do
        state:update(SourceTick.DT)
      end
      Assert.equal(state.phase, "loading", "a rejected reentry soundtrack holds the loader")
      Assert.notNil(state.audioError, "the reentry rejection records its diagnostic")
      if route == "key" then
        state:keypressed("escape")
      elseif route == "gamepad" then
        state:gamepadpressed(nil, "b")
      else
        state:touchpressed(7, 10, 10)
      end
      Assert.equal(recovered, 1, "reentry soundtrack escapes through " .. route)
      state:dispose()
    end
    -- Missing audio is terminal: it moves to the recoverable error path
    -- with the same keyboard recovery.
    do
      local staged = fakeMovie()
      MovieModule.new = function(_)
        return staged
      end
      local recovered = 0
      local state = StartupTitleState.new({
        versionId = "heartgold",
        epoch = 43,
        cacheFs = generatedView(),
        assetRuntime = selectedRuntime(),
        derivedAssets = fakeHost(),
        stageMenu = function()
          error("missing audio never stages a menu")
        end,
        onFinished = function()
          error("missing audio never finishes")
        end,
        onCancel = function()
          recovered = recovered + 1
        end,
        isCurrent = function()
          return true
        end,
        width = 800,
        height = 600,
        loading = decliningLoading({}),
        admitOpening = function()
          return true
        end,
        audio = nil,
      })
      for _ = 1, 5 do
        state:update(SourceTick.DT)
      end
      Assert.equal(state.phase, "error", "missing audio moves to the recoverable error path")
      state:keypressed("escape")
      Assert.equal(recovered, 1, "keyboard recovers missing audio")
      state:dispose()
    end
  end, debug.traceback)
  CacheFs.forVersion = saved.forVersion
  MovieModule.loadValidatedScenes = saved.loadScenes
  MovieModule.new = saved.movieNew
  restoreTitle()
  if not ok then
    error(err, 0)
  end
end

return T
