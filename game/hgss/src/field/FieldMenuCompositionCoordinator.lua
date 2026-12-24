-- Owns the field runtime's menu/presentation-surface composition: the start
-- menu, the Bag/Pokemon menu join, the application catalogue the start menu
-- dispatches into, the follower-transition owner, and the field audio
-- composition.

local FieldApplicationIds = require("libs.hgss.src.field.FieldApplicationIds")
local AuxiliaryFieldUi = require("libs.hgss.src.ui.AuxiliaryFieldUi")
local ContextChoiceProvider = require("libs.hgss.src.interaction.ContextChoiceProvider")
local DialogueLayout = require("libs.hgss.src.ui.DialogueLayout")
local Errors = require("libs.errors.src.Errors")
local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local FieldApplicationRegistry = require("libs.hgss.src.field.FieldApplicationRegistry")
local FieldDialogueController = require("libs.hgss.src.ui.FieldDialogueController")
local FieldDialogueTheme = require("libs.hgss.src.ui.FieldDialogueTheme")
local FieldFontLoader = require("libs.hgss.src.ui.FieldFontLoader")
local FieldMenuHost = require("libs.hgss.src.ui.FieldMenuHost")
local FieldSignpostController = require("libs.hgss.src.interaction.FieldSignpostController")
local FieldYesNoHost = require("libs.hgss.src.ui.FieldYesNoHost")
local HgssInputBindings = require("libs.hgss.src.ui.HgssInputBindings")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldAudio = require("game.hgss.src.audio.FieldAudio")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FollowingMonTransitionController = require("libs.hgss.src.field.FollowingMonTransitionController")
local PcCache = require("libs.assets.src.PcCache")
local MenuProtocol = require("libs.assets.src.MenuProtocol")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local StartMenuPolicy = require("libs.hgss.src.ui.StartMenuPolicy")
local PlayerData = require("libs.hgss.src.save.PlayerData")
local PlayerProgression = require("libs.hgss.src.save.PlayerProgression")
local TrainerCardStars = require("libs.hgss.src.save.TrainerCardStars")
local StartMenuState = require("game.hgss.src.field.StartMenuState")
local TextSpeedPolicy = require("libs.hgss.src.ui.TextSpeedPolicy")
local TimeOfDayProps = require("libs.hgss.src.presentation.TimeOfDayProps")
local TrainerCardScreenState = require("game.hgss.src.field.TrainerCardScreenState")
local OptionsScreenState = require("game.hgss.src.options.OptionsScreenState")
local ApricornBoxScreenState = require("game.hgss.src.apricorn.ApricornBoxScreenState")
local FieldEvolutionScene = require("game.hgss.src.field.FieldEvolutionScene")
local FieldMoveCuePresenter = require("game.hgss.src.field.FieldMoveCuePresenter")
local ApricornBoxAssetCache = require("libs.assets.src.ApricornBoxAssetCache")

-- The audio-output sample rate of the production composition (the mixer and
-- the LÖVE sink render at this rate, the DS SPU rate; source waves are
-- ratio-scaled, so the pitch is preserved at any output rate).
local AUDIO_SAMPLE_RATE = 32768

-- Builds headless follower-transition part instances: deterministic frame
-- counters with the controller's timing contract and no GPU state.
-- Presentation replaces this factory with renderer-backed model instances.
local function headlessTransitionFactory()
  local function buildPart(part, descriptor)
    local frameCount = 0
    if part == "animated" then
      local animations = descriptor.animations
      assert(type(animations) == "table", "transition animated part requires its clip")
      local clip = animations[1]
      assert(type(clip) == "table" and type(clip.frameCount) == "number", "transition clip requires its frame count")
      frameCount = clip.frameCount
    end
    local player = { part = part, frame = 0, frameCount = frameCount, complete = false, disposed = false }
    function player:updateFixed()
      self.frame = self.frame + 1
      if self.frame >= self.frameCount then
        self.complete = true
      end
    end
    function player:isComplete()
      return self.complete
    end
    function player:reset()
      self.frame = 0
      self.complete = false
    end
    function player:dispose()
      self.disposed = true
    end
    return player
  end
  return buildPart
end

-- Cardinal facing deltas for the facing-tile read below.
local MENU_FACING_DELTAS = {
  north = { fieldX = 0, fieldZ = -1 },
  south = { fieldX = 0, fieldZ = 1 },
  west = { fieldX = -1, fieldZ = 0 },
  east = { fieldX = 1, fieldZ = 0 },
}

-- Helper: determine if this port has implemented the destination application
-- for an action kind.
local function implementationAvailable(runtime, entry)
  if entry.actionKind == "field_action" then
    if entry.id == "vanilla.save" then
      return runtime.saveStore ~= nil
    end
    if entry.id == "vanilla.retire" then
      -- Retire dispatches the native exit script only while a valid
      -- visit or a live contest hunt owns the field and the scheduler
      -- can claim it.
      local visit = runtime.safariZone ~= nil and runtime.safariZone:isActive() == true
      -- The native retire entry is flag-selected (session custody +
      -- live flag), not huntability-gated: an ended or choice-pending
      -- session still retires to judging.
      local contestHunt = runtime.bugContest ~= nil
        and type(runtime.bugContest.isActive) == "function"
        and runtime.bugContest:isActive() == true
        and runtime.eventState ~= nil
        and runtime.eventState:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_UNK_996) == true
      return (visit or contestHunt) and runtime.scripts ~= nil and runtime.scripts.scheduler ~= nil
    end
    return false
  end
  if entry.actionKind == "application" then
    return entry.targetApplication ~= nil and runtime.applications:has(entry.targetApplication)
  end
  return false
end

---@class FieldMenuCompositionCoordinator
---@field runtime FieldRuntime
local FieldMenuCompositionCoordinator = {}
FieldMenuCompositionCoordinator.__index = FieldMenuCompositionCoordinator

---@param runtime FieldRuntime
---@return FieldMenuCompositionCoordinator
function FieldMenuCompositionCoordinator.new(runtime)
  return setmetatable({ runtime = runtime }, FieldMenuCompositionCoordinator)
end

-- The field application catalogue: the registry holds child destinations
-- only, and the runtime registers the production destinations itself. Each
-- factory must return a fully usable controller or raise. The catalogue is
-- immutable after construction; canonical unimplemented destinations get
-- capability state, never dummy factories. The Start Menu is not a registry
-- entry: the application host composes it through its own menu factory.
-- A method (rather than an inline block in _load) so the boot closure stays
-- under the VM upvalue limit: file-level owners are upvalues of this small
-- method instead of the giant boot function.
---@return { id: string, factory: fun(...): table<string, unknown> }[] application descriptors for FieldApplicationRegistry.new
function FieldMenuCompositionCoordinator:applicationDescriptors()
  local runtime = self.runtime
  local function playSequence(sequence)
    if runtime.audio then
      runtime.audio:play(sequence)
    end
  end
  local function trainerCardFactory()
    -- The Trainer Card factory wraps the close-input-only controller in
    -- its presentation session, deriving the card's color, star, Pokedex,
    -- score, and adventure-start facts from the authoritative live owners.
    local cardOverrides = runtime.presentationOverrides ~= nil and runtime.presentationOverrides.trainer_card or nil
    local function measureDisplay()
      return runtime.presentationDisplay
    end
    local profile =
      assert(runtime.playerData and runtime.playerData.profile, "the trainer card requires its player profile")
    local dex = assert(runtime.dexKnowledge, "the trainer card requires dex knowledge")
    local world = assert(runtime.scripts and runtime.scripts.worldState, "the trainer card requires the world state")
    local frontier = assert(runtime.battleFrontierRecords, "the trainer card requires Battle Frontier records")
    local gameStats = assert(runtime.gameStats, "the trainer card requires game stats")
    local sysInfo = assert(runtime.sysInfo, "the trainer card requires sysInfo state")
    local playTime = assert(runtime.playTime, "the trainer card requires its play-time owner")
    local pokedexObtained = dex:hasPokedex() == true
    local pokedexCount = dex:countCaught(dex:hasNationalDex() == true and "national" or "johto")
    return TrainerCardScreenState.new({
      profile = profile,
      playTime = playTime,
      score = gameStats:score(),
      pokedexObtained = pokedexObtained,
      pokedexCount = pokedexCount,
      stars = TrainerCardStars.count(world, dex, frontier),
      adventureStartedAt = sysInfo:adventureStartedAt(),
      effect = playSequence,
      measureDisplay = measureDisplay,
      overrides = cardOverrides,
    })
  end
  local function partyScreenFactory()
    local composition = assert(runtime.partyMenu, "the pokemon application requires the menu composition")
    return composition.makePartyFlow()
  end
  local function bagFactory()
    local composition = assert(runtime.partyMenu, "the bag application requires the menu composition")
    return composition.makeBagFlow()
  end
  local function pokegearFactory()
    -- The companion factory opens the composed shell over the shared
    -- state: entry remembers the last tab, card locks hold inside the
    -- shell, and a failed construction raises before any input capture.
    -- A scripted application holding the feature lease refuses the
    -- normal entry loudly instead of double-stepping one screen.
    local composition = assert(runtime.pokegear, "the gear application requires the composed feature")
    -- Opening the Pokégear while a call rings answers it on the phone card
    -- (FieldSystem_InitPokegearArgs_Phone): the shell consumes the pending
    -- call only once it opened.
    local calls = runtime.incomingCalls
    if calls ~= nil and calls:hasPendingCall() then
      return calls:answerThrough(function(request)
        return composition.screenFactory({ kind = "call", request = request })
      end)
    end
    return composition.screenFactory({ kind = "browse" })
  end
  local function optionsFactory()
    -- The options factory stages one detached draft over the live record:
    -- validation runs at Confirm through this coordinator, the
    -- installation-wide settings travel through the borrowed device port,
    -- channel previews reach the live sink, and the menu-local sample
    -- prints through its own dialogue printer. A real device port is
    -- required here; headless runtimes that omit it cannot open the menu.
    -- The per-open presentation port resolves
    -- only in presented mode; headless composition stays non-rendering but
    -- fully semantic.
    local coordinator = self
    local playerData = assert(runtime.playerData, "the options application requires the live player data")
    local liveOptions = assert(playerData.options, "the options application requires the live player options")
    -- Persisted records predating the scene/sound/speed options carry
    -- only the original fields: canonicalize through the player-data
    -- owner so the detached draft starts from the documented defaults
    -- instead of crashing the strict screen. The live record stays
    -- untouched until Confirm adopts the six fields at once.
    local validationContext =
      assert(runtime.playerDataContext, "the options application requires the generated validation context")
    local canonicalOptions, invalid = PlayerData.validateOptions(liveOptions, validationContext)
    assert(canonicalOptions ~= nil, "the options application requires valid live player options: " .. tostring(invalid))
    assert(type(canonicalOptions) == "table")
    local devicePreferences =
      assert(runtime.devicePreferences, "the options application requires the installation-wide device port")
    local uiManifest = assert(runtime.uiManifest, "the options application requires the field-UI manifest")
    local function measureDisplay()
      return runtime.presentationDisplay
    end
    local function channelPreview(mode)
      local sink = runtime.audioSink
      if sink ~= nil then
        sink:setChannelMode(mode)
      end
    end
    local function prepare(values)
      return coordinator:preparePlayerOptions(values)
    end
    -- Tentative per-open ownership: the presentation port and the
    -- menu-local printer belong to this factory until the new screen
    -- takes over. Any failure before return releases exactly the owned
    -- leases and rethrows the original cause.
    local port = nil
    local previewPrinter = nil
    local function releaseOwned(ownedPort, ownedPrinter)
      if ownedPrinter ~= nil then
        pcall(function()
          ownedPrinter:dispose()
        end)
      end
      if ownedPort ~= nil then
        pcall(function()
          ownedPort.dispose()
        end)
      end
    end
    local screen = nil
    local function buildScreen()
      if runtime.optionsPresentationFactory ~= nil then
        port = runtime.optionsPresentationFactory()
      end
      -- The menu-local sample borrows the same paginated layout, cadence
      -- shapes, and continue cursor the field dialogue uses, paced by the
      -- draft policy and never accelerated by gameplay input. The preview
      -- printer paginates from the Font1 definition, never the menu font.
      local dialogueFrames = uiManifest.dialogueFrames
      if dialogueFrames ~= nil and dialogueFrames.continueCursor ~= nil and runtime.fontDef ~= nil then
        local fontMetrics = FieldDialogueTheme.fontMetrics(FieldFontLoader.load(runtime.cacheFs, 1))
        local function formatLayout(formatted)
          return DialogueLayout.layout(
            formatted.tokens,
            fontMetrics,
            { width = FieldDialogueTheme.textWidth, maxLines = FieldDialogueTheme.maxLines }
          )
        end
        ---@type table<string, unknown>? menu-local sample audio host carrying play
        local audio = runtime.audio
        if audio == nil then
          local function silentPlay() end
          audio = {
            play = silentPlay,
          }
        end
        previewPrinter = FieldDialogueController.new({
          layout = formatLayout,
          policy = TextSpeedPolicy.forSpeed(
            assert(canonicalOptions.textSpeed, "the preview needs the live text speed")
          ),
          audio = audio,
          continueCursor = dialogueFrames.continueCursor,
        })
      end
      screen = OptionsScreenState.new({
        playerOptions = canonicalOptions,
        devicePreferences = devicePreferences,
        preparePlayerOptions = prepare,
        applyChannelMode = channelPreview,
        effect = playSequence,
        semantic = assert(uiManifest.options, "the options application requires the generated options section"),
        measureDisplay = measureDisplay,
        presentationPort = port,
        previewPrinter = previewPrinter,
      })
      port = nil
      previewPrinter = nil
    end
    local built, buildErr = pcall(buildScreen)
    if not built then
      releaseOwned(port, previewPrinter)
      error(buildErr, 0)
    end
    -- The quit-to-title result crosses the application host as an
    -- ordinary close; this coordinator records it on the runtime, whose
    -- stepper takes the host Main Menu save-selection route without
    -- saving only after this modal has closed. Every other result and
    -- every other screen surface forwards untouched.
    local inner = assert(screen, "the options screen builds before wrapping")
    local wrapped = {}
    wrapped.wrapInner = inner
    function wrapped:updateFixed(events)
      return inner:updateFixed(events)
    end
    function wrapped:status()
      return inner:status()
    end
    function wrapped:takeResult()
      local result = inner:takeResult()
      if result ~= nil and result.kind == "return_to_title" then
        assert(type(runtime._requestTitleReturn) == "function", "the runtime owns the title-return route")
        runtime:_requestTitleReturn()
        return { kind = "close" }
      end
      return result
    end
    function wrapped:dispose()
      return inner:dispose()
    end
    function wrapped:cancelPointerCapture()
      if type(inner.cancelPointerCapture) == "function" then
        return inner:cancelPointerCapture()
      end
    end
    function wrapped:acceptsText()
      if type(inner.acceptsText) == "function" then
        return inner:acceptsText()
      end
      return false
    end
    return wrapped
  end
  local function pokedexFactory()
    -- The pokedex factory delegates immediately to the leaf composition:
    -- no browser state lives in this upper module and no graphics load
    -- eagerly here; the authoritative dex visibility policy still gates the
    -- destination before the registry ever dispatches it.
    return require("game.hgss.src.pokedex.PokedexComposition").open(runtime)
  end
  -- Choosing any Start Menu destination but the Pokégear resets a
  -- ringing call (FieldSystem_ResetGearRingManagerIfNotSelectingSaveOrPokegear).
  local function resettingRing(factory)
    local function dispatchWithRingReset(...)
      local calls = runtime.incomingCalls
      if calls ~= nil then
        calls:resetIfActive("start-menu")
      end
      return factory(...)
    end
    return dispatchWithRingReset
  end
  local function berryPotsFactory()
    return require("game.hgss.src.berrypots.BerryPotsComposition").open(runtime, { origin = "registered" })
  end
  return {
    {
      id = FieldApplicationIds.BERRY_POTS,
      factory = berryPotsFactory,
    },
    {
      id = FieldApplicationIds.TRAINER_CARD,
      factory = resettingRing(trainerCardFactory),
    },
    {
      id = FieldApplicationIds.POKEMON,
      factory = resettingRing(partyScreenFactory),
    },
    {
      id = FieldApplicationIds.BAG,
      factory = resettingRing(bagFactory),
    },
    {
      id = FieldApplicationIds.POKEGEAR,
      factory = pokegearFactory,
    },
    {
      id = FieldApplicationIds.POKEDEX,
      factory = resettingRing(pokedexFactory),
    },
    {
      id = FieldApplicationIds.OPTIONS,
      factory = resettingRing(optionsFactory),
    },
  }
end

-- The Start Menu composition step: build the final action list from the
-- authoritative world-state unlock flags (read through FieldScriptSymbols,
-- never raw numbers) and the registered destination capabilities. The source
-- policy produces source-present entries; the runtime separates source
-- enablement from implementation capability and combines them to set the final
-- enabled state. Construct the controller with the selection remembered
-- across a child-application round trip. Return nil only when no source-present
-- actions exist; disabled entries are visible and remain in the menu.
---@param rememberedActionId string?
---@return StartMenuState? nil when the source has no present actions
function FieldMenuCompositionCoordinator:composeStartMenu(rememberedActionId)
  local runtime = self.runtime
  local world = runtime.scripts.worldState
  local flags = FieldScriptSymbols.flagsByName

  -- The safari context fact: the native mask applies only while the
  -- live visit owner and the safari system flag agree, exactly the
  -- published gameplay boundary; every other moment is normal.
  local safariVisit = runtime.safariZone ~= nil
    and runtime.safariZone:isActive() == true
    and world:isFlagSet(flags.FLAG_SYS_SAFARI) == true

  -- The contest fact mirrors the safari boundary: the native hunt
  -- mask applies while a session owner stands (any custody phase)
  -- and the native live flag stands together, exactly like the
  -- flag-selected native start-menu mask.
  local contestHunt = runtime.bugContest ~= nil
    and type(runtime.bugContest.isActive) == "function"
    and runtime.bugContest:isActive() == true
    and world:isFlagSet(flags.FLAG_UNK_996) == true

  -- Source policy: returns all present actions (regardless of implementation)
  local sourceEntries = StartMenuPolicy.actions({
    hasPokedex = world:isFlagSet(flags.FLAG_GOT_POKEDEX) == true,
    hasStarter = world:isFlagSet(flags.FLAG_GOT_STARTER),
    bagUnlocked = world:isFlagSet(flags.FLAG_GOT_BAG),
    hasPokegear = world:isFlagSet(flags.FLAG_GOT_POKEGEAR),
    trainerCardUnlocked = world:isFlagSet(flags.FLAG_GOT_TRAINER_CARD),
    saveUnlocked = world:isFlagSet(flags.FLAG_GOT_SAVE_BUTTON),
    optionsUnlocked = world:isFlagSet(flags.FLAG_GOT_OPTIONS_BUTTON),
    safari = safariVisit,
    bugContest = contestHunt,
  })

  local function playMenuSequence(sequence)
    if runtime.audio then
      runtime.audio:play(sequence)
    end
  end

  -- Compose source policy with implementation capability: set enabled to
  -- true only when both source-enabled AND implementation-available. The
  -- party action additionally requires an owned mon: an empty party must
  -- never offer a usable route into the party screen, even past the
  -- starter progression gate.
  --
  -- The normal visual composition admits exactly the source-drawn,
  -- icon-backed entries: the manifest's action-to-icon map for the normal
  -- context intersects the source-enabled policy list
  -- (FieldSystem_ShouldDrawStartMenuIcon, start_menu.c:535-556). An action
  -- whose unlock gate is still closed is not a hidden-but-present button;
  -- it is absent, and a menu with no drawn action is unavailable. The
  -- cancel sentinel and the bookkeeping specials carry no icon slot, so
  -- they stay source-policy facts but are not visual buttons. A drawn entry
  -- without an implementation renders and confirms as a disabled no-op.
  -- Labels resolve per icon-table row: the player-name row carries the live
  -- player name, never baked text; static rows resolve their label-bank
  -- message through the pinned source label bank (a missing bank or message
  -- id is a composition failure, never an unlabeled icon).
  local startMenuSection =
    assert(runtime.uiManifest.startMenu, "the field UI manifest must carry the start menu section")
  local actionIcons = assert(startMenuSection.actionIcons, "the field UI manifest must carry the start menu action map")
  local iconTable = assert(startMenuSection.iconTable, "the field UI manifest must carry the start menu icon table")
  local profile =
    assert(runtime.playerData and runtime.playerData.profile, "the start menu requires the player profile")
  local playerName = assert(profile.name, "the start menu requires the player name")
  local entries = {}
  for _, source in ipairs(sourceEntries) do
    local icon = actionIcons[source.id]
    if icon ~= nil and source.sourceEnabled then
      local implemented = implementationAvailable(runtime, source)
      local enabled = implemented
      if enabled and source.id == "vanilla.pokemon" then
        enabled = runtime.monService:partyCount() > 0
      end
      if enabled and source.id == "vanilla.bag" then
        enabled = runtime.bagService ~= nil and runtime.bagCursor ~= nil and runtime.itemCatalog ~= nil
      end
      local row = assert(iconTable[icon + 1], "action " .. source.id .. " maps outside the start menu icon table")
      local label
      if row.labelKind == "player_name" then
        label = playerName
      else
        assert(type(row.label) == "number", "action " .. source.id .. " has no static start menu label")
        local template, labelErr = runtime.messageProvider:get(MenuProtocol.START_MENU_MESSAGE_BANK, row.label)
        if template == nil then
          error(labelErr, 0)
        end
        label = template.text
      end
      entries[#entries + 1] = {
        id = source.id,
        displayPosition = source.displayPosition,
        actionKind = source.actionKind,
        targetApplication = source.targetApplication,
        sourcePresent = true,
        sourceEnabled = source.sourceEnabled,
        implemented = implemented,
        enabled = enabled,
        icon = icon,
        label = label,
      }
    end
  end

  if #entries == 0 then
    return nil
  end

  local startMenuInteractive =
    assert(startMenuSection.interactive, "the field UI manifest must carry the start menu interactive record")
  local startMenuOverrides = runtime.presentationOverrides ~= nil and runtime.presentationOverrides.start_menu or nil
  local function measureDisplay()
    return runtime.presentationDisplay
  end
  -- The Running Shoes toggle shows while the shoes are owned and the avatar
  -- is not cycling (ov27_0225A4D0); the lock itself is player progression.
  local progression = PlayerProgression.new(profile)
  local function runningShoesState()
    return {
      visible = progression:hasRunningShoes()
        and runtime.playerAvatar:durableState() ~= "cycling"
        and runtime.applicationHost:phase() ~= FieldApplicationHost.PHASES.application,
      locked = progression:runningShoesLock(),
    }
  end
  local function toggleRunningShoesLock()
    progression:toggleRunningShoesLock()
  end
  -- Registered-item tabs answer touches over their whole tab, for as many
  -- slots as the live Bag has filled.
  local tabHitRects = {}
  for slot, tab in
    ipairs(assert(startMenuSection.registeredItems, "the field UI manifest must carry the registered-item tabs"))
  do
    local visual = tab.button.visual
    tabHitRects[slot] = {
      x = tab.button.anchor.x + visual.offset.x,
      y = tab.button.anchor.y + visual.offset.y,
      width = visual.rect.width,
      height = visual.rect.height,
    }
  end
  local bagService = assert(runtime.bagService, "the start menu tabs read the live Bag")
  local function registeredCount()
    return #bagService:registeredItems()
  end
  local registeredItems = { hitRects = tabHitRects, count = registeredCount }
  -- The retail bug-contest touchscreen info: while a hunt owns the
  -- field the menu carries the Sport Ball icon and count label plus,
  -- once a catch is held, its icon and level label (bank-196 messages
  -- 31/33 with their numeric substitutions expanded). Facts resolve
  -- once at composition: the modal menu freezes the hunt, so balls
  -- and the held catch cannot change underneath it. The held icon
  -- prepares through the party icon binding; the renderer draws it
  -- only once prepared.
  local bugContestFacts = nil
  if contestHunt then
    local contest = assert(runtime.bugContest, "the contest menu facts require the contest session owner")
    local function contestNumberLabel(messageId, value)
      local template, templateErr = runtime.messageProvider:get(MenuProtocol.START_MENU_MESSAGE_BANK, messageId)
      assert(template ~= nil, templateErr and templateErr.message or "contest info labels resolve from bank 196")
      assert(type(template.tokens) == "table", "contest info labels carry their token programs")
      local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
      local parts = {}
      for _, token in ipairs(template.tokens) do
        if token.kind == "eos" then
          break
        elseif token.control == FieldMessageText.ALN_CENTER or token.control == FieldMessageText.ALN_RIGHT then
          -- Alignment controls ride along; the renderer centers.
        elseif token.kind == "glyph" then
          parts[#parts + 1] = assert(token.text, "contest info glyphs carry display text")
        elseif token.kind == "substitution" then
          parts[#parts + 1] = tostring(value)
        elseif token.kind == "line_break" then
          parts[#parts + 1] = "\n"
        elseif token.kind == "style" then
          -- Alignment/style controls ride along; the renderer centers.
        else
          error("contest info label token is unsupported: " .. tostring(token.kind), 0)
        end
      end
      return table.concat(parts)
    end
    local balls = assert(contest:sportBalls(), "contest menu facts read the sport balls")
    assert(type(balls) == "number" and balls % 1 == 0 and balls >= 0, "contest sport balls are a whole count")
    local ballItem = assert(runtime.itemCatalog, "contest menu facts read the item catalog"):item("SPORT_BALL")
    local ballIconKey = assert(ballItem.icon, "the Sport Ball carries its icon key")
    bugContestFacts = {
      ballIconKey = ballIconKey,
      countLabel = contestNumberLabel(31, balls),
    }
    local held = contest:heldMon()
    if held ~= nil then
      local catalog = runtime.monCatalog
      if catalog == nil and runtime.monService ~= nil and type(runtime.monService.catalog) == "function" then
        catalog = runtime.monService:catalog()
      end
      catalog = assert(catalog, "contest menu facts read the mon catalog")
      local iconKey = assert(catalog:iconSelection(held), "the held catch carries its icon key")
      local level = assert(runtime.monService:derive(held).level, "the held catch derives its level")
      bugContestFacts.heldIconKey = iconKey
      bugContestFacts.levelLabel = contestNumberLabel(33, level)
      local binding = runtime._partyIconPreparation
      if binding ~= nil and type(binding.prepare) == "function" then
        binding.prepare({ iconKey })
      end
    end
  end
  local function bugContestProvider()
    if bugContestFacts == nil then
      return nil
    end
    local facts = {}
    for key, value in pairs(bugContestFacts) do
      facts[key] = value
    end
    return facts
  end
  local runningShoes = {
    hitRect = assert(startMenuSection.runningShoes, "the field UI manifest must carry the Running Shoes toggle").hitRect,
    state = runningShoesState,
    toggle = toggleRunningShoesLock,
  }
  return StartMenuState.new({
    entries = entries,
    bugContest = bugContestProvider,
    interactive = startMenuInteractive,
    rememberedActionId = rememberedActionId,
    effect = playMenuSequence,
    runningShoes = runningShoes,
    registeredItems = registeredItems,
    measureDisplay = measureDisplay,
    overrides = startMenuOverrides,
  })
end

-- Composes the one live Bag service and the runtime-only field cursor
-- outside the boot closure (which sits close to LuaJIT's per-function
-- upvalue limit). The bucket is the validated continue record or the
-- unpublished new-game bucket; a missing bucket fails loudly instead of
-- synthesizing an empty bag at boot.
---@param activeGame table<string, unknown>
---@param loadedGame table<string, unknown>?
function FieldMenuCompositionCoordinator:composeBag(activeGame, loadedGame)
  local runtime = self.runtime
  local HgssBagService = require("libs.hgss.src.items.HgssBagService")
  local BagCursor = require("libs.hgss.src.items.BagCursor")
  local bucket = loadedGame and loadedGame.bag or assert(activeGame.bag, "finalized game bag bucket is required")
  runtime.bagService = HgssBagService.new({ catalog = runtime.itemCatalog, bag = bucket })
  runtime.bagCursor = BagCursor.new()
end

-- The dex numbering every dex-showing surface uses: the live owner selects
-- national once unlocked, regional otherwise. Providers read it at each
-- projection so an unlock after composition shows without rebuilding.
---@param innerRuntime table<string, unknown> the live field runtime
---@return string "regional" or "national"
local function currentDexMode(innerRuntime)
  local dex = assert(innerRuntime.dexKnowledge, "dex surfaces require the composed dex knowledge")
  if dex:hasNationalDex() == true then
    return "national"
  end
  return "regional"
end

-- Builds the explicit read-only Summary display context per open: the
-- trainer profile identity, the captured civil day, regional Dex mode
-- (no national-Dex owner exists on this path), the live Aprijuice
-- custody row of each current party member read fresh from the mon
-- service, performance enablement from the world flag, and the
-- source-initial special-ribbon descriptions resolved through the
-- message bank. These current-owner limits are explicit values, never
-- inferred flags.
---@param innerRuntime table<string, unknown> the live field runtime
---@param manifest table<string, unknown> the validated summary family
---@return fun(): table<string, unknown> context provider
local function summaryContextProvider(innerRuntime, manifest)
  local ribbons = assert(manifest.ribbons, "the summary family carries ribbon definitions")
  assert(type(ribbons) == "table", "ribbon definitions are a record")
  local initials =
    assert(ribbons.initialSpecialDescriptions, "ribbon definitions carry the source-initial special descriptions")
  assert(type(initials) == "table", "initial special descriptions are a record")
  local function provide()
    local playerData = assert(innerRuntime.playerData, "the menu composition requires the player data")
    local profile = assert(playerData.profile, "the menu composition requires the player profile")
    local day = assert(innerRuntime.localClock, "the menu composition requires its clock"):nowLocal().day
    assert(type(day) == "number", "the civil day stays numeric")
    local eventState = assert(innerRuntime.eventState, "the menu composition requires the event state")
    local performanceEnabled = eventState:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_UNK_982) == true
    local monService = assert(innerRuntime.monService, "the menu composition requires the mon service")
    assert(type(monService.partyAprijuice) == "function", "the menu composition requires party custody rows")
    local count = monService:partyCount()
    assert(type(count) == "number" and count >= 1, "summary contexts need a non-empty party")
    local rows = {}
    for slot0 = 0, count - 1 do
      rows[#rows + 1] = monService:partyAprijuice(slot0)
    end
    local specials = {}
    for slot = 1, 14 do
      local text = initials[slot]
      assert(type(text) == "string" and text ~= "", "source-initial special descriptions carry display text")
      specials[slot] = text
    end
    return {
      profile = { trainerId = profile.trainerId, name = profile.name, gender = profile.gender },
      dayOfMonth = day,
      dexMode = currentDexMode(innerRuntime),
      performanceEnabled = performanceEnabled,
      aprijuiceBySlot = rows,
      specialRibbonDescriptions = specials,
    }
  end
  return provide
end

FieldMenuCompositionCoordinator.summaryContextProvider = summaryContextProvider

-- Composes the one live Pokemon menu composition outside the boot
-- closure (which sits close to LuaJIT's per-function upvalue limit).
-- Joins the live mon/Bag services, manifests, display facts, and field
-- ports into PartyActions, the single field-move runtime/world pair,
-- and Bag/Party flow factories. Missing collaborators fail loudly
-- instead of opening half-built menus.
---@param cacheFs table<string, unknown> version cache reader for cited spawn landings
function FieldMenuCompositionCoordinator:composePartyMenu(cacheFs)
  local runtime = self.runtime
  local PartyMenuComposition = require("game.hgss.src.field.PartyMenuComposition")
  local BagCache = require("libs.assets.src.BagCache")
  local PartyCache = require("libs.assets.src.PartyCache")
  local SummaryCache = require("libs.assets.src.SummaryCache")
  local ScriptMapsService = require("libs.hgss.src.script.ScriptMapsService")
  local avatar = assert(runtime.avatar, "the menu composition requires the player avatar")
  assert(avatar.gender == 0 or avatar.gender == 1, "the bag hero gender is unsupported")
  local heroGender = avatar.gender == 0 and "male" or "female"
  local function measureDisplay()
    return runtime.presentationDisplay
  end
  local function entrySettled()
    return runtime.session == nil or not runtime.session.mapEntryController:isActive()
  end
  local lane = ScriptMapsService.new({
    transition = assert(runtime.transition, "menu-origin returns require the live transition"),
    loader = assert(runtime.mapLoader, "menu-origin returns require the map loader"),
    sourceMap = assert(runtime.runtimeMap, "menu-origin returns require the active map"),
    screen = assert(runtime.screenFade, "menu-origin returns cover the swap with the screen fade"),
    entrySettled = entrySettled,
  })
  runtime.menuLaneWarps = lane
  -- The warp port always serves the live map: the lane instance keeps
  -- no stale source across map swaps because every call re-reads it
  -- first. The move's own fade is the cover the swap waits for.
  local function startLaneWarp(_, target)
    lane:setSourceMap(assert(runtime.runtimeMap, "menu-origin returns require the active map"))
    return lane:startWarp(target)
  end
  local function laneWarpDone(_)
    return lane:warpDone()
  end
  local function lanePendingError(_)
    return lane:pendingError()
  end
  local function placeLaneWarp(_, ref)
    return lane:placement(ref)
  end
  -- The source fly warp is marked on the runtime before the lane warp
  -- starts, so the world-swap commit randomizes the roamers and records the
  -- raw arrival and departure identities. Teleport marks its own form for
  -- the same randomization with its source identity preserved.
  local function beginFlyWarp()
    runtime:beginFlyWarp()
  end
  local function beginTeleportWarp()
    runtime:beginTeleportWarp()
  end
  local warps = {
    startWarp = startLaneWarp,
    beginFlyWarp = beginFlyWarp,
    beginTeleportWarp = beginTeleportWarp,
    warpDone = laneWarpDone,
    pendingError = lanePendingError,
    placement = placeLaneWarp,
  }
  local function changeLiveWeather(_, weatherId)
    runtime:_setLiveWeather(assert(runtime.runtimeMap, "flash needs the active map"), weatherId)
  end
  local function readCurrentMap()
    local map = assert(runtime.runtimeMap, "field context needs the active map")
    return { symbol = map.mapSymbol, id = map.mapId, fieldUse = map.fieldData.fieldUse }
  end
  local function readRuntimeMap()
    return assert(runtime.runtimeMap, "field context needs the active map")
  end
  local function readLiveCamera()
    return assert(runtime.camera, "field move zooms need the live camera")
  end
  local cutInPresenter = FieldMoveCuePresenter.new(runtime)
  local worldPorts = {
    actors = assert(runtime.actors, "the menu composition requires the actor manager"),
    events = assert(runtime.eventState, "the menu composition requires the event state"),
    maps = {
      current = readCurrentMap,
      runtimeMap = readRuntimeMap,
    },
    player = self:menuPlayerPort(),
    profile = assert(
      runtime.playerData and runtime.playerData.profile,
      "the menu composition requires the player profile"
    ),
    weather = {
      change = changeLiveWeather,
    },
    warps = warps,
    -- The swap replaces the camera, so warp zooms read the live one.
    camera = readLiveCamera,
    screen = assert(runtime.screenFade, "field move covers need the screen fade"),
    cutin = cutInPresenter,
    travel = assert(runtime.fieldTravel, "field moves record special spawns on the travel owner"),
    followingMon = assert(runtime.followingMon, "Fly choreography requires the following-mon owner"),
  }
  -- The icon preparation binding belongs to the presentation lifetime
  -- and may postdate this composition: the closures resolve it per
  -- flow construction, when a screen is actually opened.
  ---@param iconKeys string[]
  ---@return boolean, string?
  local function prepareMenuIcons(iconKeys)
    local binding = assert(runtime._partyIconPreparation, "the menu composition requires its icon preparation binding")
    return binding.prepare(iconKeys)
  end
  local function cancelMenuIconPreparation()
    -- The binding lifetime belongs to the presented resources. A screen disposed
    -- after that lifetime retired has no icon interest left to cancel, so its
    -- release is a no-op instead of a composition failure; opening a screen
    -- still requires the live binding above.
    local binding = runtime._partyIconPreparation
    if binding == nil then
      return
    end
    binding.cancel()
  end
  -- The bag's semantic sound boundary and text cadence bind once at the
  -- menu composition root: effects delegate to the composed audio service
  -- and lower modules never read player options or audio services.
  local function playBagSequence(sequence)
    if runtime.audio then
      runtime.audio:play(sequence)
    end
  end
  -- Summary cries play through the composed field audio service under
  -- the same borrowed-audio rule: a host without audio stays silent.
  local function playSummaryCry(species, pattern, form)
    if runtime.audio then
      runtime.audio:playCry(species, pattern, form)
    end
  end
  -- The lead cry of a field move plays and is awaited through the same
  -- borrowed audio service; a host without audio stays silent.
  local function isFieldCryFinished()
    return runtime.audio == nil or runtime.audio:isCryFinished()
  end
  -- Future menu children resolve their text cadence per open from the
  -- live player options: a confirmed option lands on the next child
  -- without rebuilding this composition.
  local function textPolicyForOpen()
    local options =
      assert(runtime.playerData and runtime.playerData.options, "menu children read the live player options")
    return TextSpeedPolicy.forSpeed(assert(options.textSpeed, "menu children read the live text speed"))
  end
  local summaryManifest = SummaryCache.loadManifest(cacheFs)
  -- The preparation factory stays late-bound through the runtime
  -- because presentation resources postdate this composition: the
  -- binding resolves per summary open, when a screen is actually
  -- constructed. Navigation observes the already-created input sample
  -- without snapshotting twice.
  local function acquireSummaryPreparation()
    local binding = assert(runtime._summaryPreparation, "summary opens require the presented preparation binding")
    return binding.acquire()
  end
  local function readSummaryNavigation()
    return assert(runtime.input, "summary navigation needs the field input"):lastUiNavigation()
  end
  -- The live dex mode behind the Box info panel: read at each
  -- projection so a national unlock after composition shows without
  -- rebuilding the menu composition.
  local function readLiveDexMode()
    return currentDexMode(runtime)
  end
  -- The nested Unown Report child opens through the same concrete
  -- factory the registered task host uses, resolved against the
  -- live runtime per open so each visit snapshots fresh owners.
  local UnownReportComposition = require("game.hgss.src.alph.UnownReportComposition")
  local function makeUnownReport()
    return UnownReportComposition.open(runtime, { origin = "bag" })
  end
  local BerryPotsComposition = require("game.hgss.src.berrypots.BerryPotsComposition")
  local function makeBerryPots()
    return BerryPotsComposition.open(runtime, { origin = "bag" })
  end
  local apricornBoxManifest
  local function makeApricornBox(mode, juiceIndex)
    -- Retail downgrades the bag blender to the view-only Box until the
    -- juice-stand tutorial sets FLAG_UNK_997; Kurt and stand launches
    -- are script-driven and never downgraded.
    local blenderUnlocked = mode ~= "browse"
      or (
        runtime.eventState ~= nil
        and runtime.eventState:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_UNK_997) == true
      )
    if mode == "kurt_select" or (mode == "browse" and not blenderUnlocked) then
      if apricornBoxManifest == nil then
        apricornBoxManifest = ApricornBoxAssetCache.loadManifest(cacheFs)
      end
      return ApricornBoxScreenState.new({
        mode = mode,
        service = assert(runtime.martService, "the Box borrows the live Apricorn stock service"),
        manifest = apricornBoxManifest,
        messageProvider = assert(runtime.messageProvider, "the Box borrows the field message provider"),
        fontDef = assert(runtime.fontDef, "the Box formats source messages with the generated font"),
        uiManifest = assert(runtime.uiManifest, "the Box composes its generated prompt art"),
        measureDisplay = measureDisplay,
        effect = playBagSequence,
        overrides = runtime.presentationOverrides ~= nil and runtime.presentationOverrides.apricorn_box or nil,
      })
    end
    assert(mode == "browse" or mode == "juice_stand", "Apricorn Box mode must be browse, juice_stand, or kurt_select")
    local BlendWorkshopComposition = require("game.hgss.src.apricorn.BlendWorkshopComposition")
    return BlendWorkshopComposition.open(runtime, {
      measureDisplay = measureDisplay,
      effect = playBagSequence,
      standOfferIndex = mode == "juice_stand" and juiceIndex or nil,
      overrides = runtime.presentationOverrides ~= nil and runtime.presentationOverrides.blend_workshop or nil,
    })
  end
  -- The shared word editor opens through the same C02 factory the
  -- script host uses, resolved against the live runtime per open.
  local EasyChatComposition = require("game.hgss.src.easychat.EasyChatComposition")
  local function openEasyChat(request)
    return EasyChatComposition.open(runtime, request)
  end
  -- The Mail preparation binding stays late-bound through the runtime
  -- because presentation resources postdate this composition: the closure
  -- resolves per composer open, when a screen is actually constructed.
  local function prepareMail(status)
    local binding = assert(runtime._mailPreparation, "mail opens require the presented preparation binding")
    return binding.prepare(status)
  end
  local FieldBattleCoordinator = require("game.hgss.src.field.FieldBattleCoordinator")
  local function evolutionWorld()
    return FieldBattleCoordinator.evolutionWorld(runtime)
  end
  local summaryContext = summaryContextProvider(runtime, summaryManifest)
  local evolutionSceneCount = 0
  local function makeEvolutionScene(request)
    local binding = assert(runtime._evolutionPresentation, "evolution scenes require the presented preparation binding")
    evolutionSceneCount = evolutionSceneCount + 1
    local sceneId = "menu-evolution:" .. evolutionSceneCount
    local lease = binding.acquire(sceneId)
    local ok, scene = pcall(FieldEvolutionScene.new, {
      request = request,
      sceneId = sceneId,
      assets = lease.assets,
      audio = assert(runtime.audio, "evolution scenes voice through the composed field audio"),
      monCatalog = assert(runtime.monCatalog, "evolution scenes borrow the shared mon catalog"),
      splRandomState = lease.splRandomState,
      summary = {
        mons = assert(runtime.monService, "evolution Summary borrows the live mon service"),
        manifest = summaryManifest,
        measureDisplay = measureDisplay,
        context = summaryContext,
        readNavigation = readSummaryNavigation,
        acquirePreparation = acquireSummaryPreparation,
        effect = playBagSequence,
        playCry = playSummaryCry,
      },
      measureDisplay = measureDisplay,
      textSpeed = assert(
        runtime.playerData and runtime.playerData.options.textSpeed,
        "evolution reads the live text speed"
      ),
    })
    if not ok then
      lease.assets:dispose()
      error(scene, 0)
    end
    return scene
  end
  runtime.partyMenu = PartyMenuComposition.create({
    effect = playBagSequence,
    evolutionWorld = evolutionWorld,
    makeEvolutionScene = makeEvolutionScene,
    easyChatCatalog = assert(runtime.easyChatCatalog, "the menu composition requires the shared word catalog"),
    openEasyChat = openEasyChat,
    prepareMail = prepareMail,
    monLanguage = assert(runtime.monLanguage, "the menu composition requires the current language key"),
    gameStats = assert(runtime.gameStats, "the menu composition requires the shared stats owner"),
    playCry = playSummaryCry,
    isCryFinished = isFieldCryFinished,
    beginSurfMusic = runtime.audio ~= nil and function()
      runtime.audio:beginSurfMusic()
    end or nil,
    commitSurfMusic = runtime.audio ~= nil and function()
      runtime.audio:commitSurfMusic()
    end or nil,
    cancelSurfMusic = runtime.audio ~= nil and function()
      runtime.audio:cancelSurfMusic()
    end or nil,
    processSoundplate = runtime.audio ~= nil and function()
      runtime.audio:processSoundplate()
    end or nil,
    textPolicyForOpen = textPolicyForOpen,
    summaryManifest = summaryManifest,
    summaryContext = summaryContext,
    dexMode = readLiveDexMode,
    readSummaryNavigation = readSummaryNavigation,
    acquireSummaryPreparation = acquireSummaryPreparation,
    makeApricornBox = makeApricornBox,
    makeUnownReport = makeUnownReport,
    makeBerryPots = makeBerryPots,
    mons = assert(runtime.monService, "the menu composition requires the live mon service"),
    bag = assert(runtime.bagService, "the menu composition requires the live bag service"),
    mailbox = assert(runtime.mailbox, "the menu composition requires the live Mailbox"),
    photoAlbum = assert(runtime.photoAlbum, "the menu composition requires the live Photo Album"),
    pcManifest = PcCache.loadManifest(cacheFs),
    profile = assert(
      runtime.playerData and runtime.playerData.profile,
      "the menu composition requires the player profile"
    ),
    fieldMapLoader = assert(runtime.mapLoader, "the menu composition borrows the live field map loader"),
    cameraProfiles = runtime.cameraProfiles,
    versionId = runtime.versionId,
    cacheFs = cacheFs,
    derivedAssets = assert(runtime.derivedAssets, "the menu composition requires semantic asset access"),
    charmap = assert(
      runtime.fontDef and runtime.fontDef.charmap,
      "the menu composition requires the generated charmap"
    ),
    bagCursor = assert(runtime.bagCursor, "the menu composition requires the runtime bag cursor"),
    itemCatalog = assert(runtime.itemCatalog, "the menu composition requires the shared item catalog"),
    monCatalog = assert(runtime.monCatalog, "the menu composition requires the shared mon catalog"),
    bagManifest = BagCache.loadManifest(cacheFs),
    partyManifest = PartyCache.loadManifest(cacheFs),
    uiManifest = assert(runtime.uiManifest, "the menu composition requires the validated field-UI manifest"),
    heroGender = heroGender,
    measureDisplay = measureDisplay,
    contextSources = self:menuFieldSources(),
    worldPorts = worldPorts,
    fieldTravel = runtime.fieldTravel,
    overrides = runtime.presentationOverrides,
    prepareIcons = prepareMenuIcons,
    cancelIconPreparation = cancelMenuIconPreparation,
  })
end

-- The field world player facade over the live player and avatar: tile
-- reads from the player, avatar transitions from the avatar owner.
-- Mirrors the return-move acceptance shape; missing owners fail the
-- composition loudly instead of planning against dead ports.
---@return table<string, unknown>
function FieldMenuCompositionCoordinator:menuPlayerPort()
  local runtime = self.runtime
  assert(runtime.player, "the menu composition requires the live player")
  local avatar = assert(runtime.playerAvatar, "the menu composition requires the avatar transition owner")
  -- A map swap replaces the player: every call reads the live one so a
  -- field move that outlives its warp keeps driving the arriving avatar.
  local function live()
    return assert(runtime.player, "the menu composition requires the live player")
  end
  local function readPosition(_)
    local player = live()
    return { fieldX = player.fieldX, fieldZ = player.fieldZ, worldY = player.worldY }
  end
  local function readFacing(_)
    return live().facing
  end
  local function readPlayerAvatarMode(_)
    return avatar:durableState()
  end
  local function beginPlayerAction(_, action, advancement)
    return live():beginScriptedAction(action, advancement)
  end
  local function advancePlayerAction(_, progressTicks, durationTicks)
    return live():advanceScriptedAction(progressTicks, durationTicks)
  end
  local function commitPlayerAction(_)
    return live():commitScriptedAction()
  end
  local function cancelPlayerMovement(_)
    return live():cancelScriptedMovement()
  end
  local function playerMoving(_)
    return live():isScriptedMoving()
  end
  local function pausePlayerAnimation(_)
    return live():pauseTransitionAnimation()
  end
  local function resumePlayerAnimation(_)
    return live():resumeTransitionAnimation()
  end
  local function queuePlayerTransition(_, name)
    return avatar:queueTransition(name)
  end
  local function applyPlayerTransitions(_)
    return runtime:applyAvatarTransitions()
  end
  local function setSurfBobbing(_, active)
    return avatar:setSurfBobbing(active)
  end
  local function beginSurfMount(_, mountPosition)
    local before = avatar:currentSpriteId()
    avatar:beginSurfMount(mountPosition)
    local spriteId = avatar:currentSpriteId()
    if spriteId ~= before then
      assert(runtime.playerVisual, "Surf mount staging requires the live player visual"):setAvatar(spriteId)
    end
  end
  local function cancelSurfMount(_)
    local before = avatar:currentSpriteId()
    avatar:cancelSurfMount()
    local spriteId = avatar:currentSpriteId()
    if spriteId ~= before then
      assert(runtime.playerVisual, "Surf mount cleanup requires the live player visual"):setAvatar(spriteId)
    end
  end
  local function beginSurfDismount(_, mountPosition)
    local before = avatar:currentSpriteId()
    avatar:beginSurfDismount(mountPosition)
    local spriteId = avatar:currentSpriteId()
    if spriteId ~= before then
      assert(runtime.playerVisual, "Surf dismount requires the live player visual"):setAvatar(spriteId)
    end
  end
  local function cancelSurfDismount(_)
    local before = avatar:currentSpriteId()
    avatar:cancelSurfDismount()
    local spriteId = avatar:currentSpriteId()
    if spriteId ~= before then
      assert(runtime.playerVisual, "Surf dismount cleanup requires the live player visual"):setAvatar(spriteId)
    end
  end
  -- Rock Climb debris tracks the interpolated render position while the
  -- traverse motion is in flight, not the committed tile.
  local function renderPlayerPosition(_, out, alpha)
    return live():renderPositionInto(out, alpha)
  end
  return {
    position = readPosition,
    facing = readFacing,
    renderPositionInto = renderPlayerPosition,
    avatarMode = readPlayerAvatarMode,
    beginScriptedAction = beginPlayerAction,
    advanceScriptedAction = advancePlayerAction,
    commitScriptedAction = commitPlayerAction,
    cancelScriptedMovement = cancelPlayerMovement,
    isScriptedMoving = playerMoving,
    pauseTransitionAnimation = pausePlayerAnimation,
    resumeTransitionAnimation = resumePlayerAnimation,
    queueAvatarTransition = queuePlayerTransition,
    applyAvatarTransitions = applyPlayerTransitions,
    setSurfBobbing = setSurfBobbing,
    beginSurfMount = beginSurfMount,
    cancelSurfMount = cancelSurfMount,
    beginSurfDismount = beginSurfDismount,
    cancelSurfDismount = cancelSurfDismount,
  }
end

-- Live world reads for one eligibility check: badges, map identity and
-- generated policy, avatar mode, follower state, escort/costume/zone event
-- flags, and facing-tile facts resolved through the live collision and
-- actor owners.
---@return fun(): table<string, unknown>
function FieldMenuCompositionCoordinator:menuFieldSources()
  local runtime = self.runtime
  local function readSources()
    local profile = assert(runtime.playerData and runtime.playerData.profile, "field context needs the player profile")
    local runtimeMap = assert(runtime.runtimeMap, "field context needs the active map")
    local player = assert(runtime.player, "field context needs the live player")
    local fieldData = assert(runtimeMap.fieldData, "field context needs the compiled map record")
    local delta = assert(MENU_FACING_DELTAS[player.facing], "field context needs a cardinal facing")
    local toX, toZ = player.fieldX + delta.fieldX, player.fieldZ + delta.fieldZ
    local actors = assert(runtime.actors, "field context needs actors")
    local facingActor = nil
    for _, actor in ipairs(actors:actorsOf(runtimeMap.mapId)) do
      local at = actors:getPosition(actor.actorId)
      if at ~= nil and at.fieldX == toX and at.fieldZ == toZ then
        local event = actor.sourceEvent
        facingActor = {
          identity = actor.actorId,
          obstacleKind = event and event.obstacleKind or nil,
          mapSymbol = runtimeMap.mapSymbol,
          fieldX = toX,
          fieldZ = toZ,
        }
        break
      end
    end
    local localX, localZ = FieldCoordinates.fieldToLocal(runtimeMap, toX, toZ)
    local cell = runtimeMap.collision:getLocal(localX, localZ)
    local behavior = cell and cell.behavior or nil
    local playerX, playerZ = FieldCoordinates.fieldToLocal(runtimeMap, player.fieldX, player.fieldZ)
    local standingCell = runtimeMap.collision:getLocal(playerX, playerZ)
    local standing = standingCell and standingCell.behavior or nil
    local events = assert(runtime.eventState, "field context needs the event state")
    local flags = FieldScriptSymbols.flagsByName
    local avatar = assert(runtime.playerAvatar, "field context needs the avatar transition owner")
    local follower = runtime.followingMon
    return {
      badges = profile.badges,
      mapSymbol = runtimeMap.mapSymbol,
      mapId = runtimeMap.mapId,
      fieldUse = fieldData.fieldUse,
      weatherId = runtimeMap.effectiveWeatherId,
      avatarMode = avatar:status().durableState,
      localX = playerX,
      localZ = playerZ,
      facing = player.facing,
      humanFollower = events:isFlagSet(flags.FLAG_HAVE_FOLLOWER),
      followingMon = follower ~= nil and follower:isVisible() == true,
      rocketCostume = events:isFlagSet(flags.FLAG_SYS_ROCKET_COSTUME),
      safari = events:isFlagSet(flags.FLAG_SYS_SAFARI),
      palPark = events:isFlagSet(flags.FLAG_SYS_PAL_PARK),
      bikeLocked = player:isBikeLocked(),
      surfEdge = MetatileBehavior.canSurfOnto(standing, behavior, player.onBridge),
      facingWaterfall = behavior == MetatileBehavior.BEHAVIOR.WATERFALL,
      facingWhirlpool = behavior == MetatileBehavior.BEHAVIOR.WHIRLPOOL,
      climbTile = MetatileBehavior.isRockClimbInDirection(behavior, player.facing),
      headbuttTree = behavior == MetatileBehavior.BEHAVIOR.HEADBUTT,
      fishingWater = MetatileBehavior.canFishFrom(standing, behavior, player.onBridge),
      bikeHostileGround = MetatileBehavior.isBikeHostileGround(standing),
      facingActor = facingActor,
    }
  end
  return readSources
end

-- Composes the one follower-transition owner outside the boot closure
-- (which sits close to LuaJIT's per-function upvalue limit). The generated
-- definition loads through the ready cache path; the controller validates it
-- strictly, so a missing or malformed definition fails the boot loudly.
---@param cacheFs CacheFs
function FieldMenuCompositionCoordinator:composeFollowerTransition(cacheFs)
  local runtime = self.runtime
  local transitionEntry = assert(
    runtime.fieldEntranceIndicatorAsset.index.effects.follower_transition,
    "field-effect index is missing follower_transition"
  )
  local definition =
    assert(cacheFs:loadLua(transitionEntry.path), "field-effect definition is missing: follower_transition")
  runtime.followerTransitionDefinition = definition
  runtime.followingMonTransition = FollowingMonTransitionController.new({
    actors = runtime.actors,
    definition = definition,
    modelFactory = headlessTransitionFactory(),
  })
end

-- The production audio composition and the script audio service are
-- independent axes: the composition is constructed when no recording
-- script audio adapter is injected OR an audio-output host is explicitly
-- provided (a recording adapter then stays the script service while the
-- production renderer/output composition still exists). FieldAudio.compose
-- wires HGSS field policy over the NDS sound runtime, supplies the cry
-- boundary, and builds the LÖVE sink over the injected audio-output host
-- boundary (acceptance fakes it; production defaults to the love.audio +
-- love.sound namespaces, and a host with no audio module has no sink to
-- pump). The caller consumes only the composed service and sink; the
-- FieldAudioController owns the map music/soundplate field policy through
-- enterMap, resolving each map's music through the injected
-- fieldDataForMap lookup. The day/night source defaults to the wall-clock
-- IsNighttime predicate (hours 0-3 and 20-23, the bandForHour nite band);
-- tests and hosts inject a deterministic one.
---@param cacheFs unknown
---@param restoredAudio table<string, unknown>? the restored save's audio bucket, when resuming
---@param world table<string, unknown> the selected world catalog borrowed from the field map loader
---@return table<string, unknown> audioService the GameSound instance, or the injected recording adapter
function FieldMenuCompositionCoordinator:composeAudio(cacheFs, restoredAudio, world)
  local runtime = self.runtime
  assert(type(cacheFs) == "table" and type(cacheFs.loadLua) == "function", "field runtime cache reader required")
  ---@cast cacheFs CacheFs
  assert(type(world) == "table", "audio composition borrows the selected world catalog")
  local audioService = runtime.scriptHosts and runtime.scriptHosts.audio
  if audioService == nil or runtime.audioOutput ~= nil then
    local sample = {}
    local function defaultDayNight()
      return TimeOfDayProps.bandForHour(runtime.localClock:nowLocalInto(sample).hour) == "nite" and "night" or "day"
    end
    runtime.mapMusicDayNight = runtime.dayNight or defaultDayNight
    local function fieldPosition()
      return runtime.player.fieldX, runtime.player.fieldZ
    end
    local function readAvatarTraversal()
      return assert(runtime.playerAvatar, "traversal music needs the avatar owner"):durableState()
    end
    local function fieldDataForMap(mapIdOrSymbol)
      local mapId = mapIdOrSymbol
      if type(mapIdOrSymbol) == "string" then
        mapId = world.bySymbol and world.bySymbol[mapIdOrSymbol]
      end
      if mapId == nil then
        error("unknown map symbol " .. tostring(mapIdOrSymbol))
      end
      local mapData = cacheFs:loadLua(FieldMapDataCache.fieldPath(mapId))
      if mapData == nil then
        return nil
      end
      if type(mapData) ~= "table" then
        error("missing field data for map " .. tostring(mapIdOrSymbol) .. " (" .. tostring(mapId) .. ")")
      end
      if mapData.schema ~= FieldMapDataCache.FIELD_SCHEMA then
        error("field data schema mismatch for map " .. tostring(mapId))
      end
      if mapData.mapId ~= mapId then
        error("field data mapId mismatch for map " .. tostring(mapId))
      end
      return mapData
    end
    -- The sink starts in the selected save's channel mode before its first
    -- queueing; routes without player options (like Oak) stay stereo.
    local playerData = runtime.playerData
    local playerOptions = playerData ~= nil and playerData.options or nil
    local channelMode = (playerOptions ~= nil and playerOptions.soundMode) or "stereo"
    local audio = FieldAudio.compose({
      cacheFs = cacheFs,
      outputRate = AUDIO_SAMPLE_RATE,
      eventState = runtime.eventState,
      fieldPosition = fieldPosition,
      dayNight = runtime.mapMusicDayNight,
      fieldDataForMap = fieldDataForMap,
      traversal = readAvatarTraversal,
      outputHost = runtime.audioOutput,
      channelMode = channelMode,
      -- The presented field shares its preparation queue and its resident
      -- source boundary with the scene, image, message and collision owners;
      -- headless runtimes borrow neither.
      assetPreparation = runtime.assetPreparation,
      acquireSource = runtime.acquireSource,
    })
    -- The composition itself owns the sink and the teardown of every voice and
    -- active sample record, so the runtime keeps it beside the service.
    runtime.audioComposition = audio
    runtime.audio = audio.service
    runtime.audioSink = audio.sink
    if audioService == nil then
      audioService = runtime.audio
    end
    -- Initialize the FieldAudioController with the current map.
    -- Fresh boot: no override. Resume: restore the persisted override.
    runtime.audio:enterMap(runtime.runtimeMap, {
      play = true,
      restoredMusicOverride = restoredAudio and restoredAudio.fieldMusicOverride or nil,
    })
  end
  assert(audioService ~= nil, "field runtime audio composition must produce a service")
  return audioService
end

---@class FieldModalHostCallbacks root-owned operations borrowed during modal construction
---@field buildAudio fun(cacheFs: table<string, unknown>, restoredAudio: table<string, unknown>?): table<string, unknown>
---@field menuFactory fun(rememberedActionId: string?): table<string, unknown>?
---@field fieldAction fun(actionId: string, request?: table<string, unknown>)

-- The menu and choice presentation hosts share the field text measurement
-- and viewport topology; the choice anchor reads the live runtime so draw
-- and pointer mapping resolve one geometry.
---@param runtime FieldRuntime
---@param boot table<string, unknown>
local function composeMenuHosts(runtime, boot)
  local function menuPresentationContext()
    return runtime:menuPresentationContext()
  end
  runtime.menuHost = FieldMenuHost.new({
    width = runtime.viewportWidth,
    height = runtime.viewportHeight,
    input = runtime.input,
    screenTopology = runtime.screenTopology,
    measureText = FieldDialogueTheme.measureText(boot.fontDef),
    presentation = menuPresentationContext,
  })
  local function yesNoPresentationContext()
    return runtime:yesNoPresentationContext()
  end
  runtime.yesNoHost = FieldYesNoHost.new({
    width = runtime.viewportWidth,
    height = runtime.viewportHeight,
    input = runtime.input,
    screenTopology = runtime.screenTopology,
    measureText = FieldDialogueTheme.measureText(boot.fontDef),
    presentation = yesNoPresentationContext,
  })
end

-- The shared paginated dialogue layout behind the dialogue and signpost
-- controllers. Modal dialogue is pure and fixed-tick; presentation later
-- owns the atlas and drawing.
---@param boot table<string, unknown>
local function composeDialogueLayout(boot)
  local fontMetrics = FieldDialogueTheme.fontMetrics(boot.fontDef)
  local font3Metrics = nil
  local function formatLayout(formatted, fontId)
    local metrics = fontMetrics
    if fontId == 3 then
      -- The MsgFont3 print paginates with the selected font's own
      -- advances and line height, loaded once per composition.
      if font3Metrics == nil then
        font3Metrics = FieldDialogueTheme.fontMetrics(FieldFontLoader.load(boot.cacheFs, 3))
      end
      metrics = font3Metrics
    elseif fontId ~= nil and fontId ~= 0 then
      error("no composed dialogue layout metrics for source font " .. tostring(fontId), 0)
    end
    return DialogueLayout.layout(
      formatted.tokens,
      metrics,
      { width = FieldDialogueTheme.textWidth, maxLines = FieldDialogueTheme.maxLines }
    )
  end
  boot.layoutMessage = formatLayout
end

-- The fixed-tick dialogue and signpost controllers over the shared layout.
-- Both controllers paginate the same dialogue layout: the signpost window
-- presents one page at a time and advances on A/B, so multi-page trainer
-- tips survive the title screen instead of dismissing on the first
-- confirmation. The text-speed cadence is captured from
-- the player options at construction, so an open request never queries
-- options afterwards.
---@param runtime FieldRuntime
---@param boot table<string, unknown>
local function composeDialogueHosts(runtime, boot)
  local function signpostLayout(formatted)
    return boot.layoutMessage(formatted)
  end
  runtime.dialogue = FieldDialogueController.new({
    layout = boot.layoutMessage,
    policy = TextSpeedPolicy.forSpeed(runtime.playerData.options.textSpeed),
    audio = boot.audioService,
    continueCursor = boot.uiManifest.dialogueFrames.continueCursor,
  })
  runtime.signpost = FieldSignpostController.new({
    layout = signpostLayout,
    policy = TextSpeedPolicy.forSpeed(runtime.playerData.options.textSpeed),
  })
end

-- The auxiliary choice state beside the modal hosts.
---@param runtime FieldRuntime
---@param boot table<string, unknown>
local function composeAuxiliaryHosts(runtime, boot)
  runtime.auxiliaryFieldUi = boot.loadedGame and AuxiliaryFieldUi.restore(boot.loadedGame.auxiliaryUi)
    or AuxiliaryFieldUi.new()
  runtime.contextChoiceProvider = ContextChoiceProvider.new()
end

-- The initial display measurement and the starter/naming surfaces built
-- over it. The runtime measures from the boot topology so pointer input
-- works before any resize; the script-owned starter host borrows the same
-- record. The hand-editable default roster provider and the modal choice
-- surface travel to the blocking starter task through scheduler services.
---@param runtime FieldRuntime
---@param boot table<string, unknown>
local function composeStarterHosts(runtime, boot)
  runtime.presentationDisplay = runtime.displayContext:measure(runtime.viewportWidth, runtime.viewportHeight)
  runtime.starterProvider = require("game.hgss.src.starters.VanillaStarterProvider")
  local starterOverrides = runtime.presentationOverrides ~= nil and runtime.presentationOverrides.starter_choice or nil
  local function starterMeasureDisplay()
    return runtime.presentationDisplay
  end
  runtime.starterChoice = require("game.hgss.src.starters.StarterChoiceState").new({
    catalog = runtime.monCatalog,
    cacheFs = boot.cacheFs,
    frameIndex = runtime.playerData.options.textFrame,
    measureDisplay = starterMeasureDisplay,
    overrides = starterOverrides,
  })
  local namingOverrides = runtime.presentationOverrides ~= nil and runtime.presentationOverrides.naming_screen or nil
  local function playNamingEffect(sequence)
    boot.audioService:play(sequence)
  end
  runtime.monNaming = require("game.hgss.src.field.MonNamingState").new({
    charmap = boot.fontDef.charmap,
    measureDisplay = starterMeasureDisplay,
    overrides = namingOverrides,
    effect = playNamingEffect,
  })
end

-- The runtime menu input snapshots for modal dispatch.
---@param runtime FieldRuntime
local function composeModalKeys(runtime)
  runtime.actionKeys = HgssInputBindings.actionKeys()
  runtime.cancelKeys = HgssInputBindings.cancelKeys()
  runtime.menuKeys = HgssInputBindings.menuKeys()
end

-- The one application modal owner over the destination catalogue. The menu
-- factory and field-action handoff stay root-owned callbacks; the effect
-- boundary plays through the composed audio service.
---@param runtime FieldRuntime
---@param descriptors { id: string, factory: fun(...): table<string, unknown> }[]
---@param callbacks FieldModalHostCallbacks
local function composeApplicationHost(runtime, descriptors, callbacks)
  local function playSequence(sequence)
    if runtime.audio then
      runtime.audio:play(sequence)
    end
  end
  runtime.applications = FieldApplicationRegistry.new(descriptors)
  runtime.applicationHost = FieldApplicationHost.new({
    registry = runtime.applications,
    menuFactory = callbacks.menuFactory,
    input = runtime.input,
    fieldAction = callbacks.fieldAction,
    effect = playSequence,
  })
end

-- Builds the coherent modal-host block beside the menu composition it
-- serves: menu/choice hosts, shared dialogue layout, fixed-tick dialogue
-- and signpost controllers, auxiliary choice state, starter/naming
-- surfaces, menu input keys, and the one application modal owner. Each
-- host publishes to the runtime's existing fields in the boot order, so a
-- later constructor failure leaves every acquired host reachable by the
-- shared teardown; boot.layoutMessage and boot.audioService carry the
-- shared products onward. The audio build runs at its boot position
-- through the root callback.
---@param boot table<string, unknown>
---@param callbacks FieldModalHostCallbacks
function FieldMenuCompositionCoordinator:composeModalHosts(boot, callbacks)
  local runtime = self.runtime
  composeMenuHosts(runtime, boot)
  composeDialogueLayout(boot)
  boot.audioService = callbacks.buildAudio(boot.cacheFs, boot.restoredAudio)
  composeDialogueHosts(runtime, boot)
  composeAuxiliaryHosts(runtime, boot)
  composeStarterHosts(runtime, boot)
  composeModalKeys(runtime)
  composeApplicationHost(runtime, self:applicationDescriptors(), callbacks)
end

-- Whether the signpost still owns an unfinished typed print: a presented
-- window or a live printer keeps its cadence, while a finished or absent
-- print leaves the defaults free.
---@param signpost table<string, unknown> FieldSignpostController-shaped
---@return boolean
local function signpostHoldsPrint(signpost)
  if signpost:isModal() then
    return true
  end
  local status = signpost:status()
  return status.totalGlyphs > 0 and not status.printDone
end

-- Prepares one validated player-options application against the live
-- composition. Validation runs once here; preparation never mutates. The
-- returned per-attempt record carries a one-use application and an
-- idempotent restoration over the six fields and the affected live
-- consumers. Abandoning the record changes nothing. No filesystem,
-- audio-host, GPU, or field rebuild work occurs anywhere on this path.
---@param values table<string, unknown> the candidate gameplay options
---@return { apply: fun(), rollback: fun() }? transaction the one-attempt application and restoration, nil on rejection
---@return Errors.Error? the typed failure when invalid or an owner is busy
function FieldMenuCompositionCoordinator:preparePlayerOptions(values)
  local runtime = self.runtime
  local playerData = assert(runtime.playerData, "player options adoption requires the live player data")
  local options = assert(playerData.options, "player options adoption requires the live options table")
  local context = assert(runtime.playerDataContext, "player options adoption requires the generated validation context")
  local canonical, invalid = PlayerData.validateOptions(values, context)
  if canonical == nil then
    return nil, invalid
  end
  local dialogue = runtime.dialogue
  local signpost = runtime.signpost
  local scripts = runtime.scripts
  local dialogueHost = scripts ~= nil and scripts.dialogueHost or nil
  local starter = runtime.starterChoice
  local sink = runtime.audioSink
  local function busyOwner()
    if dialogue ~= nil and dialogue:isModal() then
      return "dialogue"
    end
    if signpost ~= nil and signpostHoldsPrint(signpost) then
      return "signpost"
    end
    if dialogueHost ~= nil and (dialogueHost:isOpen() or dialogueHost:yesNoPresentation() ~= nil) then
      return "script dialogue"
    end
    if starter ~= nil and starter:isActive() then
      return "starter choice"
    end
    return nil
  end
  local owner = busyOwner()
  if owner ~= nil then
    return nil,
      Errors.new(
        FieldErrors.PLAYER_DATA_INVALID,
        "player options stay unchanged while " .. owner .. " owns the field",
        { owner = owner }
      )
  end
  -- The exact raw saved slots (absent newer keys stay nil) beside the
  -- canonical effective baseline the live consumers currently follow.
  local rawOld = {
    textSpeed = options.textSpeed,
    textFrame = options.textFrame,
    battleStyle = options.battleStyle,
    battleScene = options.battleScene,
    soundMode = options.soundMode,
    battleSpeed = options.battleSpeed,
  }
  local effectiveOld = assert(
    PlayerData.validateOptions(options, context),
    "player options adoption requires valid live options for restoration"
  )
  local oldPolicy = TextSpeedPolicy.forSpeed(effectiveOld.textSpeed)
  local oldFrame = effectiveOld.textFrame
  local oldChannel = effectiveOld.soundMode
  local applied = false
  local restored = false
  local function apply()
    assert(not applied, "a prepared player-options application applies exactly once")
    applied = true
    assert(
      runtime.playerData == playerData and playerData.options == options,
      "a prepared player-options application ends with its runtime identity"
    )
    assert(busyOwner() == nil, "player options apply only while every affected owner stays idle")
    local policy = TextSpeedPolicy.forSpeed(canonical.textSpeed)
    if dialogue ~= nil then
      dialogue:setPolicy(policy)
    end
    if signpost ~= nil then
      signpost:setPolicy(policy)
    end
    if dialogueHost ~= nil then
      dialogueHost:setFrameIndex(canonical.textFrame)
    end
    if starter ~= nil then
      starter:setFrameIndex(canonical.textFrame)
    end
    -- The confirmed channel mode reaches the live sink through this same
    -- closure: the scalar-only update performs no IO and never restarts
    -- playback. The headless no-sink path stays valid.
    if sink ~= nil then
      sink:setChannelMode(canonical.soundMode)
    end
    options.textSpeed = canonical.textSpeed
    options.textFrame = canonical.textFrame
    options.battleStyle = canonical.battleStyle
    options.battleScene = canonical.battleScene
    options.soundMode = canonical.soundMode
    options.battleSpeed = canonical.battleSpeed
  end
  local function rollback()
    if not applied or restored then
      return
    end
    restored = true
    local failures = {}
    local function attempt(label, fn)
      local ok, err = pcall(fn)
      if not ok then
        failures[#failures + 1] = label .. ": " .. tostring(err)
      end
    end
    if dialogue ~= nil then
      attempt("dialogue policy", function()
        dialogue:setPolicy(oldPolicy)
      end)
    end
    if signpost ~= nil then
      attempt("signpost policy", function()
        signpost:setPolicy(oldPolicy)
      end)
    end
    if dialogueHost ~= nil then
      attempt("script frame", function()
        dialogueHost:setFrameIndex(oldFrame)
      end)
    end
    if starter ~= nil then
      attempt("starter frame", function()
        starter:setFrameIndex(oldFrame)
      end)
    end
    if sink ~= nil then
      attempt("channel mode", function()
        sink:setChannelMode(oldChannel)
      end)
    end
    attempt("saved options", function()
      assert(
        runtime.playerData == playerData and playerData.options == options,
        "the live player record changed during the attempt"
      )
      options.textSpeed = rawOld.textSpeed
      options.textFrame = rawOld.textFrame
      options.battleStyle = rawOld.battleStyle
      options.battleScene = rawOld.battleScene
      options.soundMode = rawOld.soundMode
      options.battleSpeed = rawOld.battleSpeed
    end)
    if #failures > 0 then
      error("player options restoration failed: " .. table.concat(failures, "; "), 0)
    end
  end
  return { apply = apply, rollback = rollback }
end

-- Releases the dialogue, signpost, and application modal hosts in the boot
-- order and clears their runtime fields. Later-lifetime hosts and reference
-- clearing stay with the root teardown boundary.
function FieldMenuCompositionCoordinator:releaseModalHosts()
  local runtime = self.runtime
  if runtime.dialogue then
    runtime.dialogue:dispose()
  end
  runtime.dialogue = nil
  if runtime.signpost then
    runtime.signpost:dispose()
  end
  runtime.signpost = nil
  -- The application host disposes its active controller exactly once and
  -- releases the modal input lifetime.
  if runtime.applicationHost then
    runtime.applicationHost:dispose()
  end
  runtime.applicationHost = nil
end

return FieldMenuCompositionCoordinator
