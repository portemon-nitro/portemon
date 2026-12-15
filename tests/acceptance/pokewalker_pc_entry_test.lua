-- Live Pokecenter PC companion child through the booted field: root entry
-- and cancel preservation, bound live transfer published at child close
-- (retail saves at stroll start and at return), discard rollback from a
-- pre-transfer durable snapshot, and the warm shortcut bound to the same
-- live save. Save writes are observed at the harness backend, the exact
-- boundary every durable publication crosses.

local Assert = require("tests.support.Assert")
local Journey = require("tests.support.PokewalkerJourney")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")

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

    root = Journey.openPcRoot(game)
    local beforeRoot = root
    Journey.selectMenuValue(game, 4)
    local status = Journey.waitForWalkerChild(game)
    Assert.equal(status.mode or status.sessionMode, "live", "the PC child binds the live session")
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "opening the child writes nothing")
    Assert.isTrue(game.runtime == runtime, "the child never recreates the field")

    Journey.activateWalker(game, "back")
    Journey.advanceUntil(game, "back returns to the PC root", function()
      local task = Journey.activeMenuTask(game)
      return task ~= nil and task ~= beforeRoot
    end, 480)
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "backing out writes nothing")

    Journey.selectMenuValue(game, 4)
    Journey.waitForWalkerChild(game)
    departLive(game)
    Assert.equal(game.lifecycle.saveWrites, baselineWrites, "live departure writes nothing")
    local bucket = assert(runtime.pokewalkerState, "the live field owns its walker bucket"):capture()
    Assert.notNil(bucket.active, "departure adopts into the live bucket")
    Assert.isNil(runtime.monService:boxMon(0, 0), "the away mon left the live box at once")

    source.total = 21
    closeWalkerToRoot(game)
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

    Journey.openPcRoot(game)
    Journey.selectMenuValue(game, 4)
    Journey.waitForWalkerChild(game)
    Journey.activateWalker(game, "recall")
    Journey.activateWalker(game, "confirm_recall")
    Assert.equal(game.lifecycle.saveWrites, writesAfterDepart, "live recall writes nothing while the child is open")
    local returned = assert(runtime.monService:boxMon(0, 0), "recall returns the mon to its original box")
    Assert.equal(returned.species, "CHIKORITA", "the exact mon came home")
    bucket = runtime.pokewalkerState:capture()
    Assert.isNil(bucket.active, "the live bucket clears on recall")
    Assert.equal(bucket.lifetimeSteps, 21, "the live stroll credited the shared stream delta")
    Assert.equal(bucket.lifetimeWatts, 1, "the live stroll received its Watts")

    closeWalkerToRoot(game)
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
    local restored = Journey.bootPokecenter(
      { stepSource = source },
      Journey.copy(durableAway)
    )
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
  error(
    "the live field must expose a bound companion launch for the warm shortcut (requestPokewalkerLaunch)",
    0
  )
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
