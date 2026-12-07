-- Production-composed Oak/profile transition checks using the generated cache
-- and the offscreen graphics host. Ticks alone never complete the handoff:
-- one real draw presents the full-black frame before the next tick may
-- finalize it.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local AssetNeedsRegistry = require("libs.hgss.src.field.AssetNeedsRegistry")
local SourceTick = require("libs.hgss.src.field.SourceTick")
local Assert = require("tests.support.Assert")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldBattleCoordinator = require("game.hgss.src.field.FieldBattleCoordinator")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local NewGame = require("game.hgss.src.newgame.NewGame")
local OakIntroComposition = require("game.hgss.src.newgame.OakIntroComposition")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local EasyChatCache = require("libs.assets.src.EasyChatCache")
local EasyChatCatalog = require("libs.hgss.src.ui.EasyChatCatalog")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")

local T = {}

-- No choice is ever presented on these draw paths: the shared host stays
-- idle and fails loudly if a choice layout is ever requested.
local function idleChoiceHost()
  return {
    isModal = function()
      return false
    end,
    presentation = function()
      return nil
    end,
    layoutFor = function()
      error("no choice is active in this fixture", 0)
    end,
  }
end

local function candidate(versionId)
  return NewGame.createCandidate({
    saveService = {
      reserve = function()
        return "save-00000001"
      end,
    },
    versionId = versionId,
    eventState = FieldEventState.new(),
    scriptSymbols = FieldScriptSymbols,
    mapIdentity = {
      mapSymbol = "MAP_NEW_BARK_PLAYER_HOUSE_2F",
      fieldX = 6,
      fieldZ = 6,
      facing = "south",
    },
  })
end

local function compose(scope, versionId, width, height)
  local audio = FakeAudioOutput.new()
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local state = OakIntroComposition.compose({
    candidate = candidate(versionId),
    versionId = versionId,
    cacheFs = cacheFs,
    assetRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope),
    graphics = love.graphics,
    audioOutput = { audio = audio.audio, sound = audio.sound },
    clock = {
      nowLocal = function()
        return { year = 2026, month = 8, day = 27, hour = 12, minute = 0, second = 0 }
      end,
    },
    randomU32 = function()
      return 0x12345678
    end,
    width = width,
    height = height,
    textInputHost = { setTextInput = function() end },
  })
  scope:own({
    release = function()
      state:dispose()
    end,
  })
  return state
end

local function finishDialogue(state)
  local messageKey = assert(state:view().messageKey, "scenario requires an active dialogue")
  for _ = 1, 20000 do
    if state:view().messageKey ~= messageKey then
      return
    end
    local status = state.dialogueController:status()
    if status.state == "WAITING_BOUNDARY" or status.state == "WAITING_CLOSE" then
      state:keypressed("return")
    else
      state:tick(1)
    end
  end
  error("dialogue did not reach its semantic completion boundary: " .. messageKey)
end

local function advanceUntilMessage(state, messageKey)
  for _ = 1, 20000 do
    if state:view().messageKey == messageKey then
      return
    end
    if state.dialogueController:isModal() then
      finishDialogue(state)
    else
      state:tick(1)
    end
  end
  error("Oak dialogue did not open: " .. messageKey)
end

local function beginGenderSelection(state)
  advanceUntilMessage(state, "profile.gender_question")
  finishDialogue(state)
  return state:view()
end

---@param inner OakIntroStateRectangle
---@param outer OakIntroStateRectangle
---@return boolean
local function inside(inner, outer)
  return inner.x >= outer.x
    and inner.y >= outer.y
    and inner.x + inner.width <= outer.x + outer.width
    and inner.y + inner.height <= outer.y + outer.height
end

-- One Oak boot proves the whole selection geometry contract instead of one
-- multi-thousand-tick drive per host size: the wide host enters selection
-- immediately with Oak hidden and drift-free cards, and the same session
-- keeps the cards inside the selector region across a tall-host resize,
-- through the confirm round-trip, and back into selection.
T.selection_layout_stays_stable_across_hosts_resize_and_confirm = function(scope)
  local state = compose(scope, AcceptanceHarness.defaultVersion(), 1920, 1080)
  local entered = beginGenderSelection(state)
  Assert.equal(entered.phase, "gender_select")
  Assert.equal(entered.genderCompositionProgress, 1)
  Assert.isNil(entered.layout.subject, "Oak must be absent while the selector is shown")
  Assert.isNil(entered.layout.oakRegion, "Oak must be absent while the selector is shown")
  local selectorRegion = assert(entered.layout.selectorRegion)
  local before = {}
  for gender = 0, 1 do
    local entry = assert(entered.layout.genderButtons[gender])
    Assert.isTrue(inside(entry.rect, selectorRegion), "gender card must stay inside the selector region")
    before[gender] = entry.rect
  end

  for _ = 1, 26 do
    state:tick(1)
    local view = state:view()
    Assert.equal(view.phase, "gender_select")
    Assert.equal(view.genderCompositionProgress, 1)
    Assert.isNil(view.layout.subject)
  end
  local settled = state:view()
  for gender = 0, 1 do
    Assert.deepEqual(settled.layout.genderButtons[gender].rect, before[gender], "cards must not drift without a slide")
  end

  state:resize(390, 844)
  local tall = state:view()
  Assert.equal(tall.phase, "gender_select")
  -- Tall hosts dock prompts below dialogue and keep Oak visible above it.
  local tallSubject = assert(tall.layout.subject, "tall select must keep Oak visible")
  local tallDialogue = assert(tall.layout.dialogue).outerRect
  Assert.isTrue(
    tallSubject.y + tallSubject.height <= tallDialogue.y,
    "tall Oak must stay above dialogue after resize"
  )
  local tallRegion = assert(tall.layout.selectorRegion)
  Assert.isTrue(
    tallRegion.y >= tallDialogue.y + tallDialogue.height,
    "tall prompts must dock below dialogue after resize"
  )
  for gender = 0, 1 do
    local entry = assert(tall.layout.genderButtons[gender])
    Assert.isTrue(inside(entry.rect, tallRegion), "resized cards must stay inside the selector region")
    Assert.isTrue(inside(entry.rect, tall.layout.viewport), "resized cards must stay on screen")
  end

  state:keypressed("return")
  finishDialogue(state)
  Assert.equal(state:view().phase, "gender_confirm")
  state:keypressed("escape")
  local question = state:view()
  Assert.equal(question.phase, "gender_question")
  Assert.equal(question.genderCompositionProgress, 1)

  finishDialogue(state)
  local reentered = state:view()
  Assert.equal(reentered.phase, "gender_select")
  Assert.equal(reentered.genderCompositionProgress, 1)
  Assert.notNil(reentered.layout.genderButtons)
end

local FieldState = require("game.hgss.src.field.FieldState")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local ItemFixture = require("libs.items.tests.item_fixture")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local FieldTerrainEffectController = require("libs.hgss.src.world.FieldTerrainEffectController")
local DisplayContext = require("libs.ui.src.DisplayContext")
local InactiveMonNaming = require("tests.support.InactiveMonNaming")
local PokedexDexFixture = require("libs.hgss.tests.mons.pokedex_dex_fixture")

-- Drives a production-composed Oak state through profile selection into
-- the shrink animation using semantic input only.
local function driveToShrink(state)
  for _ = 1, 30000 do
    local view = state:view()
    if view.phase == "shrink_animation" then
      return
    end
    if view.phase == "complete" then
      error("Oak completed before reaching the shrink animation", 0)
    end
    if view.phase == "name_edit" then
      state.controller:inputText("GOLD")
      state.controller:press("submit")
      state:tick(26)
    elseif state.dialogueController:isModal() then
      local status = state.dialogueController:status()
      if status.state == "WAITING_BOUNDARY" or status.state == "WAITING_CLOSE" then
        state:keypressed("return")
      else
        state:tick(1)
      end
    else
      state:keypressed("return")
      state:tick(1)
    end
  end
  error("Oak did not reach the shrink animation", 0)
end

-- A synchronous stub for the session-scoped shared image owner: one real
-- love Image per texture path decoded from the fixture cache on first
-- poll, borrowed as leases shaped like pool leases ({image, palette,
-- kind}). Request/poll/acquire/release/cancel match the borrowing
-- contract pooled renderers code against; nothing classifies off-thread.
-- Synchronous stand-in for the selected preparation worker over the fixture's
-- physical bytes: the stub runtime's consumers realize the same upload shapes
-- the worker would publish.
local function stubPreparation(cache)
  local SceneMesh = require("libs.hgss.src.presentation.SceneMesh")
  local queue = {}
  function queue:release() end
  function queue:acquireSource(reference)
    local data = require("libs.storage.src.ResidentCache").readBlob(reference)
    return {
      value = data,
      release = function()
        if reference.method == 8 then
          data:release()
        end
      end,
    }
  end
  function queue:request(kind, path, priority)
    return { kind = kind, path = path, priority = priority }
  end
  function queue:wait(request)
    local bytes = assert(cache:read(request.path), "missing fixture geometry " .. tostring(request.path))
    local payload = request.kind == "g4gx" and SceneMesh.prepareNativeBank(bytes) or SceneMesh.prepareUpload(bytes)
    return { value = { kind = request.kind, payload = payload } }
  end
  function queue:poll()
    return "ready"
  end
  function queue:take(token)
    return { value = { kind = token.kind, payload = token.payload } }
  end
  function queue:cancel() end
  function queue:promote() end
  local decoded = {}
  function decoded:returnLease()
    return true
  end
  function decoded:trim() end
  return { preparationQueue = queue, decoded = decoded }
end

local function stubImageOwner(cache, selectedRuntime)
  local images = {}
  local owner = {
    _preparation = selectedRuntime and {
      queue = selectedRuntime.preparationQueue,
      decoded = selectedRuntime.decoded,
    },
  }
  function owner:request(path, _, _)
    assert(type(path) == "string", "stub image requests need their texture path")
    return path
  end
  function owner:poll(path)
    assert(type(path) == "string", "stub image tokens are texture paths")
    if images[path] == nil then
      local bytes = assert(cache:read(path), "stub image owner is missing " .. path)
      local data = ImageDerivative.imageDataFromBytes(bytes, path)
      images[path] = love.graphics.newImage(data)
    end
    return "ready"
  end
  function owner:acquire(path)
    local image = assert(images[path], "stub image lease borrows a polled texture")
    return { image = image, palette = nil, kind = "rgba8" }
  end
  function owner:preparation()
    return assert(owner._preparation, "the stub image owner exposes its borrowed CPU preparation")
  end
  function owner:release(_) end
  function owner:cancel(_)
    return false
  end
  function owner:dispose()
    for _, image in pairs(images) do
      pcall(function()
        image:release()
      end)
    end
    images = {}
  end
  return owner
end

-- A covered field entry over a stubbed runtime: the presentation resources
-- are real, so the first drawn frame proves the player/runtime is
-- constructed beneath the entry black.
local function bootCoveredField(scope)
  local hostWidth, hostHeight = love.graphics.getDimensions()
  local viewport = FieldViewport.new(hostWidth, hostHeight, { mode = "expanded" })
  viewport.worldViewport = { x = 0, y = 0, width = hostWidth, height = hostHeight }
  local cache = FieldStatePresentationFixture.cache()
  -- The stub runtime borrows a synchronous stub image owner like
  -- production borrows the session pool: fixture bytes live in an
  -- in-memory FakeCache the preparation worker cannot see, so leases
  -- decode to real love Images on the main thread instead. A real queue
  -- is still borrowed because non-nil image ownership switches resource
  -- construction to it; both are test-owned and disposed after the field
  -- state returns its leases.
  local selectedRuntime = stubPreparation(cache)
  local assetPreparation = selectedRuntime.preparationQueue
  local imageAssets = stubImageOwner(cache, selectedRuntime)
  scope:own({
    release = function()
      imageAssets:dispose()
    end,
  })
  local terrain = FieldStatePresentationFixture.terrainEffects(cache)
  terrain.flash_darkness = { model = { batches = {}, materials = {} } }
  -- The draw path renders through the real field renderer, which needs a
  -- camera with projection matrices; identity matrices suffice for the
  -- black-frame entry cover under test.
  local identityMatrix = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }
  local camera = {
    zoom = 1,
    far = 1000,
    view = function()
      return identityMatrix
    end,
    projection = function()
      return identityMatrix
    end,
    billboardProjection = function()
      return identityMatrix
    end,
  }
  -- The covered entry draws through the real field renderer, which needs the
  -- runtime render environment; the fake reuses its scene edge/fog tables
  -- with a minimal lighting profile valid for time-of-day selection.
  local fakeEdgeColors = { [0] = 0, 0, 0, 0, 0, 0, 0, 0 }
  local fakeFogTable = {}
  for index = 1, 32 do
    fakeFogTable[index] = 0
  end
  local fakeFog = { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = fakeFogTable }
  local topologyProvider = function(width, height)
    return ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = width, height = height },
      touch = false,
      role = "world",
    })
  end
  local displayContext = DisplayContext.new({ topologyProvider = topologyProvider })
  local originalNew = FieldRuntime.new
  FieldRuntime.new = function(_, _)
    local runtime = setmetatable({
      displayContext = displayContext,
      presentationDisplay = displayContext:measure(hostWidth, hostHeight),
      cacheFs = cache,
      easyChatCatalog = EasyChatCatalog.new(assert(EasyChatCache.loadCatalog(cache))),
      assetNeeds = AssetNeedsRegistry.new(),
      assetPreparation = assetPreparation,
      decoded = selectedRuntime.decoded,
      imageAssets = imageAssets,
      derivedAssets = FieldStatePresentationFixture.iconHost().derivedAssets,
      uiManifest = FieldUiFixture.fieldStateManifest(),
      monNaming = InactiveMonNaming.new(),
      monService = {
        partyCount = function()
          return 0
        end,
      },
      itemCatalog = ItemFixture.makeCatalog(),
      monCatalog = CatalogFixture.makeCatalog(),
      pokedexCatalog = PokedexDexFixture.buildPokedexCatalog(),
      bindPartyIconPreparation = function(_, _, _)
        return 1
      end,
      unbindPartyIconPreparation = function(_, _) end,
      -- The recording summary seam mirrors the production runtime binding:
      -- one live acquire callback with an identity, removed only by its own
      -- identity so a stale unbind can never drop a replacement owner.
      bindSummaryPreparation = function(self, acquire)
        assert(type(acquire) == "function", "summary preparation binding requires its acquire function")
        assert(self.summaryPreparation == nil, "one summary preparation binding owns the presented lifetime")
        self.summaryPreparation = { id = 1, acquire = acquire }
        return self.summaryPreparation.id
      end,
      unbindSummaryPreparation = function(self, binding)
        local current = self.summaryPreparation
        if current ~= nil and current.id == binding then
          self.summaryPreparation = nil
        end
      end,
      contextChoiceProvider = {
        status = function()
          return nil
        end,
      },
      contextChoicePresentation = function()
        return nil
      end,
      fieldEntranceIndicatorAsset = {
        model = { batches = {}, materials = {} },
        effects = {
          surf_attachment = {
            model = { batches = {}, materials = {} },
            presentation = { yawDegrees = { north = 180, south = 0, west = 270, east = 90 } },
          },
        },
      },
      fieldEmoteModels = {
        exclamation = { kind = "static", batches = {}, materials = {} },
      },
      windowStyles = {
        resolve = function() end,
      },
      menuHost = {
        setScreenTopology = function() end,
        setPresentationMetrics = function() end,
        presentation = function()
          return nil
        end,
      },
      yesNoHost = idleChoiceHost(),
      martHost = {
        isActive = function()
          return false
        end,
        status = function()
          return nil
        end,
        cancelPointerCapture = function() end,
      },
      actors = {
        visualRevision = function()
          return 0
        end,
        collectSpriteIds = function() end,
        drawRecords = function()
          return {}
        end,
      },
      playerVisual = {
        spriteId = 0,
        drawRecord = function()
          return { visible = false }
        end,
      },
      -- The covered entry draws through the real actor presentation, which
      -- queries live reflections: no actor reflects during the black entry,
      -- so an empty status suffices.
      fieldReflections = {
        status = function()
          return {}
        end,
      },
      resizePresentation = function(self, width, height)
        viewport.worldViewport = { x = 0, y = 0, width = width, height = height }
        self.presentationDisplay = displayContext:measure(width, height)
      end,
      dispose = function() end,
      update = function() end,
      errorText = nil,
      runtimeMap = {
        mapId = 61,
        mapSymbol = "MAP_NEW_BARK",
        sceneRuntime = {
          mapDraws = {},
          staticBuildingDraws = {},
          animatedBuildingDraws = {},
          edgeColors = fakeEdgeColors,
          fog = fakeFog,
        },
        renderEnvironment = {
          lighting = {
            records = {
              {
                endHalfSeconds = 0,
                lights = {},
                diffuseRgb555 = 0,
                ambientRgb555 = 0,
                specularRgb555 = 0,
                emissionRgb555 = 0,
              },
            },
          },
          edgeColors = fakeEdgeColors,
          baseWeatherId = 0,
          fog = fakeFog,
          baseFog = fakeFog,
        },
      },
      player = { fieldX = 3, fieldZ = 7, worldY = 1.5, surfaceId = 0, facing = "east", motion = "idle" },
      session = {
        renderAlpha = function()
          return 0.5
        end,
      },
      overworld = {
        isPresent = function()
          return true
        end,
      },
      destinationWorldPresentable = function()
        return true
      end,
      acknowledgeDestinationPresentation = function() end,
      viewport = viewport,
      camera = camera,
      transition = { fadeAlpha = 0 },
      fieldPixelScale = {
        resolvedScale = function()
          return 2
        end,
      },
      fishingHost = { updateFixed = function() end, notice = function() end },
      fieldEntranceIndicator = {
        status = function()
          return { visible = false }
        end,
      },
      fieldEffectAssets = { effects = terrain },
      playerData = { options = { textFrame = 0 } },
      fieldTerrainEffectController = FieldTerrainEffectController.new({
        effects = terrain,
        modelFactory = function()
          error("the terrain model factory is installed by presentation resources", 0)
        end,
      }),
      dialogue = {
        isModal = function()
          return false
        end,
      },
      scripts = {
        dialogueHost = {
          yesNoPresentation = function()
            return nil
          end,
        },
        worldState = {
          isFlagSet = function()
            return false
          end,
        },
      },
      signpost = {
        isModal = function()
          return false
        end,
      },
      applicationHost = {
        isActive = function()
          return false
        end,
        status = function()
          return { phase = "closed", fadeAlpha = 0 }
        end,
      },
      pcApplicationHost = {
        isActive = function()
          return false
        end,
        cancelPointerCapture = function() end,
      },
      input = {
        lastUiNavigation = function()
          return nil
        end,
        pressDirection = function() end,
        pressAction = function() end,
        pressMenu = function() end,
      },
      actionKeys = {},
      cancelKeys = {},
      menuKeys = {},
      zoom = {
        zoomOut = function() end,
        zoomIn = function() end,
        reset = function() end,
      },
      applyZoomChange = function() end,
    }, FieldRuntime)
    runtime.battleCoordinator = FieldBattleCoordinator.new(runtime)
    return runtime
  end
  local ok, state = pcall(FieldState.new, { saveId = "save-00000001", versionId = "heartgold" }, {
    topologyProvider = topologyProvider,
    initialFadeIn = true,
  })
  FieldRuntime.new = originalNew
  if not ok then
    error(state, 0)
  end
  scope:own({
    release = function()
      state:dispose()
    end,
  })
  local testState = state --[[@as any]]
  testState.renderer = {
    draw = function() end,
    release = function() end,
  }
  return state
end

local function spyRectangles(sink)
  local realRectangle, realSetColor = love.graphics.rectangle, love.graphics.setColor
  local color = { 1, 1, 1, 1 }
  rawset(love.graphics, "setColor", function(r, g, b, a)
    color = { r, g, b, a }
    realSetColor(r, g, b, a)
  end)
  rawset(love.graphics, "rectangle", function(mode, x, y, w, h)
    sink[#sink + 1] = { color[1], color[2], color[3], color[4], mode, x, y, w, h }
    realRectangle(mode, x, y, w, h)
  end)
  return function()
    rawset(love.graphics, "rectangle", realRectangle)
    rawset(love.graphics, "setColor", realSetColor)
  end
end

-- The state-boundary contract of the covered handoff, asserted semantically:
-- the last intro-owned frame is a presented fully black frame with the
-- candidate published only after that presentation, the first field-owned
-- frame is fully black with the player/runtime already constructed, and the
-- reveal out of black is monotonic with bounded steps, so no visible cut can
-- occur between them.
T.covered_handoff_keeps_black_between_intro_and_field = function(scope)
  local state = compose(scope, AcceptanceHarness.defaultVersion(), 640, 480)
  driveToShrink(state)
  local shrinkTicks = 0
  while state:view().phase == "shrink_animation" and shrinkTicks < 500 do
    Assert.isNil(state.controller:result(), "the candidate stays unpublished while shrinking")
    state:tick(1)
    shrinkTicks = shrinkTicks + 1
  end
  Assert.isTrue(state:view().phase ~= "shrink_animation", "the shrink animation must terminate")
  local boundary = state:view()
  Assert.near(boundary.finalFadeAlpha, 0, 1e-9, "the post-shrink cover starts transparent")
  Assert.isNil(state.controller:result(), "the candidate stays unpublished until the cover is black")
  local outgoing = {}
  for _ = 1, 6 do
    state:tick(1)
    outgoing[#outgoing + 1] = state:view().finalFadeAlpha
  end
  Assert.deepEqual(
    outgoing,
    { 2 / 16, 5 / 16, 7 / 16, 10 / 16, 13 / 16, 1 },
    "the outgoing cover follows the shared outward fade"
  )
  Assert.isTrue(state:view().phase ~= "complete", "full black must wait for a presented draw, not complete")
  Assert.isNil(state.controller:result(), "the candidate stays unpublished until the black frame is presented")
  Assert.near(state:view().finalFadeAlpha, 1, 1e-9, "the waiting cover stays black")
  state:draw()
  Assert.isTrue(state:view().phase ~= "complete", "drawing must not itself complete the handoff")
  state:tick(1)
  Assert.equal(state:view().phase, "complete", "the intro completes on the update after the presented black frame")
  Assert.notNil(state.controller:result(), "the candidate publishes after the presented full black")
  Assert.near(state:view().finalFadeAlpha, 1, 1e-9, "the last intro-owned frame is fully black")

  local field = bootCoveredField(scope)
  Assert.notNil(field.runtime, "the field runtime is constructed before the first field frame")
  Assert.notNil(field.runtime.playerVisual, "the player visual is constructed beneath the entry black")
  local sink = {}
  local restore = spyRectangles(sink)
  local drawOk, drawErr = pcall(function()
    field:draw()
  end)
  restore()
  if not drawOk then
    error(drawErr, 0)
  end
  local firstAlpha
  for _, call in ipairs(sink) do
    if call[1] == 0 and call[2] == 0 and call[3] == 0 then
      firstAlpha = call[4]
    end
  end
  Assert.equal(firstAlpha, 1, "the first field-owned frame is fully black")
  local alphas = { 1 }
  for _ = 1, 6 do
    field:update(SourceTick.DT)
    local stepSink = {}
    restore = spyRectangles(stepSink)
    drawOk, drawErr = pcall(function()
      field:draw()
    end)
    restore()
    if not drawOk then
      error(drawErr, 0)
    end
    for _, call in ipairs(stepSink) do
      if call[1] == 0 and call[2] == 0 and call[3] == 0 then
        alphas[#alphas + 1] = call[4]
      end
    end
  end
  for index = 2, #alphas do
    Assert.isTrue(alphas[index] < alphas[index - 1], "the field reveals monotonically out of black")
    Assert.isTrue(
      alphas[index - 1] - alphas[index] <= 3 / 16 + 1e-9,
      "no reveal step may cut abruptly between black and field"
    )
  end
  Assert.isTrue(math.abs(alphas[1] - 1) < 1e-9, "intro black and field black meet with no visible cut")
end


-- Tall name editing keeps Oak on screen: production composition drives
-- through selection into the editor on a 390x844 host, and the forced
-- subject paints pixels the subject-free frame lacks.
T.tall_name_editing_paints_oak_behind_the_naming_screen = function(scope)
  local state = compose(scope, AcceptanceHarness.defaultVersion(), 390, 844)
  for _ = 1, 30000 do
    local view = state:view()
    if view.phase == "name_edit" then
      break
    end
    if view.phase == "complete" then
      error("Oak completed before reaching the name editor", 0)
    end
    if state.dialogueController:isModal() then
      local status = state.dialogueController:status()
      if status.state == "WAITING_BOUNDARY" or status.state == "WAITING_CLOSE" then
        state:keypressed("return")
      else
        state:tick(1)
      end
    else
      state:keypressed("return")
      state:tick(1)
    end
  end
  local view = state:view()
  Assert.equal(view.phase, "name_edit")
  local subject = assert(view.layout.subject, "tall editor keeps Oak")
  Assert.equal(view.layout.subjectId, "oak")
  local function renderSnapshot(snapshot)
    local canvas = scope:own(love.graphics.newCanvas(390, 844))
    love.graphics.setCanvas(canvas)
    love.graphics.clear(0, 0, 0, 0)
    state.renderer:draw(snapshot)
    love.graphics.setCanvas()
    return scope:own(canvas:newImageData())
  end
  local withOak = renderSnapshot(view)
  local suppressed = {}
  for key, value in pairs(view) do
    suppressed[key] = value
  end
  suppressed.layout = {}
  for key, value in pairs(view.layout) do
    suppressed.layout[key] = value
  end
  suppressed.layout.subject = nil
  suppressed.layout.subjectId = nil
  local withoutOak = renderSnapshot(suppressed)
  local placement = assert(view.pixelSurface).placement
  local x0 = math.max(0, math.floor(placement.origin.x + subject.x * placement.scale))
  local y0 = math.max(0, math.floor(placement.origin.y + subject.y * placement.scale))
  local x1 =
    math.min(389, math.ceil(placement.origin.x + (subject.x + subject.width) * placement.scale) - 1)
  local y1 =
    math.min(843, math.ceil(placement.origin.y + (subject.y + subject.height) * placement.scale) - 1)
  Assert.isTrue(x1 >= x0 and y1 >= y0, "the kept subject covers host pixels")
  local changed = 0
  for y = y0, y1 do
    for x = x0, x1 do
      local r1, g1, b1 = withOak:getPixel(x, y)
      local r2, g2, b2 = withoutOak:getPixel(x, y)
      if r1 ~= r2 or g1 ~= g2 or b1 ~= b2 then
        changed = changed + 1
      end
    end
  end
  Assert.isTrue(changed > 0, "the kept Oak paints the name editor scene")
end

local suite = GraphicsSmoke.suite(T)
suite.metadata.capabilities = { "graphics", "rom_dump" }
suite.metadata.derivedAssets = { "field-runtime", "new-game-intro", "map:60", "map:64" }
return suite
