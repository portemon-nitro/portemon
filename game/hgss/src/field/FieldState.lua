-- Interactive presentation over the non-rendering field runtime.

local SourceTick = require("libs.hgss.src.field.SourceTick")
local FieldPicker = require("libs.hgss.src.field.FieldPicker")
local FieldGrid = require("libs.hgss.src.world.FieldGrid")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldActorPlacement = require("libs.hgss.src.actors.FieldActorPlacement")
local FieldInput = require("libs.hgss.src.field.FieldInput")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldBattlePresentation = require("game.hgss.src.field.FieldBattlePresentation")
local DisplayContext = require("libs.ui.src.DisplayContext")
local FieldActorPresentation = require("game.hgss.src.field.FieldActorPresentation")
local FieldPresentationResources = require("game.hgss.src.field.FieldPresentationResources")
local FieldMenuCompositionCoordinator = require("game.hgss.src.field.FieldMenuCompositionCoordinator")
local DialoguePresentationLayout = require("libs.hgss.src.ui.DialoguePresentationLayout")
local NativeDisplay = require("libs.ui.src.NativeDisplay")
local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local PixelScale = require("libs.ui.src.PixelScale")
local StandardFade = require("libs.hgss.src.presentation.StandardFade")
local FieldBlackoutRenderer = require("game.hgss.src.field.FieldBlackoutRenderer")
local FieldApplicationIds = require("libs.hgss.src.field.FieldApplicationIds")
local CelebiTimeTravelRenderer = require("libs.hgss.src.presentation.CelebiTimeTravelRenderer")
local CelebiTimeTravelBlur = require("libs.hgss.src.presentation.CelebiTimeTravelBlur")
local HoOhAppearanceRenderer = require("libs.hgss.src.presentation.HoOhAppearanceRenderer")
local LugiaAppearanceRenderer = require("libs.hgss.src.presentation.LugiaAppearanceRenderer")
local HoOhAssetPreparer = require("game.hgss.src.field.HoOhAssetPreparer")
local FieldMoneyBox = require("game.hgss.src.field.FieldMoneyBox")
local FieldPlayerVisual = require("libs.hgss.src.actors.FieldPlayerVisual")
local FieldPointsBox = require("game.hgss.src.field.FieldPointsBox")

local KEY_DIRECTIONS =
  { w = "north", up = "north", s = "south", down = "south", a = "west", left = "west", d = "east", right = "east" }
local GAMEPAD_DIRECTIONS = { dpup = "north", dpdown = "south", dpleft = "west", dpright = "east" }
-- The presented battle and its native child controllers speak UI directions.
local KEY_UI_DIRECTIONS =
  { w = "up", up = "up", s = "down", down = "down", a = "left", left = "left", d = "right", right = "right" }
local GAMEPAD_UI_DIRECTIONS = { dpup = "up", dpdown = "down", dpleft = "left", dpright = "right" }

-- The finite modal extra-button producers: keyboard Tab stays X/cry and the
-- existing registered y/u bindings stay intact, so only these six keys and
-- six gamepad buttons feed the optional per-application input profile.
local KEY_UI_BUTTONS = { y = "y", x = "x", q = "l", u = "r", home = "start", ["end"] = "select", i = "inspect" }
local GAMEPAD_UI_BUTTONS =
  { y = "y", leftshoulder = "l", rightshoulder = "r", start = "start", back = "select", leftstick = "inspect" }

-- Companion chrome samples with the host default filtering, matching the
-- retired direct construction which kept the default filter and clamp.
local POKEGEAR_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "linear", magFilter = "linear" }

---@class FieldStateOptions
---@field fieldScaleConfig table<string, unknown>? runtime field-scale configuration
---@field development boolean? product mode (the default) hides the developer overlay
---@field initialFadeIn boolean? one-shot covered entry: first frame fully black, then reveal
---@field topologyProvider (fun(width: number, height: number): ScreenTopology)?
---@field displayContext DisplayContext? shared actual-display measurement owner (defaults to a state-owned context)
---@field localClock LocalClock? injectable host-local civil-time boundary
---@field cacheFs table<string, unknown>? selected epoch's installed generated view
---@field assetRuntime { cacheFs: table<string, unknown>, decoded: table<string, unknown>, preparationQueue: table<string, unknown> }? borrowed selected CPU runtime
---@field presentationOverrides table<string, table<string, unknown>>? product-root per-case function overrides by application
---@field saveStore table<string, unknown>? global GameSaveStore
---@field audioOutput table<string, unknown>? audio-output host namespace for deterministic runtime audio
---@field devicePreferences table<string, function>? borrowed installation-wide device port for the Options factory
---@field hapticFeedback fun(kind: string, source: string?)? optional host haptic effect callable, presentation-only
---@field inputProfile table<string, function>? borrowed host input record for the field presentation
---@field splRandomState table<string, integer>? borrowed boot stream record shared by one boot
---@field stepSource table<string, unknown>? borrowed installation step source for the bound companion child
---@field returnToMainMenu (fun())? host Main Menu save-selection route for field-composed exits
---@field derivedAssets table<string, function>? semantic derived-asset host
---@field martStockResolver (fun(descriptor: table<string, unknown>, context: table<string, unknown>, catalog: table<string, unknown>): table<string, unknown>)? game-root provider for live script mart stock
---@field preparedEntry table<string, unknown>? one-shot staged entry; the runtime claims its loader, queue, and the prepared coverage

---@class FieldState
---@field runtime FieldRuntime?
---@field battleEnvelope FieldBattlePresentation? the field-local presented-battle envelope
---@field _battleText table<string, unknown>? borrowed battle text services
---@field _battleWindows table<string, unknown>? borrowed battle window services
---@field _battlePresentationBinding integer? factory binding identity behind the envelope
---@field _evolutionPresentationBinding integer? menu evolution lease binding identity behind the envelope
---@field presentationResources FieldPresentationResources?
---@field _optionsPresentationFactory (fun(): table<string, unknown>)? installed field-lifetime options factory identity
---@field _celebiRenderer table<string, unknown>? lazy field-scene model presenter
---@field _celebiBlur table<string, unknown>? lazy field-scene capture presenter
---@field _hoOhAppearanceRenderer table<string, unknown>? lazy Bell Tower cutscene model presenter
---@field _hoOhBackdropRuntimeMap RuntimeFieldMap? map identity owning the retained widescreen backdrop
---@field _lugiaAppearanceRenderer table<string, unknown>? lazy Whirl Islands cutscene model presenter
---@field actorPresentation FieldActorPresentation?
---@field _actorDesiredReady boolean? whether the current world admission is complete for its map identity
---@field _presentedRuntimeMap RuntimeFieldMap? borrowed identity of the runtime map already rendered successfully
---@field _gameplayHoldEngaged boolean whether the gameplay input hold is currently engaged
---@field _lastGeometrySignature string? the structural presentation-geometry signature the last sync consumed
---@field _lastCommittedUiScaling string? the committed menu scaling the last sync consumed
---@field _pollPresentationTopology boolean whether injected topology changes are polled during draw
---@field _surfPresentation { playerOffset: { x: number, y: number, z: number }, surf: { active: boolean, bobbing: boolean, attachmentOffsetY: number, mountPosition: { x: number, y: number, z: number }? } }
---@field _surfAnchor { x: number, y: number, z: number }
---@field worldParts table[][] ordered map and field draw arrays
---@field worldActorItems table[] persistent actor items kept in the world raster
---@field spriteItems table[] persistent presentation-resolution actor sprites
---@field _terrainItems table[] reusable terrain-effect draw storage refilled every frame
---@field _emoteRecordScratch table[] reusable actor-emote draw records
---@field _transitionItems table[] reusable follower-transition draw storage refilled every frame
---@field _dialogueGeometry { boundsX: number, boundsY: number, boundsWidth: number, boundsHeight: number, pixelRatio: number, menuScaleMode: string, placement: table<string, unknown>, presentation: table<string, unknown> }? retained dialogue presentation geometry, rebuilt only when bounds/density/policy/cursor changes
---@field _fadeCover { topology: ScreenTopology, main: { x: number, y: number, width: number, height: number }[], both: { x: number, y: number, width: number, height: number }[] }? retained screen-fade cover rectangles, rebuilt only when the topology changes
---@field _entryFade StandardFade? one-shot covered-entry reveal, nil when inactive or complete
---@field _entryAccumulator number source-frame time held for the covered-entry reveal
---@field _incomingCallStartTick integer? field fixed tick when the current ring first published a caller
---@field _presentedCallRing FieldCallNoticeRenderer.RingHit? the ringing icon's touch region as the last frame drew it
---@field _shortcutTabPresses table<string, integer|"running_shoes"> the closed-menu shortcut each pressed pointer holds
---@field _menuPresses table<string, integer> the closed-menu button press each pointer holds, by plan revision
---@field _suppressedHudPointers table<string, boolean> invalidated HUD pointers consumed until their physical release
---@field _stalePointerTails table<string, boolean> invalidated pointer releases consumed until their physical tail
---@field _closedHudRevision integer the closed-HUD plan revision owned by the current captures
---@field _presentedClosedHudPlan ClosedHudPlan? last plan drawn successfully for the field HUD
---@field _presentedClosedHudRevision integer revision paired with the presented HUD plan
---@field _phoneCallCapture { source: string, host: table<string, unknown> }? one active field-call pointer gesture
---@field _signpostCapture { source: string, x: number, y: number, signpost: table<string, unknown>, modalGeneration: integer, dragged: boolean? }? one active signpost tap
---@field _pressSignpostCapture fun(self: FieldState, source: string, x: number, y: number, forTouch: boolean): boolean
---@field _moveSignpostCapture fun(self: FieldState, source: string, x: number, y: number): boolean
---@field _releaseSignpostCapture fun(self: FieldState, source: string, x: number, y: number): boolean
---@field _hapticFeedback fun(kind: string, source: string?)? borrowed host haptic effect callable, presentation-only
---@field _navigationHapticSource string? pointer source awaiting a deferred route outcome
---@field development boolean product mode (default) hides the developer overlay; dev mode shows it only after the diagnostics toggle and unbound keys stay inert
---@field _developmentOverlayVisible boolean dev-only overlay visibility, always false at construction
---@field topologyProvider fun(width: number, height: number): ScreenTopology
---@field displayContext DisplayContext the shared actual-display measurement owner
---@field presentationOverrides table<string, table<string, unknown>>? product-root per-case function overrides by application
---@field _starterUiSuspended boolean whether modal UI semantics are suspended while the open starter chooser prepares
---@field _endingPortraitManifestCache FieldState.EndingPortraitManifest? cached ending portrait-manifest projection, nil until the first demand loads it
local FieldState = {}
FieldState.__index = FieldState

---@class FieldState.Font
---@field getWidth fun(self: FieldState.Font, text: string): number

local NO_DRAWS = {}

-- The presentation-only covered-entry cadence: one shared-fade step per
-- source frame, isolated from field simulation timing.
local ENTRY_SOURCE_FRAME = SourceTick.DT
local ENTRY_EPSILON = 1e-12
local ENTRY_MAX_CATCH_UP = 6

-- The companion phone's source surface: the call windows present at this
-- native size inside the host viewport.
local PHONE_SURFACE_WIDTH = 256
local PHONE_SURFACE_HEIGHT = 192

-- The fitted placement of the field call window inside the host
-- viewport, shared by its draw and its pointer inversion.
---@param runtime FieldRuntime?
---@return LayoutGeometry.Placement?
local function phoneCallPlacement(runtime)
  local viewport = runtime ~= nil and runtime.viewport or nil
  if type(viewport) ~= "table" or type(viewport.width) ~= "number" or type(viewport.height) ~= "number" then
    return nil
  end
  return PixelScale.placeFixed(
    { x = 0, y = 0, width = viewport.width, height = viewport.height },
    PHONE_SURFACE_WIDTH,
    PHONE_SURFACE_HEIGHT
  )
end

---@param options FieldStateOptions? field state options under construction
---@return nil
local function assertFieldStateOptions(options)
  if options ~= nil and options.hapticFeedback ~= nil then
    assert(type(options.hapticFeedback) == "function", "field haptic feedback arrives as an optional effect callable")
  end
end

---@param game table<string, unknown> finalized unpublished game or validated loaded GameSave
---@param options FieldStateOptions? field state options under construction
---@return FieldState
function FieldState.new(game, options)
  options = options or {}
  assertFieldStateOptions(options)
  -- Only the documented runtime contract crosses the boundary: the finalized
  -- or loaded game is the runtime's save authority, while state-only options
  -- such as development must never become runtime options. The shared
  -- display context and product override inputs cross so the state and the
  -- runtime measure the same actual display.
  local displayContext = options.displayContext or DisplayContext.new({ topologyProvider = options.topologyProvider })
  local runtimeOptions = {
    fieldScaleConfig = options.fieldScaleConfig,
    presentation = true,
    cacheFs = options.cacheFs,
    assetRuntime = options.assetRuntime,
    preparedEntry = options.preparedEntry,
    saveStore = options.saveStore,
    audioOutput = options.audioOutput,
    devicePreferences = options.devicePreferences,
    inputProfile = options.inputProfile,
    derivedAssets = options.derivedAssets,
    martStockResolver = options.martStockResolver,
    stepSource = options.stepSource,
    returnToMainMenu = options.returnToMainMenu,
    displayContext = displayContext,
    localClock = options.localClock,
    presentationOverrides = options.presentationOverrides,
  }
  -- Construction is binary: FieldRuntime.new either raised (boot failed) or
  -- returned a fully usable runtime, so presentation resources are acquired
  -- unconditionally. A failure here releases the booted runtime exactly once
  -- through the shared disposal and rethrows.
  local runtime = FieldRuntime.new(game, runtimeOptions)
  local self = setmetatable({
    runtime = runtime,
    development = options.development == true,
    topologyProvider = options.topologyProvider or function(width, height)
      return displayContext:measure(width, height).topology
    end,
    displayContext = displayContext,
    presentationOverrides = options.presentationOverrides,
    _pollPresentationTopology = options.topologyProvider ~= nil,
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    _terrainItems = {},
    _emoteRecordScratch = {},
    _transitionItems = {},
    _dialogueGeometry = nil,
    _fadeCover = nil,
    _surfPresentation = { playerOffset = {}, surf = {} },
    _surfAnchor = { x = 0, y = 0, z = 0 },
    _entryFade = options.initialFadeIn == true and StandardFade.new({ direction = "in", color = 0 }) or nil,
    _entryAccumulator = 0,
    _incomingCallStartTick = nil,
    _presentedCallRing = nil,
    _shortcutTabPresses = {},
    _menuPresses = {},
    _suppressedHudPointers = {},
    _closedHudRevision = 0,
    _presentedClosedHudPlan = nil,
    _presentedClosedHudRevision = -1,
    -- Presented-frame tap navigation: the last successfully presented
    -- ordinary world frame (renderer-owned facts plus map/origin/
    -- closed-HUD revision) and at most one in-flight primary world gesture. Mouse
    -- and touch share this lane; the session owns the resulting route.
    _pickFrame = nil,
    _worldCapture = nil,
    _stalePointerTails = {},
    -- Ordinary-dialogue tap: at most one in-flight primary gesture that
    -- feeds a single ordinary Action edge. Mouse and touch share this
    -- lane; the session and dialogue controller stay the real owners of
    -- the advance, and no route is ever queued from this capture.
    _dialogueCapture = nil,
    _phoneCallCapture = nil,
    _signpostCapture = nil,
    _fishingCapture = nil,
    -- Optional host haptic effect borrowed from the application shell:
    -- presentation-only, never gameplay state. Nil keeps every changed
    -- path silent for fixture construction without a host port.
    _hapticFeedback = options.hapticFeedback,
    _starterUiSuspended = false,
    _developmentOverlayVisible = false,
  }, FieldState)
  local ok, err = pcall(function()
    self.presentationResources = FieldPresentationResources.new(runtime --[[@as FieldPresentationResourcesRuntime]])
    -- The concrete field-lifetime options presentation factory: the
    -- catalogue consumes it per open without holding GPU owners itself.
    -- The closure owns no resources; a still-open child is disposed by the
    -- application host before the presentation resources below release.
    do
      local resources = assert(self.presentationResources, "the options factory needs its resources")
      local function factory()
        return resources:openOptionsPresentation()
      end
      runtime.optionsPresentationFactory = factory
      self._optionsPresentationFactory = factory
    end
    local width, height = love.graphics.getDimensions()
    -- The initial presentation-geometry sync: pointer input must work
    -- before the user has resized the window, so the runtime computes and
    -- stores the Start Menu placement as soon as the graphics dimensions are
    -- known.
    self:resize(width, height)
    self.actorPresentation = FieldActorPresentation.new(runtime --[[@as FieldActorPresentationRuntime]])
    -- Borrowed back-reference for script services that must enroll actor
    -- visuals before an interaction presents them (the Apricorn shake).
    runtime.actorPresentation = self.actorPresentation
    self._actorDesiredReady = self.actorPresentation:sync()
    self._presentedRuntimeMap = nil
    self._gameplayHoldEngaged = false
    -- The field-local presented-battle envelope: borrows the field text
    -- and window renderers plus the player frame selection, carries the
    -- live host graphics namespace so battle drawables upload as real
    -- owned handles, and binds one fresh presentation port per launch
    -- through the runtime factory seam. Runtimes without the battle
    -- presentation seam (minimal test doubles) keep their headless
    -- behavior instead of failing construction.
    self._battleText, self._battleWindows =
      assert(self.presentationResources, "battle draw needs its resources"):battleDrawServices(runtime)
    local function battleDisplay()
      return runtime.presentationDisplay
    end
    local function captureFieldLayers(spare)
      return self:_captureTransitionLayers(spare)
    end
    local function currentFieldCamera()
      return runtime.camera
    end
    local fieldPresentationResources =
      assert(self.presentationResources, "the presented battle envelope borrows its field presentation resources")
    local function resolveFieldPokedex()
      return fieldPresentationResources:pokedex() --[[@as table<string, unknown>]]
    end
    local summaryManifest =
      assert(self.presentationResources.summaryManifest, "battle evolution summaries borrow the field Summary family")
    local function acquireSummaryPreparation()
      local binding = assert(runtime._summaryPreparation, "battle evolution summaries require preparation")
      return binding.acquire()
    end
    local function readSummaryNavigation()
      return assert(runtime.input, "battle evolution summaries require the field input"):lastUiNavigation()
    end
    local summary = {
      mons = assert(runtime.monService, "battle evolution summaries borrow the live mon service"),
      manifest = summaryManifest,
      renderer = assert(self.presentationResources.summaryRenderer, "battle evolution summaries borrow the renderer"),
      measureDisplay = battleDisplay,
      context = FieldMenuCompositionCoordinator.summaryContextProvider(runtime, summaryManifest),
      readNavigation = readSummaryNavigation,
      acquirePreparation = acquireSummaryPreparation,
      effect = runtime.audio ~= nil and function(sequence)
        runtime.audio:play(sequence)
      end or nil,
      playCry = runtime.audio ~= nil and function(species, pattern, form)
        runtime.audio:playCry(species, pattern, form)
      end or nil,
    }
    -- The detached visual launch seed comes from the live mon-service
    -- generator, captured once per launch admission by the envelope:
    -- the field ScriptRng is not the native global generator, so the
    -- mon-service capture is the Portemon composition bridge. Launch
    -- preparation never advances the captured owner stream.
    local captureAnimationRng = nil
    if runtime.monService ~= nil then
      local function captureLaunchRng()
        return runtime.monService:capture().rng
      end
      captureAnimationRng = captureLaunchRng
    end
    -- The catch comparison child factory: one fresh comparison
    -- screen per contest catch, over the lazily owned comparison
    -- preparation leaf and the live mon derivation. The envelope
    -- mounts it under cover inside the battle launch; preparation
    -- failures surface through the launch failure path.
    local function contestChildFactory(request)
      local BugContestSwapScreenState = require("game.hgss.src.bugcontest.BugContestSwapScreenState")
      local Personality = require("libs.mons.src.gen4.Personality")
      local resources = fieldPresentationResources:bugContestSwap()
      local lease = resources:acquire(request)
      local monCatalog = assert(runtime.monCatalog, "contest comparison borrows the mon catalog")
      local function deriveMon(mon)
        local derived = runtime.monService:derive(mon)
        local species = monCatalog:species(mon.species)
        return {
          species = mon.species,
          speciesName = species.name,
          name = species.name,
          form = mon.form,
          level = derived.level,
          maxHp = derived.maxHp,
          currentHp = mon.condition.currentHp,
          hp = mon.condition.currentHp,
          gender = Personality.gender(species.genderRatio, mon.personality),
          iconKey = monCatalog:iconSelection(mon),
        }
      end
      local okChild, child = pcall(function()
        return BugContestSwapScreenState.new({
          request = request,
          lease = lease,
          monCatalog = monCatalog,
          deriveMon = deriveMon,
          measureDisplay = battleDisplay,
          text = fieldPresentationResources.battleTextRenderers.narration,
          text0 = fieldPresentationResources.battleTextRenderers.hud,
          text1 = fieldPresentationResources.battleTextRenderers.narration,
          windows = self._battleWindows,
          window = self._battleWindows,
          audio = runtime.audio,
          monIconProvider = fieldPresentationResources.monIconProvider,
          options = runtime.playerData.options,
        })
      end)
      if not okChild then
        lease:release()
        error(child, 0)
      end
      return child
    end
    self.battleEnvelope = FieldBattlePresentation.new({
      contestChildFactory = contestChildFactory,
      splRandomState = options.splRandomState,
      hapticFeedback = options.hapticFeedback,
      captureAnimationRng = captureAnimationRng,
      cacheFs = runtime.cacheFs,
      graphics = love.graphics,
      windows = self._battleWindows,
      text = self._battleText,
      audio = runtime.audio,
      derivedAssets = runtime.derivedAssets,
      imagePool = runtime.imageAssets,
      monIconProvider = self.presentationResources.monIconProvider,
      battleMenus = {
        party = {
          manifest = self.presentationResources.partyManifest,
          renderer = self.presentationResources.partyScreenRenderer,
          icons = self.presentationResources.monIconProvider,
        },
        bag = {
          manifest = self.presentationResources.bagManifest,
          renderer = self.presentationResources.bagRenderer,
          icons = self.presentationResources.itemIconProvider,
        },
      },
      summary = summary,
      -- Resolved only when a battle launches: field entry never
      -- materializes the lazily owned pokedex leaf for an idle envelope.
      pokedex = resolveFieldPokedex,
      itemCatalog = assert(runtime.itemCatalog, "the presented battle envelope borrows its item catalog"),
      monCatalog = assert(runtime.monCatalog, "the presented battle envelope borrows its mon catalog"),
      bagCursor = runtime.bagCursor,
      fieldRenderer = assert(self.presentationResources.renderer, "field transition borrows the field compositor"),
      fieldCamera = currentFieldCamera,
      captureFieldLayers = captureFieldLayers,
      measureDisplay = battleDisplay,
      namingProvider = (function()
        local providerResources =
          assert(self.presentationResources, "the presented battle envelope borrows its field presentation resources")
        local function prepareNamingSubject(subject)
          return providerResources:prepareMonNamingSubject(subject)
        end
        local function resolveNamingRenderer()
          return providerResources:monNamingRenderer()
        end
        return {
          prepare = prepareNamingSubject,
          renderer = resolveNamingRenderer,
        }
      end)(),
    })
    if type(runtime.bindBattlePresentation) == "function" then
      self._battlePresentationBinding = runtime:bindBattlePresentation(self.battleEnvelope:factory())
    end
    if type(runtime.bindEvolutionPresentation) == "function" then
      local envelope = assert(self.battleEnvelope, "menu evolution borrows the battle presentation services")
      self._evolutionPresentationBinding = runtime:bindEvolutionPresentation(function(sceneId)
        return {
          assets = envelope:evolutionAssets(sceneId),
          splRandomState = assert(options.splRandomState, "menu evolution borrows the boot SPL stream"),
        }
      end)
    end
    -- The Ho-Oh scene renderer exists for the whole session so its models can
    -- be prepared in the background from map entry.
    self._hoOhAppearanceRenderer = HoOhAppearanceRenderer.new(runtime.cacheFs, runtime.imageAssets)
    runtime.assetNeeds:register(
      "field-effect",
      HoOhAssetPreparer.new(
        runtime --[[@as HoOhAssetPreparer.Runtime]],
        self._hoOhAppearanceRenderer --[[@as HoOhAssetPreparer.Renderer]]
      )
    )
  end)
  if not ok then
    self:dispose()
    error(err)
  end
  return self
end

function FieldState:update(dt)
  -- A committed UI-scaling change republishes before gameplay advances so
  -- the next input and paint share the fresh measurement without any
  -- resize or reentry. Cancel and failed publication leave the committed
  -- record alone and refresh nothing.
  self:_refreshPresentationForCommittedScaling()
  local presentationResources = self.presentationResources
  if presentationResources ~= nil and type(presentationResources.prepareInputGlyphs) == "function" then
    presentationResources:prepareInputGlyphs()
  end
  -- The League ending admits its full phase receipt before the next fixed
  -- tick can advance its clock: published images upload plus required
  -- source text warms outside draw, the live party's species/move names
  -- warm outside draw, and cold icons/names hold their phases exactly like
  -- cold images/text. A missing published image or message fails instead
  -- of drawing a partial roll. This runs before runtime fixed ticks so
  -- catch-up ticks cannot run ahead of the surface.
  if self.runtime.gameClear ~= nil and self.runtime.gameClear:isActive() then
    local leaguePresentation = self.runtime.endingPresentation
    if leaguePresentation ~= nil and leaguePresentation:isReady() then
      local phase = self.runtime.gameClear:phase()
      -- The single authoritative receipt comes from the feature-owned
      -- mapping; the presentation is a required collaborator, so a
      -- missing mapping fails loudly instead of falling back. Only the
      -- advancing phase's own resources admit here: Red starting at
      -- saving never touches portrait/detail loaders, and credits never
      -- warms party art.
      local required =
        assert(leaguePresentation.requiredSectionsForPhase, "the ending presentation owns its phase receipt")(phase)
      local needsRegistration = false
      local needsSave = false
      local needsCredits = false
      for _, name in ipairs(required) do
        if name == "registration" then
          needsRegistration = true
        elseif name == "save" then
          needsSave = true
        elseif name == "credits" then
          needsCredits = true
        end
      end
      local admitResources = {
        cacheFs = self.runtime.cacheFs,
        graphics = love ~= nil and love.graphics or nil,
        messageProvider = self.runtime.messageProvider,
        fontDef = self.runtime.fontDef,
      }
      local _, admitFailure = leaguePresentation:admitImages(admitResources, required)
      if admitFailure ~= nil then
        error("League ending image preparation failed: " .. tostring(admitFailure), 0)
      end
      if needsRegistration then
        local iconsReady, leagueFailure = self:_prepareLeagueEndingIcons()
        if leagueFailure ~= nil then
          error("League ending icon preparation failed: " .. tostring(leagueFailure), 0)
        end
        if iconsReady then
          leaguePresentation:noteIconsAdmitted()
        end
      end
      if needsSave then
        -- Warm the save-result line with the live player name so the
        -- saving/result surface performs no bank acquisition while drawing.
        local playerName = nil
        local playerData = self.runtime.playerData
        if type(playerData) == "table" and type(playerData.profile) == "table" then
          playerName = playerData.profile.name
        end
        if type(playerName) == "string" and playerName ~= "" then
          local _, saveFailure = leaguePresentation:admitSaveResult(playerName, admitResources)
          if saveFailure ~= nil then
            error("League ending text preparation failed: " .. tostring(saveFailure), 0)
          end
        end
      end
      -- Warm the live registration party's localized names outside draw so
      -- a steady congratulations phase performs no bank acquisition. The
      -- snapshot is the same normalized record draw paints (derived level,
      -- meeting records, trade kind), so warmed keys always cover drawn lines.
      if needsRegistration and self.runtime.monService ~= nil then
        local party =
          assert(self.presentationResources, "ending detail snapshot needs its resources"):endingRegistrationParty(
            self.runtime
          )
        if #party > 0 then
          local _, partyFailure = leaguePresentation:admitParty(party, {
            monCatalog = self.runtime.monCatalog,
            messageProvider = self.runtime.messageProvider,
            fontDef = self.runtime.fontDef,
          })
          if partyFailure ~= nil then
            error("League ending text preparation failed: " .. tostring(partyFailure), 0)
          end
        else
          leaguePresentation:invalidateParty()
          leaguePresentation:admitParty({}, {
            monCatalog = self.runtime.monCatalog,
            messageProvider = self.runtime.messageProvider,
            fontDef = self.runtime.fontDef,
          })
        end
        -- Warm the registration reveal's own art outside draw: the
        -- recorded party's front/back portrait pages plus the memo
        -- landmark maps and every member's header/detail lines with real
        -- names, levels, dates and landmarks.
        local portraitsOk, portraitsFailure = self:_prepareLeagueEndingPortraits(party)
        if portraitsFailure ~= nil then
          error("League ending portrait preparation failed: " .. tostring(portraitsFailure), 0)
        end
        if portraitsOk then
          leaguePresentation:notePortraitsAdmitted()
        end
        local detailReady, detailFailure = self:_prepareLeagueEndingDetails(party)
        if detailFailure ~= nil then
          error("League ending text preparation failed: " .. tostring(detailFailure), 0)
        end
        if detailReady then
          leaguePresentation:noteDetailsAdmitted()
        end
      end
      if needsCredits then
        -- The credits cutscenes resolve their player/friend sprites by
        -- gender: note the live profile once so the choreography builds
        -- with the same identity the whole-party windows draw.
        local profile = type(self.runtime.playerData) == "table" and self.runtime.playerData.profile or nil
        if type(profile) == "table" and type(leaguePresentation.noteCutsceneGender) == "function" then
          leaguePresentation:noteCutsceneGender(profile.gender == 1 and "female" or "male")
        end
      end
    end
  end
  local cue = self.runtime.scripts and self.runtime.scripts.fieldMoveCue
  self.runtime.fieldMoveEffectStep = self.presentationResources ~= nil
      and function(activeCue)
        self.presentationResources:updateFieldMoveEffects(activeCue)
      end
    or nil
  self.runtime:update(dt)
  if self.runtime == nil then
    return
  end
  local session = self.runtime.session
  if session ~= nil and type(session.takeMenuAcknowledgementOutcome) == "function" then
    local outcome = session:takeMenuAcknowledgementOutcome()
    if outcome ~= nil and outcome.accepted then
      self:_emitHaptic("accept", outcome.source)
    end
  end
  if self._navigationHapticSource ~= nil then
    local navigationSession = assert(self.runtime.session, "deferred navigation feedback requires its session")
    if navigationSession:takeNavigationFailure() then
      self:_emitHaptic("reject", self._navigationHapticSource)
      self._navigationHapticSource = nil
    elseif navigationSession:navigationMarker() == nil then
      self._navigationHapticSource = nil
    end
  end
  local runtimeMap = self.runtime.runtimeMap
  local flashResources = self.presentationResources
  if runtimeMap ~= nil and runtimeMap.flashDarknessScale ~= nil and flashResources ~= nil then
    assert(
      flashResources.prepareFlashFogRenderer,
      "the field presentation owns exact fog composition while the Flash aperture is active"
    )(flashResources)
  elseif flashResources ~= nil and type(flashResources.releaseFlashFogRenderer) == "function" then
    flashResources:releaseFlashFogRenderer()
  end
  local pendingCutIn = cue and cue:cutInAdmissionRequest() or nil
  if pendingCutIn ~= nil and self.presentationResources ~= nil then
    pendingCutIn.playerGender = self.runtime.playerData.profile.gender == 1 and "female" or "male"
    -- A cold portrait page holds admission for a later update: the cue
    -- timeline waits for its receipt, so the cut-in simply starts once the
    -- demanded page is staged.
    local receipt = self.presentationResources:prepareFieldMoveCutIn(pendingCutIn, self.runtime.derivedAssets)
    if receipt ~= nil then
      assert(cue.admitCutIn, "field-move cue owns presentation admission receipt")(cue, receipt)
    end
  end
  local landing = cue and cue:landingPresentation() or nil
  if landing ~= nil and self.presentationResources ~= nil then
    landing.playerGender = self.runtime.playerData.profile.gender == 1 and "female" or "male"
    self.presentationResources:prepareFieldMoveLanding(landing)
  end
  -- Publish committed player-frame changes before presentation: the owned
  -- resources follow the live options with scalar defaults, so the next
  -- draw uses the confirmed frame without rebuilding the field.
  local presentation = self.presentationResources
  local runtime = self.runtime
  if presentation ~= nil and runtime ~= nil and runtime.playerData ~= nil then
    local options = runtime.playerData.options
    if options ~= nil then
      presentation:syncPlayerOptions(options)
    end
  end
  -- The presented battle envelope runs its fixed cover, screen, and
  -- launch driver on the same accepted time, exactly once. The runtime
  -- never advances presented launches through its own update as well.
  if self.battleEnvelope ~= nil then
    self.battleEnvelope:updateFixed(dt)
  end
  local pcHost = self.runtime.pcApplicationHost
  if pcHost ~= nil and pcHost:isActive() then
    local handle = assert(pcHost:activeHandle(), "active PC host publishes its handle")
    local resources = assert(self.presentationResources, "PC presentation resources are unavailable")
    local hostStatus = assert(pcHost:presentationStatus(), "active PC host publishes its presentation status")
    local ready, failure
    if hostStatus.app == "hallOfFame" then
      ready, failure = self:_prepareHallOfFameShowcase()
    elseif hostStatus.app == "pokewalker" then
      ready, failure = self:_preparePokewalkerChild()
    else
      ready, failure = resources:preparePcApplication(hostStatus, self.runtime)
    end
    pcHost:setPresentationReady(handle, ready == true)
    if failure ~= nil then
      self.runtime:failPcApplicationPresentation("PC application presentation failed: " .. tostring(failure))
    end
  end
  -- The active Bag leaf and the script Mart sale advance their shared Bag
  -- visuals here, before the next draw: the preparation entry admits only
  -- complete current states, so drawing stays wait-free. Unrelated leaves
  -- are a ready no-op inside the entry; a failed Bag preparation
  -- propagates instead of drawing an incomplete menu.
  do
    local applicationHost = self.runtime.applicationHost
    if applicationHost ~= nil and applicationHost:isActive() then
      local hostStatus = assert(applicationHost:status(), "active application host publishes its status")
      local application = hostStatus.application
      if application ~= nil then
        local resources = assert(self.presentationResources, "field presentation resources are unavailable")
        local _, failure = resources:prepareBagApplication(application)
        if failure ~= nil then
          error(failure, 0)
        end
      end
    end
    local martHost = self.runtime.martHost
    if martHost ~= nil and martHost:isActive() then
      local resources = assert(self.presentationResources, "field presentation resources are unavailable")
      local _, failure =
        resources:prepareBagApplication(assert(martHost:status(), "active mart host publishes its status"))
      if failure ~= nil then
        error(failure, 0)
      end
    end
  end
  local kurtBoxHost = self.runtime.kurtBoxHost
  if kurtBoxHost ~= nil and kurtBoxHost:isActive() then
    local handle = assert(kurtBoxHost:activeHandle(), "active Kurt Box host publishes its handle")
    local resources = assert(self.presentationResources, "Kurt Box presentation resources are unavailable")
    local _, failure = resources:prepareBagApplication(assert(kurtBoxHost:status(), "active Kurt Box publishes status"))
    if failure ~= nil then
      error("Kurt Box presentation preparation failed: " .. tostring(failure), 0)
    end
    kurtBoxHost:setPresentationReady(handle, true)
  end
  local monNaming = self.runtime.monNaming
  if monNaming:isActive() then
    local namingStatus = assert(monNaming:status(), "an active field naming task publishes its status")
    local ready, failure =
      assert(self.presentationResources, "field presentation resources are unavailable"):prepareMonNamingSubject(
        namingStatus.snapshot.subject
      )
    if failure ~= nil then
      monNaming:setPresentationReady(false)
      self._namingPresentationReady = false
      error("field naming presentation failed: " .. tostring(failure), 0)
    else
      monNaming:setPresentationReady(ready == true)
      self._namingPresentationReady = ready == true
    end
  else
    self._namingPresentationReady = false
  end
  self:_advanceStarterPreparation()
  self:_syncStarterPresentationInput()
  self:_advanceEntryCover(dt)
  self:_trackIncomingCallNotice()
  self:_requestFieldEffects()
  self._actorDesiredReady =
    assert(self.actorPresentation, "field actor presentation is unavailable"):sync(self:_continuesWorld())
  self:_updateGameplayHold()
  self:_advanceApplicationWarmup()
end

-- Enroll worker demand for every dynamic field effect that is active this
-- tick, without realizing anything. Draw paths are ready-only and skip
-- pending kinds, so this update-time enrollment is what lets the first grass
-- step, emote, transition, or script move appear once ready instead of
-- stalling the frame. Each request is best-effort and never raises: a
-- missing renderer (definition-less composition) or a malformed status
-- simply enrolls nothing.
function FieldState:_requestFieldEffects()
  local resources = self.presentationResources
  if resources == nil then
    return
  end
  local runtime = self.runtime
  if runtime == nil then
    return
  end
  local emoteRenderer = resources.fieldEmoteRenderer
  if emoteRenderer ~= nil and type(emoteRenderer.requestEmotes) == "function" then
    local okRecords, records = pcall(self._emoteRecords, self)
    if okRecords and type(records) == "table" then
      pcall(emoteRenderer.requestEmotes, emoteRenderer, records)
    end
  end
  local terrainRenderer = resources.fieldTerrainEffectRenderer
  if terrainRenderer ~= nil and type(terrainRenderer.requestInstances) == "function" then
    local terrain = runtime.fieldTerrainEffectController
    if terrain ~= nil and type(terrain.status) == "function" then
      local ok, status = pcall(terrain.status, terrain)
      if ok then
        pcall(terrainRenderer.requestInstances, terrainRenderer, status)
      end
    end
  end
  local cue = runtime.scripts and runtime.scripts.fieldMoveCue
  local moveRenderer = resources.fieldMoveEffectRenderer
  if cue ~= nil and moveRenderer ~= nil and type(moveRenderer.requestModels) == "function" then
    local ok, requests = pcall(cue.effectPresentations, cue)
    if ok then
      pcall(moveRenderer.requestModels, moveRenderer, requests)
    end
  end
  local transitionRenderer = resources.followingMonTransitionRenderer
  if transitionRenderer ~= nil and type(transitionRenderer.requestParts) == "function" then
    local transition = runtime.followingMonTransition
    if transition ~= nil and type(transition.status) == "function" then
      local ok, status = pcall(transition.status, transition)
      if ok then
        pcall(transitionRenderer.requestParts, transitionRenderer, status)
      end
    end
  end
  local mechanismRenderer = resources.gymMechanismRenderer
  if mechanismRenderer ~= nil and type(mechanismRenderer.requestActiveMontage) == "function" then
    local legendScene = runtime.legendEventScene
    if legendScene ~= nil and type(legendScene.presentation) == "function" then
      local ok, presentation = pcall(legendScene.presentation, legendScene)
      if ok then
        pcall(mechanismRenderer.requestActiveMontage, mechanismRenderer, presentation)
      end
    end
  end
end

-- Whether the presented field is idle for speculative work: no entry
-- cover, battle hold, gameplay visual hold, or active modal owns the
-- foreground. Reuses the existing hold and host state; never consults a
-- separate application registry.
---@return boolean
function FieldState:_fieldPresentationIsIdle()
  if self._entryFade ~= nil then
    return false
  end
  local envelope = self.battleEnvelope
  if envelope ~= nil and type(envelope.ownsInput) == "function" then
    local ok, owns = pcall(function()
      return envelope:ownsInput()
    end)
    if ok and owns then
      return false
    end
  end
  if self:_isGameplayVisualHold() then
    return false
  end
  local runtime = self.runtime
  if runtime ~= nil then
    local hosts = {
      runtime.applicationHost,
      runtime.pcApplicationHost,
      runtime.martHost,
      runtime.kurtBoxHost,
    }
    for _, host in ipairs(hosts) do
      if host ~= nil and type(host.isActive) == "function" then
        local ok, active = pcall(function()
          return host:isActive()
        end)
        if ok and active then
          return false
        end
      end
    end
    local naming = runtime.monNaming
    if naming ~= nil and type(naming.isActive) == "function" then
      local ok, active = pcall(function()
        return naming:isActive()
      end)
      if ok and active then
        return false
      end
    end
    local starter = runtime.starterChoice
    if starter ~= nil and type(starter.isActive) == "function" then
      local ok, active = pcall(function()
        return starter:isActive()
      end)
      if ok and active then
        return false
      end
    end
  end
  return true
end

-- Advances the one-slot field-owned idle application warmup after all
-- active foreground preparation. Never blocks, never draws, and never
-- runs before the active leaves. A presented battle owns the screen and
-- the shared worker, so no round is offered until it releases the field.
function FieldState:_advanceApplicationWarmup()
  local resources = self.presentationResources
  if resources == nil or type(resources.advanceApplicationWarmup) ~= "function" then
    return
  end
  local envelope = self.battleEnvelope
  if envelope ~= nil and envelope:ownsInput() then
    return
  end
  local idle = self:_fieldPresentationIsIdle()
  local remaining = idle and 1 or 0
  local used = resources:advanceApplicationWarmup(remaining)
  if idle and used ~= true then
    self:_advanceBattleWarmup()
  end
end

-- Spends only the leftover shared idle realization on the predicted
-- battle scene after the application warmup: one guarded envelope call
-- with the full remaining allowance. Never blocks, never raises, and
-- never runs while the foreground is held or a battle owns the field.
function FieldState:_advanceBattleWarmup()
  local runtime = self.runtime
  local envelope = self.battleEnvelope
  if runtime == nil or envelope == nil or type(envelope.advanceWarmup) ~= "function" then
    return
  end
  local coordinator = runtime.battleCoordinator
  if coordinator == nil or type(coordinator.predictedSceneKey) ~= "function" then
    return
  end
  local okKey, sceneKey = pcall(function()
    return coordinator:predictedSceneKey()
  end)
  if not okKey or type(sceneKey) ~= "string" or sceneKey == "" then
    return
  end
  -- The envelope records its own attributable diagnostic; the idle
  -- field never faults on a speculative miss.
  pcall(function()
    envelope:advanceWarmup(sceneKey, 1)
  end)
end

-- Flips the developer-only diagnostics overlay. The host performance strip
-- owns frame pacing separately; this overlay keeps only map, player, and
-- control facts plus failed background asset needs.
function FieldState:toggleDeveloperDiagnostics()
  if not self.development then
    return
  end
  self._developmentOverlayVisible = not self._developmentOverlayVisible
end

-- Prepares the bound companion child through its own preparation seam:
-- the child borrows this presentation's shared image pool and mon icon
-- provider, prepares its scoped visuals outside draw, and reports
-- pending/ready/failed through the same gate as every other PC child.
-- Optional-art failure inside the child resolves to its unavailable
-- visual without blocking recall; only a pool failure surfaces here.
---@return boolean ready
---@return string? failure
function FieldState:_preparePokewalkerChild()
  local runtime = assert(self.runtime, "companion preparation needs its runtime")
  local pcHost = assert(runtime.pcApplicationHost, "companion preparation needs its PC host")
  local child = assert(pcHost:activeChild(), "active PC host publishes its companion child")
  assert(type(child.preparePresentation) == "function", "the companion child prepares its own presentation")
  local resources = assert(self.presentationResources, "companion preparation needs its resources")
  return child:preparePresentation(resources:pcApplicationResources(runtime))
end

-- Prepares the open Hall of Fame showcase through its own child: the
-- generated ending bundle through the shared semantic demand, then the
-- recorded party's own icon pages plus its required localized names. GPU
-- upload is selective to the showcase section, but the generated bundle
-- load still validates all sections; a malformed credits section fails the
-- showcase as well. A cold bundle stays pending with no failure and input
-- stays gated; a malformed bundle attributes its failure.
---@return boolean ready
---@return string? failure
function FieldState:_prepareHallOfFameShowcase()
  local runtime = assert(self.runtime, "Hall of Fame preparation needs its runtime")
  local pcHost = assert(runtime.pcApplicationHost, "Hall of Fame preparation needs its PC host")
  local child = assert(pcHost:activeChild(), "active PC host publishes its showcase child")
  assert(type(child.preparePresentation) == "function", "the Hall of Fame showcase prepares its own presentation")
  local resources = assert(self.presentationResources, "Hall of Fame preparation needs its resources")
  local derived = runtime.derivedAssets
  local requestEnding
  if derived ~= nil and type(derived.requestEnding) == "function" then
    requestEnding = derived.requestEnding
  end
  local ready, failure = child:preparePresentation({
    cacheFs = runtime.cacheFs,
    icons = resources.monIconProvider,
    monCatalog = runtime.monCatalog,
    requestEnding = requestEnding,
  })
  if ready ~= true or failure ~= nil then
    return ready, failure
  end
  -- Admit the showcase's own required receipt outside draw: required text
  -- plus the recorded party's icons and localized names. GPU upload is
  -- selective to showcase art; bundle validation still covers all sections.
  local presentation = assert(child.presentation, "the showcase child carries its presentation")
  if type(presentation.admitImages) == "function" then
    local admitResources = {
      cacheFs = runtime.cacheFs,
      graphics = love ~= nil and love.graphics or nil,
      messageProvider = runtime.messageProvider,
      fontDef = runtime.fontDef,
    }
    local admitted, admitFailure = presentation:admitImages(admitResources, { "showcase" })
    if admitFailure ~= nil then
      return false, admitFailure
    end
    if not admitted then
      return false, nil
    end
    -- Warm the record header with its real record number/date so the
    -- showcase draws an expanded header with no bank acquisition.
    if type(presentation.admitShowcaseHeader) == "function" then
      local status = child:status()
      local headerAdmitted, headerFailure = presentation:admitShowcaseHeader(
        status ~= nil and status.recordNumber or 0,
        status ~= nil and status.date or nil,
        admitResources
      )
      if headerFailure ~= nil then
        return false, headerFailure
      end
      if not headerAdmitted then
        return false, nil
      end
    end
  end
  if type(presentation.admitParty) == "function" then
    local status = child:status()
    local party = status ~= nil and status.party or nil
    if type(party) == "table" and #party > 0 then
      local partyAdmitted, partyFailure = presentation:admitParty(party, {
        monCatalog = runtime.monCatalog,
        messageProvider = runtime.messageProvider,
        fontDef = runtime.fontDef,
      })
      if partyFailure ~= nil then
        return false, partyFailure
      end
      if not partyAdmitted then
        return false, nil
      end
    else
      presentation:invalidateParty()
      presentation:admitParty({}, {
        monCatalog = runtime.monCatalog,
        messageProvider = runtime.messageProvider,
        fontDef = runtime.fontDef,
      })
    end
    -- Admit the open record's baked follower icons (frames only for this
    -- party). Bundles without baked icons keep the shared-icon receipt.
    if type(presentation.admitShowcaseIcons) == "function" then
      local iconsAdmitted, iconsFailure = presentation:admitShowcaseIcons(status ~= nil and status.party or {}, {
        cacheFs = runtime.cacheFs,
        graphics = love ~= nil and love.graphics or nil,
        monCatalog = runtime.monCatalog,
      })
      if iconsFailure ~= nil then
        return false, iconsFailure
      end
      if not iconsAdmitted then
        return false, nil
      end
    end
    if type(presentation.noteIconsAdmitted) == "function" then
      presentation:noteIconsAdmitted()
    end
  end
  -- Admit the showcase's front portraits only: the viewer draws the
  -- selected front and never draws backs or silhouettes, so demanding
  -- backs would pin unneeded pages across 30 history records. Fronts for
  -- the whole open party warm together so cursor movement never stalls;
  -- history mons carry otId (not origin) and may omit form/personality.
  do
    local status = child:status()
    local party = status ~= nil and status.party or nil
    local portraitParty = {}
    if type(party) == "table" then
      for _, mon in ipairs(party) do
        if type(mon) == "table" and type(mon.species) == "string" then
          portraitParty[#portraitParty + 1] = {
            species = mon.species,
            form = tonumber(mon.form) or 0,
            personality = tonumber(mon.personality) or 0,
            origin = { trainerId = tonumber(mon.otId) or 0 },
          }
        end
      end
    end
    if #portraitParty > 0 and type(presentation.admitPortraits) == "function" then
      -- Enroll all front pages through the one shared demand owner before
      -- waiting: a ready receipt authorizes byte uploads, and a ready
      -- receipt with missing bytes is terminal, never an endless pending.
      local HallOfFamePresentationShowcase = require("game.hgss.src.ending.HallOfFamePresentation")
      local frontSelectors = {}
      do
        local seen = {}
        for _, mon in ipairs(portraitParty) do
          local pair = HallOfFamePresentationShowcase.portraitSelectorsFor(mon, runtime.monCatalog)
          if pair ~= nil and not seen[pair.front] then
            seen[pair.front] = true
            frontSelectors[#frontSelectors + 1] = pair.front
          end
        end
      end
      if #frontSelectors > 0 then
        local allReady, demandFailure = self:_demandPortraitPages(frontSelectors)
        if demandFailure ~= nil then
          return false, demandFailure
        end
        if not allReady then
          return false, nil
        end
      end
      local admitted, admitFailure = presentation:admitPortraits({
        cacheFs = runtime.cacheFs,
        graphics = love ~= nil and love.graphics or nil,
        messageProvider = runtime.messageProvider,
        fontDef = runtime.fontDef,
        monCatalog = runtime.monCatalog,
      }, portraitParty)
      if admitFailure ~= nil then
        return false, admitFailure
      end
      if not admitted then
        return false, "Showcase portrait page is ready but its bytes are missing"
      end
      if type(presentation.notePortraitsAdmitted) == "function" then
        presentation:notePortraitsAdmitted()
      end
    else
      if type(presentation.notePortraitsAdmitted) == "function" then
        presentation:notePortraitsAdmitted()
      end
    end
  end
  return true, nil
end

-- Admits the League ending's registration party icons through the shared mon
-- icon provider. Icons are required draw resources for the mandatory story
-- sequence: a cold icon page holds its phase like cold images/text, and a
-- terminal icon demand fails instead of drawing tolerantly.
---@return boolean ready
---@return string? failure
function FieldState:_prepareLeagueEndingIcons()
  local runtime = assert(self.runtime, "League ending icon preparation needs its runtime")
  local resources = assert(self.presentationResources, "League ending icon preparation needs its resources")
  local icons = resources.monIconProvider
  local catalog = runtime.monCatalog
  local monService = runtime.monService
  if icons == nil or catalog == nil or monService == nil then
    return false, nil
  end
  if type(icons.prepareKeys) ~= "function" or type(catalog.iconSelection) ~= "function" then
    return false, nil
  end
  local keys = {}
  local countOk, count = pcall(monService.partyCount, monService)
  if not countOk or type(count) ~= "number" then
    return false, nil
  end
  for slot0 = 0, count - 1 do
    local monOk, mon = pcall(monService.partyMon, monService, slot0)
    if monOk and type(mon) == "table" and mon.isEgg ~= true and type(mon.species) == "string" then
      local ok, key = pcall(catalog.iconSelection, catalog, mon)
      if ok and type(key) == "string" and key ~= "" then
        keys[#keys + 1] = key
      end
    end
  end
  if #keys == 0 then
    return true, nil
  end
  local ok, ready, failure = pcall(icons.prepareKeys, icons, keys)
  if not ok then
    return false, "League ending icons failed: " .. tostring(ready)
  end
  if ready then
    return true, nil
  end
  return false, failure
end

-- Cached portrait manifest behind ending demands: loaded once per field
-- lifetime instead of on every fixed-tick admission, so the update holds
-- its receipt without filesystem churn. A missing cache stays pending;
-- a malformed manifest attributes terminally.
--
-- The ending portrait-manifest projection this state reads: the full
-- generated manifest carries pages and personalizations, but the demand
-- path resolves only each selector's page identity.
---@class FieldState.EndingPortraitEntry
---@field pageId integer zero-based portrait atlas page the selector resolves to

---@class FieldState.EndingPortraitManifest
---@field entries table<string, FieldState.EndingPortraitEntry> portrait entries by canonical selector
---@return FieldState.EndingPortraitManifest? manifest, nil while pending
---@return string? failure terminal failure, nil while pending
function FieldState:_endingPortraitManifest()
  if self._endingPortraitManifestCache ~= nil then
    return self._endingPortraitManifestCache, nil
  end
  local runtime = assert(self.runtime, "ending portrait manifest needs its runtime")
  local ok, manifest =
    pcall(runtime.cacheFs.loadLua, runtime.cacheFs, require("libs.assets.src.MonCache").portraitManifestPath())
  if not ok then
    -- The manifest is immutable build output with no runtime producer: an
    -- unreadable artifact can never become ready by waiting.
    return nil, "League ending portrait manifest is unreadable"
  end
  if type(manifest) ~= "table" or type(manifest.entries) ~= "table" then
    return nil, "League ending portrait manifest is malformed"
  end
  self._endingPortraitManifestCache = manifest
  return manifest, nil
end

-- Enrolls every required portrait page through the shared provisioner
-- before waiting: one owner for selector resolution, deduplicated page
-- enrollment and terminal receipt checking. Never returns early on a
-- single pending page; independent pages enroll together so one cold page
-- never serializes the rest. Receipt readiness is authoritative: the
-- caller must not read/upload pending pages.
---@param selectors string[] portrait selectors to demand
---@return boolean allReady true once every page receipt is ready
---@return string? failure terminal demand failure, nil while pending/ready
function FieldState:_demandPortraitPages(selectors)
  local runtime = assert(self.runtime, "portrait demand needs its runtime")
  local derived = runtime.derivedAssets
  if derived == nil or type(derived.requestMonPortraitPage) ~= "function" then
    return false, nil
  end
  local manifest, manifestFailure = self:_endingPortraitManifest()
  if manifestFailure ~= nil then
    return false, manifestFailure
  end
  if manifest == nil then
    return false, nil
  end
  local seenPages = {}
  local allReady = true
  for _, selector in ipairs(selectors) do
    local entry = manifest.entries[selector]
    if type(entry) ~= "table" then
      -- The manifest is already admitted and immutable: a missing selector
      -- can never become valid by waiting.
      return false, "League ending portrait manifest carries no page for " .. tostring(selector)
    end
    if type(entry.pageId) ~= "number" or entry.pageId % 1 ~= 0 or entry.pageId < 0 then
      return false, "League ending portrait page id is invalid for " .. tostring(selector)
    end
    local pageId = entry.pageId
    if not seenPages[pageId] then
      seenPages[pageId] = true
      local okDemand, ready, demandFailure = pcall(derived.requestMonPortraitPage, pageId, "required")
      if not okDemand then
        return false, "League ending portrait demand failed: " .. tostring(ready)
      end
      if demandFailure ~= nil then
        return false, tostring(demandFailure)
      end
      if ready ~= true then
        allReady = false
      end
    end
  end
  return allReady, nil
end

-- Admits the recorded party's own front/back portrait pages through the
-- shared mon portrait provider. Selectors resolve through the same
-- gender/shiny projection draw uses; a missing provider, catalog, or page
-- stays pending while a malformed selector fails terminally.
---@param party table<string, unknown>[] live non-Egg party members by value
---@return boolean ready
---@return string? failure
function FieldState:_prepareLeagueEndingPortraits(party)
  local runtime = assert(self.runtime, "League ending portrait preparation needs its runtime")
  local leaguePresentation = assert(runtime.endingPresentation, "League ending needs its presentation")
  local catalog = runtime.monCatalog
  local monCatalog = catalog
  if monCatalog == nil then
    return false, nil
  end
  local HallOfFamePresentation = require("game.hgss.src.ending.HallOfFamePresentation")
  local selectors = {}
  local seen = {}
  for _, mon in ipairs(party) do
    if type(mon) == "table" and type(mon.species) == "string" then
      local pair = HallOfFamePresentation.portraitSelectorsFor(mon, monCatalog)
      if pair == nil then
        return false, "League ending portrait needs its selector: " .. tostring(mon.species)
      end
      for _, selector in ipairs({ pair.front, pair.back }) do
        if not seen[selector] then
          seen[selector] = true
          selectors[#selectors + 1] = selector
        end
      end
    end
  end
  if #selectors == 0 then
    return true, nil
  end
  -- The provisioner owns compilation; admission below only uploads ready
  -- bytes. Receipt readiness is authoritative: pending pages hold without
  -- attempting uploads, so readable bytes never substitute for the receipt.
  local allReady, demandFailure = self:_demandPortraitPages(selectors)
  if demandFailure ~= nil then
    return false, demandFailure
  end
  if not allReady then
    return false, nil
  end
  local admitted, failure = leaguePresentation:admitPortraits({
    cacheFs = runtime.cacheFs,
    graphics = love ~= nil and love.graphics or nil,
    messageProvider = runtime.messageProvider,
    fontDef = runtime.fontDef,
    monCatalog = runtime.monCatalog,
  }, party)
  if failure ~= nil then
    return false, failure
  end
  if admitted == true then
    return true, nil
  end
  -- The provisioner reported every page ready yet bytes are still missing:
  -- the page is terminally unavailable, not indefinitely pending.
  return false, "League ending portrait page is ready but its bytes are missing"
end

-- Warms the registration reveal's text outside draw: the memo landmark
-- maps, every member's header/detail lines with real names and landmarks,
-- and the whole-party windows with the live player identity and clock.
---@param party table<string, unknown>[] live non-Egg party members by value
---@return boolean ready
---@return string? failure terminal admission failure, nil while pending
function FieldState:_prepareLeagueEndingDetails(party)
  local runtime = assert(self.runtime, "League ending detail preparation needs its runtime")
  local leaguePresentation = assert(runtime.endingPresentation, "League ending needs its presentation")
  local admitResources = {
    cacheFs = runtime.cacheFs,
    graphics = love ~= nil and love.graphics or nil,
    messageProvider = runtime.messageProvider,
    monCatalog = runtime.monCatalog,
    fontDef = runtime.fontDef,
  }
  local _, memoFailure = leaguePresentation:admitMemoMaps(runtime.cacheFs)
  if memoFailure ~= nil then
    return false, memoFailure
  end
  local memo = leaguePresentation:memoMaps()
  if memo == nil then
    return false, nil
  end
  local playerName = ""
  local trainerId = 0
  local profile = type(runtime.playerData) == "table" and runtime.playerData.profile or nil
  if type(profile) == "table" then
    if type(profile.name) == "string" then
      playerName = profile.name
    end
    if type(profile.trainerId) == "number" then
      trainerId = profile.trainerId
    end
  end
  for _, mon in ipairs(party) do
    if type(mon) == "table" and type(mon.species) == "string" then
      local admitted, failure = leaguePresentation:admitRegistrationDetail(mon, admitResources, memo, {
        name = playerName,
        trainerId = trainerId,
      })
      if failure ~= nil then
        return false, failure
      end
      if not admitted then
        return false, nil
      end
    end
  end
  local hours, minutes = 0, 0
  if runtime.playTime ~= nil and type(runtime.playTime.seconds) == "function" then
    local okSeconds, seconds = pcall(runtime.playTime.seconds, runtime.playTime)
    if okSeconds and type(seconds) == "number" then
      hours = math.floor(seconds / 3600)
      minutes = math.floor(seconds % 3600 / 60)
    end
  end
  local wholeAdmitted, wholeFailure =
    leaguePresentation:admitWholePartyLines(playerName, trainerId, hours, minutes, admitResources)
  if wholeFailure ~= nil then
    return false, wholeFailure
  end
  if not wholeAdmitted then
    return false, nil
  end
  return true, nil
end

-- Advances the open starter chooser's presentation preparation by one
-- resource step. The semantic app opening is the only start: idle choosers
-- and prepared choosers do nothing here.
function FieldState:_advanceStarterPreparation()
  local runtime = assert(self.runtime, "field runtime is unavailable")
  local starter = runtime.starterChoice
  if starter == nil or type(starter.isActive) ~= "function" or not starter:isActive() then
    return
  end
  if type(starter.isPresentationReady) ~= "function" or starter:isPresentationReady() then
    return
  end
  if type(starter.advancePresentationPreparation) ~= "function" then
    return
  end
  local resources = assert(self.presentationResources, "field presentation resources are unavailable")
  local fieldRenderer = assert(resources.renderer, "field renderer is unavailable")
  starter:advancePresentationPreparation({
    assetPreparation = runtime.assetPreparation,
    decoded = runtime.decoded,
    imageAssets = runtime.imageAssets,
    gxRenderer = assert(fieldRenderer.gxRenderer, "field graphics backend is unavailable"),
    derivedAssets = runtime.derivedAssets,
  }, 1)
end

-- Whether starter-directed input must be suppressed: the chooser is open
-- but its surface is not drawable yet, so invisible UI state cannot change.
---@return boolean
function FieldState:_starterPresentationHolding()
  local runtime = self.runtime
  local starter = runtime and runtime.starterChoice
  if starter == nil or type(starter.isActive) ~= "function" or not starter:isActive() then
    return false
  end
  if type(starter.isPresentationReady) ~= "function" then
    return false
  end
  return not starter:isPresentationReady()
end

-- Read-only field gate composition: the live active battle scene first,
-- then the live warp transition, then the held starter admission, then post-
-- transition actor admission. Simultaneous gates resolve to one reason in
-- that precedence; ready animation, intentional fades, and modals never
-- count. Never requests or polls an asset: only live owner facts.
---@return string? category or nil
---@return string? static context or nil
function FieldState:performanceWait()
  local envelope = self.battleEnvelope
  if envelope ~= nil and type(envelope.performanceWait) == "function" then
    local battleCategory, battleLabel = envelope:performanceWait()
    if battleCategory ~= nil then
      return battleCategory, battleLabel
    end
  end
  local runtime = self.runtime
  local transition = runtime ~= nil and runtime.transition or nil
  if transition ~= nil and type(transition.performanceWait) == "function" then
    local warpCategory, warpLabel = transition:performanceWait()
    if warpCategory ~= nil then
      return warpCategory, warpLabel
    end
  end
  if self:_starterPresentationHolding() then
    return "assets", "Starter"
  end
  if self:_isGameplayVisualHold() and self._actorDesiredReady ~= true and self._entryFade == nil then
    return "preparation", "Field visuals"
  end
  return nil, nil
end

-- Suspends modal UI semantics while the open starter chooser is still
-- preparing its hidden presentation, then restarts the visible repeat window
-- once it is drawable. Suspension clears semantic edges through the input
-- owner; physical releases and stick-neutral samples keep reaching the input
-- owner through the release callbacks below, and an inactive snapshot stays
-- event-free until readiness resumes the modal lifetime.
function FieldState:_syncStarterPresentationInput()
  if self:_starterPresentationHolding() then
    if not self._starterUiSuspended then
      local runtime = assert(self.runtime, "field runtime is unavailable")
      assert(runtime.input, "field input is unavailable"):clearUi()
      self._starterUiSuspended = true
    end
    return
  end
  if not self._starterUiSuspended then
    return
  end
  self._starterUiSuspended = false
  local runtime = assert(self.runtime, "field runtime is unavailable")
  local starter = runtime.starterChoice
  if starter == nil or type(starter.isActive) ~= "function" or not starter:isActive() then
    return
  end
  local input = assert(runtime.input, "field input is unavailable")
  local session = assert(runtime.session, "field session is unavailable")
  input:beginUi(session.tick)
end

-- Advances the one-shot covered-entry reveal on the source-frame cadence,
-- never per host-render frame. Simulation timing is untouched; excess time
-- beyond the catch-up budget is discarded like the field fixed tick.
function FieldState:_advanceEntryCover(dt)
  local fade, steps = self._entryFade, 0
  if fade == nil then
    return
  end
  self._entryAccumulator = self._entryAccumulator + dt
  while self._entryAccumulator + ENTRY_EPSILON >= ENTRY_SOURCE_FRAME and steps < ENTRY_MAX_CATCH_UP do
    self._entryAccumulator = self._entryAccumulator - ENTRY_SOURCE_FRAME
    steps = steps + 1
    fade:updateSourceFrame()
    if fade:status().completed then
      break
    end
  end
  if self._entryAccumulator + ENTRY_EPSILON >= ENTRY_SOURCE_FRAME then
    local discarded = math.floor((self._entryAccumulator + ENTRY_EPSILON) / ENTRY_SOURCE_FRAME)
    self._entryAccumulator = self._entryAccumulator - discarded * ENTRY_SOURCE_FRAME
  end
  if fade:status().completed then
    self._entryFade = nil
    self._entryAccumulator = 0
  end
end

-- Whether the latest map entry was a seamless connection: the presented world
-- continues across the crossing, so nothing is held or re-admitted for it.
---@return boolean
function FieldState:_continuesWorld()
  local session = self.runtime ~= nil and self.runtime.session or nil
  return session ~= nil and session.mapEntryMode == "connection"
end

-- Whether the current world is a new map that cannot be revealed yet: the
-- map was never drawn successfully and either its actors have not entered
-- or its desired sprite set is not admitted. An already presented same map
-- keeps rendering during later pending revisions. A seamless connection
-- continues the presented world: its neighbor actors were held and admitted
-- before the crossing, so it is never held.
---@return boolean
function FieldState:_newWorldVisualHold()
  local runtime = self.runtime
  if runtime == nil then
    return false
  end
  local currentMap = runtime.runtimeMap
  if currentMap == nil then
    return false
  end
  if self._presentedRuntimeMap == currentMap then
    return false
  end
  if self:_continuesWorld() then
    return false
  end
  local session = runtime.session
  local stage = nil
  if session ~= nil then
    stage = session.mapEntryStage
  end
  if stage == "transition" or stage == "transition_running" or stage == "actors" then
    return true
  end
  return not self._actorDesiredReady
end

-- Whether ordinary gameplay input is suppressed behind the world cover: the
-- new world is held past actor entry, so invisible travel must not start.
-- On-transition stages and live scripted modals keep their input routing.
---@return boolean
function FieldState:_isGameplayVisualHold()
  if not self:_newWorldVisualHold() then
    return false
  end
  local runtime = self.runtime
  if runtime == nil then
    return false
  end
  if type(runtime.destinationWorldPresentable) == "function" then
    if not runtime:destinationWorldPresentable() then
      return false
    end
  else
    return false
  end
  local session = runtime.session
  local stage = nil
  if session ~= nil then
    stage = session.mapEntryStage
  end
  if stage == "transition" or stage == "transition_running" or stage == "actors" then
    return false
  end
  local dialogue = runtime.dialogue
  if dialogue ~= nil and type(dialogue.isModal) == "function" and dialogue:isModal() then
    return false
  end
  local yesNo = runtime.yesNoHost
  if yesNo ~= nil and type(yesNo.isModal) == "function" and yesNo:isModal() then
    return false
  end
  local signpost = runtime.signpost
  if signpost ~= nil and type(signpost.isModal) == "function" and signpost:isModal() then
    return false
  end
  return true
end

-- Single predicate for the covered-entry input gate: while the one-shot
-- reveal is active, new gameplay presses are ignored. A held new world past
-- actor entry extends the same gate without blocking scripted modals.
function FieldState:_entryCoverActive()
  if self._entryFade ~= nil then
    return true
  end
  return self:_isGameplayVisualHold()
end

-- Drops stale held gameplay input once when the visual hold engages, so the
-- player cannot drift invisibly behind the cover. Modal lifetimes survive:
-- the clear preserves the modal channel and later modal presses flow.
function FieldState:_updateGameplayHold()
  local engaged = self:_isGameplayVisualHold()
  if engaged and not self._gameplayHoldEngaged then
    local runtime = self.runtime
    local input = runtime ~= nil and runtime.input or nil
    if input ~= nil then
      if type(input.clearAll) == "function" then
        input:clearAll()
      elseif type(input.clearEdges) == "function" then
        input:clearEdges()
      end
    end
  end
  self._gameplayHoldEngaged = engaged
end

-- Every actor the frame draws: the ROM-derived player billboard first, then the
-- object actors the manager considers present. Records stay presentation-neutral;
-- FieldActorDraw turns them into world draw items against the resident visuals.
-- The actor presentation records the emote renderer reads, plus source marks
-- attached to the fishing target and active field-move actor.
---@return table[]
function FieldState:_emoteRecords()
  local records = assert(self.actorPresentation):records()
  local notice = self.runtime.fishingHost:notice()
  local cue = self.runtime.scripts and self.runtime.scripts.fieldMoveCue
  local moveMark = cue and cue:emotePresentation() or nil
  if notice == nil and moveMark == nil then
    return records
  end
  local combined = self._emoteRecordScratch
  for index = #combined, 1, -1 do
    combined[index] = nil
  end
  for index, record in ipairs(records) do
    combined[index] = record
  end
  if notice ~= nil then
    local subjectId = FieldPlayerVisual.ACTOR_ID --[[@as string?]]
    if notice.onFollower then
      subjectId = self.runtime.followingMon:partnerActorId()
    end
    for _, record in ipairs(records) do
      if record.actorId == subjectId then
        combined[#combined + 1] = {
          actorId = record.actorId .. ":fishing_mark",
          world = record.world,
          activeEmoteKind = "exclamation",
          activeEmoteTick = notice.tick,
        }
        break
      end
    end
  end
  if moveMark ~= nil then
    local found = false
    for _, record in ipairs(records) do
      if record.actorId == moveMark.actorId then
        combined[#combined + 1] = {
          actorId = record.actorId .. ":field_move_mark",
          world = record.world,
          activeEmoteKind = moveMark.kind,
          activeEmoteTick = moveMark.tick,
        }
        found = true
        break
      end
    end
    assert(found, "field-move emote subject must be present in the current actor draw set")
  end
  return combined
end

function FieldState:_actorDraws(alpha)
  return assert(self.actorPresentation, "field actor presentation is unavailable"):drawItems(alpha)
end

-- The surf attachment follows the player's interpolated render position, so
-- it is drawn only when the avatar owner reports an active surf, using the
-- same fixed-tick phase the session steps and the live attachment offset.
---@param alpha number
---@return table[]
function FieldState:_surfDrawItems(alpha)
  local resources = assert(self.presentationResources, "field presentation resources are unavailable")
  local renderer = resources.fieldSurfRenderer
  if renderer == nil then
    return NO_DRAWS
  end
  local runtime = assert(self.runtime, "field runtime is unavailable")
  local avatar = runtime.playerAvatar
  if avatar == nil then
    return NO_DRAWS
  end
  local presentation = avatar:presentationStateInto(self._surfPresentation)
  if not presentation.surf.active then
    return NO_DRAWS
  end
  local anchor = runtime.player:renderPositionInto(self._surfAnchor, alpha)
  local surfPresentation = assert(resources.surfPresentation, "surf presentation is unavailable")
  local yaw = assert(surfPresentation.yawDegrees[runtime.player.facing], "surf presentation is missing facing yaw")
  local mountPosition = presentation.surf.mountPosition or anchor
  return renderer:drawItems({
    visible = true,
    position = {
      x = mountPosition.x,
      y = mountPosition.y + presentation.surf.attachmentOffsetY,
      z = mountPosition.z,
    },
    rotationDegrees = yaw,
    scale = 1,
    fieldEffect = "surf_attachment",
  })
end

-- Refresh the persistent ordered scene parts: the session-owned physical
-- window when outdoor cells are active, otherwise the full logical scene,
-- then actors and transient effects. Logical scene geometry is retained for
-- environment and discontinuous maps but is never drawn alongside cells.
function FieldState:_worldParts(alpha)
  local resources = assert(self.presentationResources, "field presentation resources are unavailable")
  local runtimeMap = self.runtime.runtimeMap
  local worldParts = self.worldParts
  local sceneRuntime = runtimeMap.sceneRuntime
  if runtimeMap.coverage then
    worldParts[1] = runtimeMap.coverage:worldParts()
    worldParts[2] = NO_DRAWS
    worldParts[3] = NO_DRAWS
    worldParts[4] = NO_DRAWS
  else
    sceneRuntime = assert(sceneRuntime, "field scene presentation is unavailable")
    worldParts[1] = sceneRuntime.mapDraws
    worldParts[2] = sceneRuntime.staticBuildingDraws
    worldParts[3] = sceneRuntime.animatedBuildingDraws
    worldParts[4] = runtimeMap.neighborRuntime and runtimeMap.neighborRuntime.draws or NO_DRAWS
  end
  local indicator = assert(self.runtime.fieldEntranceIndicator, "field entrance indicator is unavailable")
  worldParts[5] = resources.fieldEntranceIndicatorRenderer:drawItems(indicator:status())
  local actorItems = self:_actorDraws(alpha)
  local worldActorItems = self.worldActorItems
  local spriteItems = self.spriteItems
  for index = #worldActorItems, 1, -1 do
    worldActorItems[index] = nil
  end
  for index = #spriteItems, 1, -1 do
    spriteItems[index] = nil
  end
  -- _actorDraws (above) refreshed the actor presentation records with this frame's
  -- presentation-neutral records, which is the only place activeEmoteKind
  -- survives; FieldActorDraw's rendered items do not carry it. A movement
  -- emote composites in the same presentation sprite layer as the acting
  -- actor's own billboard (matching the retail ROM's shared depth-biased
  -- billboard and field-effect render pass): the bounded-
  -- resolution world queue resolves first and the sprite layer composites
  -- unconditionally on top of it, so an emote left in the world queue could
  -- never win visibility against the actor it floats above.
  local emoteItems = resources.fieldEmoteRenderer:drawItems(self:_emoteRecords())
  for _, item in ipairs(actorItems) do
    if item.billboardProjection == true then
      spriteItems[#spriteItems + 1] = item
    else
      worldActorItems[#worldActorItems + 1] = item
    end
  end
  for _, item in ipairs(emoteItems) do
    if item.billboardProjection == true then
      spriteItems[#spriteItems + 1] = item
    else
      worldActorItems[#worldActorItems + 1] = item
    end
  end
  worldParts[6] = worldActorItems
  for _, item in ipairs(self:_surfDrawItems(alpha)) do
    worldActorItems[#worldActorItems + 1] = item
  end
  worldParts[7] = NO_DRAWS
  local terrain = self.runtime.fieldTerrainEffectController
  local terrainRenderer = resources.fieldTerrainEffectRenderer
  local terrainItems = self._terrainItems
  if terrainItems == nil then
    terrainItems = {}
    self._terrainItems = terrainItems
  end
  worldParts[8] = terrainRenderer and terrainRenderer:drawItems(terrain:status(), self.runtime.runtimeMap, terrainItems)
    or NO_DRAWS
  local transition = self.runtime.followingMonTransition
  local transitionRenderer = resources.followingMonTransitionRenderer
  local transitionItems = self._transitionItems
  if transitionItems == nil then
    transitionItems = {}
    self._transitionItems = transitionItems
  end
  worldParts[9] = (transition and transitionRenderer)
      and transitionRenderer:drawItems(transition:status(), self.runtime.runtimeMap, transitionItems)
    or NO_DRAWS
  worldParts[10] = sceneRuntime and sceneRuntime.runtimePropDraws or NO_DRAWS
  local healFlow = self.runtime.pokemonCenterHeal
  local healRenderer = resources.pokemonCenterHealRenderer
  worldParts[11] = (healFlow and healRenderer) and healRenderer:drawItems(healFlow:status()) or NO_DRAWS
  local celebiScene = self.runtime.celebiTimeTravelScene
  local celebiStatus = celebiScene and celebiScene:status() or nil
  if celebiStatus and celebiStatus.active and celebiStatus.modelVisible then
    if self._celebiRenderer == nil then
      self._celebiRenderer = CelebiTimeTravelRenderer.new(self.runtime.cacheFs, self.runtime.imageAssets)
    end
    worldParts[12] = self._celebiRenderer:drawItems(celebiStatus)
  else
    if self._celebiRenderer ~= nil then
      self._celebiRenderer:dispose()
      self._celebiRenderer = nil
    end
    worldParts[12] = NO_DRAWS
  end
  local hoOhScene = self.runtime.hoOhAppearanceScene
  local hoOhStatus = hoOhScene and hoOhScene:status() or nil
  if hoOhStatus and hoOhStatus["active"] == true then
    self._hoOhBackdropRuntimeMap = self.runtime.runtimeMap
  elseif
    hoOhStatus
    and hoOhStatus["backdropRetained"] == true
    and self._hoOhBackdropRuntimeMap ~= nil
    and self._hoOhBackdropRuntimeMap ~= self.runtime.runtimeMap
  then
    assert(hoOhScene):retireBackdrop()
    self._hoOhBackdropRuntimeMap = nil
    hoOhStatus = assert(hoOhScene):status()
  end
  if hoOhStatus and hoOhStatus["backdropRetained"] and self.runtime.screenFade:isOpaque() then
    assert(hoOhScene):retireBackdrop()
    self._hoOhBackdropRuntimeMap = nil
    hoOhStatus = assert(hoOhScene):status()
  end
  if hoOhStatus and hoOhStatus["active"] == true then
    if self._hoOhAppearanceRenderer == nil then
      self._hoOhAppearanceRenderer = HoOhAppearanceRenderer.new(self.runtime.cacheFs, self.runtime.imageAssets)
    end
    local versionId = assert(hoOhStatus["versionId"], "active legend appearance carries its game version")
    worldParts[13] = self._hoOhAppearanceRenderer:drawItems(hoOhStatus)
    worldParts[14] = self._hoOhAppearanceRenderer:backdropCopies(worldParts[1], versionId)
  elseif hoOhStatus and hoOhStatus["backdropRetained"] == true then
    local versionId = self.runtime.versionId
    assert(self._hoOhAppearanceRenderer):endScene()
    worldParts[13] = NO_DRAWS
    worldParts[14] = assert(self._hoOhAppearanceRenderer):backdropCopies(worldParts[1], versionId)
  else
    if self._hoOhAppearanceRenderer ~= nil then
      self._hoOhAppearanceRenderer:endScene()
    end
    worldParts[13] = NO_DRAWS
    worldParts[14] = NO_DRAWS
  end
  -- The Whirl Islands eye glimmer and Lugia cinematic draw beside the Bell
  -- Tower models: the dance reuses the bell scene while the reveal adds
  -- its own effect layer.
  if
    hoOhStatus
    and hoOhStatus["active"] == true
    and (hoOhStatus["eyeGlimmerFrame"] ~= nil or hoOhStatus["cinematicShot"] == "lugia")
  then
    if self._lugiaAppearanceRenderer == nil then
      self._lugiaAppearanceRenderer = LugiaAppearanceRenderer.new(self.runtime.cacheFs, self.runtime.imageAssets)
    end
    worldParts[15] = self._lugiaAppearanceRenderer:drawItems(hoOhStatus)
  else
    if self._lugiaAppearanceRenderer ~= nil then
      self._lugiaAppearanceRenderer:release()
    end
    worldParts[15] = NO_DRAWS
  end
  -- The gym mechanisms' runtime-loaded source props draw from the mechanism's
  -- own per-tick snapshot; the renderer only applies the transforms it carries.
  local mechanismRenderer = resources.gymMechanismRenderer
  local mechanism = self.runtime.gymMechanism
  worldParts[16] = (mechanismRenderer and mechanism) and mechanismRenderer:drawItems(mechanism:presentation())
    or NO_DRAWS
  -- The Rocket hideout's trap model draws from the effect owner's own snapshot
  -- the same way: the effect owns the anchor and the clip clock, the renderer
  -- only applies the transform and the source clips.
  local rocketEffects = self.runtime.rocketHideoutEffects
  worldParts[17] = (mechanismRenderer and rocketEffects) and mechanismRenderer:drawItems(rocketEffects:presentation())
    or NO_DRAWS
  -- The legendary-story scenes publish their own per-tick snapshot: the
  -- presented source models draw through the world queue and the Arceus
  -- montage's prepared layers draw under this scene's own blend.
  local legendScene = self.runtime.legendEventScene
  worldParts[18] = (mechanismRenderer and legendScene) and mechanismRenderer:drawItems(legendScene:presentation())
    or NO_DRAWS
  -- The lighthouse beam draws from its effect owner's own snapshot the same
  -- way, at the lamp anchor the cinematic opened with.
  local lighthouse = self.runtime.lighthouseLightUp
  worldParts[19] = (mechanismRenderer and lighthouse) and mechanismRenderer:drawItems(lighthouse:presentation())
    or NO_DRAWS
  local cue = self.runtime.scripts and self.runtime.scripts.fieldMoveCue
  local moveRenderer = resources.fieldMoveEffectRenderer
  if cue ~= nil and moveRenderer ~= nil then
    self._fieldMoveItems = self._fieldMoveItems or {}
    worldParts[19] = moveRenderer:drawItems(cue:effectPresentations(), runtimeMap, self._fieldMoveItems)
  else
    worldParts[19] = NO_DRAWS
  end
  local darknessScale = runtimeMap.flashDarknessScale
  local darknessRenderer = resources.flashDarknessRenderer
  if darknessScale ~= nil and darknessRenderer ~= nil then
    local playerPosition = self.runtime.player:renderPositionInto(self._flashDarknessPlayerPosition or {}, alpha)
    self._flashDarknessPlayerPosition = playerPosition
    local darknessOffset = runtimeMap.flashDarknessCameraOffset
    if darknessOffset == nil then
      local eye = self.runtime.camera.eye
      darknessOffset = {
        x = (eye.x - playerPosition.x) / 3,
        y = (eye.y - playerPosition.y) / 3,
        z = (eye.z - playerPosition.z) / 3,
      }
      runtimeMap.flashDarknessCameraOffset = darknessOffset
    end
    worldParts[20] = darknessRenderer:drawItems({
      visible = true,
      position = {
        x = playerPosition.x + darknessOffset.x,
        y = playerPosition.y + darknessOffset.y,
        z = playerPosition.z + darknessOffset.z,
      },
      rotationDegrees = 0,
      scale = darknessScale,
      fieldEffect = "flash_darkness",
    })
  else
    worldParts[20] = NO_DRAWS
  end
  return worldParts
end

-- Captures the current native field planes after a transition source tick
-- changed camera or plane state. This path prepares the transition input
-- without drawing or advancing the ordinary field composition. A spare
-- launch-owned slot reuses its compatible surfaces in place; nil keeps the
-- standalone one-shot path.
---@param slot table<string, unknown>? reusable launch-owned capture record or nil
---@return FieldRenderer.Capture independent capture surfaces owned by the caller
function FieldState:_captureTransitionLayers(slot)
  local runtime = assert(self.runtime, "field transition capture requires its runtime")
  local resources = assert(self.presentationResources, "field transition capture requires presentation resources")
  local runtimeMap = assert(runtime.runtimeMap, "field transition capture requires its runtime map")
  local renderer = runtimeMap.flashDarknessScale ~= nil and resources.flashFogRenderer or resources.renderer
  renderer = assert(renderer, "field transition capture requires its active compositor")
  local alpha = runtime.session:renderAlpha()
  return renderer:captureTransitionLayers(
    assert(
      runtime.runtimeMap and runtime.runtimeMap.renderEnvironment,
      "transition capture requires the active field environment"
    ),
    assert(runtime.camera, "transition capture requires the active field camera"),
    self:_worldParts(alpha),
    self.spriteItems,
    assert(runtime.viewport, "transition capture requires the active field viewport"),
    alpha,
    assert(runtime.fieldPixelScale, "transition capture requires its pixel scale"):resolvedScale(),
    slot
  )
end

-- Whether the encounter compositor provably covers the ordinary field
-- world this frame: the current map already presented, so this is never
-- the first destination draw, and the envelope's effect frame writes the
-- entire viewport with an opaque replace composite and no wipe. Backdrop,
-- UI, and acknowledgement of actual draws are unaffected.
---@return boolean true only when the ordinary renderer draw is demonstrably hidden
function FieldState:_envelopeReplacesFieldWorld()
  if self._presentedRuntimeMap ~= self.runtime.runtimeMap then
    return false
  end
  local envelope = self.battleEnvelope
  if envelope == nil or type(envelope.replacesFieldWorld) ~= "function" then
    return false
  end
  return envelope:replacesFieldWorld()
end

-- The structural presentation-geometry signature: the window dimensions plus
-- every surface identity, role, and safe rectangle. A safe-area change with
-- the same window dimensions must recompute the placement, and a change
-- must not be reported while nothing structural moved (so an active Start
-- Menu pointer capture is not cancelled unnecessarily).
---@param width integer
---@param height integer
---@param topology ScreenTopology
---@return string
function FieldState:_geometrySignature(width, height, topology)
  local parts = { tostring(width), tostring(height) }
  for _, surface in ipairs(topology.surfaces) do
    local safe = surface.safeRect or surface.rect
    parts[#parts + 1] = string.format(
      "|%s:%s:%s:%d:%d:%d:%d:%d:%d:%d:%d",
      tostring(surface.id),
      tostring(surface.role),
      tostring(surface.touch),
      surface.rect.x,
      surface.rect.y,
      surface.rect.width,
      surface.rect.height,
      safe.x,
      safe.y,
      safe.width,
      safe.height
    )
    for _, region in ipairs(surface.occupiedRegions) do
      parts[#parts + 1] = string.format("|occupied:%d:%d:%d:%d", region.x, region.y, region.width, region.height)
    end
  end
  return table.concat(parts)
end

function FieldState:_recordGeometrySignature(width, height, topology)
  self._lastGeometrySignature = self:_geometrySignature(width, height, topology)
  self._lastCommittedUiScaling = FieldState._committedUiScaling(self.runtime)
end

-- The committed installation-wide menu scaling behind the live
-- presentation, or nil when the runtime carries no device port. Memory
-- only, never disk: a successful Options Confirm publishes a new table
-- while Cancel and failed publication leave the committed record alone.
---@param runtime table<string, unknown>?
---@return string?
function FieldState._committedUiScaling(runtime)
  if type(runtime) ~= "table" then
    return nil
  end
  local port = runtime.devicePreferences
  if port == nil then
    return nil
  end
  assert(type(port) == "table" and type(port.current) == "function", "field device port requires a current snapshot")
  local committed = port.current()
  if type(committed) ~= "table" then
    return nil
  end
  if committed.uiScaling == "integer" or committed.uiScaling == "fit" or committed.uiScaling == "auto" then
    return committed.uiScaling
  end
  return nil
end

-- Whether the committed menu scaling moved since the last geometry sync.
-- A changed commit needs a fresh measurement and plan invalidation
-- before the next input or paint, even with an unchanged host size.
---@return boolean
function FieldState:_committedScalingChanged()
  local live = FieldState._committedUiScaling(self.runtime)
  -- Headless runtimes without a device port never trigger a scaling sync.
  if live == nil and self._lastCommittedUiScaling == nil then
    return false
  end
  return live ~= self._lastCommittedUiScaling
end

---@param width integer
---@param height integer
---@param topology ScreenTopology
function FieldState:_publishPresentationGeometry(width, height, topology)
  self.runtime:resizePresentation(width, height, topology)
  self:_cancelHudCaptures()
  local applicationHost = self.runtime.applicationHost
  if applicationHost ~= nil and type(applicationHost.cancelPointerCapture) == "function" then
    applicationHost:cancelPointerCapture()
  end
  self:_recordGeometrySignature(width, height, topology)
end

-- Republishes presentation geometry when the committed menu scaling moved
-- since the last sync, even with an unchanged host size. Returns true when
-- a fresh measurement was published. No disk I/O: the committed record is
-- read from memory and the previous measurement stays live when nothing
-- moved.
---@return boolean refreshed
function FieldState:_refreshPresentationForCommittedScaling()
  if not self:_committedScalingChanged() then
    return false
  end
  local width = self.runtime.viewport.width --[[@as integer]]
  local height = self.runtime.viewport.height --[[@as integer]]
  local provider = assert(self.topologyProvider, "field presentation needs its topology provider")
  local topology = provider(width, height)
  self:_publishPresentationGeometry(width, height, topology)
  return true
end

function FieldState:resize(width, height)
  local provider = assert(self.topologyProvider, "field presentation needs its topology provider")
  local topology = provider(width, height)
  self:_publishPresentationGeometry(width, height, topology)
  if self._celebiRenderer ~= nil then
    self._celebiRenderer:dispose()
    self._celebiRenderer = nil
  end
  if self._celebiBlur ~= nil then
    self._celebiBlur:release()
  end
  -- Atomic display changes cancel held pointer capture so a stale
  -- release can never activate after remeasure, in either owner.
  if self.battleEnvelope ~= nil then
    self.battleEnvelope:cancelPointerCapture()
  end
  local pcHost = self.runtime.pcApplicationHost
  if pcHost ~= nil then
    pcHost:cancelPointerCapture()
  end
  local easyChatHost = self.runtime.easyChatScriptHost
  if easyChatHost ~= nil then
    easyChatHost:cancelPointerCapture()
  end
  local safariCustomizerHost = self.runtime.safariAreaCustomizerScriptHost
  if safariCustomizerHost ~= nil then
    safariCustomizerHost:cancelPointerCapture()
  end
  local safariDecorationHost = self.runtime.safariDecorationScriptHost
  if safariDecorationHost ~= nil then
    safariDecorationHost:cancelPointerCapture()
  end
  local voltorbFlipHost = self.runtime.voltorbFlipScriptHost
  if voltorbFlipHost ~= nil then
    voltorbFlipHost:cancelPointerCapture()
  end
  local alphInscriptionHost = self.runtime.alphInscriptionHost
  if alphInscriptionHost ~= nil then
    alphInscriptionHost:cancelPointerCapture()
  end
  local photoCaptureHost = self.runtime.photoCaptureHost
  if photoCaptureHost ~= nil then
    photoCaptureHost:cancelPointerCapture()
  end
  local alphPuzzleHost = self.runtime.alphPuzzleHost
  if alphPuzzleHost ~= nil then
    alphPuzzleHost:cancelPointerCapture()
  end
  local unownReportHost = self.runtime.unownReportHost
  if unownReportHost ~= nil then
    unownReportHost:cancelPointerCapture()
  end
end

function FieldState:_drawFieldAttachedUi(resources, hostStatus, alpha)
  if hostStatus ~= nil and (hostStatus.menu or hostStatus.application) then
    return
  end
  local dialogueModal = self.runtime.dialogue:isModal()
  local yesNoHost = assert(self.runtime.yesNoHost, "field presentation needs its choice host")
  local liveYesNo = nil
  if yesNoHost:isModal() then
    liveYesNo = yesNoHost:presentation()
  end
  -- The contextual record comes from the shared runtime method so draw
  -- and fixed-tick pointer translation consume one status and geometry.
  -- The provider status is the cheap idle gate: the runtime presentation
  -- (which also reads the script dialogue host) runs only while a
  -- contextual choice is actually open.
  local contextChoice = nil
  if liveYesNo == nil then
    local provider = self.runtime.contextChoiceProvider
    if provider ~= nil and provider:status() ~= nil then
      contextChoice = self.runtime:contextChoicePresentation()
    end
  else
    local provider = self.runtime.contextChoiceProvider
    assert(
      provider == nil or not provider:isActive(),
      "field cannot present opcode-63 and contextual two-choice prompts at once"
    )
  end
  local yesNo, yesNoLayout = nil, nil
  if liveYesNo ~= nil then
    yesNo, yesNoLayout = liveYesNo.status, liveYesNo.layout
  elseif contextChoice ~= nil then
    yesNo = contextChoice
    yesNoLayout = yesNoHost:layoutFor(yesNo)
  end
  local signpostModal = self.runtime.signpost:isModal()
  local blackoutStatus = self.runtime.blackoutFlow and self.runtime.blackoutFlow:status() or nil
  local blackoutMessage = blackoutStatus ~= nil
    and (
      blackoutStatus.phase == "message_in"
      or blackoutStatus.phase == "message_wait"
      or blackoutStatus.phase == "message_out"
    )
  local moneyBox = self.runtime.moneyBox
  local moneyBoxVisible = moneyBox ~= nil and moneyBox:snapshot().visible
  local pointsBox = self.runtime.pointsBox
  local pointsBoxVisible = pointsBox ~= nil and pointsBox:snapshot().visible
  local savingsBox = self.runtime.savingsBox
  local savingsBoxVisible = savingsBox ~= nil and savingsBox:snapshot().visible
  if
    not (
      dialogueModal
      or yesNo
      or signpostModal
      or blackoutMessage
      or moneyBoxVisible
      or pointsBoxVisible
      or savingsBoxVisible
    )
  then
    return
  end
  local bounds = self.runtime.viewport.worldViewport
  if type(bounds) ~= "table" or type(bounds.width) ~= "number" or type(bounds.height) ~= "number" then
    bounds = self.runtime.viewport.referenceFrame
  end
  if type(bounds) ~= "table" or type(bounds.width) ~= "number" or type(bounds.height) ~= "number" then
    bounds = {
      x = 0,
      y = 0,
      width = assert(self.runtime.viewport.width),
      height = assert(self.runtime.viewport.height),
    }
  end
  if moneyBoxVisible then
    -- The source money window is field-attached presentation beneath the
    -- dialogue and choice layers; it never takes focus from them.
    self:_drawMoneyBox(resources)
  end
  if pointsBoxVisible then
    -- The points window is the same field-attached layer.
    self:_drawPointsBox(resources)
  end
  if savingsBoxVisible then
    -- The savings window is the same field-attached layer.
    self:_drawSavingsBox(resources)
  end
  if blackoutMessage and blackoutStatus ~= nil then
    FieldBlackoutRenderer.draw(blackoutStatus, assert(resources.windowRenderer), assert(resources.textRenderer), bounds)
  elseif dialogueModal then
    resources.dialogueRenderer:draw(self.runtime.dialogue, self:_dialoguePresentation(bounds))
  end
  if yesNo then
    resources.yesNoRenderer:draw(yesNo, yesNoLayout)
  end
  if signpostModal then
    local signpostPlacement = assert(
      self.runtime:fieldUiPlacement(bounds, NativeDisplay.WIDTH, NativeDisplay.HEIGHT, "bottom"),
      "signpost needs its resolved interface placement"
    )
    -- Host units carry the resolved placement scale directly: physical
    -- magnification lives in pixelScale, never floored into host units.
    -- A physically integer fit can still be fractional in host units.
    local signpostScale = assert(signpostPlacement.scale, "signpost placement carries its host scale")
    assert(signpostScale > 0, "signpost placement scale must be positive")
    local signpostRatio = 1
    local measurement = self.runtime.presentationDisplay
    if type(measurement) == "table" and type(measurement.pixelRatio) == "number" then
      signpostRatio = measurement.pixelRatio
    end
    resources.signpostRenderer:draw(self.runtime.signpost, self.runtime.viewport, alpha, signpostScale, signpostRatio)
  end
end

-- The source money box paints its own 10x4-tile window at the source tile
-- position on the main display. The second row is the balance captured by the
-- last show/update, so hiding the window clears it by itself without a
-- retained graphics handle.
---@param resources FieldPresentationResources
function FieldState:_drawMoneyBox(resources)
  local runtime = assert(self.runtime, "field presentation needs its runtime")
  local moneyBox = runtime.moneyBox
  if moneyBox == nil then
    return
  end
  local snapshot = moneyBox:snapshot()
  if not snapshot.visible then
    return
  end
  local windowRenderer = resources.windowRenderer
  local textRenderer = resources.textRenderer
  if windowRenderer == nil or textRenderer == nil then
    return
  end
  local tileX = assert(snapshot.tileX, "an open money box carries its source column")
  local tileY = assert(snapshot.tileY, "an open money box carries its source row")
  local label = assert(snapshot.label, "an open money box carries its label row")
  local valueText = assert(snapshot.valueText, "an open money box carries its value row")
  local viewport = assert(runtime.viewport, "field presentation needs its viewport")
  -- The money box shares the floor window's main-display placement, so its
  -- source tile coordinates land on the source field tiles at any scale.
  local placement = assert(
    runtime:fieldUiPlacement(
      assert(viewport.referenceFrame, "the money box draws in the canonical field frame"),
      NativeDisplay.WIDTH,
      NativeDisplay.HEIGHT
    ),
    "the money box needs its resolved interface placement"
  )
  local frameIndex = assert(resources.applicationFrameIndex, "field presentation owns no application frame index")
  local box = { x = tileX * 8, y = tileY * 8, width = FieldMoneyBox.WIDTH, height = FieldMoneyBox.HEIGHT }
  local valueWidth = textRenderer:textWidth(valueText) or 0
  local background = textRenderer:windowBackgroundColor()
  local lg = love.graphics
  LogicalSurface.draw(lg, placement, function()
    windowRenderer:drawWindow(box, frameIndex, background)
    textRenderer:drawText(label, box.x, box.y)
    textRenderer:drawText(valueText, box.x + FieldMoneyBox.WIDTH - valueWidth, box.y + FieldMoneyBox.MONEY_ROW_Y)
  end)
end

-- The points window paints its 10x2-tile content row inside the shared
-- symmetric application/menu frame at the native top-left corner: the frame
-- reserves its exterior insets outside the content box, so anchoring the
-- framed box at (0, 0) places the content at those insets. The one row is the
-- expanded message the last show/update captured, right-aligned inside the
-- frame (PointsBox_Update draws `80 - width`).
---@param resources FieldPresentationResources
function FieldState:_drawPointsBox(resources)
  local runtime = assert(self.runtime, "field presentation needs its runtime")
  local pointsBox = runtime.pointsBox
  if pointsBox == nil then
    return
  end
  local snapshot = pointsBox:snapshot()
  if not snapshot.visible then
    return
  end
  local windowRenderer = resources.windowRenderer
  local textRenderer = resources.textRenderer
  if windowRenderer == nil or textRenderer == nil then
    return
  end
  local text = assert(snapshot.text, "an open points window carries its value row")
  local viewport = assert(runtime.viewport, "field presentation needs its viewport")
  local placement = assert(
    runtime:fieldUiPlacement(
      assert(viewport.referenceFrame, "the points window draws in the canonical field frame"),
      NativeDisplay.WIDTH,
      NativeDisplay.HEIGHT
    ),
    "the points window needs its resolved interface placement"
  )
  local frameIndex = assert(resources.applicationFrameIndex, "field presentation owns no application frame index")
  local insets = ApplicationLayout.applicationFrameInsets()
  local box = {
    x = insets.left,
    y = insets.top,
    width = FieldPointsBox.WIDTH,
    height = FieldPointsBox.HEIGHT,
  }
  local textWidth = textRenderer:textWidth(text) or 0
  local background = textRenderer:windowBackgroundColor()
  local lg = love.graphics
  LogicalSurface.draw(lg, placement, function()
    lg.setColor(background[1], background[2], background[3], background[4] or 1)
    lg.rectangle("fill", box.x, box.y, box.width, box.height)
    windowRenderer:drawApplicationFrame(box, frameIndex)
    textRenderer:drawText(text, box.x + FieldPointsBox.WIDTH - textWidth, box.y)
  end)
end

-- The source savings window paints its own 16x8-tile frame at the source tile
-- position on the main display: a label and a right-aligned balance on each of
-- its two rows, both captured by the last show/update (SavingsBox_Update draws
-- each value at `128 - width`).
---@param resources FieldPresentationResources
function FieldState:_drawSavingsBox(resources)
  local runtime = assert(self.runtime, "field presentation needs its runtime")
  local savingsBox = runtime.savingsBox
  if savingsBox == nil then
    return
  end
  local snapshot = savingsBox:snapshot()
  if not snapshot.visible then
    return
  end
  local windowRenderer = resources.windowRenderer
  local textRenderer = resources.textRenderer
  if windowRenderer == nil or textRenderer == nil then
    return
  end
  local tileX = assert(snapshot.tileX, "an open savings window carries its source column")
  local tileY = assert(snapshot.tileY, "an open savings window carries its source row")
  local rows = assert(snapshot.rows, "an open savings window carries its two rows")
  local viewport = assert(runtime.viewport, "field presentation needs its viewport")
  local placement = assert(
    runtime:fieldUiPlacement(
      assert(viewport.referenceFrame, "the savings window draws in the canonical field frame"),
      NativeDisplay.WIDTH,
      NativeDisplay.HEIGHT
    ),
    "the savings window needs its resolved interface placement"
  )
  local frameIndex = assert(resources.applicationFrameIndex, "field presentation owns no application frame index")
  local FieldSavingsBox = require("game.hgss.src.field.FieldSavingsBox")
  local box = { x = tileX * 8, y = tileY * 8, width = FieldSavingsBox.WIDTH, height = FieldSavingsBox.HEIGHT }
  local background = textRenderer:windowBackgroundColor()
  local lg = love.graphics
  LogicalSurface.draw(lg, placement, function()
    windowRenderer:drawWindow(box, frameIndex, background)
    for _, row in ipairs(rows) do
      textRenderer:drawText(row.label, box.x, box.y + row.labelY)
      local textWidth = textRenderer:textWidth(row.text) or 0
      textRenderer:drawText(row.text, box.x + FieldSavingsBox.WIDTH - textWidth, box.y + row.y)
    end
  end)
end

-- The Mom bank keypad paints the source number-entry display on the lower
-- surface: the composited source layer, the entered digit glyphs, the underline
-- cursor, the pressed-key feedback and the three button labels. The images are
-- leased from the shared image owner for the transfer's lifetime and drawn
-- inside the auxiliary surface's own placement; a transfer whose presentation
-- is not loaded paints nothing.
---@param resources FieldPresentationResources
function FieldState:_drawBankKeypad(resources)
  local runtime = assert(self.runtime, "field presentation needs its runtime")
  local host = runtime.bankHost
  if host == nil or not host:isActive() then
    return
  end
  local presentation = host:presentation()
  if presentation == nil then
    return
  end
  local interface = presentation.interface --[[@as table<string, unknown>]]
  local plan = interface:plan(presentation.status)
  local pool = runtime.imageAssets
  local text = resources.textRenderer
  if pool == nil or text == nil then
    return
  end
  local placement = interface:placement("native")
  local measured = runtime.presentationDisplay
  local auxiliary = type(measured) == "table" and measured.auxiliary or nil
  local surface = { x = 0, y = 0, width = placement.width, height = placement.height }
  if type(auxiliary) == "table" and type(auxiliary.width) == "number" and auxiliary.width > 0 then
    local scale = math.max(
      1,
      math.min(math.floor(auxiliary.width / placement.width), math.floor(auxiliary.height / placement.height))
    )
    surface = {
      x = auxiliary.x + math.floor((auxiliary.width - placement.width * scale) / 2),
      y = auxiliary.y + math.floor((auxiliary.height - placement.height * scale) / 2),
      width = placement.width * scale,
      height = placement.height * scale,
    }
  end
  local BankInterface = require("game.hgss.src.bank.BankInterface")
  local leases = self._bankLeases
  if leases == nil then
    leases = {}
    self._bankLeases = leases
  end
  local function image(path)
    local lease = leases[path]
    if lease ~= nil then
      return lease.image
    end
    local token = pool:request(path, POKEGEAR_SAMPLER, "demand")
    local status = pool:poll(token)
    if status ~= "ready" then
      return nil
    end
    local acquired = pool:acquire(token)
    leases[path] = acquired
    return acquired.image
  end
  local lg = love.graphics
  local surfacePlacement = {
    frame = { x = surface.x, y = surface.y, width = surface.width, height = surface.height },
    scale = surface.width / placement.width,
    logicalWidth = placement.width,
    logicalHeight = placement.height,
    pixelRatio = 1,
  }
  LogicalSurface.draw(lg, surfacePlacement, function()
    BankInterface.draw(plan, image)
    for _, label in ipairs(plan.labels) do
      local width = text:textWidth(label.text) or 0
      text:drawText(
        label.text,
        label.rect.x + math.floor((label.rect.width - width) / 2),
        -- The three source windows are two tiles high; the label centers on
        -- that 16-pixel row.
        label.rect.y + math.floor((label.rect.height - 16) / 2)
      )
    end
  end)
end

-- Realizes companion plan images through the shared image owner: one
-- lease per generated path, retained for the field lifetime and
-- returned exactly once at disposal. The realized table carries the
-- leases themselves so companion renderers draw through the lease
-- sampler surface with zero new imports.
---@param nodes table<integer, unknown> plan content nodes to realize
---@return table<string, unknown> images by generated path
function FieldState:_realizeCompanionImages(nodes)
  local pool = assert(self.runtime.imageAssets, "companion drawing borrows the shared image owner")
  self._pokegearImages = self._pokegearImages or {}
  self._pokegearLeases = self._pokegearLeases or {}
  local images = self._pokegearImages --[[@as table<string, unknown>]]
  local leases = self._pokegearLeases --[[@as table<string, unknown>]]
  local function acquire(path)
    local token = pool:request(path, POKEGEAR_SAMPLER, "demand")
    local stalled = 0
    while true do
      local status, failure = pool:poll(token)
      if status == "ready" then
        local lease = pool:acquire(token)
        assert(lease.image, "shared borrows carry their resolved image")
        leases[path] = lease
        images[path] = lease
        return
      end
      if status == "failed" then
        error("missing generated Pokegear image " .. path .. ": " .. tostring(failure), 0)
      end
      assert(status == "pending", "companion preparation reports pending or ready")
      stalled = stalled + 1
      if stalled > 10000 then
        error("stalled generated Pokegear image " .. path, 0)
      end
      local timer = love and love.timer
      if timer ~= nil and timer.sleep ~= nil then
        timer.sleep(0.001)
      end
    end
  end
  local function realize(node)
    if type(node) == "table" then
      for _, value in pairs(node) do
        realize(value)
      end
    elseif type(node) == "string" and node:sub(-5) == ".g4im" and images[node] == nil then
      acquire(node)
    end
  end
  for _, node in ipairs(nodes) do
    realize(node)
  end
  return images
end

-- Draws the open companion application through the shared shell renderer:
-- the normal and scripted surfaces share this one draw owner, and the
-- status shape is validated before anything draws. Plan images realize
-- lazily from the generated asset paths on first draw and are retained
-- for the field lifetime; draw itself never parses ROM data. No game
-- logic lives here: input, ticks, and effects stay with the owners.
---@param resources FieldPresentationResources
---@param appStatus table<string, unknown> the shell status
function FieldState:_drawPokegearApplication(resources, appStatus)
  assert(type(appStatus) == "table", "the companion application publishes its status")
  -- An active word editor child draws through its own committed bundle
  -- first: the retained map card underneath stays parked and no gear
  -- texture realization, renderer, or application frame runs over it.
  if type(appStatus.easyChat) == "table" then
    resources:drawEasyChat(appStatus.easyChat)
    return
  end
  local plan = assert(appStatus.presentation, "the companion application publishes its plan")
  assert(type(plan) == "table", "the companion plan stays a record")
  assert(
    type(appStatus.tab) == "string" and type(appStatus.focus) == "string",
    "the companion view carries its card identities"
  )
  local graphics = assert(love and love.graphics, "companion drawing requires its host graphics namespace")
  local images = self:_realizeCompanionImages({ plan.content, plan.slots })
  local child = appStatus.child
  local childPresentation = type(child) == "table" and (child --[[@as table<string, unknown>]]).presentation or nil
  if type(childPresentation) == "table" then
    self:_realizeCompanionImages({
      (childPresentation --[[@as table<string, unknown>]]).content,
    })
  end
  -- Every other application draws through the shared presentation
  -- pipeline: the leaf render callback borrows resources, then the
  -- selected outer frame paints over it. The companion previously drew
  -- its shell directly and skipped the frame; route it through the same
  -- pipeline so it carries the frame all other apps have.
  local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
  ApplicationPresentation.draw(graphics, {
    graphics = graphics,
    images = images,
    textRenderer = resources.textRenderer,
    phoneNameTextRenderer = resources.phoneNameTextRenderer,
  }, appStatus, plan --[[@as table<string, unknown>]])
  local frames = plan.frames --[[@as table[] ]]
  if type(frames) == "table" and #frames > 0 then
    local window = assert(resources.windowRenderer, "companion frame drawing needs its window renderer")
    local frameIndex =
      assert(resources.applicationFrameIndex, "companion frame drawing needs its application frame index")
    graphics.push("all")
    local ok, err = pcall(function()
      for _, frame in ipairs(frames) do
        LogicalSurface.draw(graphics, assert(frame.placement, "the outer frame carries its placement"), function()
          local contentBox = assert(frame.contentBox, "the outer frame carries its content box")
          window:drawApplicationFrame(contentBox, frameIndex)
        end)
      end
    end)
    graphics.pop()
    if not ok then
      error(err, 0)
    end
  end
end

-- Draws a live script-started or accepted call over the field: the
-- phone's information plates carry the caller name and the current
-- message page at their source window coordinates, with an owed choice
-- menu in its shared frame beside them. The card's contact list, strip,
-- and sprites never paint here, so the field stays visible around the
-- call. Only the planes this surface draws realize through the shared
-- image owner, never the card's own planes; the draw allocates nothing.
---@param resources FieldPresentationResources
---@param appStatus table<string, unknown> the script host status
function FieldState:_drawPhoneCallWindow(resources, appStatus)
  local plan = assert(appStatus.presentation, "the live call publishes its plan") --[[@as table<string, unknown>]]
  local render = plan.renderCallWindow
  if type(render) ~= "function" then
    return
  end
  local content = assert(plan.content, "the live call plan carries its payload") --[[@as table<string, unknown>]]
  local graphics = assert(love and love.graphics, "companion drawing requires its host graphics namespace")
  local images = self:_realizeCompanionImages({ content.upper, content.menuTiles })
  assert(self.runtime.viewport, "field presentation needs its viewport")
  local placement = assert(phoneCallPlacement(self.runtime), "the phone call window needs its placement record")
  LogicalSurface.draw(graphics, placement, function()
    (render --[[@as fun(resources: table, snapshot: table, plan: table)]])({
      graphics = graphics,
      images = images,
      textRenderer = resources.textRenderer,
      phoneNameTextRenderer = resources.phoneNameTextRenderer,
    }, appStatus, plan)
  end)
end

-- Draws the script-owned Town map and Fly selector through the shared
-- application pipeline: the published plan's own leaf renderers draw one
-- pane per surface, then the selected outer frame paints over them like
-- every other framed field app. A frameless legacy plan (hosts without
-- display facts) draws through its own leaf renderer directly.
-- Statuses without a view or plan draw nothing instead of failing the
-- field frame.
---@param resources FieldPresentationResources
---@param appStatus table<string, unknown> the script host status
function FieldState:_drawScriptFlyMap(resources, appStatus)
  local plan = appStatus.presentation --[[@as table<string, unknown>]]
  if type(plan) ~= "table" then
    return
  end
  local graphics = assert(love and love.graphics, "companion drawing requires its host graphics namespace")
  local images = self:_realizeCompanionImages({ plan.content })
  local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
  ApplicationPresentation.draw(graphics, {
    graphics = graphics,
    images = images,
    textRenderer = resources.textRenderer,
    phoneNameTextRenderer = resources.phoneNameTextRenderer,
  }, appStatus, plan)
  local frames = plan.frames --[[@as table[] ]]
  if type(frames) == "table" and #frames > 0 then
    local window = assert(resources.windowRenderer, "companion frame drawing needs its window renderer")
    local frameIndex =
      assert(resources.applicationFrameIndex, "companion frame drawing needs its application frame index")
    graphics.push("all")
    local ok, err = pcall(function()
      for _, frame in ipairs(frames) do
        LogicalSurface.draw(graphics, assert(frame.placement, "the outer frame carries its placement"), function()
          local contentBox = assert(frame.contentBox, "the outer frame carries its content box")
          window:drawApplicationFrame(contentBox, frameIndex)
        end)
      end
    end)
    graphics.pop()
    if not ok then
      error(err, 0)
    end
  end
end

-- Draws the incoming-call notice while the coordinator rings: the shared
-- touchscreen-menu Pokegear icon playing the source ringing animation, and
-- the compiled source caller bubble beside it carrying the caller's name.
-- The view is read once per frame; the ring tick is the field's own fixed
-- tick since the notice appeared, so the draw never advances timing. The
-- source shows this on the touchscreen menu, which this host has no
-- auxiliary surface for, so it presents over the field itself. Modal
-- application surfaces own the frame instead, and only the drawn ring's
-- touch region is retained (until the next frame), so hiding, closing, or
-- disposal clears the notice by itself. No audio or call policy lives here.
---@param resources FieldPresentationResources
---@param hostStatus table<string, unknown>?
function FieldState:_drawIncomingCallNotice(resources, hostStatus)
  if hostStatus ~= nil and (hostStatus.menu or hostStatus.application) then
    return
  end
  local runtime = assert(self.runtime, "field presentation needs its runtime")
  -- An accepted or scripted companion call owns the foreground instead:
  -- the notice yields to the live call surface.
  local gearBundle = runtime.pokegear
  local scriptHost = type(gearBundle) == "table" and gearBundle.scriptHost or nil
  if scriptHost ~= nil and scriptHost:isActive() then
    return
  end
  -- A refused warm companion shortcut publishes its transient notice
  -- through the same bubble lane: visible feedback for the consumed
  -- intent without interrupting whatever made the field busy.
  if type(runtime.walkerRefusalNotice) == "function" then
    local refusal = runtime:walkerRefusalNotice()
    if type(refusal) == "table" and type(refusal.tick) == "number" then
      local viewport = assert(runtime.viewport, "field presentation needs its viewport")
      local session = runtime.session
      local tick = session ~= nil and type(session.tick) == "number" and session.tick - refusal.tick or 0
      resources:callNoticeRenderer():draw({ name = "Companion unavailable" }, tick, viewport.referenceFrame)
      return
    end
  end
  ---@type { notification: fun(self: table<string, unknown>): unknown }?
  local coordinator = runtime.incomingCalls
  if coordinator == nil then
    return
  end
  local notice = coordinator:notification()
  if type(notice) ~= "table" then
    return
  end
  local viewport = assert(runtime.viewport, "field presentation needs its viewport")
  local tick = 0
  local startTick = self._incomingCallStartTick
  local session = runtime.session
  if startTick ~= nil and session ~= nil then
    tick = session.tick - startTick
  end
  self._presentedCallRing = resources:callNoticeRenderer():draw(notice, tick, viewport.referenceFrame)
end

-- Arms the incoming-call notice clock when the coordinator first publishes a
-- caller: the ringing animation is a function of the field's fixed tick, so
-- the first published frame reads tick zero and later draws only read it.
function FieldState:_trackIncomingCallNotice()
  local runtime = self.runtime
  local coordinator = runtime ~= nil and runtime.incomingCalls or nil
  local session = runtime ~= nil and runtime.session or nil
  local notice = coordinator ~= nil and coordinator:notification() or false
  if type(notice) == "table" and session ~= nil then
    if self._incomingCallStartTick == nil then
      self._incomingCallStartTick = session.tick
    end
    return
  end
  self._incomingCallStartTick = nil
end

-- The retained dialogue presentation geometry: recomputed only when the
-- host bounds, the resolved pixel scale, or the cursor placement changes.
-- Scalar comparisons only; no per-frame signature is built to support
-- the cache. The returned presentation is ephemeral to the next
-- invalidation.
---@param bounds { x: number, y: number, width: number, height: number }
---@return table<string, unknown>
function FieldState:_dialoguePresentation(bounds)
  local runtime = assert(self.runtime, "field presentation needs its runtime")
  local cursor = runtime.uiManifest.dialogueFrames.continueCursor.placement
  local measurement = runtime.presentationDisplay
  local ratio = measurement ~= nil and measurement.pixelRatio or 1
  local mode = (measurement ~= nil and measurement.menuScaleMode) or "integer"
  local cached = self._dialogueGeometry
  if
    cached ~= nil
    and cached.boundsX == bounds.x
    and cached.boundsY == bounds.y
    and cached.boundsWidth == bounds.width
    and cached.boundsHeight == bounds.height
    and cached.pixelRatio == ratio
    and cached.menuScaleMode == mode
    and cached.placement == cursor
  then
    return cached.presentation
  end
  local strip = assert(
    runtime:fieldUiPlacement(bounds, NativeDisplay.WIDTH, 48, "bottom"),
    "dialogue needs its resolved interface strip"
  )
  local presentation = DialoguePresentationLayout.compute(bounds, {
    placement = strip,
    cursorPlacement = cursor,
  })
  self._dialogueGeometry = {
    boundsX = bounds.x,
    boundsY = bounds.y,
    boundsWidth = bounds.width,
    boundsHeight = bounds.height,
    pixelRatio = ratio,
    menuScaleMode = mode,
    placement = cursor,
    presentation = presentation,
  }
  return presentation
end

-- The presented battle draws through its live screen owner with the
-- borrowed field services, then the envelope cover (black, or the
-- contest-defeat white) fills the full surface: dimensions read fresh every frame so a mid-cover layout
-- change never exposes a stale strip or the hidden field. A fully
-- opaque cover skips the hidden screen; a disposed port never draws.
-- The cover fill owns its own color scope so black never leaks into the
-- next surface.
---@param width number
---@param height number
function FieldState:_drawBattleEnvelopeIfNeeded(width, height)
  local envelope = self.battleEnvelope
  if envelope == nil or (not envelope:ownsInput() and envelope:cover().coefficient <= 0) then
    return
  end
  local destination = assert(self.runtime.viewport.worldViewport, "battle transition uses the live world viewport")
  local transitionDrawn = envelope:drawTransition(destination)
  if not transitionDrawn and envelope:cover().coefficient < FieldBattlePresentation.COVER_MAX then
    envelope:drawBattle({
      graphics = love.graphics,
      text = assert(self._battleText, "battle draw needs its text services"),
      windows = assert(self._battleWindows, "battle draw needs its window services"),
    })
  end
  local cover = envelope:cover()
  local coefficient = transitionDrawn and 0 or cover.coefficient
  if coefficient > 0 then
    local lg = love.graphics
    local prevR, prevG, prevB, prevA = lg.getColor()
    local coverColor = cover.color or 0
    lg.setColor(coverColor, coverColor, coverColor, coefficient / FieldBattlePresentation.COVER_MAX)
    lg.rectangle("fill", 0, 0, width, height)
    lg.setColor(prevR, prevG, prevB, prevA)
  end
end

-- The borrowed host input snapshot behind AUTO visibility and the menu
-- badge. Missing ports read as an unobserved host, never as a held one.
---@param self FieldState
---@return table<string, unknown>?
local function hudObservedProfile(self)
  local runtime = self.runtime
  local port = runtime ~= nil and runtime.inputProfile or nil
  if port == nil then
    return nil
  end
  assert(type(port) == "table" and type(port.current) == "function", "field input profile has a current snapshot port")
  local snapshot = port.current()
  assert(type(snapshot) == "table", "field input profile publishes a snapshot")
  return snapshot
end

---@param topology table<string, unknown>?
---@return boolean
local function hudTopologyIsSingle(topology)
  if type(topology) ~= "table" or type(topology.surfaces) ~= "table" then
    return true
  end
  local count = 0
  for _, surface in ipairs(topology.surfaces) do
    count = count + 1
    if surface.role == "auxiliary" then
      return false
    end
  end
  return count == 1
end

---@param lanes table[] retained per-lane metadata tables
---@param index integer
---@return table<string, unknown> lane metadata reused across draws
local function retentionLane(lanes, index)
  local meta = lanes[index]
  if meta == nil then
    meta = {}
    lanes[index] = meta
  end
  return meta
end

-- Marks a lane whose nonempty content no trustworthy current revision
-- covers: empty lanes stay stable instead of disabling all retention.
---@param meta table<string, unknown>
---@param items table[]
local function markLaneVolatile(meta, items)
  meta.identity = nil
  meta.renderRevision = nil
  meta.membershipRevision = nil
  meta.groups = nil
  meta.perItem = nil
  meta.volatile = #items > 0 or nil
end

-- Marks a lane owned by a scene runtime carrying content and membership
-- revisions. Lanes whose owner has no numeric revisions stay provable
-- only while empty; the queue treats a nonempty revision-less lane as
-- volatile.
---@param meta table<string, unknown>
---@param owner table<string, unknown>
local function markLaneOwner(meta, owner)
  meta.identity = owner
  meta.renderRevision = owner.renderRevision
  meta.membershipRevision = owner.membershipRevision
  meta.groups = nil
  meta.perItem = nil
  meta.volatile = nil
end

-- Reuses one lane-metadata table per ordered world lane, describing the
-- trusted normal-field input behind the flat world parts for the frame
-- renderer: outdoor lane 1 borrows the committed coverage groups, indoor
-- lanes carry their scene runtime identity and revisions, actor lanes
-- carry per-item revisions, and every nonempty lane without a
-- trustworthy current revision is marked volatile. Empty lanes stay
-- stable. The tables borrow live owners only until the next draw or
-- state disposal.
---@param worldParts table[][] current field world planes
---@return table<string, unknown> retained descriptor borrowed for this draw
function FieldState:_retentionInputForFrame(worldParts)
  local runtimeMap = assert(self.runtime.runtimeMap, "field retention input requires its runtime map")
  local input = self._retentionInput
  if input == nil then
    input = { lanes = {} }
    self._retentionInput = input
  end
  local lanes = assert(input.lanes, "field retention input owns its lane metadata")
  local sceneRuntime = runtimeMap.sceneRuntime
  local coverage = runtimeMap.coverage
  local outdoor = coverage ~= nil
  local first = retentionLane(lanes, 1)
  if outdoor then
    local activeCoverage = assert(coverage, "outdoor lane requires its committed coverage")
    local groups = type(activeCoverage.renderGroups) == "function" and activeCoverage:renderGroups() or nil
    if type(groups) == "table" then
      first.identity = activeCoverage
      first.renderRevision = nil
      first.membershipRevision = nil
      first.groups = groups
      first.perItem = nil
      first.volatile = nil
    else
      markLaneVolatile(first, worldParts[1] or {})
    end
  elseif sceneRuntime ~= nil then
    markLaneOwner(first, sceneRuntime)
  else
    markLaneVolatile(first, worldParts[1] or {})
  end
  for laneIndex = 2, 3 do
    local meta = retentionLane(lanes, laneIndex)
    if not outdoor and sceneRuntime ~= nil then
      markLaneOwner(meta, sceneRuntime)
    else
      markLaneVolatile(meta, worldParts[laneIndex] or {})
    end
  end
  markLaneVolatile(retentionLane(lanes, 4), worldParts[4] or {})
  markLaneVolatile(retentionLane(lanes, 5), worldParts[5] or {})
  local actorMeta = retentionLane(lanes, 6)
  local actorItems = worldParts[6] or {}
  local allRevised = true
  for _, item in ipairs(actorItems) do
    if type(item.renderRevision) ~= "number" then
      allRevised = false
      break
    end
  end
  if allRevised then
    actorMeta.identity = nil
    actorMeta.renderRevision = nil
    actorMeta.membershipRevision = nil
    actorMeta.groups = nil
    actorMeta.perItem = true
    actorMeta.volatile = nil
  else
    markLaneVolatile(actorMeta, actorItems)
  end
  local propsMeta = retentionLane(lanes, 10)
  if sceneRuntime ~= nil then
    markLaneOwner(propsMeta, sceneRuntime)
  else
    markLaneVolatile(propsMeta, worldParts[10] or {})
  end
  for _, laneIndex in ipairs({ 7, 8, 9, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20 }) do
    markLaneVolatile(retentionLane(lanes, laneIndex), worldParts[laneIndex] or {})
  end
  return input
end

-- The capture panes mirror the photo album's one-display and dual
-- topology pair: the scene pane above, the idle choice pane below,
-- resolved from the measured display surfaces so a single display
-- still carries two distinct rects (stacked or side-by-side) instead
-- of one rect anchored inside the main surface. A sub-1x single
-- display falls back to the alph puzzle's fractional envelope pair.
local CAPTURE_UPPER = { id = "upper", width = 256, height = 192 }
local CAPTURE_LOWER = { id = "lower", width = 256, height = 192 }

---@param context table<string, unknown> measured layout context
---@param horizontal boolean side-by-side when true, stacked otherwise
---@return table<string, unknown> upper placement
---@return table<string, unknown> lower placement
local function fractionalCapturePair(context, horizontal)
  local primary = assert(context.primary, "the capture pair requires its primary surface")
  local usable = assert(primary.usableBounds, "the capture pair requires drawable space")
  local envelopeWidth = horizontal and 512 or 256
  local envelopeHeight = horizontal and 192 or 384
  local envelope = LayoutGeometry.centeredFit(usable, envelopeWidth, envelopeHeight, {
    pixelRatio = context.measurement.pixelRatio,
  })
  local upperRect = { x = 0, y = 0, width = 256, height = 192 }
  local lowerRect = horizontal and { x = 256, y = 0, width = 256, height = 192 }
    or { x = 0, y = 192, width = 256, height = 192 }
  return assert(LayoutGeometry.subPlacement(envelope, upperRect), "the capture upper pane fits its envelope"),
    assert(LayoutGeometry.subPlacement(envelope, lowerRect), "the capture lower pane fits its envelope")
end

---@param runtime FieldRuntime the presented field runtime
---@return table<string, unknown> upper placement carrying the capture scene
---@return table<string, unknown> lower placement carrying the idle background
local function capturePanePlacements(runtime)
  local measurement = assert(runtime.presentationDisplay, "the capture panes require the measured display")
  local configuration = ApplicationLayout.classify(measurement)
  local selection = ApplicationLayout.selectSurfaces(measurement)
  local context = {
    measurement = measurement,
    configuration = configuration,
    primary = selection.primary,
    secondary = selection.secondary,
  }
  local geometry
  if configuration == "dualDisplay" then
    geometry = ApplicationLayout.nativeDual(context, CAPTURE_UPPER, CAPTURE_LOWER, {
      lower = { maxOverdraw = { left = 0, right = 0, top = 0, bottom = 0 } },
    })
  elseif configuration == "wide" then
    geometry = ApplicationLayout.sideBySide(context, CAPTURE_UPPER, CAPTURE_LOWER)
    if geometry == nil or geometry.placements[CAPTURE_UPPER.id] == nil then
      return fractionalCapturePair(context, true)
    end
  else
    geometry = ApplicationLayout.stacked(context, CAPTURE_UPPER, CAPTURE_LOWER)
    if geometry == nil or geometry.placements[CAPTURE_UPPER.id] == nil then
      return fractionalCapturePair(context, false)
    end
  end
  local upper = assert(geometry.placements[CAPTURE_UPPER.id], "the capture scene needs its upper pane")
  local lower = assert(geometry.placements[CAPTURE_LOWER.id], "the idle background needs its lower pane")
  return upper, lower
end

function FieldState:draw()
  local lg = love.graphics
  local resources = assert(self.presentationResources, "field presentation resources are unavailable")
  self._presentedClosedHudPlan = nil
  self._presentedClosedHudRevision = self._closedHudRevision or 0
  self._presentedCallRing = nil
  local width = self.runtime.viewport.width
  local height = self.runtime.viewport.height
  -- The draw's settled topology: read once for the geometry sync below and
  -- reused by the closed-HUD capability checks, so one draw polls the
  -- injected provider at most once and paints settled facts until the next
  -- explicit resize.
  local settledTopology = nil
  if self._pollPresentationTopology then
    local provider = assert(self.topologyProvider, "field presentation needs its topology provider")
    settledTopology = provider(width, height)
    local integerWidth = width --[[@as integer]]
    local integerHeight = height --[[@as integer]]
    if
      self:_geometrySignature(integerWidth, integerHeight, settledTopology) ~= self._lastGeometrySignature
      or self:_committedScalingChanged()
    then
      -- Injected providers remain polling-enabled so same-size structural
      -- topology changes still reach the runtime geometry owner. A changed
      -- committed scaling republishes here as well so headless and
      -- injected hosts observe live adoption without a resize.
      self:_publishPresentationGeometry(integerWidth, integerHeight, settledTopology)
    end
  end
  if self._celebiRenderer ~= nil or self._celebiBlur ~= nil then
    local scene = self.runtime.celebiTimeTravelScene
    local inactive = scene == nil or not scene:status().active
    if inactive then
      if self._celebiRenderer ~= nil then
        self._celebiRenderer:dispose()
        self._celebiRenderer = nil
      end
      if self._celebiBlur ~= nil then
        self._celebiBlur:release()
        self._celebiBlur = nil
      end
      if self.worldParts ~= nil then
        self.worldParts[12] = NO_DRAWS
      end
    end
  end
  if not self.runtime:destinationWorldPresentable() then
    -- The committed but not-yet-presentable destination must not expose an
    -- incomplete world: a selected preview (or its black fade) still covers
    -- the screen, under the authoritative script cover. The status record is
    -- gated on cheap owner state so an idle transition allocates none.
    local transition = self.runtime.transition
    local previewActive = transition.preview ~= nil
    local previewStatus = nil
    if previewActive then
      previewStatus = assert(transition:presentationStatus().preview, "an active area preview publishes its status")
      resources:drawAreaPreview(previewStatus, self.runtime.viewport.referenceFrame)
    end
    local banner = self.runtime.mapNameBanner
    if banner ~= nil then
      -- Retail's master-brightness fade covers the whole main screen,
      -- banner included: during the preview fade-in the banner is darkened
      -- by the preview's black cover instead of being revealed over it.
      resources:drawMapNameBanner(
        banner,
        self.runtime.viewport.worldViewport,
        previewStatus and previewStatus.blackAlpha or nil
      )
    end
    if previewActive then
      self:_drawFieldAttachedUi(resources, nil, self.runtime.session:renderAlpha())
    end
    self:_drawScriptScreenFadeIfNeeded()
    -- An active battle or recovery surface is owned by its envelope, not
    -- by the field world, so a field-only readiness gate never suppresses
    -- it; the unready field itself stays hidden.
    self:_drawBattleEnvelopeIfNeeded(width, height)
    return
  end
  -- Runtimes without a lifecycle owner predate the overworld gate and
  -- keep the historical always-present behavior.
  local overworld = self.runtime.overworld
  -- The legend cinematics are their own application in retail: the active
  -- shot replaces the field and owns the screen, including its fades.
  local hoOhScene = self.runtime.hoOhAppearanceScene
  local legendShot = hoOhScene ~= nil and hoOhScene:status().cinematicShot or nil
  local legendCinematic = legendShot ~= nil
  local overworldPresent = (overworld == nil or overworld:isPresent()) and not legendCinematic
  local visualHold = false
  if overworldPresent then
    visualHold = self:_newWorldVisualHold()
  end
  if overworldPresent and self.runtime.transition ~= nil and self.runtime.transition.preview ~= nil then
    -- An active area preview owns the screen over a held black backdrop:
    -- the field world is not drawn beneath the image at any alpha. The
    -- transition's ordinary fade-in reveals the field only after the
    -- preview image stops showing.
    visualHold = true
  end
  local alpha = self.runtime.session:renderAlpha()
  local function drawLegendCinematic()
    local status = assert(hoOhScene):status()
    local worldParts = self:_worldParts(alpha)
    local lugiaShot = status.cinematicShot == "lugia"
    local renderer = lugiaShot
        and assert(self._lugiaAppearanceRenderer, "Lugia scene renderer is ready before drawing its layers")
      or assert(self._hoOhAppearanceRenderer, "Ho-Oh scene renderer is ready before drawing its layers")
    local environment = renderer:cinematicEnvironment(self.runtime.runtimeMap.renderEnvironment)
    -- The cinematic keeps the source camera distance and angles but frames
    -- the expanded viewport with the same canonical cap as the live view,
    -- not a full-height unit zoom. The field zoom returns after the draw,
    -- even when the draw raises.
    local camera = self.runtime.camera
    local fieldZoom = camera.zoom
    local ref = self.runtime.viewport.referenceFrame
    local world = self.runtime.viewport.worldViewport
    local worldAspect = world.width / world.height
    camera:setZoom(math.min(ref.height / world.height, (ref.width / world.width) * (worldAspect / (4 / 3))))
    local drawn, drawErr = pcall(function()
      resources.renderer:draw(
        environment,
        camera,
        { worldParts[lugiaShot and 15 or 13] },
        nil,
        self.runtime.viewport,
        alpha,
        self.runtime.fieldPixelScale:resolvedScale()
      )
    end)
    camera:setZoom(fieldZoom)
    if not drawn then
      error(drawErr, 0)
    end
    return status
  end
  local function drawFieldWorld()
    self:_drawBackdrop(width, height)
    -- Rendering consumes the active logical map's render environment
    -- independently from geometry: physical coverage owns outdoor world
    -- parts while the environment carries lighting, edge, and fog state.
    -- The poison wobble shifts only the world planes through the shared
    -- HBlank scanline path (objects stay fixed, like the native 3D-layer
    -- shift): while active the world renders to launch-owned planes and
    -- draws back shifted, exactly like a transition frame.
    local poison = self.runtime.poisonEffect
    local poisonFrame = poison ~= nil and poison:frame() or nil
    local runtimeMap = self.runtime.runtimeMap
    local fieldRenderer = runtimeMap.flashDarknessScale ~= nil and resources.flashFogRenderer or resources.renderer
    fieldRenderer = assert(fieldRenderer, "field world draws through its active compositor")
    local suppressWorldDraw = poisonFrame == nil and self:_envelopeReplacesFieldWorld()
    if poisonFrame ~= nil then
      local capture = fieldRenderer:captureTransitionLayers(
        self.runtime.runtimeMap.renderEnvironment,
        self.runtime.camera,
        self:_worldParts(alpha),
        self.spriteItems,
        self.runtime.viewport,
        alpha,
        self.runtime.fieldPixelScale:resolvedScale()
      ) --[[@as FieldRenderer.Capture]]
      local ok, err = pcall(function()
        fieldRenderer:drawTransition(capture, poisonFrame, self.runtime.viewport.worldViewport)
      end)
      capture:dispose()
      if not ok then
        error(err, 0)
      end
    elseif not suppressWorldDraw then
      local worldParts = self:_worldParts(alpha)
      fieldRenderer:draw(
        self.runtime.runtimeMap.renderEnvironment,
        self.runtime.camera,
        worldParts,
        self.spriteItems,
        self.runtime.viewport,
        alpha,
        self.runtime.fieldPixelScale:resolvedScale(),
        nil,
        nil,
        nil,
        self:_retentionInputForFrame(worldParts)
      )
      -- Only the actually presented ordinary world becomes selectable:
      -- transition captures, poison planes, and suppressed draws never
      -- replace the pick facts.
      self:_recordPresentedFrame()
    end
    local hoOhStatus = hoOhScene and hoOhScene:status() or nil
    if hoOhStatus and hoOhStatus["leavesActive"] == true then
      local renderer = assert(self._hoOhAppearanceRenderer, "Ho-Oh scene renderer is ready before drawing its layers")
      renderer:drawLeaves(hoOhStatus, self.runtime.viewport)
    end
    return not suppressWorldDraw
  end
  if overworldPresent then
    if visualHold then
      local prevR, prevG, prevB, prevA = lg.getColor()
      lg.setColor(0, 0, 0, 1)
      lg.rectangle("fill", 0, 0, width, height)
      lg.setColor(prevR, prevG, prevB, prevA)
    else
      local scene = self.runtime.celebiTimeTravelScene
      local status = scene and scene:status() or nil
      local worldPresented = true
      if status ~= nil and status.active and status.blurActive then
        if self._celebiBlur == nil then
          self._celebiBlur = CelebiTimeTravelBlur.new()
        end
        local function drawWorldOnce()
          worldPresented = drawFieldWorld()
        end
        self._celebiBlur:draw(status, self.runtime.viewport, drawWorldOnce)
      else
        if self._celebiBlur ~= nil then
          self._celebiBlur:release()
          self._celebiBlur = nil
        end
        worldPresented = drawFieldWorld()
      end
      if worldPresented then
        local departure = self.runtime.legendEventScene and self.runtime.legendEventScene:presentation().departure
        if departure ~= nil and resources.gymMechanismRenderer ~= nil then
          resources.gymMechanismRenderer:drawLanceDeparture(departure, self.runtime.viewport)
        end
        self._presentedRuntimeMap = self.runtime.runtimeMap
        self.runtime:acknowledgeDestinationPresentation()
        self:_drawNavigationMarker(lg)
      end
    end
  elseif legendCinematic then
    local cinematicStatus = drawLegendCinematic()
    if cinematicStatus.cinematicFadeAlpha and cinematicStatus.cinematicFadeAlpha > 0 then
      local color = cinematicStatus.cinematicFadeColor == "white" and 1 or 0
      local bounds = self.runtime.viewport.worldViewport
      lg.push("all")
      lg.setColor(color, color, color, cinematicStatus.cinematicFadeAlpha)
      lg.rectangle("fill", bounds.x, bounds.y, bounds.width, bounds.height)
      lg.pop()
    end
  end
  -- The League ending is the field's own screen takeover like the hatch
  -- application: its prepared registration, save-status, credit roll and
  -- The End surfaces paint over the cleared screen. A pending bundle draws
  -- nothing, so the field world stays visible behind the held phases.
  do
    local gameClear = self.runtime.gameClear
    if gameClear ~= nil and gameClear:isActive() then
      resources:drawEnding(self.runtime)
    end
  end
  -- The retained Start Menu draws first and the foreground child second,
  -- with the paused world beneath both; no application transition overlay
  -- is painted. The unrelated warp fade over the world viewport follows.
  -- Both status records are gated on cheap owner state: the closed host
  -- allocates no status, and a settled transition (no fade, no preview)
  -- resolves no presentation status.
  local hostStatus = nil
  local applicationHost = self.runtime.applicationHost
  if applicationHost:isActive() then
    hostStatus = applicationHost:status()
  end
  local transition = self.runtime.transition
  if transition.fadeAlpha > 0 then
    local transitionOverlay = transition:presentationStatus().overlay
    if transitionOverlay then
      local rectangle = self.runtime.viewport.worldViewport
      local prevR, prevG, prevB, prevA = lg.getColor()
      lg.setColor(transitionOverlay.r, transitionOverlay.g, transitionOverlay.b, transitionOverlay.a)
      lg.rectangle("fill", rectangle.x, rectangle.y, rectangle.width, rectangle.height)
      lg.setColor(prevR, prevG, prevB, prevA)
    end
  end
  -- The time-aware area preview sits over the held black backdrop (the
  -- field world above is suppressed while a preview is active, and the
  -- preview branch retired the completed out-fade) and below the area-name
  -- banner and every attached modal surface and script cover. A hidden
  -- preview paints nothing, and the status record is gated on cheap owner
  -- state so an idle transition allocates none.
  local previewStatus = nil
  if transition.preview ~= nil then
    previewStatus = assert(transition:presentationStatus().preview, "an active area preview publishes its status")
    resources:drawAreaPreview(previewStatus, self.runtime.viewport.referenceFrame)
  end
  -- The transient area-name banner sits over the world and warp fade and
  -- under every attached modal surface, script cover, and foreground
  -- application, fitted to the actual screen with its top edge anchored
  -- there. During a preview fade-in it shares the preview's black cover
  -- (retail's master brightness covers the banner too), so it is revealed
  -- only as the preview image brightens, never at full brightness over the
  -- still-covered image.
  local banner = self.runtime.mapNameBanner
  if banner ~= nil then
    resources:drawMapNameBanner(
      banner,
      self.runtime.viewport.worldViewport,
      previewStatus and previewStatus.blackAlpha or nil
    )
  end
  local cue = self.runtime.scripts and self.runtime.scripts.fieldMoveCue
  local cutIn = cue and cue:cutInPresentation() or nil
  if cutIn ~= nil then
    cutIn.playerGender = self.runtime.playerData.profile.gender == 1 and "female" or "male"
    resources:drawFieldMoveCutIn(
      cutIn,
      assert(
        self.runtime:fieldUiPlacement(self.runtime.viewport.referenceFrame, NativeDisplay.WIDTH, NativeDisplay.HEIGHT),
        "the cut-in needs its resolved interface placement"
      ),
      self.runtime.viewport.worldViewport
    )
  end
  local landing = cue and cue:landingPresentation() or nil
  if landing ~= nil then
    landing.playerGender = self.runtime.playerData.profile.gender == 1 and "female" or "male"
    resources:drawFieldMoveLanding(
      landing,
      assert(
        self.runtime:fieldUiPlacement(self.runtime.viewport.referenceFrame, NativeDisplay.WIDTH, NativeDisplay.HEIGHT),
        "the landing needs its resolved interface placement"
      )
    )
  end
  -- Resolve one closed-HUD plan for this presented frame; rendering and the
  -- next pointer event consume these same rectangles. The plan stays drawn
  -- while a hold slides it out, so the MENU button and the shortcut cluster
  -- never just vanish (dialogue, the Start Menu, and warp transitions slide
  -- them out and back in); only a fully slid-out cluster draws nothing.
  if overworldPresent and hudTopologyIsSingle(settledTopology or self:_hudTopology()) then
    local usable = self:_hudUsableBounds()
    if usable ~= nil then
      local shortcutSlide = self.runtime.shortcutSlide
      local slideOffset = shortcutSlide ~= nil and shortcutSlide:offset() or 0
      local menuUnlocked = self:_closedHudMenuUnlocked()
      local shortcuts = nil
      if shortcutSlide ~= nil and not shortcutSlide:isHidden() and self:_closedHudVisible(settledTopology) then
        shortcuts = self.runtime:fieldShortcuts()
      end
      local plan = resources:closedHudPlan(
        usable,
        shortcuts ~= nil and #shortcuts.registeredItems or 0,
        shortcuts ~= nil and shortcuts.runningShoes ~= nil,
        slideOffset,
        hudObservedProfile(self),
        menuUnlocked
      )
      if plan ~= nil then
        if shortcuts ~= nil and (shortcuts.runningShoes ~= nil or #shortcuts.registeredItems > 0) then
          resources:drawFieldShortcuts(shortcuts, plan)
        end
        if plan.menu ~= nil and type(resources.drawClosedHudMenu) == "function" then
          resources:drawClosedHudMenu(plan.menu, plan.placement)
        end
        self._presentedClosedHudPlan = plan
      end
    end
  end
  -- The source Pokémon picture window (opcodes 452/453) owns the species
  -- picture at its own MAIN-layer tiles above the world and under every modal
  -- surface until the scene closes it.
  local monPicture = self.runtime.monPicture
  if monPicture ~= nil then
    resources:drawMonPicture(
      monPicture:status(),
      assert(
        self.runtime:fieldUiPlacement(self.runtime.viewport.referenceFrame, NativeDisplay.WIDTH, NativeDisplay.HEIGHT),
        "the picture window needs its resolved interface placement"
      )
    )
  end
  -- The source floor box is a non-modal main-display window that outlives the
  -- script that showed it: it draws at its own source tiles above the world and
  -- under every modal surface until the script writes its closing sentinel.
  local scripts = self.runtime.scripts
  local floorWindowHost = scripts ~= nil and scripts.floorWindow or nil
  local floorWindow = floorWindowHost ~= nil and floorWindowHost:snapshot() or nil
  if floorWindow ~= nil then
    resources:drawFloorWindow(
      floorWindow,
      assert(
        self.runtime:fieldUiPlacement(self.runtime.viewport.referenceFrame, NativeDisplay.WIDTH, NativeDisplay.HEIGHT),
        "the floor window needs its resolved interface placement"
      )
    )
  end
  -- Attached dialogue and signposts yield to modal application surfaces.
  local blackoutStatus = self.runtime.blackoutFlow and self.runtime.blackoutFlow:status() or nil
  local blackoutMessageActive = blackoutStatus ~= nil
    and (
      blackoutStatus.phase == "message_in"
      or blackoutStatus.phase == "message_wait"
      or blackoutStatus.phase == "message_out"
    )
  if overworldPresent or blackoutMessageActive then
    self:_drawFieldAttachedUi(resources, hostStatus, alpha)
  end
  self:_drawIncomingCallNotice(resources, hostStatus)
  -- Each present application surface draws in order: the retained Start
  -- Menu through its resolved presentation plan, then the foreground
  -- field application owned by the presentation dispatch. The retained
  -- menu stays visible behind the child; child pixels cover menu pixels
  -- only where the child's own panes and frames draw.
  if hostStatus ~= nil then
    if hostStatus.menu then
      -- The icon presentation draws the gender-conditional Bag variant: the
      -- controller status is gender-agnostic, so the draw site attaches the
      -- live trainer gender to the fresh status table (never controller
      -- state) beside the cursor/slot/icon/label data.
      local menuPresentation = hostStatus.menu
      local gender = self.runtime.playerData.profile.gender
      menuPresentation.trainerGender = ({ [0] = "male", [1] = "female" })[gender]
      menuPresentation.registeredItems = self.runtime:fieldShortcuts().registeredItems
      resources:drawStartMenu(menuPresentation --[[@as table<string, unknown>]])
    end
    if hostStatus.application then
      if hostStatus.applicationId == FieldApplicationIds.POKEGEAR then
        self:_drawPokegearApplication(resources, hostStatus.application)
      else
        resources:drawApplication(hostStatus.applicationId, hostStatus.application, self.runtime)
      end
    end
  end
  local presentation = self.runtime.menuHost:presentation()
  if presentation then
    resources.menuRenderer:draw(
      presentation,
      assert(resources.applicationFrameIndex, "field presentation requires the player-owned frame index")
    )
  end
  resources:drawMart(self.runtime.martHost)
  self:_drawBankKeypad(resources)
  if self.runtime.pcApplicationHost:isActive() then
    resources:drawPcApplication(self.runtime.pcApplicationHost, self.runtime)
  end
  local kurtBoxHost = self.runtime.kurtBoxHost
  if kurtBoxHost ~= nil and kurtBoxHost:isActive() then
    resources:drawApricornBox(assert(kurtBoxHost:status(), "active Kurt selector publishes presentation status"))
  end
  -- The scheduler-owned word editor child draws through the shared
  -- resources: the inspected child status rides the scheduler update, and
  -- the pending cover paints before the editor is ready. The absent field
  -- underneath stays suppressed by its own lifecycle; this site never
  -- prepares or steps the child.
  local easyChatHost = self.runtime.easyChatScriptHost
  if easyChatHost ~= nil and easyChatHost:isActive() then
    resources:drawEasyChat(assert(easyChatHost:status(), "active word editor host publishes its status"))
  end
  -- The script-owned area customizer child draws the same way: the
  -- inspected child status rides the scheduler update, and the
  -- pending cover paints before the editor is ready.
  local safariCustomizerHost = self.runtime.safariAreaCustomizerScriptHost
  if safariCustomizerHost ~= nil and safariCustomizerHost:isActive() then
    resources:drawSafariAreaCustomizer(
      assert(safariCustomizerHost:status(), "active area customizer host publishes its status")
    )
  end
  local safariDecorationHost = self.runtime.safariDecorationScriptHost
  if safariDecorationHost ~= nil and safariDecorationHost:isActive() then
    resources:drawSafariDecoration(assert(safariDecorationHost:status(), "active decoration host publishes its status"))
  end
  -- The inscription overlay draws over the live field at the same array
  -- of script-owned surfaces: pending preparation draws nothing (the
  -- field stays visible and locked underneath), and the committed
  -- legend screen and clue window paint inside the native field pane.
  local alphInscriptionHost = self.runtime.alphInscriptionHost
  if alphInscriptionHost ~= nil and alphInscriptionHost:isActive() then
    resources:drawAlphInscription(
      assert(alphInscriptionHost:status(), "active inscription host publishes its status"),
      assert(
        self.runtime:fieldUiPlacement(self.runtime.viewport.referenceFrame, NativeDisplay.WIDTH, NativeDisplay.HEIGHT),
        "the inscription overlay needs its resolved field placement"
      )
    )
  end
  self:_drawEntryCoverIfNeeded(width, height)
  -- The hideout alarm's own red overlay paints over the world under every
  -- modal surface and under the script's own screen covers, exactly where the
  -- source loads it into the main background layer.
  self:_drawRocketAlarmOverlay(resources)
  self:_drawLighthouseWhiteFade(resources)
  -- The Arceus montage's prepared layers paint over the world like the alarm
  -- overlay: it is the scene's own screen takeover, presented in-field.
  self:_drawLegendMontage(resources)
  if not legendCinematic then
    self:_drawScriptScreenFadeIfNeeded()
  end
  -- The scheduler-owned card game is a faded-field takeover like the
  -- party picker below: the inviting script fades the field to black
  -- and retains that opaque cover until the game returns, so the game
  -- (and its pending preparation cover) paints after the script fade.
  -- This site never prepares or steps the child.
  local voltorbFlipHost = self.runtime.voltorbFlipScriptHost
  if voltorbFlipHost ~= nil and voltorbFlipHost:isActive() then
    resources:drawVoltorbFlip(assert(voltorbFlipHost:status(), "active card game host publishes its status"))
  end
  -- The picture puzzle is a faded-field takeover like the party
  -- selection: the chamber script fades the field out before launch,
  -- so the puzzle paints after the screen fade over the black field.
  local alphPuzzleHost = self.runtime.alphPuzzleHost
  if alphPuzzleHost ~= nil and alphPuzzleHost:isActive() then
    resources:drawAlphPuzzle(assert(alphPuzzleHost:status(), "active puzzle host publishes its status"))
  end
  -- The registered Unown Report is the same faded-field takeover:
  -- its task leaves the world, so the book paints after the screen
  -- fade over the black field.
  local unownReportHost = self.runtime.unownReportHost
  if unownReportHost ~= nil and unownReportHost:isActive() then
    resources:drawUnownReport(assert(unownReportHost:status(), "active report host publishes its status"))
  end
  -- The photographer capture is the same faded-field takeover: the
  -- inviting script fades the field out before the launch, so the
  -- private capture scene and its own covers paint after the screen
  -- fade. This site never prepares or steps the child.
  local photoCaptureHost = self.runtime.photoCaptureHost
  if photoCaptureHost ~= nil and photoCaptureHost:isActive() then
    local mainPlacement, lowerPlacement = capturePanePlacements(self.runtime)
    resources:drawPhotoCapture(
      assert(photoCaptureHost:status(), "active capture host publishes its status"),
      mainPlacement,
      lowerPlacement
    )
  end
  -- The script-owned party selection draws over the faded field: the source
  -- opens it after fading the overworld to black, so it paints after the
  -- screen fade like the starter choice. An idle host or the plan-less
  -- empty shell draws nothing and fails nothing.
  local partySelection = self.runtime.partySelection
  if partySelection ~= nil and partySelection:isActive() then
    resources:drawScriptParty(partySelection)
  end
  -- The care application is the same faded-field takeover: the trade task
  -- runs its sequence under the opaque fade-out, so the generated scene
  -- paints after the screen fade like the party picker. The fadeless hatch
  -- paints its own opaque black backdrop behind its single centered pane
  -- while its scene is active. A pending bundle paints nothing; the scene's
  -- gameplay path never waits for the renderer.
  -- The script Summary child and the reminder both ride this takeover: a care
  -- scene draws through its own renderer, a Summary child through the field's
  -- summary presentation, and a pending bundle draws nothing.
  local careHost = self.runtime.pokemonCareHost
  if careHost ~= nil and careHost:isActive() then
    local careStatus = careHost:snapshot()
    if careStatus ~= nil then
      if careStatus.presentationReady then
        resources:drawPokemonCare(careStatus)
      elseif careStatus.presentation ~= nil then
        resources:drawCareSummary(careStatus)
      end
    end
  end
  -- The script-owned companion child draws through the shared companion
  -- pipeline above the field's own covers: an accepted incoming call or a
  -- scripted phone call presents its caller and message windows over the
  -- live field, and the Town map and Fly selector draw through their own
  -- plan when the lease holds them instead. This site never prepares or
  -- steps the child.
  local gearBundle = self.runtime.pokegear
  local scriptHost = type(gearBundle) == "table" and gearBundle.scriptHost or nil
  if scriptHost ~= nil and scriptHost:isActive() then
    local scriptStatus = assert(scriptHost:status(), "active companion host publishes its status")
    if scriptStatus.tab == "phone" then
      self:_drawPhoneCallWindow(resources, scriptStatus)
    elseif type(scriptStatus.view) == "table" and type(scriptStatus.presentation) == "table" then
      self:_drawScriptFlyMap(resources, scriptStatus)
    end
  end
  -- The script-owned starter modal draws over the restored field while the
  -- blocking choice owns it, but only once its surface is prepared. Before
  -- that the field stays visible and starter input stays suppressed;
  -- headless compositions never reach this path.
  local starter = self.runtime.starterChoice
  if starter ~= nil and starter:isActive() then
    local ready = type(starter.isPresentationReady) ~= "function" or starter:isPresentationReady()
    if ready then
      starter:drawPresentation(
        assert(resources.textRenderer, "field text renderer is unavailable"),
        assert(resources.windowRenderer, "field presentation owns no window renderer"),
        alpha
      )
    end
  end
  local monNaming = self.runtime.monNaming
  assert(
    starter == nil or not starter:isActive() or monNaming == nil or not monNaming:isActive(),
    "script-owned field modals are mutually exclusive"
  )
  if monNaming ~= nil and monNaming:isActive() and self._namingPresentationReady then
    monNaming:drawPresentation(resources:monNamingRenderer())
  end
  if blackoutStatus ~= nil and blackoutStatus.coverAlpha ~= nil and blackoutStatus.coverAlpha > 0 then
    local color = blackoutStatus.coverColor == "white" and 1 or 0
    local prevR, prevG, prevB, prevA = lg.getColor()
    lg.setColor(color, color, color, blackoutStatus.coverAlpha)
    lg.rectangle("fill", 0, 0, width, height)
    lg.setColor(prevR, prevG, prevB, prevA)
  end
  self:_drawBattleEnvelopeIfNeeded(width, height)
  if self.development and self._developmentOverlayVisible then
    self:_drawHud()
  end
end

local function rectUnion(existing, rect)
  if #existing == 0 then
    return { { x = rect.x, y = rect.y, width = rect.width, height = rect.height } }
  end
  -- Start with rect, subtract every existing rect using axis-aligned subtraction.
  local pending = { { x = rect.x, y = rect.y, width = rect.width, height = rect.height } }
  local result = {}
  for _, ex in ipairs(existing) do
    result[#result + 1] = ex
  end
  local nextPending = {}
  for _, piece in ipairs(pending) do
    -- Subtract existing rects one by one
    local pieces = { piece }
    for _, ex in ipairs(existing) do
      local newPieces = {}
      for _, p in ipairs(pieces) do
        local px2, py2 = p.x + p.width, p.y + p.height
        local ex2x, ex2y = ex.x + ex.width, ex.y + ex.height
        local ix1, iy1 = math.max(p.x, ex.x), math.max(p.y, ex.y)
        local ix2, iy2 = math.min(px2, ex2x), math.min(py2, ex2y)
        if ix2 <= ix1 or iy2 <= iy1 then
          newPieces[#newPieces + 1] = p
        else
          if p.x < ix1 then
            newPieces[#newPieces + 1] = { x = p.x, y = p.y, width = ix1 - p.x, height = p.height }
          end
          if px2 > ix2 then
            newPieces[#newPieces + 1] = { x = ix2, y = p.y, width = px2 - ix2, height = p.height }
          end
          if p.y < iy1 then
            newPieces[#newPieces + 1] = { x = ix1, y = p.y, width = ix2 - ix1, height = iy1 - p.y }
          end
          if py2 > iy2 then
            newPieces[#newPieces + 1] = { x = ix1, y = iy2, width = ix2 - ix1, height = py2 - iy2 }
          end
        end
      end
      pieces = newPieces
    end
    for _, p in ipairs(pieces) do
      nextPending[#nextPending + 1] = p
    end
  end
  for _, p in ipairs(nextPending) do
    result[#result + 1] = p
  end
  return result
end

-- The Honey/Sweet Scent tint over the world, then the script screen fade
-- over everything.
-- Paint the hideout alarm's prepared source overlay when the effect owner
-- reports one; the renderer owns the image and the pulse alpha.
---@param resources FieldPresentationResources
function FieldState:_drawRocketAlarmOverlay(resources)
  local effects = self.runtime.rocketHideoutEffects
  if effects == nil then
    return
  end
  local renderer = resources.gymMechanismRenderer
  if renderer == nil then
    return
  end
  renderer:drawAlarmOverlay(effects:presentation())
end

-- Paint the lighthouse light-up's white palette fade over the world while
-- its cinematic runs; the effect owner owns the fade clock.
---@param resources FieldPresentationResources
function FieldState:_drawLighthouseWhiteFade(resources)
  local lighthouse = self.runtime.lighthouseLightUp
  if lighthouse == nil then
    return
  end
  local renderer = resources.gymMechanismRenderer
  if renderer == nil then
    return
  end
  local alpha = lighthouse:presentation().whiteFadeAlpha
  if alpha ~= nil then
    renderer:drawWhiteFade(alpha)
  end
end

-- Paint the Arceus montage's prepared layers over the world while the scene
-- presents them; the scene owns which layers are visible and their blend.
---@param resources FieldPresentationResources
function FieldState:_drawLegendMontage(resources)
  local scene = self.runtime.legendEventScene
  if scene == nil then
    return
  end
  local presentation = scene:presentation()
  if presentation.cinematic == nil then
    return
  end
  local renderer = resources.gymMechanismRenderer
  if renderer == nil then
    return
  end
  renderer:drawMontage(presentation.cinematic)
end

function FieldState:_drawScriptScreenFadeIfNeeded()
  local scentTint = self.runtime.scentTint
  if scentTint ~= nil then
    self:_drawCoverOverlay(scentTint:presentationOverlay())
  end
  local screenFade = self.runtime.screenFade
  if screenFade == nil then
    return
  end
  self:_drawCoverOverlay(screenFade:presentationOverlay())
end

-- Paints one borrowed solid-colour overlay. The overlay is polled every
-- frame (cheap owner-state read), but the cover rectangles follow the
-- topology, not the frame clock: they are rebuilt only when the topology
-- identity changes and repainted unchanged while only the alpha moves.
---@param overlay { r: number, g: number, b: number, a: number, screenScope: "main"|"both" }?
function FieldState:_drawCoverOverlay(overlay)
  if overlay == nil then
    return
  end
  assert(
    overlay.screenScope == "main" or overlay.screenScope == "both",
    "script screen fade requires a supported screen scope"
  )
  local topology = assert(self.runtime.screenTopology, "script screen fade requires a current topology")
  local cached = self._fadeCover
  local rects
  if cached ~= nil and cached.topology == topology then
    rects = cached[overlay.screenScope]
  else
    local mainRects, bothRects = {}, {}
    for _, surface in ipairs(topology.surfaces) do
      local surfaceRect = surface.rect
      bothRects = rectUnion(bothRects, surfaceRect)
      if surface.role == "world" then
        mainRects = rectUnion(mainRects, surfaceRect)
      end
    end
    assert(#mainRects > 0, "script screen fade topology requires a main display surface")
    self._fadeCover = { topology = topology, main = mainRects, both = bothRects }
    rects = self._fadeCover[overlay.screenScope]
  end
  local lg = love.graphics
  local prevR, prevG, prevB, prevA = lg.getColor()
  lg.setColor(overlay.r, overlay.g, overlay.b, overlay.a)
  for _, rect in ipairs(rects) do
    lg.rectangle("fill", rect.x, rect.y, rect.width, rect.height)
  end
  lg.setColor(prevR, prevG, prevB, prevA)
end

-- The field backdrop: host pixels outside worldViewport are painted opaque
-- black before the world renders, so letterboxed surfaces stay black
-- instead of showing the application background color. World pixels beyond
-- map coverage stay black through the field renderer's black clear color.
-- Only the outside strips are painted, so a full-window worldViewport draws
-- nothing here.
---@param width number
---@param height number
function FieldState:_drawBackdrop(width, height)
  local viewport = self.runtime and self.runtime.viewport
  local world = viewport and viewport.worldViewport
  if type(world) ~= "table" or type(world.x) ~= "number" or type(world.width) ~= "number" then
    local lgFallback = love.graphics
    local prevR, prevG, prevB, prevA = lgFallback.getColor()
    lgFallback.setColor(0, 0, 0, 1)
    lgFallback.rectangle("fill", 0, 0, width, height)
    lgFallback.setColor(prevR, prevG, prevB, prevA)
    return
  end
  local lg = love.graphics
  local hasTop = world.y > 0
  local bottomY = world.y + world.height
  local hasBottom = bottomY < height
  local hasLeft = world.x > 0
  local rightX = world.x + world.width
  local hasRight = rightX < width
  if not (hasTop or hasBottom or hasLeft or hasRight) then
    return
  end
  local prevR, prevG, prevB, prevA = lg.getColor()
  lg.setColor(0, 0, 0, 1)
  if hasTop then
    lg.rectangle("fill", 0, 0, width, world.y)
  end
  if hasBottom then
    lg.rectangle("fill", 0, bottomY, width, height - bottomY)
  end
  if hasLeft then
    lg.rectangle("fill", 0, world.y, world.x, world.height)
  end
  if hasRight then
    lg.rectangle("fill", rightX, world.y, width - rightX, world.height)
  end
  lg.setColor(prevR, prevG, prevB, prevA)
end

-- The one-shot covered-entry overlay: full current presentation surface at
-- the shared fade coefficient, drawn after the field world and UI it
-- covers. Dimensions are read fresh every frame so a mid-reveal resize
-- stays fully covered; the fade object is dropped once complete.
---@param width number
---@param height number
function FieldState:_drawEntryCoverIfNeeded(width, height)
  local fade = self._entryFade
  if fade == nil then
    return
  end
  local coefficient = fade:status().coefficient
  if coefficient <= 0 then
    return
  end
  local lg = love.graphics
  local prevR, prevG, prevB, prevA = lg.getColor()
  lg.setColor(0, 0, 0, coefficient / 16)
  lg.rectangle("fill", 0, 0, width, height)
  lg.setColor(prevR, prevG, prevB, prevA)
end

-- The developer overlay: map identity, the player's field state, the
-- controls, and any failed background asset preparation. The overlay is a
-- dev-only, host-toggled diagnostic; save status stays out of the frame.
function FieldState:_drawHud()
  local lg = love.graphics
  local lines = {
    string.format("map %d  %s", self.runtime.runtimeMap.mapId, self.runtime.runtimeMap.mapSymbol),
    string.format(
      "player (%d,%d) y %.3f surface %d %s %s",
      self.runtime.player.fieldX,
      self.runtime.player.fieldZ,
      self.runtime.player.worldY,
      self.runtime.player.surfaceId,
      self.runtime.player.facing,
      self.runtime.player.motion
    ),
    "WASD/arrows move   Space/Return/Enter action   Backspace/Delete/Escape cancel   Tab menu   Shift+F3 diagnostics   -/= zoom   0 reset zoom",
  }
  -- A background asset preparation that failed is isolated from play, so the
  -- overlay is where it shows.
  for _, failure in ipairs(self.runtime.assetNeeds:failures()) do
    lines[#lines + 1] = string.format("asset need failed: %s: %s", failure.key, failure.message)
  end
  local prevR, prevG, prevB, prevA = lg.getColor()
  lg.setColor(0, 0, 0, 0.55)
  lg.rectangle("fill", 12, 12, 900, 20 * #lines + 12)
  lg.setColor(0.9, 0.95, 1)
  for index, line in ipairs(lines) do
    lg.print(line, 20, 12 + (index - 1) * 20)
  end
  lg.setColor(prevR, prevG, prevB, prevA)
end

-- Routes one semantic batch to the presented battle while it owns the
-- foreground, ahead of zoom, menu, and field handling. Each physical
-- event has exactly one semantic owner; keyboard and gamepad releases
-- stay on their existing clear paths so nothing sticks.
---@param events table<integer, table<string, unknown>> semantic batch
---@return boolean owned true when the envelope consumed the batch
function FieldState:_routeBattleInput(events)
  local envelope = self.battleEnvelope
  if envelope == nil or not envelope:ownsInput() then
    return false
  end
  envelope:input(events)
  return true
end

-- Translates one pressed key while the battle owns the foreground:
-- directions navigate, Action confirms, Cancel cancels, and every other
-- key (menu, zoom, unbound) is owned and swallowed so the field never
-- sees it. Never synthesizes presses from held state.
---@param key string
---@return boolean owned
function FieldState:_routeBattleKey(key)
  local envelope = self.battleEnvelope
  if envelope == nil or not envelope:ownsInput() then
    return false
  end
  local direction = KEY_UI_DIRECTIONS[key]
  if direction ~= nil then
    envelope:input({ { type = "navigate", direction = direction } })
    return true
  end
  if self.runtime.actionKeys[key] then
    envelope:input({ { type = "confirm" } })
    return true
  end
  if self.runtime.cancelKeys[key] then
    envelope:input({ { type = "cancel" } })
    return true
  end
  return true
end

-- Translates one pressed gamepad button while the battle owns the
-- foreground, mirroring the keyboard translation above.
---@param source string physical source identity under translation
---@param button string pressed button under translation
---@return boolean owned
function FieldState:_routeBattleGamepadButton(source, button)
  local envelope = self.battleEnvelope
  if envelope == nil or not envelope:ownsInput() then
    return false
  end
  if button == "a" then
    envelope:input({ { type = "confirm", source = source } })
    return true
  end
  if button == "b" then
    envelope:input({ { type = "cancel", source = source } })
    return true
  end
  local direction = GAMEPAD_UI_DIRECTIONS[button]
  if direction ~= nil then
    envelope:input({ { type = "navigate", direction = direction } })
    return true
  end
  return true
end

-- Routes one pointer edge to the live battle or child while the envelope
-- owns the foreground. Outside taps never dismiss the battle; mapping
-- through the published plan decides every hit.
---@param eventType string pointer_down, pointer_move, or pointer_up
---@param pointerId string
---@param x number
---@param y number
---@return boolean owned
function FieldState:_routeBattlePointer(eventType, pointerId, x, y)
  local envelope = self.battleEnvelope
  if envelope == nil or not envelope:ownsInput() then
    return false
  end
  envelope:input({ { type = eventType, pointerId = pointerId, x = x, y = y } })
  return true
end

---@param key string
function FieldState:keypressed(key, _, _)
  if self:_entryCoverActive() then
    return
  end
  if self:_routeBattleKey(key) then
    return
  end
  if key == "-" or key == "kp-" then
    self.runtime.fieldPixelScale:zoomOut()
    self.runtime:applyFieldPixelScaleChange()
    -- A zoom reflow retires the pending world gesture: the release belongs
    -- to the new projection, never to the captured frame.
    self:_clearWorldPointer()
    return
  end
  if key == "=" or key == "+" or key == "kp+" then
    self.runtime.fieldPixelScale:zoomIn()
    self.runtime:applyFieldPixelScaleChange()
    self:_clearWorldPointer()
    return
  end
  if key == "0" or key == "kp0" then
    self.runtime.fieldPixelScale:reset()
    self.runtime:applyFieldPixelScaleChange()
    self:_clearWorldPointer()
    return
  end
  if self:_starterPresentationHolding() then
    return
  end
  if self.runtime.actionKeys[key] then
    self.runtime.input:pressAction("key:" .. key)
  end
  if self.runtime.cancelKeys[key] then
    self.runtime.input:pressCancel("key:" .. key)
  end
  if self.runtime.menuKeys[key] then
    self.runtime.input:pressMenu("key:" .. key)
  end
  if key == "y" then
    self.runtime.input:pressRegisteredSlot(1, "key:y")
  elseif key == "u" then
    self.runtime.input:pressRegisteredSlot(2, "key:u")
  end
  local uiButton = KEY_UI_BUTTONS[key]
  if uiButton then
    self.runtime.input:pressUiButton(uiButton, "key:" .. key)
  end
  local direction = KEY_DIRECTIONS[key]
  if direction then
    self.runtime.input:pressDirection(direction, "key:" .. key)
  end
end

-- Only the naming screens consume typed text; other modals reject event
-- kinds they do not own, so text is never queued for them.
---@param text string
function FieldState:textinput(text)
  if not (self.runtime.monNaming:isActive() or self.runtime.pcApplicationHost:acceptsText()) then
    return
  end
  if self:_entryCoverActive() then
    return
  end
  if self:_starterPresentationHolding() then
    return
  end
  self.runtime.input:textInput(text)
end

---@param key string
function FieldState:keyreleased(key, _)
  -- Release mirrors press: one physical key may drive several held semantic
  -- states (e.g. Action bound to an arrow key), so every matching binding
  -- releases, never just the first. Releases stay live while the starter
  -- chooser prepares so hidden preparation cannot leave a stale held source.
  if self.runtime.actionKeys[key] then
    self.runtime.input:releaseAction("key:" .. key)
  end
  if self.runtime.cancelKeys[key] then
    self.runtime.input:releaseCancel("key:" .. key)
  end
  if self.runtime.menuKeys[key] then
    self.runtime.input:releaseMenu("key:" .. key)
  end
  if key == "y" then
    self.runtime.input:releaseRegisteredSlot(1, "key:y")
  elseif key == "u" then
    self.runtime.input:releaseRegisteredSlot(2, "key:u")
  end
  local uiButton = KEY_UI_BUTTONS[key]
  if uiButton then
    self.runtime.input:releaseUiButton(uiButton, "key:" .. key)
  end
  local direction = KEY_DIRECTIONS[key]
  if direction then
    self.runtime.input:releaseDirection("key:" .. key)
  end
end

-- Focus loss clears held and edge state so a blurred window cannot feed a
-- stale Action into the next frame's dialogue or movement, and delegates
-- presentation capture cancellation so a held press cannot activate after
-- the blur.
---@param focused boolean
function FieldState:focus(focused)
  if not focused then
    -- Focus loss clears held, edge, and capture state across both
    -- owners, but neither answers nor cancels a battle request.
    if self.battleEnvelope ~= nil then
      self.battleEnvelope:cancelPointerCapture()
    end
    self.runtime.input:clearAll()
    self:_cancelHudCaptures()
    local host = self.runtime.applicationHost
    if host ~= nil and type(host.cancelPointerCapture) == "function" then
      host:cancelPointerCapture()
    end
    local pcHost = self.runtime.pcApplicationHost
    if pcHost ~= nil then
      pcHost:cancelPointerCapture()
    end
    local voltorbFlipHost = self.runtime.voltorbFlipScriptHost
    if voltorbFlipHost ~= nil then
      voltorbFlipHost:cancelPointerCapture()
    end
    local martHost = self.runtime.martHost
    if martHost ~= nil and martHost:isActive() then
      martHost:cancelPointerCapture()
    end
    local kurtBoxHost = self.runtime.kurtBoxHost
    if kurtBoxHost ~= nil and kurtBoxHost:isActive() then
      kurtBoxHost:cancelPointerCapture()
    end
    local starter = self.runtime.starterChoice
    if
      starter ~= nil
      and type(starter.isActive) == "function"
      and starter:isActive()
      and type(starter.cancelPointerCapture) == "function"
    then
      starter:cancelPointerCapture()
    end
    local monNaming = assert(self.runtime.monNaming, "field runtime Pokemon Naming Screen is unavailable")
    if monNaming:isActive() then
      monNaming:cancelPointerCapture()
    end
  end
end

-- Gamepad Action is the normalized "a" token, Cancel "b", and Menu "x",
-- mapped alongside the keyboard bindings. The host input record already
-- translated printed face letters to these semantic tokens, so the field
-- never interprets raw positions here. The physical source identity includes
-- joystick id and raw button so distinct held buttons stay independent across
-- a committed layout change; the virtual prefix identifies its feedback lane.
---@param joystick love.Joystick
---@param button string
---@param physicalButton string? raw host button identity, stable across layout changes
function FieldState:gamepadpressed(joystick, button, physicalButton)
  if self:_entryCoverActive() then
    return
  end
  if self:_starterPresentationHolding() then
    return
  end
  local isVirtual = joystick:getID() == -1
  local source = (isVirtual and "virtual:" or "") .. "gamepad:" .. joystick:getID() .. ":" .. (physicalButton or button)
  if self:_routeBattleGamepadButton(source, button) then
    return
  end
  if button == "a" then
    self.runtime.input:pressAction(source)
  end
  if button == "b" then
    self.runtime.input:pressCancel(source)
  end
  if button == "x" then
    if isVirtual then
      self.runtime.input:pressMenu(source, "virtual")
    else
      self.runtime.input:pressMenu(source)
    end
  end
  if button == "y" then
    self.runtime.input:pressRegisteredSlot(1, source)
  elseif button == "rightshoulder" then
    self.runtime.input:pressRegisteredSlot(2, source)
  end
  local uiButton = GAMEPAD_UI_BUTTONS[button]
  if uiButton then
    self.runtime.input:pressUiButton(uiButton, source)
  end
  local direction = GAMEPAD_DIRECTIONS[button]
  if direction then
    self.runtime.input:pressDirection(direction, source)
  end
end

---@param joystick love.Joystick
---@param button string
---@param physicalButton string? raw host button identity, stable across layout changes
function FieldState:gamepadreleased(joystick, button, physicalButton)
  local isVirtual = joystick:getID() == -1
  local source = (isVirtual and "virtual:" or "") .. "gamepad:" .. joystick:getID() .. ":" .. (physicalButton or button)
  if button == "a" then
    self.runtime.input:releaseAction(source)
  end
  if button == "b" then
    self.runtime.input:releaseCancel(source)
  end
  if button == "x" then
    self.runtime.input:releaseMenu(source)
  end
  if button == "y" then
    self.runtime.input:releaseRegisteredSlot(1, source)
  elseif button == "rightshoulder" then
    self.runtime.input:releaseRegisteredSlot(2, source)
  end
  local uiButton = GAMEPAD_UI_BUTTONS[button]
  if uiButton then
    self.runtime.input:releaseUiButton(uiButton, source)
  end
  local direction = GAMEPAD_DIRECTIONS[button]
  if direction then
    self.runtime.input:releaseDirection(source)
  end
end

-- FieldInput owns the paired-axis cache and hysteresis so all physical
-- directions enter the same source-aware state machine.
---@param joystick love.Joystick
---@param axis string
---@param value number
function FieldState:gamepadaxis(joystick, axis, value)
  if axis ~= "leftx" and axis ~= "lefty" then
    return
  end
  if value ~= 0 then
    if self:_entryCoverActive() then
      return
    end
    local envelope = self.battleEnvelope
    if envelope ~= nil and envelope:ownsInput() then
      return
    end
  end
  local source = "gamepad:" .. joystick:getID() .. ":left"
  self.runtime.input:setStickAxis(source, axis == "leftx" and "x" or "y", value)
end

---@param joystick love.Joystick
function FieldState:retireGamepadStick(joystick)
  self.runtime.input:retireStick("gamepad:" .. joystick:getID() .. ":left")
end

-- The committed installation-wide device record behind the closed HUD.
-- A missing port predates the preference UI: legacy behavior applies.
---@return table<string, unknown>?
local function hudCommittedSettings(self)
  local runtime = self.runtime
  local port = runtime ~= nil and runtime.devicePreferences or nil
  if port == nil then
    return nil
  end
  assert(type(port) == "table" and type(port.current) == "function", "field device preferences have a current port")
  local settings = port.current()
  assert(type(settings) == "table", "field device preferences publish a committed record")
  return settings
end

---@param topology table<string, unknown>?
---@return boolean
local function hudTopologyIsTouch(topology)
  if type(topology) ~= "table" or type(topology.surfaces) ~= "table" then
    return true
  end
  for _, surface in ipairs(topology.surfaces) do
    if surface.role ~= "auxiliary" and surface.touch == true then
      return true
    end
  end
  return false
end

---@param rect { x: number, y: number, width: number, height: number }
---@param x number
---@param y number
---@return boolean
local function hudContains(rect, x, y)
  return x >= rect.x and y >= rect.y and x < rect.x + rect.width and y < rect.y + rect.height
end

---@param topology table<string, unknown>?
---@param x number
---@param y number
---@return table<string, unknown>?
local function touchSurfaceAt(topology, x, y)
  if type(topology) ~= "table" or type(topology.surfaces) ~= "table" then
    return nil
  end
  for _, surface in ipairs(topology.surfaces) do
    local bounds = surface.safeRect or surface.rect
    if surface.touch == true and type(bounds) == "table" and hudContains(bounds, x, y) then
      local occupied = false
      for _, region in ipairs(surface.occupiedRegions or {}) do
        occupied = occupied or hudContains(region, x, y)
      end
      if not occupied then
        return surface
      end
    end
  end
  return nil
end

---@param topology table<string, unknown>?
---@return boolean
local function topologyHasTouch(topology)
  if type(topology) ~= "table" or type(topology.surfaces) ~= "table" then
    return true
  end
  for _, surface in ipairs(topology.surfaces) do
    if surface.touch == true then
      return true
    end
  end
  return false
end

-- Maps a pointer source to the host effect family: real touches and the
-- mouse pointer share the touch-like lane; every other source (including
-- held physical input) stays silent. Defined beside the other file-local
-- pointer helpers so the HUD, world, and dialogue lanes all see it.
---@param source string the pointer identity
---@return string? touch-like effect source, nil when the source never pulses
local function dialogueHapticSource(source)
  if type(source) ~= "string" then
    return nil
  end
  if source:sub(1, 6) == "touch:" then
    return "touch"
  end
  if source:sub(1, 6) == "mouse:" then
    return "pointer"
  end
  return nil
end

-- The per-gesture HUD capture tables: the menu each pressed pointer holds,
-- the shortcut each pressed pointer holds, and invalidated pointers
-- consumed until their physical release.
---@return table<string, { x: number, y: number, revision: integer, dragged: boolean? }> menuPresses
---@return table<string, integer|"running_shoes"> tabPresses
---@return table<string, boolean> suppressed
local function hudCaptures(self)
  return self._menuPresses, self._shortcutTabPresses, self._suppressedHudPointers
end

-- The usable world rect in host pixels: the presented world viewport, or
-- the drawable itself for headless compositions without a viewport.
---@return { x: number, y: number, width: number, height: number }?
function FieldState:_hudUsableBounds()
  local runtime = self.runtime
  local viewport = runtime ~= nil and runtime.viewport or nil
  local bounds = viewport ~= nil and viewport.worldViewport or nil
  if
    type(bounds) == "table"
    and type(bounds.x) == "number"
    and type(bounds.y) == "number"
    and type(bounds.width) == "number"
    and type(bounds.height) == "number"
    and bounds.width > 0
    and bounds.height > 0
  then
    return bounds
  end
  local graphics = love ~= nil and love.graphics or nil
  if graphics == nil or type(graphics.getDimensions) ~= "function" then
    return nil
  end
  local width, height = graphics.getDimensions()
  if type(width) ~= "number" or type(height) ~= "number" or width <= 0 or height <= 0 then
    return nil
  end
  return { x = 0, y = 0, width = width, height = height }
end

-- The live host topology behind single-display and touch-capability
-- checks: the injected provider over the usable size, else the runtime's
-- retained screen topology. Nil when neither exists.
---@return table<string, unknown>?
function FieldState:_hudTopology()
  local provider = self.topologyProvider
  if type(provider) == "function" then
    local usable = self:_hudUsableBounds()
    local width = usable ~= nil and usable.width or 0
    local height = usable ~= nil and usable.height or 0
    if width > 0 and height > 0 then
      return provider(width, height)
    end
    return nil
  end
  local runtime = self.runtime
  local topology = runtime ~= nil and runtime.screenTopology or nil
  if type(topology) == "table" then
    return topology
  end
  return nil
end

-- Whether the closed-field shortcuts show: an explicit choice always wins;
-- AUTO shows them only on a single touch-capable display with neither an
-- observed keyboard nor a connected physical pad. Without a committed
-- record the legacy cluster stays visible. A draw passes its settled
-- topology so the checks reuse it instead of re-polling the provider;
-- pointer paths pass none and keep the live poll.
---@param drawTopology table<string, unknown>? the draw's settled topology, when called from draw
---@return boolean
function FieldState:_closedHudVisible(drawTopology)
  local settings = hudCommittedSettings(self)
  if settings == nil then
    return true
  end
  if not hudTopologyIsSingle(drawTopology or self:_hudTopology()) then
    return false
  end
  local mode = settings.shortcuts
  if mode == "on" then
    return true
  end
  if mode == "off" then
    return false
  end
  if not hudTopologyIsTouch(drawTopology or self:_hudTopology()) then
    return false
  end
  local profile = hudObservedProfile(self)
  if profile == nil then
    return true
  end
  return profile.keyboardPresent ~= true and profile.physicalGamepadPresent ~= true
end

-- Whether the closed-HUD MENU button has anything to open yet: the Mom
-- opening grants the first actions, so the button stays hidden before that.
-- A missing runtime owner cannot lock the field, so headless compositions
-- without that owner stay admissible.
---@return boolean
function FieldState:_closedHudMenuUnlocked()
  local runtime = self.runtime
  if runtime == nil then
    return true
  end
  if type(runtime.closedHudMenuUnlocked) == "function" then
    return runtime:closedHudMenuUnlocked()
  end
  return true
end

-- Whether a soft overlay owns the screen: the Start Menu or a child
-- application, a companion screen, or a naming/starter modal. HUD chrome
-- taps over these never toggle or leak; they stay owned by the HUD.
---@return boolean
function FieldState:_hudOverlayOpen()
  local runtime = self.runtime
  if runtime == nil then
    return false
  end
  local overlayHosts = {
    runtime.applicationHost,
    runtime.pcApplicationHost,
    runtime.martHost,
    runtime.kurtBoxHost,
    runtime.voltorbFlipScriptHost,
  }
  for _, host in ipairs(overlayHosts) do
    if host ~= nil and type(host.isActive) == "function" and host:isActive() then
      return true
    end
  end
  local naming = runtime.monNaming
  if naming ~= nil and type(naming.isActive) == "function" and naming:isActive() then
    return true
  end
  local starter = runtime.starterChoice
  if starter ~= nil and type(starter.isActive) == "function" and starter:isActive() then
    return true
  end
  return false
end

-- Whether the closed HUD may act right now, from the actual session,
-- transition, modal, battle, entry, and presentation owners -- never the
-- roaming guard alone. A missing owner cannot hold the field, so headless
-- compositions without that owner stay admissible.
---@return boolean
function FieldState:_closedHudAvailable()
  if not self:_hudMenuOwnersClear() then
    return false
  end
  local runtime = self.runtime
  if runtime == nil then
    return false
  end
  local slide = runtime.shortcutSlide
  if slide ~= nil and slide:isHidden() then
    return false
  end
  return true
end

-- Whether field-level pointer gestures may capture before another owner.
---@return boolean
function FieldState:_hudMenuOwnersClear()
  if self:_entryCoverActive() then
    return false
  end
  if self:_starterPresentationHolding() then
    return false
  end
  local envelope = self.battleEnvelope
  if envelope ~= nil and type(envelope.ownsInput) == "function" and envelope:ownsInput() then
    return false
  end
  local runtime = self.runtime
  if runtime == nil then
    return false
  end
  local input = runtime.input
  if self:_hudOverlayOpen() or (input ~= nil and input.uiActive == true) then
    return false
  end
  local dialogue, signpost, menuHost = runtime.dialogue, runtime.signpost, runtime.menuHost
  if dialogue ~= nil and type(dialogue.isModal) == "function" and dialogue:isModal() then
    return false
  end
  if signpost ~= nil and type(signpost.isModal) == "function" and signpost:isModal() then
    return false
  end
  if menuHost ~= nil and type(menuHost.isModal) == "function" and menuHost:isModal() then
    return false
  end
  local session = runtime.session
  if session ~= nil then
    if type(session.isRoamingFree) ~= "function" or not session:isRoamingFree() then
      return false
    end
  end
  local transition = runtime.transition
  if transition ~= nil then
    local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
    if transition.phase ~= FieldTransition.PHASES.idle then
      return false
    end
  end
  if type(runtime.destinationWorldPresentable) == "function" and not runtime:destinationWorldPresentable() then
    return false
  end
  local overworld = runtime.overworld
  if overworld ~= nil and type(overworld.isPresent) == "function" and not overworld:isPresent() then
    return false
  end
  return true
end

-- The closed-HUD target under a host point: the menu first, then the
-- committed shortcut cluster through the shared seam. Nil while hidden,
-- held, or missed.
---@param x number host x
---@param y number host y
---@return "menu"|integer|"running_shoes"|nil
function FieldState:_hitClosedHud(x, y)
  local presented = self._presentedClosedHudPlan
  if presented == nil or self._presentedClosedHudRevision ~= (self._closedHudRevision or 0) then
    return nil
  end
  if not self:_hudMenuOwnersClear() then
    return nil
  end
  if presented.menu ~= nil and self:_closedHudMenuUnlocked() and hudContains(presented.menu.hit, x, y) then
    return "menu"
  end
  if not self:_closedHudVisible() or not self:_closedHudAvailable() then
    return nil
  end
  if presented.shoes ~= nil and hudContains(presented.shoes.hit, x, y) then
    return "running_shoes"
  end
  for slot, entry in pairs(presented.slots) do
    if hudContains(entry.hit, x, y) then
      return slot
    end
  end
  return nil
end

-- A press on the closed HUD never reaches the field pointer: the menu
-- sends one semantic edge through the existing session gate, the Running
-- Shoes button flips the auto-run lock, and a registered-item tab holds
-- its slot until it lifts. The gesture stays consumed even when the
-- session later blocks the edge.
---@param source string the pointer identity
---@param x number host x
---@param y number host y
---@return boolean consumed
function FieldState:_pressClosedHud(source, x, y)
  local target = self:_hitClosedHud(x, y)
  if target == nil then
    return false
  end
  local menuPresses, tabPresses, suppressed = hudCaptures(self)
  local input = self.runtime ~= nil and self.runtime.input or nil
  if target == "menu" then
    menuPresses[source] = { x = x, y = y, revision = self._closedHudRevision or 0 }
    suppressed[source] = nil
    return true
  end
  if target == "running_shoes" then
    if type(self.runtime.toggleRunningShoesLock) == "function" then
      self.runtime:toggleRunningShoesLock()
      self:_emitHaptic("accept", dialogueHapticSource(source))
    end
  elseif input ~= nil and type(input.pressRegisteredSlot) == "function" then
    input:pressRegisteredSlot(target --[[@as integer]], source)
  end
  assert(target == "running_shoes" or type(target) == "number", "a captured HUD tab holds its slot or shoes")
  tabPresses[source] = target --[[@as integer|"running_shoes"]]
  suppressed[source] = nil
  return true
end

-- A fresh press on the presented ringing Pokegear icon answers the call the
-- way the source touchscreen menu reacts to a new touch inside its icon
-- hitbox: it sends the same Action edge the button answers with, so the
-- session's one answer path admits or ignores it. The gesture tail stays
-- consumed until its physical release.
---@param source string the pointer identity
---@param x number host x
---@param y number host y
---@return boolean consumed
function FieldState:_pressCallRing(source, x, y)
  local ring = self._presentedCallRing
  if ring == nil then
    return false
  end
  local logicalX, logicalY = LayoutGeometry.hostToLogical(ring.placement, x, y)
  if logicalX == nil or logicalY == nil or not LayoutGeometry.containsPoint(ring.rect, logicalX, logicalY) then
    return false
  end
  local runtime = assert(self.runtime, "a presented ring belongs to a live runtime")
  ---@type { notification: fun(self: table<string, unknown>): unknown }?
  local calls = runtime.incomingCalls
  if calls == nil or type(calls:notification()) ~= "table" or not self:_hudMenuOwnersClear() then
    return false
  end
  local input = runtime.input
  input:pressAction(source)
  input:releaseAction(source)
  local _, _, suppressed = hudCaptures(self)
  suppressed[source] = true
  self:_emitHaptic("accept", dialogueHapticSource(source))
  return true
end

-- A captured HUD gesture owns its pointer until release: moves never leak
-- into the field pointer lane. Suppressed tails of invalidated gestures
-- stay consumed without touching the field.
---@param source string the pointer identity
---@param x number host x
---@param y number host y
---@return boolean consumed
function FieldState:_moveClosedHud(source, x, y)
  local menuPresses, tabPresses, suppressed = hudCaptures(self)
  local menuCapture = menuPresses[source]
  if menuCapture ~= nil then
    local threshold = FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS
    local dx, dy = x - menuCapture.x, y - menuCapture.y
    if dx * dx + dy * dy > threshold * threshold then
      menuCapture.dragged = true
    end
    return true
  end
  if tabPresses[source] ~= nil then
    return true
  end
  return suppressed[source] == true
end

-- Lifts a captured HUD gesture: the menu releases its own semantic edge,
-- a held registered slot releases, and the shoes toggle already happened
-- on the press. Invalidated tails stay consumed until their release.
---@param source string the pointer identity
---@param x number host x
---@param y number host y
---@return boolean consumed
function FieldState:_releaseClosedHud(source, x, y)
  local menuPresses, _, suppressed = hudCaptures(self)
  local capture = menuPresses[source]
  if capture ~= nil then
    menuPresses[source] = nil
    local threshold = FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS
    local dx, dy = x - capture.x, y - capture.y
    if
      capture.revision == (self._closedHudRevision or 0)
      and capture.dragged ~= true
      and dx * dx + dy * dy <= threshold * threshold
      and self:_hitClosedHud(x, y) == "menu"
    then
      local input = self.runtime ~= nil and self.runtime.input or nil
      if input ~= nil and type(input.pressMenu) == "function" then
        input:pressMenu(source, dialogueHapticSource(source))
        if type(input.releaseMenu) == "function" then
          input:releaseMenu(source)
        end
      end
    end
    return true
  end
  if self:_releaseShortcutTab(source) then
    return true
  end
  if suppressed[source] then
    suppressed[source] = nil
    return true
  end
  return false
end

-- Forgets every held HUD gesture: releases held semantic sources and
-- suppresses their tails until the physical release, so a stale release
-- can never activate after remeasure, ownership change, or blur. The
-- pending session menu edge drops with the same invalidation.
function FieldState:_cancelHudCaptures()
  self._closedHudRevision = (self._closedHudRevision or 0) + 1
  self._presentedClosedHudPlan = nil
  self._presentedClosedHudRevision = self._closedHudRevision
  self._presentedCallRing = nil
  local menuPresses, tabPresses, suppressed = hudCaptures(self)
  local runtime = self.runtime
  local input = runtime ~= nil and runtime.input or nil
  for source in pairs(menuPresses) do
    menuPresses[source] = nil
    suppressed[source] = true
  end
  for source, target in pairs(tabPresses) do
    tabPresses[source] = nil
    suppressed[source] = true
    if target ~= "running_shoes" and input ~= nil and type(input.releaseRegisteredSlot) == "function" then
      input:releaseRegisteredSlot(target --[[@as integer]], source)
    end
  end
  local session = runtime ~= nil and runtime.session or nil
  if session ~= nil and type(session.cancelPendingMenu) == "function" then
    session:cancelPendingMenu()
  end
  -- A geometry/ownership invalidation also voids the presented frame,
  -- any in-flight world gesture, and any in-flight dialogue tap; the
  -- session route dies with the same seam above.
  self:_clearWorldPointer()
end

-- Whether a non-HUD pointer may become world input: false under any overlay, modal, script, transition, battle,
-- entry, or visual hold, and for touch on a world surface that cannot be
-- touched. Mouse remains usable on desktop hosts.
---@param forTouch boolean? true when the asking pointer is a real touch
---@return boolean
function FieldState:_acceptsWorldPointer(forTouch)
  if not self:_hudMenuOwnersClear() then
    return false
  end
  if forTouch == true and not hudTopologyIsTouch(self:_hudTopology()) then
    return false
  end
  if forTouch == true then
    local settings = hudCommittedSettings(self)
    if settings == nil or settings.touchMode ~= "tap" then
      return false
    end
  end
  return true
end

-- Copies the just-presented ordinary frame's pick facts out of the renderer
-- with the map, origin, and closed-HUD revision they were presented under. The
-- facts table itself is renderer-owned and replaced (never mutated) per
-- normal draw, so holding the reference keeps a stable snapshot across
-- later camera overwrites without retaining any mutable camera buffer.
function FieldState:_recordPresentedFrame()
  local resources = self.presentationResources
  local renderer = resources ~= nil and resources.renderer or nil
  if renderer == nil or type(renderer.presentedFrameFacts) ~= "function" then
    return
  end
  local facts = renderer:presentedFrameFacts()
  if facts == nil then
    return
  end
  local runtime = self.runtime
  local runtimeMap = runtime ~= nil and runtime.runtimeMap or nil
  if runtimeMap == nil then
    self._pickFrame = nil
    return
  end
  local origin = runtimeMap.coordinateOrigin
  local physicalOrigin = runtimeMap.physicalOrigin
  self._pickFrame = {
    facts = facts,
    map = runtimeMap,
    mapId = runtimeMap.mapId,
    terrain = runtimeMap.terrain,
    fieldRegion = runtimeMap.fieldRegion,
    terrainDependencyHash = runtimeMap.terrainDependencyHash,
    originX = origin ~= nil and origin.x or nil,
    originZ = origin ~= nil and origin.z or nil,
    physicalOriginX = physicalOrigin ~= nil and physicalOrigin.x or nil,
    physicalOriginY = physicalOrigin ~= nil and physicalOrigin.y or nil,
    physicalOriginZ = physicalOrigin ~= nil and physicalOrigin.z or nil,
    hudRevision = self._closedHudRevision or 0,
  }
end

---@param frame table<string, unknown> presented resident frame
---@param runtimeMap table<string, unknown> current resident map
---@return boolean
local function matchesPresentedResidentFrame(frame, runtimeMap)
  local origin = runtimeMap.coordinateOrigin
  local physicalOrigin = runtimeMap.physicalOrigin
  return frame.map == runtimeMap
    and frame.terrain == runtimeMap.terrain
    and frame.fieldRegion == runtimeMap.fieldRegion
    and frame.terrainDependencyHash == runtimeMap.terrainDependencyHash
    and frame.originX == (origin ~= nil and origin.x or nil)
    and frame.originZ == (origin ~= nil and origin.z or nil)
    and frame.physicalOriginX == (physicalOrigin ~= nil and physicalOrigin.x or nil)
    and frame.physicalOriginY == (physicalOrigin ~= nil and physicalOrigin.y or nil)
    and frame.physicalOriginZ == (physicalOrigin ~= nil and physicalOrigin.z or nil)
end

-- Draws the subtle neutral destination marker while a navigation request is
-- active: the pick-time marker triple reprojected onto the eligible frame.
-- Hidden whenever the point no longer presents (behind the camera,
-- clipped, outside the viewport, or on a replaced map).
---@param lg love.graphics host graphics namespace
function FieldState:_drawNavigationMarker(lg)
  local runtime = self.runtime
  if runtime == nil then
    return
  end
  local session = runtime.session
  if session == nil or type(session.navigationMarker) ~= "function" then
    return
  end
  local marker = session:navigationMarker()
  if marker == nil then
    return
  end
  local frame = self._pickFrame
  if frame == nil then
    return
  end
  local runtimeMap = runtime.runtimeMap
  if runtimeMap == nil or not matchesPresentedResidentFrame(frame, runtimeMap) then
    return
  end
  -- The accepted route's feedback rides the marker copy; ordinary and
  -- hidden discoveries keep the neutral destination diamond.
  local feedback = marker.feedback
  if marker.fieldX ~= nil and marker.fieldZ ~= nil then
    local origin = runtimeMap.coordinateOrigin
    if origin == nil then
      return
    end
    local localX, localZ = FieldGrid.tileCenterToWorld(marker.fieldX - origin.x, marker.fieldZ - origin.z)
    marker = {
      x = localX,
      y = marker.y + (marker.originY or 0) - (runtimeMap.physicalOrigin and runtimeMap.physicalOrigin.y or 0),
      z = localZ,
      feedback = feedback,
    }
  end
  local x, y = FieldPicker.reproject(marker, frame.facts)
  if x == nil or y == nil then
    return
  end
  local red, green, blue, alpha = lg.getColor()
  local lineWidth = lg.getLineWidth()
  lg.setLineWidth(1)
  if feedback == "entrance" then
    lg.setColor(0, 0, 0, 0.75)
    lg.polygon("line", x - 5, y - 5, x + 5, y - 5, x + 5, y + 5, x - 5, y + 5)
    lg.setColor(1, 1, 1, 0.9)
    lg.polygon("line", x - 3, y - 3, x + 3, y - 3, x + 3, y + 3, x - 3, y + 3)
  else
    lg.setColor(0, 0, 0, 0.75)
    lg.polygon("line", x - 6, y, x, y - 6, x + 6, y, x, y + 6)
    lg.setColor(1, 1, 1, 0.9)
    lg.polygon("line", x - 4, y, x, y - 4, x + 4, y, x, y + 4)
    if feedback == "interaction" then
      lg.setColor(1, 1, 1, 0.9)
      lg.rectangle("fill", x - 1, y - 1, 2, 2)
    end
  end
  lg.setColor(red, green, blue, alpha)
  lg.setLineWidth(lineWidth)
end

-- Forgets the presented frame and any in-flight world gesture without
-- touching the session route (the session owns that lifetime): resize,
-- focus loss, and HUD invalidation share this seam.
function FieldState:_clearWorldPointer()
  self._pickFrame = nil
  if self._worldCapture ~= nil then
    self._stalePointerTails[self._worldCapture.source] = true
  end
  self._worldCapture = nil
  self:_clearDialogueCapture()
  if self._signpostCapture ~= nil then
    self._stalePointerTails[self._signpostCapture.source] = true
  end
  self._signpostCapture = nil
  if self._fishingCapture ~= nil then
    self._stalePointerTails[self._fishingCapture.source] = true
  end
  self._fishingCapture = nil
  if self._phoneCallCapture ~= nil then
    self._stalePointerTails[self._phoneCallCapture.source] = true
  end
  self._phoneCallCapture = nil
end

-- The picker's resident read queries over the live runtime map: terrain
-- and coverage conversions through FieldCoordinates (never duplicated
-- origin literals), the resident-uncovered test, the player's committed
-- height for the flat fallback, and live actor tiles with the player's
-- own sprite excluded from interaction targets.
---@return FieldPickerWorld resident read queries for the picker
function FieldState:_pickWorld()
  local runtime = assert(self.runtime, "world picking requires its runtime")
  local runtimeMap = assert(runtime.runtimeMap, "world picking requires its runtime map")
  local player = assert(runtime.player, "world picking requires its player")
  local function pickToField(localX, localZ)
    return FieldCoordinates.localToField(runtimeMap, localX, localZ)
  end
  local function pickToLocal(globalX, globalZ)
    return FieldCoordinates.fieldToLocal(runtimeMap, globalX, globalZ)
  end
  local function pickIsUncovered(globalX, globalZ)
    return FieldActorPlacement.isUncovered(runtimeMap, globalX, globalZ)
  end
  local function pickActorTile(actorId)
    local actors = runtime.actors
    if actors == nil or type(actors.getById) ~= "function" then
      return nil
    end
    local actor = actors:getById(actorId)
    if actor == nil then
      return nil
    end
    if type(actor.numericState) == "function" then
      local state = actor:numericState()
      if type(state) == "table" and type(state.fieldX) == "number" and type(state.fieldZ) == "number" then
        local surfaceId = state.hasSurfaceId == 1 and state.surfaceId or nil
        if type(surfaceId) ~= "number" then
          surfaceId = nil
        end
        return { fieldX = state.fieldX, fieldZ = state.fieldZ, worldY = state.worldY, surfaceId = surfaceId }
      end
      return nil
    end
    local placed = actor --[[@as { fieldX: number?, fieldZ: number?, worldY: number?, surfaceId: number? }]]
    if type(placed.fieldX) == "number" and type(placed.fieldZ) == "number" then
      local surfaceId = type(placed.surfaceId) == "number" and placed.surfaceId or nil
      return { fieldX = placed.fieldX, fieldZ = placed.fieldZ, worldY = placed.worldY, surfaceId = surfaceId }
    end
    return nil
  end
  return {
    terrain = runtimeMap.terrain,
    originY = runtimeMap.physicalOrigin ~= nil and runtimeMap.physicalOrigin.y or nil,
    toField = pickToField,
    toLocal = pickToLocal,
    isUncovered = pickIsUncovered,
    committedWorldY = player.worldY,
    actorTile = pickActorTile,
    ownActorId = FieldPlayerVisual.ACTOR_ID,
  }
end

-- Captures a primary world press from the last presented ordinary frame.
-- Exactly one world gesture owns the lane: mouse and touch share it, and
-- a second concurrent pointer never becomes a second route.
---@param source string the pointer identity
---@param x number host x
---@param y number host y
---@param forTouch boolean? true when the asking pointer is a real touch
---@return boolean consumed
function FieldState:_pressWorldPointer(source, x, y, forTouch)
  if self._worldCapture ~= nil then
    return false
  end
  if not self:_acceptsWorldPointer(forTouch) then
    return false
  end
  local frame = self._pickFrame
  if frame == nil then
    return false
  end
  if frame.hudRevision ~= (self._closedHudRevision or 0) then
    return false
  end
  local runtimeMap = self.runtime ~= nil and self.runtime.runtimeMap or nil
  if runtimeMap == nil or not matchesPresentedResidentFrame(frame, runtimeMap) then
    return false
  end
  self._worldCapture = { source = source, x = x, y = y, forTouch = forTouch, frame = frame }
  return true
end

-- Tracks a captured world press for the drag threshold: motion between
-- press and release never changes the picked tile (the press frame and
-- press point decide), a drag only cancels the route at release.
---@param source string the pointer identity
---@param x number host x
---@param y number host y
---@return boolean consumed
function FieldState:_moveWorldPointer(source, x, y)
  local capture = self._worldCapture
  if capture == nil or capture.source ~= source then
    return false
  end
  local threshold = FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS
  local dx, dy = x - capture.x, y - capture.y
  if dx * dx + dy * dy > threshold * threshold then
    capture.dragged = true
  end
  return true
end

-- Touch forgiveness policy for the release lane, in host units: visible
-- actors, items, signs, and PCs forgive the most; field-move obstacles,
-- door and stair warps, and hidden items less; the walking partner least.
-- A candidate only wins inside its tolerance capped at the locally
-- projected tile extent, and near ties within the margin keep the exact
-- target instead of guessing between neighbors.
local TOUCH_TOLERANCE_STRONG = 12
local TOUCH_TOLERANCE_MODERATE = 8
local TOUCH_TOLERANCE_WEAK = 5
local TOUCH_TIE_MARGIN = 0.15
local TOUCH_MAX_INSPECTIONS = 12
local TOUCH_FALLBACK_EXTENT = 6

---@param strength string semantic strength from the session classification
---@return number? tolerance in host units
local function touchToleranceForStrength(strength)
  if strength == "strong" then
    return TOUCH_TOLERANCE_STRONG
  end
  if strength == "moderate" then
    return TOUCH_TOLERANCE_MODERATE
  end
  if strength == "weak" then
    return TOUCH_TOLERANCE_WEAK
  end
  return nil
end

---@class FieldStateWorldCapture captured world press with its presented frame
---@field source string pointer source identity
---@field x number captured press x in host units
---@field y number captured press y in host units
---@field forTouch boolean true for real touch releases
---@field dragged boolean? true once the press moved past the drag threshold
---@field frame table<string, unknown> copied presented frame record

---@class FieldStateRankedTouchCandidate one confident nearby candidate with its read-only classification
---@field candidate FieldPickerNearbyCandidate bounded geometry candidate at its verified probe point
---@field classification FieldNavigationClassification read-only semantic classification
---@field score number? distance over effective radius for ranked candidates

-- Deterministic order key for ranked candidates: score first, then the
-- stable target identity, so repeated releases agree.
---@param candidate FieldStateRankedTouchCandidate ranked candidate
---@return string
local function touchCandidateOrderKey(candidate)
  local target = candidate.candidate.target
  if target.kind == "actor" then
    return "actor:" .. tostring(target.actorId)
  end
  return target.kind
    .. ":"
    .. tostring(target.fieldX)
    .. ":"
    .. tostring(target.fieldZ)
    .. ":"
    .. tostring(target.surfaceId)
end

-- Copies one winning geometry target with its selected semantic identity.
-- Hidden discoveries stay neutral: the ordinary raw marker (or no marker
-- when the raw tap had none) travels with the request, never the snapped
-- item position or its identity.
---@param winner FieldStateRankedTouchCandidate ranked winner
---@param raw FieldPickerTarget? exact target at the press
---@return FieldPickerTarget selected target with its assistance descriptor
local function copyTouchTarget(winner, raw)
  local source = winner.candidate.target
  local classification = winner.classification
  local copy = {
    kind = source.kind,
    fieldX = source.fieldX,
    fieldZ = source.fieldZ,
    actorId = source.actorId,
    surfaceId = source.surfaceId,
    cellKey = source.cellKey,
    sourceSurfaceId = source.sourceSurfaceId,
    worldY = source.worldY,
  }
  local hidden = classification.kind == "interaction"
    and type(classification.identity.background) == "table"
    and classification.identity.background.hiddenItem ~= nil
  if hidden then
    if raw ~= nil and type(raw.marker) == "table" then
      local marker = {}
      for key, value in pairs(raw.marker) do
        marker[key] = value
      end
      copy.marker = marker
    else
      copy.marker = nil
    end
    copy.assistance = { kind = "interaction", identity = classification.identity, feedback = "ordinary" }
  else
    if type(source.marker) == "table" then
      local marker = {}
      for key, value in pairs(source.marker) do
        marker[key] = value
      end
      copy.marker = marker
    end
    if classification.kind == "warp" then
      copy.assistance = { kind = "warp", identity = classification.identity, feedback = "entrance" }
    else
      copy.assistance = { kind = "interaction", identity = classification.identity, feedback = "interaction" }
    end
  end
  return copy
end

-- Selects the touch target for a valid captured release: the exact raw
-- target wins whenever it already carries a semantic (visible actor,
-- eligible interaction, intended warp, or terminal); otherwise the bounded
-- nearby candidates are classified nearest-first and the single confident
-- winner carries its selected identity. Anything uncertain keeps the raw
-- target (or no navigation when the raw tap had none). Exactly one
-- submitted request follows; classification never moves, flags, or routes.
---@param capture FieldStateWorldCapture captured world press with its presented frame
---@param raw FieldPickerTarget? exact target at the press
---@param session FieldSession field session owning navigation admission
---@param world FieldPickerWorld resident read queries
---@return FieldPickerTarget? selected target
function FieldState:_selectTouchTarget(capture, raw, session, world)
  -- Inexpensive admission first: an exact visible actor keeps its raw
  -- semantics without any neighborhood query, including noninteractable
  -- actors (classification none still preserves the exact hit). The
  -- player's own sprite is geometrically excluded from picks, so a press
  -- inside its presented rectangle is protected the same way without ever
  -- becoming a route target. Only unprotected ground probes the bounded
  -- neighborhood.
  if raw ~= nil and raw.kind == "actor" then
    return raw
  end
  do
    local facts = capture.frame ~= nil and capture.frame.facts or nil
    local rectangles = type(facts) == "table" and facts.actors or nil
    local ownId = world ~= nil and world.ownActorId or nil
    if type(rectangles) == "table" and type(ownId) == "string" then
      for _, fact in ipairs(rectangles) do
        if
          type(fact) == "table"
          and fact.actorId == ownId
          and type(fact.x0) == "number"
          and type(fact.x1) == "number"
          and type(fact.y0) == "number"
          and type(fact.y1) == "number"
        then
          if capture.x >= fact.x0 and capture.x < fact.x1 and capture.y >= fact.y0 and capture.y < fact.y1 then
            return raw
          end
          break
        end
      end
    end
  end
  if raw ~= nil then
    local rawClassification = session:inspectNavigationTarget(raw)
    if type(rawClassification) == "table" and rawClassification.kind ~= nil and rawClassification.kind ~= "none" then
      return raw
    end
  end
  local candidates = FieldPicker.nearby(capture.frame.facts, capture.x, capture.y, world, raw)
  if type(candidates) ~= "table" or #candidates == 0 then
    return raw
  end
  if #candidates > TOUCH_MAX_INSPECTIONS then
    return raw
  end
  local eligible = {}
  for _, candidate in ipairs(candidates) do
    -- Stacked terrain never snaps across stories: a nearby sample on a
    -- different surface than the raw ground pick is rejected conservatively
    -- instead of selecting whichever floor the sample happened to hit.
    -- Numeric plate equality is not connectivity, so legitimate seam or
    -- slope neighbors on an adjacent connected plate are conservatively
    -- declined for snapping (the exact lane is unaffected); cross-plate
    -- assistance stays deferred to the production resolver and warp
    -- probes. Missing surface identity on either side keeps the candidate
    -- while the resolver still validates the approach. Actor targets
    -- carry their live surface identity, so actors on another floor are
    -- filtered exactly like terrain.
    local candidateSurface = candidate.target ~= nil and candidate.target.surfaceId or nil
    local rawSurface = raw ~= nil and raw.surfaceId or nil
    if type(candidateSurface) == "number" and type(rawSurface) == "number" and candidateSurface ~= rawSurface then
      -- Different resident surface: not the tapped story.
    else
      local classification = session:inspectNavigationTarget(candidate.target)
      if
        type(classification) == "table"
        and (classification.kind == "interaction" or classification.kind == "warp")
        and type(classification.strength) == "string"
        and type(classification.identity) == "table"
      then
        local tolerance = touchToleranceForStrength(classification.strength)
        if tolerance ~= nil then
          local extent = candidate.tileExtent
          if type(extent) ~= "number" or extent <= 0 then
            extent = TOUCH_FALLBACK_EXTENT
          end
          local effective = math.min(tolerance, extent)
          if effective > 0 then
            local score = candidate.distance / effective
            if score <= 1 then
              eligible[#eligible + 1] = { candidate = candidate, classification = classification, score = score }
            end
          end
        end
      end
    end
  end
  if #eligible == 0 then
    return raw
  end
  table.sort(eligible, function(left, right)
    if left.score ~= right.score then
      return left.score < right.score
    end
    return touchCandidateOrderKey(left) < touchCandidateOrderKey(right)
  end)
  if #eligible >= 2 and eligible[2].score - eligible[1].score <= TOUCH_TIE_MARGIN then
    return raw
  end
  return copyTouchTarget(eligible[1], raw)
end

-- Releases a captured world press: a deliberate non-drag release with the
-- same closed-HUD revision, owner, map, and geometry submits exactly one stable
-- target to the session; every stale, dragged, or invalid tail is
-- consumed without a route and never reenters another owner.
---@param source string the pointer identity
---@param x number host x
---@param y number host y
---@return boolean consumed
function FieldState:_releaseWorldPointer(source, x, y)
  local capture = self._worldCapture
  if capture == nil or capture.source ~= source then
    return false
  end
  self._worldCapture = nil
  local threshold = FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS
  local dx, dy = x - capture.x, y - capture.y
  if capture.dragged or dx * dx + dy * dy > threshold * threshold then
    return true
  end
  if capture.frame.hudRevision ~= (self._closedHudRevision or 0) then
    return true
  end
  if not self:_acceptsWorldPointer(capture.forTouch) then
    return true
  end
  local runtime = self.runtime
  if runtime == nil then
    return true
  end
  local runtimeMap = runtime.runtimeMap
  if runtimeMap == nil or not matchesPresentedResidentFrame(capture.frame, runtimeMap) then
    return true
  end
  local viewport = runtime.viewport ~= nil and runtime.viewport.worldViewport or nil
  local filmed = capture.frame.facts.worldViewport
  if viewport == nil or filmed == nil then
    return true
  end
  if
    viewport.x ~= filmed.x
    or viewport.y ~= filmed.y
    or viewport.width ~= filmed.width
    or viewport.height ~= filmed.height
  then
    return true
  end
  local world = self:_pickWorld()
  local raw = FieldPicker.pick(capture.frame.facts, capture.x, capture.y, world)
  local session = runtime.session
  if session == nil or type(session.requestNavigation) ~= "function" then
    return true
  end
  local target = raw
  if capture.forTouch == true then
    target = self:_selectTouchTarget(capture, raw, session, world)
  end
  if target == nil then
    return true
  end
  if session:requestNavigation(target) == false then
    self:_emitHaptic("reject", dialogueHapticSource(capture.source))
    self._navigationHapticSource = nil
  else
    self._navigationHapticSource = dialogueHapticSource(capture.source)
  end
  return true
end

-- Whether one deliberate pointer tap may advance ordinary field dialogue:
-- the battle envelope and every explicit modal owner (application hosts,
-- naming, starter choice, choice host, signpost, menu host, script
-- transition, unpresentable world) decline first, and only the ordinary
-- dialogue modal remains. Roaming freedom is never required here: an
-- open dialogue owns input precisely while the field is not roaming.
---@param forTouch boolean? true when the asking pointer is a real touch
---@return boolean
function FieldState:_dialogueOwnsTap(forTouch)
  if self:_entryCoverActive() then
    return false
  end
  if self:_starterPresentationHolding() then
    return false
  end
  local envelope = self.battleEnvelope
  if envelope ~= nil and type(envelope.ownsInput) == "function" and envelope:ownsInput() then
    return false
  end
  local runtime = self.runtime
  if runtime == nil then
    return false
  end
  local overlayHosts = {
    runtime.applicationHost,
    runtime.pcApplicationHost,
    runtime.martHost,
    runtime.kurtBoxHost,
    runtime.voltorbFlipScriptHost,
  }
  for _, host in ipairs(overlayHosts) do
    if host ~= nil and type(host.isActive) == "function" then
      local ok, active = pcall(function()
        return host:isActive()
      end)
      if ok and active then
        return false
      end
    end
  end
  local naming = runtime.monNaming
  if naming ~= nil and type(naming.isActive) == "function" then
    local ok, active = pcall(function()
      return naming:isActive()
    end)
    if ok and active then
      return false
    end
  end
  local starter = runtime.starterChoice
  if starter ~= nil and type(starter.isActive) == "function" then
    local ok, active = pcall(function()
      return starter:isActive()
    end)
    if ok and active then
      return false
    end
  end
  local dialogue = runtime.dialogue
  if dialogue == nil or type(dialogue.isModal) ~= "function" then
    return false
  end
  local okModal, modal = pcall(function()
    return dialogue:isModal()
  end)
  if not okModal or modal ~= true then
    return false
  end
  -- An explicit choice keeps its own hit regions: tapping outside the
  -- choice rows never synthesizes an Action edge while it is open. This
  -- covers both the live opcode-63 choice and the contextual two-choice
  -- prompt, which owns the same pointer lane through the shared host.
  local yesNoHost = runtime.yesNoHost
  if yesNoHost ~= nil and type(yesNoHost.presentation) == "function" then
    local okChoice, presentation = pcall(function()
      return yesNoHost:presentation()
    end)
    if okChoice and presentation ~= nil then
      return false
    end
  end
  local contextChoice = runtime.contextChoiceProvider
  if contextChoice ~= nil and type(contextChoice.isActive) == "function" then
    local okContext, contextActive = pcall(function()
      return contextChoice:isActive()
    end)
    if okContext and contextActive then
      return false
    end
  end
  local signpost = runtime.signpost
  if signpost ~= nil and type(signpost.isModal) == "function" then
    local okSign, signModal = pcall(function()
      return signpost:isModal()
    end)
    if okSign and signModal then
      return false
    end
  end
  local menuHost = runtime.menuHost
  if menuHost ~= nil and type(menuHost.isModal) == "function" then
    local okMenu, menuModal = pcall(function()
      return menuHost:isModal()
    end)
    if okMenu and menuModal then
      return false
    end
  end
  local transition = runtime.transition
  if transition ~= nil then
    local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
    if transition.phase ~= FieldTransition.PHASES.idle then
      return false
    end
  end
  if type(runtime.destinationWorldPresentable) == "function" and not runtime:destinationWorldPresentable() then
    return false
  end
  local overworld = runtime.overworld
  if overworld ~= nil and type(overworld.isPresent) == "function" and not overworld:isPresent() then
    return false
  end
  -- A real touch needs a touchable surface; an unknown topology cannot
  -- prove the surface untouchable, so only a positively non-touch host
  -- declines the gesture.
  if forTouch == true then
    if not topologyHasTouch(self:_hudTopology()) then
      return false
    end
  end
  return true
end

-- Emits one optional host pulse: presentation-only, never gameplay
-- state, and never allowed to fail into the activating path.
---@param kind string effect kind under emission
---@param source string? originating effect source under emission
function FieldState:_emitHaptic(kind, source)
  local feedback = self._hapticFeedback
  if type(feedback) ~= "function" then
    return
  end
  pcall(feedback, kind, source)
end

-- Captures a primary dialogue tap while ordinary dialogue alone owns
-- input: exactly one gesture owns the lane, shared by mouse and touch,
-- and no world navigation is ever queued from this capture.
---@param source string the pointer identity
---@param x number host x
---@param y number host y
---@param forTouch boolean? true when the asking pointer is a real touch
---@return boolean consumed
function FieldState:_pressDialogueCapture(source, x, y, forTouch)
  if self._dialogueCapture ~= nil then
    return false
  end
  if not self:_dialogueOwnsTap(forTouch) then
    return false
  end
  local runtime = self.runtime
  local dialogue = runtime ~= nil and runtime.dialogue or nil
  local status = dialogue ~= nil and type(dialogue.status) == "function" and dialogue:status() or nil
  local topology = forTouch == true and self:_hudTopology() or nil
  local surface = forTouch == true and touchSurfaceAt(topology, x, y) or nil
  if forTouch == true and surface == nil then
    return false
  end
  self._dialogueCapture = {
    source = source,
    x = x,
    y = y,
    dialogue = dialogue,
    requestGeneration = type(status) == "table" and status.requestGeneration or nil,
    forTouch = forTouch == true,
    surface = surface ~= nil and {
      id = surface.id,
      rect = {
        x = (surface.safeRect or surface.rect).x,
        y = (surface.safeRect or surface.rect).y,
        width = (surface.safeRect or surface.rect).width,
        height = (surface.safeRect or surface.rect).height,
      },
    } or nil,
  }
  return true
end

-- Tracks a captured dialogue tap for the gesture threshold: motion
-- between press and release never advances the dialogue, a drag only
-- cancels the tap at release.
---@param source string the pointer identity
---@param x number host x
---@param y number host y
---@return boolean consumed
function FieldState:_moveDialogueCapture(source, x, y)
  local capture = self._dialogueCapture
  if capture == nil or capture.source ~= source then
    return false
  end
  local threshold = FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS
  local dx, dy = x - capture.x, y - capture.y
  if dx * dx + dy * dy > threshold * threshold then
    capture.dragged = true
  end
  return true
end

-- Releases a captured dialogue tap: a deliberate in-threshold release
-- against the unchanged dialogue owner delivers exactly one ordinary
-- Action edge through the existing input source pair, press first so a
-- same-host-frame release still retains the press edge. Every stale,
-- dragged, or owner-changed tail is consumed without an edge and never
-- routes, opens the menu, or leaks a release into the field.
---@param source string the pointer identity
---@param x number host x
---@param y number host y
---@return boolean consumed
function FieldState:_releaseDialogueCapture(source, x, y)
  local capture = self._dialogueCapture
  if capture == nil or capture.source ~= source then
    return false
  end
  self._dialogueCapture = nil
  if capture.dragged then
    return true
  end
  local threshold = FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS
  local dx, dy = x - capture.x, y - capture.y
  if dx * dx + dy * dy > threshold * threshold then
    return true
  end
  local runtime = self.runtime
  if runtime == nil then
    return true
  end
  local dialogue = runtime.dialogue
  if dialogue == nil or dialogue ~= capture.dialogue then
    return true
  end
  if type(dialogue.isModal) ~= "function" then
    return true
  end
  local okModal, modal = pcall(function()
    return dialogue:isModal()
  end)
  if not okModal or modal ~= true then
    return true
  end
  local status = type(dialogue.status) == "function" and dialogue:status() or nil
  if
    type(status) ~= "table"
    or status.requestGeneration ~= capture.requestGeneration
    or not self:_dialogueOwnsTap(capture.forTouch)
  then
    return true
  end
  if capture.forTouch then
    local topology = self:_hudTopology()
    local surface = touchSurfaceAt(topology, capture.x, capture.y)
    local releaseSurface = touchSurfaceAt(topology, x, y)
    local rect = surface ~= nil and (surface.safeRect or surface.rect) or nil
    local captured = capture.surface
    if
      surface == nil
      or releaseSurface == nil
      or captured == nil
      or rect == nil
      or surface.id ~= captured.id
      or releaseSurface.id ~= captured.id
      or rect.x ~= captured.rect.x
      or rect.y ~= captured.rect.y
      or rect.width ~= captured.rect.width
      or rect.height ~= captured.rect.height
    then
      return true
    end
  end
  local input = runtime.input
  if input == nil or type(input.pressAction) ~= "function" or type(input.releaseAction) ~= "function" then
    return true
  end
  input:pressAction(source)
  input:releaseAction(source)
  self:_emitHaptic("accept", dialogueHapticSource(source))
  return true
end

-- The live script-hosted phone call when one owns the field foreground;
-- nil for every other companion mode or an idle host. The first direct or
-- bundled host reference keeps test doubles and production composition on
-- the same owner.
---@param runtime FieldRuntime?
---@return table<string, unknown>?
local function activeFieldCallHost(runtime)
  if runtime == nil then
    return nil
  end
  local host = runtime.pokegearApplications
  if host == nil and type(runtime.pokegear) == "table" then
    host = (runtime.pokegear --[[@as table<string, unknown>]]).scriptHost
  end
  if type(host) ~= "table" then
    return nil
  end
  if type(host.isActive) ~= "function" or host:isActive() ~= true then
    return nil
  end
  if type(host.isCallActive) ~= "function" or host:isCallActive() ~= true then
    return nil
  end
  return host
end

-- Maps one host pointer point into the phone call window's logical
-- surface through the same fitted placement the call draw consumes.
---@param runtime FieldRuntime?
---@param x number host x
---@param y number host y
---@return number? logicalX
---@return number? logicalY
local function fieldCallLogicalPoint(runtime, x, y)
  local placement = phoneCallPlacement(runtime)
  if placement == nil then
    return nil
  end
  return LayoutGeometry.hostToLogical(placement, x, y)
end

-- Routes a live field-call pointer gesture to the phone input in logical
-- surface coordinates so taps advance the conversation and choice rows hit
-- their drawn bands. The capture owns the release tail even if the call
-- finishes on the press, so the lift never leaks into the field below.
---@param self FieldState
---@param kind "down"|"move"|"up"
---@param source string
---@param x number
---@param y number
---@return boolean consumed
local function dispatchFieldCallPointer(self, kind, source, x, y)
  local capture = self._phoneCallCapture
  if capture ~= nil then
    if kind == "down" then
      if capture.source ~= source and activeFieldCallHost(self.runtime) == capture.host then
        return true
      end
      self._phoneCallCapture = nil
    elseif capture.source ~= source then
      return true
    elseif kind == "move" then
      if activeFieldCallHost(self.runtime) == capture.host then
        local logicalX, logicalY = fieldCallLogicalPoint(self.runtime, x, y)
        if logicalX ~= nil and logicalY ~= nil then
          local input = assert(self.runtime, "field call pointer dispatch requires its runtime").input
          input:pointerMove(source, logicalX, logicalY)
        end
      end
      return true
    elseif kind == "up" then
      self._phoneCallCapture = nil
      if activeFieldCallHost(self.runtime) == capture.host then
        local logicalX, logicalY = fieldCallLogicalPoint(self.runtime, x, y)
        if logicalX ~= nil and logicalY ~= nil then
          local input = assert(self.runtime, "field call pointer dispatch requires its runtime").input
          input:pointerUp(source, logicalX, logicalY)
        end
      end
      return true
    end
  end
  if kind ~= "down" then
    return false
  end
  local host = activeFieldCallHost(self.runtime)
  if host == nil then
    return false
  end
  local input = assert(self.runtime, "field call pointer dispatch requires its runtime").input
  if
    input == nil
    or type(input.pointerDown) ~= "function"
    or type(input.pointerMove) ~= "function"
    or type(input.pointerUp) ~= "function"
  then
    return false
  end
  self._phoneCallCapture = { source = source, host = host }
  local logicalX, logicalY = fieldCallLogicalPoint(self.runtime, x, y)
  if logicalX ~= nil and logicalY ~= nil then
    input:pointerDown(source, logicalX, logicalY)
  end
  return true
end

-- Forgets any in-flight dialogue tap without emitting: modal, battle,
-- geometry, focus, and disposal transitions share this seam.
function FieldState:_clearDialogueCapture()
  if self._dialogueCapture ~= nil then
    self._stalePointerTails[self._dialogueCapture.source] = true
  end
  self._dialogueCapture = nil
end

-- A deliberate pointer tap acknowledges the active signpost through the
-- same Action edge consumed by its retail script task.
function FieldState:_pressSignpostCapture(source, x, y, forTouch)
  if self._signpostCapture ~= nil then
    return false
  end
  local runtime = self.runtime
  local signpost = runtime ~= nil and runtime.signpost or nil
  if signpost == nil or not signpost:isModal() then
    return false
  end
  if forTouch and touchSurfaceAt(self:_hudTopology(), x, y) == nil then
    return false
  end
  self._signpostCapture = {
    source = source,
    x = x,
    y = y,
    signpost = signpost,
    modalGeneration = signpost:status().modalGeneration,
  }
  return true
end

function FieldState:_moveSignpostCapture(source, x, y)
  local capture = self._signpostCapture
  if capture == nil or capture.source ~= source then
    return false
  end
  local dx, dy = x - capture.x, y - capture.y
  if dx * dx + dy * dy > FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS ^ 2 then
    capture.dragged = true
  end
  return true
end

function FieldState:_releaseSignpostCapture(source, x, y)
  local capture = self._signpostCapture
  if capture == nil or capture.source ~= source then
    return false
  end
  self._signpostCapture = nil
  local dx, dy = x - capture.x, y - capture.y
  if capture.dragged or dx * dx + dy * dy > FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS ^ 2 then
    return true
  end
  local runtime = self.runtime
  if runtime == nil then
    return true
  end
  local signpost = runtime.signpost
  if
    signpost == nil
    or signpost ~= capture.signpost
    or not signpost:isModal()
    or signpost:status().modalGeneration ~= capture.modalGeneration
  then
    return true
  end
  local input = assert(runtime.input, "a modal signpost requires field input")
  input:pressAction(source)
  input:releaseAction(source)
  return true
end

-- The poses in which the fishing script still waits for the confirm press:
-- the line is out (cast, including both bite waits) or the bite shows
-- (bite). Every other pose belongs to the message and battle seams.
local FISHING_TAP_POSES = { cast = true, bite = true }

---@param runtime table<string, unknown>?
---@return string? the fishing host's current rod pose, nil with no rod out
local function fishingTapPose(runtime)
  local host = runtime ~= nil and runtime.fishingHost or nil
  if host == nil or type(host.pose) ~= "function" then
    return nil
  end
  local pose = host:pose()
  return type(pose) == "string" and pose or nil
end

-- A deliberate pointer tap while the rod waits for the confirm press
-- acknowledges the fishing script task through the same Action edge a
-- physical button raises, so tap-mode users reel in when the "!" spawns
-- exactly like pad users. Ordinary field dialogue keeps its own lane
-- ahead of this one: the result messages dismiss through it, never here.
---@param source string the pointer identity
---@param x number host x
---@param y number host y
---@param forTouch boolean? true when the asking pointer is a real touch
---@return boolean consumed
function FieldState:_pressFishingCapture(source, x, y, forTouch)
  if self._fishingCapture ~= nil then
    return false
  end
  local runtime = self.runtime
  if runtime == nil or FISHING_TAP_POSES[fishingTapPose(runtime) or ""] ~= true then
    return false
  end
  if forTouch and touchSurfaceAt(self:_hudTopology(), x, y) == nil then
    return false
  end
  self._fishingCapture = {
    source = source,
    x = x,
    y = y,
    host = runtime.fishingHost,
  }
  return true
end

function FieldState:_moveFishingCapture(source, x, y)
  local capture = self._fishingCapture
  if capture == nil or capture.source ~= source then
    return false
  end
  local dx, dy = x - capture.x, y - capture.y
  if dx * dx + dy * dy > FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS ^ 2 then
    capture.dragged = true
  end
  return true
end

function FieldState:_releaseFishingCapture(source, x, y)
  local capture = self._fishingCapture
  if capture == nil or capture.source ~= source then
    return false
  end
  self._fishingCapture = nil
  local dx, dy = x - capture.x, y - capture.y
  if capture.dragged or dx * dx + dy * dy > FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS ^ 2 then
    return true
  end
  local runtime = self.runtime
  if runtime == nil then
    return true
  end
  if runtime.fishingHost ~= capture.host or FISHING_TAP_POSES[fishingTapPose(runtime) or ""] ~= true then
    return true
  end
  local input = runtime.input
  if input == nil or type(input.pressAction) ~= "function" or type(input.releaseAction) ~= "function" then
    return true
  end
  input:pressAction(source)
  input:releaseAction(source)
  return true
end

-- Lifts whatever shortcut a pointer pressed: a held registered slot releases,
-- and the shoes toggle already happened on the press.
---@param source string the pointer identity
---@return boolean consumed
function FieldState:_releaseShortcutTab(source)
  local _, tabPresses = hudCaptures(self)
  local target = tabPresses[source]
  if target == nil then
    return false
  end
  self._shortcutTabPresses[source] = nil
  if target ~= "running_shoes" then
    local input = self.runtime ~= nil and self.runtime.input or nil
    if input ~= nil and type(input.releaseRegisteredSlot) == "function" then
      input:releaseRegisteredSlot(target --[[@as integer]], source)
    end
  end
  return true
end

-- Every mouse/touch edge enters the same field ownership order: battle,
-- closed HUD, ordinary dialogue, world tap, then the field pointer port.
---@param kind "down"|"move"|"up" pointer edge under dispatch
---@param source string stable host pointer identity
---@param x number host x
---@param y number host y
---@param forTouch boolean true for native touch input
---@param ignoreMouseTouch boolean? mouse-move event generated by touch
---@return boolean consumed
local function dispatchFieldPointer(self, kind, source, x, y, forTouch, ignoreMouseTouch)
  if kind ~= "up" and (self:_entryCoverActive() or self:_starterPresentationHolding()) then
    return true
  end
  if kind == "move" and ignoreMouseTouch then
    return true
  end
  if self._stalePointerTails[source] then
    if kind == "down" then
      self._stalePointerTails[source] = nil
    elseif kind == "up" then
      self._stalePointerTails[source] = nil
      return true
    else
      return true
    end
  end
  if dispatchFieldCallPointer(self, kind, source, x, y) then
    return true
  end
  if kind ~= "down" then
    local menuPresses, tabPresses, suppressed = hudCaptures(self)
    if menuPresses[source] ~= nil then
      return kind == "move" and self:_moveClosedHud(source, x, y) or self:_releaseClosedHud(source, x, y)
    end
    if tabPresses[source] ~= nil or suppressed[source] == true then
      if kind == "up" then
        return self:_releaseClosedHud(source, x, y)
      end
      return true
    end
    local dialogueCapture = self._dialogueCapture
    if dialogueCapture ~= nil and dialogueCapture.source == source then
      if kind == "move" then
        return self:_moveDialogueCapture(source, x, y)
      end
      return self:_releaseDialogueCapture(source, x, y)
    end
    local signpostCapture = self._signpostCapture
    if signpostCapture ~= nil and signpostCapture.source == source then
      if kind == "move" then
        return self:_moveSignpostCapture(source, x, y)
      end
      return self:_releaseSignpostCapture(source, x, y)
    end
    local fishingCapture = self._fishingCapture
    if fishingCapture ~= nil and fishingCapture.source == source then
      if kind == "move" then
        return self:_moveFishingCapture(source, x, y)
      end
      return self:_releaseFishingCapture(source, x, y)
    end
    local worldCapture = self._worldCapture
    if worldCapture ~= nil and worldCapture.source == source then
      if kind == "move" then
        return self:_moveWorldPointer(source, x, y)
      end
      return self:_releaseWorldPointer(source, x, y)
    end
  end
  local eventType = kind == "down" and "pointer_down" or kind == "up" and "pointer_up" or "pointer_move"
  if self:_routeBattlePointer(eventType, source, x, y) then
    return true
  end
  local signpost = kind == "down" and self._pressSignpostCapture
    or kind == "move" and self._moveSignpostCapture
    or self._releaseSignpostCapture
  if signpost(self, source, x, y, forTouch) then
    return true
  end
  if kind == "down" and self:_pressCallRing(source, x, y) then
    return true
  end
  local hud = kind == "down" and self._pressClosedHud
    or kind == "move" and self._moveClosedHud
    or self._releaseClosedHud
  if hud(self, source, x, y) then
    return true
  end
  local dialogue = kind == "down" and self._pressDialogueCapture
    or kind == "move" and self._moveDialogueCapture
    or self._releaseDialogueCapture
  if dialogue(self, source, x, y, forTouch) then
    return true
  end
  local fishing = kind == "down" and self._pressFishingCapture
    or kind == "move" and self._moveFishingCapture
    or self._releaseFishingCapture
  if fishing(self, source, x, y, forTouch) then
    return true
  end
  local world = kind == "down" and self._pressWorldPointer
    or kind == "move" and self._moveWorldPointer
    or self._releaseWorldPointer
  if world(self, source, x, y, forTouch) then
    return true
  end
  local input = assert(self.runtime, "field pointer dispatch requires its runtime").input
  local pointer = kind == "down" and input.pointerDown or kind == "move" and input.pointerMove or input.pointerUp
  pointer(input, source, x, y)
  return true
end

---@param x number
---@param y number
---@param button integer
function FieldState:mousepressed(x, y, button, _, _)
  if button == 1 then
    dispatchFieldPointer(self, "down", "mouse:1", x, y, false)
  end
end

---@param x number
---@param y number
---@param istouch boolean
function FieldState:mousemoved(x, y, _, _, istouch)
  dispatchFieldPointer(self, "move", "mouse:1", x, y, false, istouch)
end

---@param x number
---@param y number
---@param button integer
function FieldState:mousereleased(x, y, button, _, _)
  if button == 1 then
    dispatchFieldPointer(self, "up", "mouse:1", x, y, false)
  end
end

---@param x number
---@param y number
function FieldState:wheelmoved(x, y)
  if self:_entryCoverActive() then
    return
  end
  if self:_starterPresentationHolding() then
    return
  end
  local envelope = self.battleEnvelope
  if envelope ~= nil and envelope:ownsInput() then
    return
  end
  self.runtime.input:pointerScroll("mouse", x, y)
end

---@param id unknown
---@param x number
---@param y number
function FieldState:touchpressed(id, x, y)
  dispatchFieldPointer(self, "down", "touch:" .. tostring(id), x, y, true)
end

---@param id unknown
---@param x number
---@param y number
function FieldState:touchmoved(id, x, y)
  dispatchFieldPointer(self, "move", "touch:" .. tostring(id), x, y, true)
end

---@param id unknown
---@param x number
---@param y number
function FieldState:touchreleased(id, x, y)
  dispatchFieldPointer(self, "up", "touch:" .. tostring(id), x, y, true)
end

function FieldState:dispose()
  if self._celebiRenderer ~= nil then
    self._celebiRenderer:dispose()
    self._celebiRenderer = nil
  end
  if self._celebiBlur ~= nil then
    self._celebiBlur:release()
    self._celebiBlur = nil
  end
  self._entryFade = nil
  self._entryAccumulator = 0
  self._incomingCallStartTick = nil
  self._presentedCallRing = nil
  self._phoneCallCapture = nil
  -- The retained lane descriptor only borrows live scene and coverage
  -- owners for the last ordinary draw; dropping it releases those
  -- references with the state instead of pinning a replaced map.
  self._retentionInput = nil
  -- Borrowers release before their owner: the envelope drops its live
  -- screen and removes only its own factory binding while the runtime
  -- binding is still installed; the runtime teardown follows.
  if self.battleEnvelope ~= nil then
    self.battleEnvelope:dispose()
    self.battleEnvelope = nil
  end
  -- Companion borrows return before their session owner tears down: the
  -- runtime disposal below owns the shared image owner.
  if self._pokegearLeases ~= nil and self.runtime ~= nil then
    local pool = assert(self.runtime.imageAssets, "companion borrows return to the shared image owner")
    for path, lease in pairs(self._pokegearLeases) do
      self._pokegearLeases[path] = nil
      pool:release(lease)
    end
  end
  self._pokegearLeases = nil
  self._pokegearImages = nil
  if self._battlePresentationBinding ~= nil and self.runtime ~= nil then
    if type(self.runtime.unbindBattlePresentation) == "function" then
      self.runtime:unbindBattlePresentation(self._battlePresentationBinding)
    end
    self._battlePresentationBinding = nil
  end
  if self._evolutionPresentationBinding ~= nil and self.runtime ~= nil then
    self.runtime:unbindEvolutionPresentation(self._evolutionPresentationBinding)
    self._evolutionPresentationBinding = nil
  end
  self._battleText, self._battleWindows = nil, nil
  self._actorDesiredReady = nil
  self._presentedRuntimeMap = nil
  self._gameplayHoldEngaged = false
  self._starterUiSuspended = false
  self._dialogueGeometry = nil
  self._hoOhBackdropRuntimeMap = nil
  self._fadeCover = nil
  self._terrainItems = nil
  self._transitionItems = nil
  self._lastGeometrySignature = nil
  self._lastCommittedUiScaling = nil
  self.displayContext = nil
  self.presentationOverrides = nil
  if self.worldParts then
    self.worldParts[5] = nil
    self.worldParts[7] = nil
    self.worldParts[8] = nil
    self.worldParts[9] = nil
    self.worldParts[10] = nil
    self.worldParts[11] = nil
    self.worldParts[12] = nil
    self.worldParts[13] = nil
    self.worldParts[14] = nil
    self.worldParts[15] = nil
    self.worldParts[16] = nil
    self.worldParts[19] = nil
  end
  if self._hoOhAppearanceRenderer then
    -- The registry cancels the preparer's jobs before the renderer goes.
    self.runtime.assetNeeds:unregister("field-effect")
    self._hoOhAppearanceRenderer:dispose()
    self._hoOhAppearanceRenderer = nil
  end
  if self._lugiaAppearanceRenderer then
    self._lugiaAppearanceRenderer:dispose()
    self._lugiaAppearanceRenderer = nil
  end
  self.worldActorItems = nil
  self.spriteItems = nil
  self:_clearWorldPointer()
  if self.actorPresentation then
    self.actorPresentation:dispose()
    if self.runtime ~= nil and self.runtime.actorPresentation == self.actorPresentation then
      self.runtime.actorPresentation = nil
    end
    self.actorPresentation = nil
  end
  -- The options presentation binding clears only while still current:
  -- a replaced factory belongs to its own owner. The application host
  -- above already disposed any open child, so no per-open port outlives
  -- the resources below.
  if self.runtime ~= nil and self._optionsPresentationFactory ~= nil then
    if self.runtime.optionsPresentationFactory == self._optionsPresentationFactory then
      self.runtime.optionsPresentationFactory = nil
    end
    self._optionsPresentationFactory = nil
  end
  -- Borrowers release before their owner: pooled renderer and provider
  -- leases return to the session image owner while it is still alive,
  -- and open flows release their icon-preparation interest while the
  -- presentation binding is still installed; the runtime teardown that
  -- disposes the shared image owner runs last.
  if self.presentationResources then
    self.presentationResources:dispose()
    self.presentationResources = nil
  end
  if self.runtime then
    self.runtime:dispose()
    self.runtime = nil
  end
end

return FieldState
