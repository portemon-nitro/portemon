-- The Berry Pots planter through production field composition: the
-- Route 36 script gift stocks the key item, the ordinary Bag opens
-- the planter as a nested child and returns to its cursor, the
-- registered slots open the same planter with no Start Menu and no
-- script lane, a real Bag excursion plants a berry that survives
-- capture and reopening, and no save captures while the planter
-- owns the field. Boots stop before GPU rendering; the per-open
-- preparation lease is bound headlessly at its production seam (the
-- presented lane proves the real art).

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local BagSave = require("libs.hgss.src.save.BagSave")
local BattleDriver = require("tests.acceptance.support.FieldBattleDriver")
local Drive = require("tests.support.BerryPotsDrive")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldState = require("game.hgss.src.field.FieldState")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local LocalClock = require("game.src.LocalClock")
local UnownDrive = require("tests.support.UnownReportDrive")

local T = {
  metadata = {
    capabilities = { "rom_dump", "derived_assets" },
    derivedAssets = {
      "field-runtime",
      "map:7",
      "map-data:7",
      "map:39",
      "map-data:39",
      "map:40",
      "map-data:40",
      "map:41",
      "map-data:41",
      "map:113",
      "map-data:113",
      "map:36",
      "map-data:36",
      "map:78",
      "map-data:78",
      "map:42",
      "map-data:42",
      "map:44",
      "map-data:44",
      "map:73",
      "map-data:73",
      "message-bank:1",
      "message-bank:390",
      "audio-bank:1",
      "berry-pots:global",
    },
    tags = { "field", "berry_pots", "acceptance" },
  },
  tests = {},
}

local TOWER_MAP = "MAP_BURNED_TOWER_1F"
local ROUTE_36_MAP = "MAP_ROUTE_36"
local PLANTER = "BERRY_POTS"
local GIFT_SCRIPT = "vanilla.hgss.scr_seq.0243.script_000"

local function callbacks(game)
  return setmetatable({
    runtime = {
      input = game.runtime.input,
      actionKeys = game.runtime.actionKeys,
      cancelKeys = game.runtime.cancelKeys,
      menuKeys = game.runtime.menuKeys,
    },
  }, FieldState)
end

-- A live screen-shaped adapter over the production child's published
-- status, so the shared rig reads either route identically.
local function asScreen(getStatus)
  return {
    status = function()
      return getStatus()
    end,
  }
end

local function childScreen(game)
  return asScreen(function()
    return Drive.childStatusOf(game)
  end)
end

local function pressShortcut(game, state, key)
  state:keypressed(key)
  game:step()
  state:keyreleased(key)
  game:step()
end

local function tapDirectionKey(state, game, key)
  state:keypressed(key)
  game:step()
  state:keyreleased(key)
end

local function pressConfirmEdge(game)
  game.runtime.input:pressAction("key:return")
  game:step()
  game.runtime.input:releaseAction("key:return")
  game:step()
end

local function pressCancelEdge(game)
  game.runtime:pressCancel()
  game:step()
  game.runtime:releaseCancel()
  game:step()
end

local function bootTower(fn, seedBag)
  local clockState = { now = Drive.BASE }
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId)
      local gameState = FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = TOWER_MAP, fieldX = 10, fieldZ = 10, facing = "south" },
      })
      gameState.bag = BagSave.empty()
      if seedBag ~= nil then
        seedBag(gameState.bag)
      end
      return gameState
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = TOWER_MAP,
    save = "fresh",
    fieldOptions = {
      recordingScriptHosts = true,
      localClock = LocalClock.new(function()
        return clockState.now
      end),
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game, clockState)
    Assert.isNil(
      game.runtime.errorText,
      "the production field must remain healthy: " .. tostring(game.runtime.errorText)
    )
    Assert.equal(game:renderAttempts(), 0, "the planter journey must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

function T.tests.the_route_36_gift_grants_the_planter_and_berries()
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId)
      local gameState = FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = ROUTE_36_MAP, fieldX = 31, fieldZ = 23, facing = "north" },
      })
      gameState.bag = BagSave.empty()
      gameState.bag.pockets.key_items = { { item = "SQUIRTBOTTLE", quantity = 1 } }
      return gameState
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = ROUTE_36_MAP,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    local bag = assert(game.runtime.bagService, "the production field owns the live Bag")
    local mons = assert(game.runtime.monService, "the production field owns the live party")
    Assert.isTrue(
      mons:giveMon({ species = "TYPHLOSION", level = 50, form = 0, location = 7 }),
      "setup lead joins through the live mon owner"
    )
    game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_GOT_BAG })
    -- Retail entry (scr_seq_R36_000) routes to the grant-less copy _0261
    -- while FLAG_HIDE_GOLDENROD_FLOWERSHOP_GIRL (464) is clear; set it as
    -- if the flower-shop event completed so the first copy reaches the
    -- SQUIRTBOTTLE-gated menu/battle/gift path (_00B9 -> _00E0).
    game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_HIDE_GOLDENROD_FLOWERSHOP_GIRL })
    local binding, releases = Drive.bindHeadlessBerryPots(game.runtime)

    -- Stand south of the Sudowoodo-like actor the gift script moves,
    -- through production movement only. Route 36's Sudowoodo is ROM
    -- object event 4 (declared cell 415,246, hidden behind
    -- FLAG_HIDE_ROUTE_36_SUDOWOODO); the field snapshot keys actors by
    -- "map:<mapId>:object:<objectEventId>" and publishes numeric sprite
    -- ids, never the "USOKKY" source name, so the lookup names the
    -- object event instead of the sprite.
    local sudowoodo = game:actor("map:" .. tostring(game:snapshot().mapId) .. ":object:4")
    Assert.notNil(sudowoodo, "the Route 36 Sudowoodo actor stands on the gift map")
    local player = game:snapshot().player
    Assert.isTrue(
      math.abs(player.fieldX - sudowoodo.fieldX) + math.abs(player.fieldZ - sudowoodo.fieldZ) == 1,
      "the player boots beside the Sudowoodo actor"
    )
    game:face("north")

    game:startScript(GIFT_SCRIPT)
    local granted = false
    for _ = 1, 4000 do
      if bag:quantity(PLANTER) >= 1 and bag:quantity("ORAN_BERRY") >= 3 and bag:quantity("PECHA_BERRY") >= 3 then
        granted = true
        break
      end
      local coordinator = game.runtime.battleCoordinator
      if coordinator ~= nil and coordinator:activeBattle() ~= nil then
        -- The Lv.20 static Sudowoodo must be won (KO or caught, never a
        -- draw) to reach the _00E0 grant block; the wild decision
        -- requests carry no per-actor move lists, so drive unconditional
        -- strikes with the lead's first move slot (cf. the scripted-wild
        -- strike pattern), declining only learned-move prompts. Scoped to
        -- this encounter; the shared BattleDriver is untouched.
        BattleDriver.drive(game, function(request)
          if request.kind == "learn_move" then
            return BattleDriver.decline(request)
          end
          return BattleDriver.strike(request)
        end, 6000)
      elseif game:snapshot().dialogue.modal then
        pressConfirmEdge(game)
      else
        game:step()
      end
    end
    Assert.isTrue(
      granted,
      "the Route 36 gift script grants the planter, three Oran, and three Pecha (planter="
        .. bag:quantity(PLANTER)
        .. ", oran="
        .. bag:quantity("ORAN_BERRY")
        .. ", pecha="
        .. bag:quantity("PECHA_BERRY")
        .. ", foreground="
        .. tostring(game:snapshot().foregroundScript)
        .. ")"
    )
    -- The grant lands mid-script (NPCMsg _00018, CloseMsg, and the exit
    -- movements still follow), so drain the remaining modal dialogue with
    -- confirm edges until the foreground lane releases.
    local finished = false
    for _ = 1, 1800 do
      if game:snapshot().foregroundScript == nil then
        finished = true
        break
      end
      if game:snapshot().dialogue.modal then
        pressConfirmEdge(game)
      else
        game:step()
      end
    end
    Assert.isTrue(finished, "the gift script finishes")
    -- The won static battle must also retire the tree: the map's on-load
    -- script converts the engaging flag into the hide flag and deletes the
    -- actor as the field restores, before the gift script resumes.
    Assert.isTrue(
      game.runtime.scripts.worldState:isFlagSet(FieldScriptSymbols.flagsByName.FLAG_HIDE_ROUTE_36_SUDOWOODO),
      "the won Sudowoodo battle sets its hide flag as the field restores"
    )
    Assert.isNil(
      game:actor("map:" .. tostring(game:snapshot().mapId) .. ":object:4"),
      "the Sudowoodo tree leaves the field after the won battle"
    )
    -- The north-facing post-battle scene plays out: the player steps back
    -- south from the tree tile, and after the gifts the girl runs west
    -- off the route and hides.
    local afterPlayer = game:snapshot().player
    Assert.equal(afterPlayer.fieldX, player.fieldX, "the player keeps their column through the scene")
    Assert.equal(afterPlayer.fieldZ, player.fieldZ + 1, "the player steps south after the battle")
    Assert.isNil(
      game:actor("map:" .. tostring(game:snapshot().mapId) .. ":object:5"),
      "the girl runs west and hides after the gifts"
    )
    Assert.equal(bag:quantity(PLANTER), 1, "the gift leaves exactly one planter")
    Assert.equal(bag:quantity("ORAN_BERRY"), 3, "the gift leaves three Oran berries")
    Assert.equal(bag:quantity("PECHA_BERRY"), 3, "the gift leaves three Pecha berries")
    Drive.unbindBerryPots(game.runtime, binding)
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

-- The ordinary Bag route on a quiet map: Start Menu -> Bag -> Key
-- Items -> Use opens the nested planter, no save captures under it,
-- and closing returns to the same Bag browse cursor with the key
-- item untouched and the revision unchanged.
function T.tests.the_bag_opens_the_planter_and_returns_to_its_cursor()
  bootTower(function(game)
    local state = callbacks(game)
    local bag = assert(game.runtime.bagService, "the production field owns the live Bag")
    bag:add(PLANTER, 1)
    bag:add("SQUIRTBOTTLE", 1)
    game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_GOT_BAG })
    local binding, releases = Drive.bindHeadlessBerryPots(game.runtime)
    local revisionBefore = bag:revision()

    UnownDrive.openBag(game, state)
    UnownDrive.focusBagItem(game, state, PLANTER)
    local useSlot = UnownDrive.openItemUseSlot(game, PLANTER)
    UnownDrive.selectActionSlot(game, state, useSlot)
    game:advanceUntil("the planter child owns the Bag flow", function()
      local status = game.runtime.applicationHost:status()
      return status.phase == "application" and status.application ~= nil and status.application.page == "berry_pots"
    end, 600)
    Assert.isNil(game.runtime:captureGameSave(), "no save captures while the nested planter owns the Bag")
    Assert.equal(bag:quantity(PLANTER), 1, "opening the planter consumes no key item")
    Assert.equal(bag:revision(), revisionBefore, "opening the planter changes no inventory")

    Drive.waitApplicationInputPhase(game)
    pressCancelEdge(game)
    game:advanceUntil("closing the planter returns to the Bag browse page", function()
      local status = game.runtime.applicationHost:status()
      if status.phase ~= "application" or status.application == nil then
        return false
      end
      if status.application.page ~= "bag_browse" then
        return false
      end
      local child = status.application.child
      return child ~= nil and child.selected ~= nil and child.selected.item == PLANTER
    end, 900)
    Assert.equal(bag:quantity(PLANTER), 1, "closing the planter consumes no key item")
    Assert.equal(bag:revision(), revisionBefore, "the whole Bag visit leaves the revision unchanged")
    Assert.equal(game.runtime.menuInputMode, "buttons", "the B close publishes buttons modality")
    Assert.equal(releases(), 1, "the nested planter lease releases exactly once")
    Drive.unbindBerryPots(game.runtime, binding)
  end)
end

function T.tests.the_registered_shortcuts_open_without_a_menu_and_restore_the_field()
  bootTower(function(game)
    local state = callbacks(game)
    local bag = assert(game.runtime.bagService, "the production field owns the live Bag")
    bag:add(PLANTER, 1)
    local binding, releases = Drive.bindHeadlessBerryPots(game.runtime)
    Assert.equal(bag:tryRegister(PLANTER), "slot1", "the planter occupies the first registered slot")
    local before = game:snapshot().player
    local revisionBefore = bag:revision()

    pressShortcut(game, state, "y")
    Drive.waitApplicationOpen(game, "the registered Y shortcut")
    local status = Drive.applicationStatusOf(game.runtime)
    Assert.isNil(status.menu, "the registered route retains no Start Menu")
    Assert.equal(status.applicationId, "berry_pots", "the host names the direct planter destination")
    Assert.isNil(game:snapshot().foregroundScript, "the registered route starts no script lane")
    Assert.isNil(game.runtime:captureGameSave(), "no save captures while the registered planter runs")

    Drive.waitApplicationInputPhase(game)
    local screen = childScreen(game)
    local committed = Drive.childStatusOf(game)
    Assert.notNil(committed.assets, "the registered planter publishes its committed assets")
    Assert.equal(type(committed.assets.visuals), "table", "the route carries the prepared visual tree")
    Assert.notNil(
      committed.assets.visuals.backgrounds.top,
      "the route selects the top pane through the bundle"
    )
    Assert.notNil(committed.assets.visuals.common.soil, "the route selects the soil clip through the bundle")
    Assert.equal(type(committed.assets.visuals.plants), "table", "the route carries the plant groups")
    Assert.notNil(committed.assets.texts and committed.assets.texts:get("roles", "idle"), "the route prepares its text")
    Assert.isNil(committed.assets.images, "the route publishes no raw image map")
    Assert.isNil(committed.assets.prepared, "the route publishes no prepared record map")
    Assert.isNil(committed.assets.manifest, "the route publishes no manifest")
    Assert.equal(Drive.selectedIndexOf(screen), 0, "the registered planter opens on the first pot")
    game.runtime:press("east")
    game:step()
    game.runtime:release("east")
    game:step()
    Assert.equal(Drive.selectedIndexOf(screen), 1, "the registered planter answers pot navigation")

    pressCancelEdge(game)
    game:advanceUntil("closing the registered planter restores the field", function()
      return not Drive.applicationOpen(game.runtime)
    end, 900)
    local after = game:snapshot().player
    Assert.equal(after.fieldX, before.fieldX, "the return lands on the same tile x")
    Assert.equal(after.fieldZ, before.fieldZ, "the return lands on the same tile z")
    Assert.equal(game:snapshot().mapSymbol, TOWER_MAP, "the return lands on the same map")
    Assert.equal(bag:quantity(PLANTER), 1, "the registered visit consumes no key item")
    Assert.equal(bag:revision(), revisionBefore, "the registered visit changes no inventory")
    Assert.deepEqual(bag:registeredItems(), { PLANTER }, "the planter stays registered after the visit")
    Assert.equal(releases(), 1, "the registered per-open lease releases exactly once")
    Assert.notNil(game.runtime:captureGameSave(), "ordinary saving works once the planter closes")

    -- The Start Menu registered tab rides the same slot edge: open
    -- the menu and tap the first tab's generated hit rectangle.
    game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_GOT_BAG })
    for _ = 1, 6 do
      if game.runtime.applicationHost:status().phase == "menu" then
        break
      end
      game.runtime:pressMenu()
      game:step()
      game.runtime:releaseMenu()
      for _ = 1, 60 do
        game:step()
        if game.runtime.applicationHost:status().phase == "menu" then
          break
        end
      end
    end
    Assert.equal(game.runtime.applicationHost:status().phase, "menu", "the Start Menu opens for the tab tap")
    local menuStatus = assert(game.runtime.applicationHost:status().menu, "the Start Menu publishes its plan")
    local placement = nil
    for _, pane in ipairs(assert(menuStatus.presentation.panes, "the menu plan carries its panes")) do
      if pane.interactive then
        placement = pane.placement
      end
    end
    local tab =
      assert(game.runtime.uiManifest.startMenu.registeredItems[1].button, "the first registered tab publishes")
    local centerX = tab.anchor.x + tab.visual.offset.x + tab.visual.rect.width / 2
    local centerY = tab.anchor.y + tab.visual.offset.y + tab.visual.rect.height / 2
    local hostX, hostY =
      LayoutGeometry.logicalToHost(assert(placement, "the menu plan places its interactive pane"), centerX, centerY)
    Assert.notNil(hostX, "the registered tab point is visible")
    game.runtime.input:pointerDown("acceptance:berry-pots:tab", hostX, hostY)
    game:step()
    game.runtime.input:pointerUp("acceptance:berry-pots:tab", hostX, hostY)
    game:step()
    Drive.waitApplicationOpen(game, "the registered tab tap")
    Assert.isNil(game.runtime.applicationHost:status().menu, "the tab route retains no Start Menu")
    Drive.waitApplicationInputPhase(game)
    pressCancelEdge(game)
    game:advanceUntil("closing the tapped planter restores the field", function()
      return not Drive.applicationOpen(game.runtime)
    end, 900)
    Assert.equal(releases(), 2, "the tab-tap visit releases its lease exactly once")
    Assert.deepEqual(bag:registeredItems(), { PLANTER }, "the planter stays registered after the tap visit")
    Drive.unbindBerryPots(game.runtime, binding)
  end)
end

function T.tests.a_missing_or_stale_registration_admits_no_planter()
  bootTower(function(game)
    local state = callbacks(game)
    local bag = assert(game.runtime.bagService, "the production field owns the live Bag")
    Assert.equal(bag:quantity(PLANTER), 0, "the fresh profile owns no planter")
    Assert.isNil(bag:tryRegister(PLANTER), "an unowned planter cannot register")
    pressShortcut(game, state, "y")
    for _ = 1, 180 do
      game:step()
    end
    Assert.isFalse(Drive.applicationOpen(game.runtime), "an unowned shortcut opens no planter")
    Assert.isNil(game:snapshot().foregroundScript, "a refused shortcut starts no script")

    bag:add(PLANTER, 1)
    Assert.equal(bag:tryRegister(PLANTER), "slot1", "setup registers the planter")
    Assert.isTrue(bag:unregister(PLANTER), "setup removes the stale registration")
    local binding = Drive.bindHeadlessBerryPots(game.runtime)
    pressShortcut(game, state, "y")
    pressShortcut(game, state, "u")
    for _ = 1, 180 do
      game:step()
    end
    Assert.isFalse(Drive.applicationOpen(game.runtime), "a removed registration opens no planter")
    Assert.isNil(game:snapshot().foregroundScript, "a removed registration starts no script")
    Assert.equal(bag:quantity(PLANTER), 1, "refused shortcuts consume nothing")
    Drive.unbindBerryPots(game.runtime, binding)
  end)
end

function T.tests.a_failed_preparation_surfaces_through_the_host_and_releases()
  bootTower(function(game)
    local state = callbacks(game)
    local bag = assert(game.runtime.bagService, "the production field owns the live Bag")
    bag:add(PLANTER, 1)
    Assert.equal(bag:tryRegister(PLANTER), "slot1", "setup registers the planter")
    local cause = "acceptance injected planter preparation failure"
    local binding, releases = Drive.bindFailingBerryPots(game.runtime, cause)
    -- Drive plumbing: the terminal host failure rethrows out of the
    -- runtime step that publishes it; step tolerantly until the host
    -- phase itself reports the failure (assertions below unchanged).
    pcall(pressShortcut, game, state, "y")
    for _ = 1, 900 do
      if game.runtime.applicationHost:status().phase == "failed" then
        break
      end
      pcall(function()
        game:step()
      end)
    end
    Assert.equal(
      game.runtime.applicationHost:status().phase,
      "failed",
      "the failed planter preparation reaches the host"
    )
    local host = game.runtime.applicationHost
    Assert.isTrue(
      tostring(host:error()):find(cause, 1, true) ~= nil,
      "the host retains the preparation cause: " .. tostring(host:error())
    )
    Assert.isNil(host:status().menu, "a failed direct launch fabricates no Start Menu")
    Assert.equal(releases(), 1, "the failed per-open lease releases exactly once")
    Assert.equal(bag:quantity(PLANTER), 1, "the failed launch consumes nothing")
    Drive.unbindBerryPots(game.runtime, binding)
  end)
end

function T.tests.a_planted_berry_survives_capture_and_reopening()
  bootTower(function(game, clockState)
    local state = callbacks(game)
    local bag = assert(game.runtime.bagService, "the production field owns the live Bag")
    bag:add(PLANTER, 1)
    bag:add("CHERI_BERRY", 2)
    Assert.equal(bag:tryRegister(PLANTER), "slot1", "setup registers the planter")
    local binding, releases = Drive.bindHeadlessBerryPots(game.runtime, nil, { delayedChangePending = 12 })

    local function openPlanter()
      pressShortcut(game, state, "y")
      Drive.waitApplicationOpen(game, "the registered planter")
      Drive.waitApplicationInputPhase(game)
      return childScreen(game)
    end

    local screen = openPlanter()
    game:advanceUntil("the empty planter idle prompt", function()
      return Drive.messageRoleOrNil(childScreen(game)) == "idle"
    end, 600)
    _ = screen
    pressConfirmEdge(game)
    game:advanceUntil("the empty-soil context opens", function()
      return #Drive.menuRowsOf(childScreen(game)) == 3
    end, 300)
    tapDirectionKey(state, game, "s")
    pressConfirmEdge(game)
    game:advanceUntil("the Berries excursion opens", function()
      return Drive.isBagChild({
        status = function()
          return Drive.childStatusOf(game)
        end,
      })
    end, 600)
    local bagScreen = {
      status = function()
        return Drive.childStatusOf(game)
      end,
    }
    Assert.equal(Drive.bagChildOf(bagScreen).pocket, "berries", "the excursion shows only Berries")
    Assert.equal(Drive.bagChildOf(bagScreen).selected.item, "CHERI_BERRY", "the stocked berry stands selected")
    -- Drive plumbing: confirm edges sent during the Bag child's
    -- opening gate are consumed there; step until it settles.
    game:advanceUntil("the Bag child's opening settles", function()
      return Drive.bagChildOf(bagScreen).phase ~= "opening"
    end, 300)
    pressConfirmEdge(game)
    game:advanceUntil("the berry action menu opens", function()
      return Drive.bagChildOf(bagScreen).state == "action_menu"
    end, 300)
    Assert.equal(Drive.bagChildOf(bagScreen).actionNode, 0, "the choice row holds focus in the action menu")
    pressConfirmEdge(game)
    game:advanceUntil("the planted berry returns to the pots", function()
      return not Drive.isBagChild(bagScreen) and game.runtime.berryPots:pot(0).stage == 1
    end, 900)
    Assert.equal(game.runtime.berryPots:pot(0).berryKey, "CHERI_BERRY", "the chosen berry is planted")
    Assert.equal(bag:quantity("CHERI_BERRY"), 1, "planting takes exactly one berry")
    Assert.isNil(game.runtime:captureGameSave(), "no save captures while the planter still owns the field")
    -- The post-return projection is still preparing: no assets stand,
    -- and a confirm edge lands nowhere instead of replaying later.
    local pendingChild = Drive.childStatusOf(game)
    Assert.isTrue(pendingChild.preparing, "the post-return projection gates on preparation")
    Assert.isNil(pendingChild.assets, "the pending return exposes no stale assets")
    pressConfirmEdge(game)
    Assert.deepEqual(Drive.menuRowsOf(childScreen(game)), {}, "a confirm during post-return preparation opens nothing")
    Assert.equal(bag:quantity("CHERI_BERRY"), 1, "pending input never reapplies the planted berry")

    -- Drive plumbing: the planted message wait must settle (its ack
    -- or timeout) before a cancel edge can close from idle.
    Drive.waitApplicationInputPhase(game)
    Assert.equal(bag:quantity("CHERI_BERRY"), 1, "readiness never spends the planted berry twice")
    Assert.notNil(Drive.childStatusOf(game).assets, "the ready return publishes its assets")
    pressCancelEdge(game)
    game:advanceUntil("the planter closes", function()
      return not Drive.applicationOpen(game.runtime)
    end, 900)
    Assert.equal(releases(), 1, "the first open releases its lease once")
    Drive.unbindBerryPots(game.runtime, binding)

    clockState.now = Drive.laterMinutes(900)
    game:restart()
    game:waitForFieldEntry()
    state = callbacks(game)
    local binding2, releases2 = Drive.bindHeadlessBerryPots(game.runtime)
    local reopenedBag = assert(game.runtime.bagService, "the restarted field owns the live Bag")
    Assert.equal(reopenedBag:quantity("CHERI_BERRY"), 1, "the planted berry stays taken after capture")
    local reopened = openPlanter()
    local pots = assert(game.runtime.berryPots, "the restarted field owns the pot domain")
    Assert.equal(pots:pot(0).berryKey, "CHERI_BERRY", "the planted berry persists across capture")
    Assert.equal(pots:pot(0).stage, 5, "the reopened planter catches the berry up to ripe")
    Assert.equal(Drive.selectedIndexOf(reopened), 0, "reopening selects the first pot again")
    pressCancelEdge(game)
    game:advanceUntil("the reopened planter closes", function()
      return not Drive.applicationOpen(game.runtime)
    end, 900)
    Assert.equal(releases2(), 1, "the reopened planter releases its lease once")
    local capture = assert(game.runtime:captureGameSave(), "ordinary saving works after the planter closes")
    Assert.equal(capture.berryPots.pots[1].stage, 5, "the saved bucket carries the ripe pot")
    Assert.equal(capture.berryPots.pots[1].berryKey, "CHERI_BERRY", "the saved bucket carries the berry")
    Drive.unbindBerryPots(game.runtime, binding2)
  end)
end

return T
