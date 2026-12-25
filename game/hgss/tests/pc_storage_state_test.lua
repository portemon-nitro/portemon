-- Storage child opens in each retail mode across the supported measured
-- topologies and returns cleanly without taking custody from the domain.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local FakeGraphics = require("tests.support.FakeGraphics")
local Mon = require("libs.mons.src.Mon")
local RasterEncoder = require("tests.support.RasterEncoder")
local PcStorageRenderer = require("libs.hgss.src.ui.PcStorageRenderer")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local ItemFixture = require("libs.items.tests.item_fixture")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonAssetSchema = require("libs.assets.src.MonAssetSchema")
local MonCatalog = require("libs.mons.src.MonCatalog")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local MonCache = require("libs.assets.src.MonCache")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local PcStorageState = require("game.hgss.src.pc.StorageScreenState")
local BoxNamingState = require("game.hgss.src.pc.BoxNamingState")
local PcPresentationFixture = require("tests.support.PcPresentationFixture")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local MenuSurface = require("libs.ui.src.MenuSurface")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}
local stateImageOwner, stateRenderer, admitStateView

local function monService(configuredCount)
  local catalog = CatalogFixture.makeCatalog()
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(
      Party.new():capture(),
      Lcrng.new(0x12345678):capture(),
      nil,
      configuredCount and { configuredCount = configuredCount } or nil
    ),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0x87654321, catalog)
  Assert.isTrue(service:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  return service
end

local function hostPointForRect(state, rect)
  local plan = state._session:plan()
  local x, y
  for _, pane in ipairs(plan.panes) do
    local placement = pane.placement
    if
      pane.interactive
      and placement ~= nil
      and rect.x + rect.width <= placement.logicalWidth
      and rect.y + rect.height <= placement.logicalHeight
    then
      x, y = LayoutGeometry.logicalToHost(placement, rect.x + rect.width / 2, rect.y + rect.height / 2)
      break
    end
  end
  assert(x ~= nil and y ~= nil, "Storage hit target has a placed pane")
  return x, y
end

local function rawPointerAt(state, rect, pointerId)
  local x, y = hostPointForRect(state, rect)
  state:updateFixed({
    { type = "pointer_down", pointerId = pointerId, x = x, y = y },
    { type = "pointer_up", pointerId = pointerId, x = x, y = y },
  })
end

local function rawPointerDrag(state, fromRect, toRect, pointerId)
  local fromX, fromY = hostPointForRect(state, fromRect)
  local toX, toY = hostPointForRect(state, toRect)
  state:updateFixed({
    { type = "pointer_down", pointerId = pointerId, x = fromX, y = fromY },
    { type = "pointer_move", pointerId = pointerId, x = toX, y = toY },
    { type = "pointer_up", pointerId = pointerId, x = toX, y = toY },
  })
end

-- Admitted-plan queries replacing the retired duplicate hit arrays:
-- descriptors come from the live session's resting token.
local function planTarget(state, id)
  return MenuSurface.targetById(state._session:plan().content.menuPlan, id)
end

local function touchableCount(state, prefix)
  local count = 0
  for _, target in ipairs(MenuSurface.targets(state._session:plan().content.menuPlan)) do
    if target.touchable and target.id:sub(1, #prefix) == prefix then
      count = count + 1
    end
  end
  return count
end

local function hostPointForLogical(state, x, y)
  local plan = state._session:plan()
  for _, pane in ipairs(plan.panes) do
    if pane.interactive and pane.placement ~= nil then
      local hx, hy = LayoutGeometry.logicalToHost(pane.placement, x, y)
      if hx ~= nil then
        return hx, hy
      end
    end
  end
  error("Storage logical point has no placed pane")
end

local function touchDownAt(state, rect, pointerId)
  local x, y = hostPointForRect(state, rect)
  state:updateFixed({ { type = "pointer_down", pointerId = pointerId, x = x, y = y } })
end

local function touchMoveToRect(state, rect, pointerId)
  local x, y = hostPointForRect(state, rect)
  state:updateFixed({ { type = "pointer_move", pointerId = pointerId, x = x, y = y } })
end

local function touchUpAt(state, rect, pointerId)
  local x, y = hostPointForRect(state, rect)
  state:updateFixed({ { type = "pointer_up", pointerId = pointerId, x = x, y = y } })
end

local function setActiveBox(mons, box)
  local change = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { activeBox = box }))
  change.publish()
end

-- `coverage` picks the alternative holder's release-check set: "both" covers
-- Surf and Fly (so the selected mon may leave), "surf" leaves Fly uncovered
-- (so the mon comes back).
local function releaseService(coverage)
  local root = CatalogFixture.buildAssetRoot()
  for _, entry in ipairs({ { "SURF", 57 }, { "FLY", 19 } }) do
    local move = {}
    for key, value in pairs(root.moves.TACKLE) do
      move[key] = value
    end
    move.nativeId = entry[2]
    move.name = entry[1]
    root.moves[entry[1]] = move
  end
  Assert.isTrue(MonAssetSchema.assertCatalog(root))
  local catalog = MonCatalog.new(root, CatalogFixture.makeItemCatalog())
  local mons = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0x10203040):capture(), nil, { configuredCount = 37 }),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0x23456789, catalog)
  for _ = 1, 2 do
    Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  end
  mons:setMove(0, 0, "SURF")
  mons:setMove(0, 1, "FLY")
  local alternative = mons:partyMon(1)
  alternative.moves[1] = { move = "SURF", pp = catalog:move("SURF").basePp, ppUps = 0 }
  if coverage ~= "surf" then
    alternative.moves[2] = { move = "FLY", pp = catalog:move("FLY").basePp, ppUps = 0 }
  end
  local boxed = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 36, slot = 29, mon = alternative } } }))
  boxed.publish()
  return mons
end

local function setPartyHeldItem(mons, item)
  local mon = mons:partyMon(0)
  mon.heldItem = item
  local change = assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 0, mon = mon } }))
  change.publish()
end

local function heldItemPicker(item)
  return function()
    local pending = true
    return {
      updateFixed = function() end,
      takeIntent = function()
        if pending then
          pending = false
          return { kind = "pick", item = item }
        end
      end,
      takeResult = function()
        return nil
      end,
      status = function()
        return {}
      end,
      dispose = function() end,
    }
  end
end

-- The source release prompt opens on NO; the player moves the highlight to
-- YES and confirms it to start the release scan.
local function confirmReleaseYes(state)
  state:updateFixed({ { type = "navigate", direction = "up" } })
  state:updateFixed({ { type = "confirm" } })
end

-- Acknowledges the release's two message lines (released/bye-bye, or
-- came-back/worried) with the input the source waits for. The first input
-- only advances the pair; the second (for a removal) finally deletes the mon.
local function acknowledgeReleaseMessages(state)
  local check = state:status().releaseCheck
  while check ~= nil and (check.outcome == "released" or (check.outcome == "returned" and not check.acknowledged)) do
    state:updateFixed({ { type = "navigate", direction = "up" } })
    check = state:status().releaseCheck
  end
  return check
end

-- Confirms the armed release and ticks the concurrent shrink/scan to its
-- terminal phase, without acknowledging the messages that follow.
local function settleReleaseScan(state)
  confirmReleaseYes(state)
  local check = state:status().releaseCheck
  local ticks = 1
  local scanTicks = math.ceil(check.total / 15)
  local limit = scanTicks + PcStorageGeometry.RELEASE_GROW_TICKS
  while check.outcome == "pending" do
    Assert.isTrue(ticks <= limit, "the concurrent shrink/scan finishes within its budget")
    state:updateFixed({})
    ticks = ticks + 1
    check = state:status().releaseCheck
  end
  Assert.equal(check.scanned, check.total, "the fixed-tick scan covers every candidate address")
  if check.outcome == "returned" then
    Assert.equal(ticks, scanTicks + PcStorageGeometry.RELEASE_GROW_TICKS, "a came-back mon grows back after the scan")
  else
    Assert.equal(ticks, scanTicks, "the source scan visits fifteen addresses on each fixed tick")
  end
  return check, ticks, scanTicks
end

local function finishReleaseScan(state)
  state:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
  Assert.equal(state:status().releaseCheck.outcome, "confirm")
  local check = settleReleaseScan(state)
  return acknowledgeReleaseMessages(state) or check
end

local function measurement(configuration)
  if configuration == "dualDisplay" then
    return {
      width = 512,
      height = 384,
      topology = ScreenTopology.dualDisplay(
        { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, role = "world", touch = false },
        { id = "sub", rect = { x = 256, y = 0, width = 256, height = 192 }, role = "auxiliary", touch = true }
      ),
      pixelRatio = 1,
      signature = "pc-storage-test:dual",
    }
  end
  local dimensions = {
    nativeLike = { width = 256, height = 192 },
    wide = { width = 512, height = 192 },
    tall = { width = 384, height = 512 },
  }
  local size = dimensions[configuration]
  return {
    width = size.width,
    height = size.height,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = size.width, height = size.height },
      role = "world",
      touch = true,
    }),
    pixelRatio = 1,
    signature = "pc-storage-test:" .. configuration,
  }
end

local function openOptions(mons, mode, configuration)
  return {
    mode = mode,
    mons = mons,
    bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() }),
    manifest = PcPresentationFixture.manifest(),
    measureDisplay = function()
      return measurement(configuration)
    end,
    audio = { play = function() end },
    dexNumber = function() end,
    charmap = CatalogFixture.CHARMAP,
    icons = {},
    portraits = {},
    childFactories = {},
  }
end

-- Occupies every medicine slot while keeping one chosen item out, so an
-- addition of that item can only fit once a slot frees up.
local function fillMedicineExcept(bag, excluded)
  local catalog = bag:catalog()
  for nativeId = 0, 536 do
    if #bag:pocketItems("medicine") >= catalog:pocket("medicine").capacity then
      break
    end
    local key = catalog:itemKeyByNativeId(nativeId)
    if key ~= excluded and catalog:item(key).pocket == "medicine" and bag:quantity(key) == 0 then
      Assert.isTrue(bag:add(key, 1), "setup must occupy the medicine pocket")
    end
  end
  Assert.equal(#bag:pocketItems("medicine"), catalog:pocket("medicine").capacity, "setup fills every medicine slot")
end

function T.each_mode_closes_without_moving_or_erasing_domain_custody()
  for mode = 0, 3 do
    for _, configuration in ipairs({ "dualDisplay", "nativeLike", "wide", "tall" }) do
      local mons = monService()
      local beforeParty = mons:partyMon(0)
      local beforePartyRevision = mons:partyRevision()
      local beforeBoxRevision = mons:boxRevision()
      local state = PcStorageState.new(openOptions(mons, mode, configuration))
      local status = state:status()
      Assert.equal(status.mode, mode, "mode remains a retail mode across layouts")
      Assert.equal(status.activeBox, 0)
      Assert.isNil(status.carry, "opening never removes a mon from domain custody")
      Assert.isTrue(state:isActive())
      state:cancel("test-close")
      local result = state:result()
      Assert.equal(result.kind, "closed")
      Assert.isNil(state:result(), "close result is consumed once")
      Assert.isFalse(state:isActive())
      Assert.deepEqual(mons:partyMon(0), beforeParty)
      Assert.equal(mons:partyRevision(), beforePartyRevision)
      Assert.equal(mons:boxRevision(), beforeBoxRevision)
      state:dispose()
    end
  end
end

function T.deposit_and_withdraw_run_through_the_mode_menus()
  local mons = monService()
  local extra = CatalogFixture.makeFactory(0x11223344, mons:catalog())
  Assert.isTrue(mons:addMon(extra:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  local deposit = PcStorageState.new(openOptions(mons, 0, "wide"))
  deposit:updateFixed({ { type = "confirm" } })
  Assert.equal(deposit:status().phase, "menu")
  Assert.equal(deposit:status().menu.actions[1], "deposit")
  deposit:updateFixed({ { type = "confirm" } })
  Assert.notNil(deposit:status().carry, "deposit keeps source custody while choosing the destination")
  deposit:updateFixed({ { type = "confirm" } })
  Assert.isNil(deposit:status().carry)
  Assert.equal(mons:partyCount(), 1)
  Assert.notNil(mons:boxMon(0, 0), "deposit publishes into the focused box slot")
  deposit:dispose()

  local withdraw = PcStorageState.new(openOptions(mons, 1, "wide"))
  withdraw:updateFixed({ { type = "storage_target", target = { kind = "box", slot = 0 } } })
  withdraw:updateFixed({ { type = "confirm" } })
  Assert.equal(withdraw:status().menu.actions[1], "withdraw")
  withdraw:updateFixed({ { type = "confirm" } })
  -- PCBox_TryWithdraw commits on choice: the panel slides in while the mon
  -- travels into the party's last slot, then slides back out; the hand
  -- never arms.
  Assert.isNil(withdraw:status().carry, "withdraw commits on choice without arming the hand")
  Assert.isNil(mons:boxMon(0, 0), "the withdrawn mon leaves the box at once")
  Assert.equal(mons:partyCount(), 2, "the withdrawn mon joins the party at once")
  Assert.equal(withdraw:_view().transferSide, "right", "the mon travels with the right party panel")
  withdraw:_view().onTransferComplete()
  Assert.isNil(withdraw:status().visualView.transferSide, "the flight retires its panel")
  withdraw:dispose()
end

function T.retail_lists_follow_each_mode_and_context()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x55667788, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  local boxed = mons:partyMon(1)
  local stored = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 4, mon = boxed } } }))
  stored.publish()
  local function boxTap(slot)
    return { type = "storage_target", target = { kind = "box", box = 0, slot = slot } }
  end

  -- Deposit mode hit-tests only the party tray until a deposit asks where.
  local deposit = PcStorageState.new(openOptions(mons, 0, "wide"))
  Assert.equal(touchableCount(deposit, "box:"), 0, "deposit mode has no box touch targets")
  deposit:updateFixed({ boxTap(4) })
  Assert.deepEqual(deposit:status().focus, { domain = "party", slot = 0 }, "a box tap in deposit mode is ignored")
  deposit:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(deposit:status().menu.actions, { "deposit", "summary", "markings", "release" })
  deposit:updateFixed({ { type = "confirm" } })
  Assert.equal(touchableCount(deposit, "box:"), 0, "the deposit selector replaces the box grid")
  Assert.equal(assert(deposit:_view().boxTray).mode, "deposit", "a deposit opens the source box selector")
  deposit:dispose()

  -- Withdraw mode lists a box mon, and leaves empty slots without a list.
  local withdraw = PcStorageState.new(openOptions(mons, 1, "wide"))
  withdraw:updateFixed({ boxTap(4), { type = "confirm" } })
  Assert.deepEqual(withdraw:status().menu.actions, { "withdraw", "summary", "markings", "release" })
  withdraw:updateFixed({ { type = "cancel" }, boxTap(9), { type = "confirm" } })
  Assert.equal(withdraw:status().phase, "browse", "an empty box slot opens no list")
  withdraw:dispose()

  -- Move mode selects the mon and lists its actions; the MOVE row is what puts
  -- it on the hand and slides the box tray open (PCBox_SelectMoveModeBoxMon
  -- only selects).
  local move = PcStorageState.new(openOptions(mons, 2, "wide"))
  move:updateFixed({ boxTap(4), { type = "confirm" } })
  Assert.equal(move:status().phase, "menu", "selecting a mon opens its list without picking it up")
  Assert.deepEqual(move:status().menu.actions, { "move", "summary", "heldItems", "markings", "release" })
  Assert.equal(move:status().menu.selected, 1, "MOVE is the highlighted entry")
  move:updateFixed({ { type = "action", action = "markings" } })
  Assert.equal(move:status().phase, "editor", "another entry runs from the list")
  Assert.isNil(move:status().carry)
  move:dispose()

  -- The MOVE row picks the mon up and opens the box tray with it on the hand.
  local holdMove = PcStorageState.new(openOptions(mons, 2, "wide"))
  holdMove:updateFixed({ boxTap(4), { type = "confirm" }, { type = "confirm" } })
  Assert.equal(holdMove:status().phase, "carry", "the MOVE row puts the mon on the hand")
  Assert.equal(assert(holdMove:_view().boxTray).mode, "box", "the MOVE row slides the box tray open")
  Assert.equal(holdMove._grid:layoutName(), "tray", "the held mon moves through the tray layout")
  holdMove:dispose()

  -- Item mode lists one BAG/GIVE row and lifts a held item for a pointer swap.
  local held = mons:partyMon(0)
  held.heldItem = "POTION"
  assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 0, mon = held } })).publish()
  local items = PcStorageState.new(openOptions(mons, 3, "wide"))
  items:updateFixed({ { type = "party" } })
  items:updateFixed({ { type = "storage_target", target = { kind = "party", slot = 0 } } })
  items:updateFixed({ { type = "confirm" } })
  Assert.equal(items:status().phase, "carry", "a tapped held item rides the hand")
  Assert.deepEqual(items:status().menu.actions, { "bagItem" }, "the item list carries the BAG row")
  items:dispose()

  -- An item-less mon offers GIVE instead.
  local give = PcStorageState.new(openOptions(mons, 3, "wide"))
  give:updateFixed({ { type = "party" } })
  give:updateFixed({ { type = "storage_target", target = { kind = "party", slot = 1 } } })
  give:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(give:status().menu.actions, { "giveItem" }, "an empty hand offers GIVE")
  Assert.isNil(give:status().carry, "GIVE does not lift an item")
  give:dispose()

  -- HELD ITEMS is one entry that branches on the held item: take it back here,
  -- or open the Bag to give one when the mon holds nothing.
  local holdOptions = openOptions(mons, 2, "wide")
  local pickerOpened = 0
  local pickPending = true
  holdOptions.childFactories = {
    heldItemPicker = function()
      pickerOpened = pickerOpened + 1
      return {
        updateFixed = function() end,
        takeIntent = function()
          if pickPending then
            pickPending = false
            return { kind = "pick", item = "POTION" }
          end
        end,
        status = function()
          return {}
        end,
        dispose = function() end,
      }
    end,
  }
  local hold = PcStorageState.new(holdOptions)
  hold:updateFixed({ { type = "party" } })
  hold:updateFixed({ { type = "action", action = "heldItems" } })
  Assert.equal(hold:_view().message.id, 23, "taking asks the source confirmation")
  hold:updateFixed({ { type = "confirm" } })
  Assert.equal(mons:partyMon(0).heldItem, "NONE", "a held item is taken back to the Bag")
  Assert.equal(holdOptions.bag:quantity("POTION"), 1)
  hold:updateFixed({ { type = "confirm" } })
  hold:updateFixed({ { type = "action", action = "heldItems" } })
  Assert.equal(pickerOpened, 1, "an empty hand opens the Bag picker to give an item")
  Assert.equal(hold:status().childKind, "heldItemPicker")
  hold:updateFixed({})
  Assert.equal(mons:partyMon(0).heldItem, "POTION", "the picker's item lands on the mon")
  local given = hold:_view().message
  Assert.notNil(given, "giving an item prints its result line")
  Assert.equal(given.id, 16, "giving prints ... is now being held.")
  Assert.equal(given.subject, "Potion", "the line names the given item")
  hold:dispose()

  -- The title plate opens the Wallpaper / Name pair.
  local title = PcStorageState.new(openOptions(mons, 1, "wide"))
  local plan = title._session:plan()
  local event = plan.mapInput({ type = "pointer_down", pointerId = "title-tap", x = 84, y = 28 }, title:_view(), plan)
  Assert.equal(event.type, "storage_pointer_down")
  Assert.deepEqual(
    MenuSurface.hitTest(plan.content.menuPlan, 84, 28).action.event,
    { type = "box_title" },
    "the title plate raises its own event"
  )
  title:updateFixed({ event })
  Assert.deepEqual(title:status().menu.actions, { "wallpaper", "boxName" })
  title:dispose()
end

function T.exit_prompts_leave_only_on_the_retail_answers()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  local plan = state._session:plan()
  local function tap(x, y)
    return plan.mapInput({ type = "pointer_down", pointerId = "tap", x = x, y = y }, state:_view(), plan)
  end
  -- RETURN asks "Exit the Box?"; Yes leaves, No stays.
  local event = tap(224, 180)
  Assert.equal(event.type, "storage_pointer_down")
  Assert.deepEqual(
    MenuSurface.hitTest(plan.content.menuPlan, 224, 180).action.event,
    { type = "return" },
    "the RETURN button raises its own event"
  )
  state:updateFixed({ event })
  Assert.equal(state:_view().message.id, 11, "RETURN asks to exit")
  Assert.isTrue(state:_view().message.yesNo)
  state:updateFixed({ { type = "cancel" } })
  Assert.isTrue(state:isActive(), "No keeps the Box open")
  Assert.equal(state:_view().message.id, 18, "the browse prompt returns")
  state:updateFixed({ { type = "return" } })
  state:updateFixed({ { type = "confirm" } })
  Assert.isFalse(state:isActive(), "Yes leaves")
  state:dispose()

  -- B asks "Continue Box operations?"; Yes continues, No leaves.
  local back = PcStorageState.new(openOptions(mons, 1, "wide"))
  back:updateFixed({ { type = "cancel" } })
  Assert.equal(back:_view().message.id, 12, "B asks whether to continue")
  back:updateFixed({ { type = "confirm" } })
  Assert.isTrue(back:isActive(), "Yes continues")
  back:updateFixed({ { type = "cancel" } })
  back:updateFixed({ { type = "cancel" } })
  Assert.isFalse(back:isActive(), "No leaves")
  back:dispose()
end

function T.party_tray_follows_each_mode()
  local mons = monService()
  local deposit = PcStorageState.new(openOptions(mons, 0, "wide"))
  Assert.equal(deposit:_view().tray, "left", "Deposit starts with the tray open at the left")
  deposit:updateFixed({ { type = "party" } })
  Assert.equal(deposit:_view().tray, "left", "Deposit has no PARTY button")
  deposit:dispose()

  local withdraw = PcStorageState.new(openOptions(mons, 1, "wide"))
  Assert.equal(withdraw:_view().tray, "closed", "Withdraw never shows the tray")
  withdraw:updateFixed({ { type = "party" } })
  Assert.equal(withdraw:_view().tray, "closed")
  withdraw:dispose()

  local move = PcStorageState.new(openOptions(mons, 2, "wide"))
  Assert.equal(move:_view().tray, "closed", "Move starts with the tray closed")
  local plan = move._session:plan()
  Assert.equal(touchableCount(move, "party:"), 0, "a closed tray has no party touch targets")
  move:updateFixed({ { type = "storage_target", target = { kind = "party", slot = 0 } } })
  Assert.equal(move:status().focus.domain, "box", "the default box focus is untouched by an ignored tap")
  move:updateFixed({ { type = "party" } })
  Assert.equal(move:_view().tray, "left", "the PARTY button opens the tray at the left")
  Assert.equal(touchableCount(move, "party:"), 6)
  move:updateFixed({ { type = "tray_close" } })
  Assert.equal(move:_view().tray, "closed", "EXIT closes the tray")
  move:updateFixed({ { type = "party" }, { type = "cancel" } })
  Assert.equal(move:_view().tray, "closed", "B closes the tray before asking to leave")
  Assert.isNil(move._prompt)
  move:dispose()
end

function T.messages_follow_the_screen_state_and_refusals()
  local mons = monService()
  local boxed = mons:partyMon(0)
  assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 2, mon = boxed } } })).publish()
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  Assert.equal(state:_view().message.id, 18, "Withdraw browses with its prompt")
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 2 } }, { type = "confirm" } })
  local selected = state:_view().message
  Assert.equal(selected.id, 0, 'a tapped mon reads "is selected"')
  Assert.equal(selected.subject, Mon.displayName(boxed, mons:catalog()))
  Assert.equal(selected.window, "W39")
  state:dispose()

  -- Depositing the last usable mon is refused, with that mon's message.
  -- The TryDeposit custody checks run when DEPOSIT is chosen, before any
  -- target-box selector opens.
  local deposit = PcStorageState.new(openOptions(mons, 0, "wide"))
  deposit:updateFixed({ { type = "confirm" } })
  deposit:updateFixed({ { type = "confirm" } })
  Assert.equal(deposit:_view().message.id, 6, "the last Pokémon cannot be deposited")
  Assert.equal(deposit:_view().message.window, "W37")
  deposit:updateFixed({ { type = "navigate", direction = "up" } })
  local after = deposit:_view().message
  Assert.isTrue(after == nil or after.id ~= 6, "the message ends with the next input")
  deposit:dispose()
end

function T.move_swap_cancel_and_held_item_routes_keep_domain_owners_authoritative()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x22113344, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  local selected = mons:partyMon(0)
  local boxed = mons:partyMon(1)
  local stored = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 4, mon = boxed } } }))
  stored.publish()

  local move = PcStorageState.new(openOptions(mons, 2, "wide"))
  move:updateFixed({ { type = "party" } })
  Assert.equal(move:status().focus.domain, "party", "the PARTY button opens the tray on the party")
  move:updateFixed({ { type = "action", action = "move" } })
  Assert.equal(move:status().phase, "carry")
  move:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } }, { type = "confirm" } })
  Assert.equal(
    mons:partyMon(0).personality,
    boxed.personality,
    "swap sends the selected box mon into the exact Party slot"
  )
  Assert.equal(mons:boxMon(0, 4).personality, selected.personality)
  local secondParty = mons:partyMon(1)
  move:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "action", action = "move" },
  })
  move:updateFixed({ { type = "storage_target", target = { kind = "party", slot = 1 } }, { type = "confirm" } })
  Assert.equal(mons:partyMon(1).personality, selected.personality, "box to Party swap replaces the exact Party address")
  Assert.equal(mons:boxMon(0, 4).personality, secondParty.personality, "box to Party swap returns the displaced mon")
  local swapTransfer = move:_view().transfer
  Assert.equal(#swapTransfer.moves, 2, "the published swap contains both mon flights")
  Assert.equal(swapTransfer.moves[1].mon.personality, selected.personality, "the box mon flies into the party")
  Assert.equal(
    swapTransfer.moves[2].mon.personality,
    secondParty.personality,
    "the displaced party mon flies back to the box"
  )
  local beforeParty, beforeBox = mons:partyMon(1), mons:boxMon(0, 4)
  move:updateFixed({
    { type = "storage_target", target = { kind = "party", slot = 1 } },
    { type = "action", action = "move" },
  })
  move:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(mons:partyMon(1), beforeParty, "cancel returns the carry to Party custody")
  Assert.deepEqual(mons:boxMon(0, 4), beforeBox, "cancel preserves the selected box record")
  move:dispose()

  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  Assert.isTrue(bag:add("POTION", 1))
  local pickerSelected = true
  local options = openOptions(mons, 3, "wide")
  options.bag = bag
  options.childFactories.heldItemPicker = function()
    return {
      updateFixed = function() end,
      takeIntent = function()
        if pickerSelected then
          pickerSelected = false
          return { kind = "pick", item = "POTION" }
        end
      end,
      takeResult = function()
        return nil
      end,
      status = function()
        return {}
      end,
      dispose = function() end,
    }
  end
  local items = PcStorageState.new(options)
  items:updateFixed({ { type = "party" } })
  items:updateFixed({ { type = "action", action = "giveItem" } })
  Assert.equal(items:status().childKind, "heldItemPicker", "Give Item opens a child picker")
  Assert.equal(mons:partyMon(0).heldItem, "NONE", "opening the picker leaves the Pokemon unchanged")
  items:updateFixed({})
  Assert.equal(mons:partyMon(0).heldItem, "POTION")
  Assert.equal(bag:quantity("POTION"), 0)
  -- The give leaves the mon holding its item on the stylus, so the one-row
  -- list is now BAG (put the held item away), never a stale GIVE.
  Assert.deepEqual(items:status().menu.actions, { "bagItem" }, "a successful give arms the BAG row")
  Assert.notNil(items:status().carry, "a successful give keeps the held item selected")
  items:dispose()
end

function T.occupied_box_to_party_swap_renders_both_real_mon_visuals_during_flight()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x22334455, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
  local displaced = mons:partyMon(1)
  local boxed = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  local stored = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 4, mon = boxed } } }))
  stored.publish()

  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  local pool = stateImageOwner()
  local renderer, graphics = stateRenderer(pool)
  local initialView = state:status().visualView
  admitStateView(renderer, initialView)
  renderer:beginSession()
  renderer:stepAnimation(initialView)

  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  state:updateFixed({ { type = "storage_target", target = { kind = "party", slot = 1 } }, { type = "confirm" } })
  local view = state:status().visualView
  Assert.equal(#view.transfer.moves, 2, "an occupied swap publishes both mon flights")
  admitStateView(renderer, view)
  local boxedIcon = mons:catalog():iconSelection(boxed)
  local displacedIcon = mons:catalog():iconSelection(displaced)
  local icons = {}
  local iconProvider = {
    dimensions = function()
      return { width = 32, height = 32 }
    end,
    handleFor = function(_, iconKey)
      icons[iconKey] = icons[iconKey] or {
        key = iconKey,
        setFilter = function() end,
      }
      return { image = icons[iconKey], kind = "rgba8", width = 32, height = 32 }
    end,
    quadFor = function()
      return nil
    end,
  }
  local placement = {
    frame = { x = 0, y = 0, width = 256, height = 192 },
    origin = { x = 0, y = 0 },
    clipRect = { x = 0, y = 0, width = 256, height = 192 },
    scale = 1,
  }
  local function drawFrame()
    local frame = renderer:stepAnimation(view)
    renderer:drawPane(view, { icons = iconProvider }, "touch", placement, frame, view.menuPlan)
    return frame
  end
  local function drewIcon(iconKey, firstDraw)
    for index = firstDraw + 1, #graphics.draws do
      if graphics.draws[index].image == icons[iconKey] then
        return true
      end
    end
    return false
  end
  local function drewIconAt(iconKey, x, y, firstDraw)
    for index = firstDraw + 1, #graphics.draws do
      local draw = graphics.draws[index]
      if draw.image == icons[iconKey] and draw.x == x - 16 and draw.y == y - 16 then
        return true
      end
    end
    return false
  end

  local firstDraw = #graphics.draws
  drawFrame()
  Assert.isTrue(drewIcon(boxedIcon, firstDraw), "the boxed mon icon is drawn on the first flight frame")
  Assert.isTrue(drewIcon(displacedIcon, firstDraw), "the displaced party icon is drawn on the first flight frame")
  local intermediateDraw = #graphics.draws
  drawFrame()
  drawFrame()
  Assert.isTrue(drewIcon(boxedIcon, intermediateDraw), "the boxed mon icon remains drawn mid-flight")
  Assert.isTrue(drewIcon(displacedIcon, intermediateDraw), "the displaced party icon remains drawn mid-flight")
  for _ = 1, 4 do
    drawFrame()
  end
  local finalDraw = #graphics.draws
  local finalFrame = drawFrame()
  Assert.isTrue(finalFrame.transferComplete, "the eighth flight frame reaches both destinations")
  Assert.equal(finalFrame.icons.party[1].mon.personality, boxed.personality)
  Assert.equal(finalFrame.icons.box[4].mon.personality, displaced.personality)
  Assert.isTrue(
    drewIconAt(boxedIcon, finalFrame.icons.party[1].x, finalFrame.icons.party[1].y, finalDraw),
    "the boxed mon icon is drawn at its final party location"
  )
  Assert.isTrue(
    drewIconAt(displacedIcon, finalFrame.icons.box[4].x, finalFrame.icons.box[4].y, finalDraw),
    "the displaced party icon is drawn at its final box location"
  )

  state:dispose()
  renderer:dispose()
end

function T.active_box_projection_keeps_all_thirty_slots_after_holes()
  local mons = monService()
  local boxed = mons:partyMon(0)
  local change = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 29, mon = boxed } } }))
  change.publish()

  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  local slots = state:status().boxSlots
  Assert.equal(#slots, 30, "the active box projection retains all thirty positions")
  Assert.equal(slots[1], false, "an empty first position uses the explicit sentinel")
  Assert.equal(slots[16], false, "an empty middle position uses the explicit sentinel")
  Assert.equal(slots[30].personality, boxed.personality, "an occupied final position survives earlier holes")
  state:dispose()
end

-- PCBox_State_GiveItemFromBag installs the picked item with no Yes/No: the
-- PC Bag is only offered while the mon's hand is empty, and a pick installs
-- immediately, returning any replaced holding to the Bag.
function T.give_item_pick_installs_without_a_replacement_question_in_pc_box()
  local mons = monService()
  local options = openOptions(mons, 3, "wide")
  local bag = options.bag
  Assert.isTrue(bag:add("SITRUS_BERRY", 1))
  setPartyHeldItem(mons, "POTION")

  options.childFactories.heldItemPicker = heldItemPicker("SITRUS_BERRY")
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "party" } })
  state:updateFixed({ { type = "action", action = "giveItem" } })
  local beforeRevision = bag:revision()
  state:updateFixed({})
  Assert.equal(state:status().lastAction.kind, "changed", "the pick installs with no replacement question")
  Assert.equal(mons:partyMon(0).heldItem, "SITRUS_BERRY", "the picked item is now held")
  Assert.equal(bag:quantity("POTION"), 1, "the replaced holding returns to the Bag")
  Assert.equal(bag:quantity("SITRUS_BERRY"), 0, "the pick consumes the selected item")
  Assert.equal(bag:revision(), beforeRevision + 1, "the give publishes the Bag change once")
  state:dispose()
end

function T.give_item_refusal_from_picker_preserves_mon_and_bag()
  local mons = monService()
  local options = openOptions(mons, 3, "wide")
  local bag = options.bag
  Assert.isTrue(bag:add("ITEM_112", 1))
  options.childFactories.heldItemPicker = heldItemPicker("ITEM_112")
  local state = PcStorageState.new(options)
  local beforeMon, beforeBagRevision = mons:partyMon(0), bag:revision()
  state:updateFixed({ { type = "party" } })
  state:updateFixed({ { type = "action", action = "giveItem" } })
  state:updateFixed({})
  Assert.equal(state:status().lastAction.reason, "griseous_orb", "the domain owner refuses an ineligible mon/item pair")
  Assert.deepEqual(mons:partyMon(0), beforeMon, "a refused picker result does not change the Pokemon")
  Assert.equal(bag:quantity("ITEM_112"), 1, "a refused picker result leaves inventory untouched")
  Assert.equal(bag:revision(), beforeBagRevision, "a refused picker result publishes no Bag revision")
  state:dispose()
end

function T.deposit_commits_to_the_currently_focused_box_target()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x55667788, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  local occupied = mons:partyMon(1)
  local change = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = occupied } } }))
  change.publish()

  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  local deposited = mons:partyMon(0)
  state:updateFixed({ { type = "action", action = "deposit" } })
  Assert.equal(state:status().phase, "carry", "Deposit waits for the user's destination")
  state:updateFixed({ { type = "storage_target", target = { kind = "box", slot = 1 } } })
  local confirmed, failure = pcall(function()
    state:updateFixed({ { type = "confirm" } })
  end)
  Assert.isTrue(
    confirmed,
    "Deposit confirmation uses the focused empty slot instead of the occupied initial slot: " .. tostring(failure)
  )
  Assert.equal(mons:boxMon(0, 0).personality, occupied.personality, "the occupied source slot remains unchanged")
  local destination = mons:boxMon(0, 1)
  Assert.isTrue(destination ~= nil, "the focused empty destination receives the Party Pokemon")
  Assert.equal(destination.personality, deposited.personality, "the selected Party Pokemon reaches the focused slot")
  Assert.equal(mons:partyCount(), 1, "the deposited Pokemon leaves Party custody")
  state:dispose()
end

function T.deposit_tracks_controller_navigation_after_box_focus_changes()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x66778899, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  local occupied = mons:partyMon(1)
  local change = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = occupied } } }))
  change.publish()

  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  local deposited = mons:partyMon(0)
  state:updateFixed({ { type = "action", action = "deposit" } })
  Assert.equal(state:status().visualView.cursor.node, 0, "the selector starts on the active box thumbnail")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(state:status().visualView.cursor.node, 8, "down reaches the selector's OK plate")
  local confirmed, failure = pcall(function()
    state:updateFixed({ { type = "confirm" } })
  end)
  Assert.isTrue(confirmed, "Deposit confirmation commits the chosen box: " .. tostring(failure))
  Assert.equal(mons:boxMon(0, 1).personality, deposited.personality)
  Assert.equal(mons:boxMon(0, 0).personality, occupied.personality)
  state:dispose()
end

function T.fresh_box_name_uses_the_manifest_default_without_overwriting_custom_names()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  Assert.equal(state:status().boxName, "BOX 1", "a fresh box displays its compiled default label")
  state:dispose()

  local change = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { metadata = { { box = 0, name = "MY BOX" } } }))
  change.publish()
  local renamed = PcStorageState.new(openOptions(mons, 0, "wide"))
  Assert.equal(renamed:status().boxName, "MY BOX", "a persisted custom name takes precedence over the default")
  Assert.equal(mons:boxMetadata(0).name, "MY BOX", "presentation does not rewrite box metadata")
  renamed:dispose()
end

function T.expanded_box_name_uses_the_production_expansion_ordinal()
  local mons = monService(19)
  setActiveBox(mons, 18)
  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  Assert.equal(state:status().boxName, "BOX 19")
  state:dispose()
end

function T.raw_pointer_selects_a_storage_target_through_the_state_owner()
  local mons = monService()
  local boxed = mons:partyMon(0)
  local change = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 4, mon = boxed } } }))
  change.publish()
  local state = PcStorageState.new(openOptions(mons, 1, "nativeLike"))
  local target = assert(planTarget(state, "box:0:4"))
  local x, y = hostPointForRect(state, target.hitRect)
  local ok, failure = pcall(function()
    state:updateFixed({
      { type = "pointer_down", pointerId = "storage-target", x = x, y = y },
      { type = "pointer_up", pointerId = "storage-target", x = x, y = y },
    })
  end)
  Assert.isTrue(ok, "the Storage owner maps raw pointer events before semantic dispatch: " .. tostring(failure))
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 4 })
  state:dispose()
end
function T.missing_compiled_box_name_fails_instead_of_using_expansion_copy()
  local options = openOptions(monService(), 0, "wide")
  options.manifest.storage.boxNames[1] = nil
  local ok = pcall(function()
    PcStorageState.new(options)
  end)
  Assert.isFalse(ok, "missing source box labels are generated-asset invariant failures")
end

function T.child_cancel_returns_to_the_same_mode_box_and_focus()
  local mons = monService()
  local disposed = 0
  local childFactories = {
    summary = function(request)
      Assert.deepEqual(request.source, { kind = "box", box = 0, slot = 0 })
      local result
      return {
        updateFixed = function(_, events)
          for _, event in ipairs(events) do
            if event.type == "cancel" then
              result = { kind = "cancel" }
            end
          end
        end,
        result = function()
          local nextResult = result
          result = nil
          return nextResult
        end,
        status = function()
          return {}
        end,
        dispose = function()
          disposed = disposed + 1
        end,
      }
    end,
  }
  local options = openOptions(mons, 2, "wide")
  options.childFactories = childFactories
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "action", action = "summary" } })
  Assert.equal(state:status().childKind, "summary")
  state:updateFixed({ { type = "cancel" } })
  Assert.equal(state:status().phase, "browse")
  Assert.equal(state:status().mode, 2)
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 0 })
  Assert.equal(disposed, 1, "returned child is disposed exactly once")
  state:dispose()
end

function T.nested_child_receives_the_original_raw_pointer_batch()
  local mons = monService()
  local received
  local options = openOptions(mons, 2, "nativeLike")
  options.childFactories.summary = function()
    return {
      updateFixed = function(_, events)
        received = events
      end,
      result = function()
        return nil
      end,
      status = function()
        return {}
      end,
      dispose = function() end,
    }
  end
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "action", action = "summary" } })
  local hit = assert(planTarget(state, "box:0:0"))
  local x, y = hostPointForRect(state, hit.hitRect)
  local raw = { type = "pointer_down", pointerId = "summary-touch", x = x, y = y }
  state:updateFixed({ raw })
  Assert.deepEqual(received, { raw }, "the child owns the raw host event and its coordinates")
  Assert.deepEqual(
    state:status().focus,
    { domain = "box", slot = 0 },
    "parent focus is untouched while the child owns input"
  )
  state:dispose()
end

function T.direct_disposal_releases_a_live_child_once()
  local mons = monService()
  local disposed = 0
  local options = openOptions(mons, 2, "wide")
  options.childFactories.summary = function()
    return {
      updateFixed = function() end,
      result = function()
        return nil
      end,
      status = function()
        return {}
      end,
      dispose = function()
        disposed = disposed + 1
      end,
    }
  end
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "action", action = "summary" } })
  state:dispose()
  state:dispose()
  Assert.equal(disposed, 1, "direct and repeated parent disposal release the child exactly once")
  Assert.isFalse(state:isActive())
end

function T.storage_pointer_capture_cancellation_drops_release_and_reaches_child()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 1, "nativeLike"))
  local target = assert(planTarget(state, "box:0:2"))
  local x, y = hostPointForRect(state, target.hitRect)
  state:updateFixed({ { type = "pointer_down", pointerId = "storage-touch", x = x, y = y } })
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 2 })
  state:cancelPointerCapture()
  local ok, failure = pcall(function()
    state:updateFixed({ { type = "pointer_up", pointerId = "storage-touch", x = x, y = y } })
  end)
  Assert.isTrue(ok, "cancelled capture consumes its stale release: " .. tostring(failure))
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 2 }, "stale release does not activate another target")
  state:dispose()

  local childCancelled = 0
  local childOptions = openOptions(monService(), 2, "wide")
  childOptions.childFactories.summary = function()
    return {
      updateFixed = function() end,
      result = function()
        return nil
      end,
      status = function()
        return {}
      end,
      cancelPointerCapture = function()
        childCancelled = childCancelled + 1
      end,
      dispose = function() end,
    }
  end
  local childState = PcStorageState.new(childOptions)
  childState:updateFixed({ { type = "action", action = "summary" } })
  childState:cancelPointerCapture()
  Assert.equal(childCancelled, 1, "Storage forwards capture cancellation to its active child")
  childState:dispose()
end

function T.refused_carry_keeps_storage_live_and_preserves_domain_custody()
  local mons = monService()
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  local state = PcStorageState.new({
    mode = 2,
    mons = mons,
    bag = bag,
    manifest = PcPresentationFixture.manifest(),
    dexNumber = function() end,
    measureDisplay = function()
      return measurement("wide")
    end,
    audio = { play = function() end },
    charmap = CatalogFixture.CHARMAP,
    icons = {},
    portraits = {},
    childFactories = {},
  })
  local beforeMon = mons:partyMon(0)
  local beforePartyRevision = mons:partyRevision()
  local beforeBoxRevision = mons:boxRevision()
  local beforeBagRevision = bag:revision()
  state:updateFixed({ { type = "party" } })
  state:updateFixed({ { type = "action", action = "move" } })
  Assert.notNil(state:status().carry)
  local ok, failure = pcall(function()
    state:updateFixed({
      { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } },
      { type = "confirm" },
    })
  end)
  Assert.isTrue(ok, "the Storage consumer commits the domain refusal as data: " .. tostring(failure))
  Assert.equal(state:status().lastAction.kind, "refused")
  Assert.equal(state:status().lastAction.reason, "last_usable")
  Assert.notNil(state:status().carry, "the user can select another destination or cancel")
  Assert.isTrue(state:isActive())
  Assert.deepEqual(mons:partyMon(0), beforeMon)
  Assert.equal(mons:partyRevision(), beforePartyRevision)
  Assert.equal(mons:boxRevision(), beforeBoxRevision)
  Assert.equal(bag:revision(), beforeBagRevision)
  Assert.isNil(mons:boxMon(0, 0))
  state:dispose()
end

function T.take_held_item_and_edit_box_records_return_through_child_results()
  local mons = monService()
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  local held = mons:partyMon(0)
  held.heldItem = "POTION"
  local partyChange = assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 0, mon = held } }))
  partyChange.publish()
  local items = PcStorageState.new({
    mode = 3,
    mons = mons,
    bag = bag,
    manifest = PcPresentationFixture.manifest(),
    measureDisplay = function()
      return measurement("wide")
    end,
    audio = { play = function() end },
    dexNumber = function() end,
    icons = {},
    portraits = {},
    childFactories = {},
  })
  items:updateFixed({ { type = "party" } })
  items:updateFixed({ { type = "action", action = "takeItem" } })
  items:updateFixed({ { type = "confirm" } })
  Assert.equal(mons:partyMon(0).heldItem, "NONE")
  Assert.equal(bag:quantity("POTION"), 1)
  items:dispose()

  local factory = CatalogFixture.makeFactory(0x33445566, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  local first = mons:partyMon(0)
  first.heldItem = "POTION"
  local second = mons:partyMon(1)
  second.heldItem = "SITRUS_BERRY"
  local heldChange = assert(mons:preparePartyChanges(mons:partyRevision(), {
    { slot = 0, mon = first },
    { slot = 1, mon = second },
  }))
  heldChange.publish()
  local itemSwap = PcStorageState.new({
    mode = 3,
    mons = mons,
    bag = bag,
    manifest = PcPresentationFixture.manifest(),
    measureDisplay = function()
      return measurement("wide")
    end,
    audio = { play = function() end },
    dexNumber = function() end,
    icons = {},
    portraits = {},
    childFactories = {},
  })
  itemSwap:updateFixed({ { type = "party" } })
  itemSwap:updateFixed({ { type = "action", action = "swapItems" } })
  Assert.equal(itemSwap:status().phase, "carry")
  itemSwap:updateFixed({ { type = "storage_target", target = { kind = "party", slot = 1 } }, { type = "confirm" } })
  Assert.equal(mons:partyMon(0).heldItem, "SITRUS_BERRY")
  Assert.equal(mons:partyMon(1).heldItem, "POTION")
  Assert.equal(bag:quantity("POTION"), 1, "a held-item swap leaves the Bag unchanged")
  itemSwap:dispose()

  local original = mons:partyMon(0)
  local stored = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 7, mon = original } } }))
  stored.publish()
  local childFactories = {}
  for _, kind in ipairs({ "boxName" }) do
    local childKind = kind
    childFactories[childKind] = function(request)
      return {
        updateFixed = function(_, events)
          for _, event in ipairs(events) do
            if event.type == "submit" then
              request.result = childKind == "markings" and { kind = "submit", mask = 37 }
                or childKind == "boxName" and { kind = "submit", text = "TEST BOX" }
                or { kind = "submit", wallpaperId = 2 }
            elseif event.type == "cancel" then
              request.result = { kind = "cancel" }
            end
          end
        end,
        result = function()
          local nextResult = request.result
          request.result = nil
          return nextResult
        end,
        status = function()
          return {}
        end,
        dispose = function() end,
      }
    end
  end
  local editingOptions = openOptions(mons, 1, "wide")
  editingOptions.childFactories = childFactories
  local editing = PcStorageState.new(editingOptions)
  editing:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 7 } } })
  editing:updateFixed({ { type = "action", action = "markings" } })
  editing:updateFixed({ { type = "confirm" } })
  editing:updateFixed({ { type = "submit" } })
  Assert.equal(assert(mons:boxMon(0, 7)).markings, 1)
  Assert.isFalse(editing:acceptsText(), "typed text is not routed to Storage itself")
  editing:updateFixed({ { type = "action", action = "boxName" } })
  Assert.isTrue(editing:acceptsText(), "the box-name editor takes typed text")
  editing:updateFixed({ { type = "submit" } })
  Assert.isFalse(editing:acceptsText())
  Assert.equal(mons:boxMetadata(0).name, "TEST BOX")
  editing:updateFixed({ { type = "action", action = "wallpaper" } })
  editing:updateFixed({ { type = "wallpaper_choice", id = 2 } })
  editing:updateFixed({ { type = "submit" } })
  Assert.equal(mons:boxMetadata(0).wallpaperId, 2)
  editing:dispose()
end

function T.cancelled_summary_and_name_children_return_to_parent()
  local mons = monService()
  local stored = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 7, mon = mons:partyMon(0) } } }))
  stored.publish()
  local beforeMon = assert(mons:boxMon(0, 7))
  local beforeMetadata = mons:boxMetadata(0)
  local disposed = 0
  local childFactories = {}
  for _, childKind in ipairs({ "summary", "boxName" }) do
    childFactories[childKind] = function()
      return {
        updateFixed = function() end,
        result = function()
          return { kind = "cancel" }
        end,
        status = function()
          return {}
        end,
        dispose = function()
          disposed = disposed + 1
        end,
      }
    end
  end
  local options = openOptions(mons, 1, "wide")
  options.childFactories = childFactories
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 7 } } })
  for _, childKind in ipairs({ "summary", "boxName" }) do
    state:updateFixed({ { type = "action", action = childKind } })
    Assert.equal(state:status().phase, "child")
    state:updateFixed({ { type = "cancel" } })
    Assert.equal(state:status().phase, "browse")
    Assert.equal(state:status().mode, 1)
    Assert.equal(state:status().activeBox, 0)
    Assert.deepEqual(state:status().focus, { domain = "box", slot = 7 })
  end
  Assert.deepEqual(mons:boxMon(0, 7), beforeMon)
  Assert.deepEqual(mons:boxMetadata(0), beforeMetadata)
  Assert.equal(disposed, 2, "each cancelled child is disposed once")
  state:dispose()
end

function T.active_markings_editor_masks_box_slot_pointer_input()
  local mons = monService()
  local boxed = mons:partyMon(0)
  boxed.markings = 5
  local change = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 7, mon = boxed } } }))
  change.publish()

  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 7 } } })
  local boxSlot = assert(planTarget(state, "box:0:7"))
  local x, y = hostPointForRect(state, boxSlot.hitRect)
  state:updateFixed({ { type = "action", action = "markings" } })

  local before = state:status()
  local partyRevision = mons:partyRevision()
  local boxRevision = mons:boxRevision()
  local beforeMon = mons:boxMon(0, 7)
  local ok, failure = pcall(function()
    state:updateFixed({
      { type = "pointer_down", pointerId = "editor-box-slot", x = x, y = y },
      { type = "pointer_up", pointerId = "editor-box-slot", x = x, y = y },
    })
  end)

  Assert.isTrue(ok, "an editor masks the underlying box target: " .. tostring(failure))
  local after = state:status()
  Assert.equal(after.phase, "editor")
  Assert.equal(after.editor.kind, "markings")
  Assert.equal(after.editor.mask, before.editor.mask)
  Assert.deepEqual(after.focus, before.focus)
  Assert.isNil(after.carry)
  Assert.deepEqual(mons:boxMon(0, 7), beforeMon)
  Assert.equal(mons:partyRevision(), partyRevision)
  Assert.equal(mons:boxRevision(), boxRevision)
  state:dispose()
end

function T.active_editor_ignores_queued_pointer_cancellation()
  local mons = monService()
  local boxed = mons:partyMon(0)
  local change = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 7, mon = boxed } } }))
  change.publish()

  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 7 } } })
  state:updateFixed({ { type = "action", action = "markings" } })
  local before = state:status()
  local partyRevision = mons:partyRevision()
  local boxRevision = mons:boxRevision()
  local beforeMon = mons:boxMon(0, 7)
  local x, y = hostPointForRect(state, { x = 10, y = 10, width = 1, height = 1 })
  state:updateFixed({ { type = "pointer_down", pointerId = "editor-neutral", x = x, y = y } })
  state:cancelPointerCapture()

  local ok, failure = pcall(function()
    state:updateFixed({})
  end)

  Assert.isTrue(ok, "a queued pointer cancellation is inert in editor mode: " .. tostring(failure))
  local after = state:status()
  Assert.equal(after.phase, "editor")
  Assert.equal(after.editor.kind, "markings")
  Assert.equal(after.editor.mask, before.editor.mask)
  Assert.deepEqual(after.focus, before.focus)
  Assert.isNil(after.carry)
  Assert.deepEqual(mons:boxMon(0, 7), beforeMon)
  Assert.equal(mons:partyRevision(), partyRevision)
  Assert.equal(mons:boxRevision(), boxRevision)
  state:dispose()
end

function T.markings_and_wallpaper_edit_as_local_source_phases()
  local mons = monService()
  local boxed = mons:partyMon(0)
  boxed.markings = 5
  local stored = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 7, mon = boxed } } }))
  stored.publish()
  local openedChildren = 0
  local options = openOptions(mons, 1, "wide")
  options.childFactories = {
    markings = function()
      openedChildren = openedChildren + 1
      error("markings are a local Storage phase")
    end,
    wallpaper = function()
      openedChildren = openedChildren + 1
      error("wallpaper is a local Storage phase")
    end,
  }
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 7 } } })
  local info = assert(state:_view().info, "the highlighted mon publishes its top-screen facts")
  local highlighted = assert(mons:boxMon(0, 7))
  Assert.equal(info.nickname, Mon.displayName(highlighted, mons:catalog()), "the info panel names the highlighted mon")
  Assert.notNil(info.level, "a non-egg mon publishes its level")
  Assert.notNil(info.natureName, "a non-egg mon publishes its nature")
  state:updateFixed({ { type = "action", action = "markings" } })
  Assert.equal(state:status().phase, "editor")
  Assert.equal(state:status().editor.kind, "markings")
  local markingPlan = state._session:plan()
  Assert.equal(
    #markingPlan.content.hitRegions.editorChoices,
    0,
    "marking controls live in the admitted plan, not raw hit regions"
  )
  local markingTap = markingPlan.mapInput(
    { type = "pointer_down", pointerId = "marking-tap", x = 189, y = 61 },
    state:_view(),
    markingPlan
  )
  Assert.equal(
    markingTap.type,
    "storage_pointer_down",
    "the source marking tile forwards over the admitted editor scope"
  )
  Assert.equal(markingTap.menuPlan, markingPlan.content.menuPlan, "the editor press carries its admission token")
  for bit = 0, 5 do
    local toggle = assert(planTarget(state, "editor:marking:" .. bit), "marking bit " .. bit .. " is admitted")
    Assert.deepEqual(toggle.hitRect, PcStorageGeometry.markingRect(bit))
  end
  Assert.notNil(planTarget(state, "editor:marking:ok"), "the OK plate is an admitted editor control")
  Assert.notNil(planTarget(state, "editor:marking:cancel"), "the Cancel plate is an admitted editor control")
  rawPointerAt(state, PcStorageGeometry.markingRect(1), "marking-choice")
  Assert.equal(state:status().editor.mask, 7, "raw pointer input toggles a local marking choice")
  state:updateFixed({ { type = "submit" } })
  Assert.equal(assert(mons:boxMon(0, 7)).markings, 7)
  Assert.equal(openedChildren, 0)

  state:updateFixed({ { type = "action", action = "wallpaper" } })
  Assert.equal(state:status().phase, "editor")
  Assert.equal(state:status().editor.kind, "wallpaper")
  local plan = state._session:plan()
  Assert.equal(#plan.content.hitRegions.editorChoices, 8, "four swatches, two page arrows, confirm and Cancel")
  local tap = plan.mapInput({ type = "pointer_down", pointerId = "wallpaper-tap", x = 105, y = 35 }, state:_view(), plan)
  Assert.equal(tap.type, "wallpaper_choice", "pointer and draw plans share wallpaper geometry")
  Assert.equal(tap.id, 1)
  Assert.equal(tap.menuPlan, plan.content.menuPlan, "the editor press carries its admission token")
  local pageTap = plan.mapInput({ type = "pointer_down", pointerId = "page-tap", x = 240, y = 35 }, state:_view(), plan)
  Assert.equal(pageTap.type, "wallpaper_page", "the right arrow pages forward")
  Assert.equal(pageTap.delta, 1)
  local submitTap = plan.mapInput({ type = "pointer_down", pointerId = "submit-tap", x = 200, y = 130 }, state:_view(), plan)
  Assert.equal(submitTap.type, "submit", "the confirm button submits")
  local cancelTap = plan.mapInput({ type = "pointer_down", pointerId = "cancel-tap", x = 200, y = 180 }, state:_view(), plan)
  Assert.equal(cancelTap.type, "cancel", "the Cancel button cancels")
  rawPointerAt(state, plan.content.hitRegions.editorChoices[2].rect, "wallpaper-choice")
  Assert.equal(state:status().editor.selected, 1, "raw pointer input selects a local wallpaper choice")
  state:updateFixed({ { type = "wallpaper_choice", id = 16 } })
  Assert.equal(state:status().editor.selected, 16, "a locked bonus entry can be highlighted")
  state:updateFixed({ { type = "submit" } })
  Assert.equal(state:status().phase, "editor", "confirming a locked entry keeps the chooser open")
  Assert.equal(mons:boxMetadata(0).wallpaperId, 0, "a locked entry never reaches the box")
  state:updateFixed({ { type = "wallpaper_choice", id = 2 } })
  state:updateFixed({ { type = "submit" } })
  Assert.equal(mons:boxMetadata(0).wallpaperId, 2)
  Assert.equal(openedChildren, 0)

  state:updateFixed({ { type = "action", action = "wallpaper" } })
  Assert.equal(state:status().editor.selected, 2, "the chooser opens on the box's current wallpaper")
  state:updateFixed({ { type = "submit" } })
  Assert.equal(state:status().phase, "editor", "confirming the current wallpaper keeps the chooser open")
  Assert.equal(mons:boxMetadata(0).wallpaperId, 2, "confirming the current wallpaper does not mutate the box")
  state:updateFixed({ { type = "cancel" } })
  Assert.equal(state:status().phase, "browse")

  local unlocked = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { bonusUnlocks = { true, true, true, true, true, true, true, true } }))
  unlocked.publish()
  state:updateFixed({ { type = "action", action = "wallpaper" } })
  state:updateFixed({ { type = "navigate", direction = "right" }, { type = "navigate", direction = "right" } })
  Assert.equal(
    state:status().editor.selected,
    4,
    "right from the last swatch steps one wallpaper forward across pages"
  )
  state:updateFixed({
    { type = "navigate", direction = "left" },
    { type = "navigate", direction = "left" },
    { type = "navigate", direction = "left" },
    { type = "navigate", direction = "left" },
  })
  Assert.equal(state:status().editor.selected, 0, "four lefts step back to the first swatch")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(state:status().editor.focus, "confirm", "down walks to the confirm button")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(state:status().editor.focus, "cancel", "then to Cancel")
  state:updateFixed({ { type = "navigate", direction = "up" } })
  state:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(state:status().editor.focus, "slots", "up returns to the swatches")
  state:updateFixed({ { type = "wallpaper_page", delta = -1 } })
  Assert.equal(state:status().editor.selected, 20, "paging wraps across the six pages of four")
  state:updateFixed({ { type = "submit" } })
  Assert.equal(mons:boxMetadata(0).wallpaperId, 36, "logical bonus wallpaper maps to its stored identity")

  state:updateFixed({ { type = "action", action = "markings" } })
  local cancelledPlan = state._session:plan()
  local markingTap = cancelledPlan.mapInput({ type = "pointer_down", x = 189, y = 61 }, state:_view(), cancelledPlan)
  state:updateFixed({ markingTap })
  state:updateFixed({ { type = "cancel" } })
  Assert.equal(assert(mons:boxMon(0, 7)).markings, 7, "cancel discards the local marking draft")
  state:dispose()
end

function T.release_scan_processes_fifteen_addresses_per_tick_and_detects_stale_custody()
  for _, configuration in ipairs({ "dualDisplay", "nativeLike", "wide", "tall" }) do
    local mons = releaseService()
    local state = PcStorageState.new(openOptions(mons, 2, configuration))
    state:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
    local confirmation = state:status().releaseCheck
    Assert.equal(confirmation.outcome, "confirm")
    Assert.equal(confirmation.total, 37 * 30 + 6)
    Assert.deepEqual(confirmation.address, { kind = "party", slot = 0 })

    confirmReleaseYes(state)
    local pending = state:status().releaseCheck
    Assert.equal(pending.outcome, "pending")
    Assert.equal(pending.scanned, 15, "each fixed tick advances fifteen candidate addresses")
    Assert.equal(mons:partyCount(), 2, "confirmation does not remove custody before the scan completes")

    local external = mons:partyMon(1)
    external.heldItem = "SITRUS_BERRY"
    local preparation = assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 1, mon = external } }))
    preparation.publish()
    state:updateFixed({})
    Assert.equal(state:status().releaseCheck.outcome, "stale", "revision drift cancels the scan")
    Assert.equal(mons:partyCount(), 2, "stale scan retains the selected mon")
    Assert.notNil(mons:boxMon(36, 29), "stale scan leaves the expanded-box mon untouched")
    state:dispose()
  end
end

function T.completed_release_scan_includes_the_last_box_and_clears_every_check_move()
  -- The last box (36) holds an alternative that knows the released mon's whole
  -- release-check set (Surf and Fly), so every flag bit clears and the mon may
  -- leave the save.
  local mons = releaseService()
  local alternative = mons:partyMon(1)
  alternative.moves[2] = { move = "FLY", pp = mons:catalog():move("FLY").basePp, ppUps = 0 }
  assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 1, mon = alternative } })).publish()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  local released = finishReleaseScan(state)
  Assert.equal(released.total, 37 * 30 + 6)
  Assert.equal(released.outcome, "removed", "a fully covered check-move set permits removal")
  Assert.equal(mons:partyCount(), 1)
  Assert.notNil(mons:boxMon(36, 29), "release never moves the alternative holder")
  state:dispose()

  local reversed = releaseService("surf")
  reversed:setMove(0, 1, "TACKLE")
  reversed:setMove(0, 0, "FLY")
  reversed:setMove(0, 1, "SURF")
  local reverseState = PcStorageState.new(openOptions(reversed, 2, "wide"))
  local returned = finishReleaseScan(reverseState)
  Assert.equal(returned.outcome, "returned", "an uncovered release-check move brings the mon back")
  Assert.equal(reversed:partyCount(), 2, "returned Pokemon retains party custody")
  reverseState:dispose()

  -- PCBox_StartReleaseMoveCheck flags only the first release-check move
  -- in slot order: Surf (duplicated) is scanned, so the mon leaves even
  -- though its Fly is unique.
  local mixed = releaseService("surf")
  mixed:setMove(0, 0, "SURF")
  mixed:setMove(0, 1, "FLY")
  local mixedState = PcStorageState.new(openOptions(mixed, 2, "wide"))
  local mixedResult = finishReleaseScan(mixedState)
  Assert.equal(mixedResult.outcome, "removed", "only the first protected move in slot order is scanned")
  Assert.equal(mixed:partyCount(), 1, "the mon leaves the party")
  mixedState:dispose()
end

function T.populated_boxes_keep_idle_projection_off_full_capture()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0xA11CE01, mons:catalog())
  local activeMon = mons:partyMon(0)
  local offscreen = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  local seeded = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, {
    boxUpdates = {
      { box = 0, slot = 0, mon = activeMon },
      { box = 1, slot = 0, mon = offscreen },
      { box = 1, slot = 1, mon = offscreen },
      { box = 2, slot = 5, mon = offscreen },
    },
    bonusUnlocks = { true, false, true, false, false, false, false, false },
  }))
  seeded.publish()
  local fullCaptures = 0
  local originalSnapshot = mons.boxSnapshot
  mons.boxSnapshot = function(self)
    fullCaptures = fullCaptures + 1
    return originalSnapshot(self)
  end
  local boxMonReads = 0
  local originalBoxMon = mons.boxMon
  mons.boxMon = function(self, box, slot)
    boxMonReads = boxMonReads + 1
    return originalBoxMon(self, box, slot)
  end
  local ok, failure = pcall(function()
    local state = PcStorageState.new(openOptions(mons, 0, "wide"))
    local view = state:_view()
    Assert.notNil(view.boxSlots[1], "the active box projection keeps its visible mon")
    Assert.deepEqual(
      view.wallpaperUnlocks,
      { true, false, true, false, false, false, false, false },
      "visible flags match the domain unlocks"
    )
    Assert.equal(fullCaptures, 0, "opening projection never copies whole storage for flags")
    Assert.isTrue(boxMonReads <= 30, "opening reads at most the thirty visible slots")
    local settledReads = boxMonReads
    state:updateFixed({})
    local idleStatus = state:status()
    Assert.notNil(idleStatus.boxSlots[1], "idle update keeps the visible mon")
    state:_view()
    Assert.equal(fullCaptures, 0, "idle update and status never copy whole storage")
    Assert.equal(boxMonReads, settledReads, "unchanged identity reuses bounded visible contents")
    state:updateFixed({ { type = "storage_target", target = { kind = "box", slot = 0 } } })
    state:updateFixed({ { type = "action", action = "wallpaper" } })
    Assert.equal(state:status().phase, "editor", "wallpaper editing opens over the bounded projection")
    state:updateFixed({ { type = "navigate", direction = "right" } })
    state:updateFixed({ { type = "wallpaper_choice", id = 2 } })
    Assert.equal(fullCaptures, 0, "wallpaper editing never copies whole storage")
    state:dispose()
  end)
  mons.boxSnapshot = originalSnapshot
  mons.boxMon = originalBoxMon
  Assert.isTrue(ok, "bounded projection gate: " .. tostring(failure))
  Assert.equal(fullCaptures, 0, "no full storage capture on any display path")
end

function T.visible_contents_follow_revisions_and_box_identity_while_overlays_advance()
  local mons = monService()
  Assert.notNil(mons.boxBonusUnlocks, "the service exposes the narrow unlock read")
  local factory = CatalogFixture.makeFactory(0xB0111111, mons:catalog())
  local firstBoxMon = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  local secondBoxMon = mons:partyMon(0)
  local seeded = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, {
    boxUpdates = {
      { box = 0, slot = 0, mon = firstBoxMon },
      { box = 1, slot = 0, mon = secondBoxMon },
    },
  }))
  seeded.publish()
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  state:updateFixed({ { type = "storage_target", target = { kind = "box", slot = 5 } } })
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 5 }, "focus starts on a known slot")
  local added = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  local mutated = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, {
    boxUpdates = { { box = 0, slot = 1, mon = added } },
    bonusUnlocks = { true, true, false, false, false, false, false, false },
  }))
  mutated.publish()
  state:updateFixed({})
  local refreshed = state:status()
  Assert.notNil(refreshed.boxSlots[2], "a box revision refreshes the visible second slot")
  Assert.deepEqual(
    state:_view().wallpaperUnlocks,
    { true, true, false, false, false, false, false, false },
    "an unlock revision is visible on the next update"
  )
  Assert.deepEqual(refreshed.focus, { domain = "box", slot = 5 }, "content refresh leaves cursor focus alone")
  state:updateFixed({ { type = "action", action = "move" } })
  Assert.equal(state:status().phase, "carry", "carry starts from the refreshed projection")
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 1, slot = 0 } } })
  state:updateFixed({ { type = "cancel" } })
  local moved = state:status()
  Assert.equal(moved.activeBox, 1, "changing the active box follows the requested identity")
  Assert.notNil(moved.boxSlots[1], "the new active box shows its own visible mon")
  Assert.equal(moved.phase, "browse", "cancelling carry returns to browsing the new box")
  state:dispose()
end

function T.published_status_stays_detached_and_survives_failed_refresh()
  local mons = monService()
  local first = mons:boxBonusUnlocks()
  Assert.equal(#first, 8, "the narrow unlock read returns eight flags")
  for index = 1, 8 do
    Assert.equal(type(first[index]), "boolean", "each unlock flag is an isolated boolean")
  end
  first[1] = not first[1]
  local second = mons:boxBonusUnlocks()
  Assert.equal(second[1], not first[1], "mutating a returned vector never touches the domain flags")
  local factory = CatalogFixture.makeFactory(0xCAFE011, mons:catalog())
  local boxed = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  local seeded = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = boxed } } }))
  seeded.publish()
  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  local before = state:status()
  local beforeSlot = assert(before.boxSlots[1], "the seeded slot is visible before mutation")
  local beforePersonality = beforeSlot.personality
  before.boxSlots[1] = false
  before.party[1].nickname = "TAMPERED"
  Assert.equal(
    assert(mons:boxMon(0, 0)).personality,
    beforePersonality,
    "mutating published slots never reaches stored mons"
  )
  local afterTamper = state:status()
  Assert.equal(
    assert(afterTamper.boxSlots[1]).personality,
    beforePersonality,
    "mutating published slots never alters cached render facts"
  )
  local originalBoxMon = mons.boxMon
  local extra = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  local drifted = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 2, mon = extra } } }))
  drifted.publish()
  mons.boxMon = function()
    error("injected narrow read failure", 0)
  end
  local failed = pcall(function()
    state:updateFixed({})
  end)
  mons.boxMon = originalBoxMon
  Assert.isFalse(failed, "a narrow read failure propagates instead of fabricating contents")
  local retained = state:status()
  Assert.equal(
    assert(retained.boxSlots[1]).personality,
    beforePersonality,
    "a failed refresh never publishes a mixed or empty view"
  )
  Assert.equal(before.boxSlots[1], false, "successful replacement leaves the previously held status stable")
  state:dispose()
end

function T.menu_and_mapped_release_share_protected_move_return()
  local function protectedService()
    local mons = releaseService("surf")
    mons:setMove(0, 1, "TACKLE")
    mons:setMove(0, 0, "FLY")
    mons:setMove(0, 1, "SURF")
    return mons
  end
  local function settle(state)
    return settleReleaseScan(state)
  end

  local menuMons = protectedService()
  local menuState = PcStorageState.new(openOptions(menuMons, 2, "wide"))
  menuState:updateFixed({ { type = "party" }, { type = "action", action = "release" } })
  local menuArmed = menuState:status().releaseCheck
  Assert.notNil(menuArmed, "menu protected-move request opens confirmation")
  Assert.equal(menuArmed.outcome, "confirm")
  Assert.deepEqual(menuArmed.address, { kind = "party", slot = 0 })
  local menuSettled, menuTicks, menuMaximum = settle(menuState)
  Assert.equal(menuSettled.outcome, "returned", "menu protected-move request returns instead of removing")
  Assert.equal(menuMons:partyCount(), 2, "menu return keeps party custody")
  Assert.notNil(menuMons:boxMon(36, 29), "menu return leaves the alternative holder untouched")
  menuState:dispose()

  local eventMons = protectedService()
  local eventState = PcStorageState.new(openOptions(eventMons, 2, "wide"))
  eventState:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
  local eventArmed = eventState:status().releaseCheck
  Assert.notNil(eventArmed, "mapped protected-move request opens confirmation")
  Assert.equal(eventArmed.outcome, "confirm")
  local eventSettled, eventTicks, eventMaximum = settle(eventState)
  Assert.equal(eventSettled.outcome, "returned")
  Assert.equal(eventMons:partyCount(), 2)
  Assert.equal(menuArmed.total, eventArmed.total, "both origins scan the same candidate set")
  Assert.equal(menuSettled.scanned, eventSettled.scanned, "both origins advance the same progress")
  Assert.equal(menuTicks, eventTicks, "both origins settle on the same timing")
  Assert.equal(menuMaximum, eventMaximum)
  eventState:dispose()
end

function T.menu_and_mapped_release_agree_on_removal_cancel_and_stale()
  local function settle(state)
    confirmReleaseYes(state)
    local check = state:status().releaseCheck
    local maximumTicks = math.ceil(check.total / 15)
    local ticks = 1
    while check.outcome == "pending" do
      Assert.isTrue(ticks < maximumTicks, "removal scan completes within the candidate count")
      state:updateFixed({})
      ticks = ticks + 1
      check = state:status().releaseCheck
    end
    return acknowledgeReleaseMessages(state) or check
  end

  local menuMons = releaseService()
  local menuState = PcStorageState.new(openOptions(menuMons, 2, "wide"))
  menuState:updateFixed({ { type = "party" }, { type = "action", action = "release" } })
  Assert.equal(menuState:status().releaseCheck.outcome, "confirm")
  local menuRemoved = settle(menuState)
  Assert.equal(menuRemoved.outcome, "removed")
  Assert.equal(menuMons:partyCount(), 1, "menu removal publishes once")
  local menuCount = menuMons:partyCount()
  menuState:updateFixed({})
  menuState:updateFixed({})
  Assert.equal(menuState:status().releaseCheck.outcome, "removed", "settled menu removal never commits again")
  Assert.equal(menuMons:partyCount(), menuCount)
  menuState:dispose()

  local eventMons = releaseService()
  local eventState = PcStorageState.new(openOptions(eventMons, 2, "wide"))
  eventState:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
  Assert.equal(eventState:status().releaseCheck.outcome, "confirm")
  local eventRemoved = settle(eventState)
  Assert.equal(eventRemoved.outcome, "removed")
  Assert.equal(eventMons:partyCount(), 1, "mapped removal publishes once")
  local eventCount = eventMons:partyCount()
  eventState:updateFixed({})
  Assert.equal(eventMons:partyCount(), eventCount, "settled mapped removal never commits again")
  eventState:dispose()

  local menuCancelMons = releaseService()
  local menuCancel = PcStorageState.new(openOptions(menuCancelMons, 2, "wide"))
  menuCancel:updateFixed({ { type = "party" }, { type = "action", action = "release" } })
  confirmReleaseYes(menuCancel)
  Assert.equal(menuCancel:status().releaseCheck.outcome, "pending")
  menuCancel:updateFixed({ { type = "cancel" } })
  Assert.equal(menuCancel:status().releaseCheck.outcome, "pending", "no input is polled during the shrink/scan")
  Assert.equal(settle(menuCancel).outcome, "removed", "the scan completes despite the cancel press")
  Assert.equal(menuCancelMons:partyCount(), 1, "the confirmed release removes the mon")
  menuCancel:dispose()

  local eventCancelMons = releaseService()
  local eventCancel = PcStorageState.new(openOptions(eventCancelMons, 2, "wide"))
  eventCancel:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
  confirmReleaseYes(eventCancel)
  eventCancel:updateFixed({ { type = "cancel" } })
  Assert.equal(eventCancel:status().releaseCheck.outcome, "pending", "mapped cancel is not polled during the scan")
  Assert.equal(settle(eventCancel).outcome, "removed")
  Assert.equal(eventCancelMons:partyCount(), 1, "the confirmed release removes the mon")
  eventCancel:dispose()

  local menuStaleMons = releaseService()
  local menuStale = PcStorageState.new(openOptions(menuStaleMons, 2, "wide"))
  menuStale:updateFixed({ { type = "party" }, { type = "action", action = "release" } })
  confirmReleaseYes(menuStale)
  local drifting = menuStaleMons:partyMon(1)
  drifting.heldItem = "SITRUS_BERRY"
  local preparation =
    assert(menuStaleMons:preparePartyChanges(menuStaleMons:partyRevision(), { { slot = 1, mon = drifting } }))
  preparation.publish()
  menuStale:updateFixed({})
  Assert.equal(menuStale:status().releaseCheck.outcome, "stale", "menu revision drift cancels the scan")
  Assert.equal(menuStaleMons:partyCount(), 2, "menu stale scan retains the selected mon")
  menuStale:dispose()

  local armed = PcStorageState.new(openOptions(releaseService(), 2, "wide"))
  armed:updateFixed({ { type = "party" }, { type = "action", action = "release" } })
  Assert.equal(armed:status().releaseCheck.outcome, "confirm")
  local secondMenu = pcall(function()
    armed:updateFixed({ { type = "party" }, { type = "action", action = "release" } })
  end)
  Assert.isFalse(secondMenu, "a second menu request never overwrites the armed decision")
  local secondEvent = pcall(function()
    armed:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
  end)
  Assert.isFalse(secondEvent, "a second mapped request never overwrites the armed decision")
  Assert.deepEqual(armed:status().releaseCheck.address, { kind = "party", slot = 0 })
  armed:dispose()
end

-- A finished release never leaves the cursor on its closed menu row:
-- a removal resumes browse on the released cell, so the next A press
-- opens the next occupant's list; a mon that came back returns to the
-- action list it was released from.
function T.finished_release_restores_browse_or_return_menu_input()
  local function settleAll(state)
    confirmReleaseYes(state)
    local check = state:status().releaseCheck
    local ticks = 1
    while check.outcome == "pending" do
      state:updateFixed({})
      ticks = ticks + 1
      check = state:status().releaseCheck
      Assert.isTrue(ticks < 10000, "removal scan completes")
    end
    return acknowledgeReleaseMessages(state) or check
  end

  local boxedMons = releaseService()
  local boxedFactory = CatalogFixture.makeFactory(0x77CC, boxedMons:catalog())
  local boxed = boxedFactory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  local stored = assert(boxedMons:preparePcChanges({
    partyRevision = boxedMons:partyRevision(),
    boxRevision = boxedMons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = boxed } } }))
  stored.publish()
  local removed = PcStorageState.new(openOptions(boxedMons, 2, "wide"))
  removed:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } } })
  removed:updateFixed({ { type = "confirm" } })
  removed:updateFixed({ { type = "action", action = "release" } })
  Assert.equal(settleAll(removed).outcome, "removed")
  Assert.isNil(boxedMons:boxMon(0, 0), "the boxed mon leaves its cell")
  Assert.equal(removed:status().phase, "browse", "a removal returns to browse input")
  Assert.deepEqual(removed:status().focus, { domain = "box", slot = 0 }, "the cursor returns to the released cell")
  Assert.equal(removed._grid:current().kind, "box", "the cursor sits on the released cell, not the closed menu row")
  removed:updateFixed({ { type = "confirm" } })
  Assert.isTrue(removed:isActive(), "A after the removal never closes or breaks Storage")
  Assert.isNil(removed:status().menu, "A on the emptied cell opens no list")
  removed:dispose()

  -- Slot-reversed custody: Fly is the first release-check move and no
  -- other mon knows it, so the mon comes back instead of leaving.
  local returnedMons = releaseService("surf")
  returnedMons:setMove(0, 1, "TACKLE")
  returnedMons:setMove(0, 0, "FLY")
  returnedMons:setMove(0, 1, "SURF")
  local returned = PcStorageState.new(openOptions(returnedMons, 2, "wide"))
  returned:updateFixed({ { type = "party" } })
  returned:updateFixed({ { type = "confirm" } })
  returned:updateFixed({ { type = "action", action = "release" } })
  Assert.equal(settleAll(returned).outcome, "returned")
  Assert.deepEqual(
    returned:status().menu.actions,
    { "move", "summary", "heldItems", "markings", "release" },
    "a returned mon brings its action list back"
  )
  Assert.equal(returned:status().menu.selected, 5, "the restored list keeps the RELEASE row")
  returned:dispose()
end

-- Settles an armed confirmation through the bounded fixed-tick scan and
-- returns the terminal check with its tick count and tick budget.
local function settleArmedRelease(state)
  local check, ticks, maximumTicks = settleReleaseScan(state)
  return acknowledgeReleaseMessages(state) or check, ticks, maximumTicks
end

function T.sequential_confirmed_removals_share_one_storage_lifetime()
  local mons = releaseService()
  local factory = CatalogFixture.makeFactory(0x5EED01, mons:catalog())
  for _ = 1, 2 do
    Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  end
  Assert.equal(mons:partyCount(), 4, "both added members join the party before the first release")
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "party" } })

  state:updateFixed({ { type = "release", address = { kind = "party", slot = 2 } } })
  local firstArmed = state:status().releaseCheck
  Assert.equal(firstArmed.outcome, "confirm")
  Assert.equal(firstArmed.scanned, 0)
  Assert.equal(firstArmed.total, 37 * 30 + 6)
  Assert.deepEqual(firstArmed.address, { kind = "party", slot = 2 })
  local beforeFirst = mons:partyRevision()
  local firstSettled, firstTicks, firstMaximum = settleArmedRelease(state)
  Assert.equal(firstSettled.outcome, "removed")
  Assert.equal(firstSettled.scanned, firstSettled.total)
  Assert.equal(mons:partyCount(), 3)
  Assert.isTrue(mons:partyRevision() ~= beforeFirst, "the first removal publishes once")
  local afterFirst = mons:partyRevision()

  state:updateFixed({})
  state:updateFixed({})
  Assert.equal(state:status().releaseCheck.outcome, "removed", "idle ticks keep the settled result visible")
  Assert.equal(mons:partyCount(), 3)
  Assert.equal(mons:partyRevision(), afterFirst, "idle ticks never commit again")

  local rearmed, failure = pcall(function()
    state:updateFixed({ { type = "storage_target", target = { kind = "party", slot = 2 } } })
    state:updateFixed({ { type = "action", action = "release" } })
  end)
  if not rearmed then
    state:dispose()
  end
  Assert.isTrue(rearmed, "a settled removal admits a later release: " .. tostring(failure))
  local secondArmed = state:status().releaseCheck
  Assert.equal(secondArmed.outcome, "confirm", "the later request waits for its own confirmation")
  Assert.equal(secondArmed.scanned, 0, "the later request starts a fresh scan")
  Assert.equal(secondArmed.total, 37 * 30 + 6)
  Assert.deepEqual(secondArmed.address, { kind = "party", slot = 2 })
  Assert.equal(mons:partyCount(), 3, "rearming never removes before confirmation")
  Assert.equal(mons:partyRevision(), afterFirst)
  local secondSettled, secondTicks, secondMaximum = settleArmedRelease(state)
  Assert.equal(secondSettled.outcome, "removed")
  Assert.equal(secondSettled.scanned, secondSettled.total)
  Assert.equal(mons:partyCount(), 2)
  Assert.isTrue(mons:partyRevision() ~= afterFirst, "the second removal publishes once")
  Assert.equal(secondTicks, firstTicks, "both scans cover the same candidate set in the same ticks")
  Assert.equal(secondMaximum, firstMaximum)
  local afterSecond = mons:partyRevision()
  state:updateFixed({})
  Assert.equal(state:status().releaseCheck.outcome, "removed")
  Assert.equal(mons:partyCount(), 2)
  Assert.equal(mons:partyRevision(), afterSecond, "idle ticks after the second removal never commit again")
  state:dispose()
end

function T.protected_return_leaves_later_releases_independent()
  local mons = releaseService("surf")
  mons:setMove(0, 1, "TACKLE")
  mons:setMove(0, 0, "FLY")
  mons:setMove(0, 1, "SURF")
  local factory = CatalogFixture.makeFactory(0x5EED02, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  Assert.equal(mons:partyCount(), 3)
  local protectedBefore = mons:partyMon(0)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))

  state:updateFixed({ { type = "party" }, { type = "action", action = "release" } })
  Assert.equal(state:status().releaseCheck.outcome, "confirm")
  local returned = settleArmedRelease(state)
  Assert.equal(returned.outcome, "returned", "the protected first move returns instead of removing")
  Assert.equal(mons:partyCount(), 3, "return keeps party custody")
  Assert.deepEqual(mons:partyMon(0), protectedBefore, "return leaves the protected record untouched")
  Assert.notNil(mons:boxMon(36, 29), "return leaves the alternative holder untouched")
  local afterReturn = mons:partyRevision()

  local rearmed, failure = pcall(function()
    state:updateFixed({ { type = "release", address = { kind = "party", slot = 2 } } })
  end)
  if not rearmed then
    state:dispose()
  end
  Assert.isTrue(rearmed, "a returned request admits a later release: " .. tostring(failure))
  local fresh = state:status().releaseCheck
  Assert.equal(fresh.outcome, "confirm", "the later request waits for its own confirmation")
  Assert.equal(fresh.scanned, 0, "the later request starts a fresh scan")
  Assert.deepEqual(fresh.address, { kind = "party", slot = 2 })
  Assert.equal(mons:partyCount(), 3, "rearming never removes before confirmation")
  Assert.equal(mons:partyRevision(), afterReturn)
  local removed = settleArmedRelease(state)
  Assert.equal(removed.outcome, "removed", "the later ordinary release commits under current law")
  Assert.equal(mons:partyCount(), 2)
  Assert.deepEqual(mons:partyMon(0), protectedBefore, "the later release leaves the protected record intact")
  state:updateFixed({})
  Assert.equal(state:status().releaseCheck.outcome, "removed")
  Assert.equal(mons:partyCount(), 2, "idle ticks never replay the later release")
  state:dispose()
end

function T.concurrent_release_requests_stay_rejected_while_armed_or_scanning()
  local mons = releaseService()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
  Assert.equal(state:status().releaseCheck.outcome, "confirm")
  local armedAddress = state:status().releaseCheck.address
  local armedPartyRevision = mons:partyRevision()
  local armedBoxRevision = mons:boxRevision()

  local secondMenu, secondMenuError = pcall(function()
    state:updateFixed({ { type = "party" }, { type = "action", action = "release" } })
  end)
  Assert.isFalse(secondMenu, "a second menu request never overwrites the armed decision")
  Assert.notNil(
    string.find(tostring(secondMenuError), "only one release decision may be armed", 1, true),
    "the armed overlap reports the single-decision guard"
  )
  local secondEvent, secondEventError = pcall(function()
    state:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
  end)
  Assert.isFalse(secondEvent, "a second mapped request never overwrites the armed decision")
  Assert.notNil(
    string.find(tostring(secondEventError), "only one release decision may be armed", 1, true),
    "both origins report the same guard while armed"
  )
  Assert.equal(state:status().releaseCheck.outcome, "confirm", "rejected overlaps keep the armed decision")
  Assert.equal(state:status().releaseCheck.scanned, 0)
  Assert.deepEqual(state:status().releaseCheck.address, armedAddress)
  Assert.equal(mons:partyCount(), 2, "rejected overlaps never remove")
  Assert.equal(mons:partyRevision(), armedPartyRevision)
  Assert.equal(mons:boxRevision(), armedBoxRevision)

  confirmReleaseYes(state)
  local pending = state:status().releaseCheck
  Assert.equal(pending.outcome, "pending")
  Assert.equal(pending.scanned, 15, "confirmation starts the scan before the overlap retry")
  local scanningPartyRevision = mons:partyRevision()
  local scanningBoxRevision = mons:boxRevision()
  -- No input is polled during the shrink/scan: overlap requests are
  -- dropped whole rather than reaching the single-decision guard.
  local scanningMenu = pcall(function()
    state:updateFixed({ { type = "party" }, { type = "action", action = "release" } })
  end)
  Assert.isTrue(scanningMenu, "a menu request during the scan is dropped, not dispatched")
  local scanningEvent = pcall(function()
    state:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
  end)
  Assert.isTrue(scanningEvent, "a mapped request during the scan is dropped, not dispatched")
  Assert.equal(state:status().releaseCheck.outcome, "pending", "dropped overlaps leave the scan running")
  Assert.deepEqual(state:status().releaseCheck.address, armedAddress)
  Assert.equal(mons:partyCount(), 2)
  Assert.equal(mons:partyRevision(), scanningPartyRevision)
  Assert.equal(mons:boxRevision(), scanningBoxRevision)

  local check = state:status().releaseCheck
  local maximumTicks = math.ceil(check.total / 15)
  local ticks = 1
  while check.outcome == "pending" do
    Assert.isTrue(ticks < maximumTicks, "the first scan still completes after rejected overlaps")
    state:updateFixed({})
    ticks = ticks + 1
    check = state:status().releaseCheck
  end
  acknowledgeReleaseMessages(state)
  Assert.equal(state:status().releaseCheck.outcome, "removed", "the first scan completes normally after rejection")
  Assert.equal(mons:partyCount(), 1)
  state:dispose()
end

function T.cancelled_and_stale_scans_admit_fresh_releases_without_replay()
  do
    local mons = releaseService()
    local state = PcStorageState.new(openOptions(mons, 2, "wide"))
    state:updateFixed({ { type = "party" } })
    state:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
    Assert.equal(state:status().releaseCheck.outcome, "confirm")
    -- Cancelling the armed confirmation (before YES starts the scan)
    -- abandons the decision and admits a fresh release.
    state:updateFixed({ { type = "cancel" } })
    Assert.equal(state:status().releaseCheck.outcome, "cancelled", "cancel stops the armed confirmation")
    Assert.equal(mons:partyCount(), 2, "cancel never removes")
    local afterCancel = mons:partyRevision()
    local rearmed, failure = pcall(function()
      state:updateFixed({ { type = "storage_target", target = { kind = "party", slot = 1 } } })
      state:updateFixed({ { type = "action", action = "release" } })
    end)
    if not rearmed then
      state:dispose()
    end
    Assert.isTrue(rearmed, "a cancelled scan admits a later release: " .. tostring(failure))
    local fresh = state:status().releaseCheck
    Assert.equal(fresh.outcome, "confirm", "the retry waits for its own confirmation")
    Assert.equal(fresh.scanned, 0, "the retry starts a fresh scan")
    Assert.deepEqual(fresh.address, { kind = "party", slot = 1 })
    Assert.equal(mons:partyCount(), 2, "rearming never commits")
    Assert.equal(mons:partyRevision(), afterCancel)
    local settled = settleArmedRelease(state)
    Assert.equal(settled.outcome, "removed", "the retry commits under current law")
    Assert.equal(mons:partyCount(), 1)
    state:updateFixed({})
    Assert.equal(state:status().releaseCheck.outcome, "removed")
    Assert.equal(mons:partyCount(), 1, "idle ticks never replay the retry")
    state:dispose()
  end
  do
    local mons = releaseService()
    local state = PcStorageState.new(openOptions(mons, 2, "wide"))
    state:updateFixed({ { type = "party" } })
    state:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
    Assert.equal(state:status().releaseCheck.outcome, "confirm")
    confirmReleaseYes(state)
    Assert.equal(state:status().releaseCheck.outcome, "pending")
    local drifting = mons:partyMon(1)
    drifting.heldItem = "SITRUS_BERRY"
    local preparation = assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 1, mon = drifting } }))
    preparation.publish()
    state:updateFixed({})
    Assert.equal(state:status().releaseCheck.outcome, "stale", "revision drift cancels the scan")
    Assert.equal(mons:partyCount(), 2, "stale scan retains the selected mon")
    Assert.notNil(mons:boxMon(36, 29), "stale scan leaves the expanded-box mon untouched")
    local rearmed, failure = pcall(function()
      state:updateFixed({ { type = "storage_target", target = { kind = "party", slot = 1 } } })
      state:updateFixed({ { type = "action", action = "release" } })
    end)
    if not rearmed then
      state:dispose()
    end
    Assert.isTrue(rearmed, "a stale scan admits a later release: " .. tostring(failure))
    local fresh = state:status().releaseCheck
    Assert.equal(fresh.outcome, "confirm", "the retry waits for its own confirmation")
    Assert.equal(fresh.scanned, 0, "the retry starts a fresh scan")
    Assert.deepEqual(fresh.address, { kind = "party", slot = 1 })
    Assert.equal(mons:partyCount(), 2, "rearming never commits")
    local settled = settleArmedRelease(state)
    Assert.equal(settled.outcome, "removed", "the retry commits under the current revisions")
    Assert.equal(mons:partyCount(), 1)
    state:updateFixed({})
    Assert.equal(state:status().releaseCheck.outcome, "removed")
    Assert.equal(mons:partyCount(), 1, "idle ticks never replay the retry")
    state:dispose()
  end
end

function T.idle_ticks_reuse_the_published_view_and_plan()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  local builds, resolves = 0, 0
  local buildView = PcStorageState._buildView
  state._buildView = function(self)
    builds = builds + 1
    return buildView(self)
  end
  local resolve = state._session.resolve
  state._session.resolve = function(self, measurement, view)
    resolves = resolves + 1
    return resolve(self, measurement, view)
  end
  state:updateFixed({})
  Assert.equal(builds, 0, "a stable idle tick reuses the published contents instead of projecting icons again")
  Assert.equal(resolves, 0, "a stable idle tick reuses the published layout instead of resolving again")
  state:updateFixed({})
  Assert.equal(builds, 0, "a second idle tick still projects nothing new")
  Assert.equal(resolves, 0, "a second idle tick still resolves nothing new")
  local status = state:status()
  Assert.equal(status.activeBox, 0)
  Assert.equal(status.phase, "browse")
  Assert.deepEqual(status.focus, { domain = "party", slot = 0 })
  Assert.equal(status.boxName, "BOX 1")
  Assert.equal(#status.boxSlots, 30, "the reused projection still covers all thirty box positions")
  Assert.equal(status.transitionTick, 2, "the transition clock still advances while the layout is reused")
  status.boxSlots[1] = false
  local afterTamper = state:status()
  Assert.equal(#afterTamper.boxSlots, 30, "tampering with a published status never shrinks the next view")
  state:dispose()
end

function T.state_changes_publish_once_while_idle_ticks_reuse_the_layout()
  for _, configuration in ipairs({ "nativeLike", "wide", "dualDisplay" }) do
    local mons = monService()
    local seeded = assert(mons:preparePcChanges({
      partyRevision = mons:partyRevision(),
      boxRevision = mons:boxRevision(),
    }, { boxUpdates = { { box = 0, slot = 3, mon = mons:partyMon(0) } } }))
    seeded.publish()
    local state = PcStorageState.new(openOptions(mons, 1, configuration))
    local builds, resolves = 0, 0
    local buildView = PcStorageState._buildView
    state._buildView = function(self)
      builds = builds + 1
      return buildView(self)
    end
    local prepare = state._session.prepare
    state._session.prepare = function(self, measurement, view)
      resolves = resolves + 1
      return prepare(self, measurement, view)
    end
    state:updateFixed({ { type = "storage_target", target = { kind = "box", slot = 3 } } })
    Assert.equal(builds, 1, configuration .. ": a focus tick maps against the pre-input layout and publishes once")
    Assert.equal(resolves, 1, configuration .. ": a focus tick resolves once instead of twice")
    Assert.deepEqual(state:status().focus, { domain = "box", slot = 3 })
    local settledBuilds, settledResolves = builds, resolves
    state:updateFixed({})
    Assert.equal(builds, settledBuilds, configuration .. ": an idle tick projects nothing new")
    Assert.equal(resolves, settledResolves, configuration .. ": an idle tick resolves nothing new")
    local menuBuilds, menuResolves = builds, resolves
    state:updateFixed({ { type = "confirm" } })
    Assert.equal(builds, menuBuilds + 1, configuration .. ": opening the menu publishes once")
    Assert.equal(resolves, menuResolves + 1, configuration .. ": opening the menu resolves once")
    Assert.equal(state:status().phase, "menu")
    local unmenuBuilds = builds
    state:updateFixed({ { type = "cancel" } })
    Assert.equal(builds, unmenuBuilds + 1, configuration .. ": cancelling the menu publishes once")
    Assert.equal(state:status().phase, "browse")
    local partyCount = mons:partyCount()
    state:updateFixed({ { type = "action", action = "move" } })
    Assert.equal(state:status().phase, "carry")
    local carriedBuilds, carriedResolves = builds, resolves
    state:updateFixed({})
    Assert.equal(builds, carriedBuilds, configuration .. ": a carry idle tick projects nothing")
    Assert.equal(resolves, carriedResolves, configuration .. ": a carry idle tick resolves nothing")
    Assert.equal(state:status().phase, "carry", "an idle tick never drops or commits the carry")
    Assert.equal(mons:partyCount(), partyCount, "an idle tick never moves domain custody")
    state:updateFixed({ { type = "cancel" } })
    Assert.equal(state:status().phase, "browse")
    -- The synthetic hold opened a tray the retail modes never show here;
    -- shut it explicitly and re-seek the cursor so the title navigation
    -- below runs from the focused cell.
    state:updateFixed({ { type = "box_tray_cancel" } })
    Assert.isNil(state:_view().boxTray, "the tray closes before the title run")
    state:updateFixed({ { type = "storage_target", target = { kind = "box", slot = 3 } } })
    local factory = CatalogFixture.makeFactory(0xD03F01, mons:catalog())
    local newcomer = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
    local drifted = assert(mons:preparePcChanges({
      partyRevision = mons:partyRevision(),
      boxRevision = mons:boxRevision(),
    }, { boxUpdates = { { box = 0, slot = 6, mon = newcomer } } }))
    drifted.publish()
    local driftBuilds, driftResolves = builds, resolves
    state:updateFixed({})
    Assert.equal(builds, driftBuilds + 1, configuration .. ": external drift rebuilds once before mapping")
    Assert.equal(resolves, driftResolves + 1, configuration .. ": external drift resolves once before mapping")
    Assert.equal(
      assert(state:status().boxSlots[7]).personality,
      newcomer.personality,
      "drifted contents reach the published view"
    )
    Assert.deepEqual(state:status().focus, { domain = "box", slot = 3 }, "content refresh leaves focus alone")
    local switchedBuilds, switchedResolves = builds, resolves
    state:updateFixed({ { type = "navigate", direction = "up" } })
    state:updateFixed({ { type = "navigate", direction = "right" } })
    Assert.equal(builds, switchedBuilds + 2, configuration .. ": reaching the title and switching publishes each step")
    Assert.equal(resolves, switchedResolves + 2, configuration .. ": the title step and switch each resolve once")
    Assert.equal(state:status().activeBox, 1)
    Assert.equal(state:status().boxSlots[7], false, "the new box shows its own empty slot, not stale contents")
    Assert.deepEqual(state:status().focus, { domain = "box", slot = 0 })
    state:updateFixed({ { type = "navigate", direction = "left" } })
    state:updateFixed({ { type = "storage_target", target = { kind = "box", slot = 3 } } })
    state:updateFixed({ { type = "confirm" } })
    Assert.equal(state:status().phase, "menu")
    local beforeMarkings = mons:boxMon(0, 3).markings
    state:updateFixed({ { type = "action", action = "markings" } })
    Assert.equal(state:status().phase, "editor")
    local draftMask = state:status().editor.mask
    local editorBuilds, editorResolves = builds, resolves
    state:updateFixed({})
    Assert.equal(builds, editorBuilds, configuration .. ": an idle editor tick projects nothing")
    Assert.equal(resolves, editorResolves, configuration .. ": an idle editor tick resolves nothing")
    Assert.equal(state:status().phase, "editor", "an idle editor tick keeps the draft")
    Assert.equal(state:status().editor.mask, draftMask)
    state:updateFixed({ { type = "cancel" } })
    Assert.equal(state:status().phase, "menu", "cancel returns to the action list")
    Assert.deepEqual(
      state:status().menu.actions,
      { "withdraw", "summary", "markings", "release" },
      "cancel restores the withdraw list"
    )
    Assert.equal(mons:boxMon(0, 3).markings, beforeMarkings, "cancel discards the editor draft")
    local hit = assert(planTarget(state, "box:0:0"))
    local x, y = hostPointForRect(state, hit.hitRect)
    state:updateFixed({ { type = "pointer_down", pointerId = "republish-touch", x = x, y = y } })
    Assert.deepEqual(state:status().focus, { domain = "box", slot = 0 })
    state:cancelPointerCapture()
    state:updateFixed({ { type = "pointer_up", pointerId = "republish-touch", x = x, y = y } })
    Assert.deepEqual(state:status().focus, { domain = "box", slot = 0 }, "the stale release activates nothing")
    state:dispose()
  end
end

function T.mixed_batch_opening_a_child_defers_trailing_input_to_the_child()
  local mons = monService()
  local disposed = 0
  local batches = {}
  local cancelled = false
  local options = openOptions(mons, 2, "wide")
  options.childFactories = {
    summary = function()
      return {
        updateFixed = function(_, events)
          batches[#batches + 1] = events
          for _, event in ipairs(events) do
            if event.type == "cancel" then
              cancelled = true
            end
          end
        end,
        result = function()
          if cancelled then
            cancelled = false
            return { kind = "cancel" }
          end
          return nil
        end,
        status = function()
          return {}
        end,
        dispose = function()
          disposed = disposed + 1
        end,
      }
    end,
  }
  local state = PcStorageState.new(options)
  -- One ordered batch opens the nested summary and carries a trailing
  -- cancel. A single owner consumes the batch: the opener wins and the
  -- trailing input waits for the child's own tick.
  state:updateFixed({ { type = "action", action = "summary" }, { type = "cancel" } })
  Assert.equal(state:status().phase, "child")
  Assert.equal(state:status().childKind, "summary")
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 0 })
  Assert.equal(#batches, 0, "the newly opened child sees nothing from the opening batch")
  Assert.isNil(state:_view().message, "the trailing cancel never becomes a parent exit prompt")
  -- The next tick belongs to the child alone: it observes the deferred
  -- cancel while parent focus, box and mode stay untouched.
  state:updateFixed({ { type = "cancel" } })
  Assert.equal(#batches, 1, "the deferred input reaches the child exactly once")
  Assert.deepEqual(batches[1], { { type = "cancel" } })
  Assert.equal(state:status().phase, "browse", "the child's cancel returns to browsing")
  Assert.equal(state:status().mode, 2)
  Assert.equal(state:status().activeBox, 0)
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 0 })
  Assert.equal(disposed, 1, "the returned child is disposed exactly once")
  state:dispose()
end

function T.confirmed_release_advances_fifteen_addresses_once_per_tick_and_holds_the_transition_clock_on_confirmation()
  local mons = releaseService()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
  local armed = state:status().releaseCheck
  Assert.equal(armed.outcome, "confirm")
  Assert.equal(armed.scanned, 0)
  Assert.equal(armed.total, 37 * 30 + 6)
  state:updateFixed({ { type = "navigate", direction = "up" } })
  local armedTick = state:status().transitionTick
  state:updateFixed({ { type = "confirm" } })
  local pending = state:status().releaseCheck
  Assert.equal(pending.outcome, "pending")
  Assert.equal(pending.scanned, 15, "confirmation advances exactly one fifteen-address slice")
  Assert.equal(
    state:status().transitionTick,
    armedTick,
    "the confirmation tick advances the scan instead of the transition clock"
  )
  state:updateFixed({})
  local advanced = state:status().releaseCheck
  Assert.equal(advanced.outcome, "pending")
  Assert.equal(advanced.scanned, 30, "each following tick advances exactly one more slice")
  Assert.equal(state:status().transitionTick, armedTick + 1)
  local check = advanced
  local maximumTicks = math.ceil(check.total / 15)
  local ticks = 2
  while check.outcome == "pending" do
    Assert.isTrue(ticks < maximumTicks, "the scan completes within the candidate count")
    state:updateFixed({})
    ticks = ticks + 1
    check = state:status().releaseCheck
  end
  Assert.equal(check.outcome, "released", "the shrink and scan end before the mon is removed")
  Assert.equal(check.scanned, check.total, "the scan covers every candidate address")
  Assert.equal(mons:partyCount(), 2, "the mon waits in custody behind the release messages")
  acknowledgeReleaseMessages(state)
  Assert.equal(state:status().releaseCheck.outcome, "removed")
  Assert.equal(mons:partyCount(), 1, "the confirmed release commits exactly once")
  local afterRevision = mons:partyRevision()
  state:updateFixed({})
  Assert.equal(state:status().releaseCheck.outcome, "removed", "idle ticks keep the settled result visible")
  Assert.equal(mons:partyCount(), 1)
  Assert.equal(mons:partyRevision(), afterRevision, "idle ticks never commit again")
  state:dispose()
end

function T.editor_opening_mid_batch_keeps_trailing_cancel_from_the_parent_prompt()
  local mons = monService()
  local seeded = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = mons:partyMon(0) } } }))
  seeded.publish()
  local beforeMarkings = assert(mons:boxMon(0, 0)).markings
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  -- One ordered batch opens the markings editor and carries a trailing
  -- cancel. The editor owns the next tick, so the trailing cancel never
  -- becomes a parent continue prompt underneath it.
  state:updateFixed({ { type = "action", action = "markings" }, { type = "cancel" } })
  Assert.equal(state:status().phase, "editor")
  Assert.equal(state:status().editor.kind, "markings")
  Assert.equal(state:_view().message.id, 35, "the trailing cancel never prompts under the open editor")
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 0 })
  -- The next tick belongs to the editor alone: it discards its draft while
  -- the box record stays untouched and no prompt appears.
  state:updateFixed({ { type = "cancel" } })
  Assert.equal(state:status().phase, "browse")
  Assert.equal(assert(mons:boxMon(0, 0)).markings, beforeMarkings)
  Assert.equal(state:_view().message.id, 18, "the browse prompt returns with no continue prompt queued")
  state:dispose()
end

-- The published visual snapshot rides the transient status for the
-- admission boundary: status carries the exact same view object the next
-- draw consumes, with the live wallpaper, tray, and mode selectors.
function T.status_publishes_the_exact_drawn_visual_snapshot()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  local status = state:status()
  local published = state:_ensurePublished()
  Assert.isTrue(status.visualView == published, "status carries the exact published view drawn later")
  Assert.equal(status.visualView.wallpaperId, published.wallpaperId, "the snapshot carries the active wallpaper")
  Assert.equal(status.visualView.tray, published.tray, "the snapshot carries the tray pose")
  Assert.equal(status.visualView.mode, published.mode, "the snapshot carries the retail mode")
  Assert.isNil(status.bagChildStatus, "browsing publishes no picker leaf")
  state:updateFixed({})
  Assert.isTrue(state:status().visualView == published, "an idle tick reuses its published snapshot")
  state:dispose()
end

-- The held-item picker leaf rides alongside the status for the shared Bag
-- preparation path: the live child leaf is the exact object the picker
-- reports, while the parent snapshot stays published underneath it.
function T.held_item_picker_status_rides_alongside_for_bag_preparation()
  local mons = monService()
  local held = mons:partyMon(0)
  held.heldItem = "POTION"
  assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 0, mon = held } })).publish()
  local bagLeaf = { presentation = { inputKey = "bag" } }
  local options = openOptions(mons, 2, "wide")
  options.childFactories = {
    heldItemPicker = function()
      return {
        updateFixed = function() end,
        takeIntent = function() end,
        status = function()
          return bagLeaf
        end,
        dispose = function() end,
      }
    end,
  }
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "party" } })
  state:updateFixed({ { type = "action", action = "heldItems" } })
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(mons:partyMon(0).heldItem, "NONE", "a held item is taken back to the Bag")
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "action", action = "heldItems" } })
  Assert.equal(state:status().childKind, "heldItemPicker", "an empty hand opens the Bag picker")
  local status = state:status()
  Assert.isTrue(status.bagChildStatus == bagLeaf, "status carries the live picker leaf for preparation")
  Assert.isTrue(status.visualView == state:_ensurePublished(), "the picker still rides its published snapshot")
  state:dispose()
end

-- Draw-gate coverage below: the Storage child keeps painting its last
-- admitted parent view while a replacement waits, and only an admitted
-- parent may draw while the host readiness stays false. The helpers stage
-- visuals through the real renderer behind a delayable image owner; the
-- readiness flag travels the way the host passes it to child draw/plan.
stateImageOwner = function()
  local inner = require("tests.support.SharedImagePoolFake").new()
  local pendingPaths = {}
  local tokenPaths = {}
  local pool = {}
  function pool:request(path, sampler, priority)
    local token = inner:request(path, sampler, priority)
    tokenPaths[token] = path
    return token
  end
  function pool:poll(token)
    if pendingPaths[tokenPaths[token]] then
      return "pending"
    end
    return inner:poll(token)
  end
  function pool:acquire(token)
    return inner:acquire(token)
  end
  function pool:release(lease)
    return inner:release(lease)
  end
  function pool:cancel(token)
    tokenPaths[token] = nil
    return inner:cancel(token)
  end
  function pool:prune()
    return inner:prune()
  end
  function pool:stats()
    return inner:stats()
  end
  return pool, inner, pendingPaths
end

local function stateVisualPaths(manifest)
  local storage = manifest.storage
  local all = {
    storage.backgrounds.default,
    storage.ui.boxPane,
    storage.ui.infoPane,
    storage.ui.partyTray,
    storage.ui.partyTrayMove,
    storage.ui.markingPanel,
    storage.ui.wallpaperBar,
    storage.ui.arrows.left,
    storage.ui.arrows.right,
  }
  for _, pose in pairs(storage.ui.cursors) do
    for _, frame in ipairs(pose.frames) do
      all[#all + 1] = frame
    end
  end
  all[#all + 1] = storage.ui.infoGlyphs.lv
  all[#all + 1] = storage.ui.infoGlyphs.no
  for _, key in ipairs({ "yesNormal", "yesSelected", "noNormal", "noSelected" }) do
    all[#all + 1] = storage.ui.yesNo[key]
  end
  for _, visual in pairs(storage.wallpapers) do
    all[#all + 1] = visual
  end
  all[#all + 1] = storage.ui.wallpaperGap
  for _, set in ipairs({ storage.ui.markings, storage.ui.panelMarkings }) do
    for _, pair in pairs(set) do
      all[#all + 1] = pair.clear
      all[#all + 1] = pair.set
    end
  end
  for _, plate in pairs(storage.ui.plates) do
    all[#all + 1] = plate.left
    all[#all + 1] = plate.middle
    all[#all + 1] = plate.right
  end
  for _, style in pairs(storage.ui.windowFrames) do
    if type(style) == "table" and style.image == nil then
      for _, visual in pairs(style) do
        if type(visual) == "table" and type(visual.image) == "string" then
          all[#all + 1] = visual
        end
      end
    end
  end
  return all
end

stateRenderer = function(pool)
  local manifest = PcPresentationFixture.manifest()
  manifest.text = { banks = { [24] = {}, [25] = {} } }
  for bankId, bank in pairs(manifest.text.banks) do
    for messageId = 0, 100 do
      bank[messageId] = { { kind = "glyph", text = "b" .. bankId .. ":" .. messageId } }
    end
  end
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  cache:write(
    MonCache.portraitManifestPath(),
    "return { entries = { ['CHIKORITA/f0/male/plain'] = { pageId = 0, frames = { { x = 0, y = 0, width = 80, height = 80 } }, width = 80, height = 80 } }, pages = { [0] = { width = 80, height = 80 } } }"
  )
  cache:write(
    MoveIconCache.manifestPath(),
    "return { schema = 'g4-move-icons-v1', types = { grass = { image = 'assets/generated/move-icons/type-grass.g4im', width = 32, height = 16, offset = { x = -16, y = -8 } }, poison = { image = 'assets/generated/move-icons/type-poison.g4im', width = 32, height = 16, offset = { x = -16, y = -8 } } }, categories = {} }"
  )
  local image = RasterEncoder.encode(1, 1, string.char(255, 255, 255, 255))
  for _, visual in ipairs(stateVisualPaths(manifest)) do
    cache:write(visual.image, image)
  end
  local graphics = FakeGraphics.new({})
  local text = {
    drawText = function() end,
    drawTextWithColorVariant = function() end,
    textWidth = function()
      return 0
    end,
    windowBackgroundColor = function()
      return { 1, 1, 1, 1 }
    end,
  }
  local renderer = PcStorageRenderer.new({
    graphics = graphics,
    cacheFs = cache,
    manifest = manifest,
    text = text,
    imagePool = pool,
  })
  return renderer, graphics, manifest
end

local function stateResources(renderer)
  -- The ready-picker draw route requires its production collaborators;
  -- this fake picker surface ignores them, so plain stubs stand in.
  return {
    storageRenderer = renderer,
    bagRenderer = {},
    heroRenderer = {},
    itemIcons = {},
    summaryRenderer = {},
    namingRenderer = {},
    textRenderer = {},
    windowRenderer = {
      drawWindow = function() end,
      drawStandardWindow = function() end,
    },
    applicationFrameIndex = 3,
  }
end

-- Finishes a staged visual group once every other prerequisite for the
-- same view is ready; absent until the renderer stages separately from
-- publishing, when this becomes the explicit commit.
local function settleStateView(renderer, view)
  if type(renderer.commitPrepared) == "function" then
    renderer:commitPrepared(view)
  end
end

admitStateView = function(renderer, view)
  local ready, failure = false, nil
  for _ = 1, 200 do
    ready, failure = renderer:prepare(view)
    if ready then
      break
    end
    Assert.isNil(failure, "admission reports no failure while pending")
  end
  Assert.isTrue(ready, "the view admits before drawing")
  Assert.isNil(failure, "admission reports no failure")
  settleStateView(renderer, view)
end

-- Records the admitted parent once the host turns ready; absent until the
-- child owns its last admitted snapshot, when this becomes the narrow
-- admission recording reconciled with the host cutover.
local function recordAdmittedParent(state)
  if type(state.admitParentPresentation) == "function" then
    state:admitParentPresentation()
  end
end

local function scopeStateLove(graphics)
  local savedLove = rawget(_G, "love")
  local scopedLove = {}
  for key, value in pairs(savedLove) do
    scopedLove[key] = value
  end
  scopedLove.graphics = graphics
  rawset(_G, "love", scopedLove)
  return savedLove
end

local function drawsStateImageSince(graphics, mark, image)
  for index = mark + 1, #graphics.draws do
    if graphics.draws[index].image == image then
      return true
    end
  end
  return false
end

local function switchWallpaper(state, wallpaperId)
  state:updateFixed({ { type = "action", action = "wallpaper" } })
  state:updateFixed({ { type = "wallpaper_choice", id = wallpaperId } })
  state:updateFixed({ { type = "submit" } })
end

function T.unready_first_open_draws_nothing_and_reports_no_plan()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  local pool, _, _ = stateImageOwner()
  local renderer, graphics, _ = stateRenderer(pool)
  admitStateView(renderer, state:status().visualView)
  local resources = stateResources(renderer)
  local savedLove = scopeStateLove(graphics)
  local ok, err = pcall(function()
    local drew, drawFailure = pcall(function()
      state:draw(resources, false)
    end)
    Assert.isTrue(drew, "an unadmitted open never fails its draw: " .. tostring(drawFailure))
    Assert.equal(#graphics.draws, 0, "an unadmitted open paints no surface")
    Assert.isNil(state:presentationPlan(false), "an unadmitted open publishes no plan")
    state:dispose()
    renderer:dispose()
  end)
  rawset(_G, "love", savedLove)
  if not ok then
    error(err, 0)
  end
end

function T.pending_replacement_draws_the_admitted_parent_instead_of_the_current_view()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  local pool, inner, pendingPaths = stateImageOwner()
  local renderer, graphics, manifest = stateRenderer(pool)
  admitStateView(renderer, state:status().visualView)
  recordAdmittedParent(state)
  local admittedPlan = state:presentationPlan()
  Assert.notNil(admittedPlan, "admission publishes its plan")
  local oldWallpaper = manifest.storage.wallpapers[0].image
  local newWallpaper = manifest.storage.wallpapers[2].image
  local oldImage = assert(renderer._images[oldWallpaper], "admission installs its wallpaper")
  local resources = stateResources(renderer)
  local savedLove = scopeStateLove(graphics)
  local ok, err = pcall(function()
    pendingPaths[newWallpaper] = true
    switchWallpaper(state, 2)
    Assert.equal(state:status().visualView.wallpaperId, 2, "the desired view advances past admission")
    for _ = 1, 3 do
      local ready, failure = renderer:prepare(state:status().visualView)
      Assert.isFalse(ready, "the replacement stays pending")
      Assert.isNil(failure, "the replacement reports no failure")
    end
    local drew, drawFailure = pcall(function()
      state:draw(resources, false)
    end)
    Assert.isTrue(drew, "a pending draw keeps the admitted parent drawable: " .. tostring(drawFailure))
    local drawsBefore = #graphics.draws
    state:draw(resources, false)
    Assert.isTrue(
      drawsStateImageSince(graphics, drawsBefore, oldImage),
      "a pending draw paints the admitted wallpaper, not the desired one"
    )
    Assert.isTrue(state:presentationPlan(false) == admittedPlan, "a pending plan stays the admitted one")
    pendingPaths[newWallpaper] = nil
    admitStateView(renderer, state:status().visualView)
    drawsBefore = #graphics.draws
    state:draw(resources, true)
    local newImage = assert(renderer._images[newWallpaper], "admission installs the new wallpaper")
    Assert.isTrue(drawsStateImageSince(graphics, drawsBefore, newImage), "an admitted draw paints the new wallpaper")
    Assert.isTrue(inner:stats().outstandingLeases > 0, "admission holds its leases")
    state:dispose()
    renderer:dispose()
    Assert.equal(inner:stats().outstandingLeases, 0, "closing returns every visual lease")
  end)
  rawset(_G, "love", savedLove)
  if not ok then
    error(err, 0)
  end
end

function T.pending_picker_draws_the_admitted_parent()
  local mons = monService()
  local options = openOptions(mons, 3, "wide")
  Assert.isTrue(options.bag:add("POTION", 1))
  local pickerStatus = {}
  options.childFactories.heldItemPicker = function()
    return {
      updateFixed = function() end,
      takeIntent = function()
        return nil
      end,
      takeResult = function()
        return nil
      end,
      status = function()
        return pickerStatus
      end,
      dispose = function() end,
    }
  end
  local state = PcStorageState.new(options)
  local pool, inner, _ = stateImageOwner()
  local renderer, graphics, manifest = stateRenderer(pool)
  admitStateView(renderer, state:status().visualView)
  recordAdmittedParent(state)
  local admittedPlan = state:presentationPlan()
  Assert.notNil(admittedPlan, "admission publishes its plan")
  local oldImage = assert(renderer._images[manifest.storage.wallpapers[0].image], "admission installs its wallpaper")
  local resources = stateResources(renderer)
  local savedLove = scopeStateLove(graphics)
  local ok, err = pcall(function()
    state:updateFixed({ { type = "action", action = "giveItem" } })
    Assert.equal(state:status().childKind, "heldItemPicker", "Give Item opens the picker")
    local drew, drawFailure = pcall(function()
      state:draw(resources, false)
    end)
    Assert.isTrue(drew, "a pending picker keeps its draw safe: " .. tostring(drawFailure))
    local drawsBefore = #graphics.draws
    state:draw(resources, false)
    Assert.isTrue(
      drawsStateImageSince(graphics, drawsBefore, oldImage),
      "a pending picker falls back to the admitted parent"
    )
    Assert.isTrue(state:presentationPlan(false) == admittedPlan, "a pending picker keeps the admitted plan")
    local pickerDraws = 0
    pickerStatus = {
      presentation = {
        render = function()
          pickerDraws = pickerDraws + 1
        end,
      },
    }
    state:draw(resources, true)
    Assert.equal(pickerDraws, 1, "a ready picker draws its own surface")
    state:dispose()
    renderer:dispose()
    Assert.equal(inner:stats().outstandingLeases, 0, "closing returns every visual lease")
  end)
  rawset(_G, "love", savedLove)
  if not ok then
    error(err, 0)
  end
end

-- Opening SUMMARY from the action list hands the screen to the Summary
-- leaf: the parent exposes the live child status, the ready draw paints
-- the child's own surface, and the published plan is the child's plan.
function T.ready_summary_draws_the_child_surface_instead_of_the_parent()
  local mons = monService()
  local summaryDraws = 0
  local childPresentation = {
    panes = {},
    frames = {},
    content = {},
    inputKey = "summary",
    render = function()
      summaryDraws = summaryDraws + 1
    end,
  }
  local childStatus =
    { open = true, preparationState = "ready", resources = {}, presentation = childPresentation }
  local options = openOptions(mons, 2, "wide")
  options.childFactories.summary = function()
    return {
      updateFixed = function() end,
      result = function()
        return nil
      end,
      status = function()
        return childStatus
      end,
      dispose = function() end,
    }
  end
  local state = PcStorageState.new(options)
  local pool, inner, _ = stateImageOwner()
  local renderer, graphics, _ = stateRenderer(pool)
  admitStateView(renderer, state:status().visualView)
  recordAdmittedParent(state)
  local admittedPlan = state:presentationPlan()
  Assert.notNil(admittedPlan, "admission publishes its plan")
  local resources = stateResources(renderer)
  local savedLove = scopeStateLove(graphics)
  local ok, err = pcall(function()
    state:updateFixed({ { type = "action", action = "summary" } })
    Assert.equal(state:status().childKind, "summary", "Summary owns the screen while open")
    Assert.isTrue(
      state:status().summaryChildStatus == childStatus,
      "the parent exposes the live Summary leaf"
    )
    local drew, drawFailure = pcall(function()
      state:draw(resources, true)
    end)
    Assert.isTrue(drew, "a ready Summary draws through its own surface: " .. tostring(drawFailure))
    Assert.equal(summaryDraws, 1, "a ready Summary paints the child, not the Storage parent")
    Assert.isTrue(
      state:presentationPlan(true) == childPresentation,
      "a ready Summary publishes the child plan"
    )
    state:dispose()
    renderer:dispose()
    Assert.equal(inner:stats().outstandingLeases, 0, "closing returns every visual lease")
  end)
  rawset(_G, "love", savedLove)
  if not ok then
    error(err, 0)
  end
end

-- A staging Summary keeps the admitted Storage parent on screen: the draw
-- still paints the admitted wallpaper and the published plan stays the
-- admitted one until the leaf stages.
function T.pending_summary_keeps_the_admitted_parent_visible()
  local mons = monService()
  local summaryDraws = 0
  local childPresentation = {
    panes = {},
    frames = {},
    content = {},
    inputKey = "summary",
    render = function()
      summaryDraws = summaryDraws + 1
    end,
  }
  local childStatus =
    { open = true, preparationState = "pending", resources = nil, presentation = childPresentation }
  local options = openOptions(mons, 2, "wide")
  options.childFactories.summary = function()
    return {
      updateFixed = function() end,
      result = function()
        return nil
      end,
      status = function()
        return childStatus
      end,
      dispose = function() end,
    }
  end
  local state = PcStorageState.new(options)
  local pool, inner, _ = stateImageOwner()
  local renderer, graphics, manifest = stateRenderer(pool)
  admitStateView(renderer, state:status().visualView)
  recordAdmittedParent(state)
  local admittedPlan = state:presentationPlan()
  Assert.notNil(admittedPlan, "admission publishes its plan")
  local oldImage = assert(renderer._images[manifest.storage.wallpapers[0].image], "admission installs its wallpaper")
  local resources = stateResources(renderer)
  local savedLove = scopeStateLove(graphics)
  local ok, err = pcall(function()
    state:updateFixed({ { type = "action", action = "summary" } })
    Assert.equal(state:status().childKind, "summary", "Summary owns the screen while open")
    local drew, drawFailure = pcall(function()
      state:draw(resources, true)
    end)
    Assert.isTrue(drew, "a pending Summary keeps its draw safe: " .. tostring(drawFailure))
    local drawsBefore = #graphics.draws
    state:draw(resources, true)
    Assert.isTrue(
      drawsStateImageSince(graphics, drawsBefore, oldImage),
      "a pending Summary falls back to the admitted parent"
    )
    Assert.equal(summaryDraws, 0, "a pending Summary paints no child surface")
    Assert.isTrue(
      state:presentationPlan(true) == admittedPlan,
      "a pending Summary keeps the admitted plan"
    )
    state:dispose()
    renderer:dispose()
    Assert.equal(inner:stats().outstandingLeases, 0, "closing returns every visual lease")
  end)
  rawset(_G, "love", savedLove)
  if not ok then
    error(err, 0)
  end
end

-- The box-name editor follows the same child contract as Summary: the
-- parent exposes the live naming leaf, the ready draw paints the child's
-- own surface, and the published plan is the child's plan.
function T.ready_box_name_draws_the_child_surface_instead_of_the_parent()
  local mons = monService()
  local namingDraws = 0
  local childPresentation = {
    panes = {},
    frames = {},
    content = {},
    inputKey = "naming",
    render = function()
      namingDraws = namingDraws + 1
    end,
  }
  local childStatus = { snapshot = {}, presentation = childPresentation }
  local options = openOptions(mons, 2, "wide")
  options.childFactories.boxName = function()
    return {
      updateFixed = function() end,
      result = function()
        return nil
      end,
      status = function()
        return childStatus
      end,
      dispose = function() end,
    }
  end
  local state = PcStorageState.new(options)
  local pool, inner, _ = stateImageOwner()
  local renderer, graphics, _ = stateRenderer(pool)
  admitStateView(renderer, state:status().visualView)
  recordAdmittedParent(state)
  Assert.notNil(state:presentationPlan(), "admission publishes its plan")
  local resources = stateResources(renderer)
  local savedLove = scopeStateLove(graphics)
  local ok, err = pcall(function()
    state:updateFixed({ { type = "action", action = "boxName" } })
    Assert.equal(state:status().childKind, "boxName", "box naming owns the screen while open")
    Assert.isTrue(
      state:status().boxNameChildStatus == childStatus,
      "the parent exposes the live naming leaf"
    )
    local drew, drawFailure = pcall(function()
      state:draw(resources, true)
    end)
    Assert.isTrue(drew, "a ready naming editor draws through its own surface: " .. tostring(drawFailure))
    Assert.equal(namingDraws, 1, "a ready naming editor paints the child, not the Storage parent")
    Assert.isTrue(
      state:presentationPlan(true) == childPresentation,
      "a ready naming editor publishes the child plan"
    )
    state:dispose()
    renderer:dispose()
    Assert.equal(inner:stats().outstandingLeases, 0, "closing returns every visual lease")
  end)
  rawset(_G, "love", savedLove)
  if not ok then
    error(err, 0)
  end
end

-- The box-name leaf publishes the snapshot its plan draws: without a
-- status the Storage parent can neither prepare nor present the editor.
function T.box_naming_publishes_its_snapshot_with_a_drawable_plan()
  local naming = BoxNamingState.new({
    charmap = CatalogFixture.CHARMAP,
    measureDisplay = function()
      return measurement("wide")
    end,
    effect = function() end,
  })
  naming:open({ currentText = "BOX 1", maxLength = 8 })
  local status = naming:status()
  Assert.notNil(status, "an open box-name editor publishes its status")
  Assert.notNil(status.snapshot, "the naming leaf publishes the snapshot its plan draws")
  Assert.notNil(status.presentation, "the naming leaf publishes its resolved plan")
  Assert.equal(status.presentation.inputKey, "naming", "the naming plan carries the naming role")
  naming:dispose()
end

function T.failed_replacement_surfaces_its_cause_and_keeps_the_admitted_parent()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  local pool, inner, _ = stateImageOwner()
  local renderer, graphics, manifest = stateRenderer(pool)
  admitStateView(renderer, state:status().visualView)
  recordAdmittedParent(state)
  local oldImage = assert(renderer._images[manifest.storage.wallpapers[0].image], "admission installs its wallpaper")
  local missing = manifest.storage.wallpapers[2].image
  inner:failAfterUploads(inner.uploads, "injected wallpaper failure")
  local resources = stateResources(renderer)
  local savedLove = scopeStateLove(graphics)
  local ok, err = pcall(function()
    switchWallpaper(state, 2)
    local ready, failure = renderer:prepare(state:status().visualView)
    Assert.isFalse(ready, "a failed wallpaper never reports ready")
    Assert.isTrue(
      type(failure) == "string" and failure:find(missing, 1, true) ~= nil,
      "the failure names its missing visual"
    )
    inner:clearFailure()
    local drew, drawFailure = pcall(function()
      state:draw(resources, false)
    end)
    Assert.isTrue(drew, "a failed replacement keeps its draw safe: " .. tostring(drawFailure))
    local drawsBefore = #graphics.draws
    state:draw(resources, false)
    Assert.isTrue(
      drawsStateImageSince(graphics, drawsBefore, oldImage),
      "a failed replacement keeps painting the admitted wallpaper"
    )
    admitStateView(renderer, state:status().visualView)
    drawsBefore = #graphics.draws
    state:draw(resources, true)
    local newImage = assert(renderer._images[missing], "recovery installs the new wallpaper")
    Assert.isTrue(drawsStateImageSince(graphics, drawsBefore, newImage), "recovery paints the new wallpaper")
    state:dispose()
    renderer:dispose()
    Assert.equal(inner:stats().outstandingLeases, 0, "closing returns every visual lease")
  end)
  rawset(_G, "love", savedLove)
  if not ok then
    error(err, 0)
  end
end

function T.superseded_replacement_keeps_the_admitted_parent_until_the_last_view_admits()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  local pool, inner, pendingPaths = stateImageOwner()
  local renderer, graphics, manifest = stateRenderer(pool)
  admitStateView(renderer, state:status().visualView)
  recordAdmittedParent(state)
  local admittedPlan = state:presentationPlan()
  local oldImage = assert(renderer._images[manifest.storage.wallpapers[0].image], "admission installs its wallpaper")
  local uploadsAfterFirst = inner.uploads
  local resources = stateResources(renderer)
  local savedLove = scopeStateLove(graphics)
  local ok, err = pcall(function()
    pendingPaths[manifest.storage.wallpapers[1].image] = true
    pendingPaths[manifest.storage.wallpapers[2].image] = true
    switchWallpaper(state, 1)
    local ready, failure = renderer:prepare(state:status().visualView)
    Assert.isFalse(ready, "the first replacement stays pending")
    Assert.isNil(failure, "the first replacement reports no failure")
    switchWallpaper(state, 2)
    for _ = 1, 3 do
      ready, failure = renderer:prepare(state:status().visualView)
      Assert.isFalse(ready, "the superseding replacement stays pending")
      Assert.isNil(failure, "the superseding replacement reports no failure")
    end
    Assert.equal(inner.uploads, uploadsAfterFirst, "superseded staging uploads no pixels")
    local drew, drawFailure = pcall(function()
      state:draw(resources, false)
    end)
    Assert.isTrue(drew, "a superseded draw keeps the admitted parent drawable: " .. tostring(drawFailure))
    local drawsBefore = #graphics.draws
    state:draw(resources, false)
    Assert.isTrue(
      drawsStateImageSince(graphics, drawsBefore, oldImage),
      "a superseded draw paints the admitted wallpaper"
    )
    Assert.isTrue(state:presentationPlan(false) == admittedPlan, "a superseded plan stays the admitted one")
    pendingPaths[manifest.storage.wallpapers[2].image] = nil
    admitStateView(renderer, state:status().visualView)
    Assert.equal(inner.uploads, uploadsAfterFirst + 1, "only the last wallpaper uploads")
    drawsBefore = #graphics.draws
    state:draw(resources, true)
    local newImage =
      assert(renderer._images[manifest.storage.wallpapers[2].image], "admission installs the last wallpaper")
    Assert.isTrue(drawsStateImageSince(graphics, drawsBefore, newImage), "an admitted draw paints the last wallpaper")
    state:dispose()
    renderer:dispose()
    Assert.equal(inner:stats().outstandingLeases, 0, "closing returns every visual lease")
  end)
  rawset(_G, "love", savedLove)
  if not ok then
    error(err, 0)
  end
end

function T.admitted_view_in_status_is_transient_and_read_only()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  Assert.isNil(state:status().admittedParentView, "no view is admitted before first presentation")
  local pool, inner, _ = stateImageOwner()
  local renderer, _, _ = stateRenderer(pool)
  admitStateView(renderer, state:status().visualView)
  recordAdmittedParent(state)
  local admitted = state:status().admittedParentView
  Assert.notNil(admitted, "admission exposes its parent view")
  Assert.isTrue(admitted == state:status().visualView, "the first admission matches the presented view")
  switchWallpaper(state, 2)
  local advanced = state:status()
  Assert.equal(advanced.visualView.wallpaperId, 2, "the desired view advances past admission")
  Assert.notNil(advanced.admittedParentView, "the admitted parent survives desired advances")
  Assert.equal(advanced.admittedParentView.wallpaperId, 0, "the admitted parent stays behind the desired view")
  advanced.admittedParentView = nil
  Assert.notNil(state:status().admittedParentView, "the admitted reference survives caller mutation")
  state:dispose()
  renderer:dispose()
  Assert.equal(inner:stats().outstandingLeases, 0, "closing returns every visual lease")
end

function T.retained_parent_plan_reflows_to_the_current_display_without_moving_input()
  local mons = monService()
  local options = openOptions(mons, 1, "wide")
  local current = measurement("wide")
  options.measureDisplay = function()
    return current
  end
  local state = PcStorageState.new(options)
  local StorageInterface = require("game.hgss.src.pc.StorageInterface")
  local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
  local function referencePlan(view, measurement)
    local session = ApplicationPresentation.new(StorageInterface.defaults(options.manifest))
    local plan = session:resolve(measurement, view)
    session:dispose()
    return plan
  end
  local function assertFollowsCurrentTopology(plan, view, measurement, what)
    local expected = referencePlan(view, measurement)
    Assert.equal(#plan.panes, #expected.panes, what .. " keeps the current pane count")
    Assert.equal(#plan.frames, #expected.frames, what .. " keeps the current frame count")
    Assert.equal(plan.inputKey, expected.inputKey, what .. " keeps the current input key")
    for index, pane in ipairs(plan.panes) do
      local other = expected.panes[index]
      Assert.equal(pane.id, other.id, what .. " keeps the current pane order")
      Assert.equal(pane.interactive, other.interactive, what .. " keeps pane interaction")
      local frame, otherFrame = pane.placement.frame, other.placement.frame
      Assert.deepEqual(
        { frame.x, frame.y, frame.width, frame.height },
        { otherFrame.x, otherFrame.y, otherFrame.width, otherFrame.height },
        what .. " follows the current pane placement"
      )
    end
  end

  state:status()
  recordAdmittedParent(state)
  local admittedView = assert(state:status().admittedParentView, "the first admission records its parent view")
  local widePlan = assert(state:presentationPlan(false), "admission publishes its parent plan")

  -- Desired state advances while the parent lags: the live snapshot moves
  -- on, the admitted pair stays behind.
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 6 }, "down moves one grid row")
  Assert.isTrue(state:status().admittedParentView == admittedView, "desired advances keep the admitted view")

  -- A tall display reflows the retained parent geometry without touching
  -- the live input session or its content.
  current = measurement("tall")
  local advanced = state:status()
  Assert.isTrue(advanced.admittedParentView == admittedView, "the resize keeps the admitted semantic view by identity")
  Assert.deepEqual(advanced.focus, { domain = "box", slot = 6 }, "the resize keeps live focus")
  local tallPlan = assert(state:presentationPlan(false), "the resize keeps a parent plan")
  Assert.isTrue(tallPlan ~= widePlan, "the resize replaces the stale parent plan")
  assertFollowsCurrentTopology(tallPlan, admittedView, current, "the reflowed parent")
  Assert.isTrue(tallPlan ~= state._session:plan(), "the parent plan stays separate from the live input plan")
  local steady = state:status()
  Assert.isTrue(state:presentationPlan(false) == tallPlan, "a steady tall signature keeps the identical parent plan")
  Assert.isTrue(steady.visualView ~= admittedView, "the live snapshot stays ahead of admission")

  -- A held press keeps its existing cancellation rule: the stale release
  -- is dropped and never activates another target.
  local held = assert(planTarget(state, "box:0:2"))
  local x, y = hostPointForRect(state, held.hitRect)
  state:updateFixed({ { type = "pointer_down", pointerId = "held-press", x = x, y = y } })
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 2 })
  current = measurement("wide")
  state:status()
  local wideAgain = assert(state:presentationPlan(false), "the return keeps a parent plan")
  assertFollowsCurrentTopology(wideAgain, admittedView, current, "the returned parent")
  state:updateFixed({ { type = "pointer_up", pointerId = "held-press", x = x, y = y } })
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 2 }, "the stale release activates nothing")

  -- Fresh presses in the current topology still map through the live
  -- session to the correct target.
  local fresh = assert(planTarget(state, "box:0:5"))
  local fx, fy = hostPointForRect(state, fresh.hitRect)
  state:updateFixed({
    { type = "pointer_down", pointerId = "fresh-press", x = fx, y = fy },
    { type = "pointer_up", pointerId = "fresh-press", x = fx, y = fy },
  })
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 5 })

  -- Admitting the current view cuts over, and the next pending
  -- replacement falls back to the newly admitted pair, not the older one.
  recordAdmittedParent(state)
  local cutoverView = assert(state:status().admittedParentView, "the cutover records its view")
  Assert.isTrue(cutoverView ~= admittedView, "the cutover advances past the older parent")
  Assert.isTrue(state:presentationPlan(false) == state._session:plan(), "the cutover serves the current live plan")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  current = measurement("tall")
  state:status()
  Assert.isTrue(state:status().admittedParentView == cutoverView, "the next stall keeps the newly admitted view")
  assertFollowsCurrentTopology(
    assert(state:presentationPlan(false), "the next stall keeps a parent plan"),
    cutoverView,
    current,
    "the next fallback"
  )
  state:dispose()
  state:dispose()
  Assert.isFalse(state:isActive(), "disposal closes the screen exactly once")
end

function T.unavailable_display_hides_the_retained_parent_without_changing_content()
  local mons = monService()
  local options = openOptions(mons, 3, "wide")
  Assert.isTrue(options.bag:add("POTION", 1))
  options.childFactories.heldItemPicker = function()
    return {
      updateFixed = function() end,
      takeIntent = function()
        return nil
      end,
      takeResult = function()
        return nil
      end,
      status = function()
        return {}
      end,
      dispose = function() end,
    }
  end
  local current = measurement("wide")
  options.measureDisplay = function()
    return current
  end
  local state = PcStorageState.new(options)
  local pool, inner, _ = stateImageOwner()
  local renderer, graphics, manifest = stateRenderer(pool)
  admitStateView(renderer, state:status().visualView)
  recordAdmittedParent(state)
  local admittedView = assert(state:status().admittedParentView, "the first admission records its parent view")
  local oldImage = assert(renderer._images[manifest.storage.wallpapers[0].image], "admission installs its wallpaper")
  local resources = stateResources(renderer)
  local savedLove = scopeStateLove(graphics)
  local ok, err = pcall(function()
    state:updateFixed({ { type = "action", action = "giveItem" } })
    Assert.equal(state:status().childKind, "heldItemPicker", "Give Item opens the picker")
    recordAdmittedParent(state)
    Assert.isTrue(
      state:status().admittedParentView == admittedView,
      "a pending picker never overwrites the admitted parent"
    )

    -- A display with no drawable Storage placement publishes the inactive
    -- plan instead of reusing the old wide rectangles.
    current = {
      width = 256,
      height = 192,
      topology = ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 256, height = 192 },
        role = "world",
        touch = true,
        occupiedRegions = { { x = 0, y = 0, width = 256, height = 192 } },
      }),
      pixelRatio = 1,
      signature = "pc-storage-test:blocked",
    }
    local blocked = state:status()
    Assert.equal(blocked.childKind, "heldItemPicker", "the blocked display keeps the pending picker")
    Assert.isTrue(blocked.admittedParentView == admittedView, "the blocked display keeps the admitted semantic view")
    local inactive = assert(state:presentationPlan(false), "the blocked display keeps a parent plan")
    Assert.equal(#inactive.panes, 0, "an unavailable display publishes no panes")
    Assert.equal(#inactive.frames, 0, "an unavailable display publishes no outer frames")
    Assert.equal(inactive.inputKey, "pc-storage-inactive", "an unavailable display publishes the inactive plan")
    local drawsBefore = #graphics.draws
    state:draw(resources, false)
    Assert.equal(#graphics.draws, drawsBefore, "blocked frames paint no out-of-host panes")

    -- A supported topology brings the same admitted view back under new
    -- placements; the transient picker never draws as the parent.
    current = measurement("tall")
    local restored = state:status()
    Assert.isTrue(restored.admittedParentView == admittedView, "the restore keeps the admitted semantic view")
    local tallPlan = assert(state:presentationPlan(false), "the restore publishes a parent plan")
    Assert.isTrue(#tallPlan.panes > 0, "the restored display places the admitted panes again")
    drawsBefore = #graphics.draws
    state:draw(resources, false)
    Assert.isTrue(
      drawsStateImageSince(graphics, drawsBefore, oldImage),
      "restored frames paint the admitted wallpaper again"
    )
    state:dispose()
    renderer:dispose()
    Assert.equal(inner:stats().outstandingLeases, 0, "closing returns every visual lease")
  end)
  rawset(_G, "love", savedLove)
  if not ok then
    error(err, 0)
  end
end

function T.rejected_parent_reflow_keeps_the_last_valid_plan_and_recovers()
  local mons = monService()
  local manifest = PcPresentationFixture.manifest()
  local options = openOptions(mons, 1, "wide")
  options.manifest = manifest
  local StorageInterface = require("game.hgss.src.pc.StorageInterface")
  local base = StorageInterface.defaults(manifest)
  local gate = { throwFor = nil, tamperToken = false }
  options.overrides = {}
  for _, case in ipairs({ "dualDisplay", "nativeLike", "wide", "tall" }) do
    local baseline = base[case]
    options.overrides[case] = function(context, view)
      if gate.throwFor ~= nil and view == gate.throwFor then
        error("admitted reflow rejected", 0)
      end
      local plan = baseline(context, view)
      if gate.tamperToken == "drop" then
        plan.content.menuPlan = nil
      elseif gate.tamperToken then
        plan.content.menuPlan = "bogus-token"
      end
      return plan
    end
  end
  local current = measurement("wide")
  options.measureDisplay = function()
    return current
  end
  local state = PcStorageState.new(options)
  state:status()
  recordAdmittedParent(state)
  local admittedView = assert(state:status().admittedParentView, "the first admission records its parent view")
  local widePlan = assert(state:presentationPlan(false), "admission publishes its parent plan")

  -- Desired state advances so only the retained parent hits the rejected
  -- override; the live session keeps resolving normally.
  state:updateFixed({ { type = "navigate", direction = "down" } })
  local livePlan = state._session:plan()
  local liveToken = assert(livePlan.content.menuPlan, "the live session carries its resting token")
  gate.throwFor = admittedView
  current = measurement("tall")
  local published, failure = pcall(function()
    return state:status()
  end)
  Assert.isFalse(published, "a rejected parent reflow propagates instead of publishing")
  Assert.isTrue(
    tostring(failure):find("admitted reflow rejected", 1, true) ~= nil,
    "the failure carries the reflow cause"
  )
  Assert.isTrue(state:presentationPlan(false) == widePlan, "the failed reflow keeps the last valid plan")
  Assert.equal(state._session:plan(), livePlan, "the rejected fallback never advances the live plan")
  Assert.equal(state._session:plan().content.menuPlan, liveToken, "the live resting token survives the rejection")
  gate.throwFor = nil
  local recovered = state:status()
  Assert.isTrue(recovered.admittedParentView == admittedView, "the failed reflow never replaces the admitted view")
  Assert.isTrue(state:presentationPlan(false) ~= widePlan, "recovery replaces the stale parent plan")
  local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
  local session = ApplicationPresentation.new(StorageInterface.defaults(manifest))
  local expected = session:resolve(current, admittedView)
  session:dispose()
  local plan = assert(state:presentationPlan(false), "recovery publishes a parent plan")
  Assert.equal(#plan.panes, #expected.panes, "recovery keeps the current pane count")
  Assert.equal(plan.inputKey, expected.inputKey, "recovery keeps the current input key")
  local recoveredPlan = assert(state:presentationPlan(false))
  local recoveredLive = state._session:plan()
  -- A candidate whose menu token is not the view's exact resting
  -- token is rejected whole: neither the live plan nor the retained
  -- parent advances, and the next valid candidate recovers both.
  gate.tamperToken = true
  current = measurement("wide")
  local tamperedPublished, tamperFailure = pcall(function()
    return state:status()
  end)
  Assert.isFalse(tamperedPublished, "a mismatched menu token rejects instead of publishing")
  Assert.equal(state._session:plan(), recoveredLive, "the tampered candidate never advances the live plan")
  Assert.equal(state:presentationPlan(false), recoveredPlan, "the tampered candidate keeps the retained parent")
  gate.tamperToken = false
  state:status()
  Assert.isTrue(state._session:plan().content.menuPlan ~= nil, "recovery republishes a genuine resting token")
  -- A pane-bearing candidate that drops its token entirely is
  -- rejected the same way: only an inactive no-pane candidate may
  -- carry none.
  local genuineLive = state._session:plan()
  local genuineParent = state:presentationPlan(false)
  gate.tamperToken = "drop"
  current = measurement("tall")
  local droppedPublished, dropFailure = pcall(function()
    return state:status()
  end)
  Assert.isFalse(droppedPublished, "an active candidate without its resting token rejects instead of publishing")
  Assert.isTrue(
    tostring(dropFailure):find("exact resting menu plan", 1, true) ~= nil,
    "the failure names the missing resting token"
  )
  Assert.equal(state._session:plan(), genuineLive, "the tokenless candidate never advances the live plan")
  Assert.equal(state:presentationPlan(false), genuineParent, "the tokenless candidate keeps the retained parent")
  gate.tamperToken = false
  state:status()
  Assert.isTrue(state._session:plan().content.menuPlan ~= nil, "recovery republishes a genuine resting token")
  state:dispose()
  state:dispose()
end

function T.deposit_selector_reports_where_and_commits_to_the_first_empty_slot()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x99aabbcc, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
  local blocker = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE" }))
  assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = blocker } } })).publish()
  local deposited = mons:partyMon(1)
  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  state:updateFixed({ { type = "storage_target", target = { kind = "party", slot = 1 } } })
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().phase, "carry", "choosing DEPOSIT opens the target-box selector")
  local asking = state:_view().message
  Assert.equal(asking.id, 19, "the selector asks where to deposit")
  Assert.equal(asking.window, "W39")
  -- Focusing the occupied slot is harmless: the commit lands in the first
  -- empty slot instead of the focused occupied slot.
  state:updateFixed({ { type = "storage_target", target = { kind = "box", slot = 0 } } })
  state:updateFixed({ { type = "confirm" } })
  Assert.isNil(state:status().carry, "the selector closes once the deposit commits")
  Assert.equal(mons:boxMon(0, 0).personality, blocker.personality, "the occupied slot keeps its mon")
  local firstEmpty = assert(mons:boxMon(0, 1), "the deposit lands in the first empty slot")
  Assert.equal(firstEmpty.personality, deposited.personality)
  Assert.equal(mons:partyCount(), 1)
  state:dispose()
end

function T.full_deposit_target_reports_full_and_keeps_the_selector_open()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0xddeeff11, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
  local updates = {}
  for slot = 0, 29 do
    updates[#updates + 1] =
      { box = 0, slot = slot, mon = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" })) }
  end
  assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = updates })).publish()
  local deposited = mons:partyMon(1)
  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  state:updateFixed({ { type = "storage_target", target = { kind = "party", slot = 1 } } })
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:_view().message.id, 19, "the selector opens even when the active box is full")
  state:updateFixed({ { type = "confirm" } })
  local full = state:_view().message
  Assert.equal(full.id, 13, "confirming a full box reports that the box is full")
  Assert.notNil(state:status().carry, "a full box keeps the selector open")
  Assert.equal(mons:partyCount(), 2, "a full box never takes party custody")
  state:updateFixed({ { type = "navigate", direction = "up" } })
  state:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(state:_view().message.id, 19, "leaving the full box returns to the deposit prompt")
  state:updateFixed({ { type = "confirm" } })
  Assert.isNil(state:status().carry, "the next box accepts the deposit")
  Assert.equal(assert(mons:boxMon(1, 0)).personality, deposited.personality)
  Assert.equal(mons:partyCount(), 1)
  state:dispose()
end

function T.release_followups_show_bye_bye_and_worried_once_each()
  local mons = releaseService()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  local nickname = Mon.displayName(mons:partyMon(0), mons:catalog())
  state:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
  settleReleaseScan(state)
  local released = state:_view().message
  Assert.equal(released.id, 3, "the shrink ends with the released line while the mon is still held")
  Assert.equal(mons:partyCount(), 2, "the released line precedes removal")
  state:updateFixed({ { type = "navigate", direction = "up" } })
  local bye = state:_view().message
  Assert.equal(bye.id, 4, "acknowledging the released line shows the bye-bye line once")
  Assert.equal(bye.subject, nickname, "the bye-bye line retains the released nickname")
  Assert.equal(bye.window, "W37")
  Assert.equal(mons:partyCount(), 2, "the mon leaves only after the bye-bye acknowledgement")
  state:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(state:status().releaseCheck.outcome, "removed")
  Assert.equal(mons:partyCount(), 1, "the bye-bye acknowledgement removes the mon")
  Assert.isNil(state:_view().message, "the removal closes the message line")
  state:dispose()

  local protected = releaseService("surf")
  protected:setMove(0, 1, "TACKLE")
  protected:setMove(0, 0, "FLY")
  protected:setMove(0, 1, "SURF")
  local returned = PcStorageState.new(openOptions(protected, 2, "wide"))
  returned:updateFixed({ { type = "release", address = { kind = "party", slot = 0 } } })
  settleReleaseScan(returned)
  local cameBack = returned:_view().message
  Assert.equal(cameBack.id, 32, "a protected move grows the mon back before the came-back line")
  returned:updateFixed({ { type = "navigate", direction = "up" } })
  local worried = returned:_view().message
  Assert.equal(worried.id, 33, "acknowledging a return shows the worried line once")
  Assert.equal(worried.window, "W37")
  Assert.equal(protected:partyCount(), 2, "a return never removes the mon")
  returned:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.isNil(returned:_view().message, "a second input dismisses the worried line")
  Assert.equal(returned:status().releaseCheck.outcome, "returned")
  returned:dispose()
end

-- PCBox_State_GiveItemFromBag has no replacement question: the pick
-- installs at once and prints the held line, waiting on one press.
function T.give_item_pick_installs_and_prints_the_held_line()
  local mons = monService()
  local options = openOptions(mons, 3, "wide")
  local bag = options.bag
  Assert.isTrue(bag:add("POTION", 1))
  Assert.isTrue(bag:add("SITRUS_BERRY", 1))
  setPartyHeldItem(mons, "POTION")
  options.childFactories.heldItemPicker = heldItemPicker("SITRUS_BERRY")
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "party" } })
  state:updateFixed({ { type = "action", action = "giveItem" } })
  state:updateFixed({})
  Assert.equal(mons:partyMon(0).heldItem, "SITRUS_BERRY", "the pick installs with no question")
  local held = state:_view().message
  Assert.equal(held.id, 16, "giving prints ... is now being held.")
  Assert.equal(held.window, "W37")
  Assert.isNil(held.yesNo, "the held line is a result, not a question")
  Assert.equal(held.subject, bag:catalog():item("SITRUS_BERRY").name)
  state:dispose()
end

function T.storage_cues_follow_the_retail_situations()
  local function recordingOptions(mons, mode)
    local cues = {}
    local options = openOptions(mons, mode, "wide")
    options.audio = {
      play = function(name)
        cues[#cues + 1] = name
      end,
    }
    return options, cues
  end
  local function played(cues, name)
    for _, cue in ipairs(cues) do
      if cue == name then
        return true
      end
    end
    return false
  end

  do
    local mons = monService()
    local options, cues = recordingOptions(mons, 0)
    local booted = PcStorageState.new(options)
    booted:updateFixed({})
    booted:updateFixed({})
    Assert.equal(#cues, 1, "the login cue plays once on boot, not per tick")
    Assert.equal(cues[1], "SEQ_SE_DP_PC_LOGIN")
    booted:dispose()
  end

  do
    local mons = monService()
    local boxed = mons:partyMon(0)
    assert(mons:preparePcChanges({
      partyRevision = mons:partyRevision(),
      boxRevision = mons:boxRevision(),
    }, { boxUpdates = { { box = 0, slot = 3, mon = boxed } } })).publish()
    local options, cues = recordingOptions(mons, 1)
    local state = PcStorageState.new(options)
    state:updateFixed({})
    local booted = #cues
    state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 3 } } })
    state:updateFixed({ { type = "confirm" } })
    Assert.isTrue(played(cues, "SEQ_SE_DP_DECIDE"), "pressing A on an occupied mon plays the decide cue")
    Assert.isFalse(played(cues, "SEQ_SE_DP_BOX02"), "opening the list with A plays no pickup cue")
    state:updateFixed({ { type = "confirm" } })
    Assert.isTrue(played(cues, "SEQ_SE_DP_DECIDE"), "choosing a menu action plays the decide cue")
    state:updateFixed({ { type = "navigate", direction = "down" } })
    Assert.isTrue(played(cues, "SEQ_SE_DP_SELECT"), "cursor movement plays the select cue")
    state:updateFixed({ { type = "cancel" } })
    Assert.isTrue(state:status().carry == nil, "cancel puts the picked-up mon back")
    state:dispose()
    Assert.isTrue(booted >= 1, "the boot cue played before the interaction cues")
  end

  do
    -- Depositing the last usable mon refuses with the error cue.
    local mons = monService()
    local options, cues = recordingOptions(mons, 0)
    local state = PcStorageState.new(options)
    state:updateFixed({})
    state:updateFixed({ { type = "confirm" } })
    state:updateFixed({ { type = "confirm" } })
    Assert.equal(state:_view().message.id, 6)
    Assert.isTrue(played(cues, "SEQ_SE_DP_BOX03"), "a refused deposit plays the error cue")
    state:dispose()
  end

  do
    -- A successful drop applies with the drop cue.
    local mons = monService()
    local factory = CatalogFixture.makeFactory(0x44556677, mons:catalog())
    Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))))
    local boxed = mons:partyMon(1)
    assert(mons:preparePcChanges({
      partyRevision = mons:partyRevision(),
      boxRevision = mons:boxRevision(),
    }, { boxUpdates = { { box = 0, slot = 1, mon = boxed } } })).publish()
    local options, cues = recordingOptions(mons, 2)
    local state = PcStorageState.new(options)
    state:updateFixed({})
    state:updateFixed({ { type = "party" } })
    state:updateFixed({ { type = "action", action = "move" } })
    state:updateFixed({
      { type = "storage_target", target = { kind = "box", box = 0, slot = 2 } },
      { type = "confirm" },
    })
    Assert.isTrue(played(cues, "SEQ_SE_DP_BOX01"), "applying a move plays the drop cue")
    Assert.isNil(state:status().carry)
    state:dispose()
  end
end

function T.controller_focus_follows_the_source_grid_through_title_and_bottom_controls()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  local function node()
    return state:status().visualView.cursor.node
  end
  Assert.equal(node(), 0, "Move starts on the first box slot")
  state:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(node(), 30, "the first box row rises to the box title")
  state:updateFixed({ { type = "confirm" } })
  Assert.isNil(state:status().menu.address, "the title plate opens the Wallpaper / Name pair")
  Assert.equal(node(), 0, "the title menu starts on the active box thumbnail")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(node(), 8, "the thumbnail drops to the Change Box plate")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(node(), 9, "the plate drops to Wallpaper")
  state:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(node(), 8, "Wallpaper rises to the Change Box plate")
  state:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(node(), 0, "the plate rises to the thumbnail row")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  state:updateFixed({ { type = "navigate", direction = "down" } })
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(node(), 10, "the list walks to Name")
  state:updateFixed({ { type = "cancel" } })
  Assert.equal(node(), 30, "closing the title menu returns to the title plate")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(node(), 0, "the title drops back to the column the player left")
  for _ = 1, 3 do
    state:updateFixed({ { type = "navigate", direction = "right" } })
  end
  for _ = 1, 4 do
    state:updateFixed({ { type = "navigate", direction = "down" } })
  end
  Assert.equal(node(), 27, "the grid walks to the last row's fourth column")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(node(), 33, "the last box row drops to PARTY")
  Assert.equal(state:status().visualView.cursor.pose, "browse", "bottom buttons use the open hand")
  state:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(node(), 34, "PARTY steps to the Move tab")
  state:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(node(), 35, "the tab steps to RETURN")
  state:updateFixed({ { type = "confirm" } })
  Assert.notNil(state:status().visualView.message, "RETURN asks to leave")
  state:updateFixed({ { type = "cancel" } })
  state:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(node(), 24, "up from RETURN uses the source link to the last box row")
  state:dispose()
end

function T.box_tray_pages_selects_and_switches_the_active_box()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "box_tab" } })
  local tray = assert(state:_view().boxTray, "the MOVE tab opens the box tray")
  Assert.equal(tray.mode, "box", "the tray runs in its Move/Item mode")
  Assert.equal(tray.trayBox, 0, "the tray starts on the active box")
  state:updateFixed({ { type = "box_tray_select", column = 3 } })
  tray = assert(state:_view().boxTray)
  Assert.equal(tray.trayBox, 3, "a thumbnail selects its box")
  Assert.isTrue(tray.changeBox, "a different box offers the Change Box plate")
  state:updateFixed({ { type = "box_tray_change" } })
  Assert.equal(state:status().activeBox, 3, "the Change Box plate switches the active box")
  tray = assert(state:_view().boxTray)
  Assert.isFalse(tray.changeBox, "the plate retires once the box matches")
  state:updateFixed({ { type = "box_tray_page", delta = 1 } })
  tray = assert(state:_view().boxTray)
  Assert.equal(tray.page, 6, "the next arrow pages by six boxes")
  Assert.equal(tray.trayBox, 9, "paging keeps the selected column")
  state:updateFixed({ { type = "box_tray_cancel" } })
  Assert.isNil(state:_view().boxTray, "EXIT closes the tray")
  state:dispose()
end

function T.box_tray_closure_restores_box_input_and_modal_owns_deposit_input()
  local mons = monService()
  Assert.isTrue(
    mons:addMon(
      CatalogFixture.makeFactory(0x99887766, mons:catalog())
        :createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
    )
  )
  local party = { mons:partyMon(0), mons:partyMon(1) }
  assert(mons:preparePcChanges({ partyRevision = mons:partyRevision(), boxRevision = mons:boxRevision() }, {
    boxUpdates = { { box = 0, slot = 0, mon = party[1] }, { box = 0, slot = 1, mon = party[2] } },
  })).publish()
  local move = PcStorageState.new(openOptions(mons, 2, "wide"))
  move:updateFixed({ { type = "box_tab" } })
  move:updateFixed({ { type = "box_tray_cancel" } })
  local plan = move._session:plan()
  Assert.equal(move:_view().tray, "closed")
  Assert.equal(move:_view().cursor.layout, "move")
  Assert.equal(touchableCount(move, "box:"), 30)
  move:dispose()

  local depositMons = monService()
  Assert.isTrue(
    depositMons:addMon(
      CatalogFixture.makeFactory(0x88776655, depositMons:catalog())
        :createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
    )
  )
  local deposit = PcStorageState.new(openOptions(depositMons, 0, "wide"))
  deposit:updateFixed({ { type = "confirm" } })
  deposit:updateFixed({ { type = "confirm" } })
  plan = deposit._session:plan()
  Assert.equal(touchableCount(deposit, "party:"), 0, "the deposit selector exclusively owns pointer input")
  Assert.isNil(MenuSurface.hitTest(plan.content.menuPlan, 32, 106), "the party underlay admits no press beneath the selector")
  deposit:dispose()
end

function T.held_move_touch_on_occupied_destination_drops_the_held_source()
  local mons = monService()
  Assert.isTrue(
    mons:addMon(
      CatalogFixture.makeFactory(0x99887766, mons:catalog())
        :createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
    )
  )
  local first, second = mons:partyMon(0), mons:partyMon(1)
  local initial = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = first }, { box = 0, slot = 1, mon = second } } }))
  initial.publish()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } } })
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "confirm" } })
  Assert.isTrue(state:status().carry.holding, "MOVE holds the selected source before pointer input")
  local plan = state._session:plan()
  local hit = assert(planTarget(state, "box:0:1"))
  local touch = plan.mapInput(
    { type = "pointer_down", pointerId = "destination", x = hit.hitRect.x + 1, y = hit.hitRect.y + 1 },
    state:_view(),
    plan
  )
  local destX, destY = hostPointForRect(state, hit.hitRect)
  state:updateFixed({
    touch,
    { type = "pointer_up", pointerId = "destination", x = destX, y = destY },
  })
  Assert.equal(mons:boxMon(0, 1).personality, first.personality, "the held source is dropped onto the occupied target")
  Assert.equal(mons:boxMon(0, 0).personality, second.personality, "the occupied target swaps into the source")
  Assert.equal(state:status().phase, "browse", "the held move resolves instead of starting another drag")
  state:dispose()
end

function T.held_move_pointer_drops_on_empty_slots_and_box_thumbnails()
  local mons = monService()
  local source = CatalogFixture.makeFactory(0x44556677, mons:catalog())
    :createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  assert(mons:preparePcChanges({ partyRevision = mons:partyRevision(), boxRevision = mons:boxRevision() }, {
    boxUpdates = { { box = 0, slot = 0, mon = source } },
  })).publish()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  local plan = state._session:plan()
  local empty = assert(planTarget(state, "box:0:2")).hitRect
  local mapped = assert(
    plan.mapInput({ type = "pointer_down", pointerId = "empty", x = empty.x + 1, y = empty.y + 1 }, state:_view(), plan)
  )
  state:updateFixed({ mapped, { type = "pointer_up", pointerId = "empty", x = empty.x + 1, y = empty.y + 1 } })
  Assert.equal(mons:boxMon(0, 2).personality, source.personality, "touching an empty slot commits the held mon")
  Assert.isNil(mons:boxMon(0, 0), "the source cell empties after the drop")

  -- The button-origin drop closed the tray, so the mon is picked back up
  -- through its MOVE row before the thumbnail touch drops it onward.
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 2 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  Assert.notNil(state:status().carry, "the MOVE row picks the dropped mon back up")
  plan = state._session:plan()
  local thumbnail = assert(planTarget(state, "tray_box:1")).hitRect
  mapped = assert(
    plan.mapInput(
      { type = "pointer_down", pointerId = "thumbnail", x = thumbnail.x + 1, y = thumbnail.y + 1 },
      state:_view(),
      plan
    )
  )
  state:updateFixed({
    mapped,
    { type = "pointer_up", pointerId = "thumbnail", x = thumbnail.x + 1, y = thumbnail.y + 1 },
  })
  Assert.equal(
    mons:boxMon(1, 0).personality,
    source.personality,
    "touching another box thumbnail drops into its first empty slot"
  )
  Assert.isNil(mons:boxMon(0, 2), "the thumbnail drop empties the original slot")
  state:dispose()
end

function T.item_menu_pointer_touch_starts_a_drag_from_the_touched_mon()
  local mons = monService()
  local item = CatalogFixture.makeFactory(0x66554433, mons:catalog())
    :createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  item.heldItem = "POTION"
  local other = CatalogFixture.makeFactory(0x77665544, mons:catalog())
    :createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  other.heldItem = "SITRUS_BERRY"
  assert(mons:preparePcChanges({ partyRevision = mons:partyRevision(), boxRevision = mons:boxRevision() }, {
    boxUpdates = { { box = 0, slot = 0, mon = item }, { box = 0, slot = 1, mon = other } },
  })).publish()
  local state = PcStorageState.new(openOptions(mons, 3, "wide"))
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } }, { type = "confirm" } })
  local plan = state._session:plan()
  local hit = assert(planTarget(state, "box:0:1")).hitRect
  rawPointerAt(state, hit, "item-target")
  Assert.equal(mons:boxMon(0, 0).heldItem, "POTION", "tapping another mon does not swap its item")
  Assert.equal(mons:boxMon(0, 1).heldItem, "SITRUS_BERRY", "the touched mon retains its item")
  Assert.isNil(state._carry, "releasing on the same mon returns its item")
  plan = state._session:plan()
  rawPointerDrag(
    state,
    assert(planTarget(state, "box:0:1")).hitRect,
    assert(planTarget(state, "box:0:0")).hitRect,
    "item-drag"
  )
  Assert.equal(mons:boxMon(0, 0).heldItem, "SITRUS_BERRY", "a later drag starts from touched mon B")
  Assert.equal(mons:boxMon(0, 1).heldItem, "POTION", "the later drag moves B's item onto A")
  Assert.isNil(state._carry, "releasing the completed drag clears carry")
  state:dispose()
end

function T.hidden_box_controls_and_held_summary_match_visible_controls()
  local mons = monService()
  local boxed = mons:partyMon(0)
  assert(mons:preparePcChanges({ partyRevision = mons:partyRevision(), boxRevision = mons:boxRevision() }, {
    boxUpdates = { { box = 0, slot = 0, mon = boxed } },
  })).publish()
  local options = openOptions(mons, 2, "wide")
  options.childFactories.summary = function()
    return {
      updateFixed = function() end,
      result = function()
        return { kind = "closed" }
      end,
      status = function()
        return {}
      end,
      dispose = function() end,
    }
  end
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "box_tab" } })
  local plan = state._session:plan()
  Assert.isNil(
    MenuSurface.hitTest(plan.content.menuPlan, 163, 27),
    "hidden title and arrow gaps do not accept input"
  )
  state:updateFixed({ { type = "box_tray_cancel" } })
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } } })
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "confirm" } })
  plan = state._session:plan()
  local summary
  for _, control in ipairs(MenuSurface.targets(plan.content.menuPlan)) do
    if
      control.action.kind == "command"
      and control.action.event.type == "action"
      and control.action.event.action == "summary"
    then
      summary = control
    end
  end
  Assert.notNil(summary, "the held mon has a visible Summary shortcut")
  local mapped = assert(plan.mapInput(
    { type = "pointer_down", pointerId = "summary-touch", x = summary.hitRect.x + 1, y = summary.hitRect.y + 1 },
    state:_view(),
    plan
  ))
  Assert.equal(mapped.type, "storage_pointer_down")
  state:updateFixed({ mapped })
  Assert.equal(state:status().childKind, "summary", "the visible plate opens Summary while holding")
  state:updateFixed({})
  Assert.isTrue(state:status().carry.holding, "returning from Summary preserves the held mon")
  state:dispose()
end

function T.held_move_summary_stays_bound_to_the_carried_mon_after_hovering()
  local mons = monService()
  local held = CatalogFixture.makeFactory(0x12344321, mons:catalog())
    :createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  local hovered = CatalogFixture.makeFactory(0x22334411, mons:catalog())
    :createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
  assert(mons:preparePcChanges({ partyRevision = mons:partyRevision(), boxRevision = mons:boxRevision() }, {
    boxUpdates = { { box = 0, slot = 3, mon = held }, { box = 0, slot = 4, mon = hovered } },
  })).publish()
  local requested
  local options = openOptions(mons, 2, "wide")
  options.childFactories.summary = function(request)
    requested = request
    return {
      updateFixed = function() end,
      result = function()
        return nil
      end,
      status = function()
        return {}
      end,
      dispose = function() end,
    }
  end
  local state = PcStorageState.new(options)
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 3 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } } })
  local plan = state._session:plan()
  local button
  for _, control in ipairs(MenuSurface.targets(plan.content.menuPlan)) do
    if
      control.action.kind == "command"
      and control.action.event.type == "action"
      and control.action.event.action == "summary"
    then
      button = control
    end
  end
  local rect = assert(button).hitRect
  local mapped = assert(
    plan.mapInput(
      { type = "pointer_down", pointerId = "summary-held", x = rect.x + 1, y = rect.y + 1 },
      state:_view(),
      plan
    )
  )
  state:updateFixed({ mapped })
  Assert.equal(requested.source.slot, 3, "Summary opens the held source, not the hovered mon")
  state:updateFixed({})
  Assert.isTrue(state:status().carry.holding, "returning from Summary preserves the held mon")
  state:dispose()
end

function T.held_move_disables_box_tray_paging_by_pointer_and_navigation()
  local mons = monService()
  local boxed = mons:partyMon(0)
  assert(mons:preparePcChanges({ partyRevision = mons:partyRevision(), boxRevision = mons:boxRevision() }, {
    boxUpdates = { { box = 0, slot = 0, mon = boxed } },
  })).publish()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  local plan = state._session:plan()
  local mapped
  for _, control in ipairs(MenuSurface.targets(plan.content.menuPlan)) do
    if control.action.kind == "command" and control.action.event.type == "box_tray_page" then
      mapped = control
    end
  end
  Assert.isNil(mapped, "held Move omits tray page press admission")
  Assert.isFalse(state._grid:_isEnabled(43), "held Move disables the previous-page navigation node")
  Assert.isFalse(state._grid:_isEnabled(44), "held Move disables the next-page navigation node")
  local before = state:_view().boxTray.trayBox
  state._grid:setNode(43)
  state:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(state:_view().boxTray.trayBox, before, "controller navigation cannot page while holding")
  state:dispose()
end

function T.deposit_selector_switches_to_the_chosen_box_before_the_drop()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x0fedcba9, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  state:updateFixed({ { type = "action", action = "deposit" } })
  local tray = assert(state:_view().boxTray, "Deposit opens the box selector")
  Assert.equal(tray.mode, "deposit", "the selector runs in its Deposit mode")
  Assert.equal(state:status().visualView.cursor.node, 0, "the selector starts on the active box")
  state:updateFixed({ { type = "box_tray_select", column = 2 } })
  Assert.equal(assert(state:_view().boxTray).trayBox, 2, "a selector thumbnail stages its box")
  Assert.equal(state:status().visualView.cursor.node, 8, "touch selection moves to the OK plate")
  state:updateFixed({ { type = "confirm" } })
  Assert.isNil(state:_view().boxTray, "OK closes the selector")
  Assert.equal(state:status().activeBox, 2, "the chosen box becomes active")
  Assert.notNil(mons:boxMon(2, 0), "the deposit lands in the chosen box")
  Assert.equal(mons:partyCount(), 1, "the deposited mon leaves the party")
  state:dispose()
end

-- PCBox_State_ChooseMoveFromBox slides the tray open with the mon on the hand;
-- a drop on another box's thumbnail lands in that box's first empty slot, and a
-- summary opened from the mode list returns to the same row without custody.
function T.move_hold_drops_into_another_box_and_list_summary_restores_the_row()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x99887766, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  local boxed = mons:partyMon(1)
  local stored = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 4, mon = boxed } } }))
  stored.publish()

  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  Assert.equal(state:status().phase, "carry", "the MOVE row holds the mon")
  Assert.isTrue(state:status().carry.holding, "the held mon is in the tray holding state")
  state:updateFixed({ { type = "box_tray_select", column = 1 }, { type = "confirm" } })
  Assert.isNil(state:status().carry, "a thumbnail drop releases the hand")
  Assert.equal(state:status().activeBox, 0, "a cross-box drop does not change the active box")
  Assert.isNil(mons:boxMon(0, 4), "the dropped box slot empties")
  Assert.equal(mons:boxMon(1, 0).personality, boxed.personality, "the mon lands in the target box's first empty slot")
  state:dispose()

  -- Cancelling the hold puts the mon back and closes the tray.
  local cancelled = PcStorageState.new(openOptions(mons, 2, "wide"))
  local before = mons:boxMon(0, 4)
  cancelled:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  cancelled:updateFixed({ { type = "cancel" } })
  Assert.isNil(cancelled:status().carry, "cancel releases the hand")
  Assert.isNil(cancelled:_view().boxTray, "cancel closes the tray the MOVE row opened")
  Assert.deepEqual(mons:boxMon(0, 4), before, "cancel keeps the mon in its slot")
  cancelled:dispose()

  -- SUMMARY from the open list runs the action; returning restores the row.
  local summaryOptions = openOptions(mons, 1, "wide")
  local disposed = 0
  summaryOptions.childFactories = {
    summary = function()
      return {
        updateFixed = function() end,
        result = function()
          return { kind = "closed" }
        end,
        status = function()
          return {}
        end,
        dispose = function()
          disposed = disposed + 1
        end,
      }
    end,
  }
  local summary = PcStorageState.new(summaryOptions)
  summary:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 1, slot = 0 } },
    { type = "confirm" },
  })
  summary:updateFixed({ { type = "navigate", direction = "down" }, { type = "action", action = "summary" } })
  Assert.equal(summary:status().phase, "child", "SUMMARY from the list opens the summary")
  Assert.equal(summary:status().childKind, "summary")
  summary:updateFixed({})
  Assert.equal(disposed, 1, "the summary child is disposed exactly once")
  Assert.equal(summary:status().phase, "menu", "returning from the summary restores the mode list")
  Assert.deepEqual(summary:status().menu.actions, { "withdraw", "summary", "markings", "release" })
  Assert.equal(summary:status().menu.selected, 2, "the cursor returns to the SUMMARY row")
  Assert.equal(summary._grid:index(), 35, "the returned cursor sits on the source SUMMARY row node")
  summary:dispose()
end

-- PCBox_TryWithdraw refuses a full party before the panel slides in or the mon
-- leaves its slot.
function T.withdraw_refuses_a_full_party_before_arming_the_hand()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x11223344, mons:catalog())
  for _ = 1, 5 do
    Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  end
  local boxed = mons:partyMon(0)
  local stored = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = boxed } } }))
  stored.publish()
  local cues = {}
  local options = openOptions(mons, 1, "wide")
  options.audio = {
    play = function(name)
      cues[#cues + 1] = name
    end,
  }
  local state = PcStorageState.new(options)
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  Assert.isNil(state:status().carry, "a full party refuses the withdrawal without arming the hand")
  Assert.equal(state:status().phase, "menu", "the refusal returns to the action list")
  Assert.notNil(mons:boxMon(0, 0), "the refused mon stays in its slot")
  Assert.notNil(state:_view().message, "the refusal prints its message")
  local decided, errored = 0, 0
  for _, cue in ipairs(cues) do
    if cue == "SEQ_SE_DP_DECIDE" then
      decided = decided + 1
    elseif cue == "SEQ_SE_DP_BOX03" then
      errored = errored + 1
    end
  end
  Assert.equal(errored, 1, "the full-party refusal plays the error cue")
  Assert.equal(decided, 1, "only opening the list plays decide, never the refused choice")
  Assert.equal(cues[#cues], "SEQ_SE_DP_BOX03", "the refused choice ends on the error cue")
  state:dispose()
end

-- The box tray's SUMMARY plate opens the held mon's summary and returns to the
-- holding state with the mon still on the hand (summaryFromHolding).
function T.box_tray_summary_keeps_the_held_mon_on_return()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x13572468, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  local boxed = mons:partyMon(1)
  assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 3, mon = boxed } } })).publish()
  local options = openOptions(mons, 2, "wide")
  options.childFactories = {
    summary = function()
      return {
        updateFixed = function() end,
        result = function()
          return { kind = "closed" }
        end,
        status = function()
          return {}
        end,
        dispose = function() end,
      }
    end,
  }
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 3 } } })
  state:updateFixed({ { type = "confirm" }, { type = "confirm" } })
  Assert.isTrue(state:status().carry.holding, "the MOVE row holds the mon")
  Assert.equal(assert(state:_view().boxTray).mode, "box", "the tray is open while holding")
  state:updateFixed({ { type = "action", action = "summary" } })
  Assert.equal(state:status().phase, "child", "the tray plate opens the held mon's summary")
  state:updateFixed({})
  Assert.equal(state:status().phase, "carry", "returning restores the holding state")
  Assert.isTrue(state:status().carry.holding, "the mon is still on the hand")
  Assert.equal(assert(state:_view().boxTray).mode, "box", "the tray is still open after the summary")
  state:dispose()
end

-- One custody cell's logical centre, and the party drop-rect centre a stylus
-- drag resolves against.
local function boxCenter(slot)
  local rect = PcStorageGeometry.boxSlotRect(slot)
  return rect.x + rect.width / 2, rect.y + rect.height / 2
end

local function partyDropCenter(slot, side)
  local rect = PcStorageGeometry.partyDropRect(slot, side)
  return rect.x + rect.width / 2, rect.y + rect.height / 2
end

local function addPartyMon(mons, seed)
  local factory = CatalogFixture.makeFactory(seed, mons:catalog())
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
end

local function storePartyMon(mons, partySlot, box, slot, heldItem)
  local mon = mons:partyMon(partySlot)
  if heldItem ~= nil then
    mon.heldItem = heldItem
  end
  local change = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = box, slot = slot, mon = mon } } }))
  change.publish()
end

-- Raw host pointer events for one stylus drag: the logical cell
-- centre mapped through the state's placed pane, exactly as the
-- session inverts a physical press.
local function dragFrom(state, slot, pointerId)
  local x, y = boxCenter(slot)
  local hx, hy = hostPointForLogical(state, x, y)
  return { type = "pointer_down", pointerId = pointerId, x = hx, y = hy }
end

local function dragMoveTo(state, x, y, pointerId)
  local hx, hy = hostPointForLogical(state, x, y)
  return { type = "pointer_move", pointerId = pointerId, x = hx, y = hy }
end

local function dragReleaseAt(state, x, y, pointerId)
  local hx, hy = hostPointForLogical(state, x, y)
  return { type = "pointer_up", pointerId = pointerId, x = hx, y = hy }
end

function T.stylus_drag_moves_a_box_mon_and_releasing_on_its_cell_opens_the_list()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ dragFrom(state, 4, "pen") })
  Assert.equal(state:status().phase, "carry", "touching an occupied box cell picks the mon up immediately")
  Assert.notNil(state:status().visualView.drag, "the drag publishes its stylus position")
  Assert.equal(state:status().visualView.drag.kind, "mon")

  local toX, toY = boxCenter(7)
  state:updateFixed({ dragMoveTo(state, toX, toY, "pen") })
  Assert.deepEqual(
    { state:status().visualView.drag.x, state:status().visualView.drag.y },
    { toX, toY },
    "the drag follows the stylus"
  )
  state:updateFixed({ dragReleaseAt(state, toX, toY, "pen") })
  Assert.isNil(mons:boxMon(0, 4), "the source cell empties")
  Assert.notNil(mons:boxMon(0, 7), "the drop cell holds the mon")
  Assert.isNil(state:status().carry, "the drop ends the carry")

  state:updateFixed({ dragFrom(state, 7, "pen-2") })
  local x, y = boxCenter(7)
  state:updateFixed({ dragReleaseAt(state, x, y, "pen-2") })
  Assert.equal(state:status().phase, "menu", "releasing on the source cell opens the action list")
  Assert.deepEqual(state:status().menu.actions, { "move", "summary", "heldItems", "markings", "release" })
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 7 })
  state:dispose()
end

-- A held slice drag whose source occupant is replaced mid-hold is
-- cancelled by the shared capture identity: the late release commits
-- no custody change at all (the replacement stays, the destination
-- stays empty), where the legacy fallback would have previewed and
-- moved the new occupant.
function T.stylus_drag_cancelled_by_source_replacement_commits_nothing()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ dragFrom(state, 4, "pen") })
  Assert.equal(state:status().phase, "carry", "setup picks the source mon up")
  local toX, toY = boxCenter(7)
  state:updateFixed({ dragMoveTo(state, toX, toY, "pen") })
  local factory = CatalogFixture.makeFactory(0x2468ACE0, mons:catalog())
  local replacement = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE" }))
  local change = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 4, mon = replacement } } }))
  change.publish()
  state:updateFixed({ dragReleaseAt(state, toX, toY, "pen") })
  Assert.isNil(mons:boxMon(0, 7), "the cancelled drag drops nothing")
  local source = assert(mons:boxMon(0, 4), "the replacement occupant stays in the source cell")
  Assert.equal(source.species, "EEVEE")
  Assert.isNil(state:status().visualView.drag, "the cancelled drag is gone")
  Assert.isNil(state:status().carry, "no ghost carry survives the cancelled release")
  state:dispose()
end

function T.stylus_touch_on_an_empty_cell_never_picks_anything_up()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ dragFrom(state, 9, "pen") })
  Assert.isNil(state:status().carry)
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 9 })
  state:dispose()
end

-- Item mode keeps the source's two touch intents apart: an empty cell only
-- places the cursor (no BOX02, no list, and it never retires a BAG
-- selection), while an occupied item-less cell plays BOX02 and opens its
-- list, replacing any selection.
function T.item_mode_empty_cells_only_place_the_cursor()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x17E5, mons:catalog())
  local boxed = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
  local heldBoxed = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  heldBoxed.heldItem = "POTION"
  assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, {
    boxUpdates = {
      { box = 0, slot = 3, mon = heldBoxed },
      { box = 0, slot = 4, mon = boxed },
    },
  })).publish()
  local cues = {}
  local options = openOptions(mons, 3, "wide")
  options.audio = {
    play = function(name)
      cues[#cues + 1] = name
    end,
  }
  local state = PcStorageState.new(options)
  state:updateFixed({})
  local function box02PlayedSince(mark)
    for index = mark + 1, #cues do
      if cues[index] == "SEQ_SE_DP_BOX02" then
        return true
      end
    end
    return false
  end
  local mark = #cues
  rawPointerAt(state, PcStorageGeometry.boxSlotRect(9), "pen")
  Assert.isFalse(box02PlayedSince(mark), "an empty Item-mode cell plays no selection cue")
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 9 })
  Assert.isNil(state:status().menu, "an empty Item-mode cell opens no item list")
  Assert.isNil(state:status().carry)
  mark = #cues
  rawPointerAt(state, PcStorageGeometry.boxSlotRect(4), "pen")
  Assert.isTrue(box02PlayedSince(mark), "an occupied item-less cell plays the selection cue")
  Assert.deepEqual(state:status().menu.actions, { "giveItem" })
  Assert.deepEqual(state:status().menu.address, { kind = "box", box = 0, slot = 4 })
  state:updateFixed({ { type = "cancel" } })
  Assert.isNil(state:status().menu)
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 3 } },
    { type = "confirm" },
  })
  Assert.notNil(state:status().carry, "setup: the held item is selected for BAG")
  Assert.deepEqual(state:status().menu.actions, { "bagItem" })
  Assert.deepEqual(state:status().menu.address, { kind = "box", box = 0, slot = 3 })
  mark = #cues
  rawPointerAt(state, PcStorageGeometry.boxSlotRect(9), "pen")
  Assert.isFalse(box02PlayedSince(mark), "an empty cell after a BAG selection plays no cue")
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 9 })
  Assert.notNil(state:status().carry, "an empty cell keeps the BAG selection")
  Assert.deepEqual(state:status().menu.actions, { "bagItem" })
  Assert.deepEqual(state:status().menu.address, { kind = "box", box = 0, slot = 3 })
  mark = #cues
  rawPointerAt(state, PcStorageGeometry.boxSlotRect(4), "pen")
  Assert.isTrue(box02PlayedSince(mark), "an occupied cell replaces the BAG selection with its cue")
  Assert.isNil(state:status().carry, "an occupied cell retires the BAG selection")
  Assert.deepEqual(state:status().menu.actions, { "giveItem" })
  Assert.deepEqual(state:status().menu.address, { kind = "box", box = 0, slot = 4 })
  Assert.equal(assert(mons:boxMon(0, 3)).heldItem, "POTION", "no tap moves the held item")
  Assert.notNil(mons:boxMon(0, 4), "no tap moves the boxed mon")
  Assert.equal(assert(mons:boxMon(0, 4)).personality, boxed.personality)
  Assert.isNil(mons:boxMon(0, 9), "no tap fills the empty cell")
  state:dispose()
end

function T.stylus_deposit_drag_lowers_the_party_panel_and_drops_into_the_box()
  local mons = monService()
  addPartyMon(mons, 0x1234)
  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  local rect = PcStorageGeometry.partySlotRect(0, "left")
  touchDownAt(state, rect, "pen")
  Assert.equal(state:_view().tray, "left", "the deposit drag keeps the party panel up on its cell")
  Assert.equal(state:_view().message.window, "W40", "a party drag prints the source hint strip")
  Assert.equal(state:_view().message.id, 36, "a deposit with room in the box prints Place it in the Box!")

  local toX, toY = boxCenter(5)
  state:updateFixed({ dragMoveTo(state, toX, toY, "pen") })
  Assert.equal(state:_view().tray, "left", "lowering keeps the panel logically open")
  Assert.isTrue(state:_view().partyPanelLowered, "leaving the party panel lowers it")
  state:updateFixed({ dragReleaseAt(state, toX, toY, "pen") })
  Assert.notNil(mons:boxMon(0, 5), "the party mon lands in the dropped-on box cell")
  Assert.equal(mons:partyCount(), 1, "the deposit removes one party member")
  Assert.isTrue(
    state:_view().message == nil or state:_view().message.window ~= "W40",
    "the drag hint clears when the drag ends"
  )
  state:dispose()
end

function T.stylus_withdraw_drag_raises_the_right_panel_and_withdraws()
  local mons = monService()
  storePartyMon(mons, 0, 0, 6)
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  state:updateFixed({ dragFrom(state, 6, "pen") })
  Assert.equal(state:_view().message.id, 37, "a withdraw with room in the party prints its hint")
  local x, y = partyDropCenter(2, "right")
  state:updateFixed({ dragMoveTo(state, x, y, "pen") })
  Assert.equal(state:_view().tray, "right", "leaving the cell raises the right party panel")
  state:updateFixed({ dragReleaseAt(state, x, y, "pen") })
  Assert.isNil(mons:boxMon(0, 6), "the withdrawn mon leaves the box")
  Assert.equal(mons:partyCount(), 2, "the withdrawn mon joins the party")
  for _ = 1, 9 do
    state:updateFixed({})
  end
  Assert.equal(state:_view().transferSide, "right", "fixed updates without a draw do not retire the transfer panel")
  local transferView = state:_view()
  local function hasBoxTitle()
    for _, control in ipairs(MenuSurface.targets(state._session:plan().content.menuPlan)) do
      if control.action.kind == "command" and control.action.event.type == "box_title" then
        return true
      end
    end
    return false
  end
  Assert.isFalse(hasBoxTitle(), "the transfer layout suppresses box-title input")
  transferView.onTransferComplete()
  Assert.isNil(state:status().visualView.transferSide, "the presented completion retires its matching transfer")
  Assert.isTrue(hasBoxTitle(), "the normal box-title hit target returns")
  state:dispose()
end

function T.stylus_item_drag_swaps_held_items_and_releases_back_on_the_source()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4, "POTION")
  local other = mons:partyMon(0)
  other.heldItem = "NONE"
  local change = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 7, mon = other } } }))
  change.publish()
  local state = PcStorageState.new(openOptions(mons, 3, "wide"))
  state:updateFixed({ dragFrom(state, 4, "pen") })
  Assert.equal(state:status().phase, "carry")
  Assert.equal(state:status().visualView.drag.kind, "items", "item mode lifts the held item")
  Assert.equal(state:_view().message.id, 60, "a non-Mail item prints the give hint")
  local toX, toY = boxCenter(7)
  state:updateFixed({ dragMoveTo(state, toX, toY, "pen") })
  state:updateFixed({ dragReleaseAt(state, toX, toY, "pen") })
  Assert.equal(mons:boxMon(0, 4).heldItem, "NONE", "the source mon gives its item up")
  Assert.equal(mons:boxMon(0, 7).heldItem, "POTION", "the destination mon takes the item")
  Assert.isNil(state:status().menu, "an item drop never opens the action list")

  -- Releasing a lifted item back on its own mon returns it without a message.
  local back = PcStorageState.new(openOptions(mons, 3, "wide"))
  back:updateFixed({ dragFrom(back, 7, "pen-2") })
  Assert.equal(back:status().phase, "carry", "the mon now holding the item lifts it")
  local x, y = boxCenter(7)
  back:updateFixed({ dragReleaseAt(back, x, y, "pen-2") })
  Assert.isNil(back:status().carry)
  Assert.isNil(back:status().menu)
  Assert.equal(mons:boxMon(0, 7).heldItem, "POTION", "dropping the item back changes nothing")
  back:dispose()
  state:dispose()
end

function T.stylus_drag_cancel_restores_the_source_without_committing()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ dragFrom(state, 4, "pen") })
  local toX, toY = boxCenter(9)
  state:updateFixed({ dragMoveTo(state, toX, toY, "pen") })
  state:updateFixed({ { type = "pointer_cancel", pointerId = "pen" } })
  Assert.isNil(state:status().carry)
  Assert.isNil(state:status().visualView.drag)
  Assert.notNil(mons:boxMon(0, 4), "a cancelled drag leaves the mon in its cell")
  Assert.isNil(mons:boxMon(0, 9))
  state:dispose()
end

function T.stylus_tap_on_a_mon_without_an_item_opens_the_give_list()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 3, "wide"))
  state:updateFixed({ dragFrom(state, 4, "pen") })
  Assert.equal(state:status().phase, "menu", "an item-less mon opens the GIVE/BAG list on touch")
  Assert.deepEqual(state:status().menu.actions, { "giveItem" })
  Assert.isNil(state:status().carry)
  state:dispose()
end

function T.real_stylus_drag_moves_a_box_mon_through_the_session_pointer_capture()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "nativeLike"))
  local source = assert(planTarget(state, "box:0:4"))
  local fromX, fromY = hostPointForRect(state, source.hitRect)
  state:updateFixed({ { type = "pointer_down", pointerId = "stylus", x = fromX, y = fromY } })
  Assert.equal(state:status().phase, "carry", "the captured pointer press starts the drag")
  local destination = assert(planTarget(state, "box:0:7"))
  local toX, toY = hostPointForRect(state, destination.hitRect)
  state:updateFixed({ { type = "pointer_move", pointerId = "stylus", x = toX, y = toY } })
  state:updateFixed({ { type = "pointer_up", pointerId = "stylus", x = toX, y = toY } })
  Assert.isNil(mons:boxMon(0, 4), "the pointer release commits the drop")
  Assert.notNil(mons:boxMon(0, 7), "the stylus carried the mon to the released cell")
  Assert.isNil(state:status().carry)
  state:dispose()
end

function T.deposit_selector_remembers_the_touched_column_and_cycles_boxes()
  local mons = monService()
  addPartyMon(mons, 0x77AA)
  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  -- Open the deposit list and stage the selector on the active box.
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(assert(state:_view().boxTray).mode, "deposit", "the deposit selector is open")
  Assert.equal(state._grid:index(), 0, "the selector opens on the active box's column")

  -- Touch the fourth thumbnail: the source records that column before moving
  -- to the OK plate.
  state:updateFixed({ { type = "box_tray_select", column = 3 } })
  Assert.equal(state._grid:index(), 8, "a touched thumbnail moves the cursor to the OK plate")
  state:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(state._grid:index(), 3, "returning from OK restores the touched column")
  state:updateFixed({ { type = "confirm" } })
  Assert.notNil(mons:boxMon(3, 0), "the deposit lands in the remembered box")
  Assert.equal(state._activeBox, 3, "a committed deposit switches the active box")
  state:dispose()

  -- Crossing the row edge steps one box across the whole set, so a held
  -- selector pages without returning to the page arrows first.
  local cyclingMons = monService()
  addPartyMon(cyclingMons, 0x66CC)
  local cycling = PcStorageState.new(openOptions(cyclingMons, 0, "wide"))
  cycling:updateFixed({ { type = "confirm" } })
  cycling:updateFixed({ { type = "confirm" } })
  cycling:updateFixed({ { type = "box_tray_select", column = 5 } })
  cycling:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(cycling._grid:index(), 5, "the last column is remembered")
  cycling:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(assert(cycling:_view().boxTray).trayBox, 6, "leaving the last column steps to the next box")
  Assert.equal(cycling._grid:index(), 0, "the cursor lands on the first column of the next box")
  cycling:updateFixed({ { type = "navigate", direction = "left" } })
  Assert.equal(assert(cycling:_view().boxTray).trayBox, 5, "leaving the first column steps back a box")
  Assert.equal(cycling._grid:index(), 5, "the cursor lands on the last column of the previous box")
  cycling:dispose()
end

function T.item_results_print_the_source_took_and_held_lines()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x99BB, mons:catalog())
  local boxed = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  boxed.heldItem = "POTION"
  local stored = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = boxed } } }))
  stored.publish()

  -- Item mode BAG: "Put away Potion?" then "Placed Potion in the Bag.".
  local take = PcStorageState.new(openOptions(mons, 3, "wide"))
  take:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } } })
  take:updateFixed({ { type = "confirm" } })
  Assert.equal(take:status().menu.actions[1], "bagItem", "a mon holding an item offers BAG")
  take:updateFixed({ { type = "confirm" } })
  local message = take:_view().message
  Assert.notNil(message, "putting an item away asks first")
  Assert.equal(message.id, 26, "the BAG half asks Put away ...?")
  Assert.equal(message.subject, "Potion")
  take:updateFixed({ { type = "confirm" } })
  message = take:_view().message
  Assert.notNil(message, "a successful put-away prints a result line")
  Assert.equal(message.id, 27, "putting away prints Placed ... in the Bag.")
  Assert.equal(message.subject, "Potion", "the line names the placed item")
  take:dispose()

  -- HELD ITEMS: "Take this Potion?" then "Took the Potion.".
  local held = monService()
  local heldMon = held:partyMon(0)
  heldMon.heldItem = "POTION"
  local prepared = assert(held:preparePartyChanges(held:partyRevision(), { { slot = 0, mon = heldMon } }))
  prepared.publish()
  local taking = PcStorageState.new(openOptions(held, 2, "wide"))
  taking:updateFixed({ { type = "party" } })
  taking:updateFixed({ { type = "action", action = "heldItems" } })
  message = taking:_view().message
  Assert.equal(message.id, 23, "taking asks Take this ...?")
  taking:updateFixed({ { type = "confirm" } })
  message = taking:_view().message
  Assert.equal(message.id, 15, "taking prints Took the ...")
  taking:dispose()
end

-- PCBox_TakeHeldItemToBag and PCBox_PutAwayHeldItem try Bag_AddItem only
-- after the Yes press, so a full Bag still shows the take/put-away question
-- first and prints "The Bag is full." only on confirmation.
function T.take_and_put_away_ask_before_the_bag_full_message()
  local held = monService()
  local heldMon = held:partyMon(0)
  heldMon.heldItem = "POTION"
  local prepared = assert(held:preparePartyChanges(held:partyRevision(), { { slot = 0, mon = heldMon } }))
  prepared.publish()
  local moveOptions = openOptions(held, 2, "wide")
  fillMedicineExcept(moveOptions.bag, "POTION")
  Assert.isFalse(moveOptions.bag:hasSpace("POTION", 1), "setup must leave no room for the held Potion")
  local taking = PcStorageState.new(moveOptions)
  taking:updateFixed({ { type = "party" } })
  taking:updateFixed({ { type = "action", action = "heldItems" } })
  Assert.equal(taking:_view().message.id, 23, "taking asks before the Bag is tried")
  taking:updateFixed({ { type = "confirm" } })
  Assert.equal(taking:_view().message.id, 14, "confirming into a full Bag prints the Bag-full line")
  Assert.equal(held:partyMon(0).heldItem, "POTION", "the refused take keeps the held item")
  Assert.equal(moveOptions.bag:quantity("POTION"), 0)
  taking:dispose()

  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x99CC, mons:catalog())
  local boxed = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  boxed.heldItem = "POTION"
  local stored = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = boxed } } }))
  stored.publish()
  local itemOptions = openOptions(mons, 3, "wide")
  fillMedicineExcept(itemOptions.bag, "POTION")
  local putting = PcStorageState.new(itemOptions)
  putting:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } } })
  putting:updateFixed({ { type = "confirm" } })
  putting:updateFixed({ { type = "confirm" } })
  Assert.equal(putting:_view().message.id, 26, "putting away asks before the Bag is tried")
  putting:updateFixed({ { type = "confirm" } })
  Assert.equal(putting:_view().message.id, 14, "confirming into a full Bag prints the Bag-full line")
  Assert.equal(assert(mons:boxMon(0, 0)).heldItem, "POTION", "the refused put-away keeps the held item")
  Assert.equal(itemOptions.bag:quantity("POTION"), 0)
  putting:dispose()
end

-- Every held-item result line ends in PCBox_State_WaitButton: one press
-- only acknowledges the line and returns to the list it came from, while
-- directional input does nothing at all.
function T.held_item_result_message_consumes_the_acknowledging_press()
  local mons = monService()
  local heldMon = mons:partyMon(0)
  heldMon.heldItem = "POTION"
  local prepared = assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 0, mon = heldMon } }))
  prepared.publish()
  local pickerOpened = 0
  local options = openOptions(mons, 2, "wide")
  options.childFactories = {
    heldItemPicker = function()
      pickerOpened = pickerOpened + 1
      return {
        updateFixed = function() end,
        takeIntent = function() end,
        status = function()
          return {}
        end,
        dispose = function() end,
      }
    end,
  }
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "party" } })
  state:updateFixed({ { type = "confirm" } })
  state:updateFixed({ { type = "navigate", direction = "down" } })
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(state:status().menu.actions[state:status().menu.selected], "heldItems", "the cursor reaches HELD ITEMS")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:_view().message.id, 23, "taking asks first")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(mons:partyMon(0).heldItem, "NONE", "the confirmed take moves the item")
  Assert.equal(state:_view().message.id, 15, "taking prints Took the ...")
  local selectedBefore = state:status().menu.selected
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(state:_view().message.id, 15, "directional input does not dismiss the result line")
  Assert.equal(state:status().menu.selected, selectedBefore, "directional input does not reach the list")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(pickerOpened, 0, "the acknowledging press does not reopen the Bag picker")
  Assert.isNil(state:status().childKind)
  Assert.deepEqual(
    state:status().menu.actions,
    { "move", "summary", "heldItems", "markings", "release" },
    "acknowledgement returns to the action list"
  )
  Assert.equal(state:status().menu.selected, selectedBefore, "the list keeps its row")
  state:updateFixed({ { type = "action", action = "heldItems" } })
  Assert.equal(pickerOpened, 1, "the next press acts on the now-empty hand")
  state:dispose()
end

function T.boxed_take_item_restores_input_after_cancel_and_putaway()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x77CC, mons:catalog())
  local boxed = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  boxed.heldItem = "POTION"
  local stored = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = boxed } } }))
  stored.publish()

  -- Item mode BAG: cancelling the put-away prompt restores the BAG list and
  -- its held item; confirming it puts the item away and returns to browse
  -- input on the same cell, so the next A press opens the give list instead
  -- of acting on the closed menu row.
  local options = openOptions(mons, 3, "wide")
  local take = PcStorageState.new(options)
  take:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } } })
  take:updateFixed({ { type = "confirm" } })
  Assert.equal(take:status().menu.actions[1], "bagItem", "a mon holding an item offers BAG")
  take:updateFixed({ { type = "confirm" } })
  Assert.equal(take:_view().message.id, 26, "putting an item away asks first")
  take:updateFixed({ { type = "cancel" } })
  Assert.equal(assert(mons:boxMon(0, 0)).heldItem, "POTION", "cancelling keeps the held item")
  Assert.equal(options.bag:quantity("POTION"), 0, "cancelling moves nothing to the Bag")
  Assert.equal(take:status().menu.actions[1], "bagItem", "cancelling returns to the BAG list")
  Assert.notNil(take:status().carry, "cancelling restores the held-item selection")
  take:updateFixed({ { type = "confirm" } })
  Assert.equal(take:_view().message.id, 26, "the restored BAG row asks again")
  take:updateFixed({ { type = "confirm" } })
  Assert.equal(take:_view().message.id, 27, "putting away prints Placed ... in the Bag.")
  Assert.equal(assert(mons:boxMon(0, 0)).heldItem, "NONE", "the item leaves the mon")
  Assert.equal(options.bag:quantity("POTION"), 1, "the item lands in the Bag")
  Assert.equal(take:status().phase, "browse", "a put-away returns to box browse input")
  Assert.deepEqual(take:status().focus, { domain = "box", slot = 0 }, "the cursor returns to the mon's cell")
  Assert.equal(take._grid:layoutName(), "item", "the browse grid is restored after the put-away")
  Assert.equal(take._grid:current().kind, "box", "the cursor sits on the mon's cell, not the closed menu row")
  take:updateFixed({ { type = "confirm" } })
  Assert.isTrue(take:isActive(), "acknowledging the result never closes or breaks Storage")
  Assert.isNil(take:status().menu, "the acknowledging press only dismisses the result line")
  take:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(
    take:status().menu.actions,
    { "giveItem" },
    "the next A on the cell opens the give list for the now-empty hand"
  )
  take:dispose()

  -- Move mode HELD ITEMS: confirming the take returns to the action list on
  -- the HELD ITEMS row, matching the other menu actions.
  local second = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  second.heldItem = "SITRUS_BERRY"
  local storedSecond = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 1, mon = second } } }))
  storedSecond.publish()
  local moveOptions = openOptions(mons, 2, "wide")
  local move = PcStorageState.new(moveOptions)
  move:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 1 } } })
  move:updateFixed({ { type = "confirm" } })
  move:updateFixed({ { type = "navigate", direction = "down" } })
  move:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(move:status().menu.actions[move:status().menu.selected], "heldItems", "the cursor reaches HELD ITEMS")
  move:updateFixed({ { type = "confirm" } })
  Assert.equal(move:_view().message.id, 23, "taking asks Take this ...?")
  move:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(
    move:status().menu.actions,
    { "move", "summary", "heldItems", "markings", "release" },
    "cancelling the take returns to the action list"
  )
  Assert.equal(move:status().menu.selected, 3, "the restored list keeps the HELD ITEMS row")
  Assert.equal(assert(mons:boxMon(0, 1)).heldItem, "SITRUS_BERRY", "cancelling keeps the held item")
  move:updateFixed({ { type = "confirm" } })
  move:updateFixed({ { type = "confirm" } })
  Assert.equal(move:_view().message.id, 15, "taking prints Took the ...")
  Assert.equal(assert(mons:boxMon(0, 1)).heldItem, "NONE", "the item leaves the mon")
  Assert.equal(moveOptions.bag:quantity("SITRUS_BERRY"), 1, "the item lands in the Bag")
  Assert.equal(move:status().menu.actions[move:status().menu.selected], "heldItems", "a confirmed take returns to the action list")
  move:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(
    move:status().menu.actions,
    { "move", "summary", "heldItems", "markings", "release" },
    "the acknowledging B only dismisses the result line"
  )
  move:updateFixed({ { type = "cancel" } })
  Assert.isTrue(move:isActive(), "B after the result never closes Storage")
  Assert.equal(move:status().phase, "browse", "cancelling the returned list closes it to browse")
  Assert.deepEqual(move:status().focus, { domain = "box", slot = 1 }, "the cursor returns to the mon's cell")
  move:dispose()
end

function T.drag_hints_follow_the_source_guards()
  local mons = monService()
  -- Every other party member is unusable, so a deposit drag warns instead.
  local rect = PcStorageGeometry.partySlotRect(0, "left")
  local x, y = rect.x + rect.width / 2, rect.y + rect.height / 2
  local guarded = PcStorageState.new(openOptions(mons, 0, "wide"))
  touchDownAt(guarded, rect, "p")
  Assert.equal(guarded:_view().message.id, 58, "a last usable party mon prints its warning hint")
  guarded:dispose()

  local full = monService()
  for index = 2, 6 do
    addPartyMon(full, 0xA0 + index)
  end
  local withdraw = PcStorageState.new(openOptions(full, 1, "wide"))
  storePartyMon(full, 0, 0, 4)
  touchDownAt(withdraw, PcStorageGeometry.boxSlotRect(4), "p")
  Assert.equal(withdraw:_view().message.id, 39, "a full party prints the party-full hint")
  withdraw:dispose()
end

function T.stylus_tray_drag_drops_a_box_mon_onto_a_thumbnail_and_returns_to_the_tray()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "box_tab" } })
  Assert.equal(assert(state:_view().boxTray).mode, "box", "the Move tray opens")
  touchDownAt(state, PcStorageGeometry.boxSlotRect(4), "pen")
  Assert.equal(state:status().phase, "carry", "the tray keeps the box grid draggable")
  local rect = PcStorageGeometry.trayDropRect(2, false)
  local toX, toY = rect.x + rect.width / 2, rect.y + rect.height / 2
  state:updateFixed({ dragMoveTo(state, toX, toY, "pen") })
  state:updateFixed({ dragReleaseAt(state, toX, toY, "pen") })
  Assert.notNil(mons:boxMon(2, 0), "the drop lands in the thumbnail's box")
  Assert.isNil(mons:boxMon(0, 4), "the source cell empties")
  local returnedView, returnedPlan = state:_view(), state._session:plan()
  Assert.equal(
    assert(returnedView.boxTray).mode,
    "box",
    "a committed tray drop returns to the tray input"
  )
  Assert.equal(returnedView.tray, "right", "the right panel stays open after the drop")
  Assert.equal(returnedView.cursor.layout, "tray", "the tray layout keeps input")
  Assert.equal(touchableCount(state, "box:"), 30, "the box grid stays live behind the strip")
  Assert.equal(touchableCount(state, "party:"), 6, "the open party panel keeps its touch targets")

  state:dispose()

  -- Dropping back on the source resumes the tray instead of closing it.
  local held = monService()
  storePartyMon(held, 0, 0, 4)
  local back = PcStorageState.new(openOptions(held, 2, "wide"))
  back:updateFixed({ { type = "box_tab" } })
  local bx, by = boxCenter(4)
  touchDownAt(back, PcStorageGeometry.boxSlotRect(4), "pen")
  back:updateFixed({ dragReleaseAt(back, bx, by, "pen") })
  Assert.equal(assert(back:_view().boxTray).mode, "box", "a drop-back keeps the tray open")
  Assert.notNil(held:boxMon(0, 4), "the mon stays in its cell")
  Assert.isNil(back:status().carry)
  back:dispose()
end

function T.mapped_party_touch_owns_the_hit_area_over_the_box_grid()
  local mons = monService()
  storePartyMon(mons, 0, 0, 7)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "party" } })
  local plan = state._session:plan()
  local mapped = plan.mapInput({ type = "pointer_down", pointerId = "touch", x = 32, y = 58 }, state:_view(), plan)
  Assert.equal(mapped.type, "storage_pointer_down")
  Assert.deepEqual(
    MenuSurface.hitTest(plan.content.menuPlan, 32, 58).action.address,
    { kind = "party", slot = 0 },
    "the party panel owns the overlap above the box grid"
  )
  state:updateFixed({ mapped })
  Assert.deepEqual(state:status().carry.source, { kind = "party", slot = 0 })
  state:dispose()
end

function T.move_box_tray_keeps_box_and_right_party_targets_mapped()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", slot = 4 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  local view, plan = state:_view(), state._session:plan()
  Assert.equal(view.tray, "right", "the box-side tray raises the right party panel")
  Assert.equal(touchableCount(state, "box:"), 30)
  Assert.equal(touchableCount(state, "party:"), 6)
  local hit = assert(planTarget(state, "box:0:4"))
  local mapped = plan.mapInput({
    type = "pointer_down",
    pointerId = "touch",
    x = hit.hitRect.x + hit.hitRect.width / 2,
    y = hit.hitRect.y + hit.hitRect.height / 2,
  }, view, plan)
  Assert.equal(mapped.type, "storage_pointer_down")
  Assert.deepEqual(
    MenuSurface.hitTest(plan.content.menuPlan, hit.hitRect.x + 2, hit.hitRect.y + 2).action.address,
    { kind = "box", box = 0, slot = 4 }
  )
  local partyHit = assert(planTarget(state, "party:0"))
  local mappedParty = plan.mapInput({
    type = "pointer_down",
    pointerId = "touch-party",
    x = partyHit.hitRect.x + partyHit.hitRect.width / 2,
    y = partyHit.hitRect.y + partyHit.hitRect.height / 2,
  }, view, plan)
  Assert.equal(mappedParty.type, "storage_pointer_down")
  Assert.deepEqual(
    MenuSurface.hitTest(plan.content.menuPlan, partyHit.hitRect.x + 2, partyHit.hitRect.y + 2).action.address,
    { kind = "party", slot = 0 }
  )
  state:updateFixed({ { type = "cancel" } })
  Assert.isNil(state:status().carry)
  Assert.isNil(state:_view().boxTray, "cancelling a button-origin hold closes the tray")
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", slot = 4 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  Assert.notNil(state:status().carry, "the MOVE row picks the mon back up")
  Assert.equal(state:_view().tray, "right", "reopening restores its visible party destination")
  state:dispose()
end

function T.party_drop_rects_follow_the_staggered_source_columns()
  for _, side in ipairs({ "left", "right" }) do
    for slot = 0, 5 do
      local rect = PcStorageGeometry.partyDropRect(slot, side)
      local row = math.floor(slot / 2)
      local x = side == "left" and (slot % 2 == 0 and 26 or 62) or (slot % 2 == 0 and 178 or 214)
      local y = 58 + row * 32 + (slot % 2) * 8
      Assert.deepEqual(rect, { x = x, y = y, width = 32, height = 23 })
    end
  end
end

function T.deposit_selector_cancel_restores_the_party_action_address()
  local mons = monService()
  addPartyMon(mons, 0x66778899)
  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  state:updateFixed({ { type = "confirm" }, { type = "confirm" } })
  Assert.equal(assert(state:_view().boxTray).mode, "deposit")
  state:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(state:status().focus, { domain = "party", slot = 0 })
  Assert.deepEqual(state:status().menu.address, { kind = "party", slot = 0 })
  state:updateFixed({ { type = "action", action = "deposit" } })
  Assert.equal(assert(state:_view().boxTray).mode, "deposit", "the restored party action can reopen its selector")
  local cancelRect = { x = 192, y = 168, width = 64, height = 24 }
  local cancelTarget =
    assert(planTarget(state, "bottom:box_tray_cancel"), "the deposit selector admits its cancel target")
  Assert.deepEqual(cancelTarget.hitRect, cancelRect, "the cancel target keeps the tray EXIT geometry")
  local partyBefore = mons:partyMon(0)
  rawPointerAt(state, cancelRect, "pen")
  Assert.isNil(state:_view().boxTray, "tapping EXIT closes the deposit selector")
  Assert.deepEqual(state:status().focus, { domain = "party", slot = 0 })
  Assert.deepEqual(state:status().menu.address, { kind = "party", slot = 0 })
  Assert.deepEqual(mons:partyMon(0), partyBefore, "the pointer cancel moves no custody")
  Assert.equal(mons:partyCount(), 2)
  Assert.isNil(mons:boxMon(0, 0), "the pointer cancel deposits nothing")
  state:dispose()
end

function T.refused_pointer_drop_clears_drag_and_returns_the_source()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "party" } })
  local pressRect = assert(planTarget(state, "party:0")).hitRect
  touchDownAt(state, pressRect, "pen")
  Assert.notNil(state:status().visualView.drag)
  local x, y = boxCenter(0)
  state:updateFixed({ dragReleaseAt(state, x, y, "pen") })
  Assert.isNil(state:status().carry)
  Assert.isNil(state:status().visualView.drag)
  Assert.isNil(state._hint)
  Assert.equal(mons:partyCount(), 1)
  Assert.isNil(mons:boxMon(0, 0))
  state:dispose()

  local cancelled = PcStorageState.new(openOptions(mons, 2, "wide"))
  cancelled:updateFixed({ { type = "party" } })
  local cancelRect = assert(planTarget(cancelled, "party:0")).hitRect
  touchDownAt(cancelled, cancelRect, "pen-cancel")
  cancelled:updateFixed({ { type = "cancel" } })
  Assert.isNil(cancelled:status().carry)
  Assert.isNil(cancelled:status().visualView.drag)
  Assert.isNil(cancelled._hint)
  Assert.equal(cancelled:_view().tray, "left", "cancel restores the panel that held the source")
  cancelled:dispose()
end

function T.pc_party_preparation_rejects_sparse_replacement_before_copying()
  local mons = monService()
  local first, second = mons:partyMon(0), mons:partyMon(0)
  second.personality = second.personality + 1
  local ok = pcall(function()
    mons:preparePcChanges({
      partyRevision = mons:partyRevision(),
      boxRevision = mons:boxRevision(),
    }, { party = { [1] = first, [2] = second, [4] = first } })
  end)
  Assert.isFalse(ok, "sparse roster replacement is rejected before ipairs can truncate it")
  Assert.equal(mons:partyCount(), 1)
  Assert.deepEqual(mons:partyMon(0), first)
end

function T.move_tray_rejects_its_own_active_box_without_releasing_the_mon()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local original = mons:boxMon(0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", slot = 4 } },
    { type = "confirm" },
    { type = "confirm" },
    { type = "box_tray_select", column = 0 },
    { type = "confirm" },
  })
  Assert.equal(state:status().lastAction.reason, "active_box")
  Assert.notNil(state:status().carry, "the refused thumbnail leaves the mon held")
  Assert.equal(assert(state:_view().boxTray).mode, "box", "the tray remains open for another destination")
  Assert.deepEqual(mons:boxMon(0, 4), original)
  Assert.equal(mons:partyCount(), 1)
  state:dispose()
end

-- BOX LIST / SWITCH: A on an occupied box or party cell picks the mon up
-- directly (PCBox_PickUpTrayMon plays BOX02 with no menu); an empty cell
-- does nothing.
function T.box_tray_button_press_on_an_occupied_cell_picks_up_without_a_menu()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "box_tab" } })
  Assert.equal(state._grid:layoutName(), "tray", "the tab opens the tray layout")
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } } })
  state:updateFixed({ { type = "confirm" } })
  Assert.isNil(state:status().menu, "tray confirm opens no action list")
  local carry = assert(state:status().carry, "tray confirm picks the mon up")
  Assert.equal(carry.kind, "mon")
  Assert.deepEqual(carry.source, { kind = "box", box = 0, slot = 4 })
  Assert.equal(state:status().phase, "carry")
  state:dispose()

  local empty = PcStorageState.new(openOptions(mons, 2, "wide"))
  empty:updateFixed({ { type = "box_tab" } })
  empty:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 9 } } })
  empty:updateFixed({ { type = "confirm" } })
  Assert.isNil(empty:status().carry, "tray confirm on an empty cell picks nothing up")
  Assert.isNil(empty:status().menu, "tray confirm on an empty cell opens no list")
  empty:dispose()
end

-- Item mode: A on an occupied tray cell lifts the held item (BOX02) and
-- leaves an item-less mon where it is.
function T.box_tray_button_press_in_item_mode_lifts_only_held_items()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4, "POTION")
  local state = PcStorageState.new(openOptions(mons, 3, "wide"))
  state:updateFixed({ { type = "box_tab" } })
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } } })
  state:updateFixed({ { type = "confirm" } })
  Assert.isNil(state:status().menu, "tray confirm opens no item list")
  local carry = assert(state:status().carry, "tray confirm lifts the held item")
  Assert.equal(carry.kind, "items")
  Assert.deepEqual(carry.source, { kind = "box", box = 0, slot = 4 })
  state:dispose()

  local plain = monService()
  storePartyMon(plain, 0, 0, 4)
  local bare = PcStorageState.new(openOptions(plain, 3, "wide"))
  bare:updateFixed({ { type = "box_tab" } })
  bare:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } } })
  bare:updateFixed({ { type = "confirm" } })
  Assert.isNil(bare:status().carry, "an item-less mon stays in its cell")
  Assert.isNil(bare:status().menu, "an item-less mon opens no list")
  bare:dispose()
end

-- Sprites live on the pixel grid: fractional stylus points floor to integer
-- logical coordinates before the drag stores them.
function T.drag_positions_snap_to_the_pixel_grid()
  local mons = monService()
  addPartyMon(mons, 0x1234)
  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  local rect = PcStorageGeometry.partySlotRect(0, "left")
  local x, y = rect.x + rect.width / 2 + 0.5, rect.y + rect.height / 2 + 0.7
  touchDownAt(state, rect, "pen")
  local drag = assert(state:status().visualView.drag, "the touch starts a drag")
  Assert.equal(drag.x, math.floor(x), "the touch point floors")
  Assert.equal(drag.y, math.floor(y), "the touch point floors")
  state:updateFixed({ dragMoveTo(state, x + 10.9, y + 20.2, "pen") })
  drag = assert(state:status().visualView.drag, "the drag follows the stylus")
  Assert.equal(drag.x, math.floor(x + 10.9), "drag moves floor")
  Assert.equal(drag.y, math.floor(y + 20.2), "drag moves floor")
  state:dispose()
end

-- Exit and message cues: B opens Continue with DECIDE, confirming the exit
-- prompt plays LOGOFF, and dismissing a result message plays DECIDE.
function T.exit_and_message_cues_follow_the_source()
  local mons = monService()
  local cues = {}
  local options = openOptions(mons, 1, "wide")
  options.audio = {
    play = function(name)
      cues[#cues + 1] = name
    end,
  }
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "cancel" } })
  Assert.equal(state:_view().message.id, 12, "B asks whether to continue")
  Assert.equal(cues[#cues], "SEQ_SE_DP_DECIDE", "opening Continue plays DECIDE")
  state:updateFixed({ { type = "confirm" } })
  Assert.isTrue(state:isActive(), "Yes continues")
  state:updateFixed({ { type = "return" } })
  Assert.equal(state:_view().message.id, 11, "RETURN asks to exit")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(cues[#cues], "SEQ_SE_DP_PC_LOGOFF", "confirming the exit plays LOGOFF")
  Assert.isFalse(state:isActive(), "Yes leaves")
  state:dispose()

  -- A result message dismisses with DECIDE: the refused deposit's line
  -- clears on the cancel, which then closes the restored list.
  local depositOptions = openOptions(monService(), 0, "wide")
  depositOptions.audio = options.audio
  local refused = PcStorageState.new(depositOptions)
  refused:updateFixed({ { type = "confirm" } })
  refused:updateFixed({ { type = "confirm" } })
  Assert.equal(refused:_view().message.id, 6, "the refusal prints its line")
  local before = #cues
  refused:updateFixed({ { type = "cancel" } })
  Assert.equal(cues[before + 1], "SEQ_SE_DP_DECIDE", "dismissing the line plays DECIDE")
  Assert.equal(cues[before + 2], "SEQ_SE_DP_SELECT", "the cancel then closes the list")
  Assert.isNil(refused:status().menu, "the list closes after its line dismisses")
  refused:dispose()
end

-- Row-edge D-pad wraps step one box across pages (tray thumbnails and the
-- box menu) or one wallpaper across its 24 entries, staying on the page.
function T.row_edge_wraps_step_one_box_or_wallpaper_across_pages()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local count = mons:boxCount()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "box_tab" } })
  state:updateFixed({ { type = "box_tray_select", column = 0 } })
  Assert.equal(state._grid:index(), 37, "the touch selects the current thumbnail")
  for _ = 1, 5 do
    state:updateFixed({ { type = "navigate", direction = "right" } })
  end
  Assert.equal(state._grid:index(), 42, "five rights reach the last thumbnail")
  Assert.equal(state._trayBox, 5, "the cursor names its box")
  state:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(state._grid:index(), 37, "right from the last thumbnail wraps the row")
  Assert.equal(state._trayBox, 6, "the wrap steps one box forward")
  state:updateFixed({ { type = "navigate", direction = "left" } })
  Assert.equal(state._grid:index(), 42, "left from the first thumbnail wraps back")
  Assert.equal(state._trayBox, 5, "the wrap steps one box back")
  state:dispose()

  local menu = PcStorageState.new(openOptions(mons, 1, "wide"))
  menu:updateFixed({ { type = "box_title" } })
  Assert.equal(menu._grid:layoutName(), "boxMenu")
  menu:updateFixed({ { type = "navigate", direction = "left" } })
  Assert.equal(menu._grid:index(), 5, "left from the first thumbnail wraps the row")
  Assert.equal(menu._trayBox, count - 1, "the wrap steps to the last box")
  menu:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(menu._grid:index(), 0)
  Assert.equal(menu._trayBox, 0, "the wrap steps back to the first box")
  menu:dispose()

  local walls = PcStorageState.new(openOptions(mons, 1, "wide"))
  walls:updateFixed({ { type = "box_title" } })
  walls:updateFixed({ { type = "action", action = "wallpaper" } })
  walls:updateFixed({
    { type = "navigate", direction = "right" },
    { type = "navigate", direction = "right" },
    { type = "navigate", direction = "right" },
  })
  Assert.equal(walls:status().editor.selected, 3, "three rights reach the last swatch")
  walls:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(walls._grid:index(), 0, "right from the last swatch wraps the row")
  Assert.equal(walls:status().editor.selected, 4, "the wrap steps one wallpaper forward")
  walls:updateFixed({ { type = "navigate", direction = "left" } })
  Assert.equal(walls._grid:index(), 3, "left from the first swatch wraps back")
  Assert.equal(walls:status().editor.selected, 3, "the wrap steps one wallpaper back")
  walls:dispose()
end

-- Nidoran (either sex) shows no gender symbol: the species name already
-- carries it (the source clears showGender for both Nidoran).
function T.nidoran_info_hides_the_redundant_gender_symbol()
  -- The sexes ride a local catalog extension so the shared fixture keeps
  -- its exact species set.
  local function copy(value)
    if type(value) ~= "table" then
      return value
    end
    local out = {}
    for key, child in pairs(value) do
      out[key] = copy(child)
    end
    return out
  end
  local root = CatalogFixture.buildAssetRoot()
  local template = assert(root.species.CHIKORITA)
  for _, spec in ipairs({
    { key = "NIDORAN_F", nativeId = 29, name = "NIDORAN F", genderRatio = 254 },
    { key = "NIDORAN_M", nativeId = 32, name = "NIDORAN M", genderRatio = 0 },
  }) do
    local record = copy(template)
    record.nativeId, record.name, record.genderRatio = spec.nativeId, spec.name, spec.genderRatio
    record.forms[0].types = { "poison" }
    root.species[spec.key] = record
  end
  Assert.isTrue(MonAssetSchema.assertCatalog(root))
  local catalog = MonCatalog.new(root, CatalogFixture.makeItemCatalog())
  local mons = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0x12345678):capture(), nil, nil),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0x87654321, catalog)
  Assert.isTrue(mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))))
  local nidoran = factory:createNormal(CatalogFixture.normalRequest({ species = "NIDORAN_F" }))
  nidoran.nickname = nil
  assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = nidoran } } })).publish()
  local boxed = mons:partyMon(0)
  assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 4, mon = boxed } } })).publish()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } } })
  Assert.isNil(state:_view().info.gender, "Nidoran shows no gender symbol")
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } } })
  Assert.notNil(state:_view().info.gender, "other species keep their symbol")
  state:dispose()
end

-- The title arrows switch boxes on fresh presses only: a held repeat never
-- auto-switches (the source reads newKeys).
function T.title_arrows_ignore_held_repeats()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  state:updateFixed({ { type = "storage_target", target = { kind = "box", slot = 0 } } })
  state:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(state._grid:kind(), "title", "up from the top row reaches the title")
  state:updateFixed({ { type = "navigate", direction = "right", ["repeat"] = true } })
  Assert.equal(state:status().activeBox, 0, "a held repeat never switches boxes")
  state:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(state:status().activeBox, 1, "a fresh press switches boxes")
  state:dispose()
end

-- Y opens SUMMARY where the plate shows: an occupied tray cell summaries
-- its mon, with nothing to show elsewhere.
function T.y_shortcut_opens_summary_where_the_plate_shows()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local cues = {}
  local options = openOptions(mons, 2, "wide")
  options.audio = {
    play = function(name)
      cues[#cues + 1] = name
    end,
  }
  options.childFactories = {
    summary = function()
      return {
        updateFixed = function() end,
        takeIntent = function() end,
        takeResult = function() end,
        status = function()
          return {}
        end,
        dispose = function() end,
      }
    end,
  }
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "box_tab" } })
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } } })
  state:updateFixed({ { type = "button", button = "y" } })
  Assert.equal(state:status().childKind, "summary", "Y summaries the occupied cell")
  Assert.equal(cues[#cues], "SEQ_SE_DP_DECIDE", "the shortcut confirms with DECIDE")
  state:dispose()

  local bare = PcStorageState.new(openOptions(mons, 2, "wide"))
  bare:updateFixed({ { type = "box_tab" } })
  bare:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 9 } } })
  bare:updateFixed({ { type = "button", button = "y" } })
  Assert.isNil(bare:status().childKind, "Y on an empty cell opens nothing")
  bare:dispose()
end

-- The box menu's CHANGE BOX title answers touch; A on the current box's
-- thumbnail always moves to the title with DECIDE; Change Box lands the
-- cursor on the current thumbnail, never the hidden plate.
function T.box_menu_title_touch_and_thumbnail_confirm_follow_the_source()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  state:updateFixed({ { type = "box_title" } })
  Assert.equal(state._grid:layoutName(), "boxMenu", "the title opens the box menu")
  local plan = state._session:plan()
  local mapped = plan.mapInput({ type = "pointer_down", pointerId = "title-touch", x = 200, y = 80 }, state:_view(), plan)
  Assert.equal(mapped.type, "storage_pointer_down")
  Assert.deepEqual(
    MenuSurface.hitTest(plan.content.menuPlan, 200, 80).action.event,
    { type = "box_menu_title" },
    "the CHANGE BOX title is touchable"
  )
  state:updateFixed({ assert(mapped) })
  Assert.equal(state._grid:index(), 8, "the title touch lands on the title")
  -- A on the current box's thumbnail moves to the title with DECIDE.
  local cues = {}
  state._audio = {
    play = function(name)
      cues[#cues + 1] = name
    end,
  }
  state:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(state._grid:index(), 0, "up from the title reaches the current thumbnail")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(cues[#cues], "SEQ_SE_DP_DECIDE", "the current thumbnail confirms with DECIDE")
  Assert.equal(state._grid:index(), 8, "the thumbnail confirm moves to the title")
  state:dispose()
end

function T.change_box_lands_on_the_current_thumbnail()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "box_tab" } })
  state:updateFixed({ { type = "box_tray_page", delta = 1 } })
  local column = state._trayBox % PcStorageGeometry.TRAY_PAGE_SIZE
  state:updateFixed({ { type = "box_tray_change" } })
  Assert.equal(state:status().activeBox, state._trayBox, "Change Box switches to the staged box")
  Assert.equal(
    state._grid:index(),
    37 + column,
    "the cursor lands on the current thumbnail, not the hidden plate"
  )
  state:dispose()
end

-- GIVE on an Egg refuses before the Bag opens: the egg check runs before
-- the held-item picker child.
function T.give_item_on_an_egg_refuses_before_opening_the_bag()
  local mons = monService()
  local egg = mons:partyMon(0)
  egg.isEgg = true
  assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 0, mon = egg } })).publish()
  storePartyMon(mons, 0, 0, 4)
  local cues = {}
  local options = openOptions(mons, 3, "wide")
  options.audio = {
    play = function(name)
      cues[#cues + 1] = name
    end,
  }
  local state = PcStorageState.new(options)
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "action", action = "giveItem" },
  })
  Assert.isNil(state:status().childKind, "the Bag never opens for an Egg")
  Assert.equal(state:status().lastAction.reason, "egg", "the Egg refuses the give")
  Assert.equal(cues[#cues], "SEQ_SE_DP_BOX03", "the refusal plays the error cue")
  Assert.deepEqual(state:status().menu.actions, { "giveItem" }, "the refusal restores the item list")
  state:dispose()
end

-- Two marking taps queued in one batch both toggle: toggling a bit
-- in the draft does not stale the next admitted editor press.
function T.marking_taps_in_one_batch_toggle_both_bits()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "action", action = "markings" },
  })
  Assert.equal(state:status().phase, "editor")
  local firstX, firstY = hostPointForRect(state, PcStorageGeometry.markingRect(0))
  local secondX, secondY = hostPointForRect(state, PcStorageGeometry.markingRect(2))
  state:updateFixed({
    { type = "pointer_down", pointerId = "pen-a", x = firstX, y = firstY },
    { type = "pointer_up", pointerId = "pen-a", x = firstX, y = firstY },
    { type = "pointer_down", pointerId = "pen-b", x = secondX, y = secondY },
    { type = "pointer_up", pointerId = "pen-b", x = secondX, y = secondY },
  })
  Assert.equal(state:status().editor.mask, 5, "both same-batch marking taps toggle the draft")
  rawPointerAt(state, assert(planTarget(state, "editor:marking:ok")).hitRect, "marking-ok")
  Assert.equal(assert(mons:boxMon(0, 4)).markings, 5, "OK persists both toggled bits")
  state:dispose()
end

-- The desktop mouse reuses one pointer id for every click: repeated
-- marking taps, OK, and a reopened Cancel all land from "mouse:1",
-- in separate ticks and within one batch. A release the editor
-- consumes must never suppress the next click from that id.
function T.marking_editor_accepts_repeated_clicks_from_one_pointer_id()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "action", action = "markings" },
  })
  Assert.equal(state:status().phase, "editor")
  rawPointerAt(state, PcStorageGeometry.markingRect(0), "mouse:1")
  Assert.equal(state:status().editor.mask, 1, "the first mouse click toggles bit 0")
  rawPointerAt(state, PcStorageGeometry.markingRect(2), "mouse:1")
  Assert.equal(state:status().editor.mask, 5, "the second mouse click (separate tick) toggles bit 2")
  local firstX, firstY = hostPointForRect(state, PcStorageGeometry.markingRect(1))
  local secondX, secondY = hostPointForRect(state, PcStorageGeometry.markingRect(3))
  state:updateFixed({
    { type = "pointer_down", pointerId = "mouse:1", x = firstX, y = firstY },
    { type = "pointer_up", pointerId = "mouse:1", x = firstX, y = firstY },
    { type = "pointer_down", pointerId = "mouse:1", x = secondX, y = secondY },
    { type = "pointer_up", pointerId = "mouse:1", x = secondX, y = secondY },
  })
  Assert.equal(state:status().editor.mask, 15, "two same-batch clicks from mouse:1 both toggle")
  rawPointerAt(state, assert(planTarget(state, "editor:marking:ok")).hitRect, "mouse:1")
  Assert.equal(assert(mons:boxMon(0, 4)).markings, 15, "OK from mouse:1 persists the draft")
  Assert.equal(state:status().phase, "menu", "OK returns to the action list")
  state:updateFixed({ { type = "action", action = "markings" } })
  Assert.equal(state:status().phase, "editor", "the editor reopens")
  rawPointerAt(state, PcStorageGeometry.markingRect(4), "mouse:1")
  Assert.equal(state:status().editor.mask, 31, "the reopened editor accepts mouse:1 clicks")
  rawPointerAt(state, assert(planTarget(state, "editor:marking:cancel")).hitRect, "mouse:1")
  Assert.equal(assert(mons:boxMon(0, 4)).markings, 15, "Cancel from mouse:1 discards the draft")
  Assert.equal(state:status().phase, "menu", "Cancel returns to the action list")
  state:dispose()
end

-- Markings OK/Cancel return to the action list they came from (MARKING row
-- highlighted), with OK playing DECIDE and Cancel playing SELECT.
function T.markings_ok_and_cancel_return_to_the_action_list()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local cues = {}
  local options = openOptions(mons, 2, "wide")
  options.audio = {
    play = function(name)
      cues[#cues + 1] = name
    end,
  }
  local state = PcStorageState.new(options)
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "action", action = "markings" },
  })
  Assert.equal(state:status().phase, "editor")
  state:updateFixed({
    { type = "navigate", direction = "down" },
    { type = "navigate", direction = "down" },
    { type = "navigate", direction = "down" },
  })
  Assert.equal(state._grid:index(), 6, "three downs reach the OK plate")
  local decided = #cues
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(cues[#cues], "SEQ_SE_DP_DECIDE", "markings OK plays DECIDE")
  Assert.equal(state:status().phase, "menu", "OK returns to the action list")
  Assert.deepEqual(
    state:status().menu.actions,
    { "move", "summary", "heldItems", "markings", "release" },
    "OK restores the menu"
  )
  Assert.equal(state._grid:index(), 39, "the cursor returns to the MARKING row")
  Assert.isTrue(#cues == decided + 1, "OK plays no extra cue")
  state:updateFixed({ { type = "action", action = "markings" } })
  Assert.equal(state:status().phase, "editor")
  local selected = #cues
  state:updateFixed({ { type = "cancel" } })
  Assert.equal(cues[#cues], "SEQ_SE_DP_SELECT", "markings Cancel plays SELECT")
  Assert.equal(state:status().phase, "menu", "Cancel returns to the action list")
  Assert.deepEqual(
    state:status().menu.actions,
    { "move", "summary", "heldItems", "markings", "release" },
    "Cancel restores the menu"
  )
  Assert.equal(state._grid:index(), 39, "the cursor returns to the MARKING row")
  Assert.isTrue(#cues == selected + 1, "Cancel plays no extra cue")
  -- The painted OK/Cancel plates are touch targets too (the source grid's
  -- marking nodes 6 and 7), with the same cues and returns as the buttons.
  -- Each tap's cue is measured as a delta from just before the tap (the
  -- action that opened the editor already played DECIDE), and OK must
  -- persist the toggled bit while Cancel discards its toggle.
  state:updateFixed({ { type = "action", action = "markings" } })
  Assert.equal(state:status().phase, "editor")
  state:updateFixed({ { type = "navigate", direction = "down" }, { type = "confirm" } })
  Assert.equal(state:status().editor.mask, 4, "setup: bit 2 is toggled in the draft")
  local okCues = #cues
  rawPointerAt(state, { x = 178, y = 130, width = 67, height = 27 }, "marking-ok")
  Assert.isTrue(#cues == okCues + 1, "tapping OK plays exactly one cue")
  Assert.equal(cues[#cues], "SEQ_SE_DP_DECIDE", "tapping OK plays DECIDE")
  Assert.equal(assert(mons:boxMon(0, 4)).markings, 4, "tapping OK persists the toggled bit")
  Assert.equal(state:status().phase, "menu", "tapping OK returns to the action list")
  state:updateFixed({ { type = "action", action = "markings" } })
  Assert.equal(state:status().phase, "editor")
  state:updateFixed({
    { type = "navigate", direction = "down" },
    { type = "navigate", direction = "right" },
    { type = "confirm" },
  })
  Assert.equal(state:status().editor.mask, 12, "setup: bit 3 is toggled in the draft")
  local cancelCues = #cues
  rawPointerAt(state, { x = 178, y = 162, width = 67, height = 27 }, "marking-cancel")
  Assert.isTrue(#cues == cancelCues + 1, "tapping Cancel plays exactly one cue")
  Assert.equal(cues[#cues], "SEQ_SE_DP_SELECT", "tapping Cancel plays SELECT")
  Assert.equal(assert(mons:boxMon(0, 4)).markings, 4, "tapping Cancel discards the toggled bit")
  Assert.equal(state:status().phase, "menu", "tapping Cancel returns to the action list")
  Assert.equal(state._grid:index(), 39, "a tapped Cancel returns to the MARKING row")
  state:dispose()
end

-- Touching MOVE opens the box tray without picking up (moveWithButtons=0):
-- the tray input starts at the source cell with nothing held, and a later
-- button press picks the mon up from there.
function T.touching_move_opens_the_tray_without_picking_up()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
  })
  Assert.notNil(state:status().menu, "the list opens first")
  state:updateFixed({ { type = "action", action = "move" } })
  Assert.isNil(state:status().carry, "touching MOVE picks nothing up")
  Assert.isNil(state:status().menu, "touching MOVE closes the list")
  Assert.equal(assert(state:_view().boxTray).mode, "box", "touching MOVE opens the tray")
  Assert.equal(state:_view().tray, "right", "the tray opens beside the panel")
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 4 })
  Assert.equal(state:status().phase, "browse", "nothing held means browse phase")
  state:updateFixed({ { type = "confirm" } })
  Assert.notNil(state:status().carry, "a button press picks the mon up from the tray")
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 7 } },
    { type = "confirm" },
  })
  Assert.isNil(mons:boxMon(0, 4), "the touch-opened tray drops normally")
  Assert.notNil(mons:boxMon(0, 7))
  state:dispose()
end

-- A refused release and a cancelled confirmation both return to the action
-- menu they came from, with the cursor back on its first row.
function T.release_refusal_and_cancel_return_to_the_action_menu()
  local mons = monService()
  local egg = mons:partyMon(0)
  egg.isEgg = true
  assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 0, mon = egg } })).publish()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "action", action = "release" },
  })
  Assert.equal(state:status().phase, "menu", "an egg refusal returns to the action list")
  Assert.deepEqual(
    state:status().menu.actions,
    { "move", "summary", "heldItems", "markings", "release" },
    "the refusal restores the menu"
  )
  Assert.equal(state._grid:index(), 40, "the cursor returns to the RELEASE row")
  state:dispose()

  local releasable = monService()
  storePartyMon(releasable, 0, 0, 4)
  local confirm = PcStorageState.new(openOptions(releasable, 2, "wide"))
  confirm:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "action", action = "release" },
  })
  Assert.equal(confirm:status().releaseCheck.outcome, "confirm")
  confirm:updateFixed({ { type = "cancel" } })
  Assert.equal(confirm:status().phase, "menu", "cancelling the prompt returns to the action list")
  Assert.deepEqual(
    confirm:status().menu.actions,
    { "move", "summary", "heldItems", "markings", "release" },
    "the cancel restores the menu"
  )
  Assert.equal(confirm._grid:index(), 40, "the cursor returns to the RELEASE row")
  confirm:dispose()
end

-- A button-origin MOVE drop closes the tray (moveWithButtons != 0 in
-- PCBox_State_EndTrayHoldingDrop): the mon moves and the cursor returns to
-- the source cell in browse input. Touch-origin tray pickups stay in the
-- tray (covered by the stylus tray tests).
function T.tray_drop_keeps_the_tray_open_with_the_panel()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  Assert.equal(state:status().phase, "carry", "the MOVE row puts the mon on the hand")
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 7 } },
    { type = "confirm" },
  })
  Assert.isNil(state:status().carry, "the drop ends the hold")
  Assert.isNil(state:status().menu, "a button drop opens no list")
  Assert.isNil(state:_view().boxTray, "a button-origin drop closes the tray")
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 4 }, "the cursor returns to the source cell")
  Assert.isNil(mons:boxMon(0, 4), "the source cell empties")
  Assert.notNil(mons:boxMon(0, 7), "the drop cell holds the mon")
  state:dispose()

  local same = PcStorageState.new(openOptions(mons, 2, "wide"))
  same:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 7 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  same:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 7 } },
    { type = "confirm" },
  })
  Assert.isNil(same:status().carry, "a cancelled drop ends the hold")
  Assert.isNil(same:_view().boxTray, "a cancelled button-origin drop closes the tray")
  Assert.deepEqual(same:status().focus, { domain = "box", slot = 7 })
  Assert.notNil(mons:boxMon(0, 7), "a cancelled drop moves nothing")
  same:dispose()
end

-- B while holding a button-origin carry puts the mon back and closes the
-- tray (ResumeBoxTrayInput with moveWithButtons != 0), cursor on the
-- source cell.
function T.cancel_while_holding_returns_the_mon_without_closing_the_tray()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  Assert.equal(state:status().phase, "carry")
  state:updateFixed({ { type = "cancel" } })
  Assert.isNil(state:status().carry, "cancel puts the held mon back")
  Assert.isNil(state:_view().boxTray, "cancel closes the tray a button MOVE opened")
  Assert.deepEqual(state:status().focus, { domain = "box", slot = 4 })
  Assert.notNil(mons:boxMon(0, 4), "cancel moves nothing")
  state:dispose()
end

-- SWITCH then EXIT shifts the panel back left instead of closing the
-- drawer: the cursor lands on the first party cell.
function T.switch_then_exit_shifts_the_panel_back_left()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "party" } })
  Assert.equal(state:_view().tray, "left")
  state:updateFixed({ { type = "box_tray_open" } })
  Assert.equal(state:_view().tray, "right", "SWITCH shifts the panel right beside the tray")
  state:updateFixed({ { type = "box_tray_cancel" } })
  Assert.isNil(state:_view().boxTray, "EXIT closes the tray strip")
  Assert.equal(state:_view().tray, "left", "EXIT shifts the panel back left")
  Assert.deepEqual(state:status().focus, { domain = "party", slot = 0 })
  state:dispose()
end

-- Opening the tray starts on the source slot, never the thumbnail: tab and
-- SWITCH begin on slot 0, the MOVE row on the held mon's cell.
function T.opening_the_tray_starts_on_the_source_slot_not_the_thumbnail()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local tab = PcStorageState.new(openOptions(mons, 2, "wide"))
  tab:updateFixed({ { type = "box_tab" } })
  Assert.equal(tab._grid:layoutName(), "tray")
  Assert.equal(tab._grid:index(), 0, "the tab starts on slot 0")
  tab:dispose()

  local held = PcStorageState.new(openOptions(mons, 2, "wide"))
  held:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  Assert.equal(held._grid:layoutName(), "tray")
  Assert.equal(held._grid:index(), 4, "the MOVE row starts on the held mon's cell")
  held:dispose()
end

-- PARTY and the tray tab play OPEN7; panel and tray EXIT play CLOSE7.
function T.panel_and_tray_buttons_play_the_source_open_close_cues()
  local mons = monService()
  local cues = {}
  local options = openOptions(mons, 2, "wide")
  options.audio = {
    play = function(name)
      cues[#cues + 1] = name
    end,
  }
  local state = PcStorageState.new(options)
  local mark = #cues
  state:updateFixed({ { type = "party" } })
  Assert.equal(cues[#cues], "SEQ_SE_DP_OPEN7", "the PARTY button plays OPEN7")
  state:updateFixed({ { type = "tray_close" } })
  Assert.equal(cues[#cues], "SEQ_SE_DP_CLOSE7", "the panel EXIT plays CLOSE7")
  state:updateFixed({ { type = "box_tab" } })
  Assert.equal(cues[#cues], "SEQ_SE_DP_OPEN7", "the tray tab plays OPEN7")
  state:updateFixed({ { type = "box_tray_cancel" } })
  Assert.equal(cues[#cues - 1], "SEQ_SE_DP_CLOSE7", "the tray EXIT plays CLOSE7")
  Assert.isTrue(#cues > mark, "the button cues played")
  state:dispose()
end

-- Tapping a party mon and releasing on its cell raises the panel and slides
-- in the action menu: the drawer never closes and the cursor never leaves
-- the party cell.
function T.tap_release_on_the_same_party_cell_reopens_its_list()
  local mons = monService()
  addPartyMon(mons, 0x1234)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "party" } })
  local rect = PcStorageGeometry.partySlotRect(0, "left")
  local x, y = rect.x + rect.width / 2, rect.y + rect.height / 2
  touchDownAt(state, rect, "pen")
  Assert.equal(state:status().phase, "carry", "touching the party mon starts its drag")
  state:updateFixed({ dragReleaseAt(state, x, y, "pen") })
  Assert.equal(state:status().phase, "menu", "releasing on the source cell slides the menu in")
  Assert.deepEqual(
    state:status().menu.actions,
    { "move", "summary", "heldItems", "markings", "release" },
    "the source cell reopens its action list"
  )
  Assert.deepEqual(state:status().focus, { domain = "party", slot = 0 })
  Assert.equal(state:_view().tray, "left", "the drawer stays open")
  Assert.equal(state._grid:layoutName(), "moveParty", "the cursor stays on the party cell")
  state:dispose()
end

-- A stylus drop in browse opens the move list on the destination: the menu
-- slides in with MOVE selected instead of returning to bare browse.
function T.stylus_drop_in_browse_opens_the_move_list()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ dragFrom(state, 4, "pen") })
  local toX, toY = boxCenter(7)
  state:updateFixed({ dragMoveTo(state, toX, toY, "pen") })
  state:updateFixed({ dragReleaseAt(state, toX, toY, "pen") })
  Assert.isNil(mons:boxMon(0, 4), "the source cell empties")
  Assert.notNil(mons:boxMon(0, 7), "the drop cell holds the mon")
  Assert.equal(state:status().phase, "menu", "the drop slides the move list in")
  Assert.deepEqual(
    state:status().menu.actions,
    { "move", "summary", "heldItems", "markings", "release" },
    "the destination opens the move list"
  )
  Assert.equal(state:status().menu.selected, 1, "MOVE is the highlighted entry")
  state:dispose()
end

-- The party-panel lowering latches: once the stylus leaves the band the
-- panel stays lowered (no flicker), and the drop targets the box grid even
-- if the stylus slides back over the panel.
function T.party_drag_lowering_latches_until_the_drop()
  local mons = monService()
  addPartyMon(mons, 0x1234)
  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  local rect = PcStorageGeometry.partySlotRect(0, "left")
  local x, y = rect.x + rect.width / 2, rect.y + rect.height / 2
  touchDownAt(state, rect, "pen")
  Assert.equal(state:_view().tray, "left")
  local toX, toY = boxCenter(5)
  state:updateFixed({ dragMoveTo(state, toX, toY, "pen") })
  Assert.equal(state:_view().tray, "left", "leaving the band never hides the panel")
  Assert.isTrue(state:_view().partyPanelLowered, "the panel lowers once")
  state:updateFixed({ dragMoveTo(state, x, y, "pen") })
  Assert.isTrue(state:_view().partyPanelLowered, "sliding back never raises the panel")
  state:updateFixed({ dragReleaseAt(state, toX, toY, "pen") })
  Assert.notNil(mons:boxMon(0, 5), "the lowered drop targets the box grid")
  state:dispose()
end

-- The top screen shows a Move/Item sub-panel only while the state has a
-- selection or a held mon: browsing with info set publishes no panel.
function T.storage_view_publishes_the_visible_info_panel()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } } })
  local browse = state:_view()
  Assert.notNil(browse.info, "the focused mon publishes info")
  Assert.isNil(browse.infoPanel, "browsing shows no sub-panel")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:_view().infoPanel, "moves", "the open list slides the Move panel in")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:_view().infoPanel, "moves", "the held mon keeps the Move panel")
  state:dispose()

  local items = PcStorageState.new(openOptions(mons, 3, "wide"))
  items:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
  })
  Assert.notNil(items:status().menu, "Item mode lists its rows")
  Assert.equal(items:_view().infoPanel, "item", "the item list slides the Item panel in")
  items:dispose()
end

-- The title arrows name the scroll side for the animator, including across
-- the wrap; a change-box jump leaves it unset for the numeric fallback.
function T.box_switch_publishes_the_arrow_side_for_the_scroll()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  Assert.isNil(state:_view().boxScrollDirection, "no switch names no side")
  state:updateFixed({ { type = "box_next" } })
  Assert.equal(state:_view().activeBox, 1)
  Assert.equal(state:_view().boxScrollDirection, "next", "the next arrow scrolls like a next step")
  state:updateFixed({ { type = "box_prev" } })
  Assert.equal(state:_view().activeBox, 0)
  Assert.equal(state:_view().boxScrollDirection, "prev", "the prev arrow scrolls like a prev step")
  state:dispose()
end

-- The release prompt publishes its subject so the dimming can keep the
-- subject's side: the subject cell stays opaque while its side dims.
function T.release_prompt_publishes_the_subject_side_for_dimming()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "action", action = "release" },
  })
  Assert.equal(state:status().releaseCheck.outcome, "confirm", "the release arms its prompt")
  Assert.deepEqual(
    state:_view().releaseSubject,
    { kind = "box", box = 0, slot = 4 },
    "the prompt names the release subject"
  )
  state:dispose()
end

-- Eggs in boxes (and the party panel) must publish the shared egg icon,
-- not the icon of the species they will hatch into.
function T.box_and_party_egg_slots_publish_egg_icons()
  local mons = monService()
  local egg = mons:partyMon(0)
  egg.isEgg = true
  assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 0, mon = egg } })).publish()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  local view = state:status().visualView
  local expected = MonCache.iconSelector(egg.species, egg.form, true)
  Assert.equal(view.party[1].iconKey, expected, "the party panel shows the egg icon")
  Assert.equal(view.boxSlots[5].iconKey, expected, "the box shows the egg icon")
  Assert.isTrue(view.party[1].iconKey ~= mons:catalog():iconSelection(egg), "the egg icon differs from the species icon")
  state:dispose()
end

-- Mixed keyboard/pointer cancellation: B pressed mid-drag retires the
-- domain carry and the shared capture together, the late release is
-- inert, and the very next physical gesture drags cleanly. The same
-- holds for an explicit pointer cancellation.
-- The mon service copies records on read and on publish, so custody
-- identity is anchored on the unique personality (and species), never
-- on table identity.
local function monIs(actual, expected)
  return actual ~= nil
    and expected ~= nil
    and actual.personality == expected.personality
    and actual.species == expected.species
end

local function hostPointAt(state, rect)
  return hostPointForRect(state, rect)
end

local function rawDown(state, rect, pointerId)
  local x, y = hostPointAt(state, rect)
  state:updateFixed({ { type = "pointer_down", pointerId = pointerId, x = x, y = y } })
  return x, y
end

local function rawMoveTo(state, rect, pointerId)
  local x, y = hostPointAt(state, rect)
  state:updateFixed({ { type = "pointer_move", pointerId = pointerId, x = x, y = y } })
  return x, y
end

local function rawUpAt(state, rect, pointerId)
  local x, y = hostPointAt(state, rect)
  state:updateFixed({ { type = "pointer_up", pointerId = pointerId, x = x, y = y } })
  return x, y
end

function T.mixed_cancel_retires_capture_and_the_next_gesture_drags()
  local mons = monService()
  addPartyMon(mons, 0xB0B)
  storePartyMon(mons, 0, 0, 4)
  storePartyMon(mons, 1, 0, 9)
  local cues = {}
  local options = openOptions(mons, 2, "wide")
  options.audio = {
    play = function(name)
      cues[#cues + 1] = name
    end,
  }
  local state = PcStorageState.new(options)
  rawDown(state, PcStorageGeometry.boxSlotRect(4), "pen")
  Assert.equal(state:status().phase, "carry", "setup: the real press picks the mon up")
  rawMoveTo(state, PcStorageGeometry.boxSlotRect(7), "pen")
  state:updateFixed({ { type = "cancel" } })
  Assert.isNil(state:status().carry, "B puts the held mon back")
  Assert.isNil(state:status().visualView.drag, "B clears the drag ghost")
  Assert.isTrue(cues[#cues] == "SEQ_SE_DP_SELECT", "B keeps its source cancel cue")
  Assert.notNil(mons:boxMon(0, 4), "the cancelled mon stays in its cell")
  rawUpAt(state, PcStorageGeometry.boxSlotRect(7), "pen")
  Assert.isNil(mons:boxMon(0, 7), "the late release after B commits nothing")
  rawDown(state, PcStorageGeometry.boxSlotRect(9), "pen")
  Assert.equal(state:status().phase, "carry", "a fresh press begins a new drag after B")
  rawUpAt(state, PcStorageGeometry.boxSlotRect(11), "pen")
  Assert.isNil(mons:boxMon(0, 9), "the fresh drag lifts its source")
  Assert.notNil(mons:boxMon(0, 11), "the fresh drag lands exactly once")
  rawDown(state, PcStorageGeometry.boxSlotRect(11), "pen")
  Assert.equal(state:status().phase, "carry", "setup: the mon can be picked up again")
  rawMoveTo(state, PcStorageGeometry.boxSlotRect(2), "pen")
  state:updateFixed({ { type = "pointer_cancel", pointerId = "pen" } })
  Assert.isNil(state:status().carry, "pointer cancellation drops the carry")
  Assert.notNil(mons:boxMon(0, 11), "pointer cancellation commits nothing")
  rawUpAt(state, PcStorageGeometry.boxSlotRect(2), "pen")
  Assert.isNil(mons:boxMon(0, 2), "the late release after cancellation is inert")
  rawDown(state, PcStorageGeometry.boxSlotRect(11), "pen")
  Assert.equal(state:status().phase, "carry", "a fresh press begins after pointer cancellation")
  rawUpAt(state, PcStorageGeometry.boxSlotRect(2), "pen")
  Assert.notNil(mons:boxMon(0, 2), "the post-cancellation drag lands")
  Assert.isNil(mons:boxMon(0, 11), "and lifts its source")
  state:dispose()
end

-- Wrong-pointer edges never touch a held gesture; every matching
-- terminal edge (commit, same-cell menu, resize) retires it exactly
-- once and leaves the next gesture free to begin.
function T.terminal_edges_retire_exactly_the_matching_gesture()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local current = measurement("wide")
  local options = openOptions(mons, 2, "wide")
  options.measureDisplay = function()
    return current
  end
  local state = PcStorageState.new(options)
  rawDown(state, PcStorageGeometry.boxSlotRect(4), "pen")
  Assert.equal(state:status().phase, "carry")
  rawMoveTo(state, PcStorageGeometry.boxSlotRect(7), "other-pen")
  Assert.equal(state:status().phase, "carry", "a wrong-pointer move keeps the drag")
  rawUpAt(state, PcStorageGeometry.boxSlotRect(7), "other-pen")
  Assert.equal(state:status().phase, "carry", "a wrong-pointer release keeps the drag")
  state:updateFixed({ { type = "pointer_cancel", pointerId = "other-pen" } })
  Assert.equal(state:status().phase, "carry", "a wrong-pointer cancel keeps the drag")
  Assert.notNil(mons:boxMon(0, 4), "nothing committed under the wrong pointer")
  rawUpAt(state, PcStorageGeometry.boxSlotRect(7), "pen")
  Assert.notNil(mons:boxMon(0, 7), "the matching release commits once")
  Assert.isNil(state:status().carry, "the commit retires the carry")
  rawDown(state, PcStorageGeometry.boxSlotRect(7), "pen")
  Assert.equal(state:status().phase, "carry")
  rawUpAt(state, PcStorageGeometry.boxSlotRect(7), "pen")
  Assert.equal(state:status().phase, "menu", "same-cell release opens the action list")
  state:updateFixed({ { type = "cancel" } })
  Assert.equal(state:status().phase, "browse")
  rawDown(state, PcStorageGeometry.boxSlotRect(7), "pen")
  Assert.equal(state:status().phase, "carry", "a fresh drag begins after the menu terminal edge")
  current = measurement("tall")
  state:updateFixed({})
  Assert.isNil(state:status().carry, "the resize retires the held drag")
  Assert.notNil(mons:boxMon(0, 7), "the resized drag commits nothing")
  rawUpAt(state, PcStorageGeometry.boxSlotRect(2), "pen")
  Assert.isNil(mons:boxMon(0, 2), "the pre-resize release stays inert")
  rawDown(state, PcStorageGeometry.boxSlotRect(7), "pen")
  Assert.equal(state:status().phase, "carry", "a fresh drag begins after the resize")
  rawUpAt(state, PcStorageGeometry.boxSlotRect(2), "pen")
  Assert.notNil(mons:boxMon(0, 2), "the post-resize drag lands")
  state:dispose()
end

-- A press mapped against box A must never be reinterpreted against
-- box B when the box switches earlier in the same host batch.
function T.stale_same_batch_press_never_rebinds_to_another_box()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0xA0A0, mons:catalog())
  local inB = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE" }))
  assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 1, slot = 4, mon = inB } } })).publish()
  storePartyMon(mons, 0, 0, 4)
  local aMon = assert(mons:boxMon(0, 4))
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  local fromX, fromY = hostPointAt(state, PcStorageGeometry.boxSlotRect(4))
  local toX, toY = hostPointAt(state, PcStorageGeometry.boxSlotRect(7))
  state:updateFixed({
    { type = "box_next" },
    { type = "pointer_down", pointerId = "pen", x = fromX, y = fromY },
    { type = "pointer_up", pointerId = "pen", x = toX, y = toY },
  })
  Assert.equal(state:status().activeBox, 1, "the box navigation itself still happens")
  Assert.isTrue(monIs(mons:boxMon(0, 4), aMon), "box A's mon is untouched by the stale press")
  Assert.isTrue(monIs(mons:boxMon(1, 4), inB), "box B's mon is not lifted by box A's mapped press")
  Assert.isNil(mons:boxMon(0, 7), "nothing lands in box A")
  Assert.isNil(mons:boxMon(1, 7), "nothing lands in box B")
  Assert.isNil(state:status().carry, "no ghost carry survives the stale press")
  state:updateFixed({})
  rawDown(state, PcStorageGeometry.boxSlotRect(4), "pen")
  Assert.equal(state:status().phase, "carry", "a fresh press on the published box begins")
  rawUpAt(state, PcStorageGeometry.boxSlotRect(7), "pen")
  Assert.isNil(mons:boxMon(1, 4), "the fresh drag lifts box B's source")
  Assert.isTrue(monIs(mons:boxMon(1, 7), inB), "box B's mon lands in box B")
  Assert.isTrue(monIs(mons:boxMon(0, 4), aMon), "box A remains untouched")
  state:dispose()
  local trayMons = monService()
  storePartyMon(trayMons, 0, 0, 4)
  local trayMon = assert(trayMons:boxMon(0, 4))
  local trayState = PcStorageState.new(openOptions(trayMons, 2, "wide"))
  local trayFromX, trayFromY = hostPointAt(trayState, PcStorageGeometry.boxSlotRect(4))
  local trayToX, trayToY = hostPointAt(trayState, PcStorageGeometry.boxSlotRect(7))
  trayState:updateFixed({
    { type = "box_tab" },
    { type = "pointer_down", pointerId = "pen", x = trayFromX, y = trayFromY },
    { type = "pointer_up", pointerId = "pen", x = trayToX, y = trayToY },
  })
  Assert.isTrue(monIs(trayMons:boxMon(0, 4), trayMon), "the press mapped before the tray opened lifts nothing")
  Assert.isNil(trayMons:boxMon(0, 7), "the stale press lands nothing")
  trayState:dispose()
end

-- Admission is scoped to target ownership, not the whole render
-- fingerprint: a cursor move earlier in the batch does not stale a press
-- whose target identity is unchanged, in the workspace or in an editor.
function T.same_batch_navigation_keeps_unchanged_targets_admitted()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local moved = assert(mons:boxMon(0, 4))
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  local fromX, fromY = hostPointAt(state, PcStorageGeometry.boxSlotRect(4))
  local toX, toY = hostPointAt(state, PcStorageGeometry.boxSlotRect(7))
  state:updateFixed({
    { type = "navigate", direction = "right" },
    { type = "pointer_down", pointerId = "pen", x = fromX, y = fromY },
    { type = "pointer_up", pointerId = "pen", x = toX, y = toY },
  })
  Assert.isNil(mons:boxMon(0, 4), "the navigated batch still lifts the pressed mon")
  Assert.isTrue(monIs(mons:boxMon(0, 7), moved), "the navigated batch still lands the drag")
  state:dispose()

  local editorMons = monService()
  local boxed = editorMons:partyMon(0)
  boxed.markings = 5
  assert(editorMons:preparePcChanges({
    partyRevision = editorMons:partyRevision(),
    boxRevision = editorMons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 7, mon = boxed } } })).publish()
  local editorState = PcStorageState.new(openOptions(editorMons, 1, "wide"))
  editorState:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 7 } },
    { type = "action", action = "markings" },
  })
  Assert.equal(editorState:status().editor.mask, 5, "setup: two markings are set")
  local bit2X, bit2Y = hostPointAt(editorState, PcStorageGeometry.markingRect(2))
  local bit3X, bit3Y = hostPointAt(editorState, PcStorageGeometry.markingRect(3))
  editorState:updateFixed({
    { type = "navigate", direction = "right" },
    { type = "pointer_down", pointerId = "pen-a", x = bit2X, y = bit2Y },
    { type = "pointer_up", pointerId = "pen-a", x = bit2X, y = bit2Y },
    { type = "pointer_down", pointerId = "pen-b", x = bit3X, y = bit3Y },
    { type = "pointer_up", pointerId = "pen-b", x = bit3X, y = bit3Y },
  })
  Assert.equal(editorState:status().editor.mask, 9, "navigation and two marking presses in one batch all apply")
  editorState:updateFixed({ { type = "submit" } })
  Assert.equal(assert(editorMons:boxMon(0, 7)).markings, 9)
  editorState:dispose()

  -- The open box tray is the one scope where the cursor node used to
  -- stale every press: a navigation that only moves the tray cursor
  -- must keep an unrelated slot press (and its drag) admitted.
  local trayMons = monService()
  storePartyMon(trayMons, 0, 0, 1)
  local trayMoved = assert(trayMons:boxMon(0, 1))
  local trayState = PcStorageState.new(openOptions(trayMons, 2, "wide"))
  trayState:updateFixed({ { type = "box_tab" } })
  Assert.equal(assert(trayState:_view().boxTray).mode, "box", "setup: the box tray is open")
  local trayFromX, trayFromY = hostPointAt(trayState, PcStorageGeometry.boxSlotRect(1))
  local trayToX, trayToY = hostPointAt(trayState, PcStorageGeometry.boxSlotRect(7))
  trayState:updateFixed({
    { type = "navigate", direction = "right" },
    { type = "pointer_down", pointerId = "pen", x = trayFromX, y = trayFromY },
    { type = "pointer_up", pointerId = "pen", x = trayToX, y = trayToY },
  })
  Assert.isNil(trayMons:boxMon(0, 1), "the tray navigation keeps the pressed mon admitted")
  Assert.isTrue(monIs(trayMons:boxMon(0, 7), trayMoved), "the tray drag still lands the mon")
  trayState:dispose()

  -- Likewise an EXIT press queued after a tray navigation still closes
  -- the tray: only the wide plate depends on the cursor cell.
  local exitState = PcStorageState.new(openOptions(monService(), 2, "wide"))
  exitState:updateFixed({ { type = "box_tab" } })
  Assert.notNil(exitState:_view().boxTray, "setup: the box tray is open for the EXIT press")
  local exitX, exitY = hostPointAt(exitState, { x = 192, y = 168, width = 64, height = 24 })
  exitState:updateFixed({
    { type = "navigate", direction = "right" },
    { type = "pointer_down", pointerId = "pen", x = exitX, y = exitY },
    { type = "pointer_up", pointerId = "pen", x = exitX, y = exitY },
  })
  Assert.isNil(exitState:_view().boxTray, "the tray navigation keeps the EXIT press admitted")
  exitState:dispose()
end

-- The wide tray plate is the one press whose meaning the cursor cell
-- selects: mapped against one cell, it must not rebind to another when
-- navigation or a thumbnail selection moves the cursor earlier in the
-- same batch.
function T.same_batch_wide_tray_plate_press_is_not_rebound_to_the_new_focus()
  local mons = monService()
  addPartyMon(mons, 0xB17)
  local first, second = mons:partyMon(0), mons:partyMon(1)
  assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = first }, { box = 0, slot = 1, mon = second } } })).publish()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "box_tab" } })
  Assert.equal(state._grid:index(), 0, "setup: the tray cursor starts on the first occupied cell")
  local plateX, plateY = hostPointAt(state, PcStorageGeometry.TRAY_CHANGE_BOX_RECT)
  state:updateFixed({
    { type = "navigate", direction = "right" },
    { type = "pointer_down", pointerId = "pen", x = plateX, y = plateY },
    { type = "pointer_up", pointerId = "pen", x = plateX, y = plateY },
  })
  Assert.equal(state:status().phase, "browse", "the rebound SUMMARY press opens nothing")
  Assert.isNil(state:status().childKind, "the rebound SUMMARY press opens no summary")
  Assert.isTrue(monIs(mons:boxMon(0, 0), first), "the first mon is untouched")
  Assert.isTrue(monIs(mons:boxMon(0, 1), second), "the second mon is untouched")
  state:dispose()

  local changeState = PcStorageState.new(openOptions(monService(), 2, "wide"))
  changeState:updateFixed({ { type = "box_tab" } })
  changeState:updateFixed({ { type = "box_tray_select", column = 3 } })
  Assert.equal(assert(changeState:_view().boxTray).trayBox, 3, "setup: box 3 is staged")
  local changeX, changeY = hostPointAt(changeState, PcStorageGeometry.TRAY_CHANGE_BOX_RECT)
  changeState:updateFixed({
    { type = "box_tray_select", column = 2 },
    { type = "pointer_down", pointerId = "pen", x = changeX, y = changeY },
    { type = "pointer_up", pointerId = "pen", x = changeX, y = changeY },
  })
  Assert.equal(changeState:status().activeBox, 0, "the rebound CHANGE BOX press switches nothing")
  Assert.equal(assert(changeState:_view().boxTray).trayBox, 2, "the thumbnail selection itself still applies")
  changeState:dispose()
end

-- Eligibility lost without the frozen subject changing: selecting a
-- thumbnail leaves the retained custody focus on the old occupied
-- cell (so the subject still matches it), but the wide plate is no
-- longer SUMMARY; and touching a custody cell retires CHANGE BOX
-- while the staged box is unchanged. Neither stale press may fire.
function T.wide_plate_press_dropped_when_plate_eligibility_is_lost_in_batch()
  local mons = monService()
  addPartyMon(mons, 0xB17)
  local mon = mons:partyMon(0)
  assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = mon } } })).publish()
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "box_tab" } })
  Assert.equal(state._grid:index(), 0, "setup: the tray cursor starts on the occupied cell")
  local plateX, plateY = hostPointAt(state, PcStorageGeometry.TRAY_CHANGE_BOX_RECT)
  state:updateFixed({
    { type = "box_tray_select", column = 1 },
    { type = "pointer_down", pointerId = "mouse:1", x = plateX, y = plateY },
    { type = "pointer_up", pointerId = "mouse:1", x = plateX, y = plateY },
  })
  Assert.isNil(state:status().childKind, "the SUMMARY press whose plate became CHANGE BOX opens nothing")
  Assert.equal(state:status().activeBox, 0, "the stale plate press switches no box")
  Assert.equal(assert(state:_view().boxTray).trayBox, 1, "the thumbnail selection itself still applies")
  state:dispose()

  local changeState = PcStorageState.new(openOptions(monService(), 2, "wide"))
  changeState:updateFixed({ { type = "box_tab" } })
  changeState:updateFixed({ { type = "box_tray_select", column = 3 } })
  Assert.equal(assert(changeState:_view().boxTray).trayBox, 3, "setup: box 3 is staged")
  local changeX, changeY = hostPointAt(changeState, PcStorageGeometry.TRAY_CHANGE_BOX_RECT)
  changeState:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } },
    { type = "pointer_down", pointerId = "mouse:1", x = changeX, y = changeY },
    { type = "pointer_up", pointerId = "mouse:1", x = changeX, y = changeY },
  })
  Assert.equal(changeState:status().activeBox, 0, "the CHANGE BOX press whose plate retired switches nothing")
  Assert.equal(assert(changeState:_view().boxTray).trayBox, 3, "the staged box itself is unchanged")
  changeState:dispose()
end

-- The scoped barrier still fails closed across a real ownership change:
-- a wallpaper press mapped against the previous page never lands on the
-- new page in the same batch.
function T.same_batch_press_mapped_against_another_wallpaper_page_is_dropped()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  state:updateFixed({ { type = "action", action = "wallpaper" } })
  Assert.equal(state:status().editor.selected, 0, "setup: the chooser opens on the first page")
  local slotX, slotY = hostPointAt(state, PcStorageGeometry.wallpaperSlotRect(0))
  state:updateFixed({
    { type = "wallpaper_page", delta = 1 },
    { type = "pointer_down", pointerId = "pen", x = slotX, y = slotY },
  })
  Assert.equal(state:status().editor.selected, 4, "the page turn applies and the stale-page press does not")
  Assert.equal(state:status().phase, "editor")
  state:dispose()
end

-- The frozen source (address + revision) gates every later edge: a
-- replacement occupant or a box switch mid-hold cancels instead of
-- committing, from either domain, and a fresh gesture then works.
function T.frozen_source_revision_gates_commit_from_box_and_party()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  rawDown(state, PcStorageGeometry.boxSlotRect(4), "pen")
  Assert.equal(state:status().phase, "carry")
  local factory = CatalogFixture.makeFactory(0xF04, mons:catalog())
  local replacement = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE" }))
  assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 4, mon = replacement } } })).publish()
  rawUpAt(state, PcStorageGeometry.boxSlotRect(7), "pen")
  Assert.isTrue(monIs(mons:boxMon(0, 4), replacement), "the replacement occupant stays at the source")
  Assert.isNil(mons:boxMon(0, 7), "the stale release lands nothing")
  Assert.isNil(state:status().carry, "no ghost carry survives the stale release")
  rawDown(state, PcStorageGeometry.boxSlotRect(4), "pen")
  Assert.equal(state:status().phase, "carry", "the replacement can be picked up fresh")
  rawUpAt(state, PcStorageGeometry.boxSlotRect(7), "pen")
  Assert.isTrue(monIs(mons:boxMon(0, 7), replacement), "the fresh drag commits the replacement")
  rawDown(state, PcStorageGeometry.boxSlotRect(7), "pen")
  Assert.equal(state:status().phase, "carry")
  local releaseX, releaseY = hostPointAt(state, PcStorageGeometry.boxSlotRect(2))
  state:updateFixed({
    { type = "box_next" },
    { type = "pointer_up", pointerId = "pen", x = releaseX, y = releaseY },
  })
  Assert.isTrue(monIs(mons:boxMon(0, 7), replacement), "the switched-away source keeps its mon")
  Assert.isNil(mons:boxMon(1, 2), "nothing lands across the switch")
  Assert.isNil(state:status().carry, "the invalidated hold retires")
  state:dispose()
  local partyMons = monService()
  addPartyMon(partyMons, 0x9A7)
  local partyState = PcStorageState.new(openOptions(partyMons, 2, "wide"))
  partyState:updateFixed({ { type = "party" } })
  Assert.equal(partyState:_view().tray, "left")
  rawDown(partyState, PcStorageGeometry.partySlotRect(0, "left"), "pen")
  Assert.equal(partyState:status().phase, "carry", "setup: the party press picks up")
  local partyFactory = CatalogFixture.makeFactory(0x9A8, partyMons:catalog())
  local partyReplacement = partyFactory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE" }))
  local fresh = assert(partyMons:preparePartyChanges(partyMons:partyRevision(), { { slot = 0, mon = partyReplacement } }))
  fresh.publish()
  rawUpAt(partyState, PcStorageGeometry.boxSlotRect(7), "pen")
  Assert.isTrue(monIs(partyMons:partyMon(0), partyReplacement), "the replacement party mon stays")
  Assert.isNil(partyMons:boxMon(0, 7), "the stale party release lands nothing")
  Assert.isNil(partyState:status().carry, "no ghost party carry survives")
  partyState:dispose()
end

-- The effective host content carries the exact resting token of the
-- published view in every mode, and the migrated hit arrays are gone.
function T.effective_content_carries_the_exact_resting_token()
  for mode = 0, 3 do
    local mons = monService()
    local state = PcStorageState.new(openOptions(mons, mode, "wide"))
    local view = state:_view()
    local content = state._session:plan().content
    Assert.notNil(view.menuPlan, "mode " .. mode .. " publishes a resting workspace token")
    Assert.equal(content.menuPlan, view.menuPlan, "mode " .. mode .. " content carries the view's exact token")
    Assert.isNil(content.hitRegions.boxSlots, "mode " .. mode .. " has no duplicate box hit array")
    Assert.isNil(content.hitRegions.partySlots, "mode " .. mode .. " has no duplicate party hit array")
    Assert.isNil(content.hitRegions.menuButtons, "mode " .. mode .. " has no duplicate menu-button array")
    Assert.isNil(content.hitRegions.controls, "mode " .. mode .. " has no duplicate ordinary control array")
    state:dispose()
  end
end

-- Ordinary physical controls answer through the admitted token at
-- their source points: bottom bar, action rows and tray thumbnails.
function T.ordinary_controls_answer_raw_pointer_at_source_points()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  local buttons = PcStorageGeometry.bottomButtons(state:_view())
  Assert.isTrue(#buttons >= 1, "setup: the bottom bar is showing")
  rawPointerAt(state, buttons[1].rect, "pen")
  Assert.equal(state:_view().tray, "left", "the PARTY bottom button opens the panel by touch")
  state:updateFixed({ { type = "cancel" } })
  Assert.equal(state:_view().tray, "closed", "closing the panel by keyboard restores browse")
  rawPointerAt(state, PcStorageGeometry.boxSlotRect(4), "pen")
  Assert.equal(state:status().phase, "menu", "the action list opens by touch")
  local rows = assert(state:status().menu).actions
  Assert.isTrue(#rows >= 1)
  rawPointerAt(state, PcStorageGeometry.actionButtonRect(#rows, 0), "pen")
  Assert.notNil(state:_view().boxTray, "the touched MOVE row opens the tray without picking up")
  Assert.isNil(state:status().carry, "the MOVE row touch itself holds nothing")
  Assert.notNil(mons:boxMon(0, 4), "the mon stays in its cell")
  state:updateFixed({ { type = "box_tray_cancel" } })
  Assert.equal(state:status().phase, "browse")
  state:updateFixed({ { type = "box_tab" } })
  Assert.notNil(state:_view().boxTray, "setup: the tray strip is open")
  rawPointerAt(state, PcStorageGeometry.traySlotRect(3, false), "pen")
  Assert.equal(assert(state:_view().boxTray).trayBox, 3, "the touched thumbnail selects its box")
  state:dispose()
end

-- The accepted resting token is stable across idle ticks and
-- drag-coordinate-only updates, and idle projection stays bounded.
function T.resting_token_survives_idle_ticks_and_drag_motion()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local fullCaptures = 0
  local originalSnapshot = mons.boxSnapshot
  mons.boxSnapshot = function(self)
    fullCaptures = fullCaptures + 1
    return originalSnapshot(self)
  end
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  local token = assert(state._session:plan().content.menuPlan, "setup: a resting token is published")
  state:updateFixed({})
  state:updateFixed({})
  Assert.equal(state._session:plan().content.menuPlan, token, "idle ticks reuse the resting token")
  rawDown(state, PcStorageGeometry.boxSlotRect(4), "pen")
  Assert.equal(state:status().phase, "carry")
  local carryingToken = assert(state._session:plan().content.menuPlan)
  local fromX, fromY = hostPointAt(state, PcStorageGeometry.boxSlotRect(4))
  state:updateFixed({ { type = "pointer_move", pointerId = "pen", x = fromX + 6, y = fromY + 4 } })
  Assert.equal(
    state._session:plan().content.menuPlan,
    carryingToken,
    "drag coordinates alone never rebuild the resting token"
  )
  state:updateFixed({ { type = "pointer_cancel", pointerId = "pen" } })
  Assert.equal(fullCaptures, 0, "idle and drag-coordinate updates never copy whole storage")
  state:dispose()
  mons.boxSnapshot = originalSnapshot
end

-- A stylus drag owns its carry until the matching release: keyboard
-- confirm or navigation pressed while the stylus is held never commits
-- custody independently, and the release still lands exactly once.
function T.keyboard_input_cannot_commit_a_stylus_drag()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  rawDown(state, PcStorageGeometry.boxSlotRect(4), "pen")
  Assert.equal(state:status().phase, "carry", "setup: the press picks the mon up onto the stylus")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().phase, "carry", "A while the stylus is held does not commit the drag carry")
  Assert.notNil(mons:boxMon(0, 4), "the held mon stays at its source after A")
  Assert.isNil(mons:boxMon(0, 7), "A commits nothing while the stylus is held")
  rawUpAt(state, PcStorageGeometry.boxSlotRect(7), "pen")
  Assert.isNil(mons:boxMon(0, 4), "the release lifts the source exactly once")
  Assert.notNil(mons:boxMon(0, 7), "the release lands the mon on the destination")
  Assert.isNil(state:status().carry, "the release retires the carry")
  rawDown(state, PcStorageGeometry.boxSlotRect(7), "pen")
  Assert.equal(state:status().phase, "carry", "a fresh press begins a new drag")
  state:updateFixed({ { type = "navigate", direction = "right" } })
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().phase, "carry", "navigation plus A while held still leaves the drag live")
  Assert.notNil(mons:boxMon(0, 7), "the second drag source is untouched by keyboard input")
  rawUpAt(state, PcStorageGeometry.boxSlotRect(9), "pen")
  Assert.isNil(mons:boxMon(0, 7), "the second release lifts its source")
  Assert.notNil(mons:boxMon(0, 9), "the second release lands exactly once")
  Assert.isNil(state:status().carry, "the second release retires the carry")
  state:dispose()
  -- The Deposit selector path has the same single-owner rule: A during a
  -- party-source stylus drag must not run its first-empty commit.
  local depositMons = monService()
  local depositExtra = CatalogFixture.makeFactory(0xDE901, depositMons:catalog())
  Assert.isTrue(
    depositMons:addMon(depositExtra:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" })))
  )
  local partyMon = assert(depositMons:partyMon(0))
  local deposit = PcStorageState.new(openOptions(depositMons, 0, "wide"))
  rawDown(deposit, PcStorageGeometry.partySlotRect(0, "left"), "pen")
  Assert.equal(deposit:status().phase, "carry", "setup: the party press picks the mon up for deposit")
  deposit:updateFixed({ { type = "confirm" } })
  Assert.equal(deposit:status().phase, "carry", "A while the deposit stylus is held does not commit")
  Assert.isTrue(monIs(depositMons:partyMon(0), partyMon), "the deposit source stays in the party after A")
  Assert.isNil(depositMons:boxMon(0, 0), "A deposits nothing while the stylus is held")
  rawUpAt(deposit, PcStorageGeometry.boxSlotRect(11), "pen")
  Assert.isTrue(monIs(depositMons:boxMon(0, 11), partyMon), "the deposit release lands on the touched cell")
  Assert.equal(depositMons:partyCount(), 1, "the deposit release lifts the party source")
  Assert.isNil(deposit:status().carry, "the deposit release retires the carry")
  deposit:dispose()
end

-- The tray plate paints SUMMARY on an occupied custody cell even when a
-- different box thumbnail was visited on the way: touching the plate
-- opens Summary and never switches the active box.
function T.touched_tray_plate_dispatches_the_painted_summary_action()
  local mons = monService()
  storePartyMon(mons, 0, 0, 0)
  local options = openOptions(mons, 2, "wide")
  options.childFactories = {
    summary = function()
      return {
        updateFixed = function() end,
        result = function()
          return nil
        end,
        status = function()
          return {}
        end,
        dispose = function() end,
      }
    end,
  }
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "box_tab" } })
  state:updateFixed({ { type = "box_tray_select", column = 1 } })
  local tray = assert(state:_view().boxTray, "setup: the box tray is open")
  Assert.isTrue(tray.changeBox, "setup: selecting another thumbnail arms the change flag")
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 0 } } })
  local view = state:_view()
  Assert.equal(view.cursor.node, 0, "setup: the thumbnail drops to the first box cell")
  Assert.isFalse(assert(view.boxTray).changeBox, "landing on a custody cell retires the change plate")
  local plate = nil
  for _, button in ipairs(PcStorageGeometry.bottomButtons(view)) do
    if button.rect.x == 0 and button.rect.width == 136 then
      plate = button
    end
  end
  Assert.equal(assert(plate).messageId, 65, "setup: the painted plate reads SUMMARY on the occupied cell")
  touchDownAt(state, PcStorageGeometry.TRAY_CHANGE_BOX_RECT, "pen")
  Assert.equal(state:status().childKind, "summary", "touching the SUMMARY plate opens Summary")
  Assert.equal(state:status().activeBox, 0, "touching SUMMARY never switches the active box")
  state:dispose()
end

-- Selecting another thumbnail puts the cursor on the wide plate itself:
-- the plate paints CHANGE BOX, its published control dispatches that same
-- action, and landing on an empty custody cell retires the plate so the
-- blank rect admits nothing (Move and Item modes share the tray contract).
function T.tray_plate_at_its_cursor_paints_change_box_and_retires_on_an_empty_cell()
  local rect = PcStorageGeometry.TRAY_CHANGE_BOX_RECT
  local function plateButton(view)
    for _, button in ipairs(PcStorageGeometry.bottomButtons(view)) do
      if button.rect.x == rect.x and button.rect.width == rect.width then
        return button
      end
    end
    return nil
  end
  local function scenario(mode)
    local mons = monService()
    storePartyMon(mons, 0, 0, 0)
    local state = PcStorageState.new(openOptions(mons, mode, "wide"))
    state:updateFixed({ { type = "box_tab" } })
    state:updateFixed({ { type = "box_tray_select", column = 1 } })
    local plate = assert(plateButton(state:_view()), "selecting another thumbnail paints the wide plate")
    Assert.equal(plate.messageId, 63, "the painted plate reads CHANGE BOX at its own cursor")
    Assert.deepEqual(plate.target, { type = "box_tray_change", box = 1 }, "the painted plate targets Change Box")
    local plan = assert(state._session:plan().content.menuPlan, "the resting plan is published")
    local hit = MenuSurface.hitTest(plan, rect.x + rect.width / 2, rect.y + rect.height / 2)
    Assert.deepEqual(
      assert(hit).action.event,
      { type = "box_tray_change", box = 1 },
      "the published plate dispatches its painted action"
    )
    Assert.isTrue(state._grid:_isEnabled(45), "the plate node is enabled while CHANGE BOX is shown")
    touchDownAt(state, rect, "pen")
    Assert.equal(state:status().activeBox, 1, "pressing the painted plate switches boxes")
    state:updateFixed({ { type = "box_tray_select", column = 2 } })
    Assert.equal(
      assert(plateButton(state:_view())).messageId,
      63,
      "setup: restaging another thumbnail repaints CHANGE BOX"
    )
    state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 1, slot = 1 } } })
    Assert.isNil(plateButton(state:_view()), "an empty custody cell paints no wide plate")
    Assert.isFalse(state._grid:_isEnabled(45), "an empty custody cell disables the plate node")
    local resting = assert(state._session:plan().content.menuPlan, "the resting plan is published")
    Assert.isNil(
      MenuSurface.hitTest(resting, rect.x + rect.width / 2, rect.y + rect.height / 2),
      "the blank plate rect admits no control"
    )
    touchDownAt(state, rect, "pen")
    Assert.equal(state:status().activeBox, 1, "pressing the blank plate changes nothing")
    state:dispose()
  end
  scenario(2)
  scenario(3)
end

-- In the box menu, left/right on the Change Box title plate must not
-- switch boxes (the title shortcut belongs to the browse layouts, where
-- the title node is 30; the box-menu title self-loops in its own grid).
function T.box_menu_title_left_right_keeps_cursor_and_box()
  local mons = monService()
  local state = PcStorageState.new(openOptions(mons, 1, "wide"))
  state:updateFixed({ { type = "box_title" } })
  Assert.equal(state._grid:layoutName(), "boxMenu")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(state._grid:index(), 8, "down from the first thumbnail reaches the title")
  state:updateFixed({ { type = "navigate", direction = "left" } })
  Assert.equal(state._grid:index(), 8, "left on the box-menu title stays on the title")
  Assert.equal(state:status().activeBox, 0, "left on the box-menu title does not switch boxes")
  state:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(state._grid:index(), 8, "right on the box-menu title stays on the title")
  Assert.equal(state:status().activeBox, 0, "right on the box-menu title does not switch boxes")
  state:dispose()
end

-- The box-name editor edits the tray-selected box, not the active box
-- (PCBox_StartNamingScreenApp reads trayBox).
function T.box_menu_rename_edits_the_tray_selected_box()
  local mons = monService()
  local captured
  local options = openOptions(mons, 1, "wide")
  options.childFactories = {
    boxName = function(request)
      captured = request
      return {
        updateFixed = function(_, events)
          for _, event in ipairs(events) do
            if event.type == "submit" then
              request.result = { kind = "submit", text = "RENAMED BOX" }
            end
          end
        end,
        result = function()
          local nextResult = request.result
          request.result = nil
          return nextResult
        end,
        status = function()
          return {}
        end,
        dispose = function() end,
      }
    end,
  }
  local state = PcStorageState.new(options)
  state:updateFixed({ { type = "box_title" } })
  state:updateFixed({ { type = "navigate", direction = "right" } })
  state:updateFixed({ { type = "navigate", direction = "right" } })
  state:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(state._trayBox, 3, "the tray selection names box 3")
  state:updateFixed({ { type = "action", action = "boxName" } })
  Assert.equal(assert(captured).box, 3, "the naming editor opens on the tray-selected box")
  Assert.equal(captured.currentText, state:_displayBoxName(3), "the editor seeds from the tray-selected box")
  state:updateFixed({ { type = "submit" } })
  Assert.equal(mons:boxMetadata(3).name, "RENAMED BOX")
  Assert.isNil(mons:boxMetadata(0).name, "the active box keeps its name")
  state:dispose()
end

-- Y while holding a mon in the tray summaries the held mon, not whatever
-- empty or occupied cell the cursor sits on (summaryFromHolding).
function T.y_shortcut_summarizes_the_held_mon()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  storePartyMon(mons, 0, 0, 9)
  local captured
  local options = openOptions(mons, 2, "wide")
  options.childFactories = {
    summary = function(request)
      captured = request
      return {
        updateFixed = function() end,
        result = function()
          return { kind = "closed" }
        end,
        status = function()
          return {}
        end,
        dispose = function() end,
      }
    end,
  }
  local state = PcStorageState.new(options)
  state:updateFixed({
    { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } },
    { type = "confirm" },
    { type = "confirm" },
  })
  Assert.isTrue(state:status().carry.holding, "the MOVE row holds the mon from slot 4")
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 9 } } })
  state:updateFixed({ { type = "button", button = "y" } })
  Assert.equal(state:status().childKind, "summary")
  Assert.deepEqual(assert(captured).source, { kind = "box", box = 0, slot = 4 }, "Y summaries the held mon")
  state:dispose()
end

-- In Item mode the tray holding input disables the thumbnails, both
-- arrows, and the Change Box plate (PCBox_GetItemTrayHoldingInput).
function T.item_tray_holding_disables_tray_nodes()
  local mons = monService()
  local mon = mons:partyMon(0)
  mon.heldItem = "POTION"
  assert(mons:preparePartyChanges(mons:partyRevision(), { { slot = 0, mon = mon } })).publish()
  assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 0, mon = mon } } })).publish()
  local state = PcStorageState.new(openOptions(mons, 3, "wide"))
  state:updateFixed({ { type = "box_tab" } })
  state:updateFixed({ { type = "confirm" } })
  Assert.notNil(state:status().carry, "confirming the tray cell picks up its held item")
  Assert.equal(state:status().carry.kind, "items")
  for index = 37, 45 do
    Assert.isFalse(state._grid:_isEnabled(index), "node " .. index .. " is disabled during item tray holding")
  end
  state:dispose()
end

-- Drag coordinates are paint-only: the published view and resolved plan
-- stay in place while the live drag record follows the stylus.
function T.drag_coordinate_moves_reuse_the_published_view_and_plan()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  local builds, prepares = 0, 0
  local buildView = PcStorageState._buildView
  state._buildView = function(self)
    builds = builds + 1
    return buildView(self)
  end
  local prepare = state._session.prepare
  state._session.prepare = function(self, measurement, view)
    prepares = prepares + 1
    return prepare(self, measurement, view)
  end
  local ok, failure = pcall(function()
    rawDown(state, PcStorageGeometry.boxSlotRect(4), "pen")
    Assert.equal(state:status().phase, "carry", "the press picks the mon up")
    local startedBuilds, startedPrepares = builds, prepares
    Assert.isTrue(startedBuilds >= 1, "the drag start publishes the new carry")
    local toX, toY = boxCenter(7)
    state:updateFixed({ dragMoveTo(state, toX, toY, "pen") })
    Assert.equal(builds, startedBuilds, "a coordinate-only drag move reuses the published view")
    Assert.equal(prepares, startedPrepares, "a coordinate-only drag move reuses the resolved plan")
    local drag = assert(state:status().visualView.drag, "the published view carries the live drag")
    Assert.equal(drag.x, math.floor(toX), "the live drag follows the stylus")
    Assert.equal(drag.y, math.floor(toY), "the live drag follows the stylus")
  end)
  state._buildView = buildView
  state._session.prepare = prepare
  state:dispose()
  Assert.isTrue(ok, "drag coordinate publication: " .. tostring(failure))
end

-- The semantic publication key keeps drag identity and panel facts while
-- excluding paint-only coordinates, and carry identity changes republish.
function T.semantic_key_tracks_drag_and_carry_identity_without_coordinates()
  local mons = monService()
  addPartyMon(mons, 0x1234)
  local state = PcStorageState.new(openOptions(mons, 0, "wide"))
  local rect = PcStorageGeometry.partySlotRect(0, "left")
  touchDownAt(state, rect, "pen")
  local drag = assert(state._drag, "the party touch starts a deposit drag")
  Assert.notNil(state:status().visualView.drag, "the drag publishes its record")
  local semantic = state:_semanticKey()
  local x, y = drag.x, drag.y
  drag.x, drag.y = x + 4, y + 5
  Assert.equal(state:_semanticKey(), semantic, "coordinate-only drag fields stay out of the semantic key")
  drag.x, drag.y = x, y
  local originalLowered = drag.panelLowered
  drag.panelLowered = 1
  Assert.isTrue(state:_semanticKey() ~= semantic, "lowering the party panel changes the semantic key")
  drag.panelLowered = originalLowered
  Assert.equal(state:_semanticKey(), semantic, "restoring the panel restores the key")
  local originalTrayBefore = drag.trayBefore
  drag.trayBefore = "right"
  Assert.isTrue(state:_semanticKey() ~= semantic, "drag tray facts change the semantic key")
  drag.trayBefore = originalTrayBefore
  local builds = 0
  local buildView = PcStorageState._buildView
  state._buildView = function(self)
    builds = builds + 1
    return buildView(self)
  end
  local ok, failure = pcall(function()
    local toX, toY = boxCenter(5)
    state:updateFixed({ dragMoveTo(state, toX, toY, "pen") })
    Assert.equal(builds, 1, "lowering the party panel republishes the view")
    Assert.isTrue(state:status().visualView.partyPanelLowered, "the published view carries the lowered panel")
    local loweredKey = state:_semanticKey()
    state:updateFixed({ dragMoveTo(state, toX + 2, toY + 2, "pen") })
    Assert.equal(state:_semanticKey(), loweredKey, "a latched panel keeps the semantic key stable")
    Assert.equal(builds, 1, "sliding the lowered drag still reuses the published view")
    state:updateFixed({ { type = "pointer_cancel", pointerId = "pen" } })
    Assert.isTrue(builds > 1, "drag cancellation republishes the view")
    Assert.isNil(state:status().visualView.drag, "the cancelled drag retires from the view")
  end)
  state._buildView = buildView
  state:dispose()
  Assert.isTrue(ok, "drag semantic publication: " .. tostring(failure))

  local carryMons = monService()
  storePartyMon(carryMons, 0, 0, 4)
  local carryState = PcStorageState.new(openOptions(carryMons, 2, "wide"))
  carryState:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } } })
  carryState:updateFixed({ { type = "confirm" } })
  carryState:updateFixed({ { type = "confirm" } })
  local carry = assert(carryState._carry, "the MOVE row holds the mon")
  Assert.isTrue(carryState:status().carry.holding, "the held carry is marked")
  local carryKey = carryState:_semanticKey()
  local carryOk, carryFailure = pcall(function()
    for _, field in ipairs({ "kind", "action", "holding", "buttonOrigin" }) do
      local original = carry[field]
      if field == "holding" or field == "buttonOrigin" then
        carry[field] = not original
      else
        carry[field] = tostring(original) .. "-changed"
      end
      Assert.isTrue(carryState:_semanticKey() ~= carryKey, "carry " .. field .. " changes the semantic key")
      carry[field] = original
    end
    Assert.equal(carryState:_semanticKey(), carryKey, "restoring the carry restores the key")
    local originalSource = carry.source
    carry.source = { kind = "party", slot = 0 }
    Assert.isTrue(carryState:_semanticKey() ~= carryKey, "carry source changes the semantic key")
    carry.source = originalSource
    local originalIconKey = carry.mon.iconKey
    carry.mon.iconKey = tostring(originalIconKey) .. "-changed"
    Assert.isTrue(carryState:_semanticKey() ~= carryKey, "carry mon identity changes the semantic key")
    carry.mon.iconKey = originalIconKey
  end)
  carryState:dispose()
  Assert.isTrue(carryOk, "carry semantic publication: " .. tostring(carryFailure))
end

-- Semantic republishes reuse the revision snapshot's derived icon keys
-- rather than re-running catalog lookups across all visible slots.
function T.publications_reuse_cached_storage_icon_keys_until_contents_change()
  local mons = monService()
  local factory = CatalogFixture.makeFactory(0x61626364, mons:catalog())
  local boxed = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
  storePartyMon(mons, 0, 0, 4)
  local seeded = assert(mons:preparePcChanges({
    partyRevision = mons:partyRevision(),
    boxRevision = mons:boxRevision(),
  }, { boxUpdates = { { box = 0, slot = 5, mon = boxed } } }))
  seeded.publish()
  local catalog = mons:catalog()
  local iconCalls = 0
  local originalIconSelection = catalog.iconSelection
  catalog.iconSelection = function(self, mon)
    iconCalls = iconCalls + 1
    return originalIconSelection(self, mon)
  end
  local ok, failure = pcall(function()
    local state = PcStorageState.new(openOptions(mons, 2, "wide"))
    Assert.isTrue(iconCalls >= 2, "the initial contents snapshot resolves its icon keys")
    local settled = iconCalls
    state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } } })
    state:updateFixed({ { type = "confirm" } })
    Assert.equal(iconCalls, settled, "semantic republishes reuse the cached icon keys")
    local newcomer = factory:createNormal(CatalogFixture.normalRequest({ species = "CHIKORITA" }))
    local drifted = assert(mons:preparePcChanges({
      partyRevision = mons:partyRevision(),
      boxRevision = mons:boxRevision(),
    }, { boxUpdates = { { box = 0, slot = 6, mon = newcomer } } }))
    drifted.publish()
    state:updateFixed({})
    Assert.isTrue(iconCalls > settled, "a contents revision resolves the new row's icon")
    local afterRevision = iconCalls
    state:updateFixed({ { type = "cancel" } })
    Assert.equal(iconCalls, afterRevision, "overlay changes reuse the refreshed icon keys")
    state:dispose()
  end)
  catalog.iconSelection = originalIconSelection
  Assert.isTrue(ok, "cached icon projection: " .. tostring(failure))
end

-- Selection info and custody visuals read the settled contents snapshot
-- while matching revisions/active box, falling back safely to the domain
-- when the snapshot is stale.
function T.custody_visuals_and_selection_info_reuse_the_contents_snapshot()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  state:updateFixed({ { type = "storage_target", target = { kind = "box", box = 0, slot = 4 } } })
  local boxReads, partyReads, iconReads = 0, 0, 0
  local catalog = mons:catalog()
  local originalBoxMon, originalPartyMon = mons.boxMon, mons.partyMon
  local originalIconSelection = catalog.iconSelection
  mons.boxMon = function(self, box, slot)
    boxReads = boxReads + 1
    return originalBoxMon(self, box, slot)
  end
  mons.partyMon = function(self, slot)
    partyReads = partyReads + 1
    return originalPartyMon(self, slot)
  end
  catalog.iconSelection = function(self, mon)
    iconReads = iconReads + 1
    return originalIconSelection(self, mon)
  end
  local ok, failure = pcall(function()
    local info = assert(state:_selectedInfo(), "the focused mon publishes its info")
    Assert.equal(info.nickname, Mon.displayName(originalBoxMon(mons, 0, 4), catalog))
    local visual = assert(state:_monVisual({ kind = "box", box = 0, slot = 4 }), "the occupied visual resolves")
    Assert.notNil(visual.iconKey, "the cached visual carries its mon icon key")
    Assert.notNil(visual.itemIconKey, "the cached visual carries its item icon key")
    Assert.isNil(state:_monVisual({ kind = "box", box = 0, slot = 5 }), "an empty slot publishes no visual")
    Assert.notNil(state:_monVisual({ kind = "party", slot = 0 }), "the party visual resolves")
    Assert.equal(boxReads + partyReads, 0, "selection info and custody visuals reuse the settled contents")
    Assert.equal(iconReads, 0, "cached icon keys need no catalog re-resolution")
    local originalVisualNickname = visual.nickname
    visual.nickname = "TAMPERED"
    Assert.equal(
      assert(state:_monVisual({ kind = "box", box = 0, slot = 4 })).nickname,
      originalVisualNickname,
      "mutating a custody visual never corrupts the cached contents snapshot"
    )
    local boxed = originalBoxMon(mons, 0, 4)
    local drifted = assert(mons:preparePcChanges({
      partyRevision = mons:partyRevision(),
      boxRevision = mons:boxRevision(),
    }, {
      boxUpdates = {
        { box = 0, slot = 4, mon = false },
        { box = 0, slot = 5, mon = boxed },
      },
    }))
    drifted.publish()
    Assert.isNil(state:_monVisual({ kind = "box", box = 0, slot = 4 }), "a stale snapshot never hides a cleared occupant")
    local moved = assert(state:_monVisual({ kind = "box", box = 0, slot = 5 }), "a stale snapshot falls back to the domain")
    Assert.notNil(moved.iconKey, "fallback visuals still carry their mon icon key")
    Assert.isTrue(boxReads > 0, "the stale snapshot reads the domain occupant")
    local stored = assert(originalBoxMon(mons, 0, 5))
    local storedNickname = stored.nickname
    moved.nickname = "TAMPERED"
    Assert.equal(assert(originalBoxMon(mons, 0, 5)).nickname, storedNickname, "fallback visuals stay detached from the domain")
  end)
  mons.boxMon = originalBoxMon
  mons.partyMon = originalPartyMon
  catalog.iconSelection = originalIconSelection
  Assert.isTrue(ok, "contents snapshot reuse: " .. tostring(failure))
  state:dispose()
end

-- The presentation snapshot borrows the published view and child facts
-- without allocating detached slot projections; public status still detaches.
function T.presentation_status_borrows_published_facts_without_slot_copies()
  local mons = monService()
  storePartyMon(mons, 0, 0, 4)
  local state = PcStorageState.new(openOptions(mons, 2, "wide"))
  Assert.isTrue(type(state.presentationStatus) == "function", "Storage publishes a presentation snapshot")
  local presentation = assert(state:presentationStatus())
  local published = state:_ensurePublished()
  Assert.isTrue(presentation.visualView == published, "the snapshot borrows the exact published view")
  Assert.isNil(presentation.boxSlots, "the presentation path allocates no detached box slots")
  Assert.isNil(presentation.party, "the presentation path allocates no detached party rows")
  Assert.isNil(presentation.carry, "the presentation path allocates no detached carry")
  Assert.isNil(presentation.childKind, "browsing publishes no child kind")
  local public = state:status()
  Assert.isTrue(public.visualView == published, "public status still rides the published view")
  Assert.isTrue(public.boxSlots ~= published.boxSlots, "public status detaches its box slot array")
  Assert.isTrue(public.boxSlots[5] ~= published.boxSlots[5], "public status detaches each box row")
  Assert.isTrue(public.party[1] ~= published.party[1], "public status detaches each party row")
  state:dispose()
end

return { tests = T }
