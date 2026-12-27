-- Bounded Pokemon menu flow over real children: Bag/Party/Summary round
-- trips with real services, real borrowed cursor, real generated party
-- manifest (version-gated like the script selection host), synthetic bag
-- and summary manifests, and a contract-double field port. Covers page
-- routing, value-only continuations, stale identity, terminal field
-- output, and non-destructive construction failure with single disposal.

local Assert = require("tests.support.Assert")
local BagCursor = require("libs.hgss.src.items.BagCursor")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local GameVersion = require("romdump.src.source.GameVersion")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local ItemFixture = require("libs.items.tests.item_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local PartyActions = require("libs.hgss.src.field.PartyActions")
local MailActions = require("libs.hgss.src.field.MailActions")
local Mailbox = require("libs.hgss.src.save.Mailbox")
local PartyCache = require("libs.assets.src.PartyCache")
local RomImporter = require("romdump.src.source.RomImporter")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local FLOW_MODULE = "game.hgss.src.field.PartyMenuFlow"

local T =
  { metadata = { capabilities = { "rom_dump", "derived_assets" }, derivedAssets = { "party:global" } }, tests = {} }

local POCKETS = { "items", "medicine", "balls", "tmhm", "berries", "mail", "battle_items", "key_items" }

local function requireFlow()
  local ok, flowModule = pcall(require, FLOW_MODULE)
  Assert.isTrue(ok, "the menu flow owns one active child: " .. tostring(flowModule))
  return assert(flowModule)
end

local function readyVersions()
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      local cacheFs = GeneratedCacheFixture.reader(versionId)
      local marker = cacheFs:read(PartyCache.markerPath())
      if marker ~= nil and PartyCache.isReady(cacheFs, marker) then
        versions[#versions + 1] = versionId
      end
    end
  end
  return versions
end

local function openMons(seed)
  local catalog = CatalogFixture.makeCatalog()
  return HgssMonService.new({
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
end

local function give(service, species)
  Assert.isTrue(
    service:giveMon({
      species = species,
      level = 5,
      heldItem = "NONE",
      form = 0,
      location = 7,
      date = CatalogFixture.metDate(),
    }),
    "setup gift must enter the party"
  )
end

local function openBag()
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  return bag
end

local function bagManifest()
  local tabs = {}
  for index = 0, 7 do
    tabs[index + 1] = { x = index * 32, y = 0, width = 32, height = 32 }
  end
  local slots = {}
  local shapes = {
    { { 0, 32, 128, 42 }, { 48, 56 } },
    { { 128, 32, 128, 42 }, { 176, 56 } },
    { { 0, 74, 128, 44 }, { 48, 96 } },
    { { 128, 74, 128, 44 }, { 176, 96 } },
    { { 0, 118, 128, 36 }, { 48, 136 } },
    { { 128, 118, 128, 36 }, { 176, 136 } },
  }
  for index, shape in ipairs(shapes) do
    slots[index] = {
      rect = { x = shape[1][1], y = shape[1][2], width = shape[1][3], height = shape[1][4] },
      iconCenter = { x = shape[2][1], y = shape[2][2] },
    }
  end
  local states = {}
  for _, pocket in ipairs(POCKETS) do
    states[#states + 1] =
      { pocket = pocket, pose = "pocket." .. pocket .. ".pose", pattern = "pocket." .. pocket .. ".pattern" }
  end
  local function framingRecord(angleXDegrees, angleYDegrees, distance, modelY)
    return { angleXDegrees = angleXDegrees, angleYDegrees = angleYDegrees, distance = distance, modelY = modelY }
  end
  local function pocketRecords(base)
    local records = {}
    for index, pocket in ipairs(POCKETS) do
      records[pocket] = framingRecord(base + index, base + 2 * index, 100 + 10 * index, 5 + index)
    end
    return records
  end
  return {
    hero = {
      animations = {
        states = states,
        material = { male = "bag.male.material", female = "bag.female.material" },
      },
      presentation = {
        framing = {
          transitionTicks = 7,
          baseline = { male = framingRecord(0, 0, 100, 5), female = framingRecord(1, 1, 110, 6) },
          byGender = { male = pocketRecords(10), female = pocketRecords(20) },
        },
      },
    },
    interactive = {
      pocketTabs = { rects = tabs },
      itemSlots = { slots = slots },
      pageIndicator = { rect = { x = 80, y = 168, width = 56, height = 16 }, textAt = { x = 0, y = 0 } },
      pageArrows = {
        previous = {
          visual = { image = "bag/page-arrow-previous", width = 16, height = 16 },
          center = { x = 24, y = 176 },
          hitRect = { x = 0, y = 168, width = 40, height = 24 },
        },
        next = {
          visual = { image = "bag/page-arrow-next", width = 16, height = 16 },
          center = { x = 64, y = 176 },
          hitRect = { x = 40, y = 168, width = 40, height = 24 },
        },
      },
      cancel = {
        rect = { x = 192, y = 168, width = 64, height = 24 },
        textRect = { x = 192, y = 168, width = 56, height = 16 },
        labelRect = { x = 200, y = 168, width = 48, height = 16 },
      },
      selectionEntry = { totalTicks = 3 },
      text = {
        actions = {
          toss = "TOSS",
          move = "MOVE",
          register = "REGISTER",
          unregister = "DESELECT",
          cancel = "CANCEL",
          confirm = "YES",
          use = "USE",
          give = "GIVE",
        },
        selectedItem = {
          segments = {
            { kind = "text", value = "The " },
            { kind = "item" },
            { kind = "text", value = " is selected." },
          },
        },
        movePrompt = {
          segments = {
            { kind = "text", value = "Move " },
            { kind = "item" },
            { kind = "text", value = "?" },
          },
        },
        tmBoot = { segments = { { kind = "text", value = "Booted up a TM." } } },
        hmBoot = { segments = { { kind = "text", value = "Booted up an HM." } } },
        teachConfirm = {
          segments = {
            { kind = "text", value = "It contained\n" },
            { kind = "move" },
            { kind = "text", value = ".\rTeach " },
            { kind = "move" },
            { kind = "text", value = "\nto a Pokémon?" },
          },
        },
        tossConfirm = {
          segments = {
            { kind = "text", value = "Toss " },
            { kind = "quantity" },
            { kind = "text", value = " " },
            { kind = "item" },
            { kind = "text", value = "?" },
          },
        },
        tossResult = {
          segments = {
            { kind = "text", value = "Threw away " },
            { kind = "quantity" },
            { kind = "text", value = " " },
            { kind = "item" },
            { kind = "text", value = "." },
          },
        },
        escapeRopeHaveFollower = { segments = { { kind = "text", value = "with you" } } },
        escapeRopeNotNow = { segments = { { kind = "text", value = "not now" } } },
        escapeRopeNotHere = {
          segments = {
            { kind = "text", value = "words echoed... " },
            { kind = "player" },
            { kind = "text", value = "! But not now." },
          },
        },
      },
      feedback = { totalTicks = 4 },
      moveTransition = { unchanged = { totalTicks = 3 }, changed = { totalTicks = 5 } },
      overlays = {
        descriptionFallback = {
          frame = { x = 0, y = 144, width = 256, height = 48 },
          textRect = { x = 20, y = 144, width = 236, height = 48 },
        },
        tossPrompt = { x = 200, y = 48, shape = "compact", initialSelection = "yes" },
        actionMenu = {
          slots = {
            { hitRect = { x = 8, y = 136, width = 80, height = 16 } },
            { hitRect = { x = 104, y = 136, width = 80, height = 16 } },
            { hitRect = { x = 8, y = 168, width = 80, height = 16 } },
            { hitRect = { x = 104, y = 168, width = 80, height = 16 } },
          },
        },
        quantity = {
          controls = {
            { delta = 100, role = "increment", hitRect = { x = 0, y = 128, width = 32, height = 32 } },
            { delta = 10, role = "increment", hitRect = { x = 32, y = 128, width = 32, height = 32 } },
            { delta = 1, role = "increment", hitRect = { x = 64, y = 128, width = 32, height = 32 } },
            { delta = -100, role = "decrement", hitRect = { x = 0, y = 160, width = 32, height = 32 } },
            { delta = -10, role = "decrement", hitRect = { x = 32, y = 160, width = 32, height = 32 } },
            { delta = -1, role = "decrement", hitRect = { x = 64, y = 160, width = 32, height = 32 } },
          },
          pressTicks = 2,
          cancelHitRect = { x = 178, y = 168, width = 78, height = 24 },
          confirm = { hitRect = { x = 112, y = 160, width = 64, height = 32 } },
        },
      },
    },
  }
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
    signature = "menu-flow-test:256x192",
  }
end

local function recordingIcons()
  local calls = { prepared = {}, cancels = 0 }
  local function prepare(iconKeys)
    local snapshot = {}
    for index, key in ipairs(iconKeys) do
      snapshot[index] = key
    end
    calls.prepared[#calls.prepared + 1] = snapshot
    return true, nil
  end
  local function cancel()
    calls.cancels = calls.cancels + 1
  end
  return { prepare = prepare, cancel = cancel, calls = calls }
end

local function openFlow(Flow, opts)
  local mailbox = Mailbox.new()
  local pcManifest = { mail = { stationery = {} } }
  return Flow.new({
    root = opts.root or "bag",
    mons = assert(opts.mons, "the flow borrows the mon service"),
    bag = assert(opts.bag, "the flow borrows the bag service"),
    bagCursor = assert(opts.bagCursor, "the flow borrows the bag cursor"),
    partyActions = assert(opts.partyActions, "the flow borrows the action coordinator"),
    mailActions = MailActions.new({
      mons = opts.mons,
      mailbox = mailbox,
      bag = opts.bag,
      manifest = pcManifest,
    }),
    mailbox = mailbox,
    makeMailComposer = function()
      error("flow tests open no Mail composer", 0)
    end,
    prepareMail = function()
      return true
    end,
    pcManifest = pcManifest,
    evolutionWorld = function()
      return { timeOfDay = "day" }
    end,
    makeEvolutionScene = opts.makeEvolutionScene or function()
      error("flow tests open no evolution scene", 0)
    end,
    fieldMoves = opts.fieldMoves or {
      check = function(_)
        return { kind = "ok" }
      end,
    },
    assets = {
      bagManifest = bagManifest(),
      partyManifest = assert(opts.partyManifest, "the flow borrows the party manifest"),
      uiManifest = FieldUiFixture.manifest(),
      monCatalog = opts.monCatalog or {
        moveByNativeId = function()
          error("test catalog lookup is not exercised", 0)
        end,
      },
      itemCatalog = opts.bag:catalog(),
      summaryManifest = opts.summary and opts.summary.manifest,
      heroGender = "male",
      playerName = "TESTER",
    },
    summaryContext = opts.summary and opts.summary.context,
    readSummaryNavigation = opts.summary and opts.summary.readNavigation,
    acquireSummaryPreparation = opts.summary and opts.summary.acquirePreparation,
    measureDisplay = stubMeasurement,
    prepareIcons = assert(opts.prepareIcons, "the flow test supplies icon preparation"),
    cancelIconPreparation = assert(opts.cancelIconPreparation, "the flow test supplies preparation release"),
    textPolicy = { interGlyphDelay = 0, glyphBudget = 512, abAcceleration = true },
  })
end

local function liveComposition(versionId, root)
  local Flow = requireFlow()
  local mons = openMons(0xF1000001)
  give(mons, "CHIKORITA")
  give(mons, "TOTODILE")
  local bag = openBag()
  local cursor = BagCursor.new()
  local actions = PartyActions.new({ mons = mons, bag = bag })
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local icons = recordingIcons()
  local flow = openFlow(Flow, {
    root = root,
    mons = mons,
    bag = bag,
    bagCursor = cursor,
    partyActions = actions,
    partyManifest = PartyCache.loadManifest(cacheFs),
    prepareIcons = icons.prepare,
    cancelIconPreparation = icons.cancel,
  })
  return { flow = flow, mons = mons, bag = bag, cursor = cursor, actions = actions, Flow = Flow, icons = icons }
end

local BAG_GRID = {
  [0] = { up = 2, down = 2, left = 1, right = 1 },
  [1] = { up = 3, down = 3, left = 0, right = 0 },
  [2] = { up = 0, down = 0, left = 4, right = 3 },
  [3] = { up = 1, down = 1, left = 2, right = 4 },
  [4] = { up = 4, down = 4, left = 3, right = 2 },
}

local function liveStatus(rig)
  local status = rig.flow:status()
  Assert.isTrue(status.open, "the flow stays open through the route")
  return status
end

local function drive(rig, events)
  local before = rig.flow:status()
  if before.transition ~= nil and before.transition.phase == "app_exit" and before.transition.step == 6 then
    rig.flow:updateFixed({})
    before = rig.flow:status()
  end
  if #events > 0 and before.transition == nil and before.child ~= nil and before.child.phase == "opening" then
    for _ = 1, 16 do
      if rig.flow:status().child.phase == "interactive" then
        break
      end
      rig.flow:updateFixed({})
    end
    rig.flow:updateFixed({})
    rig.flow:updateFixed({})
  end
  rig.flow:updateFixed(events)
  for _ = 1, 6 do
    if rig.flow:status().transition == nil then
      break
    end
    rig.flow:updateFixed({})
  end
  local after = rig.flow:status()
  if after.transition ~= nil and after.transition.phase == "app_exit" and after.transition.step == 6 then
    rig.flow:updateFixed({})
    after = rig.flow:status()
  end
  return liveStatus(rig)
end

local function settleBagOpening(rig)
  for _ = 1, 18 do
    local status = liveStatus(rig)
    if status.transition == nil and status.child ~= nil and status.child.phase == "interactive" then
      rig.flow:updateFixed({})
      rig.flow:updateFixed({})
      return
    end
    rig.flow:updateFixed({})
  end
  error("the Bag opening did not hand input to its interactive phase", 0)
end

local function driveUntil(rig, label, maxSteps, predicate)
  for _ = 1, maxSteps do
    local status = liveStatus(rig)
    if predicate(status) then
      return status
    end
    rig.flow:updateFixed({})
  end
  local status = rig.flow:status()
  error(
    "the flow never reaches "
      .. label
      .. "; page="
      .. tostring(status.page)
      .. "; child state="
      .. tostring(status.child and status.child.state),
    0
  )
end

local function recordChildLifecycle(child)
  local record = { disposals = 0, nonEmptyUpdates = 0 }
  local updateFixed = child.updateFixed
  local dispose = child.dispose
  child.updateFixed = function(self, events)
    if #events > 0 then
      record.nonEmptyUpdates = record.nonEmptyUpdates + 1
    end
    return updateFixed(self, events)
  end
  child.dispose = function(self)
    record.disposals = record.disposals + 1
    return dispose(self)
  end
  return record
end

-- Confirming a browsed item parks in the source selection entry before the
-- stable action menu opens: settle the generated transition clock before
-- callers read the action state or its actions.
local function driveToActionMenu(rig)
  return driveUntil(rig, "the stable action menu", 30, function(current)
    return current.child ~= nil and current.child.state == "action_menu"
  end)
end

local function driveToAction(rig, id)
  driveToActionMenu(rig)
  for _ = 1, 8 do
    local status = liveStatus(rig)
    local child = assert(status.child, "the action menu stays open")
    local target = nil
    for _, action in ipairs(assert(child.actions, "the menu lists actions")) do
      if action.id == id then
        target = action.slot
      end
    end
    Assert.notNil(target, "the menu must offer " .. id)
    if child.actionNode == target then
      drive(rig, { { type = "confirm" } })
      -- Activation latches behind feedback before the semantic transition
      -- runs, so settle until the menu leaves or the flow changes pages.
      return driveUntil(rig, "the chosen action", 60, function(current)
        return current.page ~= "bag_browse"
          or (current.child ~= nil and current.child.state == "machine_use")
      end)
    end
    local node = assert(child.actionNode, "the menu exposes its node")
    local queue = { { node = node, path = {} } }
    local seen = { [node] = true }
    local path = nil
    local head = 1
    while head <= #queue and path == nil do
      local current = queue[head]
      head = head + 1
      for _, direction in ipairs({ "up", "down", "left", "right" }) do
        local nextNode = BAG_GRID[current.node][direction]
        if not seen[nextNode] then
          local nextPath = {}
          for index, step in ipairs(current.path) do
            nextPath[index] = step
          end
          nextPath[#nextPath + 1] = direction
          if nextNode == target then
            path = nextPath
            break
          end
          seen[nextNode] = true
          queue[#queue + 1] = { node = nextNode, path = nextPath }
        end
      end
    end
    local direction = assert(path and path[1], "the action node must be reachable")
    drive(rig, { { type = "navigate", direction = direction } })
  end
  error("the action menu never selects " .. id, 0)
end

-- Fresh party children reveal before accepting input: after any arrival
-- on a party page, wait out the reveal plus its handover/settling ticks
-- so driven input acts. Bag pages return immediately.
local function settleParty(rig)
  local status = liveStatus(rig)
  if type(status.page) ~= "string" or status.page:sub(1, 5) ~= "party" then
    return status
  end
  status = driveUntil(rig, "the party reveal", 30, function(current)
    local child = current.child
    return child ~= nil and child.phase == "interactive"
  end)
  drive(rig, {})
  return drive(rig, {})
end

local function partyChild(status)
  return assert(status.child, "the party page carries its child status")
end

local function drivePartyMenu(rig, kind)
  for _ = 1, 40 do
    local status = liveStatus(rig)
    local child = partyChild(status)
    local menu = assert(child.menu, "the party menu must be open")
    local index = nil
    for position, entry in ipairs(menu) do
      if entry.kind == kind then
        index = position
      end
    end
    Assert.notNil(index, "the party menu must offer " .. kind)
    if (child.menuIndex or 0) == index then
      -- Menu activation rides the visual press cadence before its single
      -- dispatch: settle the gate so callers read the dispatched submenu
      -- or intent state instead of the armed menu.
      drive(rig, { { type = "confirm" } })
      local dispatched = driveUntil(rig, "the gated menu dispatch", 10, function(current)
        local dispatched = partyChild(current)
        return dispatched.menuPress == nil and (dispatched.menu ~= menu or dispatched.state ~= "context")
      end)
      if kind == "give" then
        return driveUntil(rig, "the held-item picker", 30, function(current)
          return current.page == "bag_pick_held"
        end)
      end
      return dispatched
    end
    local direction = (child.menuIndex or 0) < index and "down" or "up"
    drive(rig, { { type = "navigate", direction = direction } })
  end
  error("the party menu never selects " .. kind, 0)
end

-- Opens the ordinary Item submenu over slot zero and answers its entry
-- kinds in display order. Slot zero carries the focused mon on a fresh
-- browse page, so no cursor travel is needed before opening the menu.
local function itemSubmenuKinds(rig)
  local status = drive(rig, {})
  status = settleParty(rig)
  status = drive(rig, { { type = "confirm" } })
  status = drivePartyMenu(rig, "item")
  local submenu = assert(partyChild(status).menu, "the item entry opens its submenu")
  local kinds = {}
  for _, entry in ipairs(submenu) do
    kinds[#kinds + 1] = assert(entry.kind, "submenu entries carry their kind")
  end
  return kinds
end

-- Stocks the bag and hands one item to an empty holder through the real
-- action owner, so the journey starts from an occupied holder.
local function occupyHolder(rig, slot, itemKey)
  Assert.isTrue(rig.bag:add(itemKey, 1), "the setup stock must enter the bag")
  local outcome = rig.actions:commit({
    kind = "give",
    slot = slot,
    partyRevision = rig.mons:partyRevision(),
    bagRevision = rig.bag:revision(),
    item = itemKey,
  })
  Assert.equal(outcome.kind, "changed", "the setup give must publish onto the empty holder")
end

-- The Party child owns the replacement text, prompt, and result. Bag
-- callers return only after feedback; Party callers remain in that child.
local function openPartyPrompt(rig)
  settleParty(rig)
  for _ = 1, 60 do
    local status = liveStatus(rig)
    local child = status.child
    if child ~= nil and child.state == "confirm" and child.prompt ~= nil then
      return status
    end
    if child ~= nil and child.state == "message" then
      drive(rig, { { type = "confirm" } })
    else
      rig.flow:updateFixed({})
    end
  end
  error("the party replacement prompt never opened", 0)
end

local function answerYes(rig)
  openPartyPrompt(rig)
  drive(rig, { { type = "confirm" } })
  local status = driveUntil(rig, "the held-item result or safe Bag return", 60, function(current)
    return current.page == "bag_browse" or (current.child ~= nil and current.child.state == "message")
  end)
  if status.page == "bag_browse" then
    return status
  end
  status = drive(rig, { { type = "confirm" } })
  if status.page == "party_browse" then
    return driveUntil(rig, "ordinary Party browse", 10, function(current)
      return current.child ~= nil and current.child.state == "browse"
    end)
  end
  return driveUntil(rig, "the originating Bag", 30, function(current)
    return current.page == "bag_browse"
  end)
end

local function answerNo(rig)
  openPartyPrompt(rig)
  drive(rig, { { type = "navigate", direction = "down" } })
  drive(rig, { { type = "confirm" } })
  local status = driveUntil(rig, "the declined held-item return", 60, function(current)
    return current.page == "bag_browse" or current.page == "party_browse"
  end)
  if status.page == "party_browse" then
    return driveUntil(rig, "ordinary Party browse", 10, function(current)
      return current.child ~= nil and current.child.state == "browse"
    end)
  end
  return status
end

local function injureLead(rig, amount)
  local mon = rig.mons:partyMon(0)
  local maxHp = rig.mons:derive(mon).maxHp
  Assert.isTrue(maxHp > amount, "the injured fixture needs headroom")
  mon.condition.currentHp = maxHp - amount
  local revision = rig.mons:partyRevision()
  local preparation, reason = rig.mons:preparePartyChanges(revision, { { slot = 0, mon = mon } })
  Assert.isNil(reason, "injury staging must prepare cleanly")
  assert(preparation).publish()
  return maxHp
end

function T.tests.item_submenu_always_lists_give_take_quit_in_order(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "party")
    Assert.deepEqual(
      itemSubmenuKinds(rig),
      { "give", "take", "quit" },
      "an empty holder still exposes Take between Give and Quit"
    )
    rig.flow:dispose()
    local held = liveComposition(versionId, "party")
    occupyHolder(held, 0, "CHERI_BERRY")
    Assert.deepEqual(
      itemSubmenuKinds(held),
      { "give", "take", "quit" },
      "a holder keeps Give, Take, Quit in the same order"
    )
    held.flow:dispose()
  end
end

function T.tests.empty_take_reports_the_generated_template_without_mutation(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "party")
    local partyRevision = rig.mons:partyRevision()
    local bagRevision = rig.bag:revision()
    local status = drive(rig, {})
    status = settleParty(rig)
    status = drive(rig, { { type = "confirm" } })
    status = drivePartyMenu(rig, "item")
    status = drivePartyMenu(rig, "take")
    local child = partyChild(status)
    Assert.equal(child.state, "message", "an empty Take answers with its message")
    local message = child.message
    Assert.equal(type(message), "table", "an empty Take renders the generated template")
    Assert.equal(message.templateKey, "takeNoItem", "an empty Take shows the empty-take template")
    Assert.equal(
      message.displayName,
      assert(child.view, "the party child carries its view").slots[1].displayName,
      "an empty Take names the acting mon the party screen shows"
    )
    Assert.equal(rig.mons:partyMon(0).heldItem, "NONE", "an empty Take holds nothing new")
    Assert.equal(rig.mons:partyRevision(), partyRevision, "an empty Take publishes no party revision")
    Assert.equal(rig.bag:revision(), bagRevision, "an empty Take publishes no bag revision")
    Assert.isNil(rig.flow:takeResult(), "an empty Take reports no terminal result")
    status = drive(rig, { { type = "confirm" } })
    status = driveUntil(rig, "the dismissed message", 30, function(current)
      return partyChild(current).state == "browse"
    end)
    Assert.equal(status.page, "party_browse", "dismissal stays on party browse")
    Assert.equal(partyChild(status).cursorNode, 0, "dismissal refocuses the same slot")
    Assert.isNil(rig.flow:takeResult(), "dismissal reports no terminal result")
    rig.flow:dispose()
  end
end

function T.tests.bag_root_opens_on_the_borrowed_cursor(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    Assert.isTrue(rig.bag:add("POTION", 3), "the fixture must stock potions")
    rig.cursor:setPocket("medicine")
    local status = drive(rig, {})
    Assert.equal(status.root, "bag", "the flow remembers its root")
    Assert.equal(status.page, "bag_browse", "a bag root opens the bag browse page")
    Assert.equal(status.child.pocket, "medicine", "the bag opens on the borrowed cursor pocket")
    Assert.isNil(rig.flow:takeResult(), "opening reports no terminal result")
    rig.flow:dispose()
  end
end

function T.tests.bag_use_heals_once_and_returns_to_bag(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    local maxHp = injureLead(rig, 10)
    Assert.isTrue(rig.bag:add("POTION", 3), "the fixture must stock potions")
    rig.cursor:setPocket("medicine")
    rig.cursor:setPosition("medicine", 0)
    local partyRevision = rig.mons:partyRevision()

    local status = drive(rig, {})
    Assert.equal(
      status.child.selected and status.child.selected.item,
      "POTION",
      "the borrowed position selects the potion"
    )
    status = drive(rig, { { type = "confirm" } })
    status = driveToActionMenu(rig)
    Assert.equal(status.child.state, "action_menu", "confirming opens the action menu")
    local useSlot = nil
    for _, action in ipairs(assert(status.child.actions, "the menu lists actions")) do
      if action.id == "use" then
        useSlot = action.slot
      end
    end
    Assert.equal(useSlot, 0, "Use rides the source slot zero")
    status = driveToAction(rig, "use")
    Assert.equal(status.page, "party_item_target", "choosing Use opens the party target page")
    status = settleParty(rig)
    status = drive(rig, { { type = "confirm" } })
    Assert.equal(rig.mons:partyMon(0).condition.currentHp, maxHp, "confirming the lead heals it once")
    Assert.equal(rig.bag:quantity("POTION"), 2, "exactly one potion is consumed")
    Assert.isTrue(rig.mons:partyRevision() == partyRevision + 1, "one revision publishes the healing")
    -- Retail item use animates the bar 1 HP per tick with the recovery
    -- sound before its message (party_menu_items.c HPRestore): settle the
    -- anim, acknowledge the restoration copy, then return to the bag.
    status = driveUntil(rig, "the restoration message", 30, function(current)
      return current.page == "party_item_target" and partyChild(current).state == "message"
    end)
    local healedMessage = partyChild(status).message
    Assert.equal(type(healedMessage), "table", "the heal shows its generated message")
    Assert.equal(healedMessage.templateKey, "hpRestored", "the heal names its restoration copy")
    status = drive(rig, { { type = "confirm" } })
    -- Retail exits the party menu once the restoration copy is
    -- acknowledged (party_menu_items.c WaitTextPrinterThenExit): the flow
    -- returns straight to the originating bag with no extra cancel.
    status = driveUntil(rig, "the originating bag", 30, function(current)
      return current.page == "bag_browse"
    end)
    Assert.equal(status.child.pocket, "medicine", "the return preserves the borrowed pocket")
    Assert.equal(rig.cursor:currentPocket(), "medicine", "the borrowed cursor survives")
    Assert.isNil(rig.flow:takeResult(), "the round trip reports no terminal result")
    rig.flow:dispose()
  end
end

function T.tests.apricorn_box_use_opens_its_child_and_returns_to_the_borrowed_bag_cursor(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    local box = { result = nil, disposed = false }
    function box:updateFixed(_) end
    function box:status()
      return { open = true, mode = "browse" }
    end
    function box:takeResult()
      local result = self.result
      self.result = nil
      return result
    end
    function box:takeIntent()
      return nil
    end
    function box:cancelPointerCapture() end
    function box:dispose()
      self.disposed = true
    end
    local openedMode
    rig.flow._makeApricornBox = function(mode)
      openedMode = mode
      return box
    end
    rig.cursor:setPocket("key_items")
    rig.cursor:setPosition("key_items", 0)
    local cursorIndex = rig.cursor:position("key_items")
    rig.flow:_routeBagIntent({ kind = "use", item = "APRICORN_BOX", bagRevision = rig.bag:revision() })
    Assert.equal(openedMode, "browse", "Bag Use launches the shared browse mode")
    driveUntil(rig, "the Apricorn Box page", 20, function(status)
      return status.page == "apricorn_box"
    end)
    box.result = { kind = "closed" }
    drive(rig, {})
    local returned = driveUntil(rig, "the originating Bag page", 20, function(status)
      return status.page == "bag_browse"
    end)
    Assert.equal(returned.child.pocket, "key_items", "the Box returns to the same Bag pocket")
    Assert.equal(rig.cursor:position("key_items"), cursorIndex, "the Bag cursor remains borrowed")
    Assert.isTrue(box.disposed, "the parent disposes the Box child on return")
    rig.flow:dispose()
  end
end

-- The production application host around the live flow: the flow is
-- the host's menu controller, so its failures must enter the host's
-- terminal failure state (retained error, controllers disposed,
-- modal input released) instead of escaping the host update.
local function applicationHostAround(rig)
  local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
  local cleared = 0
  local host = FieldApplicationHost.new({
    registry = {
      create = function()
        error("the flow test launches no destination application", 0)
      end,
    },
    menuFactory = function()
      return rig.flow
    end,
    input = {
      beginUi = function() end,
      clearUi = function()
        cleared = cleared + 1
      end,
    },
    fieldAction = function() end,
  })
  Assert.isTrue(host:requestOpen(0), "the host opens the menu flow")
  return host, function()
    return cleared
  end
end

local function driveHostUntil(host, rig, predicate, budget)
  for _ = 1, budget or 200 do
    if host:phase() == "failed" or predicate(rig.flow:status()) then
      return
    end
    host:updateFixed({})
  end
end

function T.tests.a_failed_nested_report_fails_the_application_host(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    local report = { failed = false, disposeCount = 0 }
    function report:updateFixed(_)
      self.failed = true
    end
    function report:status()
      if self.failed then
        return { preparationError = "injected report preparation failure" }
      end
      return { open = true }
    end
    function report:takeResult()
      return nil
    end
    function report:takeIntent()
      return nil
    end
    function report:cancelPointerCapture() end
    function report:dispose()
      self.disposeCount = self.disposeCount + 1
    end
    rig.flow._makeUnownReport = function()
      return report
    end
    local host, cleared = applicationHostAround(rig)
    rig.flow:_routeBagIntent({ kind = "use", item = "UNOWN_REPORT", bagRevision = rig.bag:revision() })
    driveHostUntil(host, rig, function(status)
      return status.page == "unown_report"
    end, 40)
    Assert.equal(rig.flow:status().page, "unown_report", "the nested Report owns the flow before it fails")
    driveHostUntil(host, rig, function()
      return false
    end, 40)
    Assert.equal(host:phase(), "failed", "the preparation failure terminates the application host")
    Assert.isTrue(
      tostring(host:error()):find("injected report preparation failure", 1, true) ~= nil,
      "the host retains the originating preparation diagnostic: " .. tostring(host:error())
    )
    Assert.equal(cleared(), 1, "the modal input lifetime releases exactly once")
    Assert.equal(report.disposeCount, 1, "the failed Report disposes exactly once")
    Assert.isNil(rig.flow:takeResult(), "a failed Report publishes no ordinary result")
    Assert.isFalse(rig.flow:status().open, "the failed flow retains no open surface")
  end
end

function T.tests.a_failed_report_disposal_fails_the_application_host_without_returning_to_the_bag(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    local report = { result = { kind = "closed", inputMode = "touch" }, disposeCount = 0 }
    function report:updateFixed(_) end
    function report:status()
      return { open = true }
    end
    function report:takeResult()
      local result = self.result
      self.result = nil
      return result
    end
    function report:takeIntent()
      return nil
    end
    function report:cancelPointerCapture() end
    function report:dispose()
      self.disposeCount = self.disposeCount + 1
      return "injected report disposal failure"
    end
    rig.flow._makeUnownReport = function()
      return report
    end
    local host, cleared = applicationHostAround(rig)
    rig.flow:_routeBagIntent({ kind = "use", item = "UNOWN_REPORT", bagRevision = rig.bag:revision() })
    driveHostUntil(host, rig, function(status)
      return status.page == "unown_report"
    end, 40)
    Assert.equal(rig.flow:status().page, "unown_report", "the nested Report owns the flow before it closes")
    driveHostUntil(host, rig, function()
      return false
    end, 80)
    Assert.equal(host:phase(), "failed", "the disposal failure terminates the application host")
    Assert.isTrue(
      tostring(host:error()):find("injected report disposal failure", 1, true) ~= nil,
      "the host retains the disposal diagnostic: " .. tostring(host:error())
    )
    Assert.equal(cleared(), 1, "the modal input lifetime releases exactly once")
    Assert.equal(report.disposeCount, 1, "the retired Report disposes exactly once")
    Assert.isNil(rig.flow:takeResult(), "a failed disposal publishes no ordinary return")
    Assert.isFalse(rig.flow:status().open, "the failed flow retains no open surface")
  end
end

function T.tests.a_throwing_report_disposal_fails_the_application_host_without_returning_to_the_bag(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    local report = { result = { kind = "closed", inputMode = "touch" }, disposeCount = 0 }
    function report:updateFixed(_) end
    function report:status()
      return { open = true }
    end
    function report:takeResult()
      local result = self.result
      self.result = nil
      return result
    end
    function report:takeIntent()
      return nil
    end
    function report:cancelPointerCapture() end
    function report:dispose()
      self.disposeCount = self.disposeCount + 1
      error("injected report disposal throw", 0)
    end
    rig.flow._makeUnownReport = function()
      return report
    end
    local host, cleared = applicationHostAround(rig)
    rig.flow:_routeBagIntent({ kind = "use", item = "UNOWN_REPORT", bagRevision = rig.bag:revision() })
    driveHostUntil(host, rig, function(status)
      return status.page == "unown_report"
    end, 40)
    Assert.equal(rig.flow:status().page, "unown_report", "the nested Report owns the flow before it closes")
    driveHostUntil(host, rig, function()
      return false
    end, 80)
    Assert.equal(host:phase(), "failed", "the thrown disposal failure terminates the application host")
    Assert.isTrue(
      tostring(host:error()):find("injected report disposal throw", 1, true) ~= nil,
      "the host retains the thrown disposal diagnostic: " .. tostring(host:error())
    )
    Assert.equal(cleared(), 1, "the modal input lifetime releases exactly once")
    Assert.equal(report.disposeCount, 1, "the retired Report disposal is attempted exactly once")
    Assert.isNil(rig.flow:takeResult(), "a thrown disposal publishes no ordinary return")
    Assert.isFalse(rig.flow:status().open, "the failed flow retains no open surface")
    host:dispose()
    Assert.equal(report.disposeCount, 1, "terminal host disposal never repeats the retirement")
  end
end

-- The replacement handoff validates the incoming child's status
-- before the owning reference transfers: a successor whose first
-- status read throws stays owned by the transition alone, so the
-- host's terminal disposal drains it exactly once -- never through
-- both _child and transition.child.
function T.tests.an_incoming_status_failure_at_the_handoff_disposes_the_successor_exactly_once(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    local report = { disposeCount = 0 }
    function report:updateFixed(_) end
    function report:status()
      error("injected incoming status failure", 0)
    end
    function report:takeResult()
      return nil
    end
    function report:takeIntent()
      return nil
    end
    function report:cancelPointerCapture() end
    function report:dispose()
      self.disposeCount = self.disposeCount + 1
    end
    rig.flow._makeUnownReport = function()
      return report
    end
    local host, cleared = applicationHostAround(rig)
    rig.flow:_routeBagIntent({ kind = "use", item = "UNOWN_REPORT", bagRevision = rig.bag:revision() })
    driveHostUntil(host, rig, function()
      return false
    end, 80)
    Assert.equal(host:phase(), "failed", "the incoming status failure terminates the application host")
    Assert.isTrue(
      tostring(host:error()):find("injected incoming status failure", 1, true) ~= nil,
      "the host retains the status diagnostic: " .. tostring(host:error())
    )
    Assert.equal(cleared(), 1, "the modal input lifetime releases exactly once")
    Assert.equal(report.disposeCount, 1, "the successor disposes exactly once through its single transition owner")
    Assert.isNil(rig.flow:takeResult(), "a failed handoff publishes no ordinary return")
    Assert.isFalse(rig.flow:status().open, "the failed flow retains no open surface")
    host:dispose()
    Assert.equal(report.disposeCount, 1, "terminal host disposal never repeats the successor retirement")
  end
end

function T.tests.a_normal_report_close_returns_to_the_bag_through_the_application_host(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    local report = { result = nil, disposeCount = 0 }
    function report:updateFixed(_)
      self.result = { kind = "closed", inputMode = "touch" }
    end
    function report:status()
      return { open = true, presentation = { inputKey = "unown-report" } }
    end
    function report:takeResult()
      local result = self.result
      self.result = nil
      return result
    end
    function report:takeIntent()
      return nil
    end
    function report:cancelPointerCapture() end
    function report:dispose()
      self.disposeCount = self.disposeCount + 1
    end
    rig.flow._makeUnownReport = function()
      return report
    end
    local host, cleared = applicationHostAround(rig)
    rig.flow:_routeBagIntent({ kind = "use", item = "UNOWN_REPORT", bagRevision = rig.bag:revision() })
    driveHostUntil(host, rig, function(status)
      return status.page == "unown_report"
    end, 40)
    driveHostUntil(host, rig, function(status)
      return status.page == "bag_browse"
    end, 200)
    Assert.equal(rig.flow:status().page, "bag_browse", "the normal close returns to the Bag page")
    Assert.equal(host:phase(), "menu", "the host stays in the menu phase after the round trip")
    Assert.isNil(host:error(), "the normal round trip retains no failure")
    Assert.equal(cleared(), 0, "the modal lifetime stays held across the nested round trip")
    Assert.equal(report.disposeCount, 1, "the closed Report disposes exactly once")
    host:dispose()
    Assert.equal(cleared(), 1, "host disposal releases the modal lifetime once")
  end
end

function T.tests.stale_revision_discards_the_operation_safely(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    injureLead(rig, 10)
    Assert.isTrue(rig.bag:add("POTION", 3), "the fixture must stock potions")
    rig.cursor:setPocket("medicine")
    local status = drive(rig, {})
    status = drive(rig, { { type = "confirm" } })
    status = driveToActionMenu(rig)
    local useSlot = nil
    for _, action in ipairs(assert(status.child.actions, "the menu lists actions")) do
      if action.id == "use" then
        useSlot = action.slot
      end
    end
    Assert.notNil(useSlot, "Use must be offered")
    status = driveToAction(rig, "use")
    Assert.equal(status.page, "party_item_target", "choosing Use opens the target page")
    rig.bag:add("GREAT_BALL", 1)
    local bagRevision = rig.bag:revision()
    Assert.isTrue(bagRevision > 0, "the external stock must move the bag revision")
    local hpBefore = rig.mons:partyMon(0).condition.currentHp
    status = drive(rig, { { type = "confirm" } })
    Assert.equal(
      rig.mons:partyMon(0).condition.currentHp,
      hpBefore,
      "a revision moved under the flight publishes nothing"
    )
    Assert.equal(rig.bag:quantity("POTION"), 3, "a stale flight consumes nothing")
    Assert.isNil(rig.flow:takeResult(), "staleness is not a terminal result")
    rig.flow:dispose()
  end
end

function T.tests.failed_child_construction_is_non_destructive(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    Assert.isTrue(rig.bag:add("POTION", 3), "the fixture must stock potions")
    rig.cursor:setPocket("medicine")
    local status = drive(rig, {})
    Assert.equal(status.page, "bag_browse", "the root child opens before the fault")
    local partyRevision = rig.mons:partyRevision()
    local bagRevision = rig.bag:revision()
    local moduleName = "game.hgss.src.field.PartyScreenState"
    local realModule = assert(package.loaded[moduleName], "the flow holds the party screen")
    local realNew = realModule.new
    realModule.new = function(_)
      error("injected party construction fault", 0)
    end
    local ok, err = pcall(function()
      status = drive(rig, { { type = "confirm" } })
      status = driveToAction(rig, "use")
    end)
    realModule.new = realNew
    Assert.isFalse(ok, "the injected fault must surface to the owner")
    Assert.notNil(tostring(err):find("injected party construction fault", 1, true), "the original error stays visible")
    status = liveStatus(rig)
    Assert.equal(status.page, "bag_browse", "the prior child survives the failed replacement")
    Assert.equal(
      status.child.selected and status.child.selected.item,
      "POTION",
      "the surviving child keeps its selection"
    )
    Assert.equal(rig.mons:partyRevision(), partyRevision, "a failed flight publishes no party revision")
    Assert.equal(rig.bag:revision(), bagRevision, "a failed flight publishes no bag revision")
    Assert.isNil(rig.flow:takeResult(), "a failed flight reports no terminal result")
    rig.flow:dispose()
    rig.flow:dispose()
  end
end

function T.tests.terminal_field_action_emits_typed_output(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "party")
    rig.flow:_routeFieldMove({ move = "CUT", slot = 0, moveSlot = 0 })
    local status = rig.flow:status()
    Assert.equal(status.transition.phase, "app_exit", "a field action starts the source app exit")
    Assert.isNil(rig.flow:takeResult(), "the field action waits for app closure")
    for step = 1, 5 do
      rig.flow:updateFixed({})
      status = rig.flow:status()
      Assert.equal(status.transition.phase, "app_exit", "field-action exit stays in its source phase")
      Assert.equal(status.transition.step, step, "field-action exit advances one source step")
      Assert.isNil(rig.flow:takeResult(), "the field action waits through app exit")
    end
    rig.flow:updateFixed({})
    local result = rig.flow:takeResult()
    Assert.notNil(result, "field-action result publishes at full app closure")
    Assert.equal(result.kind, "field_action", "the terminal result carries the typed field action")
    Assert.equal(result.actionId, "pokemon.field_move", "the host receives the field-action id")
    status = rig.flow:status()
    Assert.isNil(status.transition, "field-action closure never starts menu return")
    Assert.isNil(rig.flow:takeResult(), "the field-action result drains exactly once")
    rig.flow:dispose()
  end
end

function T.tests.bag_escape_rope_use_checks_the_item_rule_then_hands_the_field_a_slotless_move(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    local checked = {}
    local answer = { kind = "not_here" }
    rig.flow._fieldMoves = {
      check = function(request)
        checked[#checked + 1] = request
        return answer
      end,
    }
    local bagRevision = rig.bag:revision()
    rig.flow:_routeBagIntent({ kind = "use", item = "ESCAPE_ROPE", bagRevision = bagRevision })
    Assert.equal(checked[1].move, "escape_rope", "the item check asks the Escape Rope rule")
    Assert.equal(rig.flow:status().page, "bag_browse", "a refusal holds the Bag")
    Assert.isNil(rig.flow:status().transition, "a refusal never starts the app exit")
    Assert.equal(rig.bag:revision(), bagRevision, "a refusal consumes nothing")
    -- The retail refusal prints in the open bag (msg 40:37 with the
    -- player name resolved) instead of answering silently.
    rig.flow:updateFixed({})
    local childStatus = rig.flow._child:status()
    Assert.notNil(childStatus.lowerMessage, "the refusal shows its message in the bag")
    Assert.equal(
      childStatus.lowerMessage.fullText,
      "words echoed... TESTER! But not now.",
      "the cave-rule refusal prints in full with the player name resolved"
    )
    answer = { kind = "ok" }
    rig.flow:_routeBagIntent({ kind = "use", item = "ESCAPE_ROPE", bagRevision = bagRevision })
    Assert.equal(rig.flow:status().transition.phase, "app_exit", "an allowed use leaves for the field")
    local result
    for _ = 1, 8 do
      rig.flow:updateFixed({})
      result = rig.flow:takeResult()
      if result ~= nil then
        break
      end
    end
    Assert.equal(result.kind, "field_action")
    Assert.equal(result.request.move, "escape_rope")
    Assert.isNil(result.request.slot, "the item names no move user")
    Assert.equal(rig.bag:revision(), bagRevision, "the field consumes the rope at admission, not the flow")
    rig.flow:dispose()
  end
end

-- Direct in-place bag uses never open the party picker: a repel USE
-- terminates to the field with a direct item request, and the field (not
-- the flow) arms the counter and consumes the item at admission.
function T.tests.bag_repel_use_hands_the_field_a_direct_item_request_without_a_party_target(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    for _, itemKey in ipairs({ "REPEL", "SUPER_REPEL", "MAX_REPEL", "BLACK_FLUTE", "WHITE_FLUTE", "HONEY" }) do
      local rig = liveComposition(versionId, "bag")
      local bagRevision = rig.bag:revision()
      rig.flow:_routeBagIntent({ kind = "use", item = itemKey, bagRevision = bagRevision })
      Assert.equal(rig.flow:status().page, "bag_browse", "a direct use never opens the party picker")
      Assert.equal(rig.flow:status().transition.phase, "app_exit", itemKey .. " leaves for the field")
      local result
      for _ = 1, 8 do
        rig.flow:updateFixed({})
        result = rig.flow:takeResult()
        if result ~= nil then
          break
        end
      end
      Assert.equal(result.kind, "field_action")
      Assert.equal(result.actionId, "pokemon.field_item")
      Assert.deepEqual(result.request, { item = itemKey })
      Assert.equal(rig.bag:revision(), bagRevision, "the field consumes the item at admission, not the flow")
      rig.flow:dispose()
    end
  end
end

function T.tests.bag_key_item_use_checks_the_item_then_hands_the_field_the_item(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    local checked = {}
    local answer = { kind = "not_here" }
    rig.flow._fieldMoves = {
      check = function(request)
        checked[#checked + 1] = request
        return answer
      end,
    }
    local bagRevision = rig.bag:revision()
    rig.flow:_routeBagIntent({ kind = "use", item = "SUPER_ROD", bagRevision = bagRevision })
    Assert.equal(checked[1].item, "SUPER_ROD", "the item check asks the rod's rule")
    Assert.equal(rig.flow:status().page, "bag_browse", "a refusal holds the Bag")
    Assert.isNil(rig.flow:status().transition, "a refusal never starts the app exit")
    answer = { kind = "ok" }
    rig.flow:_routeBagIntent({ kind = "use", item = "BICYCLE", bagRevision = bagRevision })
    Assert.equal(rig.flow:status().transition.phase, "app_exit", "an allowed use leaves for the field")
    local result
    for _ = 1, 8 do
      rig.flow:updateFixed({})
      result = rig.flow:takeResult()
      if result ~= nil then
        break
      end
    end
    Assert.equal(result.kind, "field_action")
    Assert.equal(result.actionId, "pokemon.key_item")
    Assert.deepEqual(result.request, { item = "BICYCLE" })
    rig.flow:dispose()
  end
end

function T.tests.root_close_reports_close_and_releases_once(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    for _, root in ipairs({ "bag", "party" }) do
      local rig = liveComposition(versionId, root)
      local status = drive(rig, {})
      Assert.equal(status.root, root, "the flow remembers its root application")
      if root == "bag" then
        Assert.equal(status.page, "bag_browse", "a Bag root opens the bag browse page")
        settleBagOpening(rig)
      else
        Assert.equal(status.page, "party_browse", "a Party root opens the party browse page")
        status = settleParty(rig)
      end
      rig.flow:updateFixed({ { type = "cancel" } })
      local result = nil
      for _ = 1, 30 do
        rig.flow:updateFixed({})
        result = rig.flow:takeResult()
        if result ~= nil then
          break
        end
      end
      Assert.notNil(result, "cancelling the root must report a terminal result")
      Assert.equal(result.kind, "close", "a root cancel closes back to the menu")
      Assert.isNil(rig.flow:takeResult(), "the terminal result drains exactly once")
      rig.flow:dispose()
      rig.flow:dispose()
    end
  end
end

function T.tests.sibling_handoffs_keep_the_outgoing_child_through_six_updates(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local routes = {
    {
      root = "party",
      outgoingPage = "party_browse",
      incomingPage = "bag_pick_held",
      route = function(rig)
        rig.flow:_routeBrowseIntent({
          kind = "give",
          slot = 0,
          partyRevision = rig.mons:partyRevision(),
        })
      end,
    },
    {
      root = "bag",
      outgoingPage = "bag_browse",
      incomingPage = "party_give_target",
      route = function(rig)
        Assert.isTrue(rig.bag:add("GREAT_BALL", 1), "the fixture stocks the Bag handoff")
        rig.flow:_routeBagIntent({
          kind = "give",
          item = "GREAT_BALL",
          bagRevision = rig.bag:revision(),
        })
      end,
    },
  }
  for _, versionId in ipairs(versions) do
    for _, route in ipairs(routes) do
      local rig = liveComposition(versionId, route.root)
      if route.root == "bag" then
        settleBagOpening(rig)
      else
        settleParty(rig)
      end
      local outgoing = rig.flow._child
      local outgoingLifecycle = recordChildLifecycle(outgoing)
      local openPage = rig.flow._openPage
      local staged = nil
      local stagedLifecycle = nil
      rig.flow._openPage = function(self, page, continuation)
        staged = openPage(self, page, continuation)
        stagedLifecycle = recordChildLifecycle(staged)
        return staged
      end

      route.route(rig)
      local status = rig.flow:status()
      Assert.equal(status.page, route.outgoingPage, "the outgoing page stays published after staging")
      Assert.equal(status.transition.phase, "app_exit", "the staged handoff begins the source app exit")
      Assert.notNil(staged, "the incoming child is constructed before the fade")
      Assert.equal(outgoingLifecycle.disposals, 0, "the outgoing child stays alive while fading")
      status = driveUntil(rig, "the replacement page", 30, function(current)
        return current.page == route.incomingPage
      end)
      Assert.equal(status.page, route.incomingPage, "the replacement publishes at full black")
      Assert.equal(outgoingLifecycle.nonEmptyUpdates, 0, "fade input is not replayed to the outgoing child")
      Assert.equal(stagedLifecycle.nonEmptyUpdates, 0, "fade input never reaches the staged child")
      Assert.equal(outgoingLifecycle.disposals, 1, "handoff disposes the outgoing child exactly once")
      rig.flow:dispose()
      Assert.equal(stagedLifecycle.disposals, 1, "flow disposal releases the replacement exactly once")
    end
  end
end

function T.tests.failed_staging_and_mid_fade_disposal_preserve_child_ownership(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    Assert.isTrue(rig.bag:add("GREAT_BALL", 1), "the fixture stocks the Bag handoff")
    local outgoing = rig.flow._child
    local outgoingLifecycle = recordChildLifecycle(outgoing)
    local openPage = rig.flow._openPage
    rig.flow._openPage = function(_, _page, _continuation)
      error("injected replacement staging failure", 0)
    end
    local ok, err = pcall(function()
      rig.flow:_routeBagIntent({
        kind = "give",
        item = "GREAT_BALL",
        bagRevision = rig.bag:revision(),
      })
    end)
    rig.flow._openPage = openPage
    Assert.isFalse(ok, "the injected construction failure must escape")
    Assert.notNil(tostring(err):find("injected replacement staging failure", 1, true))
    Assert.equal(rig.flow:status().page, "bag_browse", "failed staging preserves the outgoing page")
    Assert.equal(outgoingLifecycle.disposals, 0, "failed staging leaves the outgoing child alive")
    Assert.isNil(rig.flow:takeResult(), "failed staging publishes no terminal result")

    local staged = nil
    local stagedLifecycle = nil
    rig.flow._openPage = function(self, page, continuation)
      staged = openPage(self, page, continuation)
      stagedLifecycle = recordChildLifecycle(staged)
      return staged
    end
    rig.flow:_routeBagIntent({
      kind = "give",
      item = "GREAT_BALL",
      bagRevision = rig.bag:revision(),
    })
    Assert.equal(rig.flow:status().page, "bag_browse", "the outgoing child remains published during the fade")
    Assert.equal(outgoingLifecycle.disposals, 0, "the fade retains the outgoing child")
    Assert.notNil(staged, "the replacement remains staged during the fade")

    rig.flow:dispose()
    rig.flow:dispose()
    Assert.equal(outgoingLifecycle.disposals, 1, "mid-fade disposal releases the outgoing child once")
    Assert.equal(stagedLifecycle.disposals, 1, "mid-fade disposal releases the staged child once")
    Assert.isNil(rig.flow:takeResult(), "disposal during a fade publishes no result")
  end
end

function T.tests.icon_preparation_drives_the_party_child_lifetime(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "party")
    Assert.equal(rig.icons.calls.cancels, 0, "opening demands nothing yet")
    local status = drive(rig, {})
    Assert.equal(status.page, "party_browse", "a party root opens the party browse page")
    Assert.isTrue(#rig.icons.calls.prepared >= 1, "opening the party child demands its icon keys")
    local keys = rig.icons.calls.prepared[#rig.icons.calls.prepared]
    Assert.equal(#keys, 2, "one icon key is demanded per occupied slot")
    Assert.equal(rig.icons.calls.cancels, 0, "an open child holds its preparation interest")
    rig.flow:dispose()
    Assert.equal(rig.icons.calls.cancels, 1, "disposal releases the preparation exactly once")
    rig.flow:dispose()
    Assert.equal(rig.icons.calls.cancels, 1, "the release stays exactly-once")
  end
end

function T.tests.bag_give_to_an_occupied_holder_asks_before_any_change(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    occupyHolder(rig, 0, "CHERI_BERRY")
    Assert.isTrue(rig.bag:add("SITRUS_BERRY", 2), "the fixture must stock the replacement")
    rig.cursor:setPocket("berries")
    rig.cursor:setPosition("berries", 0)
    local partyRevision = rig.mons:partyRevision()
    local bagRevision = rig.bag:revision()

    local status = drive(rig, {})
    Assert.equal(
      status.child.selected and status.child.selected.item,
      "SITRUS_BERRY",
      "the borrowed position selects the replacement"
    )
    status = drive(rig, { { type = "confirm" } })
    status = driveToActionMenu(rig)
    Assert.equal(status.child.state, "action_menu", "confirming opens the action menu")
    status = driveToAction(rig, "give")
    Assert.equal(status.page, "party_give_target", "choosing Give opens the party target page")
    status = settleParty(rig)
    status = drive(rig, { { type = "confirm" } })
    Assert.equal(status.page, "party_give_target", "the target child owns the replacement question")
    Assert.isNil(status.transition, "the occupied-item question does not create an app transition")
    Assert.equal(status.child.state, "message", "source msg79 appears before Yes/No")
    Assert.equal(
      status.child.message.templateKey,
      "switchHeldPrompt",
      "the held-item question uses its generated template"
    )
    status = drive(rig, { { type = "confirm" } })
    status = drive(rig, { { type = "confirm" } })
    Assert.isNil(status.transition, "entering Yes/No stays inside the existing Party app")
    status = drive(rig, {})
    Assert.equal(
      status.child.prompt and status.child.prompt.selected,
      "yes",
      "the replacement question opens on the source yes default"
    )
    Assert.equal(rig.mons:partyMon(0).heldItem, "CHERI_BERRY", "asking publishes nothing yet")
    Assert.equal(rig.mons:partyRevision(), partyRevision, "asking publishes no party revision")
    Assert.equal(rig.bag:revision(), bagRevision, "asking publishes no bag revision")
    Assert.isNil(status.transition, "the active replacement prompt remains transition-free")

    status = answerNo(rig)
    Assert.equal(status.page, "bag_browse", "declining returns to the originating bag")
    Assert.isNil(status.transition, "declining the occupied-item question stays transition-free")
    Assert.equal(rig.mons:partyMon(0).heldItem, "CHERI_BERRY", "declining keeps the held item")
    Assert.equal(rig.bag:quantity("SITRUS_BERRY"), 2, "declining consumes nothing")
    Assert.equal(rig.bag:quantity("CHERI_BERRY"), 0, "declining returns nothing")
    Assert.equal(rig.mons:partyRevision(), partyRevision, "declining publishes no party revision")
    Assert.equal(rig.bag:revision(), bagRevision, "declining publishes no bag revision")
    Assert.isNil(rig.flow:takeResult(), "declining reports no terminal result")

    status = drive(rig, { { type = "confirm" } })
    status = driveToAction(rig, "give")
    Assert.equal(status.page, "party_give_target", "the declined Give can be chosen again")
    status = settleParty(rig)
    status = drive(rig, { { type = "confirm" } })
    Assert.equal(status.page, "party_give_target", "the retry asks in the same target child")
    status = answerYes(rig)
    Assert.equal(status.page, "bag_browse", "accepting returns to the originating bag")
    Assert.isNil(status.transition, "accepting the occupied-item question stays transition-free")
    Assert.equal(rig.mons:partyMon(0).heldItem, "SITRUS_BERRY", "accepting exchanges the held item")
    Assert.equal(rig.bag:quantity("SITRUS_BERRY"), 1, "accepting consumes exactly one replacement")
    Assert.equal(rig.bag:quantity("CHERI_BERRY"), 1, "accepting returns the displaced item once")
    Assert.isTrue(rig.mons:partyRevision() == partyRevision + 1, "accepting publishes exactly one party revision")
    Assert.isTrue(rig.bag:revision() == bagRevision + 1, "accepting publishes exactly one bag revision")
    Assert.isNil(rig.flow:takeResult(), "accepting reports no terminal result")
    rig.flow:dispose()
  end
end

function T.tests.party_give_decline_then_retry_confirms_once(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "party")
    occupyHolder(rig, 0, "CHERI_BERRY")
    Assert.isTrue(rig.bag:add("SITRUS_BERRY", 2), "the fixture must stock the replacement")
    rig.cursor:setPocket("berries")
    rig.cursor:setPosition("berries", 0)
    local partyRevision = rig.mons:partyRevision()
    local bagRevision = rig.bag:revision()

    local status = drive(rig, {})
    Assert.equal(status.page, "party_browse", "a party root opens the party browse page")
    status = settleParty(rig)
    status = drive(rig, { { type = "confirm" } })
    status = drivePartyMenu(rig, "item")
    status = drivePartyMenu(rig, "give")
    Assert.equal(status.page, "bag_pick_held", "party Give opens the held-item picker")
    Assert.equal(
      partyChild(status).selected and partyChild(status).selected.item,
      "SITRUS_BERRY",
      "the picker opens on the stocked replacement"
    )
    status = drive(rig, { { type = "confirm" } })
    Assert.equal(status.page, "party_browse", "the continuation Party child owns the replacement question")
    Assert.equal(rig.mons:partyMon(0).heldItem, "CHERI_BERRY", "asking publishes nothing yet")

    status = answerNo(rig)
    Assert.equal(status.page, "party_browse", "declining returns to the originating party")
    status = settleParty(rig)
    Assert.equal(partyChild(status).cursorNode, 0, "declining resumes on the original mon")
    Assert.equal(rig.mons:partyMon(0).heldItem, "CHERI_BERRY", "declining keeps the held item")
    Assert.equal(rig.mons:partyRevision(), partyRevision, "declining publishes no party revision")
    Assert.equal(rig.bag:revision(), bagRevision, "declining publishes no bag revision")
    Assert.isNil(rig.flow:takeResult(), "declining reports no terminal result")

    status = drive(rig, { { type = "confirm" } })
    status = drivePartyMenu(rig, "item")
    status = drivePartyMenu(rig, "give")
    Assert.equal(status.page, "bag_pick_held", "the declined Give can be chosen again")
    status = drive(rig, { { type = "confirm" } })
    Assert.equal(status.page, "party_browse", "the retry asks in the continuation Party child")
    status = answerYes(rig)
    Assert.equal(status.page, "party_browse", "accepting returns to the originating party")
    Assert.equal(partyChild(status).cursorNode, 0, "accepting resumes on the exchanged mon")
    Assert.equal(rig.mons:partyMon(0).heldItem, "SITRUS_BERRY", "accepting exchanges the held item")
    Assert.equal(rig.bag:quantity("SITRUS_BERRY"), 1, "accepting consumes exactly one replacement")
    Assert.equal(rig.bag:quantity("CHERI_BERRY"), 1, "accepting returns the displaced item once")
    Assert.isTrue(rig.mons:partyRevision() == partyRevision + 1, "accepting publishes exactly one party revision")
    Assert.isTrue(rig.bag:revision() == bagRevision + 1, "accepting publishes exactly one bag revision")
    Assert.isNil(rig.flow:takeResult(), "accepting reports no terminal result")
    rig.flow:dispose()
  end
end

function T.tests.failed_party_give_continuation_keeps_picker_and_domains(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "party")
    Assert.isTrue(rig.bag:add("SITRUS_BERRY", 1), "the fixture stocks a held item")
    Assert.isTrue(rig.bag:add("CHERI_BERRY", 1), "a second row makes cursor adoption observable")
    rig.cursor:setPocket("berries")
    rig.cursor:setPosition("berries", 0)
    local partyRevision = rig.mons:partyRevision()
    local bagRevision = rig.bag:revision()
    local fieldPosition = rig.cursor:position("berries")

    local status = drive(rig, {})
    status = settleParty(rig)
    status = drive(rig, { { type = "confirm" } })
    status = drivePartyMenu(rig, "item")
    status = drivePartyMenu(rig, "give")
    Assert.equal(status.page, "bag_pick_held", "Party Give opens its temporary picker")
    status = drive(rig, { { type = "navigate", direction = "right" } })
    local pickerPosition = rig.flow._picker:position("berries")
    Assert.isTrue(pickerPosition ~= fieldPosition, "the temporary picker has moved independently")
    local outgoing = rig.flow._child
    local lifecycle = recordChildLifecycle(outgoing)
    local moduleName = "game.hgss.src.field.PartyScreenState"
    local partyState = assert(package.loaded[moduleName], "the flow holds the Party screen state")
    local realNew = partyState.new
    partyState.new = function(_)
      error("injected continuation construction fault", 0)
    end
    local ok, err = pcall(function()
      rig.flow:updateFixed({ { type = "confirm" } })
    end)
    partyState.new = realNew
    Assert.isFalse(ok, "the staged Party construction failure reaches its owner")
    Assert.notNil(tostring(err):find("injected continuation construction fault", 1, true))
    Assert.equal(rig.flow._child, outgoing, "the live picker remains published")
    Assert.equal(rig.flow:status().page, "bag_pick_held", "the picker remains the active page")
    Assert.equal(lifecycle.disposals, 0, "the picker stays alive after staging failure")
    Assert.equal(rig.mons:partyRevision(), partyRevision, "staging failure publishes no Party revision")
    Assert.equal(rig.bag:revision(), bagRevision, "staging failure publishes no Bag revision")
    Assert.equal(rig.mons:partyMon(0).heldItem, "NONE", "staging failure applies no held item")
    Assert.equal(rig.cursor:position("berries"), fieldPosition, "staging failure does not adopt picker movement")
    rig.flow:dispose()
    Assert.equal(lifecycle.disposals, 1, "disposing the surviving picker releases it once")
  end
end

function T.tests.same_item_pick_prompts_like_retail(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "party")
    occupyHolder(rig, 0, "SITRUS_BERRY")
    Assert.isTrue(rig.bag:add("SITRUS_BERRY", 1), "the fixture must stock the same item")
    Assert.isTrue(rig.bag:add("CHERI_BERRY", 1), "the fixture must stock a different item")
    rig.cursor:setPocket("berries")
    rig.cursor:setPosition("berries", 0)
    local partyRevision = rig.mons:partyRevision()
    local bagRevision = rig.bag:revision()

    local status = drive(rig, {})
    status = settleParty(rig)
    status = drive(rig, { { type = "confirm" } })
    status = drivePartyMenu(rig, "item")
    status = drivePartyMenu(rig, "give")
    Assert.equal(status.page, "bag_pick_held", "party Give opens the held-item picker")
    status = drive(rig, { { type = "navigate", direction = "right" } })
    Assert.equal(
      partyChild(status).selected and partyChild(status).selected.item,
      "SITRUS_BERRY",
      "the picker focuses the already-held item"
    )
    local preview = rig.actions.preview
    local previewKind
    rig.actions.preview = function(actions, request)
      local decision = preview(actions, request)
      previewKind = decision.kind
      return decision
    end
    status = drive(rig, { { type = "confirm" } })
    rig.actions.preview = preview
    -- Retail has no same-item guard (party_menu.c GiveItemToMon): an
    -- occupied holder prompts even when the replacement matches.
    Assert.equal(previewKind, "needs_confirmation", "a same-item pick prompts like retail")
    Assert.equal(status.page, "party_browse", "a same-item pick stages the replacement question")
    Assert.equal(rig.mons:partyMon(0).heldItem, "SITRUS_BERRY", "asking publishes nothing yet")
    status = answerNo(rig)
    Assert.equal(status.page, "party_browse", "declining returns to the originating party")
    Assert.equal(rig.mons:partyMon(0).heldItem, "SITRUS_BERRY", "declining keeps the held item")
    Assert.equal(rig.bag:quantity("SITRUS_BERRY"), 1, "declining consumes nothing")
    Assert.equal(rig.mons:partyRevision(), partyRevision, "declining publishes no party revision")
    Assert.equal(rig.bag:revision(), bagRevision, "declining publishes no bag revision")
    Assert.isNil(rig.flow:takeResult(), "declining reports no terminal result")
    rig.flow:dispose()
  end
end

function T.tests.raced_give_unwinds_without_a_partial_change(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    occupyHolder(rig, 0, "CHERI_BERRY")
    Assert.isTrue(rig.bag:add("SITRUS_BERRY", 2), "the fixture must stock the replacement")
    Assert.isTrue(rig.bag:add("CHERI_BERRY", 1), "the return stack starts with room")
    rig.cursor:setPocket("berries")
    rig.cursor:setPosition("berries", 0)
    local partyRevision = rig.mons:partyRevision()

    -- The held item's own stack sorts first, so the focus starts on it:
    -- step right onto the stocked replacement before choosing Give.
    local status = drive(rig, {})
    status = drive(rig, { { type = "navigate", direction = "right" } })
    status = drive(rig, { { type = "confirm" } })
    status = driveToAction(rig, "give")
    Assert.equal(status.page, "party_give_target", "choosing Give opens the party target page")
    status = settleParty(rig)
    status = drive(rig, { { type = "confirm" } })
    Assert.equal(status.page, "party_give_target", "the target child asks before publishing")
    Assert.isTrue(rig.bag:add("CHERI_BERRY", 998), "the race fills the return stack")
    local bagRevision = rig.bag:revision()
    status = answerYes(rig)
    Assert.equal(status.page, "bag_browse", "a raced Yes still returns to the originating bag")
    Assert.equal(rig.mons:partyMon(0).heldItem, "CHERI_BERRY", "a raced Yes moves no held item")
    Assert.equal(rig.bag:quantity("SITRUS_BERRY"), 2, "a raced Yes consumes no replacement")
    Assert.equal(rig.bag:quantity("CHERI_BERRY"), 999, "a raced Yes returns nothing extra")
    Assert.equal(rig.mons:partyRevision(), partyRevision, "a raced Yes publishes no party revision")
    Assert.equal(rig.bag:revision(), bagRevision, "a raced Yes publishes no bag revision of its own")
    Assert.isNil(rig.flow:takeResult(), "a raced Yes reports no terminal result")
    status = drive(rig, {})
    Assert.equal(status.page, "bag_browse", "input stays valid after the refused race")

    status = drive(rig, { { type = "confirm" } })
    status = driveToAction(rig, "give")
    status = settleParty(rig)
    status = drive(rig, { { type = "confirm" } })
    -- Retail has no same-item guard: the focused CHERI (same as held)
    -- prompts like any occupied-holder switch. The full return stack
    -- (999) does not block the question; a declined switch mutates
    -- nothing.
    Assert.equal(status.page, "party_give_target", "the same-item pick asks in the target child")
    Assert.equal(rig.mons:partyMon(0).heldItem, "CHERI_BERRY", "asking mutates nothing")
    Assert.equal(rig.bag:quantity("SITRUS_BERRY"), 2, "asking consumes nothing")
    Assert.equal(rig.mons:partyRevision(), partyRevision, "asking publishes no party revision")
    status = answerNo(rig)
    Assert.equal(status.page, "bag_browse", "declining the same-item switch returns to the originating bag")
    Assert.isNil(rig.flow:takeResult(), "declining reports no terminal result")

    Assert.isTrue(rig.bag:take("CHERI_BERRY", 998), "the retry frees the return stack")
    status = drive(rig, {})
    status = drive(rig, { { type = "navigate", direction = "right" } })
    status = drive(rig, { { type = "confirm" } })
    status = driveToAction(rig, "give")
    status = settleParty(rig)
    status = drive(rig, { { type = "confirm" } })
    Assert.equal(status.page, "party_give_target", "the freed pocket asks in the same target child")
    Assert.isTrue(rig.bag:add("POTION", 1), "the second race moves the bag revision")
    bagRevision = rig.bag:revision()
    status = answerYes(rig)
    Assert.equal(status.page, "bag_browse", "a stale Yes still returns to the originating bag")
    Assert.equal(rig.mons:partyMon(0).heldItem, "CHERI_BERRY", "a stale Yes moves no held item")
    Assert.equal(rig.bag:quantity("SITRUS_BERRY"), 2, "a stale Yes consumes no replacement")
    Assert.equal(rig.mons:partyRevision(), partyRevision, "a stale Yes publishes no party revision")
    Assert.equal(rig.bag:revision(), bagRevision, "a stale Yes publishes no bag revision of its own")
    Assert.isNil(rig.flow:takeResult(), "a stale Yes reports no terminal result")
    rig.flow:dispose()
  end
end

-- Finds a spare medicine item to serve as the exchange replacement: the
-- displaced potion stays absent from the bag while the replacement keeps
-- a stack of two, so its staged removal cannot free a medicine slot.
local function spareMedicineKey(bag, excluded)
  local catalog = bag:catalog()
  for nativeId = 0, 536 do
    local key = catalog:itemKeyByNativeId(nativeId)
    if key ~= excluded and catalog:item(key).pocket == "medicine" then
      return key
    end
  end
  error("the catalog carries no spare medicine item", 0)
end

-- Occupies every medicine slot while keeping the displaced item out, so
-- only a staged removal inside the same pocket could make room for it.
local function fillMedicinePocket(rig, excluded)
  local catalog = rig.bag:catalog()
  for nativeId = 0, 536 do
    if #rig.bag:pocketItems("medicine") >= catalog:pocket("medicine").capacity then
      break
    end
    local key = catalog:itemKeyByNativeId(nativeId)
    if key ~= excluded and catalog:item(key).pocket == "medicine" and rig.bag:quantity(key) == 0 then
      Assert.isTrue(rig.bag:add(key, 1), "the fixture must occupy the return pocket")
    end
  end
  Assert.equal(#rig.bag:pocketItems("medicine"), catalog:pocket("medicine").capacity, "the return pocket starts full")
end

local function stockFullPocketExchange(rig)
  occupyHolder(rig, 0, "POTION")
  local replacement = spareMedicineKey(rig.bag, "POTION")
  Assert.isTrue(rig.bag:add(replacement, 2), "the fixture must stock a replacement that keeps its stack")
  fillMedicinePocket(rig, "POTION")
  Assert.equal(rig.bag:quantity("POTION"), 0, "the held potion starts absent from the bag")
  Assert.isFalse(rig.bag:hasSpace("POTION", 1), "the return pocket starts full")
  rig.cursor:setPocket("medicine")
  rig.cursor:setPosition("medicine", 0)
  return replacement
end

-- Answers the held-item replacement question with Yes and settles until
-- the exchange resolves to visible feedback or a silent return.
local function answerYesAndSettle(rig)
  openPartyPrompt(rig)
  drive(rig, { { type = "confirm" } })
end

function T.tests.party_give_full_pocket_failure_shows_feedback_and_stays(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "party")
    local replacement = stockFullPocketExchange(rig)
    local partyRevision = rig.mons:partyRevision()
    local bagRevision = rig.bag:revision()

    local status = drive(rig, {})
    Assert.equal(status.page, "party_browse", "a party root opens the party browse page")
    status = settleParty(rig)
    status = drive(rig, { { type = "confirm" } })
    status = drivePartyMenu(rig, "item")
    status = drivePartyMenu(rig, "give")
    Assert.equal(status.page, "bag_pick_held", "party Give opens the held-item picker")
    Assert.equal(
      partyChild(status).selected and partyChild(status).selected.item,
      replacement,
      "the picker opens on the stocked replacement"
    )
    status = drive(rig, { { type = "confirm" } })
    Assert.equal(status.page, "party_browse", "the continuation Party child owns the replacement question")
    status = settleParty(rig)
    Assert.equal(status.child.state, "message", "the replacement question appears before Yes/No")
    Assert.equal(
      status.child.message.templateKey,
      "switchHeldPrompt",
      "the held-item question uses its generated template"
    )

    answerYesAndSettle(rig)
    status = driveUntil(rig, "the held-item result", 30, function(current)
      return current.child ~= nil and (current.child.state == "message" or current.child.state == "browse")
    end)
    Assert.equal(
      status.child.state,
      "message",
      "a genuine capacity failure shows feedback instead of finishing silently"
    )
    Assert.equal(status.child.message.templateKey, "bagFull", "the failure uses its generated full-bag template")
    Assert.equal(rig.mons:partyMon(0).heldItem, "POTION", "the failure moves no held item")
    Assert.equal(rig.bag:quantity(replacement), 2, "the failure consumes no replacement")
    Assert.equal(rig.bag:quantity("POTION"), 0, "the failure returns nothing")
    Assert.equal(rig.mons:partyRevision(), partyRevision, "the failure publishes no party revision")
    Assert.equal(rig.bag:revision(), bagRevision, "the failure publishes no bag revision")

    status = drive(rig, { { type = "confirm" } })
    Assert.equal(status.page, "party_browse", "acknowledging returns to the originating party")
    status = driveUntil(rig, "ordinary Party browse", 10, function(current)
      return current.child ~= nil and current.child.state == "browse"
    end)
    Assert.equal(partyChild(status).cursorNode, 0, "acknowledging resumes on the original mon")
    Assert.equal(rig.mons:partyMon(0).heldItem, "POTION", "acknowledging retries nothing")
    Assert.isNil(rig.flow:takeResult(), "the failure reports no terminal result")
    rig.flow:dispose()
  end
end

function T.tests.bag_give_full_pocket_failure_shows_feedback_then_rewinds(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  for _, versionId in ipairs(versions) do
    local rig = liveComposition(versionId, "bag")
    local replacement = stockFullPocketExchange(rig)
    local partyRevision = rig.mons:partyRevision()
    local bagRevision = rig.bag:revision()

    local status = drive(rig, {})
    Assert.equal(
      status.child.selected and status.child.selected.item,
      replacement,
      "the borrowed position selects the replacement"
    )
    status = drive(rig, { { type = "confirm" } })
    status = driveToActionMenu(rig)
    Assert.equal(status.child.state, "action_menu", "confirming opens the action menu")
    status = driveToAction(rig, "give")
    Assert.equal(status.page, "party_give_target", "choosing Give opens the party target page")
    status = settleParty(rig)
    status = drive(rig, { { type = "confirm" } })
    Assert.equal(status.page, "party_give_target", "the target child owns the replacement question")
    Assert.equal(status.child.state, "message", "the replacement question appears before Yes/No")
    Assert.equal(
      status.child.message.templateKey,
      "switchHeldPrompt",
      "the held-item question uses its generated template"
    )

    answerYesAndSettle(rig)
    status = driveUntil(rig, "the held-item result", 30, function(current)
      return (current.child ~= nil and current.child.state == "message") or current.page == "bag_browse"
    end)
    Assert.equal(
      status.page,
      "party_give_target",
      "a genuine capacity failure holds its feedback instead of rewinding silently"
    )
    Assert.equal(status.child.state, "message", "the failure shows feedback over the target page")
    Assert.equal(status.child.message.templateKey, "bagFull", "the failure uses its generated full-bag template")
    Assert.equal(rig.mons:partyMon(0).heldItem, "POTION", "the failure moves no held item")
    Assert.equal(rig.bag:quantity(replacement), 2, "the failure consumes no replacement")
    Assert.equal(rig.bag:quantity("POTION"), 0, "the failure returns nothing")
    Assert.equal(rig.mons:partyRevision(), partyRevision, "the failure publishes no party revision")
    Assert.equal(rig.bag:revision(), bagRevision, "the failure publishes no bag revision")

    status = drive(rig, { { type = "confirm" } })
    status = driveUntil(rig, "the originating Bag", 30, function(current)
      return current.page == "bag_browse"
    end)
    Assert.equal(rig.mons:partyMon(0).heldItem, "POTION", "acknowledging retries nothing")
    Assert.equal(rig.bag:quantity(replacement), 2, "acknowledging consumes nothing")
    Assert.isNil(rig.flow:takeResult(), "the failure reports no terminal result")
    rig.flow:dispose()
  end
end

-- Progression catalogs: a Rare Candy and a Fire Stone over a Chikorita
-- line that evolves at level six or with the stone, so one candy from
-- level five learns its level-six move and then evolves.
-- The synthetic Summary family behind presented move pickers: every
-- preparation demand is ready at once.
local function syntheticSummary(mons)
  local SummaryPresentationFixture = require("tests.support.SummaryPresentationFixture")
  local family = SummaryPresentationFixture.manifest()
  return {
    manifest = family,
    context = function()
      return SummaryPresentationFixture.context(mons:partyCount())
    end,
    readNavigation = function()
      return nil
    end,
    acquirePreparation = function()
      local lease = {}
      function lease:prepare(demand)
        return { kind = "ready", key = demand.key, assets = { manifest = family } }
      end
      function lease:release() end
      return lease
    end,
  }
end

local function progressionRig(versionId, makeEvolutionScene, level)
  local ItemCatalog = require("libs.items.src.ItemCatalog")
  local MonCatalog = require("libs.mons.src.MonCatalog")
  local itemRoot = ItemFixture.buildAssetRoot()
  local function record(nativeId, key, partyUse, fieldUseFunc)
    local entry = itemRoot.items["ITEM_" .. nativeId]
    itemRoot.items["ITEM_" .. nativeId] = nil
    entry.name = key
    entry.selectable = true
    entry.pocket = "items"
    entry.partyUse = partyUse
    entry.fieldUseFunc = fieldUseFunc
    itemRoot.items[key] = entry
  end
  record(50, "RARE_CANDY", { kind = "deferred", reason = "level_up", friendship = { lo = 5, med = 3, hi = 2 } }, 1)
  record(82, "FIRE_STONE", { kind = "deferred", reason = "evolution" }, 20)
  local itemCatalog = ItemCatalog.new(itemRoot)
  local monRoot = CatalogFixture.buildAssetRoot()
  monRoot.species.CHIKORITA.forms[0].evolutions = {
    { method = "level", level = 6, target = "TOTODILE", form = 0 },
    { method = "stone", item = "FIRE_STONE", target = "TOTODILE", form = 0 },
  }
  local catalog = MonCatalog.new(monRoot, itemCatalog)
  local mons = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xF1000002):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  Assert.isTrue(mons:giveMon({
    species = "CHIKORITA",
    level = level or 5,
    heldItem = "NONE",
    form = 0,
    location = 7,
    date = CatalogFixture.metDate(),
  }))
  local bag = HgssBagService.new({ catalog = itemCatalog })
  local cursor = BagCursor.new()
  local actions = PartyActions.new({ mons = mons, bag = bag })
  local icons = recordingIcons()
  local flow = openFlow(requireFlow(), {
    root = "bag",
    mons = mons,
    bag = bag,
    bagCursor = cursor,
    partyActions = actions,
    monCatalog = catalog,
    makeEvolutionScene = makeEvolutionScene,
    partyManifest = PartyCache.loadManifest(GeneratedCacheFixture.reader(versionId)),
    summary = syntheticSummary(mons),
    prepareIcons = icons.prepare,
    cancelIconPreparation = icons.cancel,
  })
  return { flow = flow, mons = mons, bag = bag, cursor = cursor, actions = actions, catalog = catalog }
end

-- A scene double that runs the real evolution flow to completion over the
-- request it was opened with and reports the captured result once.
local function completingScene(catalog, opened)
  local EvolutionFlow = require("libs.hgss.src.mons.EvolutionFlow")
  return function(request)
    opened[#opened + 1] = request
    local result = nil
    local child = {}
    function child.updateFixed()
      if result ~= nil then
        return
      end
      local flow = assert(EvolutionFlow.start(request.subject, request.context, catalog))
      EvolutionFlow.respond(flow, { choice = "accept" })
      while EvolutionFlow.step(flow).prompt ~= "complete" do
        EvolutionFlow.respond(flow, { choice = "continue" })
      end
      result = { kind = "evolution_complete", staged = EvolutionFlow.capture(flow) }
    end
    function child.status()
      return { open = true }
    end
    function child.takeResult()
      local taken = result
      result = nil
      return taken
    end
    function child.cancelPointerCapture() end
    function child.dispose() end
    return child
  end
end

local function useFromBag(rig, itemKey)
  rig.cursor:setPocket("items")
  rig.cursor:setPosition("items", 0)
  drive(rig, {})
  drive(rig, { { type = "confirm" } })
  local status = driveToAction(rig, "use")
  Assert.equal(status.page, "party_item_target", itemKey .. " opens the party target page")
  settleParty(rig)
  return drive(rig, { { type = "confirm" } })
end

local function untilChildState(rig, state)
  return driveUntil(rig, "party state " .. state, 40, function(current)
    return current.child ~= nil and current.child.state == state
  end)
end

function T.tests.rare_candy_shows_its_stats_learns_then_evolves_before_the_bag(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local opened = {}
  local rig
  rig = progressionRig(versions[1], function(request)
    return completingScene(rig.catalog, opened)(request)
  end)
  Assert.isTrue(rig.bag:add("RARE_CANDY", 2))
  useFromBag(rig, "RARE_CANDY")
  Assert.equal(rig.bag:quantity("RARE_CANDY"), 1, "the candy spends once before any dialogue")
  Assert.equal(rig.mons:derive(rig.mons:partyMon(0)).level, 6, "the level publishes with the spend")
  local status = untilChildState(rig, "message")
  Assert.equal(partyChild(status).message.templateKey, "levelUp")
  drive(rig, { { type = "confirm" } })
  status = untilChildState(rig, "level_up_stats")
  Assert.equal(partyChild(status).levelUpStats.page, "gains")
  drive(rig, { { type = "confirm" } })
  Assert.equal(partyChild(liveStatus(rig)).levelUpStats.page, "totals")
  drive(rig, { { type = "confirm" } })
  status = untilChildState(rig, "message")
  Assert.equal(partyChild(status).message.templateKey, "levelUpLearned", "the free slot learns its level move")
  Assert.equal(rig.mons:partyMon(0).moves[3].move, "RAZOR_LEAF")
  Assert.equal(#opened, 0, "evolution waits for every learning decision")
  drive(rig, { { type = "confirm" } })
  status = driveUntil(rig, "the reopened Bag", 60, function(current)
    return current.page == "bag_browse"
  end)
  Assert.equal(#opened, 1, "the final mon opens one level evolution scene")
  Assert.equal(opened[1].source, "field_level")
  Assert.equal(rig.mons:partyMon(0).species, "TOTODILE", "the completed scene publishes the evolved mon")
  Assert.equal(rig.mons:partyMon(0).moves[3].move, "RAZOR_LEAF", "the learned move survives evolution")
  Assert.equal(rig.bag:quantity("RARE_CANDY"), 1, "evolution never spends another candy")
  rig.flow:dispose()
end

function T.tests.evolution_stone_spends_only_with_its_published_evolution(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local opened = {}
  local rig
  rig = progressionRig(versions[1], function(request)
    return completingScene(rig.catalog, opened)(request)
  end)
  Assert.isTrue(rig.bag:add("FIRE_STONE", 1))
  useFromBag(rig, "FIRE_STONE")
  driveUntil(rig, "the evolution scene", 30, function(current)
    return current.page == "evolution"
  end)
  Assert.equal(opened[1].source, "field_item", "stones open a non-cancelable item evolution")
  Assert.equal(opened[1].context.trigger.item, "FIRE_STONE")
  Assert.equal(rig.bag:quantity("FIRE_STONE"), 1, "the scene opens before any spend")
  driveUntil(rig, "the reopened Bag", 30, function(current)
    return current.page == "bag_browse"
  end)
  Assert.equal(rig.mons:partyMon(0).species, "TOTODILE")
  Assert.equal(rig.bag:quantity("FIRE_STONE"), 0, "the stone spends with the published evolution")
  rig.flow:dispose()
end

function T.tests.evolution_stone_target_stamps_able_and_unable(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = progressionRig(versions[1], function()
    error("inspecting stone stamps must not open the evolution scene", 0)
  end)
  Assert.isTrue(rig.mons:giveMon({
    species = "TOTODILE",
    level = 5,
    heldItem = "NONE",
    form = 0,
    location = 7,
    date = CatalogFixture.metDate(),
  }))
  Assert.isTrue(
    rig.mons:giveEgg({ species = "CHIKORITA", locationOffset = 14, date = CatalogFixture.metDate() }),
    "the egg joins the party"
  )
  Assert.isTrue(rig.bag:add("FIRE_STONE", 1), "the fixture must stock the stone")
  rig.cursor:setPocket("items")
  rig.cursor:setPosition("items", 0)
  drive(rig, {})
  drive(rig, { { type = "confirm" } })
  local status = driveToAction(rig, "use")
  Assert.equal(status.page, "party_item_target", "stone Use opens the party target page")
  status = settleParty(rig)
  local slots = assert(partyChild(status).view.slots, "the target carries its slot facts")
  Assert.equal(slots[1].compatStamp, "evoAble", "the stone-compatible lead stamps ABLE")
  Assert.equal(slots[2].compatStamp, "evoUnable", "the incompatible mon stamps UNABLE")
  Assert.isTrue(slots[3].isEgg, "the third fixture is the egg")
  Assert.equal(slots[3].compatStamp, "evoUnable", "the egg stamps UNABLE")
  drive(rig, { { type = "navigate", direction = "right" } })
  drive(rig, { { type = "navigate", direction = "right" } })
  drive(rig, { { type = "confirm" } })
  local eggStatus = liveStatus(rig)
  Assert.equal(eggStatus.page, "party_item_target", "the stamped egg confirmation stays on the target")
  Assert.equal(partyChild(eggStatus).state, "choosing_item_target", "the shared input refusal keeps the target open")
  Assert.isNil(partyChild(eggStatus).message, "the egg refusal shows no message")
  Assert.equal(rig.bag:quantity("FIRE_STONE"), 1, "the egg refusal consumes nothing")
  rig.flow:dispose()
end

-- Pages through the three-page delete-a-move question: the Yes/No
-- prompt opens only once the last printer page is acknowledged.
local function askToDeleteAMove(rig)
  local status = untilChildState(rig, "message")
  Assert.equal(partyChild(status).message.templateKey, "learnMove", "a full set asks to delete a move")
  for page = 1, 3 do
    Assert.equal(partyChild(liveStatus(rig)).messagePage, page, "the question prints page " .. page)
    Assert.isNil(partyChild(liveStatus(rig)).prompt, "the prompt waits for the last page acknowledgement")
    drive(rig, { { type = "confirm" } })
  end
  status = untilChildState(rig, "confirm")
  Assert.equal(partyChild(status).messagePage, 3, "the prompt opens over the last page")
  return status
end

function T.tests.rare_candy_full_move_set_decline_keeps_the_moves_and_still_evolves(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local opened = {}
  local rig
  rig = progressionRig(versions[1], function(request)
    return completingScene(rig.catalog, opened)(request)
  end, 11)
  local movesBefore = {}
  for index, entry in ipairs(rig.mons:partyMon(0).moves) do
    movesBefore[index] = entry.move
  end
  Assert.equal(#movesBefore, 4, "the level-eleven fixture knows four moves")
  Assert.isTrue(rig.bag:add("RARE_CANDY", 1))
  useFromBag(rig, "RARE_CANDY")
  untilChildState(rig, "message")
  drive(rig, { { type = "confirm" } })
  untilChildState(rig, "level_up_stats")
  drive(rig, { { type = "confirm" } })
  drive(rig, { { type = "confirm" } })
  local status = askToDeleteAMove(rig)
  Assert.equal(partyChild(status).message.templateKey, "learnMove", "a full set asks to delete a move")
  drive(rig, { { type = "navigate", direction = "down" } })
  drive(rig, { { type = "confirm" } })
  for _ = 1, 12 do
    rig.flow:updateFixed({})
  end
  -- The stop question prints its pages before its prompt opens;
  -- acknowledge through them without answering yet.
  for _ = 1, 40 do
    if partyChild(liveStatus(rig)).state == "confirm" then
      break
    end
    drive(rig, { { type = "confirm" } })
  end
  status = untilChildState(rig, "confirm")
  Assert.equal(partyChild(status).message.templateKey, "stopTeach", "declining asks whether to stop")
  drive(rig, { { type = "confirm" } })
  status = untilChildState(rig, "message")
  Assert.equal(partyChild(status).message.templateKey, "didNotLearn")
  Assert.equal(#opened, 0, "the evolution check waits for the decision")
  drive(rig, { { type = "confirm" } })
  driveUntil(rig, "the reopened Bag", 60, function(current)
    return current.page == "bag_browse"
  end)
  Assert.equal(#opened, 1, "the declined move still leaves the level evolution")
  for index, move in ipairs(movesBefore) do
    Assert.equal(rig.mons:partyMon(0).moves[index].move, move, "declining keeps every move")
  end
  rig.flow:dispose()
end

-- Accepting the delete-a-move question hands off to the move picker; the
-- picked row is replaced, the Party child resumes over the same mon with
-- the paged forgot message and then the learned one, and only then does
-- the final level evolution check open its scene before the Bag returns.
function T.tests.rare_candy_picked_move_is_forgotten_then_learned_before_evolving(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local opened = {}
  local rig
  rig = progressionRig(versions[1], function(request)
    return completingScene(rig.catalog, opened)(request)
  end, 11)
  local movesBefore = {}
  for index, entry in ipairs(rig.mons:partyMon(0).moves) do
    movesBefore[index] = entry.move
  end
  Assert.isTrue(rig.bag:add("RARE_CANDY", 1))
  useFromBag(rig, "RARE_CANDY")
  untilChildState(rig, "message")
  drive(rig, { { type = "confirm" } })
  untilChildState(rig, "level_up_stats")
  drive(rig, { { type = "confirm" } })
  drive(rig, { { type = "confirm" } })
  local status = askToDeleteAMove(rig)
  local learning = partyChild(status).message.moveNames[1]
  drive(rig, { { type = "confirm" } })
  local promptStatus = untilChildState(rig, "message")
  Assert.equal(
    partyChild(promptStatus).message.templateKey,
    "forgetMove",
    "yes prompts which move to forget before the picker"
  )
  for _ = 1, 40 do
    if partyChild(liveStatus(rig)).state ~= "message" then
      break
    end
    drive(rig, { { type = "confirm" } })
  end
  driveUntil(rig, "the move picker", 60, function(current)
    return current.page == "move_pick" and current.transition == nil
  end)
  for _ = 1, 12 do
    rig.flow:updateFixed({})
  end
  Assert.equal(#rig.mons:partyMon(0).moves, 4, "the picker publishes nothing before a row is chosen")
  drive(rig, { { type = "confirm" } })
  Assert.equal(liveStatus(rig).page, "move_pick", "the first confirm only opens the forget confirm")
  drive(rig, { { type = "confirm" } })
  status = driveUntil(rig, "the resumed forgot message", 60, function(current)
    return current.page == "party_browse"
      and current.child ~= nil
      and current.child.state == "message"
      and current.child.message.templateKey == "forgotMove"
  end)
  local forgotten = assert(rig.catalog:move(movesBefore[1]).name, "the fixture names its moves")
  Assert.deepEqual(partyChild(status).message.moveNames, { forgotten }, "the forgot message names the picked move")
  for index, move in ipairs(movesBefore) do
    Assert.equal(
      rig.mons:partyMon(0).moves[index].move,
      move,
      "the source moveset remains live while the forgetting message displays"
    )
  end
  for index = 2, 4 do
    Assert.equal(rig.mons:partyMon(0).moves[index].move, movesBefore[index], "other rows keep their moves")
  end
  local pages = 0
  repeat
    pages = pages + 1
    Assert.equal(partyChild(liveStatus(rig)).messagePage, pages, "the forgot message turns one page per press")
    drive(rig, { { type = "confirm" } })
    status = liveStatus(rig)
  until partyChild(status).message == nil or partyChild(status).message.templateKey ~= "forgotMove"
  Assert.isTrue(pages > 1, "the forgot message spans several printer pages")
  status = untilChildState(rig, "message")
  Assert.equal(partyChild(status).message.templateKey, "learned", "the learned message follows the forgot pages")
  Assert.equal(
    rig.catalog:move(rig.mons:partyMon(0).moves[1].move).name,
    learning,
    "the picked row learns before the learned message"
  )
  Assert.equal(#opened, 0, "evolution waits for the learning messages")
  drive(rig, { { type = "confirm" } })
  driveUntil(rig, "the reopened Bag", 60, function(current)
    return current.page == "bag_browse"
  end)
  Assert.equal(#opened, 1, "the final mon opens one level evolution scene")
  Assert.equal(rig.mons:partyMon(0).species, "TOTODILE")
  Assert.equal(
    rig.catalog:move(rig.mons:partyMon(0).moves[1].move).name,
    learning,
    "the learned move survives evolution"
  )
  rig.flow:dispose()
end

function T.tests.rare_candy_aborts_a_stale_replacement_after_the_forgot_message(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local opened = {}
  local rig
  rig = progressionRig(versions[1], function(request)
    return completingScene(rig.catalog, opened)(request)
  end, 11)
  Assert.isTrue(rig.bag:add("RARE_CANDY", 1))
  useFromBag(rig, "RARE_CANDY")
  untilChildState(rig, "message")
  drive(rig, { { type = "confirm" } })
  untilChildState(rig, "level_up_stats")
  drive(rig, { { type = "confirm" } })
  drive(rig, { { type = "confirm" } })
  askToDeleteAMove(rig)
  drive(rig, { { type = "confirm" } })
  local promptStatus = untilChildState(rig, "message")
  Assert.equal(
    partyChild(promptStatus).message.templateKey,
    "forgetMove",
    "yes prompts which move to forget before the picker"
  )
  for _ = 1, 40 do
    if partyChild(liveStatus(rig)).state ~= "message" then
      break
    end
    drive(rig, { { type = "confirm" } })
  end
  driveUntil(rig, "the move picker", 60, function(current)
    return current.page == "move_pick" and current.transition == nil
  end)
  for _ = 1, 12 do
    rig.flow:updateFixed({})
  end
  drive(rig, { { type = "confirm" } })
  Assert.equal(liveStatus(rig).page, "move_pick", "the first confirm only opens the forget confirm")
  drive(rig, { { type = "confirm" } })
  local status = driveUntil(rig, "the resumed forgot message", 60, function(current)
    return current.page == "party_browse"
      and current.child ~= nil
      and current.child.state == "message"
      and current.child.message.templateKey == "forgotMove"
  end)
  local currentMon = rig.mons:partyMon(0)
  local previousMove = currentMon.moves[1].move
  local replacementMove = previousMove == "CUT" and "TACKLE" or "CUT"
  currentMon.moves[1].move = replacementMove
  local preparation, _ = rig.mons:preparePartyChanges(rig.mons:partyRevision(), {
    { slot = 0, mon = currentMon },
  })
  Assert.notNil(preparation, "the external move change stages")
  assert(preparation ~= nil, "the external move change is staged")
  Assert.isTrue(preparation.isCurrent(), "the staged external change remains current")
  preparation.publish()

  while partyChild(status).message ~= nil and partyChild(status).message.templateKey == "forgotMove" do
    drive(rig, { { type = "confirm" } })
    status = liveStatus(rig)
  end
  for _ = 1, 100 do
    status = liveStatus(rig)
    if status.page == "bag_browse" then
      break
    end
    if status.child ~= nil and status.child.state == "message" then
      drive(rig, { { type = "confirm" } })
    else
      rig.flow:updateFixed({})
    end
  end
  status = liveStatus(rig)
  Assert.equal(status.page, "bag_browse", "the stale loop returns to a valid Bag page")
  Assert.equal(rig.mons:partyMon(0).moves[1].move, replacementMove, "the stale pick leaves the changed move untouched")
  Assert.equal(#opened, 0, "a stale learning loop does not evolve the changed mon")
  Assert.equal(rig.bag:quantity("RARE_CANDY"), 0, "the already used candy stays spent")
  rig.flow:dispose()
end

-- Confirms through a teach question's printer pages until its yes/no
-- prompt opens over the last page. Transition and reveal ticks settle
-- silently; only the expected question's pages are confirmed.
local function openTeachQuestion(rig, templateKey)
  for _ = 1, 40 do
    local status = liveStatus(rig)
    if status.page == "party_item_target" then
      local child = partyChild(status)
      if child.message ~= nil and child.message.templateKey == templateKey then
        if child.state == "confirm" then
          return status
        end
        drive(rig, { { type = "confirm" } })
      else
        rig.flow:updateFixed({})
      end
    else
      rig.flow:updateFixed({})
    end
  end
  error("the " .. templateKey .. " question never opens its prompt", 0)
end

-- Drains one move slot to a fixed remainder through the live service,
-- so power-point tests start from a restorable deficit.
local function drainPp(rig, slot, moveIndex, left)
  local mon = rig.mons:partyMon(slot)
  local entry = assert(mon.moves[moveIndex + 1], "the setup move must exist")
  Assert.isTrue(entry.pp > left, "the drained fixture needs headroom above the remainder")
  mon.moves[moveIndex + 1].pp = left
  local preparation, reason = rig.mons:preparePartyChanges(rig.mons:partyRevision(), { { slot = slot, mon = mon } })
  Assert.isNil(reason, "power-point staging must prepare cleanly")
  assert(preparation).publish()
end

-- Machine-teaching target stamps and full-set dialogue through the real
-- flow children: the TM target screen marks every party slot from the
-- live compatibility check (retail party_context_menu.c
-- DrawPartyMonsList_UseTMHM); free, known, and incompatible selections
-- report with the retail copy and return to the originating bag instead
-- of lingering on the target screen; a full set asks before opening the
-- protected picker; declining or backing out asks whether to stop and
-- leaves everything untouched; accepting reports the forgotten and
-- learned moves in order before the bag returns.
local function teachRig(versionId, species, configureRoot)
  local ItemCatalog = require("libs.items.src.ItemCatalog")
  local MonCatalog = require("libs.mons.src.MonCatalog")
  local itemRoot = ItemFixture.buildAssetRoot()
  itemRoot.items.TM01.tmhmMoveNativeId = 331
  if configureRoot ~= nil then
    configureRoot(itemRoot)
  end
  local itemCatalog = ItemCatalog.new(itemRoot)
  local catalog = MonCatalog.new(CatalogFixture.buildAssetRoot(), itemCatalog)
  local mons = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xF1000003):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  for _, name in ipairs(species) do
    Assert.isTrue(
      mons:giveMon({
        species = name,
        level = 5,
        heldItem = "NONE",
        form = 0,
        location = 7,
        date = CatalogFixture.metDate(),
      }),
      "setup gift must enter the party"
    )
  end
  local bag = HgssBagService.new({ catalog = itemCatalog })
  local cursor = BagCursor.new()
  local actions = PartyActions.new({ mons = mons, bag = bag })
  local icons = recordingIcons()
  local flow = openFlow(requireFlow(), {
    root = "bag",
    mons = mons,
    bag = bag,
    bagCursor = cursor,
    partyActions = actions,
    monCatalog = catalog,
    partyManifest = PartyCache.loadManifest(GeneratedCacheFixture.reader(versionId)),
    summary = syntheticSummary(mons),
    prepareIcons = icons.prepare,
    cancelIconPreparation = icons.cancel,
  })
  return { flow = flow, mons = mons, bag = bag, cursor = cursor, actions = actions, catalog = catalog }
end

-- Confirming the stocked machine through the tmhm pocket: the borrowed
-- cursor parks on the machine, the action menu offers Use, and the
-- target page settles without choosing a slot yet.
local function openMachineTarget(rig)
  rig.cursor:setPocket("tmhm")
  rig.cursor:setPosition("tmhm", 0)
  drive(rig, {})
  drive(rig, { { type = "confirm" } })
  local status = driveToAction(rig, "use")
  Assert.equal(status.page, "bag_browse", "machine Use stays in the Bag for its confirmation")
  Assert.equal(assert(status.child).state, "machine_use", "machine Use starts its confirmation")
  for _ = 1, 300 do
    status = liveStatus(rig)
    if status.page == "party_item_target" then
      break
    end
    local child = assert(status.child, "the Bag stays live during machine use")
    if child.state == "machine_use" then
      if child.yesNoPrompt ~= nil then
        drive(rig, { { type = "confirm" } })
      elseif child.lowerMessage ~= nil then
        drive(rig, { { type = "confirm" } })
      else
        rig.flow:updateFixed({})
      end
    else
      rig.flow:updateFixed({})
    end
  end
  Assert.equal(liveStatus(rig).page, "party_item_target", "confirmed machine Use opens the party target page")
  return settleParty(rig)
end

local function moveKeysOf(mon)
  local keys = {}
  for _, entry in ipairs(assert(mon.moves, "stored mons carry their moves")) do
    keys[#keys + 1] = entry.move
  end
  return keys
end

-- Confirming a stocked medicine through the medicine pocket: the
-- borrowed cursor parks on the item, the action menu offers Use, and
-- the target page settles without choosing a slot yet.
local function openMedicineTarget(rig)
  rig.cursor:setPocket("medicine")
  rig.cursor:setPosition("medicine", 0)
  drive(rig, {})
  drive(rig, { { type = "confirm" } })
  local status = driveToAction(rig, "use")
  Assert.equal(status.page, "party_item_target", "medicine Use opens the party target page")
  return settleParty(rig)
end

-- Confirms through a terminal teach message's printer pages until it
-- leaves the message state.
local function acknowledgeTeachMessage(rig)
  for _ = 1, 40 do
    local child = partyChild(liveStatus(rig))
    if child.state ~= "message" then
      return liveStatus(rig)
    end
    drive(rig, { { type = "confirm" } })
  end
  error("the terminal teach message never acknowledges", 0)
end

local function answerTeachYes(rig)
  drive(rig, { { type = "confirm" } })
  -- Yes to the delete question prints the forget prompt (msg 60) before
  -- the picker opens; settle until it appears, then acknowledge it
  -- through its printer pages.
  for _ = 1, 40 do
    local child = partyChild(liveStatus(rig))
    if liveStatus(rig).page == "move_pick" then
      return
    end
    if child.state == "message" and child.message ~= nil and child.message.templateKey == "forgetMove" then
      acknowledgeTeachMessage(rig)
      return
    end
    rig.flow:updateFixed({})
  end
end

function T.tests.tm_teach_target_lists_compat_stamps_and_keeps_teach_prompt(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = teachRig(versions[1], { "CHIKORITA", "TOTODILE" })
  Assert.isTrue(
    rig.mons:giveEgg({ species = "CHIKORITA", locationOffset = 14, date = CatalogFixture.metDate() }),
    "the egg joins the party"
  )
  Assert.isTrue(rig.bag:add("TM01", 1), "the fixture must stock the teaching machine")
  local status = openMachineTarget(rig)
  local child = partyChild(status)
  Assert.equal(child.targetPromptKey, "teachTarget", "machine Use keeps the Teach prompt")
  local slots = assert(child.view.slots, "the target carries its slot facts")
  Assert.equal(slots[1].compatStamp, "able", "the compatible lead stamps ABLE")
  Assert.equal(slots[2].compatStamp, "unable", "the incompatible mon stamps UNABLE")
  Assert.isTrue(slots[3].isEgg, "the third fixture is the egg")
  Assert.equal(slots[3].compatStamp, "unable", "the egg stamps UNABLE")
  drive(rig, { { type = "navigate", direction = "right" } })
  drive(rig, { { type = "navigate", direction = "right" } })
  drive(rig, { { type = "confirm" } })
  local eggStatus = liveStatus(rig)
  Assert.equal(eggStatus.page, "party_item_target", "the stamped egg confirmation stays on the target")
  Assert.equal(partyChild(eggStatus).state, "choosing_item_target", "the shared input refusal keeps the target open")
  Assert.isNil(partyChild(eggStatus).message, "the egg refusal shows no message")
  Assert.equal(rig.bag:quantity("TM01"), 1, "the egg refusal consumes nothing")
  rig.flow:dispose()
end

function T.tests.tm_free_slot_teaches_then_returns_to_bag(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = teachRig(versions[1], { "CHIKORITA", "TOTODILE" })
  Assert.isTrue(rig.bag:add("TM01", 1), "the fixture must stock the teaching machine")
  openMachineTarget(rig)
  drive(rig, { { type = "confirm" } })
  local status = untilChildState(rig, "message")
  Assert.equal(partyChild(status).message.templateKey, "learned", "a free slot learns at once")
  Assert.deepEqual(moveKeysOf(rig.mons:partyMon(0)), { "TACKLE", "GROWL", "BULLET_SEED" })
  Assert.equal(rig.bag:quantity("TM01"), 0, "exactly one machine is spent")
  drive(rig, { { type = "confirm" } })
  status = driveUntil(rig, "the originating bag", 60, function(current)
    return current.page == "bag_browse"
  end)
  Assert.isNil(rig.flow:takeResult(), "the round trip reports no terminal result")
  rig.flow:dispose()
end

function T.tests.tm_known_and_incompatible_report_then_return_to_bag(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = teachRig(versions[1], { "CHIKORITA", "TOTODILE" })
  rig.mons:setMove(0, 2, "BULLET_SEED")
  Assert.isTrue(rig.bag:add("TM01", 1), "the fixture must stock the teaching machine")
  openMachineTarget(rig)
  drive(rig, { { type = "confirm" } })
  local status = untilChildState(rig, "message")
  Assert.equal(partyChild(status).message.templateKey, "teachKnown", "a known move reports it is known")
  Assert.equal(rig.bag:quantity("TM01"), 1, "the known report consumes nothing")
  acknowledgeTeachMessage(rig)
  driveUntil(rig, "the originating bag", 60, function(current)
    return current.page == "bag_browse"
  end)
  openMachineTarget(rig)
  drive(rig, { { type = "navigate", direction = "right" } })
  drive(rig, { { type = "confirm" } })
  status = untilChildState(rig, "message")
  Assert.equal(
    partyChild(status).message.templateKey,
    "teachIncompatible",
    "an incompatible mon reports it cannot learn"
  )
  Assert.equal(rig.bag:quantity("TM01"), 1, "the incompatible report consumes nothing")
  acknowledgeTeachMessage(rig)
  driveUntil(rig, "the originating bag", 60, function(current)
    return current.page == "bag_browse"
  end)
  Assert.isNil(rig.flow:takeResult(), "the round trip reports no terminal result")
  rig.flow:dispose()
end

function T.tests.tm_full_set_asks_before_opening_picker(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = teachRig(versions[1], { "CHIKORITA" })
  rig.mons:setMove(0, 2, "SYNTHESIS")
  rig.mons:setMove(0, 3, "REFLECT")
  Assert.isTrue(rig.bag:add("TM01", 1), "the fixture must stock the teaching machine")
  openMachineTarget(rig)
  drive(rig, { { type = "confirm" } })
  openTeachQuestion(rig, "learnMove")
  Assert.equal(liveStatus(rig).page, "party_item_target", "the forget question precedes the move picker")
  rig.flow:dispose()
end

function T.tests.tm_decline_forget_asks_stop_then_leaves_without_consuming(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = teachRig(versions[1], { "CHIKORITA" })
  rig.mons:setMove(0, 2, "SYNTHESIS")
  rig.mons:setMove(0, 3, "REFLECT")
  local before = moveKeysOf(rig.mons:partyMon(0))
  Assert.isTrue(rig.bag:add("TM01", 1), "the fixture must stock the teaching machine")
  openMachineTarget(rig)
  drive(rig, { { type = "confirm" } })
  openTeachQuestion(rig, "learnMove")
  drive(rig, { { type = "navigate", direction = "down" } })
  drive(rig, { { type = "confirm" } })
  openTeachQuestion(rig, "stopTeach")
  answerTeachYes(rig)
  local status = untilChildState(rig, "message")
  Assert.equal(partyChild(status).message.templateKey, "didNotLearn", "stopping reports the declined move")
  Assert.deepEqual(moveKeysOf(rig.mons:partyMon(0)), before, "declining keeps every move")
  Assert.equal(rig.bag:quantity("TM01"), 1, "declining consumes nothing")
  drive(rig, { { type = "confirm" } })
  driveUntil(rig, "the originating bag", 60, function(current)
    return current.page == "bag_browse"
  end)
  rig.flow:dispose()
end

function T.tests.tm_stop_no_returns_to_learn_question(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = teachRig(versions[1], { "CHIKORITA" })
  rig.mons:setMove(0, 2, "SYNTHESIS")
  rig.mons:setMove(0, 3, "REFLECT")
  Assert.isTrue(rig.bag:add("TM01", 1), "the fixture must stock the teaching machine")
  openMachineTarget(rig)
  drive(rig, { { type = "confirm" } })
  openTeachQuestion(rig, "learnMove")
  drive(rig, { { type = "navigate", direction = "down" } })
  drive(rig, { { type = "confirm" } })
  openTeachQuestion(rig, "stopTeach")
  drive(rig, { { type = "navigate", direction = "down" } })
  drive(rig, { { type = "confirm" } })
  openTeachQuestion(rig, "learnMove")
  Assert.equal(liveStatus(rig).page, "party_item_target", "re-asking stays on the target screen")
  Assert.equal(rig.bag:quantity("TM01"), 1, "re-asking consumes nothing")
  rig.flow:dispose()
end

function T.tests.tm_accept_forget_reports_both_beats_then_bag(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = teachRig(versions[1], { "CHIKORITA" })
  rig.mons:setMove(0, 2, "SYNTHESIS")
  rig.mons:setMove(0, 3, "REFLECT")
  Assert.isTrue(rig.bag:add("TM01", 1), "the fixture must stock the teaching machine")
  openMachineTarget(rig)
  drive(rig, { { type = "confirm" } })
  openTeachQuestion(rig, "learnMove")
  drive(rig, { { type = "confirm" } })
  local promptStatus = untilChildState(rig, "message")
  Assert.equal(
    partyChild(promptStatus).message.templateKey,
    "forgetMove",
    "yes prints the which-move-to-forget prompt before the picker"
  )
  Assert.equal(rig.bag:quantity("TM01"), 1, "the forget prompt spends nothing")
  acknowledgeTeachMessage(rig)
  driveUntil(rig, "the move picker", 60, function(current)
    return current.page == "move_pick" and current.transition == nil
  end)
  driveUntil(rig, "the active picker", 120, function(current)
    return current.child ~= nil and current.child.wrapperPhase == "active"
  end)
  drive(rig, { { type = "confirm" } })
  Assert.equal(liveStatus(rig).page, "move_pick", "the first confirm only opens the forget confirm")
  drive(rig, { { type = "confirm" } })
  local sawForgot = false
  local sawLearned = false
  for _ = 1, 60 do
    local child = partyChild(liveStatus(rig))
    if liveStatus(rig).page == "bag_browse" then
      break
    end
    if child.state == "message" and child.message ~= nil then
      if child.message.templateKey == "forgotMove" then
        sawForgot = true
        Assert.deepEqual(child.message.moveNames, { "Tackle" }, "the forgot message names the picked row")
        Assert.deepEqual(
          moveKeysOf(rig.mons:partyMon(0)),
          { "TACKLE", "GROWL", "SYNTHESIS", "REFLECT" },
          "the old moveset stays live while the forgot message displays"
        )
        Assert.equal(rig.bag:quantity("TM01"), 1, "the machine is spent only after the forgot message")
      elseif child.message.templateKey == "learned" then
        sawLearned = true
        Assert.equal(rig.bag:quantity("TM01"), 0, "the learned message follows the spent machine")
      end
      drive(rig, { { type = "confirm" } })
    else
      rig.flow:updateFixed({})
    end
  end
  Assert.isTrue(sawForgot, "the replacement reports the forgotten move")
  Assert.isTrue(sawLearned, "the learned message follows the forgot pages")
  Assert.equal(liveStatus(rig).page, "bag_browse", "the replacement returns to the bag")
  Assert.deepEqual(
    moveKeysOf(rig.mons:partyMon(0)),
    { "BULLET_SEED", "GROWL", "SYNTHESIS", "REFLECT" },
    "the picked row learns the machine move"
  )
  Assert.equal(rig.bag:quantity("TM01"), 0, "exactly one machine is spent")
  Assert.isNil(rig.flow:takeResult(), "the round trip reports no terminal result")
  rig.flow:dispose()
end

function T.tests.tm_picker_cancel_asks_stop(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = teachRig(versions[1], { "CHIKORITA" })
  rig.mons:setMove(0, 2, "SYNTHESIS")
  rig.mons:setMove(0, 3, "REFLECT")
  local before = moveKeysOf(rig.mons:partyMon(0))
  Assert.isTrue(rig.bag:add("TM01", 1), "the fixture must stock the teaching machine")
  openMachineTarget(rig)
  drive(rig, { { type = "confirm" } })
  openTeachQuestion(rig, "learnMove")
  answerTeachYes(rig)
  driveUntil(rig, "the move picker", 60, function(current)
    return current.page == "move_pick" and current.transition == nil
  end)
  driveUntil(rig, "the active picker", 120, function(current)
    return current.child ~= nil and current.child.wrapperPhase == "active"
  end)
  drive(rig, { { type = "dismiss" } })
  openTeachQuestion(rig, "stopTeach")
  Assert.deepEqual(moveKeysOf(rig.mons:partyMon(0)), before, "backing out publishes nothing")
  answerTeachYes(rig)
  local status = untilChildState(rig, "message")
  Assert.equal(partyChild(status).message.templateKey, "didNotLearn", "backing out reports the declined move")
  Assert.equal(rig.bag:quantity("TM01"), 1, "backing out consumes nothing")
  drive(rig, { { type = "confirm" } })
  driveUntil(rig, "the originating bag", 60, function(current)
    return current.page == "bag_browse"
  end)
  rig.flow:dispose()
end

function T.tests.medicine_refusal_reports_no_effect_then_returns_to_bag(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = teachRig(versions[1], { "CHIKORITA" })
  Assert.isTrue(rig.bag:add("POTION", 1), "the fixture must stock a potion")
  local partyRevision = rig.mons:partyRevision()
  local bagRevision = rig.bag:revision()
  openMedicineTarget(rig)
  drive(rig, { { type = "confirm" } })
  local status = untilChildState(rig, "message")
  Assert.equal(partyChild(status).message.templateKey, "noEffect", "a healthy mon reports no effect")
  Assert.equal(rig.bag:quantity("POTION"), 1, "the refusal consumes nothing")
  Assert.equal(rig.mons:partyRevision(), partyRevision, "the refusal publishes no party revision")
  Assert.equal(rig.bag:revision(), bagRevision, "the refusal publishes no bag revision")
  acknowledgeTeachMessage(rig)
  driveUntil(rig, "the originating bag", 60, function(current)
    return current.page == "bag_browse"
  end)
  Assert.isNil(rig.flow:takeResult(), "the round trip reports no terminal result")
  rig.flow:dispose()
end

function T.tests.pp_picker_success_reports_then_returns_to_bag(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = teachRig(versions[1], { "CHIKORITA" })
  drainPp(rig, 0, 0, 10)
  Assert.isTrue(rig.bag:add("ETHER", 1), "the fixture must stock an ether")
  openMedicineTarget(rig)
  drive(rig, { { type = "confirm" } })
  driveUntil(rig, "the move picker", 60, function(current)
    return current.page == "move_pick" and current.transition == nil
  end)
  driveUntil(rig, "the active picker", 120, function(current)
    return current.child ~= nil and current.child.wrapperPhase == "active"
  end)
  drive(rig, { { type = "confirm" } })
  local status = untilChildState(rig, "message")
  Assert.equal(partyChild(status).message.templateKey, "ppRestored", "the pick reports its restoration")
  Assert.equal(rig.mons:partyMon(0).moves[1].pp, 20, "the picked move regains power points")
  Assert.equal(rig.bag:quantity("ETHER"), 0, "exactly one ether is spent")
  acknowledgeTeachMessage(rig)
  driveUntil(rig, "the originating bag", 60, function(current)
    return current.page == "bag_browse"
  end)
  Assert.isNil(rig.flow:takeResult(), "the round trip reports no terminal result")
  rig.flow:dispose()
end

function T.tests.pp_picker_no_effect_reports_then_returns_to_bag(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = teachRig(versions[1], { "CHIKORITA" })
  local fullPp = rig.mons:partyMon(0).moves[1].pp
  Assert.isTrue(rig.bag:add("ETHER", 1), "the fixture must stock an ether")
  openMedicineTarget(rig)
  drive(rig, { { type = "confirm" } })
  driveUntil(rig, "the move picker", 60, function(current)
    return current.page == "move_pick" and current.transition == nil
  end)
  driveUntil(rig, "the active picker", 120, function(current)
    return current.child ~= nil and current.child.wrapperPhase == "active"
  end)
  drive(rig, { { type = "confirm" } })
  local status = untilChildState(rig, "message")
  Assert.equal(partyChild(status).message.templateKey, "noEffect", "an unaffected move reports no effect")
  Assert.equal(rig.mons:partyMon(0).moves[1].pp, fullPp, "no effect changes no power points")
  Assert.equal(rig.bag:quantity("ETHER"), 1, "no effect consumes no ether")
  acknowledgeTeachMessage(rig)
  driveUntil(rig, "the originating bag", 60, function(current)
    return current.page == "bag_browse"
  end)
  Assert.isNil(rig.flow:takeResult(), "the no-effect round trip reports no terminal result")
  rig.flow:dispose()
end

function T.tests.pp_picker_cancel_returns_to_target_without_publishing(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = teachRig(versions[1], { "CHIKORITA" })
  drainPp(rig, 0, 0, 10)
  Assert.isTrue(rig.bag:add("ETHER", 1), "the fixture must stock an ether")
  openMedicineTarget(rig)
  drive(rig, { { type = "confirm" } })
  driveUntil(rig, "the move picker", 60, function(current)
    return current.page == "move_pick" and current.transition == nil
  end)
  driveUntil(rig, "the active picker", 120, function(current)
    return current.child ~= nil and current.child.wrapperPhase == "active"
  end)
  drive(rig, { { type = "dismiss" } })
  local status = driveUntil(rig, "the pending target page", 60, function(current)
    return current.page == "party_item_target" and current.transition == nil
  end)
  status = settleParty(rig)
  Assert.equal(partyChild(status).state, "choosing_item_target", "backing out resumes target selection")
  Assert.equal(rig.mons:partyMon(0).moves[1].pp, 10, "backing out restores nothing")
  Assert.equal(rig.bag:quantity("ETHER"), 1, "backing out consumes nothing")
  rig.flow:dispose()
end

local function sacredAshRig(versionId, species)
  return teachRig(versionId, species, function(root)
    root.items["ITEM_44"] = nil
    root.items.SACRED_ASH = {
      nativeId = 44,
      price = 200,
      pocket = "medicine",
      name = "Sacred Ash",
      nameIndefinite = "some Sacred Ash",
      namePlural = "Sacred Ashes",
      description = "Sacred Ash description",
      preventToss = false,
      selectable = true,
      isBall = false,
      friendshipBoost = false,
      icon = "SACRED_ASH",
      isHm = false,
      canHold = true,
      heldFormEffect = "none",
      fieldUseFunc = 1,
      partyUse = { kind = "revive_all" },
    }
  end)
end

local function faintSlots(rig, slotsToFaint)
  local updates = {}
  for _, slot in ipairs(slotsToFaint) do
    local mon = rig.mons:partyMon(slot)
    mon.condition.currentHp = 0
    updates[#updates + 1] = { slot = slot, mon = mon }
  end
  local prepared, reason = rig.mons:preparePartyChanges(rig.mons:partyRevision(), updates)
  Assert.isNil(reason, "fainting the setup party must prepare cleanly")
  assert(prepared).publish()
end

local function useSacredAsh(rig)
  rig.cursor:setPocket("medicine")
  rig.cursor:setPosition("medicine", 0)
  drive(rig, {})
  drive(rig, { { type = "confirm" } })
  local status = driveToAction(rig, "use")
  Assert.equal(status.page, "party_revive_all", "Sacred Ash bypasses the target picker")
  return status
end

local function reviveMessage(rig, expectedName)
  return driveUntil(rig, "the revived message for " .. tostring(expectedName), 200, function(current)
    return current.page == "party_revive_all"
      and current.child ~= nil
      and current.child.state == "message"
      and current.child.message ~= nil
      and current.child.message.templateKey == "revived"
      and (expectedName == nil or current.child.message.displayName == expectedName)
  end)
end

function T.tests.sacred_ash_visits_every_fainted_slot_with_its_own_message(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = sacredAshRig(versions[1], { "CHIKORITA", "TOTODILE" })
  faintSlots(rig, { 0, 1 })
  Assert.isTrue(rig.bag:add("SACRED_ASH", 1), "the fixture must stock a sacred ash")
  local partyRevision = rig.mons:partyRevision()
  local bagRevision = rig.bag:revision()
  useSacredAsh(rig)
  local active = driveUntil(rig, "the revive-all reveal", 200, function(current)
    return current.page == "party_revive_all"
      and current.child ~= nil
      and current.child.preparationState == "ready"
      and current.child.state == "item_use_anim"
  end)
  Assert.equal(active.child.context, "revive_all", "the party opens directly in the revive-all context")
  Assert.equal(rig.bag:quantity("SACRED_ASH"), 0, "one Sacred Ash is consumed for the whole party")
  Assert.equal(rig.mons:partyRevision(), partyRevision + 1, "the whole party publishes one revision")
  Assert.equal(rig.bag:revision(), bagRevision + 1, "the bag publishes one revision for the single spend")
  local first = reviveMessage(rig, "CHIKORITA")
  Assert.equal(first.child.message.templateKey, "revived", "the first fainted slot reports its revival")
  drive(rig, { { type = "confirm" } })
  local second = reviveMessage(rig, "TOTODILE")
  Assert.equal(second.child.message.templateKey, "revived", "the next fainted slot reports its own revival")
  Assert.notNil(second.child.message.displayName, "the second revived message names its slot")
  drive(rig, { { type = "confirm" } })
  driveUntil(rig, "the originating bag after Sacred Ash", 200, function(current)
    return current.page == "bag_browse"
  end)
  Assert.isNil(rig.flow:takeResult(), "the Sacred Ash round trip reports no terminal result")
  rig.flow:dispose()
end

function T.tests.sacred_ash_with_no_fainted_slots_reports_no_effect_without_consuming(context)
  local versions = readyVersions()
  if #versions == 0 then
    if context ~= nil and type(context.hasCapability) == "function" then
      context:skip("requires rom_dump and prepared assets")
    end
    error("menu flow needs a ready versioned cache", 0)
  end
  local rig = sacredAshRig(versions[1], { "CHIKORITA" })
  Assert.isTrue(rig.bag:add("SACRED_ASH", 1), "the fixture must stock a sacred ash")
  local partyRevision = rig.mons:partyRevision()
  local bagRevision = rig.bag:revision()
  useSacredAsh(rig)
  local status = driveUntil(rig, "the Sacred Ash no-effect message", 200, function(current)
    return current.page == "party_revive_all"
      and current.child ~= nil
      and current.child.state == "message"
      and current.child.message ~= nil
      and current.child.message.templateKey == "noEffect"
  end)
  Assert.equal(status.child.message.templateKey, "noEffect", "a healthy party reports no effect")
  Assert.equal(rig.bag:quantity("SACRED_ASH"), 1, "the no-effect path consumes no Sacred Ash")
  Assert.equal(rig.mons:partyRevision(), partyRevision, "the no-effect path publishes no party revision")
  Assert.equal(rig.bag:revision(), bagRevision, "the no-effect path publishes no bag revision")
  drive(rig, { { type = "confirm" } })
  driveUntil(rig, "the originating bag after the refusal", 200, function(current)
    return current.page == "bag_browse"
  end)
  rig.flow:dispose()
end

return T
