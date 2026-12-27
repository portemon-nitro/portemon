-- Owns the concrete GPU, UI, and field-effect resources used by FieldState.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Errors = require("libs.errors.src.Errors")
local BagCache = require("libs.assets.src.BagCache")
local ApricornBoxAssetCache = require("libs.assets.src.ApricornBoxAssetCache")
local PcCache = require("libs.assets.src.PcCache")
local MartCache = require("libs.assets.src.MartCache")
local BagHeroRenderer = require("libs.hgss.src.presentation.BagHeroRenderer")
local BagRenderer = require("libs.hgss.src.ui.BagRenderer")
local ApricornBoxRenderer = require("libs.hgss.src.ui.ApricornBoxRenderer")
local MartRenderer = require("libs.hgss.src.ui.MartRenderer")
local FieldApplicationIds = require("libs.hgss.src.field.FieldApplicationIds")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local SummaryCache = require("libs.assets.src.SummaryCache")
local SummaryModel = require("libs.hgss.src.ui.SummaryModel")
local SummaryPresentationResources = require("game.hgss.src.field.SummaryPresentationResources")
local SummaryRenderer = require("libs.hgss.src.ui.SummaryRenderer")
local EasyChatPresentationResources = require("game.hgss.src.easychat.EasyChatPresentationResources")
local SafariAreaCustomizerPresentationResources =
  require("game.hgss.src.safari.SafariAreaCustomizerPresentationResources")
local SafariDecorationPresentationResources = require("game.hgss.src.safari.SafariDecorationPresentationResources")
local VoltorbFlipPresentationResources = require("game.hgss.src.voltorbflip.VoltorbFlipPresentationResources")
local AlphInscriptionPresentationResources = require("game.hgss.src.alph.AlphInscriptionPresentationResources")
local PhotoScene = require("game.hgss.src.pc.PhotoScene")
local PhotoSceneRenderer = require("libs.hgss.src.presentation.PhotoSceneRenderer")
local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
local AlphPuzzlePresentationResources = require("game.hgss.src.alph.AlphPuzzlePresentationResources")
local UnownReportPresentationResources = require("game.hgss.src.alph.UnownReportPresentationResources")
local BugContestSwapPresentationResources = require("game.hgss.src.bugcontest.BugContestSwapPresentationResources")
local BerryPotsPresentationResources = require("game.hgss.src.berrypots.BerryPotsPresentationResources")
local PokedexPresentationResources = require("game.hgss.src.pokedex.PokedexPresentationResources")
local FieldPresentationConfig = require("game.hgss.src.field.FieldPresentationConfig")
local FieldMonPictureWindow = require("game.hgss.src.field.FieldMonPictureWindow")
local MonCache = require("libs.assets.src.MonCache")
local FieldMoveCutInBannerAssetCache = require("libs.assets.src.field.FieldMoveCutInBannerAssetCache")
local FieldDialogueRenderer = require("libs.hgss.src.ui.FieldDialogueRenderer")
local FieldWindowRenderer = require("libs.hgss.src.ui.FieldWindowRenderer")
local FieldYesNoRenderer = require("libs.hgss.src.ui.FieldYesNoRenderer")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local Button = require("libs.ui.src.Button")
local NativeDisplay = require("libs.ui.src.NativeDisplay")
local FieldMenuRenderer = require("libs.hgss.src.ui.FieldMenuRenderer")
local FieldSignpostRenderer = require("libs.hgss.src.ui.FieldSignpostRenderer")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local FieldDialogueTheme = require("libs.hgss.src.ui.FieldDialogueTheme")
local FieldStaticEffectRenderer = require("libs.hgss.src.presentation.FieldStaticEffectRenderer")
local FieldActorEmoteRenderer = require("libs.hgss.src.presentation.FieldActorEmoteRenderer")
local FieldTerrainEffectRenderer = require("libs.hgss.src.presentation.FieldTerrainEffectRenderer")
local FieldMoveEffectRenderer = require("libs.hgss.src.presentation.FieldMoveEffectRenderer")
local StoryEffectRenderer = require("libs.hgss.src.presentation.StoryEffectRenderer")

-- The hideout's three source trap kinds, in their own selector order.
local ROCKET_TRAP_KINDS = { "rocket_trap_electric", "rocket_trap_poison", "rocket_trap_rock" }
local GpuAssetPool = require("libs.hgss.src.presentation.GpuAssetPool")
local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")
local StartMenuRenderer = require("libs.hgss.src.ui.StartMenuRenderer")
local FieldCallNoticeRenderer = require("game.hgss.src.field.FieldCallNoticeRenderer")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local StartMenuInterface = require("game.hgss.src.field.StartMenuInterface")
local TrainerCardRenderer = require("libs.hgss.src.ui.TrainerCardRenderer")
local PartyScreenRenderer = require("libs.hgss.src.ui.PartyScreenRenderer")
local PartyCache = require("libs.assets.src.PartyCache")
local MonIconAssetProvider = require("libs.hgss.src.presentation.MonIconAssetProvider")
local ItemIconAssetProvider = require("libs.hgss.src.presentation.ItemIconAssetProvider")
local InputGlyphs = require("libs.hgss.src.ui.InputGlyphs")
local FollowingMonTransitionRenderer = require("libs.hgss.src.presentation.FollowingMonTransitionRenderer")
local PokemonCenterHealRenderer = require("libs.hgss.src.presentation.PokemonCenterHealRenderer")
local NamingScreenRenderer = require("libs.hgss.src.ui.NamingScreenRenderer")
local PcStorageRenderer = require("libs.hgss.src.ui.PcStorageRenderer")
local MailboxRenderer = require("libs.hgss.src.ui.MailboxRenderer")
local MailViewInterface = require("game.hgss.src.pc.MailViewInterface")
local PhotoAlbumRenderer = require("libs.hgss.src.ui.PhotoAlbumRenderer")
local FieldMapNameRenderer = require("game.hgss.src.field.FieldMapNameRenderer")
local OptionsRenderer = require("game.hgss.src.options.OptionsRenderer")
local FieldAreaPreviewRenderer = require("game.hgss.src.field.FieldAreaPreviewRenderer")

---@alias PartyIconPrepare fun(iconKeys: string[]): boolean, string?
---@alias PartyIconCancel fun()
---@alias SummaryPreparationAcquire fun(): table<string, unknown>
---@alias PokedexPreparationAcquire fun(options: table<string, unknown>): table<string, unknown>
---@alias EasyChatPreparationAcquire fun(): table<string, unknown>
---@alias SafariAreaCustomizerPreparationAcquire fun(): table<string, unknown>
---@alias SafariDecorationPreparationAcquire fun(): table<string, unknown>
---@alias VoltorbFlipPreparationAcquire fun(): table<string, unknown>
---@alias AlphInscriptionPreparationAcquire fun(): table<string, unknown>
---@alias PhotoCapturePreparationAcquire fun(): table<string, unknown>
---@alias AlphPuzzlePreparationAcquire fun(puzzleId: integer): table<string, unknown>
---@alias UnownReportPreparationAcquire fun(projection: table<string, unknown>): table<string, unknown>
---@alias BerryPotsPreparationAcquire fun(projection: table<string, unknown>): table<string, unknown>

---@class FieldPresentationResourcesRuntime
---@field cacheFs CacheFs
---@field imageAssets table<string, unknown>? the runtime-owned shared image owner borrowed by menu chrome
---@field presentationDisplay DisplayMeasurement? the live measured display the start menu resolves against
---@field presentationOverrides table<string, table<string, unknown>>? product-root per-case function overrides by application
---@field assetPreparation table<string, unknown>? the runtime-owned preparation worker borrowed by scene owners
---@field decoded table<string, unknown>? the selected decoded CPU owner borrowed by scene owners
---@field derivedAssets table<string, function>? semantic derived-asset host in presented composition
---@field bindPartyIconPreparation fun(runtime: FieldPresentationResourcesRuntime, prepare: PartyIconPrepare, cancel: PartyIconCancel): integer? runtime party preparation binding in presented composition
---@field unbindPartyIconPreparation fun(runtime: FieldPresentationResourcesRuntime, binding: integer)? runtime preparation unbinding in presented composition
---@field bindSummaryPreparation fun(runtime: FieldPresentationResourcesRuntime, acquire: SummaryPreparationAcquire): integer runtime summary preparation binding in presented composition
---@field unbindSummaryPreparation fun(runtime: FieldPresentationResourcesRuntime, binding: integer) runtime summary preparation unbinding in presented composition
---@field bindPokedexPreparation fun(runtime: FieldPresentationResourcesRuntime, acquire: PokedexPreparationAcquire): integer runtime pokedex preparation binding in presented composition
---@field unbindPokedexPreparation fun(runtime: FieldPresentationResourcesRuntime, binding: integer) runtime pokedex preparation unbinding in presented composition
---@field bindEasyChatPreparation fun(runtime: FieldPresentationResourcesRuntime, acquire: EasyChatPreparationAcquire): integer runtime editor preparation binding in presented composition
---@field unbindEasyChatPreparation fun(runtime: FieldPresentationResourcesRuntime, binding: integer) runtime editor preparation unbinding in presented composition
---@field bindSafariAreaCustomizerPreparation fun(runtime: FieldPresentationResourcesRuntime, acquire: SafariAreaCustomizerPreparationAcquire): integer runtime customizer preparation binding in presented composition
---@field unbindSafariAreaCustomizerPreparation fun(runtime: FieldPresentationResourcesRuntime, binding: integer) runtime customizer preparation unbinding in presented composition
---@field bindSafariDecorationPreparation fun(runtime: FieldPresentationResourcesRuntime, acquire: SafariDecorationPreparationAcquire): integer runtime decoration preparation binding in presented composition
---@field unbindSafariDecorationPreparation fun(runtime: FieldPresentationResourcesRuntime, binding: integer) runtime decoration preparation unbinding in presented composition
---@field bindVoltorbFlipPreparation fun(runtime: FieldPresentationResourcesRuntime, acquire: VoltorbFlipPreparationAcquire): integer runtime card game preparation binding in presented composition
---@field unbindVoltorbFlipPreparation fun(runtime: FieldPresentationResourcesRuntime, binding: integer) runtime card game preparation unbinding in presented composition
---@field bindAlphInscriptionPreparation fun(runtime: FieldPresentationResourcesRuntime, acquire: AlphInscriptionPreparationAcquire): integer runtime inscription preparation binding in presented composition
---@field unbindAlphInscriptionPreparation fun(runtime: FieldPresentationResourcesRuntime, binding: integer) runtime inscription preparation unbinding in presented composition
---@field bindPhotoCapturePreparation fun(runtime: FieldPresentationResourcesRuntime, acquire: PhotoCapturePreparationAcquire): integer runtime capture preparation binding in presented composition
---@field unbindPhotoCapturePreparation fun(runtime: FieldPresentationResourcesRuntime, binding: integer) runtime capture preparation unbinding in presented composition
---@field bindAlphPuzzlePreparation fun(runtime: FieldPresentationResourcesRuntime, acquire: AlphPuzzlePreparationAcquire): integer runtime puzzle preparation binding in presented composition
---@field unbindAlphPuzzlePreparation fun(runtime: FieldPresentationResourcesRuntime, binding: integer) runtime puzzle preparation unbinding in presented composition
---@field bindUnownReportPreparation fun(runtime: FieldPresentationResourcesRuntime, acquire: UnownReportPreparationAcquire): integer runtime report preparation binding in presented composition
---@field unbindUnownReportPreparation fun(runtime: FieldPresentationResourcesRuntime, binding: integer) runtime report preparation unbinding in presented composition
---@field bindBerryPotsPreparation fun(runtime: FieldPresentationResourcesRuntime, acquire: BerryPotsPreparationAcquire): integer runtime planter preparation binding in presented composition
---@field unbindBerryPotsPreparation fun(runtime: FieldPresentationResourcesRuntime, binding: integer) runtime planter preparation unbinding in presented composition
---@field bindMailPreparation fun(runtime: FieldPresentationResourcesRuntime, prepare: fun(status: table<string, unknown>): boolean, string?): integer runtime Mail preparation binding in presented composition
---@field unbindMailPreparation fun(runtime: FieldPresentationResourcesRuntime, binding: integer) runtime Mail preparation unbinding in presented composition
---@field easyChatCatalog table<string, unknown>? the shared word catalog behind Mail reads
---@field monService table<string, unknown>? the live party mon service behind idle selector prediction
---@field monCatalog table<string, unknown>? the resolved mon catalog borrowed by pokedex composition
---@field versionId string? the selected game version behind the private photo scene
---@field mapLoader FieldMapLoader? the live field map loader borrowed by the private photo scene
---@field cameraProfiles table<string, unknown>? the destination camera profiles borrowed by the private photo scene
---@field pokedexCatalog table<string, unknown>? the borrowed generated dex catalog behind pokedex composition
---@field messageProvider table<string, unknown>? the borrowed field message provider
---@field audio table<string, unknown>? the borrowed field audio owner
---@field uiManifest table<string, unknown>
---@field inputProfile table<string, function>? borrowed host input record for the badge resolver
---@field closedHudPlan fun(self: FieldPresentationResources, usable: LayoutGeometry.Rect, registeredCount: integer, shoesVisible: boolean, slideOffset: integer, menuProfile: table<string, unknown>?, menuVisible: boolean): ClosedHudPlan? resolved field HUD geometry
---@field drawFieldShortcuts fun(self: FieldPresentationResources, shortcuts: FieldShortcuts, plan: ClosedHudPlan) draw controls from the shared plan
---@field playerData table<string, unknown> the validated profile/options authority
---@field windowStyles FieldWindowStyles
---@field fieldEntryManifest FieldEntryAssetCache.Manifest? the compiled map-name banner skins, palettes, and eligibility
---@field fieldEntranceIndicatorAsset table<string, unknown>
---@field fieldEmoteModels table<string, table<string, unknown>>
---@field fieldEffectAssets table<string, unknown>
---@field _flyCutInAssets table<string, unknown>
---@field _flyCutInImages table<string, love.Image>
---@field fieldTerrainEffectController FieldTerrainEffectController
---@field followerTransitionDefinition table<string, unknown>?
---@field followingMonTransition FollowingMonTransitionController?
---@field pokemonCenterHeal PokemonCenterHealFlow? active healing choreography
---@field pokemonCenterHealDefinition table<string, unknown>? generated healing-ball asset definition
---@field gymMechanism GymMechanism? the runtime mechanism whose presented source props this composition owns
---@field rocketHideoutEffects RocketHideoutEffects? the runtime hideout effects whose presented trap this composition owns
---@field lighthouseLightUp LighthouseLightUp? the runtime lighthouse light-up whose presented beam this composition owns
---@field legendEventScene LegendEventScene? the runtime legend scenes whose presented parts and montage this composition owns
---@field pokemonCareHost PokemonCareScriptHost? the runtime's script-owned care child host
---@field bindPokemonCarePresentation fun(runtime: FieldPresentationResourcesRuntime, acquire: fun(request: table<string, unknown>): table<string, unknown>): integer runtime care preparation binding in presented composition
---@field unbindPokemonCarePresentation fun(runtime: FieldPresentationResourcesRuntime, binding: integer) runtime care preparation unbinding in presented composition

---@class FieldPresentationResources
---@field cacheFs CacheFs generated asset filesystem
---@field uiManifest table<string, unknown> validated field UI manifest
---@field inputProfile table<string, function>? borrowed host input record for the badge resolver
---@field _inputGlyphs InputGlyphs? prepared badge resolver
---@field _inputGlyphLease ImageAssetPoolLease? shared image lease, released on dispose
---@field _inputGlyphToken integer? shared image preparation request
---@field _menuBadgeQuad { key: string, lease: ImageAssetPoolLease, quad: love.Quad }? cached badge viewport for the closed menu
---@field renderer FieldRenderer?
---@field windowRenderer FieldWindowRenderer? the one shared frame-strip atlas owner lent to dialogue rendering
---@field applicationFrameIndex integer? the snapshotted player-owned frame choice for application borders
---@field _seenFrameIndex integer? the last committed frame observed by option synchronization
---@field dialogueRenderer FieldDialogueRenderer?
---@field yesNoRenderer FieldYesNoRenderer
---@field menuRenderer FieldMenuRenderer
---@field signpostRenderer FieldSignpostRenderer?
---@field startMenuRenderer StartMenuRenderer?
---@field _shortcutLayout ApplicationPresentation? the start menu's layout resolution, giving the closed-menu shortcuts the menu's scale
---@field _measureDisplay fun(): DisplayMeasurement the live display facts the start menu resolves against
---@field _callNoticeRenderer FieldCallNoticeRenderer? the lazily built incoming-call notice
---@field trainerCardRenderer TrainerCardRenderer?
---@field partyScreenRenderer PartyScreenRenderer?
---@field partyManifest table<string, unknown> validated native party-screen presentation geometry
---@field monIconProvider MonIconAssetProvider? the one shared party-icon demand owner for the state lifetime
---@field namingRenderer NamingScreenRenderer? lazily owned script naming renderer
---@field namingIconQuads table<string, table<integer, unknown>> prepared mon icon frames borrowed from the provider
---@field _imagePool table<string, unknown>? borrowed shared generated-image owner behind icons, Summary, and PC visuals
---@field _presentationRuntime FieldPresentationResourcesRuntime? borrowed runtime owning the party preparation binding
---@field _partyIconBinding integer? installed preparation binding identity
---@field _summaryBinding integer? installed summary preparation binding identity
---@field summaryResources SummaryPresentationResources? the one field-owned summary preparation leaf
---@field summaryRenderer SummaryRenderer? the one real summary pane renderer
---@field summaryManifest table<string, unknown>? validated generated Summary family
---@field _optionsRenderer OptionsRenderer? the one retained per-open options resource owner
---@field _pokedexBinding integer? installed pokedex preparation binding identity
---@field pokedexResources PokedexPresentationResources? the one lazily owned field pokedex preparation leaf
---@field _easyChatBinding integer? installed editor preparation binding identity
---@field _safariAreaCustomizerBinding integer? installed customizer preparation binding identity
---@field _safariDecorationBinding integer? installed decoration preparation binding identity
---@field _voltorbFlipBinding integer? installed card game preparation binding identity
---@field _mailBinding integer? installed Mail preparation binding identity
---@field easyChatResources EasyChatPresentationResources? the one lazily owned field editor preparation leaf
---@field safariAreaCustomizerResources SafariAreaCustomizerPresentationResources? the one lazily owned field customizer preparation leaf
---@field safariDecorationResources SafariDecorationPresentationResources? the one lazily owned field decoration preparation leaf
---@field voltorbFlipResources VoltorbFlipPresentationResources? the one lazily owned field card game preparation leaf
---@field _alphInscriptionBinding integer? installed inscription preparation binding identity
---@field alphInscriptionResources AlphInscriptionPresentationResources? the one lazily owned field inscription preparation leaf
---@field _photoCaptureBinding integer? installed capture preparation binding identity
---@field _photoCaptureLease table<string, unknown>? the one active capture lease
---@field _alphPuzzleBinding integer? installed puzzle preparation binding identity
---@field alphPuzzleResources AlphPuzzlePresentationResources? the one lazily owned field puzzle preparation leaf
---@field _unownReportBinding integer? installed report preparation binding identity
---@field unownReportResources UnownReportPresentationResources? the one lazily owned field report preparation leaf
---@field bugContestSwapResources BugContestSwapPresentationResources? the one lazily owned catch comparison preparation leaf
---@field _berryPotsBinding integer? installed planter preparation binding identity
---@field berryPotsResources BerryPotsPresentationResources? the one lazily owned field planter preparation leaf
---@field _pokemonCareBinding integer? installed care presentation binding identity
---@field pokemonCareResources PokemonCarePresentationResources? the one care presentation leaf
---@field itemIconProvider ItemIconAssetProvider the one shared bag item-icon atlas
---@field _apricornBoxRenderer ApricornBoxRenderer? owned source graphics and row renderer
---@field _blendWorkshopTextReady boolean? the bounded field glyph repertoire was prepared for workshop palette text
---@field _battleText table<string, unknown>? memoized battle-style text services
---@field _battleWindows table<string, unknown>? memoized battle-style window services
---@field heroRenderer BagHeroRenderer the one bag hero model renderer borrowed by the bag renderer
---@field bagRenderer BagRenderer the one field-bag pane renderer
---@field bagManifest table<string, unknown> validated native bag presentation geometry
---@field pcManifest table<string, unknown> validated PC manifest borrowed by its application renderers
---@field storageRenderer PcStorageRenderer PC Storage renderer (borrows the shared image owner)
---@field mailboxRenderer MailboxRenderer Mailbox renderer (borrows the shared image owner)
---@field photoAlbumRenderer PhotoAlbumRenderer Photo Album renderer (borrows the shared image owner)
---@field martRenderer MartRenderer? owned source-layered mart background and prompt images
---@field followingMonTransitionRenderer FollowingMonTransitionRenderer? transient follower-transition presentation (nil without the generated definition)
---@field pokemonCenterHealRenderer PokemonCenterHealRenderer? transient healing-ball presentation
---@field textRenderer FieldTextRenderer?
---@field inscriptionTextRenderer FieldTextRenderer? lazily owned Unown-font (font 3) renderer for font-selected prints and the chamber inscription
---@field phoneNameTextRenderer FieldTextRenderer? the borrowed phone-list name renderer (the battle menu renderer at source font 4)
---@field fieldEntryManifest FieldEntryAssetCache.Manifest? the compiled map-name banner source for the skin lease
---@field bannerRenderer FieldMapNameRenderer? the borrowed map-name banner renderer
---@field _bannerSkin { image: love.Image, palette: FieldEntryAssetCache.BannerTextPalette }? the one retained banner skin
---@field _bannerSkinKey integer? the style of the retained banner skin
---@field areaPreviewRenderer FieldAreaPreviewRenderer? the borrowed area-preview draw leaf
---@field _previewImage love.Image? the one retained selected area-preview image
---@field _previewImageKey string? the semantic key of the retained area-preview image
---@field _fieldMoveCutInManifest FieldMoveCutInBannerAssetCache.Manifest?
---@field _fieldMovePortraitManifest table<string, unknown>?
---@field _storagePortraitManifest table<string, unknown>? cached Storage info portrait manifest
---@field _storagePortraitManifestLoaded boolean? pins the one Storage portrait manifest read per presentation lifetime
---@field _fieldMoveCutInImage love.Image?
---@field _fieldMoveCutInPortraitReceipt { id: integer, image: love.Image, quad: love.Quad, width: integer, height: integer }?
---@field battleTextRenderers table<string, FieldTextRenderer>?
---@field fieldEntranceIndicatorPool GpuAssetPool?
---@field fieldEntranceIndicatorRenderer FieldStaticEffectRenderer?
---@field fieldSurfRenderer FieldStaticEffectRenderer?
---@field surfPresentation table<string, unknown>
---@field fieldEmotePool GpuAssetPool?
---@field fieldEmoteRenderer FieldActorEmoteRenderer?
---@field fieldTerrainEffectRenderer FieldTerrainEffectRenderer?
---@field fieldMoveEffectRenderer FieldMoveEffectRenderer?
---@field flashDarknessRenderer FieldStaticEffectRenderer?
---@field exactFogRenderer FieldRenderer? exact compositor used while a translucent fog-exempt overlay owns the fog gate (the retail Flash aperture, the Ecruteak Gym candle spots)
---@field _flyCutInAssets { trainers: table<string, table<string, unknown>>, flyer: table<string, unknown> }?
---@field gymMechanismRenderer StoryEffectRenderer?
---@field presenters table<string, FieldPresentationApplicationPresenter>? the per-instance application presenter map
---@field _warmPartyRevision integer? last observed live party revision behind the idle selector memo
---@field _warmPortraitSelectors string[]? predicted non-egg portrait selectors in stable slot order
---@field endingTradeKindIds table<string, integer>? in-game trade identities by record species
---@field _warmNext string? next idle owner to progress first, summary or pokedex
---@field _applicationWarmupFailure string? last idle staging diagnostic, never a demand failure
local FieldPresentationResources = {}
FieldPresentationResources.__index = FieldPresentationResources

---@alias FieldPresentationApplicationPresenter fun(presentation: table<string, unknown>?, runtime: FieldRuntime?)

-- The explicit per-instance application presenter map: every presentable
-- application id resolves to the concrete renderer draw over resources this
-- owner holds. Presenters borrow those resources; they never acquire or
-- release them. An id without a presenter is a composition error, never a
-- fallback to another application surface.
-- Draws every published outer frame through the shared selected-frame owner
-- after application content: one logical scope per frame record, the
-- border-only selected frame, never content or host pixels. The application body
-- sits fully inside the exterior frame room, so no body pixel hides beneath
-- frame art. Plans without frames draw
-- nothing extra.
---@param graphics table<string, unknown> host graphics namespace
---@param owner FieldPresentationResources
---@param plan table<string, unknown> the resolved application plan
local function drawApplicationFrames(graphics, owner, plan)
  local frames = assert(plan and plan.frames, "application frame drawing requires the resolved plan frames")
  if #frames == 0 then
    return
  end
  local window = assert(owner.windowRenderer, "field presentation owns no window renderer")
  local frameIndex = assert(owner.applicationFrameIndex, "field presentation owns no application frame index")
  assert(type(graphics) == "table", "application frame drawing requires its graphics namespace")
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

-- Shared narrow dispatch for the original blend workshop plan at both
-- nested and registered entry seams: draws the accepted plan with the
-- borrowed field text renderer and host graphics, never the legacy Box
-- renderer. Frame painting stays with each caller's existing step.
---@param owner FieldPresentationResources
---@param graphics table<string, unknown> host graphics namespace
---@param status table<string, unknown> accepted status carrying presentation
---@param plan table<string, unknown> accepted application plan
local function drawBlendWorkshopPlan(owner, graphics, status, plan)
  ApplicationPresentation.draw(graphics, {
    graphics = graphics,
    textRenderer = owner.textRenderer,
  }, status, plan)
end

---@param owner FieldPresentationResources
---@return table<string, FieldPresentationApplicationPresenter>
local function buildPresenters(owner)
  -- The party wait screen is reachable from either menu-flow host: the
  -- bag opens party targets for Use/Give, so a pending party child must
  -- draw nothing through the bag application too; failure raises its cause.
  -- Drawing never invokes icon getters, so no draw ever acquires resources.
  ---@param presentation table<string, unknown>?
  ---@return boolean handled
  local function drawPartyWait(presentation)
    local state = presentation and presentation.preparationState
    if state ~= "pending" and state ~= "failed" then
      return false
    end
    if state == "failed" then
      error("party icon preparation failed: " .. tostring(assert(presentation).preparationError), 0)
    end
    return true
  end
  ---@param hostGraphics table<string, unknown>
  ---@param status table<string, unknown>
  ---@param plan table<string, unknown>
  local function drawPartyPlan(hostGraphics, status, plan)
    ApplicationPresentation.draw(hostGraphics, {
      graphics = hostGraphics,
      partyScreenRenderer = assert(owner.partyScreenRenderer, "party screen renderer is unavailable"),
      icons = assert(owner.monIconProvider, "party icon provider is unavailable"),
      text = assert(owner.textRenderer, "party text renderer is unavailable"),
    }, status, plan)
  end
  -- The summary wait screen covers the wrapper-owned preparation state:
  -- pending draws only the host preparation cover, failure shows the
  -- explicit cause with cancellation. Drawing never invokes bundle
  -- getters, so no draw ever acquires resources.
  ---@param presentation table<string, unknown>?
  ---@return boolean handled
  local function drawSummaryWait(presentation)
    local state = presentation and presentation.preparationState
    if state ~= "pending" and state ~= "failed" then
      return false
    end
    local plan = presentation and presentation.presentation
    local inputKey = type(plan) == "table" and plan.inputKey or nil
    if inputKey ~= "summary" and inputKey ~= "summary-inactive" then
      return false
    end
    if state == "failed" then
      error("summary preparation failed: " .. tostring(assert(presentation).preparationError), 0)
    end
    return true
  end
  ---@param hostGraphics table<string, unknown>
  ---@param status table<string, unknown>
  ---@param plan table<string, unknown>
  local function drawSummaryPlan(hostGraphics, status, plan)
    local resources = {
      graphics = hostGraphics,
      summaryRenderer = assert(owner.summaryRenderer, "summary renderer is unavailable"),
    }
    if plan.inputKey == "summary" then
      resources.summaryBundle = assert(status.resources, "the summary plan carries its ready bundle")
    end
    ApplicationPresentation.draw(hostGraphics, resources, status, plan)
  end
  ---@param hostGraphics table<string, unknown>
  ---@param status table<string, unknown>
  ---@param plan table<string, unknown>
  local function drawBagPlan(hostGraphics, status, plan)
    ApplicationPresentation.draw(hostGraphics, {
      graphics = hostGraphics,
      bagRenderer = assert(owner.bagRenderer, "bag renderer is unavailable"),
      heroRenderer = assert(owner.heroRenderer, "bag hero renderer is unavailable"),
      icons = assert(owner.itemIconProvider, "bag icon provider is unavailable"),
      text = assert(owner.textRenderer, "bag text renderer is unavailable"),
    }, status, plan)
  end
  ---@param hostGraphics table<string, unknown>
  ---@param transition table<string, unknown>?
  ---@param plan table<string, unknown>?
  local function drawMenuFlowTransition(hostGraphics, transition, plan)
    if transition == nil then
      return
    end
    local phase = assert(transition.phase, "menu transitions carry a semantic phase")
    local coefficient = assert(transition.brightnessCoefficient, "menu transitions carry their brightness coefficient")
    assert(
      type(coefficient) == "number" and coefficient % 1 == 0 and coefficient >= 0 and coefficient <= 16,
      "menu brightness coefficients stay in 0..16"
    )
    local inputKey
    local panes
    if phase == "app_exit" then
      if transition.panes ~= nil then
        inputKey = assert(transition.inputKey, "the completed app exit retains its app role")
        panes = transition.panes
      else
        local activePlan = assert(plan, "an app exit draws over the outgoing child plan")
        inputKey = assert(activePlan.inputKey, "the outgoing plan names its app")
        panes = assert(activePlan.panes, "the outgoing plan carries its panes")
      end
    else
      assert(phase == "menu_return", "menu transitions use an app exit or menu return phase")
      inputKey = assert(transition.inputKey, "menu return retains its plan role")
      panes = assert(transition.panes, "menu return retains pane placements")
    end
    if
      inputKey == "bag-inactive"
      or inputKey == "party-inactive"
      or inputKey == "summary-inactive"
      or inputKey == "blend-workshop-inactive"
    then
      return
    end
    local mainId, subId
    local summaryExit = false
    if inputKey == "bag" then
      mainId, subId = "interaction", "hero"
    elseif inputKey == "party" then
      mainId, subId = "content", "detail"
    elseif inputKey == "summary" then
      mainId, subId = "main", "sub"
      summaryExit = true
    elseif inputKey == "evolution" then
      -- The menu-opened evolution scene presents one single-screen body
      -- pane like the start menu, never the dual main/sub pair, so its
      -- transitions dim that one pane.
      mainId, subId = "content", nil
      summaryExit = true
    elseif inputKey == "apricorn-box" then
      mainId, subId = "lower", "upper"
    elseif inputKey == "blend-workshop" then
      mainId, subId = "main", nil
      summaryExit = true
    else
      error("menu transitions cannot present plan " .. tostring(inputKey), 0)
    end
    local mainPane, subPane
    for _, pane in ipairs(panes) do
      if pane.id == mainId then
        assert(mainPane == nil, "a menu plan has one main pane")
        mainPane = pane
      elseif pane.id == subId then
        assert(subPane == nil, "a menu plan has one sub pane")
        subPane = pane
      end
    end
    assert(mainPane ~= nil or #panes == 0, "an active menu plan carries its main pane")
    local function drawBrightness(pane)
      if pane == nil then
        return
      end
      LogicalSurface.draw(hostGraphics, assert(pane.placement, "menu panes carry placements"), function()
        hostGraphics.setColor(0, 0, 0, coefficient / 16)
        hostGraphics.rectangle("fill", 0, 0, 256, 192)
      end)
    end
    if phase == "app_exit" then
      if summaryExit then
        drawBrightness(mainPane)
        drawBrightness(subPane)
        return
      end
      local step = assert(transition.step, "app exit carries its source shutter step")
      assert(type(step) == "number" and step % 1 == 0 and step >= 0 and step <= 6, "shutter steps stay in 0..6")
      if mainPane ~= nil then
        LogicalSurface.draw(hostGraphics, assert(mainPane.placement, "menu main pane carries its placement"), function()
          local edge = 16 * step
          hostGraphics.setColor(0, 0, 0, 1)
          hostGraphics.rectangle("fill", 0, 0, 256, edge)
          hostGraphics.rectangle("fill", 0, 192 - edge, 256, edge)
        end)
      end
      drawBrightness(subPane)
    else
      drawBrightness(mainPane)
      drawBrightness(subPane)
    end
  end
  -- Both menu applications run the shared Bag/Party flow, whose single
  -- live child follows the active page: the bag hosts party targets for
  -- Use/Give, the party hosts the bag picker for Give, and either hosts
  -- the native Summary child. Dispatch on the resolved child plan,
  -- never the application id, so a cross-page child draws through its
  -- own renderer with its own providers. A plan outside the owned
  -- bag/party/summary set is a composition error, never a fallback to
  -- another application surface.
  ---@param presentation table<string, unknown>?
  ---@param applicationId string
  ---@param runtime FieldRuntime?
  local function drawMenuFlow(presentation, applicationId, runtime)
    local transition = presentation and presentation.transition
    if transition ~= nil and transition.phase == "menu_return" then
      local hostGraphics = love and love.graphics
      assert(type(hostGraphics) == "table", applicationId .. " drawing requires its host graphics namespace")
      drawMenuFlowTransition(hostGraphics, transition, nil)
      return
    end
    if drawSummaryWait(presentation) then
      if transition ~= nil then
        local hostGraphics = love and love.graphics
        assert(type(hostGraphics) == "table", applicationId .. " drawing requires its host graphics namespace")
        local status = assert(presentation, "the summary wait screen carries its presentation status")
        local plan = assert(status.presentation, "the summary wait carries its resolved pane plan")
        drawMenuFlowTransition(hostGraphics, transition, plan)
      end
      return
    end
    if drawPartyWait(presentation) then
      if transition ~= nil then
        local hostGraphics = love and love.graphics
        assert(type(hostGraphics) == "table", applicationId .. " drawing requires its host graphics namespace")
        local status = assert(presentation, "the party wait screen carries its presentation status")
        local plan = assert(status.presentation, "the party wait carries its resolved pane plan")
        drawMenuFlowTransition(hostGraphics, transition, plan)
      end
      return
    end
    local status = assert(presentation, "the " .. applicationId .. " application presents its status")
    local plan = assert(status.presentation, "the " .. applicationId .. " application presents its plan")
    local hostGraphics = love and love.graphics
    assert(type(hostGraphics) == "table", applicationId .. " drawing requires its host graphics namespace")
    local inputKey = assert(plan.inputKey, "the " .. applicationId .. " application presents its plan input key")
    if inputKey == "bag" or inputKey == "bag-inactive" then
      drawBagPlan(hostGraphics, status, plan)
    elseif inputKey == "party" or inputKey == "party-inactive" then
      drawPartyPlan(hostGraphics, status, plan)
    elseif inputKey == "summary" or inputKey == "summary-inactive" then
      drawSummaryPlan(hostGraphics, status, plan)
    elseif inputKey == "apricorn-box" or inputKey == "apricorn-box-inactive" then
      ApplicationPresentation.draw(hostGraphics, {
        graphics = hostGraphics,
        apricornBoxRenderer = owner:getApricornBoxRenderer(),
      }, status, plan)
    elseif inputKey == "blend-workshop" or inputKey == "blend-workshop-inactive" then
      drawBlendWorkshopPlan(owner, hostGraphics, status, plan)
    elseif inputKey == "mail-view" or inputKey == "mail-view-inactive" then
      -- Native MailView panes draw through the shared stationery
      -- renderer with no generic outer frame: the source chrome is
      -- already self-framed.
      local view = assert(status.view, "the MailView application presents its detached view")
      local geometry = MailViewInterface.TEXT
      local renderer = assert(owner.mailboxRenderer, "MailView drawing borrows its owned renderer")
      for _, pane in ipairs(plan.panes) do
        LogicalSurface.draw(hostGraphics, pane.placement, function()
          renderer:drawMailPane(view, pane.id, {
            textRenderer = assert(owner.textRenderer, "MailView drawing borrows the field text renderer"),
            windowRenderer = assert(owner.windowRenderer, "MailView drawing borrows the shared field-window renderer"),
            monIconProvider = assert(owner.monIconProvider, "MailView drawing borrows the shared mon icon provider"),
            applicationFrameIndex = assert(owner.applicationFrameIndex, "MailView drawing borrows the selected frame"),
            mailViewGeometry = geometry,
          })
        end)
      end
    elseif inputKey == "mailbox" or inputKey == "mailbox-inactive" then
      -- The Party menu's Mail read and confirmation leaves are the same
      -- Mailbox surfaces the PC child draws: one fitted native pane.
      ApplicationPresentation.draw(hostGraphics, {
        graphics = hostGraphics,
        mailViewGeometry = MailViewInterface.TEXT,
        mailboxRenderer = assert(owner.mailboxRenderer, "Mailbox drawing borrows its owned renderer"),
        monIconProvider = assert(owner.monIconProvider, "Mailbox drawing borrows the shared mon icon provider"),
        itemIconProvider = assert(owner.itemIconProvider, "Mailbox drawing borrows the shared item icon provider"),
        textRenderer = assert(owner.textRenderer, "Mailbox drawing borrows the field text renderer"),
        windowRenderer = assert(owner.windowRenderer, "Mailbox drawing borrows the shared field-window renderer"),
        applicationFrameIndex = assert(owner.applicationFrameIndex, "Mailbox drawing borrows the selected frame"),
      }, status, plan)
    elseif inputKey == "evolution" then
      local text, windows = owner:battleDrawServices(assert(runtime, "evolution drawing borrows the field runtime"))
      ApplicationPresentation.draw(hostGraphics, {
        graphics = hostGraphics,
        text = text,
        windows = windows,
        summaryRenderer = assert(owner.summaryRenderer, "evolution drawing borrows the Summary renderer"),
      }, status, plan)
    elseif inputKey == "easy-chat" or inputKey == "easy-chat-inactive" then
      owner:drawEasyChat(status)
    elseif inputKey == "alph-puzzle" or inputKey == "alph-puzzle-inactive" then
      owner:drawAlphPuzzle(status)
    elseif inputKey == "unown-report" or inputKey == "unown-report-inactive" then
      owner:drawUnownReport(status)
    elseif inputKey == "berry-pots" or inputKey == "berry-pots-inactive" then
      owner:drawBerryPots(status)
    elseif inputKey == "safari-area-customizer" or inputKey == "safari-area-customizer-inactive" then
      owner:drawSafariAreaCustomizer(status)
    elseif inputKey == "safari-decoration" or inputKey == "safari-decoration-inactive" then
      owner:drawSafariDecoration(status)
    else
      error("the " .. applicationId .. " application cannot present plan " .. tostring(inputKey), 0)
    end
    drawMenuFlowTransition(hostGraphics, status.transition, plan)
    drawApplicationFrames(hostGraphics, owner, plan)
  end
  local function drawPokemon(presentation, runtime)
    drawMenuFlow(presentation, FieldApplicationIds.POKEMON, runtime)
  end
  local function drawTrainerCard(presentation, _)
    local status = assert(presentation, "the card application presents its status")
    local plan = assert(status.presentation, "the card application presents its plan")
    local hostGraphics = love and love.graphics
    assert(type(hostGraphics) == "table", "card drawing requires its host graphics namespace")
    ApplicationPresentation.draw(hostGraphics, {
      graphics = hostGraphics,
      trainerCardRenderer = assert(owner.trainerCardRenderer, "trainer card renderer is unavailable"),
      text = assert(owner.textRenderer, "card text renderer is unavailable"),
    }, status, plan)
    drawApplicationFrames(hostGraphics, owner, plan)
  end
  local function drawBag(presentation, runtime)
    drawMenuFlow(presentation, FieldApplicationIds.BAG, runtime)
  end
  local function drawBerryPots(presentation, runtime)
    drawMenuFlow(presentation, FieldApplicationIds.BERRY_POTS, runtime)
  end
  -- The pokedex presenter draws the committed whole bundle through the
  -- resolved plan: pending initial state keeps the existing host cover
  -- and the failed state surfaces its cause. Drawing never prepares.
  ---@param presentation table<string, unknown>?
  local function drawPokedex(presentation, _)
    local status = assert(presentation, "the pokedex application presents its status")
    local plan = assert(status.presentation, "the pokedex application presents its plan")
    local assets = status.assets
    if assets == nil then
      if status.preparationError ~= nil then
        error("pokedex preparation failed: " .. tostring(status.preparationError), 0)
      end
      return
    end
    local hostGraphics = love and love.graphics
    assert(type(hostGraphics) == "table", "pokedex drawing requires its host graphics namespace")
    ApplicationPresentation.draw(hostGraphics, {
      graphics = hostGraphics,
      renderer = assert(assets.renderer, "the committed bundle carries its shared renderer"),
    }, { view = status.view, assets = assets, compact = status.compact }, plan)
    drawApplicationFrames(hostGraphics, owner, plan)
  end
  -- The options presenter draws the committed per-open renderer through
  -- the resolved plan: pending preparation keeps the existing host cover
  -- and the failed state surfaces its cause. Drawing never prepares.
  ---@param presentation table<string, unknown>?
  local function drawOptions(presentation, _)
    local status = assert(presentation, "the options application presents its status")
    if status.preparing then
      return
    end
    local plan = assert(status.presentation, "the options application presents its plan")
    local hostGraphics = love and love.graphics
    assert(type(hostGraphics) == "table", "options drawing requires its host graphics namespace")
    -- The Options backing is already self-framed source art: no generic
    -- application frame paints over it. Sibling applications keep theirs.
    ApplicationPresentation.draw(hostGraphics, {
      graphics = hostGraphics,
      optionsRenderer = assert(owner._optionsRenderer, "options renderer is unavailable"),
    }, status, plan)
  end
  return {
    [FieldApplicationIds.POKEMON] = drawPokemon,
    [FieldApplicationIds.TRAINER_CARD] = drawTrainerCard,
    [FieldApplicationIds.BAG] = drawBag,
    [FieldApplicationIds.BERRY_POTS] = drawBerryPots,
    [FieldApplicationIds.POKEDEX] = drawPokedex,
    [FieldApplicationIds.OPTIONS] = drawOptions,
  }
end

---@param runtime FieldPresentationResourcesRuntime
---@return FieldPresentationResources
function FieldPresentationResources.new(runtime)
  local self = setmetatable({
    cacheFs = runtime.cacheFs,
    uiManifest = runtime.uiManifest,
    inputProfile = runtime.inputProfile,
  }, FieldPresentationResources)
  local ok, err = pcall(function()
    self.renderer = FieldRenderer.new({
      clearColor = { 0, 0, 0, 1 },
      worldRasterScale = FieldPresentationConfig.WORLD_3D_RASTER_SCALE,
    })
    -- One frame-strip atlas for the field lifetime, lent to dialogue
    -- rendering and reused for every application outer frame. The selected
    -- frame index snapshots the current player option because no live
    -- in-field options mutation exists.
    -- One session image owner for the field lifetime, lent to icons,
    -- Summary, and PC composition instead of a second worker beside the
    -- runtime queue. The borrowed owner is never released or disposed
    -- here; a presentation composition without one cannot borrow image
    -- leases and fails fast below.
    local sharedImages = assert(runtime.imageAssets, "field presentation borrows the runtime-owned shared image owner")
    self._imagePool = sharedImages
    local glyphSection = assert(self.uiManifest.inputGlyphs, "field UI manifest carries no badge section")
    local glyphRecord =
      assert(self.uiManifest.assets[glyphSection.asset], "badge section resolves through the asset index")
    local glyphPath = assert(glyphRecord.image, "badge image asset names its generated raster")
    self._inputGlyphToken = sharedImages:request(glyphPath, {
      wrapX = "clamp",
      wrapY = "clamp",
      minFilter = "nearest",
      magFilter = "nearest",
    }, "demand")
    self.windowRenderer =
      FieldWindowRenderer.new({ cacheFs = runtime.cacheFs, manifest = runtime.uiManifest, imagePool = sharedImages })
    local textRenderer = FieldTextRenderer.new({ cacheFs = runtime.cacheFs, imagePool = sharedImages })
    self.textRenderer = textRenderer
    -- PC framed plates print with the source's small button font (font 4)
    -- while info text keeps the field font and prompts keep the message font.
    self.labelTextRenderer = FieldTextRenderer.new({ cacheFs = runtime.cacheFs, imagePool = sharedImages, fontId = 4 })
    -- PCBox_PrintMessage and PCBox_PrintPanelHint print with font 1, never
    -- the field font behind the info text.
    self.pcMessageTextRenderer =
      FieldTextRenderer.new({ cacheFs = runtime.cacheFs, imagePool = sharedImages, fontId = 1 })
    -- The transient area-name banner borrows this one text atlas and the
    -- generated field-entry skins. The renderer holds no image itself; the
    -- selected skin is leased lazily here and released on replacement or
    -- dispose, so a field that never shows a banner materializes no art.
    self.fieldEntryManifest = runtime.fieldEntryManifest
    local function imageFor(styleKey)
      return self:_bannerSkinFor(styleKey)
    end
    self.bannerRenderer = FieldMapNameRenderer.new({
      graphics = assert(love and love.graphics, "the map-name banner needs its graphics namespace"),
      text = textRenderer,
      imageFor = imageFor,
    })
    -- The area preview borrows the same text-less image surface leaf shape:
    -- the renderer holds no image; the one selected preview bitmap is leased
    -- lazily here and released on replacement or dispose, so a field that
    -- never shows a preview materializes no preview art.
    local function previewImageFor(imageKey)
      return self:_previewImageFor(imageKey)
    end
    self.areaPreviewRenderer = FieldAreaPreviewRenderer.new({
      graphics = assert(love and love.graphics, "the area preview needs its graphics namespace"),
      imageFor = previewImageFor,
    })
    -- Battle roles reuse the three pooled field fonts by effective font
    -- identity instead of constructing duplicate renderers: narration is
    -- font 1, menu is font 4, HUD is font 0. The pooled renderers hold no
    -- mutable draw state (glyph colors ride the prepared token stream and
    -- palette paths set uniforms per draw), so aliasing whole instances is
    -- safe; disposal stays with the three owners below and only clears
    -- this table.
    self.battleTextRenderers = {}
    self.battleTextRenderers.narration =
      assert(self.pcMessageTextRenderer, "battle narration borrows the pooled font-1 renderer")
    self.battleTextRenderers.menu = assert(self.labelTextRenderer, "battle menu borrows the pooled font-4 renderer")
    self.battleTextRenderers.hud = assert(textRenderer, "battle HUD borrows the pooled font-0 renderer")
    -- The phone contact list prints its names with source font 4 while
    -- classes keep font 0: it borrows the battle menu renderer by
    -- reference instead of owning a second font-4 renderer.
    self.phoneNameTextRenderer = self.battleTextRenderers.menu
    local playerData = assert(runtime.playerData, "field presentation requires the validated player data")
    local playerOptions = assert(playerData.options, "field presentation requires the player options")
    local textFrame = assert(playerOptions.textFrame, "field presentation requires the player-owned frame index")
    assert(
      type(textFrame) == "number" and textFrame % 1 == 0 and textFrame >= 0,
      "field presentation requires the player-owned frame index"
    )
    ---@cast textFrame integer
    self.applicationFrameIndex = textFrame
    self._seenFrameIndex = textFrame
    local function fontFor(fontId)
      return self:fontRenderer(fontId)
    end
    self.dialogueRenderer = FieldDialogueRenderer.new({
      cacheFs = runtime.cacheFs,
      manifest = runtime.uiManifest,
      text = textRenderer,
      fontFor = fontFor,
      windowRenderer = self.windowRenderer,
      imagePool = sharedImages,
    })
    self.yesNoRenderer = FieldYesNoRenderer.new({ text = textRenderer, window = self.windowRenderer })
    self.menuRenderer = FieldMenuRenderer.new({ text = textRenderer, window = self.windowRenderer })
    self.signpostRenderer = FieldSignpostRenderer.new({
      cacheFs = runtime.cacheFs,
      manifest = runtime.uiManifest,
      text = textRenderer,
      windowStyles = runtime.windowStyles,
      imagePool = sharedImages,
    })
    self.startMenuRenderer = StartMenuRenderer.new({
      cacheFs = runtime.cacheFs,
      manifest = runtime.uiManifest,
      text = textRenderer,
      imagePool = sharedImages,
      selectionCursor = FieldPresentationResources._apricornSelectionCursor(runtime.cacheFs),
    })
    -- The closed-menu shortcuts draw at the scale the start menu resolves
    -- to on the current display, through the menu's own resolvers.
    self._shortcutLayout = ApplicationPresentation.new(
      StartMenuInterface.defaults(),
      runtime.presentationOverrides ~= nil and runtime.presentationOverrides.start_menu or nil
    )
    local function measureDisplay()
      return assert(runtime.presentationDisplay, "the shortcut placement requires the measured display")
    end
    self._measureDisplay = measureDisplay
    self.trainerCardRenderer = TrainerCardRenderer.new({
      cacheFs = runtime.cacheFs,
      manifest = runtime.uiManifest,
      text = textRenderer,
      imagePool = sharedImages,
    })
    self.partyManifest = PartyCache.loadManifest(runtime.cacheFs)
    self.partyScreenRenderer = PartyScreenRenderer.new({
      cacheFs = runtime.cacheFs,
      manifest = self.partyManifest,
      uiManifest = runtime.uiManifest,
      text = textRenderer,
      window = self.windowRenderer,
      frameIndex = self.applicationFrameIndex,
      imagePool = sharedImages,
    })
    -- Icon, Summary, and PC visuals resolve through the one session image
    -- owner above: a single physical GPU image owner for the field
    -- lifetime, with per-owner demand leases instead of private caches.
    self.monIconProvider = MonIconAssetProvider.new(runtime.cacheFs, {
      imagePool = sharedImages,
      derivedAssets = assert(runtime.derivedAssets, "presented party icons require the semantic cache host"),
    })
    self.namingIconQuads = {}
    local provider = assert(self.monIconProvider, "party icon provider is unavailable")
    local function preparePartyIcons(iconKeys)
      return provider:prepareKeys(iconKeys)
    end
    local function cancelPartyIconPreparation()
      provider:cancelPreparation()
    end
    self._presentationRuntime = runtime
    local bindPreparation =
      assert(runtime.bindPartyIconPreparation, "presented party icons require the runtime preparation binding")
    self._partyIconBinding = bindPreparation(runtime, preparePartyIcons, cancelPartyIconPreparation)
    -- The summary preparation owner is required for the field lifetime:
    -- construction fails when the generated family cannot be read, so a
    -- field never starts without its preparation capability. No image
    -- realizes here; a wrapper lease demands visuals later.
    self.summaryRenderer = SummaryRenderer.new({ text = textRenderer })
    self.summaryManifest = SummaryCache.loadManifest(runtime.cacheFs)
    self.summaryResources = SummaryPresentationResources.new({
      cacheFs = runtime.cacheFs,
      graphics = assert(love and love.graphics, "summary preparation needs its graphics namespace"),
      text = textRenderer,
      icons = provider,
      imagePool = sharedImages,
      derivedAssets = runtime.derivedAssets or {},
      manifest = self.summaryManifest,
    })
    local bindSummaryPreparation =
      assert(runtime.bindSummaryPreparation, "presented summary preparation requires the runtime preparation binding")
    local summaryOwner = assert(self.summaryResources, "summary preparation is unavailable")
    self._summaryBinding = bindSummaryPreparation(runtime, function()
      return summaryOwner:acquire()
    end)
    -- The pokedex acquisition binding stays late-bound through the
    -- runtime because the preparation owner itself is lazy: the factory
    -- resolves per pokedex open, when a screen is actually constructed.
    -- Installing the binding acquires no images and loads no graphics.
    local bindPokedexPreparation =
      assert(runtime.bindPokedexPreparation, "presented pokedex preparation requires the runtime preparation binding")
    self._pokedexBinding = bindPokedexPreparation(runtime, function(options)
      return self:pokedex():acquire(options)
    end)
    -- The editor acquisition binding stays late-bound through the
    -- runtime because the preparation owner itself is lazy: the factory
    -- resolves per editor open, when a screen is actually constructed.
    -- Installing the binding acquires no images and loads no graphics.
    local bindEasyChatPreparation =
      assert(runtime.bindEasyChatPreparation, "presented editor preparation requires the runtime preparation binding")
    self._easyChatBinding = bindEasyChatPreparation(runtime, function()
      return self:easyChat():acquire()
    end)
    -- The customizer acquisition binding stays late-bound the same way:
    -- installing it acquires no images and loads no graphics.
    local bindSafariAreaCustomizerPreparation = assert(
      runtime.bindSafariAreaCustomizerPreparation,
      "presented customizer preparation requires the runtime preparation binding"
    )
    self._safariAreaCustomizerBinding = bindSafariAreaCustomizerPreparation(runtime, function()
      return self:safariAreaCustomizer():acquire()
    end)
    local bindSafariDecorationPreparation = assert(
      runtime.bindSafariDecorationPreparation,
      "presented decoration preparation requires the runtime preparation binding"
    )
    self._safariDecorationBinding = bindSafariDecorationPreparation(runtime, function()
      return self:safariDecoration():acquire()
    end)
    -- The card game acquisition binding stays late-bound through the
    -- runtime because the preparation owner itself is lazy: the factory
    -- resolves per card game open, when a screen is actually constructed.
    -- Installing the binding acquires no images and loads no graphics.
    local bindVoltorbFlipPreparation = assert(
      runtime.bindVoltorbFlipPreparation,
      "presented card game preparation requires the runtime preparation binding"
    )
    self._voltorbFlipBinding = bindVoltorbFlipPreparation(runtime, function()
      return self:voltorbFlip():acquire()
    end)
    -- The inscription acquisition binding stays late-bound the same way:
    -- installing it acquires no images and loads no graphics.
    local bindAlphInscriptionPreparation = assert(
      runtime.bindAlphInscriptionPreparation,
      "presented inscription preparation requires the runtime preparation binding"
    )
    self._alphInscriptionBinding = bindAlphInscriptionPreparation(runtime, function()
      return self:alphInscription():acquire()
    end)
    -- The capture acquisition binding stays late-bound the same way:
    -- installing it acquires no scene and loads no graphics.
    local bindPhotoCapturePreparation = assert(
      runtime.bindPhotoCapturePreparation,
      "presented capture preparation requires the runtime preparation binding"
    )
    self._photoCaptureBinding = bindPhotoCapturePreparation(runtime, function()
      return self:photoCaptureAcquire()
    end)
    -- The puzzle acquisition binding stays late-bound the same way:
    -- installing it acquires no images and loads no graphics.
    local bindAlphPuzzlePreparation =
      assert(runtime.bindAlphPuzzlePreparation, "presented puzzle preparation requires the runtime preparation binding")
    self._alphPuzzleBinding = bindAlphPuzzlePreparation(runtime, function(puzzleId)
      return self:alphPuzzle():acquire(puzzleId)
    end)
    -- The report acquisition binding stays late-bound the same way:
    -- installing it acquires no images and loads no graphics.
    local bindUnownReportPreparation = assert(
      runtime.bindUnownReportPreparation,
      "presented report preparation requires the runtime preparation binding"
    )
    self._unownReportBinding = bindUnownReportPreparation(runtime, function(projection)
      return self:unownReport():acquire(projection)
    end)
    -- The planter acquisition binding stays late-bound the same way:
    -- installing it acquires no images and loads no graphics.
    local bindBerryPotsPreparation =
      assert(runtime.bindBerryPotsPreparation, "presented planter preparation requires the runtime preparation binding")
    self._berryPotsBinding = bindBerryPotsPreparation(runtime, function(projection)
      return self:berryPots():acquire(projection)
    end)
    -- The care presentation binding is installed by the presented field so a
    -- headless runtime keeps running the hatch scene without a renderer.
    local bindCarePreparation =
      assert(runtime.bindPokemonCarePresentation, "presented care requires the runtime preparation binding")
    self._pokemonCareBinding = bindCarePreparation(runtime, function(request)
      return self:pokemonCare():acquire(request)
    end)
    -- Bag presentation resolves eagerly beside the party icons: field entry
    -- boots only when the compiled item/bag caches are present, and the
    -- launch-time capability gate in the FieldRuntime bag factory still
    -- fails fast on missing service/cursor/catalog/assets when Bag opens.
    self.itemIconProvider = ItemIconAssetProvider.new(runtime.cacheFs, { imagePool = sharedImages })
    -- The bag manifest loads once: the 2D pane renderer and the borrowed
    -- hero model renderer share the same validated table.
    local bagManifest = BagCache.loadManifest(runtime.cacheFs)
    self.bagManifest = bagManifest
    self.heroRenderer = BagHeroRenderer.new({
      cacheFs = runtime.cacheFs,
      manifest = bagManifest,
      imageAssets = sharedImages,
      assetPreparation = assert(runtime.assetPreparation, "the bag hero borrows the runtime preparation worker"),
      decoded = assert(runtime.decoded, "the bag hero borrows the selected decoded CPU owner"),
    })
    self.bagRenderer = BagRenderer.new({
      cacheFs = runtime.cacheFs,
      manifest = bagManifest,
      promptManifest = runtime.uiManifest,
      text = textRenderer,
      heroRenderer = self.heroRenderer,
      window = self.windowRenderer,
      frameIndex = self.applicationFrameIndex,
      imagePool = sharedImages,
    })
    self.martRenderer = MartRenderer.new({
      cacheFs = runtime.cacheFs,
      manifest = MartCache.loadManifest(runtime.cacheFs),
      uiManifest = runtime.uiManifest,
      text = textRenderer,
      window = self.windowRenderer,
      frameIndex = self.applicationFrameIndex,
      imagePool = sharedImages,
    })
    self.pcManifest = PcCache.loadManifest(runtime.cacheFs)
    local graphics = assert(love and love.graphics, "PC application rendering requires LÖVE graphics")
    -- PC-generated visuals resolve through the same shared image owner as
    -- every other menu. The renderer objects stay resident while their
    -- state visuals borrow and release.
    self.storageRenderer = PcStorageRenderer.new({
      graphics = graphics,
      cacheFs = runtime.cacheFs,
      manifest = self.pcManifest,
      text = textRenderer,
      labelText = assert(self.labelTextRenderer, "PC labels borrow the button-font text renderer"),
      messageText = assert(self.pcMessageTextRenderer, "PC prompts borrow the message-font text renderer"),
      imagePool = sharedImages,
    })
    self.mailboxRenderer = MailboxRenderer.new({
      graphics = graphics,
      cacheFs = runtime.cacheFs,
      manifest = self.pcManifest,
      catalog = assert(runtime.easyChatCatalog, "Mail reads expand through the shared word catalog"),
      imagePool = sharedImages,
    })
    -- The Mail preparation binding resolves per Mail open because the
    -- menu factories postdate these resources: composers and read leaves
    -- poll the bound renderer preparation without owning its leases.
    local mailboxOwner = assert(self.mailboxRenderer, "Mail preparation borrows its owned renderer")
    self._mailBinding = runtime:bindMailPreparation(function(status)
      return mailboxOwner:prepare(status)
    end)
    self.photoAlbumRenderer = PhotoAlbumRenderer.new({
      graphics = graphics,
      cacheFs = runtime.cacheFs,
      manifest = self.pcManifest,
      imagePool = sharedImages,
    })
    -- Entrance, surf, follower-transition, heal, and terrain effects draw
    -- through the session image owner instead of privately owned textures.
    local entrancePool = GpuAssetPool.new(runtime.cacheFs, { imageAssets = sharedImages })
    self.fieldEntranceIndicatorPool = entrancePool
    self.fieldEntranceIndicatorRenderer =
      FieldStaticEffectRenderer.new(runtime.fieldEntranceIndicatorAsset.model, entrancePool)
    -- The transient follower-transition presentation shares the field effect
    -- pool. Its renderer-backed part instances replace the runtime's
    -- headless factory, so script-started transitions render through the
    -- exact generated resources while keeping controller timing.
    -- Definition-less compositions leave the renderer nil; the draw
    -- short-circuit below and the nil-guarded dispose keep them inert.
    if runtime.followerTransitionDefinition ~= nil and runtime.followingMonTransition ~= nil then
      local transitionRenderer =
        FollowingMonTransitionRenderer.new({ transition = runtime.followerTransitionDefinition }, entrancePool)
      self.followingMonTransitionRenderer = transitionRenderer
      local function transitionModelFactory(part)
        return transitionRenderer:newInstance(part)
      end
      runtime.followingMonTransition:setModelFactory(transitionModelFactory)
    else
      self.followingMonTransitionRenderer = nil
    end
    if runtime.pokemonCenterHealDefinition ~= nil and runtime.pokemonCenterHeal ~= nil then
      local healRenderer =
        PokemonCenterHealRenderer.new({ definition = runtime.pokemonCenterHealDefinition }, entrancePool)
      self.pokemonCenterHealRenderer = healRenderer
      runtime.pokemonCenterHeal:setBallFactory(function(position, record, index)
        return healRenderer:newBall(position, record, index)
      end)
    else
      self.pokemonCenterHealRenderer = nil
    end
    local surfEffects = runtime.fieldEntranceIndicatorAsset.effects
    local surfAttachment =
      assert(surfEffects and surfEffects.surf_attachment, "field-effect cache is missing surf_attachment")
    self.surfPresentation = assert(surfAttachment.presentation, "field-effect cache is missing surf presentation")
    self.fieldSurfRenderer = FieldStaticEffectRenderer.new(surfAttachment.model, entrancePool)
    -- Actor emotes borrow the same session owner; a runtime without one
    -- keeps the pool's private ownership for headless composition.
    local emotePool = GpuAssetPool.new(runtime.cacheFs, { imageAssets = sharedImages })
    self.fieldEmotePool = emotePool
    self.fieldEmoteRenderer = FieldActorEmoteRenderer.new(runtime.fieldEmoteModels, emotePool)
    local fieldEffectAssets = assert(runtime.fieldEffectAssets, "field terrain-effect assets are unavailable")
    local terrainEffectRenderer = FieldTerrainEffectRenderer.new(fieldEffectAssets, entrancePool)
    self.fieldTerrainEffectRenderer = terrainEffectRenderer
    self.fieldMoveEffectRenderer = FieldMoveEffectRenderer.new(
      assert(fieldEffectAssets.effects.script_move_effects, "script-move effect assets are unavailable"),
      entrancePool
    )
    local flashDarkness = assert(fieldEffectAssets.effects.flash_darkness, "field effects require Flash darkness art")
    self.flashDarknessRenderer = FieldStaticEffectRenderer.new(flashDarkness.model, entrancePool)
    self._flyCutInAssets =
      assert(fieldEffectAssets.effects.lance_departure.flyCutIn, "field effects require generated Fly cut-in sprites")
    self._flyCutInImages = {}
    local function terrainModelFactory(kind)
      return terrainEffectRenderer:newInstance(kind)
    end
    local fieldTerrainEffectController =
      assert(runtime.fieldTerrainEffectController, "field terrain-effect controller is unavailable")
    fieldTerrainEffectController:setModelFactory(terrainModelFactory)
    -- The gym mechanisms load their source props at runtime instead of the map
    -- scene placing them, so their generated definitions travel with this
    -- field-effect family and borrow the same pool. A definition-less
    -- composition keeps the renderer nil and the mechanism presents nothing.
    local carDefinition = fieldEffectAssets.effects.violet_gym_car
    local spiderDefinition = fieldEffectAssets.effects.azalea_gym_spinarak
    local candleDefinition = fieldEffectAssets.effects.ecruteak_gym_candle
    local widePlatformDefinition = fieldEffectAssets.effects.blackthorn_gym_platform_wide
    local narrowPlatformDefinition = fieldEffectAssets.effects.blackthorn_gym_platform_narrow
    local platformDefinitions
    if widePlatformDefinition ~= nil and narrowPlatformDefinition ~= nil then
      platformDefinitions = { wide = widePlatformDefinition, narrow = narrowPlatformDefinition }
    end
    -- The Rocket hideout's own script-driven effects travel with the same
    -- generated bundle: its three trap models and the alarm's prepared overlay.
    local trapDefinitions = {}
    for _, kind in ipairs(ROCKET_TRAP_KINDS) do
      if fieldEffectAssets.effects[kind] ~= nil then
        trapDefinitions[kind] = fieldEffectAssets.effects[kind]
      end
    end
    -- The legendary-story scenes' own models travel with the same bundle: the
    -- wing effect, the Mystri Stage, the Sinjoh Unown circle and egg cutscenes
    -- and the Arceus montage's prepared layers and sprite.
    local legendDefinitions = {}
    for _, kind in ipairs({
      "legend_wing",
      "sinjoh_stage",
      "lighthouse_beam",
      "fuchsia_wall",
      "viridian_arrow",
      "sinjoh_unown",
      "sinjoh_egg",
      "hall_of_fame_machine",
      "lance_departure",
    }) do
      if fieldEffectAssets.effects[kind] ~= nil then
        legendDefinitions[kind] = fieldEffectAssets.effects[kind]
      end
    end
    local montageDefinition = fieldEffectAssets.effects.arceus_cinematic
    local alarmOverlayDefinition = fieldEffectAssets.effects.rocket_alarm_overlay
    local mechanismRenderer = nil
    if
      (carDefinition ~= nil and spiderDefinition ~= nil)
      or next(trapDefinitions) ~= nil
      or alarmOverlayDefinition ~= nil
      or next(legendDefinitions) ~= nil
      or montageDefinition ~= nil
    then
      mechanismRenderer = StoryEffectRenderer.new({
        car = carDefinition,
        spider = spiderDefinition,
        candle = candleDefinition,
        platform = platformDefinitions,
        trap = next(trapDefinitions) ~= nil and trapDefinitions or nil,
        overlay = alarmOverlayDefinition ~= nil and alarmOverlayDefinition.overlay or nil,
        legend = next(legendDefinitions) ~= nil and legendDefinitions or nil,
        montage = montageDefinition,
      }, entrancePool)
    end
    if mechanismRenderer ~= nil and runtime.gymMechanism ~= nil then
      self.gymMechanismRenderer = mechanismRenderer
      local function newMechanismCar()
        return mechanismRenderer:newCar()
      end
      local function newMechanismSpider(slot)
        return mechanismRenderer:newSpider(slot)
      end
      local function newMechanismCandle(index)
        return mechanismRenderer:newCandle(index)
      end
      local function newMechanismPlatform(slot, kind)
        return mechanismRenderer:newPlatform(slot, kind)
      end
      local function newMechanismFuchsiaWall(modelId)
        local definition = assert(legendDefinitions.fuchsia_wall, "the fuchsia wall definition is present")
        local handle = mechanismRenderer:newSceneModel("fuchsia_wall", modelId + 1)
        local clips = definition.parts[modelId + 1].clips.hit.ids
        local wall = { record = handle.record, _plays = {} }
        function wall:start()
          for _, clipId in ipairs(clips) do
            wall._plays[#wall._plays + 1] = handle:play(clipId, { loopMode = "once" })
          end
        end
        function wall:updateFixed()
          handle:updateFixed()
        end
        function wall:isFinished()
          for _, play in ipairs(wall._plays) do
            if play.player ~= nil and play.player:isComplete() ~= true then
              return false
            end
          end
          return true
        end
        function wall:dispose()
          handle:dispose()
        end
        return wall
      end
      local function newMechanismViridianArrow(slot)
        local definition = assert(legendDefinitions.viridian_arrow, "the viridian arrow definition is present")
        local handle = mechanismRenderer:newSceneModel("viridian_arrow", slot + 1)
        local clips = definition.parts[slot + 1].clips.slide.ids
        local arrow = { record = handle.record, _plays = {} }
        function arrow:start()
          for _, clipId in ipairs(clips) do
            arrow._plays[#arrow._plays + 1] = handle:play(clipId, { loopMode = "once" })
          end
        end
        function arrow:updateFixed()
          handle:updateFixed()
        end
        function arrow:isFinished()
          for _, play in ipairs(arrow._plays) do
            if play.player ~= nil and play.player:isComplete() ~= true then
              return false
            end
          end
          return true
        end
        function arrow:dispose()
          handle:dispose()
        end
        return arrow
      end
      -- The candle and the platforms load only where their generated
      -- definitions exist; an absent factory is an absent source prop.
      runtime.gymMechanism:setModelFactory({
        car = newMechanismCar,
        spider = newMechanismSpider,
        candle = candleDefinition ~= nil and newMechanismCandle or nil,
        platform = platformDefinitions ~= nil and newMechanismPlatform or nil,
        sinjohStage = legendDefinitions.sinjoh_stage ~= nil and function(slot)
          return mechanismRenderer:newSceneModel("sinjoh_stage", slot)
        end or nil,
        fuchsiaWall = legendDefinitions.fuchsia_wall ~= nil and newMechanismFuchsiaWall or nil,
        viridianArrow = legendDefinitions.viridian_arrow ~= nil and newMechanismViridianArrow or nil,
      })
    end
    if mechanismRenderer ~= nil and runtime.legendEventScene ~= nil and next(legendDefinitions) ~= nil then
      self.gymMechanismRenderer = self.gymMechanismRenderer or mechanismRenderer
      local legendRenderer = mechanismRenderer
      local function newSceneModel(kind, part, index)
        return legendRenderer:newSceneModel(kind, index, part)
      end
      runtime.legendEventScene:setModelFactory(newSceneModel)
      runtime.legendEventScene:setDepartureFactory(function(definition, positions)
        return legendRenderer:newLanceDeparture(definition, positions)
      end)
      -- The Arceus montage stays unrealized here: StoryEffectRenderer holds
      -- the stored definition and realizes its layers and sprite on the
      -- first cinematic draw, so a bedroom that never runs the montage
      -- never materializes its images.
    end
    if mechanismRenderer ~= nil and runtime.rocketHideoutEffects ~= nil then
      self.gymMechanismRenderer = self.gymMechanismRenderer or mechanismRenderer
      local rocketRenderer = mechanismRenderer
      local function newTrapModel(kind)
        return rocketRenderer:newTrap(kind)
      end
      runtime.rocketHideoutEffects:setModelFactory(next(trapDefinitions) ~= nil and { trap = newTrapModel } or nil)
      if alarmOverlayDefinition ~= nil then
        -- The alarm's overlay realizes on first admission: claiming it
        -- prepares the tilemap image when the hideout effect starts, never
        -- at field entry.
        runtime.rocketHideoutEffects:setOverlayFactory(function()
          return rocketRenderer:ensureAlarmOverlay()
        end)
      end
    end
    if mechanismRenderer ~= nil and runtime.lighthouseLightUp ~= nil and legendDefinitions.lighthouse_beam ~= nil then
      self.gymMechanismRenderer = self.gymMechanismRenderer or mechanismRenderer
      local beamRenderer = mechanismRenderer
      local beamClips = legendDefinitions.lighthouse_beam.parts[1].clips.beam.ids
      local function newBeamModel()
        local handle = beamRenderer:newSceneModel("lighthouse_beam", 1)
        local beam = { record = handle.record }
        function beam:start()
          for _, clipId in ipairs(beamClips) do
            handle:play(clipId)
          end
        end
        function beam:updateFixed()
          handle:updateFixed()
        end
        function beam:dispose()
          handle:dispose()
        end
        return beam
      end
      runtime.lighthouseLightUp:setModelFactory({ beam = newBeamModel })
    end
    self.presenters = buildPresenters(self)
  end)
  if not ok then
    self:dispose()
    error(err, 0)
  end
  return self
end

function FieldPresentationResources:prepareExactFogRenderer()
  if self.exactFogRenderer == nil then
    self.exactFogRenderer = FieldRenderer.new({
      clearColor = { 0, 0, 0, 1 },
      worldRasterScale = FieldPresentationConfig.WORLD_3D_RASTER_SCALE,
      translucencyMode = "exact",
    })
  end
  return self.exactFogRenderer
end

function FieldPresentationResources:releaseExactFogRenderer()
  local renderer = self.exactFogRenderer
  if renderer ~= nil then
    renderer:release()
    self.exactFogRenderer = nil
  end
end

-- Creates naming chrome only after the shared icon provider reports readiness.
---@param owner FieldPresentationResources
---@return NamingScreenRenderer
local function ensureMonNamingRenderer(owner)
  if owner.namingRenderer ~= nil then
    return owner.namingRenderer
  end
  local graphics = assert(love and love.graphics, "Pokemon naming renderer requires graphics")
  -- Naming chrome borrows the session image owner like the other pooled
  -- field renderers: no private image construction stays beside the pool.
  local pool = assert(owner._imagePool, "Pokemon naming borrows the shared image owner")
  local function drawSubject(hostGraphics, subject, placement)
    local iconKey = assert(subject.iconKey, "Pokemon naming subject requires its icon key")
    local iconFrames =
      assert(owner.namingIconQuads[iconKey], "Pokemon naming icon frames were not prepared before draw")
    local quad = assert(iconFrames[placement.frameIndex], "Pokemon naming icon frame was not prepared before draw")
    -- Mon icon handles carry the shared pool-lease draw surface, so the subject
    -- resolves through the exact sampler with zero new imports.
    assert(owner.monIconProvider, "field presentation owns the mon icon provider")
      :handleFor(iconKey)
      :drawQuad(hostGraphics, quad, placement.x, placement.y)
  end
  local renderer = NamingScreenRenderer.new({
    graphics = graphics,
    text = assert(owner.textRenderer, "field text renderer is unavailable"),
    drawSubject = drawSubject,
    manifest = assert(owner.uiManifest, "field UI manifest is unavailable"),
    imagePool = pool,
  })
  owner.namingRenderer = renderer
  return renderer
end

---@param subject table<string, unknown>
---@return boolean ready
---@return string? failure
function FieldPresentationResources:prepareMonNamingSubject(subject)
  -- Only the party-nickname subject owns a mon icon; the player and rival
  -- subjects are generated naming animations the shared renderer draws
  -- itself, so they need the renderer prepared and nothing else.
  if subject.kind ~= "pokemon" then
    ensureMonNamingRenderer(self)
    return true, nil
  end
  local iconKey = assert(subject.iconKey, "Pokemon naming subject requires its icon key")
  local icons = assert(self.monIconProvider, "field presentation owns the mon icon provider")
  local ready, failure = icons:prepareKeys({ iconKey })
  if not ready then
    return false, failure
  end
  if self.namingIconQuads[iconKey] == nil then
    local dimensions = icons:dimensions(iconKey)
    assert(
      dimensions.width == 32 and dimensions.height == 32,
      "Pokemon naming icon frames use the 32x32 source surface"
    )
    local naming = assert(self.uiManifest and self.uiManifest.namingScreen, "field UI naming manifest is unavailable")
    local frames =
      assert(naming.pokemonSubject and naming.pokemonSubject.frames, "Pokemon naming frames are unavailable")
    local prepared = {}
    for _, frame in ipairs(frames) do
      for _, part in ipairs(frame.parts) do
        if prepared[part.iconFrame] == nil then
          prepared[part.iconFrame] =
            assert(icons:quadFor(iconKey, part.iconFrame), "Pokemon naming icon quad was not prepared")
        end
      end
    end
    self.namingIconQuads[iconKey] = prepared
  end
  ensureMonNamingRenderer(self)
  return true, nil
end

---@return NamingScreenRenderer the renderer prepared by a successful naming preparation
function FieldPresentationResources:monNamingRenderer()
  return assert(self.namingRenderer, "field presentation owns no Pokemon naming renderer")
end

-- The incoming-call notice over the live field, built on first use so a
-- field boot that never rings acquires no caller art. It borrows the shared
-- image owner and the field text renderer, and releases with the rest of the
-- presentation.
---@return FieldCallNoticeRenderer
function FieldPresentationResources:callNoticeRenderer()
  local renderer = self._callNoticeRenderer
  if renderer ~= nil then
    return renderer
  end
  renderer = FieldCallNoticeRenderer.new({
    manifest = assert(self.uiManifest, "field UI manifest is unavailable"),
    text = assert(self.textRenderer, "field presentation owns no text renderer"),
    imagePool = assert(self._imagePool, "field presentation borrows its shared image owner"),
  })
  self._callNoticeRenderer = renderer
  return renderer
end

-- Borrowed battle-style draw services over the shared field renderers:
-- text measures through the live field font at the field line height, and
-- window borders resolve the selected application frame through the live
-- player frame option. Only the player-selected default frame exists in
-- production; any other key fails explicitly instead of substituting.
-- One pair serves the field lifetime, so battles and menu-opened evolution
-- scenes draw through the same services.
---@param runtime FieldRuntime live owner of the player frame option
---@return table<string, unknown> text services
---@return table<string, unknown> window services
function FieldPresentationResources:battleDrawServices(runtime)
  if self._battleText ~= nil then
    return self._battleText, self._battleWindows
  end
  local textRenderer = assert(self.textRenderer, "battle text borrows the field text renderer")
  local battleTextRenderers = assert(self.battleTextRenderers, "battle text has source-role renderers")
  local windowRenderer = assert(self.windowRenderer, "battle windows borrow the field window renderer")
  local text = {}
  text.fontDef = textRenderer.fontDef
  function text.drawText(content, x, y)
    return textRenderer:drawText(content, x, y)
  end
  function text.drawTextForRole(role, content, x, y, palette)
    local renderer = assert(battleTextRenderers[role], "battle text role has a source font renderer")
    if palette ~= nil then
      return renderer:drawTextWithPalette(content, x, y, palette)
    end
    return renderer:drawText(content, x, y)
  end
  function text.measureForRole(role, content)
    local renderer = assert(battleTextRenderers[role], "battle text role has a source font renderer")
    return { width = renderer:textWidth(content), height = renderer.fontDef.lineHeight }
  end
  if type(textRenderer.drawTextWithPalette) == "function" then
    function text.drawTextWithPalette(content, x, y, palette)
      return textRenderer:drawTextWithPalette(content, x, y, palette)
    end
  end
  function text.measure(content)
    return { width = textRenderer:textWidth(content), height = 16 }
  end
  function text.windowBackgroundColor()
    return textRenderer:windowBackgroundColor()
  end
  local windows = {}
  local function frameIndexOf(frameKey)
    if frameKey == nil or frameKey == "default" then
      local playerData = assert(runtime.playerData, "battle frames read the player frame option")
      return assert(playerData.options.textFrame, "battle frames read the player frame option")
    end
    error("unknown battle frame: " .. tostring(frameKey), 0)
  end
  function windows.drawWindow(box, frameKey, background)
    return windowRenderer:drawWindow(box, frameIndexOf(frameKey), background)
  end
  function windows.drawApplicationFrame(box, frameKey)
    return windowRenderer:drawApplicationFrame(box, frameIndexOf(frameKey))
  end
  self._battleText, self._battleWindows = text, windows
  return text, windows
end

-- Draws the current application through its registered presenter. The map is
-- built once per instance alongside the renderers it borrows; a draw never
-- acquires resources. An application id without a presenter is a composition
-- error, never a fallback surface.
---@param applicationId string
---@param presentation table<string, unknown>?
---@param runtime FieldRuntime?
function FieldPresentationResources:drawApplication(applicationId, presentation, runtime)
  local map = assert(self.presenters, "the application presenter map is unavailable")
  local presenter = map[applicationId]
  if presenter == nil then
    Errors.raise(
      FieldErrors.FIELD_PRESENTATION_UNKNOWN_APPLICATION,
      "no presenter is registered for application " .. tostring(applicationId),
      { applicationId = applicationId }
    )
  end
  local draw = assert(presenter, "the application presenter is unavailable")
  -- Menu destinations publish through the bounded menu flow: the drawable
  -- leaf status rides one level down. Script-host and direct-controller
  -- statuses carry their own plan and pass through untouched; a plan-less
  -- flow status reaches the presenter, which fails loudly by contract.
  if type(presentation) == "table" and presentation.presentation == nil then
    local flowStatus = presentation
    presentation = flowStatus.child
    if presentation ~= nil and flowStatus.transition ~= nil then
      local childStatus = {}
      for key, value in pairs(presentation) do
        childStatus[key] = value
      end
      childStatus.transition = flowStatus.transition
      presentation = childStatus
    elseif flowStatus.transition ~= nil and flowStatus.transition.phase == "menu_return" then
      presentation = { transition = flowStatus.transition }
    end
  end
  draw(presentation, runtime)
end

-- Advances the active Bag leaf outside drawing: the field update forwards
-- the current application and script Mart sale statuses here before the
-- next present. A plan-less outer flow resolves through its child exactly
-- like the menu draw dispatch; ordinary Bag, inactive Bag, and sell-mart
-- leaves delegate to the shared Bag renderer while every other leaf is a
-- ready no-op that borrows nothing and draws nothing.
---@param status table<string, unknown> the active application or script mart status
---@return boolean ready
---@return string? failure
function FieldPresentationResources:prepareBagApplication(status)
  assert(type(status) == "table", "Bag preparation requires its active status")
  local leaf = status
  if leaf.presentation == nil and type(leaf.child) == "table" then
    leaf = leaf.child
  end
  local presentation = leaf.presentation
  if type(presentation) ~= "table" then
    return true
  end
  local inputKey = presentation.inputKey
  if inputKey == "blend-workshop" or inputKey == "blend-workshop-inactive" then
    if self._blendWorkshopTextReady ~= true then
      local text = assert(self.textRenderer, "workshop presentation borrows the field text renderer")
      assert(
        type(text.prepareGlyphRepertoire) == "function",
        "workshop presentation needs the field text repertoire preparation"
      )
      text:prepareGlyphRepertoire()
      self._blendWorkshopTextReady = true
    end
    return true
  end
  if inputKey ~= "bag" and inputKey ~= "bag-inactive" then
    return true
  end
  return assert(self.bagRenderer, "bag renderer is unavailable"):prepare(leaf)
end

-- Appends the mon icon keys one Storage view draws, skipping pages the
-- demand already holds. A non-view (no admitted parent yet) adds nothing.
---@param view table<string, unknown>?
---@param iconKeys string[]
---@param seen table<string, boolean>
---@return string[] iconKeys
local function iconKeysForStorageView(view, iconKeys, seen)
  if type(view) ~= "table" then
    return iconKeys
  end
  local function add(mon)
    if type(mon) == "table" and mon.iconKey ~= nil and not seen[mon.iconKey] then
      seen[mon.iconKey] = true
      iconKeys[#iconKeys + 1] = mon.iconKey
    end
  end
  if type(view.boxSlots) == "table" then
    for _, mon in ipairs(view.boxSlots) do
      add(mon)
    end
  end
  if type(view.party) == "table" then
    for _, mon in ipairs(view.party) do
      add(mon)
    end
  end
  if type(view.carry) == "table" then
    add(view.carry.mon)
  end
  if type(view.release) == "table" then
    add(view.release.mon)
  end
  return iconKeys
end

-- Compiles the selected mon's info portrait page before any Storage visual
-- enrolls: box mons were never party-warmed, so the page is demanded
-- through the provisioner seam at foreground urgency (the Summary and
-- HallOfFame pattern). A cold page reports pending so a later update
-- retries instead of enrolling a decode for bytes the installed view does
-- not hold yet; a view without a resolvable selector needs no demand and
-- proceeds exactly like the renderer, which draws it without a portrait.
---@param resources FieldPresentationResources
---@param view table<string, unknown> the published Storage snapshot
---@param runtime FieldRuntime live derived-asset host owner
---@return boolean ready true once the portrait page is staged or unneeded
---@return string? failure terminal demand failure, nil while pending or unneeded
local function demandStoragePortrait(resources, view, runtime)
  local info = type(view) == "table" and view.info or nil
  local selector = type(info) == "table" and info.portraitSelector or nil
  if type(selector) ~= "string" or selector == "" then
    return true
  end
  -- The manifest is immutable build output: read it once per presentation
  -- lifetime instead of re-parsing the multi-megabyte document on every
  -- frame the box screen stays open. An unreadable document stays absent
  -- so later frames skip the demand exactly like the renderer, which draws
  -- without a portrait when its own manifest is missing.
  if resources._storagePortraitManifestLoaded ~= true then
    resources._storagePortraitManifestLoaded = true
    local cacheFs = resources.cacheFs
    if type(cacheFs) == "table" and type(cacheFs.loadLua) == "function" then
      local okManifest, manifest = pcall(cacheFs.loadLua, cacheFs, MonCache.portraitManifestPath())
      if okManifest and type(manifest) == "table" and type(manifest.entries) == "table" then
        resources._storagePortraitManifest = manifest
      end
    end
  end
  local manifest = resources._storagePortraitManifest
  if type(manifest) ~= "table" then
    return true
  end
  local entries = manifest.entries
  if type(entries) ~= "table" then
    return true
  end
  local entry = entries[selector]
  if type(entry) ~= "table" or type(entry.pageId) ~= "number" then
    return true
  end
  local pageId = entry.pageId
  local derived = type(runtime) == "table" and runtime.derivedAssets or nil
  local request = type(derived) == "table" and derived.requestMonPortraitPage or nil
  if type(request) ~= "function" then
    return false
  end
  local okDemand, ready, demandFailure = pcall(request, pageId, "required")
  if not okDemand then
    return false, "Storage portrait demand failed for page " .. tostring(pageId) .. ": " .. tostring(ready)
  end
  if demandFailure ~= nil then
    return false, "Storage portrait demand failed for page " .. tostring(pageId) .. ": " .. tostring(demandFailure)
  end
  return ready == true
end

---@param status table<string, unknown> active PC status published by the host
---@param runtime FieldRuntime live mon catalog owner
---@return boolean ready
---@return string? failure
function FieldPresentationResources:preparePcApplication(status, runtime)
  local resources = self:pcApplicationResources(runtime)
  local iconKeys = {}
  if status.app == "photoAlbum" then
    return self.photoAlbumRenderer:advance(status, resources)
  elseif status.app == "storage" then
    -- A held-item picker admits through the shared Bag presenter: the
    -- live picker leaf gates the host while Storage wallpaper rests.
    if status.childKind == "heldItemPicker" then
      return self:prepareBagApplication(
        assert(status.bagChildStatus, "Storage picker preparation requires its Bag leaf")
      )
    end
    -- An open Summary owns the screen through its own preparation lease:
    -- the leaf gates the host while the admitted Storage parent stays
    -- installed behind it, so closing the leaf is instant.
    if status.childKind == "summary" then
      local childStatus = assert(status.summaryChildStatus, "Storage summary preparation requires its Summary leaf")
      local preparationState = childStatus.preparationState
      if preparationState == "ready" then
        return true
      end
      if preparationState == "failed" then
        return false, "Storage summary preparation failed: " .. tostring(childStatus.preparationError)
      end
      return false
    end
    -- The box-name editor resolves its naming chrome synchronously, so the
    -- host only waits on the shared naming renderer the leaf draws through.
    if status.childKind == "boxName" then
      assert(status.boxNameChildStatus, "Storage box-name preparation requires its naming leaf")
      return self:prepareMonNamingSubject({ kind = "box" })
    end
    local seen = {} ---@type table<string, boolean>
    local visualView = assert(status.visualView, "Storage preparation requires its published view")
    iconKeysForStorageView(visualView, iconKeys, seen)
    -- Animations keep painting the icons of the views they started from
    -- (a box scroll's outgoing box, moving mons).
    for _, view in ipairs(assert(self.storageRenderer, "Storage borrows its owned renderer"):animatedViews(visualView)) do
      iconKeysForStorageView(view, iconKeys, seen)
    end
    local desiredCount = #iconKeys
    -- The previously presented parent stays drawable while its replacement
    -- prepares, so its icon pages join the demand until the full cutover.
    iconKeysForStorageView(status.admittedParentView, iconKeys, seen)
    -- Readiness composes independent prerequisites without serializing enrollment.
    local iconsReady, iconsFailure =
      assert(self.monIconProvider, "PC applications borrow the shared mon icon provider"):prepareKeys(iconKeys)
    local portraitReady, portraitFailure = demandStoragePortrait(self, visualView, runtime)
    if portraitFailure ~= nil then
      return false, portraitFailure
    end
    -- The renderer's page-image request resolves against the installed
    -- view, so visuals enroll only once the demanded page staged: a cold
    -- page waits for a later update instead of failing on its missing file.
    local imagesReady, imageFailure
    if portraitReady then
      imagesReady, imageFailure = assert(self.storageRenderer, "Storage borrows its owned renderer"):prepare(
        assert(status.visualView, "Storage preparation requires its published view")
      )
    else
      imagesReady, imageFailure = false, nil
    end
    if not iconsReady or not imagesReady then
      return iconsReady and imagesReady, iconsFailure or imageFailure
    end
    -- Both prerequisites are ready in this same update. An editor-free
    -- view installs at once, so the host cutover in this update draws the
    -- new view against its own leases. A transient editor view only
    -- stages: it draws through the staged group with no image-owner
    -- traffic, while the installed group keeps the admitted parent's
    -- leases until an editor-free replacement commits. Installing the
    -- editor chrome would retire paths a later pending fallback still
    -- needs, and the fallback must never show transient chooser state.
    if status.editor == nil then
      assert(self.storageRenderer, "Storage borrows its owned renderer"):commitPrepared(visualView)
      if #iconKeys > desiredCount then
        local desiredKeys = {} ---@type string[]
        for index = 1, desiredCount do
          desiredKeys[index] = iconKeys[index]
        end
        -- The union already proved the desired pages ready, so demanding them
        -- alone retires only the pages the replacement no longer needs.
        local retired, retireFailure =
          assert(self.monIconProvider, "PC applications borrow the shared mon icon provider"):prepareKeys(desiredKeys)
        assert(retired, "Storage icon retirement preserves admitted readiness: " .. tostring(retireFailure))
      end
    end
    return true
  elseif status.app == "mailbox" then
    -- A composing PC child prepares only its active Mail leaf: while the
    -- shared editor owns the leaf its own lease governs readiness and no
    -- unrelated PC image is awaited.
    if status.compose ~= nil then
      if status.compose.child ~= nil then
        return true
      end
      local ready, failure = assert(self.mailboxRenderer, "Mailbox borrows its owned renderer"):prepare({
        viewMode = "write",
        stationeryType = assert(status.compose.stationeryType, "composition prepares its stationery"),
      })
      if not ready then
        return false, failure
      end
      return true
    end
    -- While the parked give-target picker owns the screen, the list
    -- beneath draws no mon icons: polling its empty demand here would
    -- retire the picker's adopted icon pages every tick (the picker
    -- prepares its own demand on its gated tick), so only the list
    -- chrome stays hot for the return.
    if status.phase == "picker" then
      return assert(self.mailboxRenderer, "Mailbox borrows its owned renderer"):prepare(status)
    end
    for _, icon in ipairs(assert(status.icons, "Mailbox status publishes message icon snapshots")) do
      iconKeys[#iconKeys + 1] = icon.iconKey
    end
    -- Readiness composes independent prerequisites without serializing
    -- enrollment: mon icon pages plus the Mailbox renderer's exact drawn
    -- visuals (list background and stationery backgrounds).
    local iconsReady, iconsFailure =
      assert(self.monIconProvider, "PC applications borrow the shared mon icon provider"):prepareKeys(iconKeys)
    local imagesReady, imageFailure = assert(self.mailboxRenderer, "Mailbox borrows its owned renderer"):prepare(status)
    if not iconsReady or not imagesReady then
      return false, iconsFailure or imageFailure
    end
    return true
  else
    error("PC application kind has no presentation preparation", 0)
  end
end

---@param runtime FieldRuntime runtime owners borrowed by the app renderers
---@return table<string, unknown>
function FieldPresentationResources:pcApplicationResources(runtime)
  local owner = self
  local function drawEasyChat(childStatus)
    return owner:drawEasyChat(childStatus)
  end
  return {
    drawEasyChat = drawEasyChat,
    graphics = assert(love and love.graphics, "PC applications draw through the host graphics namespace"),
    mailViewGeometry = MailViewInterface.TEXT,
    cacheFs = runtime.cacheFs,
    versionId = runtime.versionId,
    imagePool = self._imagePool,
    messageProvider = runtime.messageProvider,
    icons = assert(self.monIconProvider, "PC applications borrow the shared mon icon provider"),
    itemIcons = assert(self.itemIconProvider, "Storage borrows the shared item icon provider"),
    storageRenderer = assert(self.storageRenderer, "Storage borrows its owned renderer"),
    summaryRenderer = assert(self.summaryRenderer, "Storage borrows the shared Summary renderer"),
    namingRenderer = self.namingRenderer,
    mailboxRenderer = assert(self.mailboxRenderer, "Mailbox borrows its owned renderer"),
    photoAlbumRenderer = assert(self.photoAlbumRenderer, "Photo Album borrows its owned renderer"),
    fieldRenderer = assert(self.renderer, "PC applications borrow the presentation-owned field renderer"),
    partyScreenRenderer = assert(self.partyScreenRenderer, "Mailbox pickers borrow the shared party renderer"),
    monCatalog = assert(runtime.monCatalog, "Photo Album borrows the shared mon catalog"),
    monIconProvider = assert(self.monIconProvider, "Mailbox borrows the shared mon icon provider"),
    itemIconProvider = assert(self.itemIconProvider, "Mailbox borrows the shared item icon provider"),
    textRenderer = assert(self.textRenderer, "PC applications borrow the shared text renderer"),
    windowRenderer = assert(self.windowRenderer, "PC applications borrow the shared window renderer"),
    bagRenderer = assert(self.bagRenderer, "Storage borrows the shared Bag renderer"),
    heroRenderer = assert(self.heroRenderer, "Storage borrows the shared Bag hero renderer"),
    applicationFrameIndex = assert(self.applicationFrameIndex, "PC applications borrow the selected frame"),
  }
end

---@param host PcApplicationHost active retained PC host
---@param runtime FieldRuntime runtime owners borrowed by the app renderers
function FieldPresentationResources:drawPcApplication(host, runtime)
  host:draw(self:pcApplicationResources(runtime))
  local plan = host:presentationPlan()
  if plan ~= nil then
    drawApplicationFrames(
      assert(love.graphics, "PC application drawing requires its host graphics namespace"),
      self,
      plan
    )
  end
end

-- Draws the active League ending through its prepared presentation owner:
-- the registration party, the save-status message, the credit roll and
-- The End, from the coordinator's immutable snapshot plus the live party
-- the congratulations phase registers. A pending bundle draws nothing; the
-- field world stays visible behind it. Draws only from admitted images and
-- the cached text the admission warmed: static lines admit before the first
-- draw, party species/move names cache on their first draw and never lease
-- again, and no new image is ever uploaded mid-frame.
---@param runtime FieldRuntime the live field runtime owning the ending
function FieldPresentationResources:drawEnding(runtime)
  local coordinator = runtime.gameClear
  if coordinator == nil or not coordinator:isActive() then
    return
  end
  local presentation = runtime.endingPresentation
  if presentation == nil or not presentation:isReady() then
    return
  end
  local status = coordinator:status()
  assert(type(status) == "table", "the active ending publishes its status")
  -- A pending required receipt paints nothing: the field world stays
  -- visible behind the held phase instead of drawing a partial surface.
  -- The requirement comes from the one feature-owned mapping; the
  -- presentation is required, so a missing mapping fails loudly.
  do
    local phase = status.phase
    local required =
      assert(presentation.requiredSectionsForPhase, "the ending presentation owns its phase receipt")(phase)
    if not presentation:isDrawReady(required) then
      return
    end
  end
  status.saveMessage = runtime.saveStatus
  -- Atomic state-to-render boundary: a ready receipt without its
  -- initialized immutable scene paints nothing. The scene constructs on
  -- the first fixed tick after admission; an outer update with a
  -- cold-to-ready receipt but no fixed tick yet (zero ticks from the
  -- accumulator) must keep the previous complete view instead of
  -- asserting in drawRegistration/drawCredits. The clock already holds
  -- on the missing scene; this holds the surface as well.
  if status.phase == "congratulations" and type(status.registration) ~= "table" then
    return
  end
  if status.phase == "credits" and type(status.credits) ~= "table" then
    return
  end
  if status.phase == "congratulations" and type(status.party) ~= "table" then
    status.party = self:endingRegistrationParty(runtime)
  end
  status.versionId = runtime.versionId
  local playerData = runtime.playerData
  if type(playerData) == "table" and type(playerData.profile) == "table" then
    status.playerName = playerData.profile.name
    -- Whole-party and cutscene drawing resolve trainer-conditional text
    -- and the cutscene player/friend variants from the same profile.
    if type(playerData.profile.trainerId) == "number" then
      status.trainerId = playerData.profile.trainerId
    end
    status.playerGender = playerData.profile.gender == 1 and "female" or "male"
  end
  presentation:draw({
    graphics = assert(love and love.graphics, "ending drawing requires its host graphics namespace"),
    textRenderer = assert(self.textRenderer, "ending drawing borrows the field text renderer"),
    windowRenderer = assert(self.windowRenderer, "ending drawing borrows the shared window renderer"),
    icons = self.monIconProvider,
    monCatalog = runtime.monCatalog,
    messageProvider = runtime.messageProvider,
    images = self._imagePool,
    cacheFs = runtime.cacheFs,
  }, status)
  -- A painted saving frame is the publication gate: catch-up fixed ticks
  -- in one outer update must not publish over a surface the player never
  -- saw. Headless compositions advance without a surface.
  if status.phase == "saving" and type(coordinator.noteSavingPresented) == "function" then
    coordinator:noteSavingPresented()
  end
end

-- The live non-Egg party the congratulations surface registers, snapshotted
-- for one draw. The staged candidate owns the durable record; this snapshot
-- only paints the surface the transaction is about to store.
---@param runtime FieldRuntime the live field runtime owning the party
---@return table<string, unknown>[] party
function FieldPresentationResources:endingRegistrationParty(runtime)
  local party = {}
  local monService = runtime.monService
  if monService == nil or type(monService.partyCount) ~= "function" then
    return party
  end
  local countOk, count = pcall(monService.partyCount, monService)
  if not countOk or type(count) ~= "number" then
    return party
  end
  local catalog = monService.catalog and monService:catalog() or nil
  for slot0 = 0, count - 1 do
    local monOk, mon = pcall(monService.partyMon, monService, slot0)
    if monOk and type(mon) == "table" and mon.isEgg ~= true and type(mon.species) == "string" then
      local level = mon.level
      if type(monService.partyMonDerived) == "function" then
        local derivedOk, derived = pcall(monService.partyMonDerived, monService, slot0)
        if derivedOk and type(derived) == "table" and type(derived.level) == "number" then
          level = derived.level
        end
      end
      local nickname = mon.nickname
      if (nickname == nil or nickname == "") and catalog ~= nil and type(catalog.species) == "table" then
        local speciesOk, species = pcall(catalog.species, catalog, mon.species)
        if speciesOk and type(species) == "table" and type(species.name) == "string" then
          nickname = species.name
        end
      end
      local otName
      local origin
      if type(mon.origin) == "table" then
        if type(mon.origin.trainerName) == "string" then
          otName = mon.origin.trainerName
        end
        origin = {
          trainerId = mon.origin.trainerId,
          trainerName = mon.origin.trainerName,
          game = mon.origin.game,
        }
      end
      party[#party + 1] = {
        species = mon.species,
        level = level,
        form = mon.form,
        personality = mon.personality,
        nickname = nickname or mon.species,
        otName = otName,
        origin = origin,
        met = mon.met,
        egg = mon.egg,
        fatefulEncounter = mon.fatefulEncounter == true,
        tradeKind = self:endingTradeKind(mon, runtime),
      }
    end
  end
  return party
end

-- The in-game trade behind one recorded member, matched exactly like the
-- trade service matches its loans (species, OT identity, personality).
-- Discovered once from the generated trade records; a missing trade owner
-- leaves every member on the ordinary link-trade branch.
---@param mon table<string, unknown> recorded member
---@param runtime FieldRuntime the live field runtime
---@return string? "shuckie", "kenya", or nil
function FieldPresentationResources:endingTradeKind(mon, runtime)
  local npcTrade = runtime ~= nil and runtime.npcTrade or nil
  if npcTrade == nil or type(npcTrade.tradeIdentity) ~= "function" then
    return nil
  end
  if self.endingTradeKindIds == nil then
    local found = {}
    for tradeId = 0, 31 do
      local ok, record = pcall(npcTrade.tradeIdentity, npcTrade, tradeId)
      if not ok or type(record) ~= "table" then
        break
      end
      if record.offeredSpecies == "SHUCKLE" then
        found.shuckie = tradeId
      elseif record.offeredSpecies == "SPEAROW" then
        found.kenya = tradeId
      end
    end
    self.endingTradeKindIds = found
  end
  local ids = self.endingTradeKindIds
  if ids == nil then
    return nil
  end
  if npcTrade == nil or type(npcTrade.isLoanMon) ~= "function" then
    return nil
  end
  if ids.shuckie ~= nil then
    local ok, isShuckie = pcall(npcTrade.isLoanMon, npcTrade, ids.shuckie, mon)
    if ok and isShuckie then
      return "shuckie"
    end
  end
  if ids.kenya ~= nil then
    local ok, isKenya = pcall(npcTrade.isLoanMon, npcTrade, ids.kenya, mon)
    if ok and isKenya then
      return "kenya"
    end
  end
  return nil
end

---@param status table<string, unknown> Apricorn Box status carrying its resolved plan
function FieldPresentationResources:drawApricornBox(status)
  local hostGraphics = love and love.graphics
  assert(type(hostGraphics) == "table", "Apricorn Box drawing requires its host graphics namespace")
  local plan = assert(status.presentation, "Apricorn Box carries its resolved application plan")
  local inputKey = assert(plan.inputKey, "Apricorn Box plan carries its input key")
  if inputKey == "blend-workshop" or inputKey == "blend-workshop-inactive" then
    drawBlendWorkshopPlan(self, hostGraphics, status, plan)
  else
    ApplicationPresentation.draw(hostGraphics, {
      graphics = hostGraphics,
      apricornBoxRenderer = self:getApricornBoxRenderer(),
    }, status, plan)
  end
  drawApplicationFrames(hostGraphics, self, plan)
end

-- Draws the Start Menu through its resolved plan: one borrowed resource
-- record (the owned renderer plus the host graphics namespace) executes
-- the interface's chosen render callback. Ownership stays here; the
-- callback borrows and never releases.
---@param status table<string, unknown> the menu wrapper status carrying presentation=plan
---@param graphics table<string, unknown>? host graphics namespace (defaults to love.graphics)
function FieldPresentationResources:drawStartMenu(status, graphics)
  local presentation = assert(status and status.presentation, "the start menu draws through its presentation plan")
  local hostGraphics = graphics or (love and love.graphics)
  assert(type(hostGraphics) == "table", "start menu drawing requires its host graphics namespace")
  ApplicationPresentation.draw(hostGraphics, {
    graphics = hostGraphics,
    startMenuRenderer = assert(self.startMenuRenderer, "start menu renderer is unavailable"),
    itemIcons = assert(self.itemIconProvider, "the start menu borrows the shared item icon provider"),
    monIcons = self.monIconProvider,
  }, status, presentation)
  drawApplicationFrames(hostGraphics, self, presentation)
end

-- Draws the script-owned party selection through the ordinary party
-- presenter: the same renderer and plan as the menu party. Draws only
-- while the host reports an active selection with a presentation plan;
-- an idle host or the plan-less empty shell draws nothing and fails
-- nothing. Never steps the screen.
---@param host table<string, unknown> the script-owned party selection host
function FieldPresentationResources:drawScriptParty(host)
  local status = host:status()
  if status == nil or status.presentation == nil then
    return
  end
  self:drawApplication(FieldApplicationIds.POKEMON, status)
end

-- Draws the active script mart over the retained field. Buy uses its
-- source-layered renderer; sale borrows the ordinary Bag presenter and its
-- already-owned hero and item resources.
---@param host table<string, unknown> the script-owned mart host
function FieldPresentationResources:drawMart(host)
  local status = host:status()
  if status == nil then
    return
  end
  if status.martKind == "sell" then
    self:drawApplication(FieldApplicationIds.BAG, status)
    return
  end
  assert(status.presentation, "active purchase child exposes a resolved mart plan")
  assert(self.martRenderer, "field presentation owns no mart renderer"):draw(
    status,
    status.presentation,
    { icons = assert(self.itemIconProvider, "mart rendering requires the shared item icons") }
  )
  -- The mart paints its resolved outer frames through the shared
  -- selected-frame pipeline like every other application does.
  drawApplicationFrames(
    assert(love and love.graphics, "mart frame drawing requires its host graphics namespace"),
    self,
    status.presentation
  )
end

-- Leases the one banner skin the status names and borrows the compiled
-- palette for its style. A replacement materializes the new image before
-- releasing the outgoing one, so a failed construction preserves the current
-- skin and at most one skin is retained for the field lifetime. The manifest
-- is required only when a status first draws.
---@param styleKey integer
---@return { image: love.Image, palette: FieldEntryAssetCache.BannerTextPalette }
function FieldPresentationResources:_bannerSkinFor(styleKey)
  local skin = self._bannerSkin
  if skin ~= nil and self._bannerSkinKey == styleKey then
    return skin
  end
  local manifest = assert(self.fieldEntryManifest, "the map-name banner requires the compiled field-entry manifest")
  local assetKey =
    assert(manifest.bannerStyles[styleKey], "the field-entry manifest has no banner style " .. tostring(styleKey))
  local asset = assert(manifest.assets[assetKey], "the field-entry manifest has no banner asset " .. assetKey)
  local path = assert(asset.image, "banner asset " .. assetKey .. " names no image")
  local sourcePalette = assert(
    manifest.bannerTextPalettes[styleKey],
    "the field-entry manifest has no banner palette " .. tostring(styleKey)
  )
  local viewPalette = {
    foreground = sourcePalette.foreground, -- borrowed, never mutated
    shadow = sourcePalette.shadow, -- borrowed, never mutated
    background = {
      r = sourcePalette.background.r,
      g = sourcePalette.background.g,
      b = sourcePalette.background.b,
      a = 0, -- normalized shader alpha, not persisted in the manifest
    },
  }
  local bytes = assert(self.cacheFs:read(path), "missing generated banner image " .. path)
  local graphics = assert(love and love.graphics, "the map-name banner needs its graphics namespace")
  local image = ImageDerivative.imageFromBytes(bytes, path, graphics)
  local filterOk, filterErr = pcall(function()
    image:setFilter("nearest", "nearest")
  end)
  if not filterOk then
    image:release()
    error(filterErr, 0)
  end
  if skin ~= nil then
    skin.image:release()
  end
  skin = { image = image, palette = viewPalette }
  self._bannerSkin = skin
  self._bannerSkinKey = styleKey
  return skin
end

-- Draws the transient area-name banner above the world and warp fade and below
-- script/foreground covers, fitted to the actual screen bounds.
-- A hidden banner paints nothing.
---@param banner FieldMapNameBanner the runtime's banner controller
---@param bounds LayoutGeometry.Rect actual host screen bounds
---@param coverAlpha number? black-cover alpha over the banner (the active
-- area preview's fade-in cover; nil outside a preview)
function FieldPresentationResources:drawMapNameBanner(banner, bounds, coverAlpha)
  local status = banner:status()
  if status == nil then
    return
  end
  assert(self.bannerRenderer, "field presentation owns no map-name banner renderer"):draw(status, bounds, coverAlpha)
end

local NO_VIEW = {}

-- The closed-field HUD reserves pointer-sized targets, never bare
-- visuals: every target covers at least 44 host pixels per axis.
local MIN_HUD_HIT = 44

-- The compact closed-field menu label and its logical box metrics: a
-- 6px margin from the usable corner and a 22px tall button holding the
-- native label plus the optional badge. The height fits the 16px field
-- font inside the 1px border/rim/inner chrome with no overlap.
local MENU_LABEL = "MENU"
local MENU_MARGIN = 6
local MENU_BOX_HEIGHT = 22
local MENU_LABEL_PAD = 8
local MENU_BADGE_GAP = 4

-- The MENU button chrome, sampled from the green button reference: the dark
-- outer border, the light mint rim, the mid-green inner border, and the
-- split green face (darker top, brighter bottom).
local MENU_BUTTON_COLORS = {
  border = { 36 / 255, 36 / 255, 36 / 255, 1 },
  rim = { 178 / 255, 243 / 255, 211 / 255, 1 },
  innerBorder = { 24 / 255, 170 / 255, 89 / 255, 1 },
  faceTop = { 24 / 255, 130 / 255, 65 / 255, 1 },
  faceBottom = { 24 / 255, 203 / 255, 113 / 255, 1 },
}
local MENU_BUTTON_CORNER_RADIUS = 4

-- The MENU face mid-band: the intermediate shading stripe between the
-- split tones, reusing the inner-border green. Two logical pixels tall,
-- sitting on the split so the dark top keeps its full half.
local MENU_BUTTON_MID_HEIGHT = 2

-- The MENU label shadow: the darker reference gray for contrast against
-- the green face. The dialogue shadow stays too light on this chrome.
local MENU_LABEL_SHADOW = { r = 105, g = 105, b = 105 }

-- The MENU badge scale: the key glyph renders slightly under native size
-- so its cap height sits closer to the label text beside it.
local MENU_BADGE_SCALE = 0.75

-- Grows one host span toward its minimum size inside its bounds, claiming
-- free room on the low side first so a stack keeps its resting edges.
---@param low number span start in host pixels
---@param high number span end in host pixels (exclusive)
---@param minSize number minimum host span
---@param boundLow number lowest admissible start
---@param boundHigh number highest admissible end
---@return number? start
---@return number? finish
local function expandSpan(low, high, minSize, boundLow, boundHigh)
  local start, finish = math.max(low, boundLow), math.min(high, boundHigh)
  if finish <= start then
    return nil, nil
  end
  local need = minSize - (finish - start)
  if need > 0 then
    local growth = math.min(start - boundLow, need)
    start = start - growth
    need = need - growth
  end
  if need > 0 then
    finish = finish + math.min(boundHigh - finish, need)
  end
  return start, finish
end

-- The closed-menu cluster's placement: the start menu surface at the scale
-- the menu itself resolves to on this display, translated so the cluster's
-- bottom-right corner rests on the actual screen's bottom-right corner,
-- displaced right by the slide offset. Nil when the menu has no placement.
---@param self FieldPresentationResources
---@param slideOffset integer logical displacement toward the right edge
---@param bounds LayoutGeometry.Rect actual host screen bounds
---@return LayoutGeometry.Placement?
local function shortcutPlacement(self, slideOffset, bounds)
  local layout = assert(self._shortcutLayout, "the shortcut placement requires the start menu layout")
  local pane = layout:resolve(self._measureDisplay(), NO_VIEW).panes[1]
  if pane == nil then
    return nil
  end
  local scale = pane.placement.scale
  local measurement = self._measureDisplay()
  local ratio = type(measurement) == "table" and measurement.pixelRatio or 1
  if type(ratio) ~= "number" or ratio ~= ratio or ratio <= 0 then
    ratio = 1
  end
  -- The closed HUD never magnifies past two framebuffer pixels per
  -- source pixel, whatever an overriding resolver fits: the cap applies
  -- in host units here, not in a second layout pass.
  scale = math.min(scale, 2 / ratio)
  local cluster = StartMenuRenderer.shortcutBounds(self.uiManifest.startMenu)
  local origin = {
    x = bounds.x + bounds.width - (cluster.x + cluster.width - slideOffset) * scale,
    y = bounds.y + bounds.height - (cluster.y + cluster.height) * scale,
  }
  return {
    frame = {
      x = origin.x,
      y = origin.y,
      width = NativeDisplay.WIDTH * scale,
      height = NativeDisplay.HEIGHT * scale,
    },
    origin = origin,
    scale = scale,
    logicalWidth = NativeDisplay.WIDTH,
    logicalHeight = NativeDisplay.HEIGHT,
    clipRect = bounds,
  }
end

-- The widest badge glyph slot reserves the badge section's space beside
-- the closed-menu label.
---@param uiManifest table<string, unknown>
---@return integer
local function menuBadgeSlotWidth(uiManifest)
  local section = assert(uiManifest.inputGlyphs, "field UI manifest carries no badge section")
  local slotWidth = 0
  for _, glyph in pairs(section.glyphs) do
    slotWidth = math.max(slotWidth, glyph.width)
  end
  return slotWidth
end

---@param uiManifest table<string, unknown>
---@param labelWidth number
---@return number
local function closedHudMenuBoxWidth(uiManifest, labelWidth)
  return MENU_LABEL_PAD * 2 + labelWidth + MENU_BADGE_GAP + menuBadgeSlotWidth(uiManifest)
end

-- The logical slide distance that carries the whole closed HUD off-screen:
-- the right-edge shortcut cluster needs its own width, while the bottom-left
-- MENU button needs its left margin plus its full box width.
---@param uiManifest table<string, unknown>
---@param fontDef FieldFontDef
---@return integer
function FieldPresentationResources.closedHudSlideDistance(uiManifest, fontDef)
  local startMenu = assert(uiManifest.startMenu, "the field UI manifest carries no start menu section")
  local clusterWidth = StartMenuRenderer.shortcutBounds(startMenu).width
  local labelWidth = FieldDialogueTheme.measureText(fontDef)(MENU_LABEL)
  local menuExtent = MENU_MARGIN + closedHudMenuBoxWidth(uiManifest, labelWidth)
  local distance = math.max(clusterWidth, menuExtent)
  assert(distance % 1 == 0 and distance > 0, "the closed-HUD slide distance must be a positive integer")
  return distance --[[@as integer]]
end

-- The closed-field menu target: a compact bottom-left box with the native
-- label and, only when the semantic badge resolves for the observed
-- family, the reserved badge space beside it. Pointer-only families get
-- the label alone, never a misleading hint. The hit rect covers the
-- pointer minimum; the missing badge section fails admission, while an
-- unreadable atlas in a headless composition simply draws label-only.
---@param self FieldPresentationResources
---@param usable LayoutGeometry.Rect the usable world rect in host pixels
---@param scale number host pixels per source pixel
---@param profile table<string, unknown>? observed host input snapshot; nil draws label-only
---@param origin { x: number, y: number } the placement origin mapping cluster-local zero
---@param slideOffset integer? logical displacement toward the left edge; the menu slides left with the shared HUD offset
---@return { visual: LayoutGeometry.Rect, visualLogical: LayoutGeometry.Rect, hit: LayoutGeometry.Rect, hint: table<string, integer>? }?
local function closedHudMenu(self, usable, scale, profile, origin, slideOffset)
  local offset = slideOffset or 0
  assert(type(offset) == "number" and offset % 1 == 0 and offset >= 0, "the menu slide needs a non-negative offset")
  local text = assert(self.textRenderer, "the closed menu needs its text renderer")
  local boxWidth = closedHudMenuBoxWidth(self.uiManifest, text:textWidth(MENU_LABEL))
  local hint = profile ~= nil and self._inputGlyphs ~= nil and self._inputGlyphs:resolve("x", profile) or nil
  local visual = {
    x = usable.x + MENU_MARGIN * scale - offset * scale,
    y = usable.y + usable.height - MENU_MARGIN * scale - MENU_BOX_HEIGHT * scale,
    width = boxWidth * scale,
    height = MENU_BOX_HEIGHT * scale,
  }
  -- The draw transform maps the cluster placement's logical frame, whose
  -- origin is the cluster-local zero: convert the host box back once so
  -- drawing lands exactly on the hit box.
  local visualLogical = {
    x = (visual.x - origin.x) / scale,
    y = (visual.y - origin.y) / scale,
    width = visual.width / scale,
    height = visual.height / scale,
  }
  local hitLeft, hitRight =
    expandSpan(visual.x, visual.x + visual.width, MIN_HUD_HIT, usable.x, usable.x + usable.width)
  local hitTop, hitBottom =
    expandSpan(visual.y, visual.y + visual.height, MIN_HUD_HIT, usable.y, usable.y + usable.height)
  if hitLeft == nil or hitRight == nil or hitTop == nil or hitBottom == nil then
    return nil
  end
  return {
    visual = visual,
    visualLogical = visualLogical,
    hit = { x = hitLeft, y = hitTop, width = hitRight - hitLeft, height = hitBottom - hitTop },
    hint = hint,
  }
end

-- One closed-field HUD geometry snapshot: the capped-scale placement for
-- drawing plus host hit rects for every visible target. Draw and hit
-- mapping consume the same value, so a painted control answers exactly
-- where it paints. Hit rects cover at least 44 host pixels per axis,
-- expand into free room low-side first, chain top-down without overlap,
-- and clip to the usable bounds; when room runs out the survivors stay
-- valid and disjoint instead of turning invisible.
---@class ClosedHudPlanSlot
---@field visual LayoutGeometry.Rect
---@field hit LayoutGeometry.Rect

---@class ClosedHudPlanMenu
---@field visual LayoutGeometry.Rect
---@field visualLogical LayoutGeometry.Rect
---@field hit LayoutGeometry.Rect
---@field hint table<string, integer>?

---@class ClosedHudPlan
---@field placement table<string, unknown>
---@field scale number
---@field usable LayoutGeometry.Rect
---@field menu ClosedHudPlanMenu?
---@field slots table<integer, ClosedHudPlanSlot>
---@field shoes ClosedHudPlanSlot?

---@param self FieldPresentationResources
---@param usable LayoutGeometry.Rect the usable world rect in host pixels
---@param slideOffset integer logical displacement toward the right edge
---@param registeredCount integer how many slots hold a registered item
---@param shoesVisible boolean whether the Running Shoes button shows
---@param menuProfile table<string, unknown>? observed host input snapshot
---@param menuVisible boolean? whether the closed menu is included in this plan
---@return ClosedHudPlan? plan
local function closedHudPlan(self, usable, slideOffset, registeredCount, shoesVisible, menuProfile, menuVisible)
  local placement = shortcutPlacement(self, slideOffset, usable)
  if placement == nil then
    return nil
  end
  local scale = placement.scale
  local origin = assert(placement.origin, "the closed-HUD placement carries its origin")
  local plan = {
    placement = placement,
    scale = scale,
    usable = { x = usable.x, y = usable.y, width = usable.width, height = usable.height },
    menu = nil,
    slots = {},
    shoes = nil,
  }
  if menuVisible == true or menuProfile ~= nil then
    plan.menu = closedHudMenu(self, usable, scale, menuProfile, origin, slideOffset)
    if plan.menu == nil then
      return nil
    end
  end
  local startMenu = assert(self.uiManifest.startMenu, "the field UI manifest carries no start menu section")
  local tabs = assert(startMenu.registeredItems, "the start menu must carry its registered-item tabs")
  local farRight = usable.x + usable.width
  local farBottom = usable.y + usable.height
  -- The next visible control's top bounds this one; the menu only narrows
  -- the horizontal span while their rows intersect.
  local visualTops = {}
  for slot = 1, registeredCount do
    local tab = assert(tabs[slot], "the start menu carries its registered-item tab")
    local button = assert(tab.button, "the registered-item tab carries its button")
    local anchor = assert(button.anchor, "the registered-item button carries its anchor")
    local visual = assert(button.visual, "the registered-item button carries its visual")
    local offset = assert(visual.offset, "the registered-item visual carries its offset")
    assert(visual.rect, "the registered-item visual carries its rect")
    visualTops[slot] = origin.y + (anchor.y + offset.y) * scale
  end
  local shoesTop = nil
  if shoesVisible then
    local shoesSection = assert(startMenu.runningShoes, "the start menu carries its running-shoes section")
    local shoesHit = assert(shoesSection.hitRect, "the running-shoes section carries its hit rect")
    shoesTop = origin.y + shoesHit.y * scale
  end
  local previousBottom = usable.y
  for slot = 1, registeredCount do
    local tab = assert(tabs[slot], "the start menu carries its registered-item tab")
    local button = assert(tab.button, "the registered-item tab carries its button")
    local anchor = assert(button.anchor, "the registered-item button carries its anchor")
    local visual = assert(button.visual, "the registered-item button carries its visual")
    local offset = assert(visual.offset, "the registered-item visual carries its offset")
    local rect = assert(visual.rect, "the registered-item visual carries its rect")
    local visualLeft = origin.x + (anchor.x + offset.x) * scale
    local visualTop = assert(visualTops[slot], "the cluster tab carries its top")
    local visualWidth = rect.width * scale
    local visualHeight = rect.height * scale
    local nextTop = farBottom
    if slot < registeredCount then
      nextTop = visualTops[slot + 1]
    elseif shoesTop ~= nil then
      nextTop = shoesTop
    end
    local hitTop, hitBottom = expandSpan(visualTop, visualTop + visualHeight, MIN_HUD_HIT, previousBottom, nextTop)
    if hitTop ~= nil and hitBottom ~= nil then
      local visibleLeft, visibleRight = expandSpan(visualLeft, visualLeft + visualWidth, 0, usable.x, farRight)
      if visibleLeft ~= nil and visibleRight ~= nil then
        local boundLeft = usable.x
        local menu = plan.menu
        if menu ~= nil and hitTop < menu.hit.y + menu.hit.height and hitBottom > menu.hit.y then
          boundLeft = math.max(boundLeft, menu.hit.x + menu.hit.width)
        end
        local hitLeft, hitRight = expandSpan(visibleLeft, visibleRight, MIN_HUD_HIT, boundLeft, farRight)
        if hitLeft ~= nil and hitRight ~= nil then
          plan.slots[slot] = {
            visual = {
              x = visibleLeft,
              y = math.max(visualTop, usable.y),
              width = visibleRight - visibleLeft,
              height = math.min(visualTop + visualHeight, farBottom) - math.max(visualTop, usable.y),
            },
            hit = { x = hitLeft, y = hitTop, width = hitRight - hitLeft, height = hitBottom - hitTop },
          }
          previousBottom = hitBottom
        end
      end
    end
  end
  if shoesVisible then
    local shoesSection = assert(startMenu.runningShoes, "the start menu carries its running-shoes section")
    local shoesRect = assert(shoesSection.hitRect, "the running-shoes section carries its hit rect")
    local visualLeft = origin.x + shoesRect.x * scale
    local visualTop = origin.y + shoesRect.y * scale
    local visualWidth = shoesRect.width * scale
    local visualHeight = shoesRect.height * scale
    local hitTop, hitBottom = expandSpan(visualTop, visualTop + visualHeight, MIN_HUD_HIT, previousBottom, farBottom)
    local visibleLeft, visibleRight = expandSpan(visualLeft, visualLeft + visualWidth, 0, usable.x, farRight)
    if hitTop ~= nil and hitBottom ~= nil and visibleLeft ~= nil and visibleRight ~= nil then
      local boundLeft = usable.x
      local menu = plan.menu
      if menu ~= nil and hitTop < menu.hit.y + menu.hit.height and hitBottom > menu.hit.y then
        boundLeft = math.max(boundLeft, menu.hit.x + menu.hit.width)
      end
      local hitLeft, hitRight = expandSpan(visibleLeft, visibleRight, MIN_HUD_HIT, boundLeft, farRight)
      if hitLeft ~= nil and hitRight ~= nil then
        plan.shoes = {
          visual = {
            x = visibleLeft,
            y = math.max(visualTop, usable.y),
            width = visibleRight - visibleLeft,
            height = math.min(visualTop + visualHeight, farBottom) - math.max(visualTop, usable.y),
          },
          hit = { x = hitLeft, y = hitTop, width = hitRight - hitLeft, height = hitBottom - hitTop },
        }
      end
    end
  end
  return plan
end

-- The closed-field menu target: a compact bottom-left box with the native
-- label and, only when the semantic badge resolves for the observed
-- family, the reserved badge space beside it. Pointer-only families get
-- the label alone, never a misleading hint.
---@param self FieldPresentationResources
---@param usable LayoutGeometry.Rect the usable world rect in host pixels
---@param profile table<string, unknown>? observed host input snapshot; nil draws label-only
---@return { visual: LayoutGeometry.Rect, visualLogical: LayoutGeometry.Rect, hit: LayoutGeometry.Rect, hint: table<string, integer>? }? the menu record, nil when no valid menu target fits
function FieldPresentationResources:closedHudMenuRect(usable, profile)
  local plan = FieldPresentationResources.closedHudPlan(self, usable, 0, false, 0, profile, true)
  return plan ~= nil and plan.menu or nil
end

---@param usable LayoutGeometry.Rect host bounds
---@param registeredCount integer visible registered shortcuts
---@param shoesVisible boolean whether the Running Shoes shortcut is visible
---@param slideOffset integer cluster displacement
---@param menuProfile table<string, unknown>? observed host input profile
---@param menuVisible boolean whether the menu target is included
---@return ClosedHudPlan? resolved plan
function FieldPresentationResources:closedHudPlan(
  usable,
  registeredCount,
  shoesVisible,
  slideOffset,
  menuProfile,
  menuVisible
)
  return closedHudPlan(self, usable, slideOffset, registeredCount, shoesVisible, menuProfile, menuVisible)
end

---@param usable LayoutGeometry.Rect the usable world rect in host pixels
---@param profile table<string, unknown>? observed host input snapshot; nil draws label-only
---@param registeredCount integer? visible registered shortcut count
---@param shoesVisible boolean? whether the Running Shoes shortcut is visible
---@param slideOffset integer? visible shortcut slide displacement
---@return { menu: ClosedHudPlanMenu, placement: LayoutGeometry.Placement }? shared menu plan and placement, nil when the cluster has no placement
function FieldPresentationResources:closedHudMenuPlan(usable, profile, registeredCount, shoesVisible, slideOffset)
  local plan = FieldPresentationResources.closedHudPlan(
    self,
    usable,
    registeredCount or 0,
    shoesVisible == true,
    slideOffset or 0,
    profile,
    true
  )
  if plan == nil then
    return nil
  end
  return { menu = plan.menu, placement = plan.placement }
end

-- Draws the Running Shoes toggle and registered-item tabs over the field
-- while it is free: the cluster keeps its start menu layout at the
-- bottom-right corner and slides off the right edge by the slide offset.
-- The shared plan paints the visuals; hit mapping reads the same value.
---@param shortcuts FieldShortcuts
---@param plan ClosedHudPlan resolved plan also used for input hit testing
function FieldPresentationResources:drawFieldShortcuts(shortcuts, plan)
  assert(self.startMenuRenderer, "start menu renderer is unavailable"):drawShortcuts(
    shortcuts,
    plan.placement,
    assert(self.itemIconProvider, "the shortcuts borrow the shared item icon provider")
  )
end

-- Draws the compact closed-field menu button from its plan record: the
-- shared green Button chrome with its intermediate mid-band, the
-- high-contrast label, and the family-truthful badge only when the plan
-- reserved its space.
---@param menu { visualLogical: LayoutGeometry.Rect, hint: table<string, integer>? } the menu plan record
---@param placement LayoutGeometry.Placement the closed-HUD placement
function FieldPresentationResources:drawClosedHudMenu(menu, placement)
  local graphics = assert(love and love.graphics, "the closed menu needs its host graphics namespace")
  local text = assert(self.textRenderer, "the closed menu needs its text renderer")
  local logical = assert(menu.visualLogical, "the menu plan carries its logical box")
  local palette = FieldTextRenderer.dialoguePalette(assert(text.fontDef, "menu text requires the field font"))
  -- The glyph background class must stay transparent here: the dialogue
  -- palette's window fill suits window frames, but on the button it would
  -- paint an opaque box behind each glyph over the green face. The ink
  -- goes white for contrast against the green; the shadow goes darker
  -- than the dialogue shadow, which stays too light on this chrome.
  palette.background = { r = 0, g = 0, b = 0, a = 0 }
  palette.foreground = { r = 255, g = 255, b = 255 }
  palette.shadow = MENU_LABEL_SHADOW
  local button = Button.resolve({
    rect = { x = logical.x, y = logical.y, width = logical.width, height = logical.height },
    borderWidth = 1,
    rimWidth = 1,
    innerBorderWidth = 1,
    cornerRadius = MENU_BUTTON_CORNER_RADIUS,
    faceSplit = 0.5,
    contentInsetX = 4,
    contentInsetY = 2,
  })
  graphics.push("all")
  LogicalSurface.draw(graphics, placement, function()
    graphics.setColor(1, 1, 1, 1)
    Button.draw(graphics, button, MENU_BUTTON_COLORS)
    local faceRect = button.face.rect
    local mid = MENU_BUTTON_COLORS.innerBorder
    graphics.setColor(mid[1], mid[2], mid[3], mid[4])
    graphics.rectangle("fill", faceRect.x, button.face.splitY, faceRect.width, MENU_BUTTON_MID_HEIGHT)
    graphics.setColor(1, 1, 1, 1)
    local labelY = logical.y + (logical.height - 16) / 2
    if menu.hint ~= nil then
      local badgeWidth = menu.hint.width * MENU_BADGE_SCALE
      local badgeHeight = menu.hint.height * MENU_BADGE_SCALE
      local badgeX = logical.x + MENU_LABEL_PAD
      local badgeY = logical.y + (logical.height - badgeHeight) / 2
      local lease = assert(self._inputGlyphLease, "a reserved badge needs its prepared atlas lease")
      local quadKey = string.format("%d:%d:%d:%d", menu.hint.x, menu.hint.y, menu.hint.width, menu.hint.height)
      local cached = self._menuBadgeQuad
      if cached == nil or cached.key ~= quadKey or cached.lease ~= lease then
        cached = {
          key = quadKey,
          lease = lease,
          quad = graphics.newQuad(
            menu.hint.x,
            menu.hint.y,
            menu.hint.width,
            menu.hint.height,
            lease.width,
            lease.height
          ),
        }
        self._menuBadgeQuad = cached
      end
      lease:drawQuad(graphics, cached.quad, badgeX, badgeY, 0, MENU_BADGE_SCALE, MENU_BADGE_SCALE)
      text:drawTextWithPalette(MENU_LABEL, badgeX + badgeWidth + MENU_BADGE_GAP, labelY, palette)
    else
      local labelWidth = text:textWidth(MENU_LABEL)
      text:drawTextWithPalette(MENU_LABEL, logical.x + (logical.width - labelWidth) / 2, labelY, palette)
    end
  end)
  graphics.pop()
end

-- The closed-menu shortcut under a host point: the Running Shoes button
-- while it shows, or the registered slot whose tab lies there among the first
-- `registeredCount` tabs; nil when the point misses them all. The shared
-- plan answers, so hit testing matches the painted cluster exactly.
---@param registeredCount integer how many slots hold a registered item
---@param shoesVisible boolean whether the Running Shoes button shows
---@param slideOffset integer shared HUD slide displacement in logical pixels
---@param bounds LayoutGeometry.Rect actual host screen bounds
---@param x number host x
---@param y number host y
---@param menuProfile table<string, unknown>? profile when the menu target is visible
---@param menuVisible boolean? whether the menu target is visible
---@return "menu"|integer|"running_shoes"|nil
function FieldPresentationResources:shortcutAt(
  registeredCount,
  shoesVisible,
  slideOffset,
  bounds,
  x,
  y,
  menuProfile,
  menuVisible
)
  if x < bounds.x or y < bounds.y or x >= bounds.x + bounds.width or y >= bounds.y + bounds.height then
    return nil
  end
  local plan = FieldPresentationResources.closedHudPlan(
    self,
    bounds,
    registeredCount,
    shoesVisible,
    slideOffset,
    menuProfile,
    menuVisible == true
  )
  if plan == nil then
    return nil
  end
  local function inside(hit)
    return x >= hit.x and y >= hit.y and x < hit.x + hit.width and y < hit.y + hit.height
  end
  if plan.menu ~= nil and inside(plan.menu.hit) then
    return "menu"
  end
  if plan.shoes ~= nil and inside(plan.shoes.hit) then
    return "running_shoes"
  end
  for slot = 1, registeredCount do
    local entry = plan.slots[slot]
    if entry ~= nil and inside(entry.hit) then
      return slot
    end
  end
  return nil
end

-- Draws an open source floor box on the MAIN field surface at its source tile
-- placement: a framed window four tiles high with the source title on the first
-- row and the floor label indented by its own source offset on the second. The
-- host owns the window's lifetime; this only paints the current snapshot.
-- The placement is the runtime-owned resolved 256x192 interface geometry,
-- so a source tile coordinate lands on the same host pixel for both the
-- floor box and the money box whatever the camera zoom is.
---@param window table<string, unknown> the floor window snapshot
---@param placement LayoutGeometry.Placement the resolved MAIN field screen
function FieldPresentationResources:drawFloorWindow(window, placement)
  local graphics = assert(love and love.graphics, "floor window drawing requires its host graphics namespace")
  local text = assert(self.textRenderer, "floor window drawing borrows the field text renderer")
  local windowRenderer = assert(self.windowRenderer, "floor window drawing borrows the shared field-window renderer")
  local title = assert(window.title, "the source floor window carries its title text")
  local label = assert(window.label, "the source floor window carries its floor label text")
  local inset = assert(window.labelInset, "the source floor label carries its row offset")
  local widthTiles = math.max(4, math.ceil((math.max(text:textWidth(title), inset + text:textWidth(label)) + 8) / 8))
  local box = {
    x = window.tileX * 8,
    y = window.tileY * 8,
    width = widthTiles * 8,
    height = window.heightTiles * 8,
  }
  local frameIndex = assert(self.applicationFrameIndex, "field presentation owns no application frame index")
  local palette = FieldTextRenderer.dialoguePalette(assert(text.fontDef, "floor window text requires the field font"))
  graphics.push("all")
  LogicalSurface.draw(graphics, placement, function()
    windowRenderer:drawWindow(box, frameIndex, text:windowBackgroundColor())
    text:drawTextWithPalette(title, box.x, box.y, palette)
    text:drawTextWithPalette(label, box.x + inset, box.y + 16, palette)
  end)
  graphics.pop()
end

-- Leases the one selected area-preview image the status names. A replacement
-- materializes the new image before releasing the outgoing one, so a failed
-- construction preserves the current selection and at most one preview image
-- is retained for the field lifetime. A missing generated G4IM raster is a terminal
-- cache-integrity error named by its path; it never degrades to a substitute.
-- Completes the required glyph atlas request outside draw. The prepared
-- resolver is pure and borrows the shared pool's single image lease.
---@return boolean ready
function FieldPresentationResources:prepareInputGlyphs()
  if self._inputGlyphs ~= nil then
    return true
  end
  local pool = assert(self._imagePool, "field presentation borrows the shared image owner")
  local token = assert(self._inputGlyphToken, "field presentation requested its required glyph atlas")
  local status, failure = pool:poll(token)
  if status == "pending" then
    return false
  end
  assert(status == "ready", "missing required field input glyph atlas: " .. tostring(failure))
  local lease = pool:acquire(token)
  self._inputGlyphToken = nil
  self._inputGlyphLease = lease
  self._inputGlyphs = InputGlyphs.new(assert(self.uiManifest.inputGlyphs))
  return true
end

---@param imageKey string
---@return love.Image
function FieldPresentationResources:_previewImageFor(imageKey)
  local retained = self._previewImage
  if retained ~= nil and self._previewImageKey == imageKey then
    return retained
  end
  local manifest = assert(self.fieldEntryManifest, "the area preview requires the compiled field-entry manifest")
  local asset = assert(manifest.assets[imageKey], "the field-entry manifest has no preview asset " .. imageKey)
  local path = assert(asset.image, "preview asset " .. imageKey .. " names no image")
  local bytes = assert(self.cacheFs:read(path), "missing generated preview image " .. path)
  local graphics = assert(love and love.graphics, "the area preview needs its graphics namespace")
  local image = ImageDerivative.imageFromBytes(bytes, path, graphics)
  image:setFilter("nearest", "nearest")
  if retained ~= nil then
    retained:release()
  end
  self._previewImage = image
  self._previewImageKey = imageKey
  return image
end

-- Draws the active time-aware area preview above the committed world and the
-- warp fade and below the area-name banner, anchored to the canonical MAIN
-- reference frame. The status carries the selected image key and alphas.
---@param status { imageKey: string, imageAlpha: number, blackAlpha: number }
---@param referenceFrame LayoutGeometry.Rect canonical MAIN field screen
function FieldPresentationResources:drawAreaPreview(status, referenceFrame)
  assert(self.areaPreviewRenderer, "field presentation owns no area-preview renderer"):draw(status, referenceFrame)
end

-- The species picture of one open field picture window (opcodes 452/453): the
-- generated portrait page the selector belongs to, realized once per page and
-- kept while it is the live picture. A replaced page releases its image exactly
-- once; the window only names a selector and a frame.
---@param pageId integer generated portrait page identity
---@return love.Image
function FieldPresentationResources:_monPictureImageFor(pageId)
  local cached = self._monPictureImage
  if cached ~= nil and self._monPicturePageId == pageId then
    return cached
  end
  local path = MonCache.portraitPagePath(pageId)
  local bytes = assert(self.cacheFs:read(path), "missing generated portrait page image " .. path)
  local graphics = assert(love and love.graphics, "the field picture window needs its graphics namespace")
  local image = ImageDerivative.imageFromBytes(bytes, path, graphics)
  local filterOk, filterErr = pcall(function()
    image:setFilter("nearest", "nearest")
  end)
  if not filterOk then
    image:release()
    error(filterErr, 0)
  end
  if cached ~= nil then
    cached:release()
  end
  self._monPictureImage = image
  self._monPicturePageId = pageId
  return image
end

-- Paints the open species picture window at the source's own MAIN-layer tiles:
-- the portrait frame sits at the window's authored placement and scales with
-- the field's resolved pixel scale, exactly like the other MAIN-display
-- windows. A closed window paints nothing.
---@param status table<string, unknown>? the open picture window status
---@param placement LayoutGeometry.Placement the resolved MAIN field screen
function FieldPresentationResources:drawMonPicture(status, placement)
  if status == nil then
    return
  end
  assert(type(status) == "table", "the picture window reports a record while open")
  local frame = assert(status.frame, "the open picture window carries its picture frame")
  local image = self:_monPictureImageFor(assert(status.pageId, "the open picture window carries its page"))
  local placementFrame = placement.frame
  local originX = FieldMonPictureWindow.SOURCE_TILE_X * FieldMonPictureWindow.TILE_PIXELS + frame.x
  local originY = FieldMonPictureWindow.SOURCE_TILE_Y * FieldMonPictureWindow.TILE_PIXELS + frame.y
  local lg = love.graphics
  local prevR, prevG, prevB, prevA = lg.getColor()
  local prevScissorX, prevScissorY, prevScissorW, prevScissorH = lg.getScissor()
  lg.setColor(1, 1, 1, 1)
  local x = placementFrame.x + originX * placement.scale
  local y = placementFrame.y + originY * placement.scale
  local width = frame.width * placement.scale
  local height = frame.height * placement.scale
  lg.setScissor(x, y, width, height)
  lg.draw(image, x - frame.x * placement.scale, y - frame.y * placement.scale, 0, placement.scale, placement.scale)
  if prevScissorW ~= nil then
    lg.setScissor(prevScissorX, prevScissorY, prevScissorW, prevScissorH)
  else
    lg.setScissor()
  end
  lg.setColor(prevR, prevG, prevB, prevA)
end

-- Progresses live field-move model clips on the host update and reports
-- terminal requests back to the cue owner for fixed-tick completion.
---@param cue table<string, unknown> live field-move cue owner
function FieldPresentationResources:updateFieldMoveEffects(cue)
  local requests = assert(cue.effectPresentations, "field-move presentation needs the cue owner")(cue)
  local renderer = self.fieldMoveEffectRenderer
  if renderer == nil then
    assert(#requests == 0, "active field-move effects require their live model presenter")
    return
  end
  local completed = renderer:updateFixed(requests)
  for _, id in ipairs(completed) do
    assert(cue.reportEffectCompletion, "field-move cue owns presenter completion reports")(cue, id)
  end
end

-- Demands the selected cut-in portrait page at foreground urgency. A cold
-- page (shortly after boot, before the party prefetch stages it) waits for a
-- later update, as does a missing demand host that cannot enroll anything
-- yet; a terminal worker failure names its page.
---@param derivedAssets table<string, function>? semantic derived-asset host
---@param pageId integer selected portrait page identity
---@return boolean ready true once the page is staged for the read below
local function demandCutInPortraitPage(derivedAssets, pageId)
  local request = type(derivedAssets) == "table" and derivedAssets.requestMonPortraitPage or nil
  if type(request) ~= "function" then
    return false
  end
  local ready, failure = request(pageId, "required")
  if failure ~= nil then
    error("field-move cut-in portrait demand failed for page " .. tostring(pageId) .. ": " .. tostring(failure), 0)
  end
  return ready == true
end

-- Admits the banner, selected mon icon, and gendered trainer frames before the
-- source timeline can advance. A cold portrait page holds admission for a
-- later update instead of reading unstaged bytes: the cue timeline waits for
-- its receipt, so the cut-in simply starts once the demanded page is staged.
-- A terminal portrait demand failure names its page.
---@param status table<string, unknown>?
---@param derivedAssets table<string, function>? semantic derived-asset host demanding the portrait page
---@return integer? requestId resource receipt bound to the admitted cut-in, nil while the portrait page is still compiling
function FieldPresentationResources:prepareFieldMoveCutIn(status, derivedAssets)
  if status == nil then
    return nil
  end
  assert(
    status.variant == "banner" or status.variant == "fly" or status.variant == "fly_with_follower",
    "unknown field-move cut-in variant"
  )
  if status.variant == "fly_with_follower" then
    for _, sequence in ipairs({ 1, 3 }) do
      self:prepareFlySpriteImages({
        playerGender = status.playerGender,
        trainerSequence = sequence,
        showTrainer = true,
        showFlyer = false,
      })
    end
    self:prepareFlySpriteImages({ showTrainer = false, showFlyer = true })
    return assert(status.id, "cut-in preparation returns its request receipt")
  end
  if status.variant == "fly" then
    for _, sequence in ipairs({ 6, 1, 3 }) do
      self:prepareFlySpriteImages({
        playerGender = status.playerGender,
        trainerSequence = sequence,
        showTrainer = true,
        showFlyer = false,
      })
    end
    self:prepareFlySpriteImages({ showTrainer = false, showFlyer = true })
  else
    self:prepareFlySpriteImages({
      playerGender = status.playerGender,
      trainerSequence = status.trainerSequence,
      showTrainer = true,
      showFlyer = status.showFlySprites == true,
    })
  end
  local manifest = self._fieldMoveCutInManifest
  if manifest == nil then
    manifest = FieldMoveCutInBannerAssetCache.loadManifest(self.cacheFs)
    self._fieldMoveCutInManifest = manifest
  end
  if self._fieldMoveCutInImage == nil then
    local asset = assert(manifest.assets[manifest.banner], "cut-in manifest carries its banner image")
    local bytes = assert(self.cacheFs:read(asset.image), "missing generated field-move cut-in banner " .. asset.image)
    local graphics = assert(love and love.graphics, "field-move cut-in preparation requires love.graphics")
    local image = ImageDerivative.imageFromBytes(bytes, asset.image, graphics)
    image:setFilter("nearest", "nearest")
    self._fieldMoveCutInImage = image
  end
  for _, scrollSprite in ipairs(manifest.scrollSprites) do
    for _, frame in ipairs(scrollSprite.frames) do
      local path = frame.image
      if self._flyCutInImages[path] == nil then
        local bytes = assert(self.cacheFs:read(path), "missing generated cut-in scroll frame " .. path)
        local graphics = assert(love and love.graphics, "cut-in scroll preparation requires love.graphics")
        local image = ImageDerivative.imageFromBytes(bytes, path, graphics)
        image:setFilter("nearest", "nearest")
        self._flyCutInImages[path] = image
      end
    end
  end
  local mon = assert(status.mon, "a move cut-in carries its selected mon identity")
  if self._fieldMovePortraitManifest == nil then
    local portraitManifest = assert(
      self.cacheFs:loadLua(MonCache.portraitManifestPath()),
      "field-move cut-ins require the generated Pokémon portrait manifest"
    )
    assert(
      require("libs.assets.src.MonAssetSchema").isValidPortraitManifest(portraitManifest),
      "field-move cut-in portraits satisfy the generated mon contract"
    )
    self._fieldMovePortraitManifest = portraitManifest
  end
  local selector = assert(mon.portraitSelector, "cut-in mon identity carries its resolved portrait selector")
  local portrait = assert(self._fieldMovePortraitManifest.entries[selector], "selected mon has a front portrait")
  local pageId = assert(portrait.pageId, "selected mon portrait carries its page")
  if not demandCutInPortraitPage(derivedAssets, pageId) then
    return nil
  end
  local page = assert(self._fieldMovePortraitManifest.pages[pageId])
  local frame = assert(portrait.frames[1], "selected mon portrait carries its opening frame")
  local graphics = assert(love and love.graphics, "field-move portrait admission requires love.graphics")
  self._fieldMoveCutInPortraitReceipt = {
    id = assert(status.id, "portrait receipt is bound to its cut-in"),
    image = self:_monPictureImageFor(pageId),
    quad = graphics.newQuad(frame.x, frame.y, frame.width, frame.height, page.width, page.height),
    width = frame.width,
    height = frame.height,
  }
  return assert(status.id, "cut-in preparation returns its request receipt")
end

---@param status table<string, unknown>
function FieldPresentationResources:prepareFieldMoveLanding(status)
  self:prepareFlySpriteImages(status)
end

---@param status table<string, unknown>
function FieldPresentationResources:prepareFlySpriteImages(status)
  local function prepare(record)
    local path = assert(record.path, "Fly sprite frames carry generated texture paths")
    if self._flyCutInImages[path] == nil then
      local bytes = assert(self.cacheFs:read(path), "missing generated Fly sprite " .. path)
      local graphics = assert(love and love.graphics, "Fly sprite preparation requires love.graphics")
      local image = ImageDerivative.imageFromBytes(bytes, path, graphics)
      image:setFilter("nearest", "nearest")
      self._flyCutInImages[path] = image
    end
  end
  if status.showTrainer ~= false then
    local gender = assert(status.playerGender, "Fly trainer sprites use the player profile gender")
    local trainer = assert(self._flyCutInAssets.trainers[gender], "Fly assets include both trainer genders")
    local sequence = assert(trainer.sequences[status.trainerSequence], "Fly trainer animation state is compiled")
    local frames = assert(sequence.frames, "Fly trainer animation carries its frames")
    for _, frame in ipairs(frames) do
      prepare(frame)
    end
  end
  if status.showFlyer ~= false then
    prepare(assert(self._flyCutInAssets.flyer))
  end
end

-- Draws the source banner, selected mon and trainer in their window planes;
-- Fly objects leave the window after takeoff begins. The banner background
-- and its scroll layers fill the whole live screen (the background repeats
-- horizontally at the banner's native period, like the battle transition
-- backdrop), while the mon, trainer, and flyer stay centered in the central
-- 4:3 reference frame. fullFrame is the live screen rectangle and defaults
-- to the reference frame, which keeps native-size tests pixel-identical.
---@param status table<string, unknown>?
---@param placement LayoutGeometry.Placement the resolved MAIN field screen
---@param fullFrame LayoutGeometry.Rect? live screen rectangle behind the fill
function FieldPresentationResources:drawFieldMoveCutIn(status, placement, fullFrame)
  if status == nil then
    return
  end
  assert(
    status.variant == "banner" or status.variant == "fly" or status.variant == "fly_with_follower",
    "unknown field-move cut-in variant"
  )
  local image, portraitReceipt
  if status.variant ~= "fly_with_follower" then
    image = assert(self._fieldMoveCutInImage, "field-move cut-in art is admitted before draw")
    portraitReceipt = assert(self._fieldMoveCutInPortraitReceipt, "selected mon portrait is admitted before draw")
    assert(portraitReceipt.id == status.id, "cut-in draw consumes its own admitted portrait")
  end
  local frame = placement.frame
  local scale = placement.scale
  local full = fullFrame or placement.frame
  local fullX = assert(full.x, "the cut-in fill needs its screen origin")
  local fullWidth = assert(full.width, "the cut-in fill needs its screen width")
  -- The authored banner is 256x192 source pixels. On hosts whose central
  -- frame shows more (integer scale in a taller/wider window), center that
  -- authored area inside the frame so source x 0..256 maps to the middle of
  -- the live screen; the repeats then cover the side bars while the mon,
  -- trainer, and scroll pattern stay registered with the narrow render.
  local originX = frame.x + math.floor((frame.width - 256 * scale) / 2 + 0.5)
  local originY = frame.y + math.floor((frame.height - 192 * scale) / 2 + 0.5)
  local y = originY + status.top * scale
  local height = math.max(1, (status.bottom - status.top) * scale)
  -- The horizontal window opening stays a source-geometry concern; the
  -- presented band always spans the live screen so wide layouts never show
  -- the frozen field beside the banner.
  local bannerX, bannerWidth = fullX, math.max(1, fullWidth)
  local graphics = love.graphics
  graphics.push("all")
  local ok, err = pcall(function()
    graphics.setColor(1, 1, 1, 1)
    -- One banner tile per 256 source pixels, anchored so the central copy
    -- lands exactly on the authored 256-wide area; neighbors repeat outward
    -- to cover the live screen on wide layouts.
    local function drawFlyImage(record, localX, localY, spriteScale, rotationDegrees)
      local path = assert(record.path, "Fly sprite frames carry generated texture paths")
      local sprite = assert(self._flyCutInImages[path], "Fly sprite images are prepared before draw")
      graphics.draw(
        sprite,
        originX + (localX + record.offsetX) * scale,
        originY + (localY + record.offsetY) * scale,
        math.rad(rotationDegrees or 0),
        scale * (spriteScale or 1),
        scale * (spriteScale or 1),
        record.width / 2,
        record.height / 2
      )
    end
    local function drawScrollLayer(layer)
      local manifest = assert(self._fieldMoveCutInManifest, "cut-in scroll manifest is admitted before draw")
      local tick = assert(status.scrollTick, "cut-in scroll presentation carries its fixed source tick")
      graphics.setScissor(bannerX, y, bannerWidth, height)
      -- The scrolled strip repeats every 256 source pixels; copy it across
      -- the live screen so the side bars scroll with the central window.
      local bandLeft = (bannerX - originX) / scale
      local bandRight = bandLeft + bannerWidth / scale
      for _, scrollSprite in ipairs(manifest.scrollSprites) do
        if scrollSprite.layer == layer then
          local localY = scrollSprite.y
          if localY - 2 >= status.top and localY + 2 <= status.bottom then
            local totalDuration = 0
            for _, spriteFrame in ipairs(scrollSprite.frames) do
              totalDuration = totalDuration + spriteFrame.duration
            end
            local frameTick = totalDuration == 0 and 0 or tick % totalDuration
            local frameIndex = 1
            for index, spriteFrame in ipairs(scrollSprite.frames) do
              if frameTick < spriteFrame.duration then
                frameIndex = index
                break
              end
              frameTick = frameTick - spriteFrame.duration
            end
            local spriteFrame = scrollSprite.frames[frameIndex]
            local sprite =
              assert(self._flyCutInImages[spriteFrame.image], "cut-in scroll images are prepared before draw")
            local baseX = scrollSprite.x + scrollSprite.speed * tick
            local firstCopy = math.floor((bandLeft - baseX) / 256) - 1
            local lastCopy = math.ceil((bandRight - baseX) / 256) + 1
            for copy = firstCopy, lastCopy do
              local localX = baseX + copy * 256
              graphics.draw(
                sprite,
                originX + (localX + spriteFrame.offsetX) * scale,
                originY + (localY + spriteFrame.offsetY) * scale,
                0,
                scale,
                scale
              )
            end
          end
        end
      end
    end
    local function animationFrame(sequence, tick)
      local frames = assert(sequence.frames, "cut-in sprite animation carries its frames")
      -- Source NNS G2D playback: forward plays once and holds its final
      -- frame (the retail raise-the-ball sequence 6), forward_loop wraps to
      -- the recorded loop start. A bare modulo would replay a held pose.
      local playMode = sequence.playMode or "forward_loop"
      assert(
        playMode == "forward" or playMode == "forward_loop",
        "cut-in sprite animation play mode is unsupported: " .. tostring(playMode)
      )
      local loopStart = (sequence.loopStartFrameIdx or 0) + 1
      assert(loopStart >= 1 and loopStart <= #frames, "cut-in sprite animation loop start is outside its frames")
      local duration = 0
      for _, spriteFrame in ipairs(frames) do
        duration = duration + spriteFrame.duration
      end
      if duration == 0 then
        return assert(frames[#frames], "cut-in sprite animation has at least one frame")
      end
      local frameTick = tick
      if playMode == "forward" then
        frameTick = math.min(tick, duration - 1)
      else
        local prefix = 0
        for index = 1, loopStart - 1 do
          prefix = prefix + frames[index].duration
        end
        local loopDuration = duration - prefix
        if tick >= duration then
          if loopDuration > 0 then
            frameTick = prefix + (tick - prefix) % loopDuration
          else
            frameTick = tick % duration
          end
        end
      end
      for _, spriteFrame in ipairs(frames) do
        if frameTick < spriteFrame.duration then
          return spriteFrame
        end
        frameTick = frameTick - spriteFrame.duration
      end
      return assert(frames[#frames], "cut-in sprite animation has at least one frame")
    end
    if status.variant ~= "fly_with_follower" then
      graphics.setScissor(bannerX, y, bannerWidth, height)
      local tileWidth = 256 * scale
      local firstTile = math.floor((bannerX - originX) / tileWidth)
      local lastTile = math.ceil((bannerX + bannerWidth - originX) / tileWidth) - 1
      for tile = firstTile, lastTile do
        graphics.draw(assert(image), originX + tile * tileWidth, originY, 0, scale, scale)
      end
      drawScrollLayer("rear")
      -- The banner band spans the live screen, but the trainer and mon
      -- stay bound to the central 256x192 area like the source screen:
      -- without this the 296px slide-in start and the exit run sit out in
      -- the widescreen side bars instead of off-screen.
      graphics.setScissor(originX, y, 256 * scale, height)
      if status.flyObjectsOutsideWindow ~= true and status.phase ~= "open_width" and status.phase ~= "open_height" then
        local gender = assert(status.playerGender, "the field cut-in trainer uses the player profile gender")
        local trainer = assert(self._flyCutInAssets.trainers[gender], "cut-in assets carry both trainer genders")
        local sequence = assert(trainer.sequences[status.trainerSequence], "the cut-in trainer sequence is compiled")
        drawFlyImage(animationFrame(sequence, status.trainerTick or 0), status.trainerX or 128, status.trainerY or 96)
      end
      graphics.draw(
        assert(portraitReceipt).image,
        assert(portraitReceipt).quad,
        originX + (status.monX - assert(portraitReceipt).width / 2) * scale,
        originY + (96 - assert(portraitReceipt).height / 2) * scale,
        0,
        scale,
        scale
      )
      drawScrollLayer("front")
    else
      graphics.setScissor()
    end
    if status.variant == "fly_with_follower" then
      graphics.setScissor()
      local gender = assert(status.playerGender, "Fly trainer sprites use the player profile gender")
      local trainer = assert(self._flyCutInAssets.trainers[gender], "Fly cut-in assets include both trainer genders")
      local sequence = assert(trainer.sequences[status.trainerSequence], "Fly trainer animation state is compiled")
      drawFlyImage(
        animationFrame(sequence, status.trainerTick or 0),
        status.trainerX or 128,
        status.trainerY or 84,
        status.trainerScale
      )
      if status.showFlySprites == true then
        drawFlyImage(
          assert(self._flyCutInAssets.flyer),
          assert(status.flyerX),
          assert(status.flyerY),
          status.flyerScale,
          status.flyerRotation
        )
      end
    end
    if status.variant ~= "fly_with_follower" and status.showFlySprites == true then
      if status.flyObjectsOutsideWindow == true then
        -- The banner and its scroll layers own the window scissor. Ordinary
        -- Fly's trainer and flyer switch back to the MAIN viewport plane.
        graphics.setScissor(frame.x, frame.y, frame.width, frame.height)
      end
      local gender = assert(status.playerGender, "Fly trainer sprites use the player profile gender")
      local trainer = assert(self._flyCutInAssets.trainers[gender], "Fly cut-in assets include both trainer genders")
      local sequence = assert(trainer.sequences[status.trainerSequence], "Fly trainer animation state is compiled")
      drawFlyImage(
        animationFrame(sequence, status.trainerTick or 0),
        status.trainerX or 128,
        status.trainerY or 96,
        status.trainerScale
      )
      drawFlyImage(
        assert(self._flyCutInAssets.flyer),
        assert(status.flyerX),
        assert(status.flyerY),
        status.flyerScale,
        status.flyerRotation
      )
    end
  end)
  graphics.pop()
  if not ok then
    error(err, 0)
  end
end

---@param status table<string, unknown>?
---@param placement LayoutGeometry.Placement the resolved MAIN field screen
function FieldPresentationResources:drawFieldMoveLanding(status, placement)
  if status == nil then
    return
  end
  local graphics = assert(love and love.graphics, "Fly landing drawing requires love.graphics")
  local frame, scale = placement.frame, placement.scale
  local gender = assert(status.playerGender, "Fly landing sprites use the player profile gender")
  local trainer = assert(self._flyCutInAssets.trainers[gender], "Fly assets include both trainer genders")
  local sequence = assert(trainer.sequences[status.trainerSequence], "Fly landing selects a compiled trainer sequence")
  local trainerFrames = assert(sequence.frames, "Fly landing trainer sequences carry frames")
  local frameIndex, elapsed = 1, math.max(0, status.tick or 0)
  for index, frameRecord in ipairs(trainerFrames) do
    elapsed = elapsed - frameRecord.duration
    frameIndex = index
    if elapsed < 0 then
      break
    end
  end
  local trainerFrame = assert(trainerFrames[frameIndex], "Fly landing trainer sequence has a current frame")
  local function drawFlyImage(record, x, y, spriteScale)
    local path = assert(record.path, "Fly sprite frames carry generated texture paths")
    local sprite = assert(self._flyCutInImages[path], "Fly landing images are prepared before draw")
    graphics.draw(
      sprite,
      frame.x + (x + record.offsetX * spriteScale) * scale,
      frame.y + (y + record.offsetY * spriteScale) * scale,
      math.rad(status.rotationDegrees or 0),
      scale * spriteScale,
      scale * spriteScale,
      record.width / 2,
      record.height / 2
    )
  end
  graphics.push("all")
  local ok, err = pcall(function()
    graphics.setColor(1, 1, 1, 1)
    if status.showFlyer == true then
      drawFlyImage(self._flyCutInAssets.flyer, status.x, status.y, status.scale)
    end
    if status.showTrainer == true then
      drawFlyImage(trainerFrame, status.x, status.y - 18, status.scale)
    end
  end)
  graphics.pop()
  if not ok then
    error(err, 0)
  end
end

function FieldPresentationResources:dispose()
  if self._inputGlyphToken ~= nil then
    assert(self._imagePool):cancel(self._inputGlyphToken)
    self._inputGlyphToken = nil
  end
  if self._inputGlyphLease ~= nil then
    assert(self._imagePool):release(self._inputGlyphLease)
    self._inputGlyphLease = nil
  end
  self._inputGlyphs = nil
  self._menuBadgeQuad = nil
  self.presenters = nil
  if self._shortcutLayout ~= nil then
    self._shortcutLayout:dispose()
    self._shortcutLayout = nil
  end
  -- A still-open options child returns its renderer here: borrowed owners
  -- are released after this, so the per-open leases return first.
  if self._optionsRenderer ~= nil then
    local renderer = assert(self._optionsRenderer, "a retained options renderer disposes before release")
    self._optionsRenderer = nil
    renderer:dispose()
  end
  if self.dialogueRenderer then
    self.dialogueRenderer:release()
    self.dialogueRenderer = nil
  end
  self.yesNoRenderer = nil
  -- Borrowers release before their owner: the bag renderer drops its
  -- borrowed window reference before dialogue rendering releases the
  -- shared atlas, so the owner releases exactly once here.
  if self.bagRenderer then
    self.bagRenderer:release()
    self.bagRenderer = nil
  end
  if self._apricornBoxRenderer then
    self._apricornBoxRenderer:release()
    self._apricornBoxRenderer = nil
  end
  if self.martRenderer then
    self.martRenderer:release()
    self.martRenderer = nil
  end
  if self.storageRenderer then
    self.storageRenderer:release()
    self.storageRenderer = nil
  end
  if self.mailboxRenderer then
    self.mailboxRenderer:release()
    self.mailboxRenderer = nil
  end
  if self.photoAlbumRenderer then
    self.photoAlbumRenderer:release()
    self.photoAlbumRenderer = nil
  end
  self.pcManifest = nil
  if self.windowRenderer then
    self.windowRenderer:release()
    self.windowRenderer = nil
  end
  self.applicationFrameIndex = nil
  if self.signpostRenderer then
    self.signpostRenderer:release()
    self.signpostRenderer = nil
  end
  if self.startMenuRenderer then
    self.startMenuRenderer:release()
    self.startMenuRenderer = nil
  end
  if self._callNoticeRenderer then
    self._callNoticeRenderer:release()
    self._callNoticeRenderer = nil
  end
  if self.trainerCardRenderer then
    self.trainerCardRenderer:release()
    self.trainerCardRenderer = nil
  end
  if self.namingRenderer then
    self.namingRenderer:dispose()
    self.namingRenderer = nil
  end
  self.namingIconQuads = {}
  if self.monIconProvider then
    self.monIconProvider:release()
    self.monIconProvider = nil
  end
  local partyIconBinding = self._partyIconBinding
  local summaryBinding = self._summaryBinding
  local pokedexBinding = self._pokedexBinding
  local easyChatBinding = self._easyChatBinding
  local safariAreaCustomizerBinding = self._safariAreaCustomizerBinding
  local safariDecorationBinding = self._safariDecorationBinding
  local voltorbFlipBinding = self._voltorbFlipBinding
  local alphInscriptionBinding = self._alphInscriptionBinding
  local photoCaptureBinding = self._photoCaptureBinding
  local alphPuzzleBinding = self._alphPuzzleBinding
  local unownReportBinding = self._unownReportBinding
  local berryPotsBinding = self._berryPotsBinding
  local careBinding = self._pokemonCareBinding
  local mailBinding = self._mailBinding
  local presentationRuntime = self._presentationRuntime
  self._partyIconBinding = nil
  self._summaryBinding = nil
  self._pokedexBinding = nil
  self._easyChatBinding = nil
  self._safariAreaCustomizerBinding = nil
  self._safariDecorationBinding = nil
  self._voltorbFlipBinding = nil
  self._alphInscriptionBinding = nil
  self._photoCaptureBinding = nil
  self._alphPuzzleBinding = nil
  self._unownReportBinding = nil
  self._berryPotsBinding = nil
  self._pokemonCareBinding = nil
  self._mailBinding = nil
  self._presentationRuntime = nil
  if partyIconBinding ~= nil and presentationRuntime ~= nil then
    local unbindPreparation = assert(
      presentationRuntime.unbindPartyIconPreparation,
      "the installed preparation binding requires its runtime unbinding"
    )
    unbindPreparation(presentationRuntime, partyIconBinding)
  end
  if summaryBinding ~= nil and presentationRuntime ~= nil then
    local unbindSummary = assert(
      presentationRuntime.unbindSummaryPreparation,
      "the installed summary binding requires its runtime unbinding"
    )
    unbindSummary(presentationRuntime, summaryBinding)
  end
  if pokedexBinding ~= nil and presentationRuntime ~= nil then
    local unbindPokedex = assert(
      presentationRuntime.unbindPokedexPreparation,
      "the installed pokedex binding requires its runtime unbinding"
    )
    unbindPokedex(presentationRuntime, pokedexBinding)
  end
  if easyChatBinding ~= nil and presentationRuntime ~= nil then
    local unbindEasyChat = assert(
      presentationRuntime.unbindEasyChatPreparation,
      "the installed editor binding requires its runtime unbinding"
    )
    unbindEasyChat(presentationRuntime, easyChatBinding)
  end
  if safariAreaCustomizerBinding ~= nil and presentationRuntime ~= nil then
    local unbindSafariAreaCustomizer = assert(
      presentationRuntime.unbindSafariAreaCustomizerPreparation,
      "the installed customizer binding requires its runtime unbinding"
    )
    unbindSafariAreaCustomizer(presentationRuntime, safariAreaCustomizerBinding)
  end
  if safariDecorationBinding ~= nil and presentationRuntime ~= nil then
    local unbindSafariDecoration = assert(
      presentationRuntime.unbindSafariDecorationPreparation,
      "the installed decoration binding requires its runtime unbinding"
    )
    unbindSafariDecoration(presentationRuntime, safariDecorationBinding)
  end
  if voltorbFlipBinding ~= nil and presentationRuntime ~= nil then
    local unbindVoltorbFlip = assert(
      presentationRuntime.unbindVoltorbFlipPreparation,
      "the installed card game binding requires its runtime unbinding"
    )
    unbindVoltorbFlip(presentationRuntime, voltorbFlipBinding)
  end
  if alphInscriptionBinding ~= nil and presentationRuntime ~= nil then
    local unbindAlphInscription = assert(
      presentationRuntime.unbindAlphInscriptionPreparation,
      "the installed inscription binding requires its runtime unbinding"
    )
    unbindAlphInscription(presentationRuntime, alphInscriptionBinding)
  end
  if photoCaptureBinding ~= nil and presentationRuntime ~= nil then
    local unbindPhotoCapture = assert(
      presentationRuntime.unbindPhotoCapturePreparation,
      "the installed capture binding requires its runtime unbinding"
    )
    unbindPhotoCapture(presentationRuntime, photoCaptureBinding)
  end
  if alphPuzzleBinding ~= nil and presentationRuntime ~= nil then
    local unbindAlphPuzzle = assert(
      presentationRuntime.unbindAlphPuzzlePreparation,
      "the installed puzzle binding requires its runtime unbinding"
    )
    unbindAlphPuzzle(presentationRuntime, alphPuzzleBinding)
  end
  if unownReportBinding ~= nil and presentationRuntime ~= nil then
    local unbindUnownReport = assert(
      presentationRuntime.unbindUnownReportPreparation,
      "the installed report binding requires its runtime unbinding"
    )
    unbindUnownReport(presentationRuntime, unownReportBinding)
  end
  if berryPotsBinding ~= nil and presentationRuntime ~= nil then
    local unbindBerryPots = assert(
      presentationRuntime.unbindBerryPotsPreparation,
      "the installed planter binding requires its runtime unbinding"
    )
    unbindBerryPots(presentationRuntime, berryPotsBinding)
  end
  if careBinding ~= nil and presentationRuntime ~= nil then
    local unbindCare = assert(
      presentationRuntime.unbindPokemonCarePresentation,
      "the installed care binding requires its runtime unbinding"
    )
    unbindCare(presentationRuntime, careBinding)
  end
  if mailBinding ~= nil and presentationRuntime ~= nil then
    local unbindMail =
      assert(presentationRuntime.unbindMailPreparation, "the installed Mail binding requires its runtime unbinding")
    unbindMail(presentationRuntime, mailBinding)
  end
  if self.pokedexResources then
    self.pokedexResources:release()
    self.pokedexResources = nil
  end
  if self.easyChatResources then
    self.easyChatResources:release()
    self.easyChatResources = nil
  end
  if self.safariAreaCustomizerResources then
    self.safariAreaCustomizerResources:release()
    self.safariAreaCustomizerResources = nil
  end
  if self.safariDecorationResources then
    self.safariDecorationResources:release()
    self.safariDecorationResources = nil
  end
  if self.voltorbFlipResources then
    self.voltorbFlipResources:release()
    self.voltorbFlipResources = nil
  end
  if self.alphInscriptionResources then
    self.alphInscriptionResources:release()
    self.alphInscriptionResources = nil
  end
  if self._photoCaptureLease ~= nil then
    local lease = assert(self._photoCaptureLease, "the retained capture lease is present")
    self._photoCaptureLease = nil
    lease:release()
  end
  if self.alphPuzzleResources then
    self.alphPuzzleResources:release()
    self.alphPuzzleResources = nil
  end
  if self.unownReportResources then
    self.unownReportResources:release()
    self.unownReportResources = nil
  end
  if self.bugContestSwapResources then
    self.bugContestSwapResources:release()
    self.bugContestSwapResources = nil
  end
  if self.berryPotsResources then
    self.berryPotsResources:release()
    self.berryPotsResources = nil
  end
  if self.pokemonCareResources then
    self.pokemonCareResources:release()
    self.pokemonCareResources = nil
  end
  if self.summaryResources then
    self.summaryResources:release()
    self.summaryResources = nil
  end
  self.summaryRenderer = nil
  -- The session image owner stays borrowed: disposal returns demand
  -- leases through the owners above and never tears down the pool.
  self._imagePool = nil
  if self.itemIconProvider then
    self.itemIconProvider:release()
    self.itemIconProvider = nil
  end
  if self.heroRenderer then
    self.heroRenderer:release()
    self.heroRenderer = nil
  end
  if self.partyScreenRenderer then
    self.partyScreenRenderer:release()
    self.partyScreenRenderer = nil
  end
  if self.followingMonTransitionRenderer then
    self.followingMonTransitionRenderer:dispose()
    self.followingMonTransitionRenderer = nil
  end
  if self.pokemonCenterHealRenderer then
    self.pokemonCenterHealRenderer:dispose()
    self.pokemonCenterHealRenderer = nil
  end
  self.bannerRenderer = nil
  if self._bannerSkin then
    self._bannerSkin.image:release()
    self._bannerSkin = nil
    self._bannerSkinKey = nil
  end
  self.areaPreviewRenderer = nil
  if self._previewImage then
    self._previewImage:release()
    self._previewImage = nil
    self._previewImageKey = nil
  end
  if self._fieldMoveCutInImage ~= nil then
    self._fieldMoveCutInImage:release()
    self._fieldMoveCutInImage = nil
    self._fieldMoveCutInManifest = nil
  end
  if self._flyCutInImages ~= nil then
    for _, image in pairs(self._flyCutInImages) do
      image:release()
    end
    self._flyCutInImages = {}
  end
  if self._monPictureImage then
    self._monPictureImage:release()
    self._monPictureImage = nil
    self._monPicturePageId = nil
  end
  self.fieldEntryManifest = nil
  if self.labelTextRenderer then
    self.labelTextRenderer:release()
    self.labelTextRenderer = nil
  end
  if self.pcMessageTextRenderer then
    self.pcMessageTextRenderer:release()
    self.pcMessageTextRenderer = nil
  end
  if self.inscriptionTextRenderer then
    self.inscriptionTextRenderer:release()
    self.inscriptionTextRenderer = nil
  end
  if self.textRenderer then
    self.textRenderer:release()
    self.textRenderer = nil
  end
  if self.battleTextRenderers then
    -- Battle roles borrow the three owned pooled renderers above; releasing
    -- them here would double-release shared GPU leases. Only clear the
    -- borrow table and the phone alias.
    for role in pairs(self.battleTextRenderers) do
      self.battleTextRenderers[role] = nil
    end
    self.battleTextRenderers = nil
    self.phoneNameTextRenderer = nil
  end
  if self.fieldEntranceIndicatorRenderer then
    self.fieldEntranceIndicatorRenderer:dispose()
    self.fieldEntranceIndicatorRenderer = nil
  end
  if self.fieldSurfRenderer then
    self.fieldSurfRenderer:dispose()
    self.fieldSurfRenderer = nil
  end
  if self.fieldTerrainEffectRenderer then
    self.fieldTerrainEffectRenderer:dispose()
    self.fieldTerrainEffectRenderer = nil
  end
  if self.fieldMoveEffectRenderer then
    self.fieldMoveEffectRenderer:dispose()
    self.fieldMoveEffectRenderer = nil
  end
  if self.flashDarknessRenderer then
    self.flashDarknessRenderer:dispose()
    self.flashDarknessRenderer = nil
  end
  if self.gymMechanismRenderer then
    self.gymMechanismRenderer:dispose()
    self.gymMechanismRenderer = nil
  end
  if self.fieldEntranceIndicatorPool then
    self.fieldEntranceIndicatorPool:release()
    self.fieldEntranceIndicatorPool = nil
  end
  if self.fieldEmoteRenderer then
    self.fieldEmoteRenderer:dispose()
    self.fieldEmoteRenderer = nil
  end
  if self.fieldEmotePool then
    self.fieldEmotePool:release()
    self.fieldEmotePool = nil
  end
  if self.renderer then
    self.renderer:release()
    self.renderer = nil
  end
  self:releaseExactFogRenderer()
end

-- Advances the field-owned idle application warmup under the shared one
-- GPU realization budget: predicts the live party portrait selectors from
-- validated party copies and alternates progress across the Summary and
-- Pokedex owners. The Pokedex turn only advances an already-opened leaf
-- and never constructs one or enrolls producer work. At most one new pool
-- lease or canvas realizes per call. Failures stay diagnostic and never
-- disable the ordinary demand path.
---@param remainingGpu integer 0 or 1 speculative GPU realizations for the call
---@return boolean usedGpu true when the call realized a new pool lease or canvas
function FieldPresentationResources:advanceApplicationWarmup(remainingGpu)
  assert(remainingGpu == 0 or remainingGpu == 1, "idle staging spends at most one GPU realization")
  local runtime = self._presentationRuntime
  local selectors = self._warmPortraitSelectors
  if runtime ~= nil then
    local service = runtime.monService
    if type(service) == "table" and type(service.partyRevision) == "function" then
      local okRevision, revision = pcall(function()
        return service:partyRevision()
      end)
      if okRevision and revision ~= self._warmPartyRevision then
        local nextSelectors = {}
        local catalog = runtime.monCatalog
        if catalog == nil and type(service.catalog) == "function" then
          local okCatalog, resolved = pcall(function()
            return service:catalog()
          end)
          if okCatalog then
            catalog = resolved
          end
        end
        if
          type(catalog) == "table"
          and type(service.partyCount) == "function"
          and type(service.partyMon) == "function"
        then
          local okCount, count = pcall(function()
            return service:partyCount()
          end)
          if okCount and type(count) == "number" then
            local seen = {}
            for slot = 0, count - 1 do
              local okMon, mon = pcall(function()
                return service:partyMon(slot)
              end)
              if okMon and type(mon) == "table" and mon.isEgg ~= true then
                local okSelector, selector = pcall(SummaryModel.portraitSelectorFor, catalog, mon)
                if okSelector and type(selector) == "string" and not seen[selector] then
                  seen[selector] = true
                  nextSelectors[#nextSelectors + 1] = selector
                end
              end
            end
          end
        end
        self._warmPartyRevision = revision
        self._warmPortraitSelectors = nextSelectors
        selectors = nextSelectors
      end
    end
  end
  selectors = selectors or {}
  local first, second
  if self._warmNext == "pokedex" then
    first, second = "pokedex", "summary"
  else
    first, second = "summary", "pokedex"
  end
  self._warmNext = second
  local remaining = remainingGpu
  local used = false
  for _, name in ipairs({ first, second }) do
    local owner = nil
    if name == "summary" then
      owner = self.summaryResources
    else
      owner = self.pokedexResources
    end
    if owner ~= nil and type(owner.advanceWarmup) == "function" then
      local ok, ownerUsed, failure
      if name == "summary" then
        local roster = assert(selectors, "idle staging carries its selector memo")
        ok, ownerUsed, failure = pcall(function()
          return owner:advanceWarmup(roster, remaining)
        end)
      else
        ok, ownerUsed, failure = pcall(function()
          return owner:advanceWarmup(remaining)
        end)
      end
      if not ok then
        self._applicationWarmupFailure = name .. " idle staging raised: " .. tostring(ownerUsed)
      else
        if type(failure) == "string" and failure ~= "" then
          self._applicationWarmupFailure = name .. " idle staging deferred: " .. failure
        end
        if ownerUsed == true then
          used = true
          remaining = 0
        end
      end
    end
  end
  return used
end

--- Returns the lazily owned field pokedex preparation leaf, creating it
--- once from borrowed session services. The owner builds the one shared
--- renderer and serves both the browser and registration lease purposes;
--- the modal topology prevents ordinary overlap, but independent leases
--- stay independently testable.
---@return PokedexPresentationResources the one field-owned pokedex preparation leaf
function FieldPresentationResources:pokedex()
  local owned = self.pokedexResources
  if owned ~= nil then
    return owned
  end
  local runtime = assert(self._presentationRuntime, "pokedex preparation borrows the presented runtime")
  local created = PokedexPresentationResources.new({
    cacheFs = runtime.cacheFs,
    graphics = love and love.graphics,
    imagePool = assert(self._imagePool, "pokedex preparation borrows the shared image owner"),
    derivedAssets = runtime.derivedAssets or {},
    monCatalog = assert(runtime.monCatalog, "pokedex preparation borrows the shared mon catalog"),
    catalog = assert(runtime.pokedexCatalog, "pokedex preparation borrows the generated dex catalog"),
    text = self.textRenderer,
    messages = runtime.messageProvider,
    audio = runtime.audio,
  })
  self.pokedexResources = created
  return created
end

function FieldPresentationResources:easyChat()
  local owned = self.easyChatResources
  if owned ~= nil then
    return owned
  end
  local runtime = assert(self._presentationRuntime, "editor preparation borrows the presented runtime")
  local created = EasyChatPresentationResources.new({
    cacheFs = runtime.cacheFs,
    graphics = love and love.graphics,
    imagePool = assert(self._imagePool, "editor preparation borrows the shared image owner"),
    derivedAssets = runtime.derivedAssets or {},
    uiManifest = runtime.uiManifest,
    text0 = assert(self.textRenderer, "editor preparation borrows the Font0 renderer"),
    text1 = assert(self.battleTextRenderers.narration, "editor preparation borrows the Font1 renderer"),
    text4 = assert(self.battleTextRenderers.menu, "editor preparation borrows the Font4 renderer"),
    window = assert(self.windowRenderer, "editor preparation borrows the window renderer"),
  })
  self.easyChatResources = created
  return created
end

-- The pooled text renderer for a source font-selected dialogue print.
-- Font 3 (the Unown glyph font) is owned lazily for the presentation
-- lifetime; the ordinary field font answers font 0/absent, and any other
-- font has no composed renderer and fails loudly at selection.
---@param fontId integer source font ID
---@return FieldTextRenderer
function FieldPresentationResources:fontRenderer(fontId)
  if fontId == 0 then
    return assert(self.textRenderer, "font-selected prints borrow the pooled font-0 renderer")
  end
  if fontId == 3 then
    local owned = self.inscriptionTextRenderer
    if owned ~= nil then
      return owned
    end
    local runtime = assert(self._presentationRuntime, "font-3 preparation borrows the presented runtime")
    local created = FieldTextRenderer.new({
      cacheFs = runtime.cacheFs,
      imagePool = assert(self._imagePool, "font-3 preparation borrows the shared image owner"),
      fontId = 3,
    })
    self.inscriptionTextRenderer = created
    return created
  end
  error("no composed text renderer for source font " .. tostring(fontId), 0)
end

function FieldPresentationResources:safariAreaCustomizer()
  local owned = self.safariAreaCustomizerResources
  if owned ~= nil then
    return owned
  end
  local runtime = assert(self._presentationRuntime, "customizer preparation borrows the presented runtime")
  local created = SafariAreaCustomizerPresentationResources.new({
    cacheFs = runtime.cacheFs,
    graphics = love and love.graphics,
    imagePool = assert(self._imagePool, "customizer preparation borrows the shared image owner"),
    derivedAssets = runtime.derivedAssets or {},
    uiManifest = runtime.uiManifest,
    text0 = assert(self.textRenderer, "customizer preparation borrows the Font0 renderer"),
    text1 = assert(self.battleTextRenderers.narration, "customizer preparation borrows the Font1 renderer"),
    text4 = assert(self.battleTextRenderers.menu, "customizer preparation borrows the Font4 renderer"),
    window = assert(self.windowRenderer, "customizer preparation borrows the window renderer"),
  })
  self.safariAreaCustomizerResources = created
  return created
end

-- The lazily owned decoration preparation leaf: one per-open lease
-- over the generated decoration family, constructed against the
-- presented runtime's cache and the shared image owner.
---@return SafariDecorationPresentationResources
function FieldPresentationResources:safariDecoration()
  local owned = self.safariDecorationResources
  if owned ~= nil then
    return owned
  end
  local runtime = assert(self._presentationRuntime, "decoration preparation borrows the presented runtime")
  local created = SafariDecorationPresentationResources.new({
    cacheFs = runtime.cacheFs,
    graphics = love and love.graphics,
    imagePool = assert(self._imagePool, "decoration preparation borrows the shared image owner"),
    modelImages = assert(self._imagePool, "decoration preview borrows the shared image owner"),
    modelCacheFs = runtime.cacheFs,
    derivedAssets = runtime.derivedAssets or {},
    uiManifest = runtime.uiManifest,
    text0 = assert(self.textRenderer, "decoration preparation borrows the Font0 renderer"),
    text1 = assert(self.battleTextRenderers.narration, "decoration preparation borrows the Font1 renderer"),
    text4 = assert(self.battleTextRenderers.menu, "decoration preparation borrows the Font4 renderer"),
    window = assert(self.windowRenderer, "decoration preparation borrows the window renderer"),
    frameIndex = assert(self.applicationFrameIndex, "decoration preparation borrows the selected window frame"),
  })
  self.safariDecorationResources = created
  return created
end

-- The lazily owned card game preparation leaf: one per-open lease over
-- the generated card game family, constructed against the presented
-- runtime's cache and the shared image owner only when a corner script
-- actually opens the game.
---@return VoltorbFlipPresentationResources
function FieldPresentationResources:voltorbFlip()
  local owned = self.voltorbFlipResources
  if owned ~= nil then
    return owned
  end
  local runtime = assert(self._presentationRuntime, "card game preparation borrows the presented runtime")
  local created = VoltorbFlipPresentationResources.new({
    cacheFs = runtime.cacheFs,
    graphics = love and love.graphics,
    imagePool = assert(self._imagePool, "card game preparation borrows the shared image owner"),
    derivedAssets = runtime.derivedAssets or {},
    uiManifest = runtime.uiManifest,
    text0 = assert(self.textRenderer, "card game preparation borrows the Font0 renderer"),
    text1 = assert(self.battleTextRenderers.narration, "card game preparation borrows the Font1 renderer"),
    text4 = assert(self.battleTextRenderers.menu, "card game preparation borrows the Font4 renderer"),
    window = assert(self.windowRenderer, "card game preparation borrows the window renderer"),
  })
  self.voltorbFlipResources = created
  return created
end

-- The lazily owned inscription preparation leaf: one per-open lease
-- over the generated inscription family, constructed against the
-- presented runtime's cache, the shared image owner, and the pooled
-- Font3 renderer.
---@return AlphInscriptionPresentationResources
function FieldPresentationResources:alphInscription()
  local owned = self.alphInscriptionResources
  if owned ~= nil then
    return owned
  end
  local runtime = assert(self._presentationRuntime, "inscription preparation borrows the presented runtime")
  local created = AlphInscriptionPresentationResources.new({
    cacheFs = runtime.cacheFs,
    graphics = love and love.graphics,
    imagePool = assert(self._imagePool, "inscription preparation borrows the shared image owner"),
    derivedAssets = runtime.derivedAssets or {},
    text3 = self:fontRenderer(3),
  })
  self.alphInscriptionResources = created
  return created
end

-- The lazily owned puzzle preparation leaf: one per-open lease over
-- the generated puzzle family, constructed against the presented
-- runtime's cache, the shared image owner, and the pooled Font1 and
-- Font4 renderers behind the prompt and label text.
---@return AlphPuzzlePresentationResources
function FieldPresentationResources:alphPuzzle()
  local owned = self.alphPuzzleResources
  if owned ~= nil then
    return owned
  end
  local runtime = assert(self._presentationRuntime, "puzzle preparation borrows the presented runtime")
  local created = AlphPuzzlePresentationResources.new({
    cacheFs = runtime.cacheFs,
    graphics = love and love.graphics,
    imagePool = assert(self._imagePool, "puzzle preparation borrows the shared image owner"),
    derivedAssets = runtime.derivedAssets or {},
    uiManifest = runtime.uiManifest,
    text1 = assert(self.battleTextRenderers.narration, "puzzle preparation borrows the Font1 renderer"),
    text4 = assert(self.battleTextRenderers.menu, "puzzle preparation borrows the Font4 renderer"),
    window = assert(self.windowRenderer, "puzzle preparation borrows the window renderer"),
  })
  self.alphPuzzleResources = created
  return created
end

-- The lazily owned report preparation leaf: one per-open lease over
-- the generated report family, constructed against the presented
-- runtime's cache, the shared image owner, and the pooled Font0,
-- Font3, and Font4 renderers behind the book text.
---@return UnownReportPresentationResources
function FieldPresentationResources:unownReport()
  local owned = self.unownReportResources
  if owned ~= nil then
    return owned
  end
  local runtime = assert(self._presentationRuntime, "report preparation borrows the presented runtime")
  local created = UnownReportPresentationResources.new({
    cacheFs = runtime.cacheFs,
    graphics = love and love.graphics,
    imagePool = assert(self._imagePool, "report preparation borrows the shared image owner"),
    derivedAssets = runtime.derivedAssets or {},
    text0 = assert(self.textRenderer, "report preparation borrows the Font0 renderer"),
    text3 = self:fontRenderer(3),
    text4 = assert(self.battleTextRenderers.menu, "report preparation borrows the Font4 renderer"),
  })
  self.unownReportResources = created
  return created
end

-- The lazily owned catch comparison preparation leaf: one per-open
-- lease over the generated comparison family, constructed against the
-- presented runtime's cache and the shared image owner only when a
-- contest catch actually opens the comparison.
---@return BugContestSwapPresentationResources
function FieldPresentationResources:bugContestSwap()
  local owned = self.bugContestSwapResources
  if owned ~= nil then
    return owned
  end
  local runtime = assert(self._presentationRuntime, "comparison preparation borrows the presented runtime")
  local created = BugContestSwapPresentationResources.new({
    cacheFs = runtime.cacheFs,
    graphics = love and love.graphics,
    imagePool = assert(self._imagePool, "comparison preparation borrows the shared image owner"),
    derivedAssets = runtime.derivedAssets or {},
    uiManifest = runtime.uiManifest,
    text0 = assert(self.battleTextRenderers.hud, "comparison panels borrow the Font0 renderer"),
    text1 = assert(self.battleTextRenderers.narration, "comparison messages borrow the Font1 renderer"),
    window = assert(self.windowRenderer, "comparison preparation borrows the window renderer"),
    audio = runtime.audio,
    monIconProvider = self.monIconProvider,
  })
  self.bugContestSwapResources = created
  return created
end

-- The lazily owned planter preparation leaf: one per-open lease over
-- the generated planter family, constructed against the presented
-- runtime's cache, the shared image owner, the pooled Font1/Font4
-- renderers, the shared window renderer, and the item icon provider.
---@return BerryPotsPresentationResources
function FieldPresentationResources:berryPots()
  local owned = self.berryPotsResources
  if owned ~= nil then
    return owned
  end
  local runtime = assert(self._presentationRuntime, "planter preparation borrows the presented runtime")
  local created = BerryPotsPresentationResources.new({
    cacheFs = runtime.cacheFs,
    graphics = love and love.graphics,
    imagePool = assert(self._imagePool, "planter preparation borrows the shared image owner"),
    derivedAssets = runtime.derivedAssets or {},
    text1 = assert(self.textRenderer, "planter preparation borrows the Font1 renderer"),
    text4 = assert(self.battleTextRenderers.menu, "planter preparation borrows the Font4 renderer"),
    window = assert(self.windowRenderer, "planter preparation borrows the window renderer"),
    frameIndex = self.applicationFrameIndex,
    itemIcons = assert(self.itemIconProvider, "planter preparation borrows the shared item icon provider"),
  })
  self.berryPotsResources = created
  return created
end

-- The lazily owned hatch presentation leaf: one per-open lease over the
-- generated hatch family, constructed against the presented runtime's cache
-- and the shared image owner.
---@return PokemonCarePresentationResources
function FieldPresentationResources:pokemonCare()
  local owned = self.pokemonCareResources
  if owned ~= nil then
    return owned
  end
  local runtime = assert(self._presentationRuntime, "care preparation borrows the presented runtime")
  local PokemonCarePresentationResources = require("game.hgss.src.field.PokemonCarePresentationResources")
  -- The reminder draws the source's two screens and the hatch resolves its
  -- single centered pane, so both read the same live display facts every
  -- other care child uses.
  local function measureDisplay()
    return runtime.presentationDisplay
  end
  local created = PokemonCarePresentationResources.new({
    cacheFs = runtime.cacheFs,
    graphics = assert(love and love.graphics, "care preparation needs the graphics namespace"),
    imagePool = assert(self._imagePool, "care preparation borrows the shared image owner"),
    text = assert(self.textRenderer, "care preparation borrows the field text renderer"),
    text1 = assert(self.battleTextRenderers.narration, "care preparation borrows the Font1 renderer"),
    text4 = assert(self.battleTextRenderers.menu, "care preparation borrows the Font4 renderer"),
    window = assert(self.windowRenderer, "care preparation borrows the window renderer"),
    fontDef = assert(self.textRenderer.fontDef, "care preparation borrows the field font definition"),
    frameIndex = runtime.playerData and runtime.playerData.options and runtime.playerData.options.textFrame or nil,
    measureDisplay = measureDisplay,
    derivedAssets = runtime.derivedAssets or {},
    promptManifest = assert(runtime.uiManifest, "the care presentation borrows the field-UI manifest"),
  })
  self.pokemonCareResources = created
  return created
end

-- Draws one hatch snapshot through the committed care bundle. A pending or
-- failed bundle draws nothing: the scene's own gameplay path never waits for
-- the renderer.
---@param status table<string, unknown> the live hatch snapshot
function FieldPresentationResources:drawPokemonCare(status)
  assert(type(status) == "table", "the care scene presents its snapshot")
  if self.pokemonCareResources == nil then
    return
  end
  local runtime = self._presentationRuntime
  local host = runtime ~= nil and runtime.pokemonCareHost or nil
  if host == nil then
    return
  end
  local presentation = host:presentation()
  if presentation == nil then
    return
  end
  presentation.renderer:draw(status, presentation.name)
end

-- Draws the script-owned Summary child the care host runs: the same summary
-- family and renderer the menus use, gated on the child's own preparation.
---@param status table<string, unknown> the child Summary's live status
function FieldPresentationResources:drawCareSummary(status)
  local renderer = self.summaryRenderer
  if renderer == nil then
    return
  end
  if status.preparationState ~= "ready" then
    return
  end
  local plan = assert(status.presentation, "the care summary presents its plan")
  local hostGraphics = love and love.graphics
  assert(type(hostGraphics) == "table", "care summary drawing requires its host graphics namespace")
  ApplicationPresentation.draw(hostGraphics, {
    graphics = hostGraphics,
    summaryRenderer = renderer,
    summaryBundle = assert(status.resources, "the care summary carries its ready bundle"),
  }, status, plan)
end

-- Draws the committed editor bundle through the supplied application
-- plan: pending preparation draws black over the editor panes and the
-- failed state surfaces its cause. Drawing never prepares, acquires, or
-- paints a generic outer frame.
---@param status table<string, unknown> committed editor screen status
function FieldPresentationResources:drawEasyChat(status)
  assert(type(status) == "table", "the editor application presents its status")
  local plan = assert(status.presentation, "the editor application presents its plan")
  local assets = status.assets
  local hostGraphics = love and love.graphics
  assert(type(hostGraphics) == "table", "editor drawing requires its host graphics namespace")
  if assets == nil then
    if status.preparationError ~= nil then
      error("editor preparation failed: " .. tostring(status.preparationError), 0)
    end
    for _, pane in ipairs(plan.panes or {}) do
      LogicalSurface.draw(hostGraphics, pane.placement, function()
        hostGraphics.setColor(0, 0, 0, 1)
        hostGraphics.rectangle("fill", 0, 0, 256, 192)
        hostGraphics.setColor(1, 1, 1, 1)
      end)
    end
    return
  end
  ApplicationPresentation.draw(hostGraphics, {
    graphics = hostGraphics,
    images = assets.images,
  }, status, plan)
end

-- Draws the picture puzzle through its committed bundle: pending
-- preparation draws black over the panes and the failed state
-- surfaces its cause.
---@param status table<string, unknown> committed puzzle screen status
function FieldPresentationResources:drawAlphPuzzle(status)
  assert(type(status) == "table", "the puzzle application presents its status")
  local plan = assert(status.presentation, "the puzzle application presents its plan")
  local assets = status.assets
  local hostGraphics = love and love.graphics
  assert(type(hostGraphics) == "table", "puzzle drawing requires its host graphics namespace")
  if assets == nil then
    if status.preparationError ~= nil then
      error("alph puzzle preparation failed: " .. tostring(status.preparationError), 0)
    end
    for _, pane in ipairs(plan.panes or {}) do
      LogicalSurface.draw(hostGraphics, pane.placement, function()
        hostGraphics.setColor(0, 0, 0, 1)
        hostGraphics.rectangle("fill", 0, 0, 256, 192)
        hostGraphics.setColor(1, 1, 1, 1)
      end)
    end
    return
  end
  ApplicationPresentation.draw(hostGraphics, {
    graphics = hostGraphics,
    images = assets.images,
  }, status, plan)
end

-- Draws the Unown Report through its committed bundle: pending
-- preparation draws black over the panes and the failed state
-- surfaces its cause.
---@param status table<string, unknown> committed report screen status
function FieldPresentationResources:drawUnownReport(status)
  assert(type(status) == "table", "the report application presents its status")
  local plan = assert(status.presentation, "the report application presents its plan")
  local assets = status.assets
  local hostGraphics = love and love.graphics
  assert(type(hostGraphics) == "table", "report drawing requires its host graphics namespace")
  if assets == nil then
    if status.preparationError ~= nil then
      error("unown report preparation failed: " .. tostring(status.preparationError), 0)
    end
    for _, pane in ipairs(plan.panes or {}) do
      LogicalSurface.draw(hostGraphics, pane.placement, function()
        hostGraphics.setColor(0, 0, 0, 1)
        hostGraphics.rectangle("fill", 0, 0, 256, 192)
        hostGraphics.setColor(1, 1, 1, 1)
      end)
    end
    return
  end
  ApplicationPresentation.draw(hostGraphics, {
    graphics = hostGraphics,
    images = assets.images,
  }, status, plan)
end

-- Draws the Berry Pots planter through its committed bundle: pending
-- preparation draws black over the panes and the failed state
-- surfaces its cause.
---@param status table<string, unknown> committed planter screen status
function FieldPresentationResources:drawBerryPots(status)
  assert(type(status) == "table", "the planter application presents its status")
  local plan = assert(status.presentation, "the planter application presents its plan")
  local assets = status.assets
  local hostGraphics = love and love.graphics
  assert(type(hostGraphics) == "table", "planter drawing requires its host graphics namespace")
  if assets == nil then
    if status.preparationError ~= nil then
      error("berry pots preparation failed: " .. tostring(status.preparationError), 0)
    end
    for _, pane in ipairs(plan.panes or {}) do
      LogicalSurface.draw(hostGraphics, pane.placement, function()
        hostGraphics.setColor(0, 0, 0, 1)
        hostGraphics.rectangle("fill", 0, 0, 256, 192)
        hostGraphics.setColor(1, 1, 1, 1)
      end)
    end
    return
  end
  ApplicationPresentation.draw(hostGraphics, {
    graphics = hostGraphics,
    images = assets.images,
  }, status, plan)
end

-- Draws the area customizer child through its committed bundle,
-- mirroring the word editor: pending preparation draws black over
-- the panes and the failed state surfaces its cause.
---@param status table<string, unknown> committed customizer screen status
function FieldPresentationResources:drawSafariAreaCustomizer(status)
  assert(type(status) == "table", "the customizer application presents its status")
  local plan = assert(status.presentation, "the customizer application presents its plan")
  local assets = status.assets
  local hostGraphics = love and love.graphics
  assert(type(hostGraphics) == "table", "customizer drawing requires its host graphics namespace")
  if assets == nil then
    if status.preparationError ~= nil then
      error("safari area customizer preparation failed: " .. tostring(status.preparationError), 0)
    end
    for _, pane in ipairs(plan.panes or {}) do
      LogicalSurface.draw(hostGraphics, pane.placement, function()
        hostGraphics.setColor(0, 0, 0, 1)
        hostGraphics.rectangle("fill", 0, 0, 256, 192)
        hostGraphics.setColor(1, 1, 1, 1)
      end)
    end
    return
  end
  ApplicationPresentation.draw(hostGraphics, {
    graphics = hostGraphics,
    images = assets.images,
  }, status, plan)
end

-- Draws the decoration child through its committed bundle: pending
-- preparation draws black over the panes and the failed state
-- surfaces its cause.
---@param status table<string, unknown> committed decoration screen status
function FieldPresentationResources:drawSafariDecoration(status)
  assert(type(status) == "table", "the decoration application presents its status")
  local plan = assert(status.presentation, "the decoration application presents its plan")
  local assets = status.assets
  local hostGraphics = love and love.graphics
  assert(type(hostGraphics) == "table", "decoration drawing requires its host graphics namespace")
  if assets == nil then
    if status.preparationError ~= nil then
      error("safari decoration preparation failed: " .. tostring(status.preparationError), 0)
    end
    for _, pane in ipairs(plan.panes or {}) do
      LogicalSurface.draw(hostGraphics, pane.placement, function()
        hostGraphics.setColor(0, 0, 0, 1)
        hostGraphics.rectangle("fill", 0, 0, 256, 192)
        hostGraphics.setColor(1, 1, 1, 1)
      end)
    end
    return
  end
  ApplicationPresentation.draw(hostGraphics, {
    graphics = hostGraphics,
    images = assets.images,
  }, status, plan)
end

-- Draws the committed card game bundle through the supplied application
-- plan: pending preparation draws black over the game panes and the
-- failed state surfaces its cause. Drawing never prepares, acquires, or
-- paints a generic outer frame.
---@param status table<string, unknown> committed card game screen status
function FieldPresentationResources:drawVoltorbFlip(status)
  assert(type(status) == "table", "the card game application presents its status")
  local plan = assert(status.presentation, "the card game application presents its plan")
  local assets = status.assets
  local hostGraphics = love and love.graphics
  assert(type(hostGraphics) == "table", "card game drawing requires its host graphics namespace")
  if assets == nil then
    if status.preparationError ~= nil then
      error("card game preparation failed: " .. tostring(status.preparationError), 0)
    end
    for _, pane in ipairs(plan.panes or {}) do
      LogicalSurface.draw(hostGraphics, pane.placement, function()
        hostGraphics.setColor(0, 0, 0, 1)
        hostGraphics.rectangle("fill", 0, 0, 256, 192)
        hostGraphics.setColor(1, 1, 1, 1)
      end)
    end
    return
  end
  ApplicationPresentation.draw(hostGraphics, {
    graphics = hostGraphics,
    images = assets.images,
  }, status, plan)
end

-- Acquires the one active capture lease: a fresh private photo scene
-- over the live loader's collaborators plus the compiled capture
-- chrome (viewfinder and idle choice background) through one image
-- scope. Preparation advances both only in bounded work; release
-- returns the scene and every scoped image exactly once.
---@return table<string, unknown> lease with scene, prepare, status, and release
function FieldPresentationResources:photoCaptureAcquire()
  assert(self._photoCaptureLease == nil, "one capture lease owns the presented lifetime")
  local runtime = assert(self._presentationRuntime, "capture preparation borrows the presented runtime")
  local manifest = assert(self.pcManifest, "capture preparation borrows the PC manifest")
  local photoAlbum = assert(manifest.photoAlbum, "capture preparation borrows the PC manifest")
  local captureSection = assert(photoAlbum.capture, "capture chrome is compiled beside the album")
  local viewfinderVisual = assert(captureSection.viewfinder, "capture chrome carries its viewfinder")
  local idleVisual = assert(captureSection.idleChoiceBackground, "capture chrome carries its idle background")
  local scene = PhotoScene.new({
    versionId = runtime.versionId,
    derivedAssets = runtime.derivedAssets,
    monCatalog = runtime.monCatalog,
    profile = runtime.playerData.profile,
    cacheFs = runtime.cacheFs,
    fieldMapLoader = runtime.mapLoader,
    cameraProfiles = runtime.cameraProfiles,
  })
  local owner = self
  local lease = {
    scene = scene,
    _released = false,
    _scope = MenuImageScope.new(owner._imagePool),
    _paths = { viewfinderVisual.image, idleVisual.image },
    _prepared = nil,
    _failure = nil,
    _viewfinderPrepared = nil,
    _idlePrepared = nil,
  }
  local viewfinderImage = viewfinderVisual.image
  local idleImage = idleVisual.image
  function lease:status()
    if self._failure ~= nil then
      return { phase = "failed", failure = self._failure }
    end
    local sceneStatus = self.scene:status()
    if sceneStatus.phase == "failed" then
      return { phase = "failed", failure = sceneStatus.failure }
    end
    if self._prepared ~= nil and sceneStatus.phase == "ready" then
      return { phase = "ready" }
    end
    return { phase = "pending" }
  end
  function lease:prepare(workUnits)
    if self._released then
      return { phase = "failed", failure = "capture lease is released" }
    end
    if self._failure ~= nil then
      return { phase = "failed", failure = self._failure }
    end
    local budget = workUnits or 16
    local sceneStatus = self.scene:status()
    if sceneStatus.phase == "failed" then
      self._failure = tostring(sceneStatus.failure)
      return { phase = "failed", failure = self._failure }
    end
    self.scene:advance(budget)
    sceneStatus = self.scene:status()
    if sceneStatus.phase == "failed" then
      self._failure = tostring(sceneStatus.failure)
      return { phase = "failed", failure = self._failure }
    end
    if self._prepared ~= nil then
      return self:status()
    end
    local result = self._scope:prepare(self._paths, { remaining = budget })
    if result.kind == "failed" then
      self._failure = assert(result.error, "a failed capture preparation names its cause")
      return { phase = "failed", failure = self._failure }
    end
    if result.kind ~= "ready" then
      return { phase = "pending" }
    end
    local candidate = assert(result.candidate, "a ready capture preparation carries its candidate")
    -- The candidate map holds pool leases verbatim ({image, palette, kind,
    -- width, height}); PreparedMenuVisual binds that lease through to
    -- ImageSampling, so the palette must travel with the image or an
    -- indexed capture chrome paints raw palette indices.
    local images = candidate.images
    local function prepared(imagePath, width, height)
      return PreparedMenuVisual.prepare(
        images,
        MenuVisual.visual({
          image = imagePath,
          width = width,
          height = height,
          offsetX = 0,
          offsetY = 0,
        })
      )
    end
    local built, builtError = pcall(function()
      self._viewfinderPrepared = prepared(viewfinderImage, viewfinderVisual.width, viewfinderVisual.height)
      self._idlePrepared = prepared(idleImage, idleVisual.width, idleVisual.height)
    end)
    if not built then
      self._failure = tostring(builtError)
      return { phase = "failed", failure = self._failure }
    end
    local retire = self._scope:adopt(candidate)
    self._prepared = true
    local retireFailure = retire()
    if retireFailure ~= nil then
      self._failure = tostring(retireFailure)
      return { phase = "failed", failure = self._failure }
    end
    return self:status()
  end
  function lease:release()
    if self._released then
      return nil
    end
    self._released = true
    if owner._photoCaptureLease == self then
      owner._photoCaptureLease = nil
    end
    local firstFailure = nil
    local okScene, sceneFailure = pcall(self.scene.dispose, self.scene)
    if not okScene then
      firstFailure = tostring(sceneFailure)
    elseif sceneFailure ~= nil and firstFailure == nil then
      firstFailure = tostring(sceneFailure)
    end
    local scope = self._scope
    self._scope = nil
    if scope ~= nil then
      local okScope, scopeFailure
      if self._prepared ~= nil then
        okScope, scopeFailure = pcall(scope.release, scope)
      else
        okScope, scopeFailure = pcall(scope.discard, scope)
      end
      if not okScope then
        firstFailure = firstFailure or tostring(scopeFailure)
      elseif scopeFailure ~= nil and firstFailure == nil then
        firstFailure = tostring(scopeFailure)
      end
    end
    self._viewfinderPrepared = nil
    self._idlePrepared = nil
    return firstFailure
  end
  self._photoCaptureLease = lease
  return lease
end

-- Paints the active capture over the covered field: the private scene
-- with the source viewfinder on the main surface, the idle choice
-- background on the lower surface, then the shutter wipe and the
-- host's local cover above both. Draws only prepared work; a pending
-- lease paints its cover over black.
---@param status table<string, unknown> live capture host status
---@param mainPlacement table<string, unknown> resolved main logical placement
---@param lowerPlacement table<string, unknown>? resolved lower logical placement, absent on a single display
function FieldPresentationResources:drawPhotoCapture(status, mainPlacement, lowerPlacement)
  assert(type(status) == "table", "the capture application presents its status")
  local graphics = assert(love and love.graphics, "capture drawing requires its host graphics namespace")
  local lease = self._photoCaptureLease
  local cover = status.coverAlpha or 0
  LogicalSurface.draw(graphics, mainPlacement, function()
    graphics.setColor(1, 1, 1, 1)
    if status.view ~= nil then
      PhotoSceneRenderer.draw(status.view, {}, { fieldRenderer = self.renderer })
      if lease ~= nil and lease._viewfinderPrepared ~= nil then
        PreparedMenuVisual.drawPrepared(graphics, lease._viewfinderPrepared, { x = 0, y = 0 })
      end
    end
    if status.shutterDirection ~= nil then
      local step = status.shutterStep or 0
      local bar = 16 * step
      if status.shutterDirection == "open" then
        bar = 96 - bar
      end
      if bar > 0 then
        graphics.setColor(0, 0, 0, 1)
        graphics.rectangle("fill", 0, 0, 256, bar)
        graphics.rectangle("fill", 0, 192 - bar, 256, bar)
      end
    end
    if cover > 0 then
      graphics.setColor(0, 0, 0, cover)
      graphics.rectangle("fill", 0, 0, 256, 192)
    end
    graphics.setColor(1, 1, 1, 1)
  end)
  if lowerPlacement ~= nil then
    LogicalSurface.draw(graphics, lowerPlacement, function()
      graphics.setColor(1, 1, 1, 1)
      if lease ~= nil and lease._idlePrepared ~= nil then
        PreparedMenuVisual.drawPrepared(graphics, lease._idlePrepared, { x = 0, y = 0 })
      end
      if cover > 0 then
        graphics.setColor(0, 0, 0, cover)
        graphics.rectangle("fill", 0, 0, 256, 192)
      end
      graphics.setColor(1, 1, 1, 1)
    end)
  end
end

-- Draws the inscription overlay inside the native field pane placement:
-- pending preparation draws nothing (the live field stays visible and
-- locked underneath), a failed preparation surfaces its cause, and the
-- committed bundle paints the legend screen and clue window over the
-- field pixels already presented in this frame.
---@param status table<string, unknown> committed inscription screen status
---@param placement table<string, unknown> resolved native field placement
function FieldPresentationResources:drawAlphInscription(status, placement)
  assert(type(status) == "table", "the inscription application presents its status")
  local assets = status.assets
  local hostGraphics = love and love.graphics
  assert(type(hostGraphics) == "table", "inscription drawing requires its host graphics namespace")
  if assets == nil then
    if status.preparationError ~= nil then
      error("alph inscription preparation failed: " .. tostring(status.preparationError), 0)
    end
    return
  end
  local renderer = assert(assets.renderer, "the committed inscription bundle carries its renderer")
  local clueId = assert(status.clueId, "the inscription status carries its clue")
  LogicalSurface.draw(hostGraphics, placement, function()
    renderer:draw(hostGraphics, clueId)
  end)
end

-- Adapts the shared field text owners to the Options source token
-- service: Font0 paints menu glyphs and authored strings in the native
-- source palette roles, Font1 paints the preview token lines in the
-- source preview triple. One palette-shader pass per label; the shader
-- keeps the shared glyph shadow, so no manual double draw exists. The
-- shared owners are borrowed, never retained.
---@param fieldText FieldTextRenderer the shared presented Font0 text owner
---@param previewText FieldTextRenderer? the shared presented Font1 text owner
---@return OptionsWidgets.TextCollaborator the borrowed Options token text service
local function adaptOptionsText(fieldText, previewText)
  local MessageText = require("libs.assets.src.field.FieldMessageText")
  local menuDef = assert(fieldText.fontDef, "options presentation borrows the field Font0 font definition")
  -- Source layout controls the Options painter interprets. Anything else
  -- in a menu label record (substitutions, style, printer, or unknown
  -- controls) fails explicitly at the label's semantic role instead of
  -- painting a diagnostic marker.
  local allowedLayout = {
    [MessageText.ALN_CENTER] = true,
    [MessageText.ALN_RIGHT] = true,
    [MessageText.CURSOR_X] = true,
    [MessageText.CURSOR_Y] = true,
  }
  local function checkTokens(tokens, role)
    assert(type(tokens) == "table" and #tokens >= 1, "options " .. role .. " carries its glyph tokens")
    local placed = false
    for _, token in ipairs(tokens) do
      assert(type(token) == "table", "options " .. role .. " carries token records")
      if token.kind == "eos" then
        break
      elseif token.kind == "glyph" then
        placed = true
      elseif type(token.control) == "number" and allowedLayout[token.control] then
        if placed then
          error("options " .. role .. " places a position control after glyph content", 0)
        end
        local args = token.args or {}
        if token.control == MessageText.CURSOR_X or token.control == MessageText.CURSOR_Y then
          assert(#args == 1 and type(args[1]) == "number", "options " .. role .. " carries one validated cursor step")
        else
          assert(#args == 0, "options " .. role .. " carries no alignment step")
        end
      else
        local name = nil
        if type(token.control) == "number" then
          name = MessageText.controlName(token.control)
        end
        error("options " .. role .. " carries an unsupported " .. (name or (token.kind or "control")), 0)
      end
    end
  end
  local function slotBytes(fontDef, slot)
    local palette = assert(fontDef.palette, "options text needs the field font palette")
    local entry = assert(palette[slot + 1], "field font palette has no slot " .. slot)
    local function byte(value)
      local number = assert(tonumber(value), "field font palette slots carry RGB components")
      if number > 1 then
        number = number / 255
      end
      return number * 255
    end
    return { r = byte(entry.r or entry[1]), g = byte(entry.g or entry[2]), b = byte(entry.b or entry[3]) }
  end
  local function rolePalette(fontDef, role)
    assert(role == "normal" or role == "selected" or role == "preview", "options text uses its source roles")
    local foreground = slotBytes(fontDef, role == "normal" and 15 or 1)
    local shadow = slotBytes(fontDef, 2)
    if role == "preview" then
      local background = slotBytes(fontDef, 15)
      return { foreground = foreground, shadow = shadow, background = background }
    end
    local background = slotBytes(fontDef, 0)
    background.a = 0
    return { foreground = foreground, shadow = shadow, background = background }
  end
  local text = {}
  function text:drawTokens(tokens, x, y, role, sourceRole)
    checkTokens(tokens, sourceRole or "options label")
    return fieldText:drawLineWithPalette(tokens, x, y, rolePalette(menuDef, role))
  end
  function text:drawPlain(line, x, y, role)
    assert(type(line) == "string", "authored options labels stay strings")
    fieldText:drawTextWithPalette(line, x, y, rolePalette(menuDef, role))
  end
  function text:measureTokens(tokens, sourceRole)
    checkTokens(tokens, sourceRole or "options label")
    local width = 0
    for _, token in ipairs(tokens) do
      if token.kind == "glyph" then
        local glyph = menuDef.glyphs[token.code] or menuDef.glyphs[0]
        width = width + glyph.advance + (menuDef.letterSpacing or 0)
      end
    end
    return width
  end
  function text:measurePlain(line)
    assert(type(line) == "string", "authored options labels measure their string")
    local width = 0
    for char in Utf8Glyphs.iter(line) do
      local code = menuDef.charmap[char]
      if not code then
        code = 0
      end
      local glyph = menuDef.glyphs[code] or menuDef.glyphs[0]
      width = width + glyph.advance + (menuDef.letterSpacing or 0)
    end
    return width
  end
  function text:drawPreviewTokens(tokens, x, y)
    local preview = assert(previewText, "options preview printing borrows the field Font1 renderer")
    local previewDef = assert(preview.fontDef, "options preview printing borrows the Font1 font definition")
    preview:drawLineWithPalette(tokens, x, y, rolePalette(previewDef, "preview"))
  end
  function text:windowBackgroundColor()
    return fieldText:windowBackgroundColor()
  end
  return text
end

-- Creates one per-open options resource owner and returns the narrow
-- dot-call preparation port the screen steps: prepare advances the pooled
-- chrome toward readiness without blocking, dispose releases the owned
-- leases and clears only this same retained renderer, exactly once. A
-- duplicate open is a composition error; a stale dispose never clears a
-- newer owner. Field teardown also releases a still-held renderer, so
-- either disposal order is safe.
---@class FieldPresentationResources.OptionsPresentationPort narrow per-open dot-call preparation port
---@field prepare fun(): boolean step pooled chrome toward readiness without blocking
---@field dispose fun() release owned leases and clear only the same retained renderer, exactly once
---@return FieldPresentationResources.OptionsPresentationPort
function FieldPresentationResources:openOptionsPresentation()
  assert(self._optionsRenderer == nil, "one options presentation owns the presented lifetime")
  local narration = self.battleTextRenderers ~= nil and self.battleTextRenderers.narration or nil
  -- The sliders borrow the bag quantity-decrement pressed visual, resolved
  -- through the validated bag manifest so the bag stays the single owner
  -- of that art.
  local bagManifest = assert(self.bagManifest, "options presentation borrows the bag manifest for its slider thumb")
  local quantity = assert(
    bagManifest.interactive and bagManifest.interactive.overlays and bagManifest.interactive.overlays.quantity,
    "the bag manifest carries its quantity overlay for the options slider thumb"
  )
  local decrement = assert(
    quantity.visuals and quantity.visuals.decrement,
    "the bag manifest carries its quantity decrement visuals for the options slider thumb"
  )
  local thumb = assert(
    decrement.pressed,
    "the bag manifest carries the quantity-decrement pressed visual for the options slider thumb"
  )
  local renderer = OptionsRenderer.new({
    cacheFs = self.cacheFs,
    manifest = assert(self.uiManifest, "options presentation requires the field-UI manifest"),
    imagePool = assert(self._imagePool, "options presentation borrows the shared image owner"),
    text = adaptOptionsText(
      assert(self.textRenderer, "options presentation borrows the field text renderer"),
      narration
    ),
    window = assert(self.windowRenderer, "options presentation borrows the field window renderer"),
    sliderThumb = thumb,
  })
  self._optionsRenderer = renderer
  local port = {}
  function port.prepare()
    return renderer:prepare()
  end
  function port.dispose()
    if self._optionsRenderer == renderer then
      self._optionsRenderer = nil
    end
    renderer:dispose()
  end
  return port
end

-- Synchronizes the field-owned cached frame with the committed player
-- options. When the committed frame changed, the application border index
-- and the present Bag/Party/Mart renderer defaults follow before the next
-- draw; unchanged frames cost one comparison. Scalar-only: no image
-- acquisition, no draw, and no presentation-graph reconstruction.
---@param options table<string, unknown> the live committed player options
function FieldPresentationResources:syncPlayerOptions(options)
  local committed = assert(options, "frame synchronization reads the live player options")
  local frame = assert(committed.textFrame, "frame synchronization reads the committed frame")
  assert(type(frame) == "number" and frame % 1 == 0 and frame >= 0, "frame synchronization reads the committed frame")
  if frame == self._seenFrameIndex then
    return
  end
  self._seenFrameIndex = frame
  self.applicationFrameIndex = frame
  if self.bagRenderer ~= nil then
    self.bagRenderer:setFrameIndex(frame)
  end
  if self.partyScreenRenderer ~= nil then
    self.partyScreenRenderer:setFrameIndex(frame)
  end
  if self.martRenderer ~= nil then
    self.martRenderer:setFrameIndex(frame)
  end
end

---@return ApricornBoxRenderer renderer owned by this field presentation lifetime
function FieldPresentationResources:getApricornBoxRenderer()
  if self._apricornBoxRenderer == nil then
    local manifest = ApricornBoxAssetCache.loadManifest(self.cacheFs)
    self._apricornBoxRenderer = ApricornBoxRenderer.new({
      cacheFs = self.cacheFs,
      manifest = manifest,
      text = assert(self.textRenderer, "Apricorn Box presentation requires the field text renderer"),
      uiManifest = self.uiManifest,
      imagePool = self._imagePool,
    })
  end
  return self._apricornBoxRenderer
end

-- The Running Shoes focus borrows the Apricorn Box selection cursor states
-- so the start menu animates the same source cursor above its button. The
-- borrow stays optional: when the Apricorn Box derived cache is absent or
-- incomplete the menu still boots and focused shoes simply draw no cursor.
---@param cacheFs CacheFs
---@return table<string, unknown>? the cursor states, or nil when unavailable
function FieldPresentationResources._apricornSelectionCursor(cacheFs)
  local ok, manifest = pcall(ApricornBoxAssetCache.loadManifest, cacheFs)
  if not ok or type(manifest) ~= "table" then
    return nil
  end
  local cursor = manifest.selectionCursor
  if type(cursor) ~= "table" or type(cursor.states) ~= "table" then
    return nil
  end
  for _, state in pairs(cursor.states) do
    if type(state) ~= "table" or type(state.frames) ~= "table" then
      return nil
    end
    for _, frame in ipairs(state.frames) do
      if type(frame) ~= "table" or type(frame.image) ~= "string" then
        return nil
      end
      local existsOk, exists = pcall(function()
        return cacheFs:exists(frame.image, "file")
      end)
      if not existsOk or not exists then
        return nil
      end
    end
  end
  return cursor
end

return FieldPresentationResources
