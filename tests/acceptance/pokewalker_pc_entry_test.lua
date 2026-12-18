-- Live Pokecenter PC companion child through the booted field: root entry
-- and cancel preservation, the device journey driven by field pointer and
-- key input alone, bound live transfer published at child close
-- (retail saves at stroll start and at return), discard rollback from a
-- pre-transfer durable snapshot, and the warm shortcut bound to the same
-- live save. Save writes are observed at the harness backend, the exact
-- boundary every durable publication crosses.

local Assert = require("tests.support.Assert")
local Journey = require("tests.support.PokewalkerJourney")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")
local PokewalkerDevice = require("game.hgss.src.pokewalker.PokewalkerDevice")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "message-bank:546",
      "audio-bank:702",
      "message-bank:40",
      "message-bank:191",
      "map-data:64",
      "map-data:69",
      "map:64",
      "map:69",
      "pc:global",
      "pokewalker:global",
      "mon-catalog:global",
    },
    tags = { "pokewalker", "pc", "acceptance" },
  },
  tests = {},
}

local function withPokecenter(source, fn)
  local game = Journey.bootPokecenter({ stepSource = source })
  Journey.injectStepSource(game, source)
  local ok, err = xpcall(function()
    Journey.makeLiveEligible(game)
    fn(game)
    Assert.equal(game:renderAttempts(), 0, "companion PC acceptance stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

-- Device input through the field's own input lanes: pointer taps land
-- in host coordinates mapped from pane coordinates through the plan the
-- open child published, and B is the field cancel key.
local function walkerPlan(game)
  Journey.prepareWalkerChild(game)
  return assert(game.runtime.pcApplicationHost:presentationPlan(), "the open companion publishes its plan")
end

local function walkerStatus(game)
  return assert(Journey.hostStatus(game), "the companion child is open")
end

local function tapHost(game, x, y)
  local input = game.runtime.input
  input:pointerDown("mouse:1", x, y)
  game:step()
  input:pointerUp("mouse:1", x, y)
  game:step()
  Journey.prepareWalkerChild(game)
end

local function tapPane(game, x, y)
  local placement = walkerPlan(game).panes[1].placement
  tapHost(game, LayoutGeometry.logicalToHost(placement, x, y))
end

local function tapRect(game, rect)
  tapPane(game, rect.x + rect.width / 2, rect.y + rect.height / 2)
end

local function pressButton(game, name)
  tapRect(game, PokewalkerDevice.BUTTON_RECTS[name])
end

local function pressB(game)
  Journey.pressCancel(game)
  game:step()
  Journey.prepareWalkerChild(game)
end

local function lcd(game)
  return walkerStatus(game).lcd
end

-- Departs box 0 slot 0 on the first unlocked course from the device
-- home with no companion away: CONNECT walks, the retail box lower
-- screen picks the slot, the LCD course page cycles and selects, and
-- the depart question takes YES.
local function departThroughDevice(game)
  pressButton(game, "center")
  Assert.equal(lcd(game).page, "menu", "the centre button opens the menu")
  Assert.equal(lcd(game).item, "connect", "the menu opens on CONNECT")
  pressButton(game, "center")
  Assert.equal(walkerStatus(game).phase, "box", "CONNECT without a companion opens the box picker")
  Assert.isTrue(#walkerPlan(game).frames > 0, "the field frames the box picker")
  tapRect(game, PcStorageGeometry.boxSlotRect(0))
  local course = walkerStatus(game)
  Assert.equal(course.phase, "course", "tapping the boxed companion opens the course page")
  Assert.equal(#walkerPlan(game).frames, 0, "the course picker returns to the bare device")
  Assert.equal(course.selectedBox, 0, "the tapped slot's box is selected")
  Assert.equal(course.selectedSlot, 0, "the tapped slot is selected")
  local firstIndex = lcd(game).index
  pressButton(game, "right")
  if lcd(game).count > 1 then
    Assert.isTrue(lcd(game).index ~= firstIndex, "the right button cycles the course page")
  end
  pressButton(game, "left")
  Assert.equal(lcd(game).index, firstIndex, "the left button cycles back")
  pressButton(game, "center")
  local confirm = walkerStatus(game)
  Assert.equal(confirm.phase, "confirm_depart", "the centre button selects the shown course")
  local unlocked = {}
  for _, courseId in ipairs(confirm.unlockedCourses) do
    if confirm.courses[courseId] ~= nil then
      unlocked[#unlocked + 1] = courseId
    end
  end
  table.sort(unlocked)
  Assert.equal(confirm.selectedCourseId, unlocked[firstIndex], "the shown course is the selected one")
  Assert.equal(lcd(game).selected, "confirm_depart", "the depart question rests on YES")
  pressButton(game, "center")
end

local function departLive(game)
  Journey.activateWalker(game, "depart")
  Journey.activateWalker(game, "select_mon", { box = 0, slot = 0 })
  Journey.activateWalker(game, "select_course", { courseId = 0 })
  Journey.activateWalker(game, "confirm_depart")
end

local function closeWalkerToRoot(game)
  for _ = 1, 8 do
    local host = game.runtime.pcApplicationHost
    if not host:isActive() then
      break
    end
    Journey.activateWalker(game, "back")
    game:step()
  end
  Journey.advanceUntil(game, "the PC root after the companion closes", function()
    return Journey.activeMenuTask(game) ~= nil
  end, 480)
end

function T.tests.pc_root_live_child_transfers_without_writes_then_ordinary_save_publishes()
  local source = Journey.countingSource(0, "ready")
  withPokecenter(source, function(game)
    local runtime = game.runtime
    local baselineWrites = game.lifecycle.saveWrites

    local root = Journey.openPcRoot(game)
    Assert.deepEqual(
      Journey.menuItemValues(root),
      { 0, 1, 4, 2 },
      "the eligible root adds the companion before logoff, preserving Bill, PC and logoff 2"
    )
    Journey.pressCancel(game)
    game:advanceUntil("cancelling the root logs off like before", function(snapshot)
      return not snapshot.fieldLocked and not snapshot.menu.modal
    end, 480)
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "cancelling writes nothing")
    Assert.notNil(runtime.monService:boxMon(0, 0), "cancelling never moves the boxed mon")

    -- The device journey runs on a wide host: the field draws the
    -- device bare with no application frame, and every press maps pane
    -- points through the plan the child publishes.
    runtime:resizePresentation(
      1280,
      720,
      ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 1280, height = 720 },
        role = "world",
        touch = false,
      })
    )
    root = Journey.openPcRoot(game)
    local beforeRoot = root
    Journey.selectMenuValue(game, 4)
    local status = Journey.waitForWalkerChild(game)
    Assert.equal(status.mode or status.sessionMode, "live", "the PC child binds the live session")
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "opening the child writes nothing")
    Assert.isTrue(game.runtime == runtime, "the child never recreates the field")
    local plan = walkerPlan(game)
    Assert.equal(#plan.frames, 0, "the field draws no application frame around the device")
    Assert.equal(lcd(game).page, "home", "the device opens on its home page")

    pressB(game)
    Journey.advanceUntil(game, "B from home returns to the PC root", function()
      local task = Journey.activeMenuTask(game)
      return task ~= nil and task ~= beforeRoot
    end, 480)
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "backing out writes nothing")

    Journey.selectMenuValue(game, 4)
    Journey.waitForWalkerChild(game)
    departThroughDevice(game)
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "live departure writes nothing")
    local bucket = assert(runtime.pokewalkerState, "the live field owns its walker bucket"):capture()
    Assert.notNil(bucket.active, "departure adopts into the live bucket")
    Assert.isNil(runtime.monService:boxMon(0, 0), "the away mon left the live box at once")

    -- The departure feedback reads as an LCD message; B dismisses it home, the
    -- centre button opens the menu, right reaches CARD, and two Bs
    -- step back from the card page through the menu to home.
    Journey.advanceUntil(game, "the departure feedback to finish", function()
      return walkerStatus(game).feedbackActive == nil
    end, 480)
    Assert.equal(lcd(game).page, "message", "the departure reads as an LCD message")
    pressB(game)
    Assert.equal(lcd(game).page, "home", "the away companion rests on the home page")
    pressButton(game, "center")
    pressButton(game, "right")
    Assert.equal(lcd(game).item, "card", "CARD follows CONNECT in the menu")
    pressButton(game, "center")
    Assert.equal(lcd(game).page, "card", "the centre button opens the card")
    pressB(game)
    Assert.equal(lcd(game).item, "card", "B returns to the CARD menu item")
    pressB(game)
    Assert.equal(lcd(game).page, "home", "a second B returns home")

    -- A press outside the device dismisses the child.
    local outsideX, outsideY = 1, 1
    Assert.isNil(
      LayoutGeometry.hostToLogical(plan.panes[1].placement, outsideX, outsideY),
      "the host corner lies outside the device pane"
    )
    source.total = 21
    tapHost(game, outsideX, outsideY)
    Journey.advanceUntil(game, "the outside press returns to the PC root", function()
      return not game.runtime.pcApplicationHost:isActive() and Journey.activeMenuTask(game) ~= nil
    end, 480)
    Journey.exitPcToField(game)
    game:waitForFieldReady()
    -- Retail saves at stroll start: once the child has closed and
    -- the field is stable again, the departure is durable without
    -- any manual Save.
    Journey.advanceUntil(game, "the departure publication", function()
      return game.lifecycle.saveWrites > baselineWrites
    end, 480)
    Assert.isTrue(game.lifecycle.saveWrites > baselineWrites, "closing the child publishes the departure")
    local writesAfterDepart = game.lifecycle.saveWrites
    local durableAway = assert(runtime.saveStore:load(assert(runtime.saveId)))
    Assert.notNil(durableAway.pokewalker.active, "the durable record holds the away companion")
    Assert.isTrue(durableAway.mons.boxes.boxes[1].slots[1] == false, "the durable record has the mon out of the box")

    -- RETURN goes through CONNECT the same way the departure did.
    Journey.openPcRoot(game)
    Journey.selectMenuValue(game, 4)
    Journey.waitForWalkerChild(game)
    pressButton(game, "center")
    Assert.equal(lcd(game).item, "connect", "the menu opens on CONNECT")
    pressButton(game, "center")
    Assert.equal(lcd(game).page, "connect", "CONNECT asks between the return and the gifts")
    Assert.equal(lcd(game).selected, "recall", "the CONNECT choice rests on the return")
    pressButton(game, "center")
    Assert.equal(walkerStatus(game).phase, "confirm_recall", "CONNECT with a companion away asks to return it")
    Assert.equal(lcd(game).selected, "confirm_recall", "the return question rests on YES")
    Journey.pressAction(game)
    Journey.advanceUntil(game, "the confirmed return", function()
      return runtime.pokewalkerState:active() == nil
    end, 60)
    Assert.equal(game.lifecycle.saveWrites, writesAfterDepart, "live recall writes nothing while the child is open")
    local returned = assert(runtime.monService:boxMon(0, 0), "recall returns the mon to its original box")
    Assert.equal(returned.species, "CHIKORITA", "the exact mon came home")
    bucket = runtime.pokewalkerState:capture()
    Assert.isNil(bucket.active, "the live bucket clears on recall")
    Assert.equal(bucket.lifetimeSteps, 21, "the live stroll credited the shared stream delta")
    Assert.equal(bucket.lifetimeWatts, 1, "the live stroll received its Watts")

    -- B dismisses the return result page, then closes from home.
    Journey.advanceUntil(game, "the return feedback to finish", function()
      return walkerStatus(game).feedbackActive == nil
    end, 480)
    Assert.equal(lcd(game).page, "result", "the return reads as the LCD result page")
    pressB(game)
    Assert.equal(lcd(game).page, "home", "B dismisses the result home")
    pressB(game)
    Journey.advanceUntil(game, "B from home returns to the PC root", function()
      return not runtime.pcApplicationHost:isActive() and Journey.activeMenuTask(game) ~= nil
    end, 480)
    Journey.exitPcToField(game)
    game:waitForFieldReady()
    Journey.advanceUntil(game, "the recall publication", function()
      return game.lifecycle.saveWrites > writesAfterDepart
    end, 480)
    Assert.isTrue(game.lifecycle.saveWrites > writesAfterDepart, "closing the child publishes the recall")
    local durable = assert(runtime.saveStore:load(assert(runtime.saveId)))
    Assert.notNil(durable.mons.boxes.boxes[1].slots[1], "the durable record holds the returned mon")
    Assert.isNil(durable.pokewalker.active, "the durable bucket records the completed stroll")
    Assert.equal(durable.pokewalker.lifetimeSteps, 21, "the durable bucket keeps the stroll accounting")
  end)
end

function T.tests.discarded_live_changes_roll_back_with_the_whole_game()
  local source = Journey.countingSource(0, "ready")
  withPokecenter(source, function(game)
    local runtime = game.runtime
    local root = Journey.openPcRoot(game)
    Assert.deepEqual(Journey.menuItemValues(root), { 0, 1, 4, 2 }, "the eligible root offers the companion")
    Journey.selectMenuValue(game, 4)
    Journey.waitForWalkerChild(game)
    departLive(game)
    closeWalkerToRoot(game)
    Journey.exitPcToField(game)
    game:waitForFieldReady()
    -- The departure published itself at child close; this snapshot
    -- is the pre-recall timeline the discard below reboots from.
    Journey.advanceUntil(game, "the departure publication", function()
      return runtime._walkerLiveDirty ~= true
    end, 480)
    local durableAway = assert(runtime.saveStore:load(assert(runtime.saveId)))
    Assert.notNil(durableAway.pokewalker.active, "the saved timeline has the companion away")

    Journey.openPcRoot(game)
    Journey.selectMenuValue(game, 4)
    Journey.waitForWalkerChild(game)
    Journey.activateWalker(game, "recall")
    Journey.activateWalker(game, "confirm_recall")
    Assert.notNil(runtime.monService:boxMon(0, 0), "recall is visible live")
    closeWalkerToRoot(game)
    Journey.exitPcToField(game)

    -- Discard: reboot a fresh runtime from the pre-recall durable
    -- snapshot alone, the same record a crash before the recall
    -- publication would leave behind.
    local restored = Journey.bootPokecenter({ stepSource = source }, Journey.copy(durableAway))
    Journey.injectStepSource(restored, source)
    local ok, err = xpcall(function()
      local bucket = assert(restored.runtime.pokewalkerState):capture()
      Assert.notNil(bucket.active, "discard restores the saved bucket with the rest of the game")
      Assert.isNil(restored.runtime.monService:boxMon(0, 0), "discard restores the saved box with the mon away")
    end, debug.traceback)
    restored:close()
    if not ok then
      error(err, 0)
    end
  end)
end

local function requestWarmLaunch(game)
  local runtime = game.runtime
  for _, name in ipairs({ "requestPokewalkerLaunch", "requestWalkerLaunch", "openPokewalker" }) do
    if type(runtime[name]) == "function" then
      return runtime[name](runtime)
    end
  end
  error("the live field must expose a bound companion launch for the warm shortcut (requestPokewalkerLaunch)", 0)
end

function T.tests.warm_shortcut_binds_current_save_when_idle_and_refuses_when_busy()
  local source = Journey.countingSource(0, "ready")
  withPokecenter(source, function(game)
    local runtime = game.runtime
    game:waitForFieldReady()
    local baselineWrites = game.lifecycle.saveWrites
    local outcome = requestWarmLaunch(game)
    if type(outcome) == "table" then
      Assert.isTrue(outcome.ok ~= false, "a safe idle field accepts the bound launch")
    end
    Journey.waitForWalkerChild(game)
    local status = Journey.hostStatus(game)
    Assert.equal(status.mode or status.sessionMode, "live", "the warm child binds the current live save")
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "the warm launch saves and writes nothing")
    Assert.isTrue(game.runtime == runtime, "the warm launch never recreates the field")
    Journey.activateWalker(game, "back")
    game:advanceUntil("the warm child returns to the same field", function(snapshot)
      return not game.runtime.pcApplicationHost:isActive() and not snapshot.fieldLocked
    end, 480)

    -- A walking player is not a settled idle field: the warm launch
    -- refuses instead of opening the child mid-motion, even though
    -- no modal owner holds the field.
    local player = game.runtime.session.player
    local originalMotion = player.motion
    player.motion = "walking"
    local movingOutcome = requestWarmLaunch(game)
    if type(movingOutcome) == "table" then
      Assert.isFalse(movingOutcome.ok, "a moving player refuses the warm launch")
      Assert.equal(movingOutcome.reason, "busy", "the moving refusal is the ordinary busy refusal")
    end
    Assert.isFalse(game.runtime.pcApplicationHost:isActive(), "the moving refusal opens no child")
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "the moving refusal writes nothing")
    player.motion = originalMotion

    game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_SYS_MET_BILL })
    Journey.openPcRoot(game)
    Assert.isTrue(game:snapshot().fieldLocked, "the PC shell owns the field while busy")
    local busyOutcome = requestWarmLaunch(game)
    if type(busyOutcome) == "table" then
      Assert.isFalse(busyOutcome.ok, "a busy field refuses the warm launch instead of interrupting")
    end
    Assert.isFalse(
      game.runtime.pcApplicationHost:isActive() and Journey.hostStatus(game).app == "pokewalker",
      "the refused launch opens no second child beside the PC shell"
    )
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "the refused launch writes nothing")
    Journey.exitPcToField(game)
  end)
end

return T
