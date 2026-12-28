-- Production-composed Running Shoes toggle on the Start Menu. The retail
-- touch button appears only once the shoes are owned; a fresh touch inside
-- its generated rectangle flips the persisted auto-run lock, and while the
-- lock holds B for the player every ordinary step runs without any held
-- button. Without the shoes the menu presents no toggle and the same touch
-- changes nothing.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local StartMenuFacts = require("tests.acceptance.support.StartMenuFacts")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = { "field-runtime", "map:7" },
    tags = { "field", "menu", "start-menu", "running-shoes" },
  },
  tests = {},
}

local function withGame(hasShoes, fn)
  local harness = AcceptanceHarness.new()
  local defaultFactory = harness.gameFactory
  harness.gameFactory = function(versionId, map)
    local game = defaultFactory(versionId, map)
    game.playerData.profile.runningShoes = hasShoes
    return game
  end
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = "MAP_BURNED_TOWER_1F",
    save = "fresh",
    fieldOptions = {
      screenTopology = ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 256, height = 192 },
        role = "world",
        touch = false,
      }),
      viewportWidth = 256,
      viewportHeight = 192,
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    -- The toggle lives on the Start Menu, whose source draws only unlocked
    -- actions; the right column gives this scenario a menu without replaying
    -- the Player House opening.
    StartMenuFacts.grantRightColumn(game)
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "Running Shoes acceptance must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function menuStatus(game)
  local status = game.runtime.applicationHost:status()
  Assert.equal(status.phase, FieldApplicationHost.PHASES.menu, "the Start Menu must own the field tick")
  return assert(status.menu)
end

local function toggleMenu(game, phase)
  game.runtime:pressMenu()
  game:step()
  game.runtime:releaseMenu()
  game:advanceUntil("the Start Menu " .. phase, function()
    return (game.runtime.applicationHost:status().phase == FieldApplicationHost.PHASES.menu) == (phase == "opens")
  end, 30)
end

local function tapShoes(game)
  local rect = game.runtime.uiManifest.startMenu.runningShoes.hitRect
  local x, y = rect.x + rect.width / 2, rect.y + rect.height / 2
  game.runtime.input:pointerDown("acceptance:running-shoes", x, y)
  game:step()
  game.runtime.input:pointerUp("acceptance:running-shoes", x, y)
  game:step()
end

local function navigate(game, direction)
  local source = "acceptance:running-shoes:" .. direction
  game.runtime.input:pressDirection(direction, source)
  game:step()
  game.runtime.input:releaseDirection(source)
  return menuStatus(game)
end

local function focusShoes(game)
  -- The granted right-column actions expose trainer card, save and options
  -- in their source-backed positions 4..6. Follow that graph to its
  -- lower-right action, then enter the separate control with the D-pad.
  Assert.equal(menuStatus(game).selectedPosition, 4, "the right-column selection starts at its first drawn slot")
  Assert.equal(navigate(game, "south").selectedPosition, 5, "down follows the source menu graph")
  Assert.equal(navigate(game, "south").selectedPosition, 6, "down reaches the lower-right source action")
  return navigate(game, "east")
end

-- Ticks one unheld ordinary step takes, in the first walkable direction.
local function ticksPerTile(game)
  local direction
  for _, candidate in ipairs({ "south", "north", "west", "east" }) do
    if game.runtime.player:resolveStep(candidate) ~= nil then
      direction = candidate
      break
    end
  end
  assert(direction, "no walkable direction from the player's tile")
  local before = game:snapshot().player
  game:face(direction)
  game.runtime:press(direction)
  local ticks = 0
  repeat
    game:step()
    ticks = ticks + 1
    local now = game:snapshot().player
    assert(ticks <= 20, "the player never committed a tile")
  until now.fieldX ~= before.fieldX or now.fieldZ ~= before.fieldZ
  game.runtime:release(direction)
  game:advanceUntil("the step settles", function(snapshot)
    return snapshot.player.motion == "idle"
  end, 20)
  return ticks
end

function T.tests.controller_and_touch_toggle_the_persisted_lock_that_runs_without_b()
  withGame(true, function(game)
    local profile = game.runtime.playerData.profile
    Assert.equal(ticksPerTile(game), 8, "without B or the lock the player walks")

    toggleMenu(game, "opens")
    Assert.equal(menuStatus(game).runningShoes.locked, false, "the owned shoes present their toggle, unlocked")
    Assert.deepEqual(
      focusShoes(game).shortcutFocus,
      { kind = "running_shoes" },
      "D-pad navigation focuses the shoes without replacing normal selection"
    )
    game.runtime:pressAction()
    game:step()
    game.runtime:releaseAction()
    Assert.deepEqual(menuStatus(game).runningShoes, { locked = true }, "confirm locks auto-run")
    Assert.deepEqual(
      menuStatus(game).shortcutFocus,
      { kind = "running_shoes" },
      "confirming the shoes keeps the menu and shoes focus open"
    )
    Assert.equal(game.runtime.applicationHost:status().phase, FieldApplicationHost.PHASES.menu)
    game.runtime:pressAction()
    game:step()
    game.runtime:releaseAction()
    Assert.deepEqual(menuStatus(game).runningShoes, { locked = false }, "a second confirm unlocks auto-run")
    Assert.deepEqual(
      menuStatus(game).shortcutFocus,
      { kind = "running_shoes" },
      "a second confirm unlocks auto-run exactly once and keeps the menu open"
    )
    Assert.equal(navigate(game, "west").selectedPosition, 6, "left returns to the remembered normal action")

    tapShoes(game)
    Assert.deepEqual(menuStatus(game).runningShoes, { locked = true }, "a fresh touch still locks auto-run")
    Assert.deepEqual(menuStatus(game).shortcutFocus, { kind = "running_shoes" })
    Assert.isTrue(profile.runningShoesLock, "the lock lives in the saved profile")
    toggleMenu(game, "closes")
    Assert.isTrue(
      assert(game.runtime:captureGameSave()).playerData.profile.runningShoesLock,
      "a save captures the lock"
    )
    Assert.equal(ticksPerTile(game), 4, "the lock runs without holding B")

    toggleMenu(game, "opens")
    tapShoes(game)
    Assert.deepEqual(menuStatus(game).runningShoes, { locked = false }, "a second touch unlocks")
    Assert.deepEqual(menuStatus(game).shortcutFocus, { kind = "running_shoes" })
    toggleMenu(game, "closes")
    Assert.equal(ticksPerTile(game), 8, "the unlocked player walks again")
  end)
end

-- The same Right-press shortcut entry reaches the registered-item tab
-- above the shoes toggle: focus lands on the tab, and confirming it uses
-- the registered item through the production field composition.
function T.tests.dpad_focus_reaches_a_registered_item_and_uses_it()
  withGame(true, function(game)
    local bag = game.runtime.bagService
    Assert.isTrue(bag:add("BICYCLE", 1), "setup stocks the bicycle")
    Assert.equal(bag:tryRegister("BICYCLE"), "slot1", "setup registers the bicycle in the first slot")

    toggleMenu(game, "opens")
    Assert.equal(menuStatus(game).selectedPosition, 4, "the right-column selection starts at its first drawn slot")
    local focused = navigate(game, "east")
    Assert.deepEqual(
      focused.shortcutFocus,
      { kind = "registered_item", slot = 1 },
      "Right from the top right-column action focuses the first registered tab"
    )
    Assert.equal(focused.selectedPosition, 4, "the normal selection stays remembered under tab focus")
    Assert.deepEqual(navigate(game, "south").shortcutFocus, { kind = "running_shoes" }, "Down traverses to the shoes toggle")
    Assert.deepEqual(
      navigate(game, "north").shortcutFocus,
      { kind = "registered_item", slot = 1 },
      "Up traverses back to the tab"
    )
    Assert.equal(navigate(game, "west").selectedPosition, 4, "Left returns to the ingress action")
    Assert.isNil(menuStatus(game).shortcutFocus, "Left clears shortcut focus")

    navigate(game, "east")
    game.runtime:pressAction()
    game:step()
    game.runtime:releaseAction()
    game:advanceUntil("the menu closes and the field refuses the bicycle indoors", function()
      return game.runtime.applicationHost:status().phase ~= FieldApplicationHost.PHASES.menu
        and game:snapshot().dialogue.modal == true
    end, 60)
    Assert.isFalse(
      game.runtime.applicationHost:status().phase == FieldApplicationHost.PHASES.menu,
      "confirming the focused tab closes the menu and uses the registered item"
    )
  end)
end

function T.tests.start_menu_without_the_shoes_presents_no_toggle()
  withGame(false, function(game)
    toggleMenu(game, "opens")
    Assert.isNil(menuStatus(game).runningShoes, "no shoes, no toggle")
    tapShoes(game)
    Assert.isFalse(
      game.runtime.playerData.profile.runningShoesLock,
      "the touch region does not exist without the shoes"
    )
  end)
end

return T
