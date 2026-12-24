-- Field consumer facts over the single dex owner: the Start Menu
-- shows the dex entry exactly when the owner is enabled, phone counts
-- and national ownership read explicit display membership instead of
-- raw bucket lengths or completion, and the Box info panel follows a
-- current mode provider without rebuilding the menu composition. A
-- generic story-flag write never stands in for the owner. Uses the
-- small synthetic mon/catalog fixtures with the production menu, phone,
-- and storage composition; no ROM, GPU, or product cache is touched.

local Assert = require("tests.support.Assert")
local MapHeaderWorld = require("tests.support.MapHeaderWorld")
local BadgeSets = require("tests.support.BadgeSets")
local BagCursor = require("libs.hgss.src.items.BagCursor")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldMenuCompositionCoordinator = require("game.hgss.src.field.FieldMenuCompositionCoordinator")
local FieldMessageFixture = require("tests.support.FieldMessageFixture")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local ItemFixture = require("libs.items.tests.item_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local Mailbox = require("libs.hgss.src.save.Mailbox")
local MenuProtocol = require("libs.assets.src.MenuProtocol")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local PartyMenuComposition = require("game.hgss.src.field.PartyMenuComposition")
local PhoneWorldContext = require("game.hgss.src.pokegear.PhoneWorldContext")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")
local PcPresentationFixture = require("tests.support.PcPresentationFixture")
local PokedexDexFixture = require("libs.hgss.tests.mons.pokedex_dex_fixture")
local PokedexKnowledge = require("libs.hgss.src.mons.PokedexKnowledge")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

local SOURCE_LABEL_BANK = MenuProtocol.START_MENU_MESSAGE_BANK

-- The source label bank's used message ids; every other id in the bank's
-- 15-message range is an empty placeholder.
local LABELS = {
  [0] = "DEX-LABEL",
  [1] = "PARTY-LABEL",
  [2] = "BAG-LABEL",
  [4] = "SAVE-LABEL",
  [5] = "OPTIONS-LABEL",
  [14] = "GEAR-LABEL",
}

local function manifestWithIcons()
  local manifest = FieldUiFixture.manifest()
  FieldUiFixture.addStartMenuIconContract(manifest)
  return manifest
end

-- The source label bank: one entry per static start-menu label, addressed by
-- message id exactly as the compiled bank is.
local function labelMessages()
  local messages = {}
  for messageId = 0, 14 do
    messages[messageId + 1] = {}
  end
  for messageId, text in pairs(LABELS) do
    messages[messageId + 1] = {
      FieldMessageFixture.glyph(0x0400 + messageId, text),
      FieldMessageFixture.eos(),
    }
  end
  return messages
end

local function providerWithLabels()
  local provider = assert(FieldMessageFixture.provider({ [SOURCE_LABEL_BANK] = labelMessages() }))
  local bank, err = provider:acquireBank(SOURCE_LABEL_BANK)
  assert(bank ~= nil, err and err.message or "the source label bank must acquire")
  return provider
end

local function worldWith(flagNames)
  local set = {}
  for _, name in ipairs(flagNames or {}) do
    set[assert(FieldScriptSymbols.flagsByName[name], "unknown world flag " .. name)] = true
  end
  return {
    isFlagSet = function(_, flag)
      return set[flag] == true
    end,
  }
end

local function openOwner()
  local monCatalog = PokedexDexFixture.makeCatalog()
  local pokedexCatalog = PokedexDexFixture.buildPokedexCatalog()
  local owner = PokedexKnowledge.new(PokedexDexFixture.refs(monCatalog, pokedexCatalog))
  return owner
end

local function menuSelf(overrides)
  overrides = overrides or {}
  local topology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 640, height = 480 },
    touch = false,
    role = "world",
  })
  return {
    scripts = { worldState = overrides.worldState or worldWith({}) },
    dexKnowledge = overrides.dexKnowledge,
    uiManifest = manifestWithIcons(),
    playerData = { profile = { name = "PLAYER", badges = {}, runningShoes = false, runningShoesLock = false } },
    playerAvatar = {
      durableState = function()
        return "walking"
      end,
    },
    messageProvider = providerWithLabels(),
    applications = {
      has = function()
        return true
      end,
    },
    monService = {
      partyCount = function()
        return 1
      end,
    },
    bagService = {
      registeredItems = function()
        return {}
      end,
    },
    bagCursor = {},
    itemCatalog = {},
    saveStore = {},
    audio = nil,
    presentationDisplay = {
      width = 640,
      height = 480,
      topology = topology,
      pixelRatio = 1,
      signature = "consumer-facts",
    },
    applicationHost = {
      phase = function()
        return "menu"
      end,
    },
  }
end

local function hasMenuEntry(status, id)
  Assert.isTrue(status.open, "the start menu must stay open")
  for _, action in ipairs(status.actions) do
    if action.id == id then
      return true
    end
  end
  return false
end

function T.menu_visibility_follows_the_story_flag_not_the_owner()
  local owner = openOwner()
  owner:prepareChanges({ flags = { dexEnabled = true } }):publish()

  local enabled = FieldMenuCompositionCoordinator.new(menuSelf({
    worldState = worldWith({ "FLAG_GOT_TRAINER_CARD" }),
    dexKnowledge = owner,
  })):composeStartMenu()
  Assert.isFalse(
    hasMenuEntry(enabled:status(), "vanilla.pokedex"),
    "the owner flag alone hides the dex entry without the story flag"
  )

  local locked = openOwner()
  local flagged = FieldMenuCompositionCoordinator.new(menuSelf({
    worldState = worldWith({ "FLAG_GOT_POKEDEX", "FLAG_GOT_TRAINER_CARD" }),
    dexKnowledge = locked,
  })):composeStartMenu()
  Assert.isTrue(
    hasMenuEntry(flagged:status(), "vanilla.pokedex"),
    "the story flag shows the dex entry even with a locked owner"
  )
end

local function seedDisplayHistory(owner)
  owner
    :prepareChanges({
      caught = { "CHIKORITA", "EEVEE", "CUSTOM_IN", "CUSTOM_OUT_A", "CUSTOM_OUT_B" },
    })
    :publish()
  owner:prepareChanges({ flags = { nationalDex = true } }):publish()
end

local function phoneRuntime(owner)
  return {
    session = { currentMap = { mapId = 7, mapSectionNativeId = 7 } },
    mapLoader = MapHeaderWorld.loader({ 7 }),
    playerData = { profile = { money = 3000 } },
    dexKnowledge = owner,
  }
end

local function phoneFlags()
  return {
    isFlagSet = function()
      return false
    end,
  }
end

function T.phone_facts_read_ownership_and_explicit_counts()
  local owner = openOwner()
  seedDisplayHistory(owner)
  local context = PhoneWorldContext.new({ state = {}, runtime = phoneRuntime(owner), flags = phoneFlags() })
  local facts = context:callFacts({ mapId = 7 })
  Assert.equal(facts.dexSeen, owner:countSeen("national"), "the seen fact counts explicit display members")
  Assert.equal(facts.dexSeen, 3, "outside keys never enter the seen fact")
  Assert.equal(facts.dexCaught, owner:countCaught("national"), "the caught fact counts explicit display members")
  Assert.equal(facts.dexCaught, 3, "outside keys never enter the caught fact")
  Assert.isTrue(facts.nationalDex, "national ownership reads true while the set stays incomplete")
  Assert.isFalse(owner:isNationalDexComplete(), "setup keeps the national set incomplete behind the ownership fact")
end

function T.phone_world_reads_attribute_absent_domain_owners()
  local ScriptErrors = require("libs.script.src.errors")
  local runtime = {
    session = { currentMap = { mapId = 7 } },
    mapLoader = MapHeaderWorld.loader({ 7 }),
    playerData = { profile = { money = 3000 } },
  }
  local context = PhoneWorldContext.new({ state = {}, runtime = runtime, flags = phoneFlags() })
  local function domainOf(key)
    local ok, failure = pcall(function()
      return context:read(key)
    end)
    Assert.isFalse(ok, "an absent owner never answers " .. key)
    Assert.equal(failure.code, ScriptErrors.FEATURE_UNAVAILABLE, key .. " fails loud")
    return failure.domain
  end
  Assert.equal(domainOf("daycare.status"), "daycare", "daycare reads name their domain")
  Assert.equal(domainOf("safari.attempt"), "safari", "safari reads name their domain")
  Assert.equal(domainOf("kurt.pending"), "kurt", "kurt reads name their domain without an apricorn service")
end

-- The Day-Care Man's conversation reads one detached projection of the
-- custody owner: the stabled count with its nicknames and growth, the pending
-- egg, and the breeding category of a full pair. An empty Day Care answers no
-- mon and never asks the pair for a compatibility.
function T.phone_world_reads_daycare_status_through_the_custody_owner()
  local runtime = {
    session = { currentMap = { mapId = 7 } },
    mapLoader = MapHeaderWorld.loader({ 7 }),
    playerData = { profile = { money = 3000 } },
    daycare = {
      storedNicknames = function()
        return { [0] = "WAILMER", [1] = "WAILMER" }
      end,
      hasEgg = function()
        return false
      end,
      compatibilityCategory = function()
        return 1
      end,
      growth = function(_, slot0)
        return { growth = slot0 + 2 }
      end,
    },
  }
  local context = PhoneWorldContext.new({ state = {}, runtime = runtime, flags = phoneFlags() })
  local status = context:read("daycare.status")
  Assert.equal(status.count, 2, "the status counts the stabled pair")
  Assert.equal(status.egg, false, "the status reports the pending egg")
  Assert.equal(status.compatibility, 1, "the status reports the source breeding category")
  Assert.deepEqual(status.nicknames, { "WAILMER", "WAILMER" }, "the status names every stabled mon")
  Assert.deepEqual(status.growths, { 2, 3 }, "the status reports each mon's level growth")

  runtime.daycare = {
    storedNicknames = function()
      return {}
    end,
    hasEgg = function()
      return true
    end,
    compatibilityCategory = function()
      error("an empty Day Care has no pair to compare", 0)
    end,
    growth = function()
      error("an empty Day Care grows nothing", 0)
    end,
  }
  local empty = PhoneWorldContext.new({ state = {}, runtime = runtime, flags = phoneFlags() })
  local emptyStatus = empty:read("daycare.status")
  Assert.equal(emptyStatus.count, 0, "an empty Day Care stables no mon")
  Assert.equal(emptyStatus.egg, true, "an empty Day Care still reports its waiting egg")
  Assert.equal(emptyStatus.compatibility, 0, "an empty Day Care reports no pair category")
  Assert.deepEqual(emptyStatus.nicknames, {}, "an empty Day Care names no mon")
  Assert.deepEqual(emptyStatus.growths, {}, "an empty Day Care grows no mon")
end

function T.phone_world_reads_kurt_orders_through_the_apricorn_service()
  local runtime = {
    session = { currentMap = { mapId = 7 } },
    mapLoader = MapHeaderWorld.loader({ 7 }),
    playerData = { profile = { money = 3000 } },
    martService = {
      pendingKurt = function()
        return { apricornKey = "WHITE_APRICORN", quantity = 3 }
      end,
    },
  }
  local context = PhoneWorldContext.new({ state = {}, runtime = runtime, flags = phoneFlags() })
  local pending = context:read("kurt.pending")
  Assert.equal(pending.quantity, 3, "the pending order carries its handed count")
  Assert.equal(pending.apricorn, "WHITE_APRICORN", "the pending order carries its apricorn identity")
  local empty = PhoneWorldContext.new({
    state = {},
    runtime = {
      session = { currentMap = { mapId = 7 } },
      mapLoader = MapHeaderWorld.loader({ 7 }),
      playerData = { profile = { money = 3000 } },
      martService = {
        pendingKurt = function()
          return nil
        end,
      },
    },
    flags = phoneFlags(),
  })
  Assert.deepEqual(empty:read("kurt.pending"), { quantity = 0 }, "no staged order reads as an empty box")
end

function T.phone_domain_reads_match_the_call_facts()
  local owner = openOwner()
  seedDisplayHistory(owner)
  local context = PhoneWorldContext.new({ state = {}, dex = owner })
  Assert.equal(context:read("dex.seen"), 3, "the seen domain read excludes outside keys")
  Assert.equal(context:read("dex.caught"), 3, "the caught domain read excludes outside keys")
end

function T.elm_kenji_and_safari_facts_thread_story_and_companion_state()
  local flagsByName = FieldScriptSymbols.flagsByName
  local varsByName = FieldScriptSymbols.variablesByName
  local setFlags = {
    [flagsByName.FLAG_GOT_EVERSTONE_FROM_ELM] = true,
    [flagsByName.FLAG_SYS_HATCHED_TOGEPI_EGG] = true,
    [flagsByName.FLAG_GAME_CLEAR] = true,
  }
  local flags = {
    isFlagSet = function(_, flag)
      return setFlags[flag] == true
    end,
    getVar = function(_, var)
      if var == varsByName.VAR_UNK_4057 then
        return 5
      end
      if var == varsByName.VAR_SCENE_ROCKET_TAKEOVER then
        return 3
      end
      return nil
    end,
  }
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local state = PokegearState.new({ seed = 11 }, {
    catalog = { contacts = {}, contactOrder = {}, callTriggers = {}, locations = {} },
  })
  state:setKenjiErrand(3, true)
  local runtime = {
    session = { currentMap = { mapId = 7 } },
    mapLoader = MapHeaderWorld.loader({ 7 }),
    playerData = { profile = { money = 3000, badges = { zephyr = true, hive = true, plain = false } } },
    localClock = {
      nowLocal = function()
        return { year = 2024, month = 1, day = 8, hour = 21, minute = 0, second = 0 }
      end,
    },
  }
  local context = PhoneWorldContext.new({ state = state, runtime = runtime, flags = flags })
  local facts = context:callFacts({ mapId = 7 })
  Assert.equal(facts.badges, 2, "the badge fact counts owned badges")
  Assert.isTrue(facts.panicCall, "an unset panic flag reads as a pending panic call")
  Assert.isTrue(facts.eggEvent, "an unset egg flag reads as a pending egg call")
  Assert.isTrue(facts.eggGift, "an unset gift flag reads as a pending egg gift")
  Assert.isTrue(facts.eggHatched, "the hatch flag reads directly")
  Assert.isTrue(facts.everstone, "the everstone flag reads directly")
  Assert.isTrue(facts.gameClear, "the clear flag reads directly")
  Assert.isFalse(facts.ssTicket, "an unset ticket reads false")
  Assert.isFalse(facts.pokerus, "an unset pokerus flag reads false")
  Assert.isTrue(facts.takeover, "scene three reads as the takeover")
  Assert.equal(facts.safariTest, 5, "the safari var reads directly")
  Assert.equal(facts.hour, 21, "the hour fact carries the raw civil hour")
  Assert.equal(facts.timeOfDay, 2, "hour twenty-one bands to evening")
  Assert.equal(facts.kenjiWaitDays, 3, "the wait fact stages the durable errand wait")
  Assert.isTrue(facts.kenjiActive, "the activity fact stages the durable errand flag")
end

local function stubMeasurement()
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
    signature = "consumer-facts:256x192",
  }
end

local function openMons()
  local catalog = CatalogFixture.makeCatalog()
  local mons = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xC0FFEE):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  Assert.isTrue(
    mons:giveMon({
      species = "CHIKORITA",
      level = 5,
      heldItem = "NONE",
      form = 0,
      location = 7,
      date = CatalogFixture.metDate(),
    }),
    "setup gift must enter the party"
  )
  return mons
end

local function fieldUse()
  return {
    flyAllowed = true,
    teleportAllowed = true,
    escapeAllowed = true,
    unionOrColosseum = false,
    bikeAllowed = true,
    cave = false,
    icePathB2F = false,
    alphFlashRoom = false,
    alphEscapeRopeRoom = false,
    headbuttUsable = false,
    sweetScentUsable = false,
    rockSmashUsable = true,
    cutUsable = true,
    strengthUsable = true,
    surfUsable = true,
    waterfallUsable = true,
    whirlpoolUsable = true,
    rockClimbUsable = true,
    digUsable = true,
  }
end

local function worldPorts()
  return {
    actors = {
      getActor = function()
        return nil
      end,
      actorsOf = function()
        return {}
      end,
      getPosition = function()
        return nil
      end,
      partnerId = function()
        return nil
      end,
      getCollisionAt = function()
        return nil
      end,
      beginScriptedAction = function() end,
      advanceScriptedAction = function() end,
      commitScriptedAction = function() end,
      cancelScriptedMovement = function() end,
      isScriptedMoving = function()
        return false
      end,
      removePresence = function() end,
      syncEventStateChanges = function() end,
    },
    events = FieldEventState.new(),
    maps = {
      current = function()
        return { symbol = "test-map", id = 61, fieldUse = {} }
      end,
      runtimeMap = function()
        return {}
      end,
    },
    player = {
      position = function()
        return { fieldX = 4, fieldZ = 5, worldY = 0 }
      end,
      facing = function()
        return "south"
      end,
      avatarMode = function()
        return "walking"
      end,
      beginScriptedAction = function() end,
      advanceScriptedAction = function() end,
      commitScriptedAction = function() end,
      cancelScriptedMovement = function() end,
      isScriptedMoving = function()
        return false
      end,
      queueAvatarTransition = function() end,
      applyAvatarTransitions = function() end,
    },
    profile = { badges = BadgeSets.all() },
    weather = {
      change = function() end,
    },
    reactions = {
      dispatch = function() end,
    },
  }
end

local function boxDeps(overrides)
  local mons = openMons()
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  local deps = {
    evolutionWorld = function()
      return nil
    end,
    makeEvolutionScene = function()
      error("this test opens no evolution scene", 0)
    end,
    mons = mons,
    bag = bag,
    easyChatCatalog = {
      template = function()
        return nil
      end,
      messageStatus = function()
        return "invalid"
      end,
      expandMessage = function()
        error("no expansion in dex tests", 0)
      end,
    },
    openEasyChat = function()
      error("dex tests open no editor", 0)
    end,
    prepareMail = function()
      return true
    end,
    monLanguage = "english",
    gameStats = require("libs.hgss.src.mons.GameStats").new({ species = { CHIKORITA = true } }),
    bagCursor = BagCursor.new(),
    itemCatalog = bag:catalog(),
    monCatalog = CatalogFixture.makeCatalog(),
    bagManifest = {},
    partyManifest = {},
    uiManifest = FieldUiFixture.manifest(),
    mailbox = Mailbox.new(),
    photoAlbum = PhotoAlbum.new(),
    pcManifest = PcPresentationFixture.manifest(),
    profile = CatalogFixture.profile(),
    versionId = "heartgold",
    cacheFs = {},
    derivedAssets = {},
    charmap = CatalogFixture.CHARMAP,
    heroGender = "male",
    measureDisplay = stubMeasurement,
    prepareIcons = function(_)
      return true
    end,
    cancelIconPreparation = function() end,
    textPolicyForOpen = function()
      return { interGlyphDelay = 1, glyphBudget = 1, abAcceleration = true }
    end,
    contextSources = function()
      return { badges = BadgeSets.all(), mapSymbol = "MAP_ROUTE_29", mapId = 200, fieldUse = fieldUse() }
    end,
    worldPorts = worldPorts(),
    summaryManifest = {
      dexNumbers = {
        CHIKORITA = { regional = 7, national = 152 },
      },
    },
    dexMode = "regional",
  }
  for key, item in pairs(overrides or {}) do
    deps[key] = item
  end
  return deps
end

local function partyInfoNumber(composition)
  local storage = composition.makeStorageChild(0)
  local info = assert(storage:status().visualView.info, "the focused party mon carries info-panel facts")
  local number = info.dexNumber
  storage:dispose()
  return number
end

function T.box_numbering_keeps_explicit_string_modes()
  local composition = PartyMenuComposition.create(boxDeps({ dexMode = "regional" }))
  Assert.equal(partyInfoNumber(composition), 7, "an explicit regional mode prints the regional number")
  composition.dispose()
  local national = PartyMenuComposition.create(boxDeps({ dexMode = "national" }))
  Assert.equal(partyInfoNumber(national), 152, "an explicit national mode prints the national number")
  national.dispose()
end

function T.box_numbering_follows_a_current_mode_provider_without_rebuilding()
  local owner = openOwner()
  local function currentMode()
    if owner:hasNationalDex() then
      return "national"
    end
    return "regional"
  end
  local composition = PartyMenuComposition.create(boxDeps({ dexMode = currentMode }))
  Assert.equal(partyInfoNumber(composition), 7, "a locked owner prints the regional number")
  owner:prepareChanges({ flags = { nationalDex = true } }):publish()
  Assert.equal(
    partyInfoNumber(composition),
    152,
    "a fresh Box context observes the unlock without rebuilding the composition"
  )
  composition.dispose()
end

return { tests = T }
