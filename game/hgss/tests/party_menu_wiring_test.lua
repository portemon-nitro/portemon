-- Production menu/field handoff wiring: admission refusal can never look
-- like success, the host admits before releasing UI, busy saves are
-- denied, teardown releases exactly once, and the capability vocabulary
-- stays closed and honest. Pure legs run without a ROM over fixture
-- services and real leaves; ROM journeys live in the acceptance file
-- beside them. No planning vocabulary here.

local Assert = require("tests.support.Assert")
local BadgeSets = require("tests.support.BadgeSets")
local BagActionPolicy = require("libs.hgss.src.ui.BagActionPolicy")
local BagCursor = require("libs.hgss.src.items.BagCursor")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldMoveContext = require("game.hgss.src.field.FieldMoveContext")
local FieldMovePolicy = require("libs.hgss.src.field.FieldMovePolicy")
local FieldMoveCutInBannerAssetCache = require("libs.assets.src.field.FieldMoveCutInBannerAssetCache")
local FieldMoveTask = require("libs.hgss.src.script.tasks.FieldMoveTask")
local FieldMenuCompositionCoordinator = require("game.hgss.src.field.FieldMenuCompositionCoordinator")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldSaveCoordinator = require("game.hgss.src.field.FieldSaveCoordinator")
local FieldBattleCoordinator = require("game.hgss.src.field.FieldBattleCoordinator")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local ItemCatalog = require("libs.items.src.ItemCatalog")
local ItemFixture = require("libs.items.tests.item_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local Mailbox = require("libs.hgss.src.save.Mailbox")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")
local PcCache = require("libs.assets.src.PcCache")
local BagCache = require("libs.assets.src.BagCache")
local PartyCache = require("libs.assets.src.PartyCache")
local SummaryCache = require("libs.assets.src.SummaryCache")
local SummaryPresentationFixture = require("tests.support.SummaryPresentationFixture")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local PartyActions = require("libs.hgss.src.field.PartyActions")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {
  metadata = { tags = { "menu", "wiring", "handoff" } },
  tests = {},
}

local function openMons(seed)
  local catalog = CatalogFixture.makeCatalog()
  local mons = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(seed):capture()),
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

local function openBag()
  return HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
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
    signature = "menu-wiring-test:256x192",
  }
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

local function sources(overrides)
  local value = {
    badges = BadgeSets.all(),
    mapSymbol = "MAP_ROUTE_29",
    mapId = 200,
    fieldUse = fieldUse(),
    avatarMode = "walking",
    humanFollower = false,
    followingMon = false,
    rocketCostume = false,
    safari = false,
    palPark = false,
    surfEdge = false,
    facingWaterfall = false,
    facingWhirlpool = false,
    climbTile = false,
    headbuttTree = false,
    fishingWater = false,
    bikeHostileGround = false,
    bikeLocked = false,
    localX = 0,
    localZ = 0,
    facing = "south",
  }
  for key, item in pairs(overrides or {}) do
    value[key] = item
  end
  return value
end

local function cutTreeActor()
  return {
    identity = "map:200:object:4",
    obstacleKind = "cut_tree",
    mapSymbol = "MAP_ROUTE_29",
    fieldX = 9,
    fieldZ = 3,
  }
end

local function cutContext()
  return FieldMoveContext.capture(sources({ facingActor = cutTreeActor() }))
end

local function worldPorts(overrides)
  local ports = {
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
    events = {
      setFlag = function() end,
      isFlagSet = function()
        return false
      end,
    },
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
    profile = { name = "GOLD", badges = BadgeSets.all() },
    weather = {
      change = function() end,
    },
    reactions = {
      dispatch = function() end,
    },
  }
  for key, item in pairs(overrides or {}) do
    ports[key] = item
  end
  return ports
end

local function pcManifest()
  local stationery = {}
  for stationeryType = 0, 11 do
    stationery[stationeryType] = { itemKey = "MAIL_" .. stationeryType }
  end
  return {
    schema = "g4-pc-v3",
    mailbox = { background = {}, geometry = { visibleLetters = 10 }, pageSize = 10 },
    mail = { stationery = stationery, geometry = { iconSlots = 3 }, text = { templates = {} }, wordDictionary = {} },
  }
end

local function compositionDeps(overrides)
  local mons = openMons(90210)
  local bag = openBag()
  local GameStats = require("libs.hgss.src.mons.GameStats")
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
        error("no expansion in wiring tests", 0)
      end,
    },
    openEasyChat = function()
      error("wiring tests open no editor", 0)
    end,
    prepareMail = function()
      return true
    end,
    monLanguage = "english",
    gameStats = GameStats.new({ species = { CHIKORITA = true } }),
    bagCursor = BagCursor.new(),
    itemCatalog = bag:catalog(),
    monCatalog = CatalogFixture.makeCatalog(),
    mailbox = Mailbox.new(),
    photoAlbum = PhotoAlbum.new(),
    pcManifest = pcManifest(),
    bagManifest = {},
    partyManifest = {},
    uiManifest = FieldUiFixture.manifest(),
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
      return sources()
    end,
    worldPorts = worldPorts(),
  }
  for key, item in pairs(overrides or {}) do
    deps[key] = item
  end
  return deps
end

local function openComposition(overrides)
  local Composition = require("game.hgss.src.field.PartyMenuComposition")
  return Composition.create(compositionDeps(overrides))
end

-- The closed capability vocabulary, asserted against the real policy.
-- Each row names the capability, the physical setup, and the honest
-- outcome class plus its explanation. Characterization of locked leaf
-- behavior: a flipped cell goes red (spot-checked by mutation during
-- authoring: an "ok" expectation for the badgeless cutter fails with
-- need_badge).
local function treeActor(kind)
  return {
    identity = "map:200:object:4",
    obstacleKind = kind,
    mapSymbol = "MAP_ROUTE_29",
    fieldX = 9,
    fieldZ = 3,
  }
end

local CAPABILITY_MATRIX = {
  { capability = "cut", setup = { badges = BadgeSets.all(), facingActor = treeActor("cut_tree") }, expect = "ok" },
  { capability = "cut", setup = { badges = {} }, expect = "need_badge", reason = "hive" },
  { capability = "cut", setup = { badges = BadgeSets.all() }, expect = "not_here" },
  { capability = "surf", setup = { badges = BadgeSets.all(), surfEdge = true }, expect = "ok" },
  { capability = "surf", setup = { badges = {}, surfEdge = true }, expect = "need_badge", reason = "fog" },
  {
    capability = "surf",
    setup = { badges = BadgeSets.all(), surfEdge = true, avatarMode = "surfing" },
    expect = "already_surfing",
  },
  { capability = "fly", setup = { badges = BadgeSets.all() }, expect = "ok" },
  { capability = "fly", setup = { badges = {} }, expect = "need_badge", reason = "storm" },
  {
    capability = "strength",
    setup = { badges = BadgeSets.all(), facingActor = treeActor("strength_boulder") },
    expect = "ok",
  },
  { capability = "flash", setup = { badges = BadgeSets.all(), weatherId = 11 }, expect = "ok" },
  { capability = "flash", setup = { badges = BadgeSets.all() }, expect = "not_here" },
  {
    capability = "rock_smash",
    setup = { badges = BadgeSets.all(), facingActor = treeActor("smash_rock") },
    expect = "ok",
  },
  { capability = "rock_smash", setup = { badges = {} }, expect = "need_badge", reason = "zephyr" },
  { capability = "dig", setup = { badges = BadgeSets.all(), caveMap = true }, expect = "ok" },
  { capability = "dig", setup = { badges = BadgeSets.all() }, expect = "not_here" },
  { capability = "teleport", setup = { badges = BadgeSets.all() }, expect = "ok" },
  {
    capability = "waterfall",
    setup = { badges = BadgeSets.all(), avatarMode = "surfing", facingWaterfall = true },
    expect = "ok",
  },
  {
    capability = "whirlpool",
    setup = { badges = BadgeSets.all(), avatarMode = "surfing", facingWhirlpool = true },
    expect = "ok",
  },
  { capability = "rock_climb", setup = { badges = BadgeSets.all(), climbTile = true }, expect = "ok" },
  { capability = "headbutt", setup = { badges = BadgeSets.all(), headbuttTree = true }, expect = "ok" },
  { capability = "headbutt", setup = { badges = BadgeSets.all() }, expect = "not_here" },
  { capability = "sweet_scent", setup = { badges = BadgeSets.all() }, expect = "ok" },
  { capability = "chatter", setup = { badges = BadgeSets.all() }, expect = "ok" },
}

function T.tests.capability_limits_are_honest_and_closed()
  for _, row in ipairs(CAPABILITY_MATRIX) do
    local merged = {}
    for key, value in pairs(row.setup) do
      if key ~= "caveMap" then
        merged[key] = value
      end
    end
    if row.setup.caveMap == true then
      merged.fieldUse = fieldUse()
      merged.fieldUse.cave = true
      merged.fieldUse.escapeAllowed = true
    end
    local context = FieldMoveContext.capture(sources(merged))
    local decision = FieldMovePolicy.check(row.capability, context)
    local label = row.capability .. " must answer " .. row.expect
    Assert.equal(decision.kind, row.expect, label .. ", got " .. tostring(decision.kind))
    if row.reason ~= nil then
      Assert.equal(decision.badge, row.reason, label .. " names its badge")
    end
  end
end

function T.tests.deferred_items_explain_without_consuming()
  local root = ItemFixture.buildAssetRoot()
  root.items.ITEM_421.partyUse = { kind = "deferred", reason = "form_change" }
  local catalog = ItemCatalog.new(root)
  local bag = HgssBagService.new({ catalog = catalog })
  local facts = BagActionPolicy.fieldFacts(bag, "ITEM_421")
  Assert.equal(facts.useKind, "deferred", "a deferred item keeps its Use entry point")
  Assert.equal(facts.featureReason, "form_change", "a deferred item names its stable limitation")
  local mons = openMons(90211)
  local actions = PartyActions.new({ mons = mons, bag = bag })
  Assert.isTrue(bag:add("ITEM_421", 1), "setup must stock the deferred item")
  local monRevision = mons:partyRevision()
  local bagRevision = bag:revision()
  local outcome = actions:commit({
    kind = "use_item",
    slot = 0,
    partyRevision = monRevision,
    bagRevision = bagRevision,
    item = "ITEM_421",
  })
  Assert.equal(outcome.kind, "feature_unavailable", "a deferred use reports its limit, got " .. tostring(outcome.kind))
  Assert.equal(bag:quantity("ITEM_421"), 1, "a deferred use consumes nothing")
  Assert.equal(mons:partyRevision(), monRevision, "a deferred use publishes no mon state")
  Assert.equal(bag:revision(), bagRevision, "a deferred use publishes no inventory state")
end

local function admissionRuntime(composition, client, readerOverrides)
  local readers = {
    playerData = { profile = { badges = {} } },
    runtimeMap = {
      mapSymbol = "MAP_ROUTE_29",
      mapId = 200,
      fieldData = { fieldUse = fieldUse() },
      effectiveWeatherId = 11,
      coordinateOrigin = { x = 0, z = 0 },
      collision = {
        getLocal = function()
          return nil
        end,
        containsLocal = function()
          return true
        end,
      },
    },
    player = {
      fieldX = 4,
      fieldZ = 5,
      facing = "south",
      isBikeLocked = function()
        return false
      end,
    },
    actors = {
      actorsOf = function()
        return { { actorId = "test:tree", sourceEvent = { obstacleKind = "cut_tree" } } }
      end,
      getPosition = function(_, actorId)
        if actorId == "test:tree" then
          return { fieldX = 4, fieldZ = 6 }
        end
        return nil
      end,
    },
    playerAvatar = {
      status = function()
        return { durableState = "walking" }
      end,
    },
    followingMon = nil,
  }
  for key, item in pairs(readerOverrides or {}) do
    readers[key] = item
  end
  local runtime = setmetatable({
    session = { tick = 41 },
    partyMenu = composition,
    scripts = { client = client },
    playerData = readers.playerData,
    runtimeMap = readers.runtimeMap,
    player = readers.player,
    actors = readers.actors,
    playerAvatar = readers.playerAvatar,
    followingMon = readers.followingMon,
    eventState = FieldEventState.new(),
  }, FieldRuntime)
  runtime.menuComposer = FieldMenuCompositionCoordinator.new(runtime)
  return runtime
end

function T.tests.stale_admission_refusal_never_reaches_the_scheduler()
  local composition = openComposition()
  local calls = 0
  local client = {
    startApplicationScript = function()
      calls = calls + 1
      return "instance-1"
    end,
  }
  -- No badges on the live profile: facts changed since any earlier
  -- check, so the admission recheck refuses on the current record.
  local runtime = admissionRuntime(composition, client)
  local stale = { move = "cut", slot = 0 }
  local ok, err = pcall(runtime._admitFieldAction, runtime, "pokemon.field_move", stale)
  Assert.isFalse(ok, "a stale admission must raise, never return normally")
  Assert.equal(calls, 0, "a refused admission never reaches the scheduler")
  Assert.isFalse(composition.fieldMoves:isBusy(), "a refused admission holds nothing")
  local message = tostring(err)
  Assert.isTrue(
    message:find("_admitFieldAction", 1, true) ~= nil or message:find("admission", 1, true) ~= nil,
    "the refusal names the admission boundary: " .. message
  )
  composition.dispose()
end

function T.tests.rock_smash_and_headbutt_menu_use_runs_their_menu_scripts_with_the_party_slot()
  local composition = openComposition()
  local started = {}
  local client = {
    startApplicationScript = function(_, scriptId, tick, context)
      started[#started + 1] = { scriptId = scriptId, tick = tick, context = context }
      return "instance"
    end,
  }
  local vars = {}
  local rockActors = {
    actorsOf = function()
      return { { actorId = "test:rock", sourceEvent = { obstacleKind = "smash_rock" } } }
    end,
    getPosition = function(_, actorId)
      return actorId == "test:rock" and { fieldX = 4, fieldZ = 6 } or nil
    end,
  }
  local runtime = admissionRuntime(composition, client, {
    playerData = { profile = { badges = BadgeSets.all() } },
    actors = rockActors,
  })
  runtime.scripts.worldState = {
    setVar = function(_, id, value)
      vars[id] = value
    end,
  }
  runtime:_admitFieldAction("pokemon.field_move", { move = "rock_smash", slot = 2 })
  Assert.deepEqual(started[1], {
    scriptId = "common.menu_rock_smash",
    tick = 42,
    context = { selfActor = "test:rock" },
  })
  Assert.equal(vars[0x8000], 2, "the menu script reads its mon slot from the first special variable")
  for id = 0x8001, 0x8003 do
    Assert.equal(vars[id], 0, "FieldMove_SetArgs clears unused special variable " .. string.format("%04X", id))
  end
  Assert.isFalse(composition.fieldMoves:isBusy(), "the menu script owns the operation, not the field-move queue")
  composition.dispose()
end

function T.tests.cut_menu_use_runs_the_retail_script_with_a_fresh_move_argument_record()
  local composition = openComposition()
  local started, vars = {}, {}
  local client = {
    startApplicationScript = function(_, scriptId, tick, context)
      started[#started + 1] = { scriptId = scriptId, tick = tick, context = context }
      return "instance"
    end,
  }
  local runtime = admissionRuntime(composition, client, {
    playerData = { profile = { badges = BadgeSets.all() } },
  })
  runtime.scripts.worldState = {
    setVar = function(_, id, value)
      vars[id] = value
    end,
  }
  runtime:_admitFieldAction("pokemon.field_move", { move = "cut", slot = 2 })
  Assert.deepEqual(started[1], {
    scriptId = "common.menu_cut",
    tick = 42,
    context = { selfActor = "test:tree" },
  })
  Assert.deepEqual(vars, { [0x8000] = 2, [0x8001] = 0, [0x8002] = 0, [0x8003] = 0 })
  Assert.isFalse(composition.fieldMoves:isBusy(), "the retail script owns the move")
  composition.dispose()
end

function T.tests.active_strength_menu_use_starts_its_retail_script_after_eligibility()
  local composition = openComposition({
    worldPorts = worldPorts({
      events = {
        setFlag = function() end,
        isFlagSet = function()
          return true
        end,
      },
    }),
  })
  local started, vars = {}, {}
  local client = {
    startApplicationScript = function(_, scriptId, tick, context)
      started[#started + 1] = { scriptId = scriptId, tick = tick, context = context }
      return "instance"
    end,
  }
  local actors = {
    actorsOf = function()
      return { { actorId = "test:boulder", sourceEvent = { obstacleKind = "strength_boulder" } } }
    end,
    getPosition = function(_, actorId)
      return actorId == "test:boulder" and { fieldX = 4, fieldZ = 6 } or nil
    end,
  }
  local runtime = admissionRuntime(composition, client, {
    playerData = { profile = { badges = BadgeSets.all() } },
    actors = actors,
  })
  runtime.scripts.worldState = {
    setVar = function(_, id, value)
      vars[id] = value
    end,
  }
  runtime:_admitFieldAction("pokemon.field_move", { move = "strength", slot = 0 })
  Assert.deepEqual(started[1], {
    scriptId = "common.menu_strength",
    tick = 42,
    context = { selfActor = "test:boulder" },
  })
  Assert.deepEqual(vars, { [0x8000] = 0, [0x8001] = 0, [0x8002] = 0, [0x8003] = 0 })
  composition.dispose()
end

function T.tests.escape_rope_admission_takes_the_rope_then_runs_the_return_and_refusals_keep_it()
  local function caveMap(allowed)
    local use = fieldUse()
    use.cave = allowed
    use.escapeAllowed = allowed
    return {
      mapSymbol = "MAP_UNION_CAVE_B1F",
      mapId = 201,
      fieldData = { fieldUse = use },
      effectiveWeatherId = 11,
      coordinateOrigin = { x = 0, z = 0 },
      collision = {
        getLocal = function()
          return nil
        end,
        containsLocal = function()
          return true
        end,
      },
    }
  end
  local function attempt(allowed)
    local composition = openComposition()
    local started = {}
    local client = {
      startApplicationScript = function(_, scriptId)
        started[#started + 1] = scriptId
        return "instance"
      end,
    }
    local runtime = admissionRuntime(composition, client, { runtimeMap = caveMap(allowed) })
    local taken = {}
    runtime.bagService = {
      take = function(_, item, quantity)
        taken[#taken + 1] = { item, quantity }
        return true
      end,
    }
    local ok = pcall(runtime._admitFieldAction, runtime, "pokemon.field_move", { move = "escape_rope" })
    local busy = composition.fieldMoves:isBusy()
    composition.fieldMoves:discardPending()
    composition.dispose()
    return ok, taken, started, busy
  end
  local ok, taken, started, busy = attempt(true)
  Assert.isTrue(ok, "an allowed cave admits the rope")
  Assert.deepEqual(taken, { { "ESCAPE_ROPE", 1 } })
  Assert.deepEqual(started, { "runtime.field_move_entry" })
  Assert.isTrue(busy, "the queued request waits for the entry script")
  local refused, keptTaken, refusedStarted = attempt(false)
  Assert.isFalse(refused, "a refused admission raises")
  Assert.deepEqual(keptTaken, {}, "a refusal keeps the rope")
  Assert.deepEqual(refusedStarted, {})
end

-- Direct in-place bag uses admit through their own field action: a spent
-- repel arms the roamer counter and consumes one item, an active repel
-- keeps every item and reports that the effect lingers, flutes set the
-- encounter flute without being consumed, and honey spends one item into
-- the Sweet Scent script. All dialogs run through the new runtime-owned
-- Bag-bank scripts.
function T.tests.direct_repel_use_arms_consumes_and_reports_while_active_use_keeps_everything()
  local composition = openComposition()
  local started, vars = {}, {}
  local client = {
    startApplicationScript = function(_, scriptId, tick)
      started[#started + 1] = { scriptId = scriptId, tick = tick }
      return "instance"
    end,
  }
  local runtime = admissionRuntime(composition, client)
  local HgssRoamerState = require("libs.hgss.src.encounters.HgssRoamerState")
  runtime.roamerState = HgssRoamerState.new({ records = {}, species = {}, maps = {} })
  local bag = openBag()
  Assert.isTrue(bag:add("REPEL", 2), "setup must stock repels")
  Assert.isTrue(bag:add("SUPER_REPEL", 1), "setup must stock the stronger repel")
  runtime.bagService = bag
  runtime.scripts.worldState = {
    setVar = function(_, id, value)
      vars[id] = value
    end,
  }
  runtime:_admitFieldAction("pokemon.field_item", { item = "REPEL" })
  Assert.equal(runtime.roamerState:repelSteps(), 100, "a spent repel arms the full step count")
  Assert.equal(bag:quantity("REPEL"), 1, "an arming use consumes exactly one item")
  Assert.equal(started[1].scriptId, "runtime.repel_use")
  Assert.equal(vars[0x8000], 79, "the dialog names the used repel")
  started, vars = {}, {}
  runtime:_admitFieldAction("pokemon.field_item", { item = "SUPER_REPEL" })
  Assert.equal(runtime.roamerState:repelSteps(), 100, "an active repel is never overwritten")
  Assert.equal(bag:quantity("SUPER_REPEL"), 1, "an active repel consumes nothing")
  Assert.equal(started[1].scriptId, "runtime.repel_active")
  Assert.equal(vars[0x8000], 76, "the refusal names the refused repel")
  composition.dispose()
end

function T.tests.direct_flute_use_sets_the_flute_without_consuming_and_honey_spends_into_scent()
  local composition = openComposition()
  local started, vars = {}, {}
  local client = {
    startApplicationScript = function(_, scriptId, tick)
      started[#started + 1] = { scriptId = scriptId, tick = tick }
      return "instance"
    end,
  }
  local runtime = admissionRuntime(composition, client)
  local HgssRoamerState = require("libs.hgss.src.encounters.HgssRoamerState")
  runtime.roamerState = HgssRoamerState.new({ records = {}, species = {}, maps = {} })
  local bag = openBag()
  Assert.isTrue(bag:add("BLACK_FLUTE", 1), "setup must stock the flute")
  Assert.isTrue(bag:add("HONEY", 2), "setup must stock honey")
  runtime.bagService = bag
  runtime.scripts.worldState = {
    setVar = function(_, id, value)
      vars[id] = value
    end,
  }
  runtime:_admitFieldAction("pokemon.field_item", { item = "BLACK_FLUTE" })
  Assert.equal(runtime.roamerState:flute(), "black", "the flute use sets the encounter flute")
  Assert.equal(bag:quantity("BLACK_FLUTE"), 1, "flutes are never consumed")
  Assert.equal(started[1].scriptId, "runtime.flute_black_use")
  started, vars = {}, {}
  runtime:_admitFieldAction("pokemon.field_item", { item = "HONEY" })
  Assert.equal(bag:quantity("HONEY"), 1, "honey spends exactly one item")
  Assert.equal(vars[0x8000], 0, "the scent reads the lead performer")
  Assert.equal(
    started[1].scriptId,
    "runtime.honey_sweet_scent",
    "honey runs the scent steps under its own gated script"
  )
  local ok, err = pcall(runtime._admitFieldAction, runtime, "pokemon.field_item", { item = "POTION" })
  Assert.isFalse(ok, "a party-targeted item cannot admit as a direct use")
  Assert.isTrue(tostring(err):find("admission", 1, true) ~= nil, "the refusal names the admission boundary")
  composition.dispose()
end

function T.tests.busy_second_request_is_refused_without_touching_the_first()
  local composition = openComposition()
  local first = composition.fieldMoves:queue({
    move = "cut",
    slot = 0,
    context = cutContext(),
  })
  Assert.equal(first.kind, "accepted", "setup must queue, got " .. tostring(first.kind))
  -- Badged live facts: the recheck passes, so the refusal comes from
  -- the held first request rather than eligibility.
  local runtime = admissionRuntime(composition, {
    startApplicationScript = function()
      error("a busy admission must never schedule", 0)
    end,
  }, { playerData = { profile = { badges = BadgeSets.all() } } })
  local ok, err = pcall(runtime._admitFieldAction, runtime, "pokemon.field_move", { move = "cut", slot = 0 })
  Assert.isFalse(ok, "a busy second admission must raise")
  Assert.isTrue(tostring(err):find("busy", 1, true) ~= nil, "the refusal names the held operation: " .. tostring(err))
  Assert.isTrue(composition.fieldMoves:isBusy(), "the first request still holds the runtime")
  composition.fieldMoves:discardPending()
  composition.dispose()
end

local function menuDouble(launchResult, order)
  local launched = false
  return {
    updateFixed = function() end,
    takeResult = function()
      if launched then
        return nil
      end
      launched = true
      return launchResult
    end,
    dispose = function()
      order[#order + 1] = "dispose-menu"
    end,
    cancelPointerCapture = function() end,
    status = function()
      return { open = true }
    end,
  }
end

local function flowChildDouble(result, order)
  local terminal = result
  return {
    updateFixed = function() end,
    takeResult = function()
      local pending = terminal
      terminal = nil
      return pending
    end,
    dispose = function()
      order[#order + 1] = "dispose-child"
    end,
    cancelPointerCapture = function() end,
    status = function()
      return { open = true }
    end,
  }
end

local function hostWithDoubles(menu, child, fieldAction, order)
  local input = {
    beginUi = function()
      order[#order + 1] = "begin-ui"
    end,
    clearUi = function()
      order[#order + 1] = "release-ui"
    end,
  }
  local registry = {
    create = function()
      return child
    end,
  }
  return FieldApplicationHost.new({
    registry = registry,
    menuFactory = function()
      return menu
    end,
    input = input,
    fieldAction = fieldAction,
  })
end

function T.tests.application_child_field_action_admits_before_ui_release()
  local order = {}
  local child =
    flowChildDouble({ kind = "field_action", actionId = "pokemon.field_move", request = { move = "cut" } }, order)
  local menu = menuDouble({ kind = "launch", applicationId = "pokemon", actionId = "vanilla.pokemon" }, order)
  local host = hostWithDoubles(menu, child, function(actionId, request)
    order[#order + 1] = "admit:" .. tostring(actionId) .. ":" .. tostring(request.move)
  end, order)
  Assert.isTrue(host:requestOpen(0), "the menu opens")
  host:updateFixed({})
  Assert.equal(host:status().phase, FieldApplicationHost.PHASES.application, "the launch publishes the child")
  host:updateFixed({})
  Assert.equal(host:status().phase, FieldApplicationHost.PHASES.closed, "an admitted handoff closes the host")
  Assert.equal(order[1], "begin-ui", "the modal lifetime begins first")
  Assert.equal(order[2], "admit:pokemon.field_move:cut", "admission runs before any release")
  Assert.equal(order[#order], "release-ui", "UI releases last")
  local releases = 0
  for _, entry in ipairs(order) do
    if entry == "release-ui" then
      releases = releases + 1
    end
  end
  Assert.equal(releases, 1, "the modal lifetime releases exactly once")
end

function T.tests.unexpected_admission_errors_follow_the_host_failure_path()
  local order = {}
  local marker = {}
  local child =
    flowChildDouble({ kind = "field_action", actionId = "pokemon.field_move", request = { move = "cut" } }, order)
  local menu = menuDouble({ kind = "launch", applicationId = "pokemon", actionId = "vanilla.pokemon" }, order)
  local host = hostWithDoubles(menu, child, function()
    error(marker, 0)
  end, order)
  Assert.isTrue(host:requestOpen(0), "the menu opens")
  host:updateFixed({})
  host:updateFixed({})
  Assert.equal(host:status().phase, FieldApplicationHost.PHASES.failed, "an admission error fails the host")
  Assert.isTrue(host:error() == marker, "the original admission error propagates")
end

function T.tests.save_capture_is_denied_while_a_field_operation_is_pending()
  local PlayTime = require("libs.hgss.src.save.PlayTime")
  local composition = openComposition()
  local queued = composition.fieldMoves:queue({
    move = "cut",
    slot = 0,
    context = cutContext(),
  })
  Assert.equal(queued.kind, "accepted", "setup must queue, got " .. tostring(queued.kind))
  local runtime = setmetatable({
    game = { saveId = "save-wiring", versionId = "heartgold" },
    saveId = "save-wiring",
    versionId = "heartgold",
    playerData = {
      profile = { name = "GOLD", gender = 0, trainerId = 1, money = 3000, badges = {} },
      options = { textSpeed = "mid", textFrame = 0 },
    },
    fieldTravel = require("libs.hgss.src.field.FieldTravelState").new({ lastHealSpawn = "SPAWN_NEW_BARK" }),
    fashionCase = require("libs.hgss.src.save.FashionCaseState").new(
      require("libs.hgss.src.save.FashionCaseState").empty()
    ),
    sysInfo = require("libs.hgss.src.save.SysInfoState").empty(),
    fieldPoison = require("libs.hgss.src.save.FieldPoisonSave").initial(),
    fieldFriendship = require("libs.hgss.src.save.FieldFriendshipSave").initial(),
    session = {
      tick = 42,
      player = { motion = "idle", fieldX = 1, fieldZ = 2, worldY = 0, surfaceId = 1, facing = "south" },
      currentMap = { mapId = 60, terrainDependencyHash = "terrain-test", effectiveWeatherId = 11 },
    },
    scripts = {
      worldState = {
        capture = function(_, objects)
          return { flags = {}, variables = {}, objects = objects, rng = { state = 1, calls = 2 } }
        end,
      },
      scheduler = {},
    },
    actors = {
      captureObjects = function()
        return { schema = "g4-field-objects-v1", rng = { state = 7, calls = 3 }, actors = {} }
      end,
    },
    auxiliaryFieldUi = {
      capture = function()
        return {}
      end,
    },
    audio = nil,
    playTime = PlayTime.new(17),
    monService = {
      capture = function()
        return require("libs.mons.src.MonsSave").empty(7)
      end,
    },
    bagService = {
      capture = function()
        return require("libs.hgss.src.save.BagSave").empty()
      end,
    },
    partyMenu = composition,
  }, FieldRuntime)
  runtime.battleCoordinator = FieldBattleCoordinator.new(runtime)
  runtime.saveCoordinator = FieldSaveCoordinator.new(runtime)
  local record, reason = runtime:captureGameSave()
  Assert.isNil(record, "a pending field operation denies capture")
  Assert.isTrue(type(reason) == "string" and reason ~= "", "the denial explains itself")
  composition.fieldMoves:discardPending()
  composition.dispose()
end

function T.tests.save_capture_is_denied_while_a_pc_application_owns_field_ui()
  local runtime = setmetatable({
    session = {
      player = { motion = "idle" },
      transition = { phase = "idle" },
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
    },
    pcApplicationHost = {
      isActive = function()
        return true
      end,
    },
  }, FieldRuntime)
  runtime.battleCoordinator = FieldBattleCoordinator.new(runtime)
  runtime.saveCoordinator = FieldSaveCoordinator.new(runtime)
  local record, reason = runtime:captureGameSave()
  Assert.isNil(record, "an open PC application cannot publish a partial snapshot")
  Assert.isTrue(type(reason) == "string" and reason ~= "", "the denial explains itself")
end

function T.tests.context_free_cancel_marks_state_and_disposal_releases_once()
  local composition = openComposition()
  local state = { plan = { kind = "cut", phase = "acknowledge", ticksLeft = 3, committed = false } }
  FieldMoveTask.cancel(state, "test-teardown", nil)
  Assert.equal(state.cancelled, "test-teardown", "a context-free cancel marks the serializable state")
  composition.dispose()
  composition.dispose()
  Assert.isFalse(composition.fieldMoves:isBusy(), "repeated disposal never repolls work")
end

function T.tests.field_menu_coordinator_passes_its_runtime_mailbox_and_loaded_pc_manifest()
  local deps = compositionDeps()
  local mailbox = Mailbox.new()
  local pcManifest = pcManifest()
  local cutInManifest = {
    schema = FieldMoveCutInBannerAssetCache.SCHEMA,
    reference = {
      width = FieldMoveCutInBannerAssetCache.BANNER_WIDTH,
      height = FieldMoveCutInBannerAssetCache.BANNER_HEIGHT,
    },
    assets = {
      banner = {
        image = "assets/generated/field/cutin-banner/banner.png",
        width = FieldMoveCutInBannerAssetCache.BANNER_WIDTH,
        height = FieldMoveCutInBannerAssetCache.BANNER_HEIGHT,
      },
    },
    banner = "banner",
    paletteSlot = FieldMoveCutInBannerAssetCache.PALETTE_SLOT,
  }
  local cacheFs = {
    loadLua = function(_, path)
      if path == FieldMoveCutInBannerAssetCache.manifestPath() then
        return cutInManifest
      end
      return nil
    end,
  }
  local originalPcLoad, originalBagLoad, originalPartyLoad, originalSummaryLoad =
    PcCache.loadManifest, BagCache.loadManifest, PartyCache.loadManifest, SummaryCache.loadManifest
  local seenPcFs
  PcCache.loadManifest = function(fs)
    seenPcFs = fs
    return pcManifest
  end
  BagCache.loadManifest = function(fs)
    Assert.equal(fs, cacheFs, "Bag assets use the requested version cache")
    return deps.bagManifest
  end
  PartyCache.loadManifest = function(fs)
    Assert.equal(fs, cacheFs, "Party assets use the requested version cache")
    return deps.partyManifest
  end
  SummaryCache.loadManifest = function(fs)
    Assert.equal(fs, cacheFs, "Summary assets use the requested version cache")
    return SummaryPresentationFixture.manifest()
  end
  local runtime = {
    avatar = { gender = 0 },
    transition = {},
    screenFade = require("libs.hgss.src.transition.FieldScriptScreenFade").new(),
    fieldTravel = require("libs.hgss.src.field.FieldTravelState").new({ lastHealSpawn = "SPAWN_NEW_BARK" }),
    mapLoader = {
      requestLocation = function() end,
      beginLoad = function() end,
    },
    runtimeMap = { mapSymbol = "MAP_ROUTE_29", mapId = 200, fieldData = { fieldUse = {} } },
    actors = deps.worldPorts.actors,
    eventState = deps.worldPorts.events,
    playerData = { profile = deps.worldPorts.profile, options = { textSpeed = "mid" } },
    player = {},
    playerAvatar = {},
    followingMon = {},
    presentationDisplay = stubMeasurement(),
    versionId = "heartgold",
    derivedAssets = deps.derivedAssets,
    fontDef = { charmap = CatalogFixture.CHARMAP },
    monService = deps.mons,
    bagService = deps.bag,
    easyChatCatalog = {
      template = function()
        return nil
      end,
      messageStatus = function()
        return "invalid"
      end,
      expandMessage = function()
        error("no expansion in wiring tests", 0)
      end,
    },
    gameStats = require("libs.hgss.src.mons.GameStats").new({ species = { CHIKORITA = true } }),
    monLanguage = "english",
    mailbox = mailbox,
    photoAlbum = PhotoAlbum.new(),
    bagCursor = deps.bagCursor,
    itemCatalog = deps.itemCatalog,
    monCatalog = deps.monCatalog,
    uiManifest = deps.uiManifest,
    _partyIconPreparation = { prepare = deps.prepareIcons, cancel = deps.cancelIconPreparation },
    applyAvatarTransitions = function() end,
  }
  local coordinator = FieldMenuCompositionCoordinator.new(runtime)
  coordinator.menuFieldSources = function()
    return deps.contextSources
  end
  coordinator.menuPlayerPort = function()
    return deps.worldPorts.player
  end
  local ok, message = pcall(function()
    coordinator:composePartyMenu(cacheFs)
    Assert.equal(seenPcFs, cacheFs, "the production composition validates PC assets through its version cache")
    local child = runtime.partyMenu.makeMailboxChild()
    Assert.equal(child.mailbox, mailbox, "the child borrows the runtime Mailbox owner")
    Assert.equal(child.manifest, pcManifest, "the child receives PcCache's validated manifest")
    child:dispose()
    runtime.partyMenu.dispose()
  end)
  PcCache.loadManifest, BagCache.loadManifest, PartyCache.loadManifest, SummaryCache.loadManifest =
    originalPcLoad, originalBagLoad, originalPartyLoad, originalSummaryLoad
  if not ok then
    error(message, 0)
  end
end

return T
