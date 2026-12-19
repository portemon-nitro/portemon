-- FieldState composition contract: the state builds the FieldRuntime options
-- table explicitly from the documented runtime contract -- state-only options
-- (topologyProvider) never reach the runtime, while the development
-- product-mode flag crosses as a runtime option -- and update drives the
-- runtime directly, so a disposed state is a programming error, never a
-- silent no-op.

local AssetNeedsRegistry = require("libs.hgss.src.field.AssetNeedsRegistry")
local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local Errors = require("libs.errors.src.Errors")
local ItemFixture = require("libs.items.tests.item_fixture")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local FieldTerrainEffectController = require("libs.hgss.src.world.FieldTerrainEffectController")
local FieldInput = require("libs.hgss.src.field.FieldInput")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldState = require("game.hgss.src.field.FieldState")
local InactiveMonNaming = require("tests.support.InactiveMonNaming")
local SummaryAcceptanceFixture = require("tests.support.SummaryAcceptanceFixture")
local ScenePreparationFixture = require("tests.support.ScenePreparationFixture")
local PokedexDexFixture = require("libs.hgss.tests.mons.pokedex_dex_fixture")

local T = {}

-- The stubbed presentation runtime every FieldState boot reads: the cache
-- and manifest the renderers draw through, the entrance bundle carrying the
-- compiled surf attachment, and the actor/player edges the draw sync uses.
local function stubPresentationRuntime(cache)
  cache = cache or FieldStatePresentationFixture.cache()
  local effects = FieldStatePresentationFixture.terrainEffects(cache)
  local fieldEffectAssets = { effects = {} }
  for key, effect in pairs(effects) do
    fieldEffectAssets.effects[key] = effect
  end
  fieldEffectAssets.effects.flash_darkness = { model = { batches = {}, materials = {} } }
  -- The staged effect builds realize produced geometry through the selected
  -- CPU pair: the fixture worker serves the same upload shape a worker
  -- publishes, and the paired owner accepts the returned lease.
  local assetPreparation, decoded = ScenePreparationFixture.new(cache)
  return setmetatable({
    monNaming = InactiveMonNaming.new(),
    cacheFs = cache or FieldStatePresentationFixture.cache(),
    assetNeeds = AssetNeedsRegistry.new(),
    derivedAssets = FieldStatePresentationFixture.iconHost().derivedAssets,
    -- The presented composition borrows its session image owner for
    -- icons, Summary, and PC visuals: the sized pool keeps real
    -- consumers (font quads read dimensions off borrows) honest without
    -- a second worker beside the stub.
    imageAssets = SummaryAcceptanceFixture.sizedImagePool({ queue = assetPreparation, decoded = decoded }),
    assetPreparation = assetPreparation,
    decoded = decoded,
    uiManifest = FieldUiFixture.fieldStateManifest(),
    itemCatalog = ItemFixture.makeCatalog(),
    monCatalog = CatalogFixture.makeCatalog(),
    monService = {
      partyCount = function()
        return 1
      end,
    },
    input = FieldInput.new(),
    pokedexCatalog = PokedexDexFixture.buildPokedexCatalog(),
    easyChatCatalog = {
      template = function()
        return nil
      end,
      messageStatus = function()
        return "invalid"
      end,
      expandMessage = function()
        error("no expansion in field-state tests", 0)
      end,
    },
    bindPartyIconPreparation = function(_, _, _)
      return 1
    end,
    unbindPartyIconPreparation = function(_, _) end,
    -- The recording battle-presentation seam mirrors the production
    -- runtime binding: one live factory with an identity, removed only
    -- by its own identity so a stale unbind can never drop a replacement.
    bindBattlePresentation = function(self, factory)
      assert(type(factory) == "function", "battle presentation binding requires its factory function")
      assert(self.battlePresentation == nil, "one battle presentation binding owns the presented lifetime")
      self.battlePresentation = { id = 1, make = factory }
      return self.battlePresentation.id
    end,
    unbindBattlePresentation = function(self, binding)
      local current = self.battlePresentation
      if current ~= nil and current.id == binding then
        self.battlePresentation = nil
      end
    end,
    -- The recording summary seam mirrors the production runtime binding:
    -- one live acquire callback with an identity, removed only by its own
    -- identity so a stale unbind can never drop a replacement owner.
    bindSummaryPreparation = function(self, acquire)
      assert(type(acquire) == "function", "summary preparation binding requires its acquire function")
      assert(self._summaryPreparation == nil, "one summary preparation binding owns the presented lifetime")
      self._summaryPreparation = { id = 1, acquire = acquire }
      return self._summaryPreparation.id
    end,
    unbindSummaryPreparation = function(self, binding)
      local current = self._summaryPreparation
      if current ~= nil and current.id == binding then
        self._summaryPreparation = nil
      end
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
    fieldEffectAssets = fieldEffectAssets,
    fieldTerrainEffectController = FieldTerrainEffectController.new({
      effects = effects,
      modelFactory = function()
        error("the terrain model factory is installed by presentation resources", 0)
      end,
    }),
    windowStyles = {
      resolve = function() end,
    },
    playerData = { options = { textFrame = 0 }, profile = CatalogFixture.profile() },
    localClock = {
      nowLocal = function()
        return { day = 1 }
      end,
    },
    eventState = {
      isFlagSet = function()
        return false
      end,
    },
    menuHost = {
      setScreenTopology = function() end,
      setPresentationMetrics = function() end,
    },
    actors = {
      visualRevision = function()
        return 0
      end,
      collectSpriteIds = function() end,
    },
    -- The currently bound world instance the actor presentation reconciles
    -- its visuals against.
    runtimeMap = {},
    playerVisual = { spriteId = 0 },
    resizePresentation = function() end,
    dispose = function() end,
  }, FieldRuntime)
end

-- Boot FieldState for real (the presentation resources are acquired against
-- the host) with FieldRuntime.new stubbed to capture the options table.
---@param options FieldStateOptions
---@param cache CacheFs? the presentation cache the stubbed runtime serves
---@return FieldState state
---@return table captured
---@return table game
local function bootWithCapturedRuntimeOptions(options, cache)
  local captured
  local originalNew = FieldRuntime.new
  FieldRuntime.new = function(game, runtimeOptions)
    captured = { game = game, options = runtimeOptions }
    return stubPresentationRuntime(cache)
  end
  local game = { saveId = "save-00000001", versionId = "heartgold" }
  local ok, state = pcall(FieldState.new, game, options)
  FieldRuntime.new = originalNew
  if not ok then
    error(state, 0)
  end
  return state, captured, game
end

-- The composition: FieldState constructs the signpost, Start Menu, and
-- Trainer Card renderers against the runtime's cache and immutable window
-- style catalogue, so their GPU resources are owned and released by the state
-- (never by controllers or the catalogue).
local function fieldStateOptions()
  return {
    topologyProvider = function()
      return ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 640, height = 480 },
        touch = false,
        role = "world",
      })
    end,
  }
end

-- Only the documented runtime contract crosses the state boundary: adding a
-- state-only option must not silently become a runtime option. The
-- development flag is a state-only presentation option (the playtest HUD and
-- developer binds), so it stays behind the boundary. The shared display
-- context always crosses so the state and the runtime measure the same
-- actual display.
function T.only_documented_runtime_options_reach_the_runtime()
  local options = fieldStateOptions()
  options.fieldScaleConfig = { mode = "test" }
  local stockResolver = function() end
  local returnToMainMenu = function() end
  options.martStockResolver = stockResolver
  options.returnToMainMenu = returnToMainMenu
  options.development = true
  local state, captured, game = bootWithCapturedRuntimeOptions(options)
  Assert.deepEqual(captured.options, {
    fieldScaleConfig = { mode = "test" },
    presentation = true,
    martStockResolver = stockResolver,
    returnToMainMenu = returnToMainMenu,
    displayContext = state.displayContext,
  })
  Assert.equal(captured.game, game)
  Assert.equal(state.development, true, "the state keeps the development flag for its own presentation")
  state:dispose()
end

function T.prepared_entry_crosses_into_the_runtime_options()
  local options = fieldStateOptions()
  local transfer = { versionId = "heartgold" }
  options.preparedEntry = transfer
  local _, captured, _ = bootWithCapturedRuntimeOptions(options)
  Assert.isTrue(
    captured.options.preparedEntry == transfer,
    "the staged New Game transfer crosses into the runtime for adoption"
  )
end

-- The composition: FieldState owns a presentation resource aggregate and an
-- actor presentation aggregate, and constructs the signpost, Start Menu, and
-- Trainer Card renderers against the runtime's cache and immutable window
-- style catalogue, so their GPU resources are owned and released by the state
-- (never by controllers or the catalogue). One boot proves the whole
-- aggregate instead of one boot per accessor.
function T.state_composes_presentation_owners_and_ui_renderers()
  local state = bootWithCapturedRuntimeOptions(fieldStateOptions())
  Assert.notNil(state.presentationResources, "FieldState owns a presentation resource aggregate")
  Assert.notNil(state.actorPresentation, "FieldState owns an actor presentation aggregate")
  Assert.notNil(state.presentationResources.signpostRenderer, "the state constructs the signpost renderer")
  Assert.notNil(state.presentationResources.startMenuRenderer, "the state constructs the start menu renderer")
  Assert.notNil(state.presentationResources.trainerCardRenderer, "the state constructs the trainer card renderer")
  state:dispose()
end

-- Valid production-shaped construction installs the terrain model factory on
-- the runtime controller: the installed factory resolves through the real
-- terrain renderer instead of the boot placeholder.
function T.state_construction_installs_the_terrain_model_factory()
  local state = bootWithCapturedRuntimeOptions(fieldStateOptions())
  local factory = state.runtime.fieldTerrainEffectController.modelFactory
  Assert.isTrue(type(factory) == "function", "presentation construction installs the terrain model factory")
  local ok, err = pcall(factory, "missing-kind")
  Assert.isFalse(ok, "the installed factory resolves through the real terrain renderer")
  local message = tostring(err)
  Assert.isTrue(
    message:find("missing-kind", 1, true) ~= nil and message:find("terrain renderer", 1, true) ~= nil,
    "the installed factory resolves through the real terrain renderer: " .. message
  )
  state:dispose()
end

function T.update_forwards_to_the_runtime()
  local updates = 0
  local state = setmetatable({
    runtime = {
      monNaming = InactiveMonNaming.new(),
      update = function()
        updates = updates + 1
      end,
      actors = {
        visualRevision = function()
          return 0
        end,
        collectSpriteIds = function() end,
      },
      playerVisual = { spriteId = 0 },
    },
    actorPresentation = {
      sync = function(self)
        self.synced = true
      end,
    },
  }, FieldState)
  state:update(0.016)
  Assert.equal(updates, 1)
  Assert.isTrue((state.actorPresentation --[[@as any]]).synced)
end

-- A presentation boot with a missing generated UI asset is a typed error: a
-- half-composed state is never returned. Each renderer's own release-on-
-- failure contract is unit-pinned; the state contract is that the typed
-- failure propagates from construction.
function T.state_construction_fails_typed_when_a_ui_asset_is_missing()
  local options = fieldStateOptions()
  local cardCache = FieldStatePresentationFixture.cache()
  cardCache:remove(FieldUiFixture.TRAINER_CARD_PATH)
  local cardErr = Assert.throws(function()
    bootWithCapturedRuntimeOptions(options, cardCache)
  end)
  Assert.isTrue(
    Errors.is(cardErr) and cardErr.code == "FIELD_UI_TRAINER_CARD_FRONT_MISSING",
    "a missing trainer card front is a typed construction failure: " .. tostring(cardErr)
  )

  local signpostCache = FieldStatePresentationFixture.cache()
  signpostCache:remove(FieldUiFixture.SIGNPOST_TILES_PATH)
  local signpostErr = Assert.throws(function()
    bootWithCapturedRuntimeOptions(options, signpostCache)
  end)
  Assert.isTrue(
    Errors.is(signpostErr) and signpostErr.code == "FIELD_UI_SIGNPOST_TILES_MISSING",
    "a missing signpost strip is a typed construction failure: " .. tostring(signpostErr)
  )
end

-- A ready cache without the compiled surf attachment is a loud boot
-- failure: the state never draws a world with an invisibly missing surf.
function T.state_construction_fails_when_the_surf_attachment_is_missing()
  local originalNew = FieldRuntime.new
  FieldRuntime.new = function(_, _)
    local runtime = stubPresentationRuntime(FieldStatePresentationFixture.cache())
    runtime.fieldEntranceIndicatorAsset.effects = nil
    return runtime
  end
  local game = { saveId = "save-00000001", versionId = "heartgold" }
  local ok, err = pcall(FieldState.new, game, fieldStateOptions())
  FieldRuntime.new = originalNew
  Assert.isFalse(ok, "a missing surf attachment must fail the boot")
  Assert.isTrue(
    tostring(err):find("field-effect cache is missing surf_attachment", 1, true) ~= nil,
    "a missing surf attachment must fail loudly: " .. tostring(err)
  )
end

-- A disposed state (runtime cleared) has no zombie mode: driving it after
-- disposal is a programming error, not a silently ignored update.
function T.update_after_dispose_is_a_programming_error()
  local state = setmetatable({ runtime = nil }, FieldState)
  Assert.throws(function()
    state:update(0.016)
  end)
end

-- Presentation construction requires the real terrain-effect collaborators:
-- a runtime without field-effect assets and the terrain-effect controller is
-- a loud boot failure, never a world with silently missing terrain effects.
function T.state_construction_fails_when_terrain_effect_collaborators_are_missing()
  local originalNew = FieldRuntime.new
  FieldRuntime.new = function(_, _)
    local runtime = stubPresentationRuntime(FieldStatePresentationFixture.cache())
    runtime.fieldEffectAssets = nil
    runtime.fieldTerrainEffectController = nil
    return runtime
  end
  local game = { saveId = "save-00000001", versionId = "heartgold" }
  local ok, err = pcall(FieldState.new, game, fieldStateOptions())
  FieldRuntime.new = originalNew
  Assert.isFalse(ok, "missing terrain-effect collaborators must fail the boot")
  Assert.isTrue(
    tostring(err):find("terrain-effect", 1, true) ~= nil or tostring(err):find("terrain effect", 1, true) ~= nil,
    "a missing terrain-effect collaborator must fail loudly: " .. tostring(err)
  )
end

return { tests = T }
