-- Concrete production composition root for the Pokemon menu feature:
-- PartyActions over the live mon/Bag services, the single field-move
-- runtime and world over the live owners, and Bag/Party flow factories
-- with current assets and display facts. Borrows services, manifests,
-- catalogs, and ports; owns only the field runtime/world pair it builds.
-- Disposal cancels owned field work exactly once and never releases
-- borrowed collaborators. Game-side leaf: never imports producer code.

local AlphRules = require("libs.hgss.src.field.AlphRules")
local PartyActions = require("libs.hgss.src.field.PartyActions")
local FieldMoveRuntime = require("libs.hgss.src.field.FieldMoveRuntime")
local FieldMovePolicy = require("libs.hgss.src.field.FieldMovePolicy")
local FieldMoveContext = require("game.hgss.src.field.FieldMoveContext")
local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local FieldMoveWorld = require("game.hgss.src.field.FieldMoveWorld")
local PartyMenuFlow = require("game.hgss.src.field.PartyMenuFlow")
local BagCursor = require("libs.hgss.src.items.BagCursor")
local BagScreenState = require("game.hgss.src.field.BagScreenState")
local MailActions = require("libs.hgss.src.field.MailActions")
local MailboxScreenState = require("game.hgss.src.pc.MailboxScreenState")
local PartyScreenState = require("game.hgss.src.field.PartyScreenState")
local StorageScreenState = require("game.hgss.src.pc.StorageScreenState")
local PhotoAlbumScreenState = require("game.hgss.src.pc.PhotoAlbumScreenState")
local PhotoScene = require("game.hgss.src.pc.PhotoScene")
local SummaryScreenState = require("game.hgss.src.field.SummaryScreenState")
local BoxNamingState = require("game.hgss.src.pc.BoxNamingState")
local MapAssetCache = require("libs.assets.src.MapAssetCache")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")

---@class PartyMenuComposition
---@field partyActions table<string, unknown> borrowed action coordinator
---@field mailActions table<string, unknown> borrowed action coordinator
---@field fieldMoves table<string, unknown> owned field-move runtime
---@field fieldTravel table<string, unknown>? borrowed travel owner
---@field makeBagFlow fun(): table<string, unknown>
---@field makePartyFlow fun(): table<string, unknown>
---@field makeMailboxChild fun(): table<string, unknown>
---@field makeStorageChild fun(mode: integer): table<string, unknown>
---@field makePhotoAlbumChild fun(): table<string, unknown>
---@field makeApricornBox (fun(mode: string): table<string, unknown>)? shared browse/Kurt Box factory
---@field makeUnownReport (fun(): table<string, unknown>)? shared Report child factory
---@field makeBerryPots (fun(): table<string, unknown>)? shared planter child factory
---@field pcManifest table<string, unknown> validated PC manifest borrowed by leaf owners
---@field mailboxCount fun(): integer
---@field dispose fun()
local PartyMenuComposition = {}

---@class PartyMenuCompositionDependencies
---@field mons table<string, unknown> live mon service (borrowed)
---@field bag table<string, unknown> live Bag service (borrowed)
---@field bagCursor table<string, unknown> runtime Bag cursor (borrowed)
---@field itemCatalog table<string, unknown> shared item catalog (borrowed)
---@field monCatalog table<string, unknown> shared mon catalog (borrowed)
---@field bagManifest table<string, unknown> generated Bag manifest (borrowed)
---@field partyManifest table<string, unknown> generated Party manifest (borrowed)
---@field uiManifest table<string, unknown> validated field-UI manifest (borrowed)
---@field mailbox table<string, unknown> persistent Mailbox (borrowed)
---@field photoAlbum table<string, unknown> persistent PhotoAlbum (borrowed)
---@field pcManifest table<string, unknown> validated PC manifest (borrowed)
---@field profile table<string, unknown> live player profile (borrowed)
---@field fieldMapLoader table<string, unknown>? borrowed live field map loader behind Photo Album viewers
---@field cameraProfiles table<string, unknown>? destination camera profile catalog behind Photo Album viewers
---@field versionId string selected game version
---@field cacheFs table<string, unknown>? selected version cache reader
---@field derivedAssets table<string, function> semantic asset host
---@field easyChatCatalog table<string, unknown> the shared word catalog behind Mail composition
---@field openEasyChat fun(request: table<string, unknown>): table<string, unknown> the shared sentence editor opener
---@field prepareMail fun(status: table<string, unknown>): boolean, string? the late-bound Mail preparation
---@field monLanguage string the semantic language key behind fresh Mail authors
---@field gameStats table<string, unknown> the shared stats owner behind written-Mail counts
---@field charmap table<string, unknown> generated HGSS character map
---@field heroGender string "male" or "female"
---@field measureDisplay fun(): table<string, unknown> current display facts
---@field prepareIcons fun(iconKeys: string[]): boolean, string? presented icon preparation (borrowed binding)
---@field cancelIconPreparation fun() presented preparation release (borrowed binding)
---@field contextSources fun(): table<string, unknown> live world reads per check
---@field worldPorts table<string, unknown> field world ports (borrowed owners)
---@field fieldTravel table<string, unknown>? durable travel owner (borrowed)
---@field overrides table<string, unknown>? per-case application overrides
---@field effect (fun(sequence: string))? the production semantic sound boundary for bag children
---@field playCry (fun(species: integer, pattern: integer, form: integer))? the production cry boundary for summary children
---@field isCryFinished (fun(): boolean)? the production cry completion boundary for field moves
---@field beginSurfMusic (fun())? starts retail Surf BGM before its performer prelude
---@field cancelSurfMusic (fun())? restores field music when a staged Surf task aborts
---@field commitSurfMusic (fun())? commits the staged Surf BGM transition
---@field processSoundplate (fun())? applies the current map's soundplate
---@field textPolicyForOpen fun(): table<string, unknown> the live player text-speed cadence per opened child
---@field textPolicy nil removed boot-time snapshot; cadence now resolves per open through textPolicyForOpen
---@field summaryManifest table<string, unknown>? the borrowed summary family for summary children
---@field summaryContext fun(): table<string, unknown>? the explicit summary display context per refresh
---@field dexMode ("regional"|"national"|fun(): string)? the dex numbering the info panel prints; a provider observes unlocks after composition
---@field readSummaryNavigation fun(): table<string, unknown>? the read-only summary navigation sample
---@field acquireSummaryPreparation fun(): table<string, unknown>? the per-open summary lease factory
---@field makeApricornBox (fun(mode: string): table<string, unknown>)? the shared Box child factory
---@field makeUnownReport (fun(): table<string, unknown>)? the shared Report child factory
---@field makeBerryPots (fun(): table<string, unknown>)? the shared planter child factory
---@field evolutionWorld fun(): table<string, unknown>? the sampled clock and map facts behind evolution checks
---@field makeEvolutionScene fun(request: table<string, unknown>): table<string, unknown> the field evolution scene factory

-- The menu flow's field-check port: capture the current world facts on
-- every call, then answer the source eligibility decision for a field move
-- or a field-use key item. Fresh reads
-- per call keep badge, map, and tile changes visible without caching.
local function checkFieldMove(contextSources, request)
  assert(type(request) == "table", "field checks need a request record")
  local context = FieldMoveContext.capture(assert(contextSources, "field checks need live sources")())
  if request.item == "WATER_STONE" then
    -- The Water Stone is an evolution stone everywhere except the exact
    -- Alph chamber spot, where its use opens the secret room instead.
    local reaction = AlphRules.hiddenReaction(
      context.mapSymbol --[[@as string]],
      context.localX --[[@as integer]],
      context.localZ --[[@as integer]],
      context.facing --[[@as string]],
      "water_stone"
    )
    return { kind = reaction ~= nil and "ok" or "not_here" }
  end
  if request.item ~= nil then
    return FieldMovePolicy.checkKeyItem(request.item, context)
  end
  local move = assert(request.move, "field checks need a move key")
  assert(type(move) == "string" and move ~= "", "field checks need a move key")
  if move == "escape_rope" then
    return FieldMovePolicy.checkEscapeRope(context)
  end
  return FieldMovePolicy.check(move, context)
end

-- Cited spawn landings read through the version cache: unknown keys
-- resolve to nil so planning refuses loudly, and a missing index fails
-- loudly instead of warping somewhere convenient.
local function spawnResolver(cacheFs)
  -- One landing resolver for both cited namespaces: spawn keys name the
  -- source arrival records a return move targets, and flypoint keys name the
  -- retail fly destinations a confirmed Fly choice targets. A key outside
  -- both answers nil so planning refuses loudly.
  local function destinationFor(_, spawnKey)
    local spawn = FieldMapDataCache.spawnDestination(cacheFs, spawnKey)
    if spawn ~= nil then
      return spawn
    end
    return FieldMapDataCache.flypointDestination(cacheFs, spawnKey)
  end
  local function specialFor(_, spawnKey)
    return FieldMapDataCache.specialSpawnDestination(cacheFs, spawnKey)
  end
  return {
    destinationFor = destinationFor,
    specialFor = specialFor,
  }
end

---@param deps PartyMenuCompositionDependencies
---@return PartyMenuComposition
function PartyMenuComposition.create(deps)
  assert(type(deps) == "table", "the menu composition requires its collaborators")
  local mons = assert(deps.mons, "the menu composition borrows the live mon service")
  local bag = assert(deps.bag, "the menu composition borrows the live bag service")
  local bagCursor = assert(deps.bagCursor, "the menu composition borrows the runtime bag cursor")
  local itemCatalog = assert(deps.itemCatalog, "the menu composition borrows the shared item catalog")
  local monCatalog = assert(deps.monCatalog, "the menu composition borrows the shared mon catalog")
  local bagManifest = assert(deps.bagManifest, "the menu composition borrows the generated bag manifest")
  local partyManifest = assert(deps.partyManifest, "the menu composition borrows the generated party manifest")
  local uiManifest = assert(deps.uiManifest, "the menu composition borrows the validated field-UI manifest")
  local mailbox = assert(deps.mailbox, "the menu composition borrows the persistent Mailbox")
  local photoAlbum = assert(deps.photoAlbum, "the menu composition borrows the persistent Photo Album")
  local pcManifest = assert(deps.pcManifest, "the menu composition borrows the compiled PC manifest")
  local profile = assert(deps.profile, "the menu composition borrows the live player profile")
  local fieldMapLoader = deps.fieldMapLoader
  local cameraProfiles = deps.cameraProfiles
  if fieldMapLoader ~= nil then
    assert(
      type(fieldMapLoader.requestLocation) == "function" and type(fieldMapLoader.beginLoad) == "function",
      "the menu composition borrows a live field map loader"
    )
  end
  local versionId = assert(deps.versionId, "the menu composition requires the selected game version")
  local cacheFs = assert(deps.cacheFs, "the menu composition requires the selected version cache")
  local derivedAssets = assert(deps.derivedAssets, "the menu composition requires semantic asset access")
  local charmap = assert(deps.charmap, "the menu composition requires the generated character map")
  assert(deps.heroGender == "male" or deps.heroGender == "female", "the menu composition needs the hero gender")
  local measureDisplay = assert(deps.measureDisplay, "the menu composition needs the display facts")
  assert(type(measureDisplay) == "function", "the menu composition needs the display facts")
  local prepareIcons = assert(deps.prepareIcons, "the menu composition needs its icon preparation")
  assert(type(prepareIcons) == "function", "the menu composition needs its icon preparation")
  local cancelIconPreparation = assert(deps.cancelIconPreparation, "the menu composition needs its preparation release")
  assert(type(cancelIconPreparation) == "function", "the menu composition needs its preparation release")
  local contextSources = assert(deps.contextSources, "the menu composition needs live world reads")
  assert(type(contextSources) == "function", "the menu composition needs live world reads")
  local worldPorts = assert(deps.worldPorts, "the menu composition needs the field world ports")
  assert(type(worldPorts) == "table", "the menu composition needs the field world ports")
  local overrides = deps.overrides
  assert(deps.effect == nil or type(deps.effect) == "function", "the menu composition carries an effect function")
  assert(deps.playCry == nil or type(deps.playCry) == "function", "the menu composition carries a cry function")
  -- The text cadence resolves per opened child through this callback, so a
  -- confirmed option lands on the next child without rebuilding the
  -- composition. No boot-time snapshot is kept here.
  local textPolicyForOpen = assert(deps.textPolicyForOpen, "the menu composition resolves its text policy per open")
  assert(type(textPolicyForOpen) == "function", "the menu composition resolves its text policy per open")
  assert(deps.textPolicy == nil, "the boot-time text policy snapshot moved to textPolicyForOpen")
  assert(type(deps.evolutionWorld) == "function", "the menu composition samples the evolution world facts")
  assert(type(deps.makeEvolutionScene) == "function", "the menu composition borrows the evolution scene factory")
  if deps.summaryManifest ~= nil then
    assert(type(deps.summaryManifest) == "table", "the menu composition borrows the summary family")
  end
  if deps.summaryContext ~= nil then
    assert(type(deps.summaryContext) == "function", "the menu composition carries its summary context")
  end
  if deps.readSummaryNavigation ~= nil then
    assert(type(deps.readSummaryNavigation) == "function", "the menu composition carries its summary navigation sample")
  end
  if deps.acquireSummaryPreparation ~= nil then
    assert(type(deps.acquireSummaryPreparation) == "function", "the menu composition carries its summary lease factory")
  end
  if deps.makeApricornBox ~= nil then
    assert(type(deps.makeApricornBox) == "function", "the menu composition carries its Apricorn Box factory")
  end
  if deps.makeUnownReport ~= nil then
    assert(type(deps.makeUnownReport) == "function", "the menu composition carries its Unown Report factory")
  end
  if deps.makeBerryPots ~= nil then
    assert(type(deps.makeBerryPots) == "function", "the menu composition carries its Berry Pots factory")
  end

  -- Fresh Mail composition borrows the shared word catalog, the C02
  -- open callback, the late-bound Mail preparation, the current
  -- language key, and the shared stats owner. Missing collaborators
  -- fail construction, never a silent optional branch.
  local easyChatCatalog = assert(deps.easyChatCatalog, "the menu composition borrows the shared word catalog")
  assert(
    type(easyChatCatalog.template) == "function" and type(easyChatCatalog.messageStatus) == "function",
    "the menu composition needs the shared word catalog"
  )
  local openEasyChat = assert(deps.openEasyChat, "the menu composition borrows the shared editor opener")
  assert(type(openEasyChat) == "function", "the shared editor opens through its factory")
  local prepareMail = assert(deps.prepareMail, "the menu composition borrows the Mail preparation")
  assert(type(prepareMail) == "function", "Mail preparation resolves per update")
  local monLanguage = assert(deps.monLanguage, "the menu composition needs the current language key")
  assert(type(monLanguage) == "string", "the menu composition needs the current language key")
  local gameStats = assert(deps.gameStats, "the menu composition borrows the shared stats owner")
  assert(type(gameStats.prepareChanges) == "function", "the menu composition needs stats preparation")
  local partyActions = PartyActions.new({ mons = mons, bag = bag })
  local mailActions = MailActions.new({
    mons = mons,
    mailbox = mailbox,
    bag = bag,
    manifest = pcManifest,
    catalog = easyChatCatalog,
    gameStats = gameStats,
  })
  local HgssMonServiceOwner = require("libs.hgss.src.mons.HgssMonService")
  local MonCacheOwner = require("libs.assets.src.MonCache")
  -- One local fresh-letter factory for the Bag/Party flow and the
  -- Mailbox child: verifies the captured revisions, snapshots the
  -- current author and the recipient plus next-two icon selectors, and
  -- constructs one composer over an all-false draft. Custody stays with
  -- the caller's MailActions submission; the factory mutates nothing.
  local function makeMailComposer(request)
    assert(type(request) == "table", "fresh composition carries its request")
    local targetSlot = assert(request.targetSlot, "fresh composition names its recipient slot")
    local itemKey = assert(request.itemKey, "fresh composition carries its stationery")
    if request.partyRevision ~= mons:partyRevision() then
      error("fresh composition requires the current party revision", 0)
    end
    if request.bagRevision ~= bag:revision() then
      error("fresh composition requires the current bag revision", 0)
    end
    local compositionProfile = assert(profile, "fresh composition reads the live profile")
    local languageId =
      assert(HgssMonServiceOwner.LANGUAGES[monLanguage], "fresh composition resolves the current language identity")
    local gameId = assert(HgssMonServiceOwner.GAMES[versionId], "fresh composition resolves the current game identity")
    local stationeryType = nil
    for candidate = 0, 11 do
      if pcManifest.mail.stationery[candidate] ~= nil and pcManifest.mail.stationery[candidate].itemKey == itemKey then
        stationeryType = candidate
      end
    end
    assert(stationeryType ~= nil, "fresh composition resolves its stationery type")
    local icons = {}
    for offset = 0, 2 do
      local slot = targetSlot + offset
      if slot >= mons:partyCount() then
        icons[offset + 1] = false
      else
        local subject = mons:partyMon(slot)
        if subject.isEgg then
          icons[offset + 1] = MonCacheOwner.iconSelector(subject.species, subject.form, true)
        else
          icons[offset + 1] = monCatalog:iconSelection(subject)
        end
      end
    end
    local letter = {
      schema = require("libs.mons.src.gen4.Mail").SCHEMA,
      type = stationeryType,
      author = {
        trainerId = compositionProfile.trainerId,
        name = compositionProfile.name,
        gender = compositionProfile.gender,
        language = languageId,
        game = gameId,
      },
      icons = icons,
      lines = { false, false, false },
    }
    local audio = deps.effect ~= nil and { play = deps.effect } or nil
    return require("game.hgss.src.pc.MailComposeState").new({
      letter = letter,
      catalog = easyChatCatalog,
      openEasyChat = openEasyChat,
      prepare = prepareMail,
      manifest = pcManifest,
      measureDisplay = measureDisplay,
      audio = audio,
      inputMode = request.inputMode or "buttons",
      readNavigation = deps.readSummaryNavigation,
    })
  end
  local ports = {}
  for key, port in pairs(worldPorts) do
    ports[key] = port
  end
  if deps.cacheFs ~= nil then
    ports.spawns = spawnResolver(deps.cacheFs)
  end
  local effect = deps.effect
  if
    effect ~= nil
    or deps.beginSurfMusic ~= nil
    or deps.commitSurfMusic ~= nil
    or deps.cancelSurfMusic ~= nil
    or deps.processSoundplate ~= nil
  then
    -- Field moves share the field audio owner for sound effects and the
    -- source Surf BGM transition.
    local audioPort = {}
    if effect ~= nil then
      local function playFieldMoveEffect(_, sequence)
        effect(sequence)
      end
      audioPort.play = playFieldMoveEffect
    end
    if deps.beginSurfMusic ~= nil then
      function audioPort:beginSurfMusic()
        deps.beginSurfMusic()
      end
    end
    if deps.cancelSurfMusic ~= nil then
      function audioPort:cancelSurfMusic()
        deps.cancelSurfMusic()
      end
    end
    if deps.commitSurfMusic ~= nil then
      function audioPort:commitSurfMusic()
        deps.commitSurfMusic()
      end
    end
    if deps.processSoundplate ~= nil then
      function audioPort:processSoundplate()
        deps.processSoundplate()
      end
    end
    ports.audio = audioPort
  end
  local function partyKnowsMove(_, move)
    return mons:partySlotWithMove(move) ~= nil
  end
  local function partyLeadSlot(_)
    return mons:leadAliveSlot()
  end
  local function partySlotWithMove(_, move)
    return mons:partySlotWithMove(move)
  end
  local function cheerFollower(_, typeKey)
    mons:cheerFollowerOfType(typeKey)
  end
  local function leadHasType(_, typeKey)
    local slot = mons:leadAliveSlot()
    return slot ~= nil and mons:partyMonHasType(slot, typeKey)
  end
  ports.party = {
    knowsMove = partyKnowsMove,
    leadSlot = partyLeadSlot,
    slotWithMove = partySlotWithMove,
    cheerFollower = cheerFollower,
    leadHasType = leadHasType,
  }
  if deps.playCry ~= nil then
    assert(type(deps.isCryFinished) == "function", "field move cries need their completion boundary")
    -- Field moves cry the departing lead: the catalog's native species id
    -- and the mon's form, default pattern, then wait for the voice to end.
    local function startFieldCry(_, slot)
      local mon = assert(mons:partyMon(slot), "field move cries need their party mon")
      local facts = assert(monCatalog:species(mon.species), "field move cries need a cataloged species")
      deps.playCry(facts.nativeId, 0, assert(mon.form, "party mons carry their form"))
    end
    local function fieldCryDone(_)
      return deps.isCryFinished()
    end
    ports.cry = { start = startFieldCry, done = fieldCryDone }
  end
  local world = FieldMoveWorld.new(ports)
  local fieldMoves = FieldMoveRuntime.new({
    policy = FieldMovePolicy,
    world = world,
  })

  local assets = {
    bagManifest = bagManifest,
    partyManifest = partyManifest,
    summaryManifest = deps.summaryManifest,
    uiManifest = uiManifest,
    monCatalog = monCatalog,
    itemCatalog = itemCatalog,
    heroGender = deps.heroGender,
    playerName = assert(profile.name, "the menu composition borrows the player name"),
  }
  local function checkPort(request)
    return checkFieldMove(contextSources, request)
  end
  -- One fresh policy per constructed child: the callback reads the live
  -- player cadence, and the copy keeps the child immune to later edits.
  local function freshPolicy()
    local resolved = textPolicyForOpen()
    assert(type(resolved) == "table", "the text policy callback returns the printer cadence")
    assert(
      type(resolved.interGlyphDelay) == "number"
        and type(resolved.glyphBudget) == "number"
        and type(resolved.abAcceleration) == "boolean",
      "the text policy callback returns the printer cadence shape"
    )
    return {
      interGlyphDelay = resolved.interGlyphDelay,
      glyphBudget = resolved.glyphBudget,
      abAcceleration = resolved.abAcceleration,
    }
  end
  local function makeFlow(root)
    local textPolicy = freshPolicy()
    return PartyMenuFlow.new({
      root = root,
      effect = deps.effect,
      playCry = deps.playCry,
      textPolicy = textPolicy,
      summaryContext = deps.summaryContext,
      readSummaryNavigation = deps.readSummaryNavigation,
      acquireSummaryPreparation = deps.acquireSummaryPreparation,
      makeApricornBox = deps.makeApricornBox,
      makeUnownReport = deps.makeUnownReport,
      makeBerryPots = deps.makeBerryPots,
      mons = mons,
      bag = bag,
      bagCursor = bagCursor,
      partyActions = partyActions,
      mailActions = mailActions,
      makeMailComposer = makeMailComposer,
      prepareMail = prepareMail,
      mailbox = mailbox,
      pcManifest = pcManifest,
      fieldMoves = { check = checkPort },
      evolutionWorld = deps.evolutionWorld,
      makeEvolutionScene = deps.makeEvolutionScene,
      assets = assets,
      measureDisplay = measureDisplay,
      overrides = overrides,
      prepareIcons = prepareIcons,
      cancelIconPreparation = cancelIconPreparation,
    })
  end

  local disposed = false
  local function dispose()
    if disposed then
      return
    end
    disposed = true
    -- Final idempotent backstop: the owned runtime releases its pending
    -- or active field work exactly once. Borrowed services, manifests,
    -- catalogs, and ports are never released here.
    fieldMoves:dispose()
  end

  local function makeBagFlow()
    return makeFlow("bag")
  end
  local function makePartyFlow()
    return makeFlow("party")
  end
  local function makeMailboxChild()
    -- One picker factory with an explicit role: stored letters move
    -- through the current pick behavior, while a new composition uses
    -- the give-target context with the erased stationery facts so the
    -- existing Party controller asks replacement and reports feedback.
    local function makePartyPicker(role, facts)
      if role == "compose" then
        local composed = assert(facts, "new compositions carry their item facts")
        return PartyScreenState.new({
          service = mons,
          manifest = partyManifest,
          uiManifest = uiManifest,
          context = "give_target",
          targetPromptKey = "giveTarget",
          item = {
            key = assert(composed.itemKey, "new compositions carry their stationery"),
            bagRevision = assert(composed.bagRevision, "new compositions carry the bag revision"),
          },
          measureDisplay = measureDisplay,
          prepareIcons = prepareIcons,
          cancelIconPreparation = cancelIconPreparation,
          effect = deps.effect,
        })
      end
      return PartyScreenState.new({
        service = mons,
        manifest = partyManifest,
        uiManifest = uiManifest,
        context = "pick",
        measureDisplay = measureDisplay,
        prepareIcons = prepareIcons,
        cancelIconPreparation = cancelIconPreparation,
        effect = deps.effect,
      })
    end
    return MailboxScreenState.new({
      mode = "mailbox",
      partyHasMembers = mons:partyCount() > 0,
      mailbox = mailbox,
      mailActions = mailActions,
      makeMailComposer = makeMailComposer,
      mons = mons,
      manifest = pcManifest,
      itemCatalog = itemCatalog,
      monCatalog = monCatalog,
      measureDisplay = measureDisplay,
      audio = { play = deps.effect },
      createPartyPicker = makePartyPicker,
    })
  end
  local function makeStorageChild(mode)
    local function makeHeldItemPicker(_)
      local pocket = bagCursor:currentPocket()
      local pickerCursor = BagCursor.new()
      pickerCursor:setPocket(pocket)
      pickerCursor:setPosition(pocket, bagCursor:position(pocket))
      pickerCursor:setScroll(pocket, bagCursor:scroll(pocket))
      return BagScreenState.new({
        service = bag,
        cursor = pickerCursor,
        manifest = bagManifest,
        uiManifest = uiManifest,
        monCatalog = monCatalog,
        heroGender = deps.heroGender,
        measureDisplay = measureDisplay,
        context = "pick_held",
        partyEmpty = mons:partyCount() == 0,
        effect = deps.effect,
        textPolicy = freshPolicy(),
      })
    end
    local function makeSummary(request)
      local source = assert(request.source, "Storage summary carries its subject address")
      local subjectPort
      if source.kind == "box" then
        local box = assert(source.box, "boxed summary carries its box index")
        local function slots()
          local result = {}
          for slot = 0, 29 do
            if mons:boxMon(box, slot) ~= nil then
              result[#result + 1] = slot
            end
          end
          return result
        end
        local function countSubjects()
          return #slots()
        end
        local function boxRevision()
          return mons:boxRevision()
        end
        local function readSubject(index)
          local slot = assert(slots()[index + 1], "boxed summary subject remains occupied")
          return assert(mons:boxMon(box, slot), "boxed summary reads a copied mon")
        end
        local function publishSubject(index, mon, expectedRevision)
          local currentSlots = slots()
          local slot = currentSlots[index + 1]
          if expectedRevision ~= mons:boxRevision() or slot == nil then
            return { kind = "stale" }
          end
          local preparation, reason = mons:preparePcChanges({
            partyRevision = mons:partyRevision(),
            boxRevision = expectedRevision,
          }, { boxUpdates = { { box = box, slot = slot, mon = mon } } })
          if preparation == nil then
            assert(reason == "stale", "boxed summary publication only refuses stale revisions")
            return { kind = "stale" }
          end
          preparation.publish()
          return { kind = "changed" }
        end
        subjectPort = {
          count = countSubjects,
          revision = boxRevision,
          read = readSubject,
          publish = publishSubject,
        }
      end
      return SummaryScreenState.new({
        mons = mons,
        manifest = assert(deps.summaryManifest, "boxed summaries require the summary family"),
        initialSlot = subjectPort == nil and source.slot or 0,
        measureDisplay = measureDisplay,
        subjectPort = subjectPort,
        mode = "summary",
        context = assert(deps.summaryContext, "boxed summaries require their display context"),
        readNavigation = assert(deps.readSummaryNavigation, "boxed summaries require their navigation sample"),
        acquirePreparation = assert(deps.acquireSummaryPreparation, "boxed summaries require preparation"),
        effect = deps.effect,
        playCry = deps.playCry,
        textPolicy = freshPolicy(),
      })
    end
    local function makeBoxName(request)
      -- Storage sends the displayed name (persisted custom name or the
      -- compiled default for a never-renamed box): raw box metadata
      -- carries no name at all until the first rename submits one.
      local text = assert(request.currentText, "box naming carries the displayed box name")
      local child = BoxNamingState.new({
        charmap = charmap,
        measureDisplay = measureDisplay,
        effect = assert(deps.effect, "box naming requires the menu effect boundary"),
      })
      child:open({ currentText = text, maxLength = 8 })
      return child
    end
    -- The info panel's dex number follows the summary's dex mode and tables;
    -- a composition without the summary family prints none. A provider
    -- value is read at each projection so a national unlock after
    -- composition switches numbering without rebuilding; an invalid
    -- provider result fails here instead of printing a fabricated number.
    local function readDexMode()
      local configured = deps.dexMode
      if type(configured) == "function" then
        configured = configured()
      end
      if configured == nil then
        return nil
      end
      assert(configured == "regional" or configured == "national", "dex mode is regional or national")
      return configured --[[@as string]]
    end
    local function dexNumber(speciesKey)
      local manifest = deps.summaryManifest
      local selected = readDexMode()
      local numbers = manifest ~= nil and selected ~= nil and manifest.dexNumbers[speciesKey] or nil
      return numbers ~= nil and numbers[selected] or nil
    end
    return StorageScreenState.new({
      mode = mode,
      mons = mons,
      bag = bag,
      manifest = pcManifest,
      dexNumber = dexNumber,
      measureDisplay = measureDisplay,
      audio = { play = deps.effect },
      overrides = overrides and overrides.storage,
      childFactories = {
        summary = makeSummary,
        boxName = makeBoxName,
        heldItemPicker = makeHeldItemPicker,
      },
    })
  end
  -- Grid details name the saved photo's landmark without building its
  -- scene: the selected world catalog resolves the record's map symbol to
  -- the same native map-section identity the viewer scene carries, and
  -- the compiled PC landmark bank renders it. The catalog loads lazily
  -- on first use and stays cached for the composition's lifetime.
  local landmarkWorld, landmarkWorldLoaded = nil, false
  local function landmarkFor(record)
    if not landmarkWorldLoaded then
      local ok, loadedWorld = pcall(cacheFs.loadLua, cacheFs, MapAssetCache.worldPath())
      if
        ok
        and type(loadedWorld) == "table"
        and type(loadedWorld.maps) == "table"
        and type(loadedWorld.bySymbol) == "table"
      then
        landmarkWorld = loadedWorld
        landmarkWorldLoaded = true
      end
    end
    if landmarkWorld == nil then
      return nil
    end
    local mapId = landmarkWorld.bySymbol[record.mapSymbol]
    local position = mapId ~= nil and landmarkWorld.byId and landmarkWorld.byId[mapId] or nil
    local mapRecord = position ~= nil and landmarkWorld.maps[position] or nil
    local banks = pcManifest.text and pcManifest.text.banks
    local bank = banks and banks[279]
    local tokens = mapRecord ~= nil and bank and bank[mapRecord.mapSectionNativeId] or nil
    if tokens == nil then
      return nil
    end
    return FieldMessageText.tokensToText(tokens)
  end
  local function makePhotoAlbumChild()
    local promptSection = assert(uiManifest.yesNoPrompt, "the field-UI manifest carries the prompt section")
    local promptShapes = assert(promptSection.shapes, "the prompt section carries its shape map")
    return PhotoAlbumScreenState.new({
      album = photoAlbum,
      manifest = pcManifest,
      measureDisplay = measureDisplay,
      profile = profile,
      promptShape = assert(promptShapes.compact, "the field-UI manifest carries the compact prompt shape"),
      landmarkFor = landmarkFor,
      audio = deps.effect,
      overrides = overrides and overrides.photoAlbum,
      -- Photo viewers borrow the live loader's collaborators and
      -- build a private residency owner per scene generation.
      createScene = fieldMapLoader ~= nil and function(_)
        return PhotoScene.new({
          versionId = versionId,
          derivedAssets = derivedAssets,
          profile = profile,
          monCatalog = monCatalog,
          cacheFs = cacheFs,
          fieldMapLoader = fieldMapLoader,
          cameraProfiles = cameraProfiles,
        })
      end or nil,
    })
  end
  local function mailboxCount()
    local count = 0
    for slot = 0, mailbox:count() - 1 do
      if mailbox:get(slot) ~= nil then
        count = count + 1
      end
    end
    return count
  end

  return {
    partyActions = partyActions,
    mailActions = mailActions,
    fieldMoves = fieldMoves,
    fieldTravel = deps.fieldTravel,
    makeBagFlow = makeBagFlow,
    makePartyFlow = makePartyFlow,
    makeMailComposer = makeMailComposer,
    prepareMail = prepareMail,
    makeMailboxChild = makeMailboxChild,
    makeStorageChild = makeStorageChild,
    makePhotoAlbumChild = makePhotoAlbumChild,
    makeApricornBox = deps.makeApricornBox,
    makeUnownReport = deps.makeUnownReport,
    makeBerryPots = deps.makeBerryPots,
    pcManifest = pcManifest,
    mailboxCount = mailboxCount,
    dispose = dispose,
  }
end

return PartyMenuComposition
