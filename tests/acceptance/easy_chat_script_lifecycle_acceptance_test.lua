-- Script-owned editor lifecycle through the production field: while
-- the retail greeting interaction owns its editor child, implicit saves
-- refuse capture and held confirmation neither moves the player nor
-- answers anything; cancelling the owning script releases the child,
-- its capture, and its resource lease exactly once with no published
-- result; and a preparation failure propagates its original error while
-- retaining the last good scene. Every leg boots the real field runtime
-- over real maps, scripts, and state owners; only host audio, host input
-- snapshots, the wall clock, and the save root are recording
-- boundaries. No ROM text is asserted here and no host implementation
-- is faked.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokegearJourneyFixture")
local Drive = require("tests.support.EasyChatScriptDrive")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = (function()
      local assets = { "message-bank:600" }
      for _, asset in ipairs(Fixture.JOURNEY_ASSETS) do
        assets[#assets + 1] = asset
      end
      return assets
    end)(),
    tags = { "easychat" },
  },
  tests = {},
}

local GREETING_SCRIPT = "vanilla.hgss.scr_seq.0907.script_016"
local VAR_GREETING_RESULT = FieldScriptSymbols.variablesByName.VAR_SPECIAL_x8004

-- Runs the retail greeting interaction until its script-owned editor is
-- ready, answering YES on the way. Returns the host and its live child
-- handle.
---@param game table
---@return table host, unknown handle
local function openGreetingEditor(game)
  game:startScript(GREETING_SCRIPT)
  game:advanceUntil("the greeting interaction locks the field", function(snapshot)
    return snapshot.fieldLocked
  end, 480)
  game:advanceUntil("the greeting question opens its choice", function()
    if game:contextChoiceStatus() ~= nil then
      return true
    end
    if game:snapshot().dialogue.modal then
      game:pressAction()
    end
    return false
  end, 480)
  Drive.send(game, { { type = "confirm" } })
  local host = Drive.waitEditorOpen(game)
  local handle = assert(host:activeHandle(), "the open editor publishes its live child handle")
  Drive.waitEditorReady(game, host)
  return host, handle
end

-- While the editor owns the field, implicit saves refuse capture and
-- held confirmation moves nobody and answers nothing; once the child
-- returns, the save owner publishes again.
function T.tests.pending_editor_blocks_saves_and_owns_held_input()
  Fixture.withGame(Fixture.TOWN, function(game)
    Drive.requireScriptModules()
    local runtime = game.runtime
    assert(runtime.easyChatState, "the field runtime owns the saved word state")
    Assert.notNil(runtime:captureGameSave(), "a free field captures its implicit save")
    local binding, releases = Drive.bindHeadlessEditor(runtime)
    local unbind =
      assert(runtime.unbindEasyChatPreparation, "the field runtime releases the word editor preparation binding")

    local host, _ = openGreetingEditor(game)
    Assert.isNil(runtime:captureGameSave(), "a pending editor refuses implicit save capture")
    local before = game:snapshot().player
    game.runtime:pressAction("acceptance")
    for _ = 1, 30 do
      game:step()
    end
    local held = game:snapshot().player
    Assert.deepEqual(
      { held.fieldX, held.fieldZ, held.facing },
      { before.fieldX, before.fieldZ, before.facing },
      "held confirmation moves nobody while the editor owns input"
    )
    Assert.isTrue(host:isActive(), "held confirmation answers nothing on its own")
    Assert.isNil(host:result(host:activeHandle()), "held confirmation publishes no terminal result")
    game.runtime:releaseAction("acceptance")

    -- The held edge fires once on its first tick and opens the slot
    -- browser (the greeting sentence offers one field). Unwind to
    -- composition first; an already-open answer prompt stays put.
    game:advanceUntil("the held editor returns to composition", function()
      local level = assert(host:status(), "the held editor keeps its status").view.level
      if level == "composition" or level == "prompt" then
        return true
      end
      Drive.send(game, { { type = "cancel" } })
      return false
    end, 480)
    local heldStatus = assert(host:status(), "the held editor keeps its status")
    if heldStatus.view.level == "composition" then
      Drive.focusConfirm(game)
      Drive.send(game, { { type = "confirm" } })
    end
    Drive.acceptAnswerPrompt(game, host)
    game:advanceUntil("the greeting script releases the field", function(snapshot)
      if snapshot.dialogue.modal then
        game:pressAction()
        return false
      end
      return snapshot.foregroundScript == nil and not snapshot.fieldLocked and not snapshot.dialogue.modal
    end, 480)
    Assert.notNil(runtime:captureGameSave(), "the returned child hands the save owner back")
    unbind(runtime, binding)
    Assert.equal(releases(), 1, "the per-open lease releases exactly once")
    Assert.equal(game:renderAttempts(), 0, "the lifecycle journey stops before GPU rendering")
  end)
end

-- Cancelling the owning script while its editor is pending releases
-- the child, its capture, and its lease exactly once, publishes
-- nothing, and returns a free field.
function T.tests.cancelling_the_owner_releases_the_pending_editor_without_publishing()
  Fixture.withGame(Fixture.TOWN, function(game)
    Drive.requireScriptModules()
    local runtime = game.runtime
    assert(runtime.easyChatState, "the field runtime owns the saved word state")
    local binding, releases = Drive.bindHeadlessEditor(runtime)
    local unbind =
      assert(runtime.unbindEasyChatPreparation, "the field runtime releases the word editor preparation binding")

    local host, _ = openGreetingEditor(game)
    local scheduler = assert(runtime.scripts.scheduler, "the field owns its script scheduler")
    local environmentId = assert(scheduler:foregroundEnvironmentId(), "the greeting script owns the foreground")
    scheduler:cancelEnvironment(environmentId, "acceptance injected owner cancellation")
    game:advanceUntil("the cancelled owner releases the field", function(snapshot)
      return snapshot.foregroundScript == nil and not snapshot.fieldLocked
    end, 480)
    Assert.isFalse(host:isActive(), "cancellation releases the owned editor child")
    Assert.equal(
      runtime.scripts.worldState:getVar(VAR_GREETING_RESULT),
      0,
      "a cancelled owner publishes no greeting result"
    )
    Assert.notNil(runtime:captureGameSave(), "the released child hands the save owner back")
    unbind(runtime, binding)
    Assert.equal(releases(), 1, "cancellation releases the per-open lease exactly once")
    Assert.equal(Fixture.scriptFaults(game), 0, "an owner cancellation is not a script fault")
    Assert.equal(game:renderAttempts(), 0, "the lifecycle journey stops before GPU rendering")
  end)
end

-- The answer confirmation exposes its complete choice rows through the
-- production script host: the prompt is active, starts on YES, and names
-- both row targets. Declining restores composition with the draft
-- untouched, and accepting publishes its terminal result exactly once
-- without ever drawing through the headless renderer port.
function T.tests.answer_prompt_exposes_complete_choice_rows_and_declining_restores()
  Fixture.withGame(Fixture.TOWN, function(game)
    Drive.requireScriptModules()
    local runtime = game.runtime
    local state = assert(runtime.easyChatState, "the field runtime owns the saved word state")
    local catalog = assert(runtime.easyChatCatalog, "the field runtime owns the shared word catalog")
    Assert.equal(
      catalog:messageStatus(state:terminalGreeting()),
      "complete",
      "the default terminal phrase is complete, so acceptance takes the answer path"
    )
    local binding, releases = Drive.bindHeadlessEditor(runtime)
    local unbind =
      assert(runtime.unbindEasyChatPreparation, "the field runtime releases the word editor preparation binding")

    local host, handle = openGreetingEditor(game)
    local ready = Drive.waitEditorReady(game, host)
    local port = assert(ready.assets ~= nil and ready.assets.renderer, "the ready bundle carries its renderer port")
    Assert.isTrue(type(port.drawPair) == "function", "the ready bundle draws through the renderer port")
    Drive.focusConfirm(game)
    Drive.send(game, { { type = "confirm" } })
    local status = nil
    for _ = 1, 240 do
      status = host:status()
      if status ~= nil and status.view ~= nil and status.view.level == "prompt" then
        break
      end
      game:step()
    end
    status = assert(host:status(), "the complete draft answers with its confirmation")
    Assert.equal(status.view.prompt.kind, "answer", "the complete draft takes the answer path")
    local choice = assert(status.view.prompt.status, "the answer forwards its complete choice status")
    Assert.isTrue(choice.active, "the answer prompt is an active choice")
    Assert.equal(choice.selected, "yes", "the answer confirmation starts on YES")
    local yesRow = assert(choice.buttons ~= nil and choice.buttons.yes, "the answer names its YES row")
    local noRow = assert(choice.buttons ~= nil and choice.buttons.no, "the answer names its NO row")
    Assert.equal(yesRow.width, 48, "the YES row keeps its compact width")
    Assert.equal(yesRow.height, 32, "the YES row keeps its compact height")
    Assert.equal(noRow.width, 48, "the NO row keeps its compact width")
    Assert.equal(noRow.height, 32, "the NO row keeps its compact height")
    Drive.send(game, { { type = "cancel" } })
    game:advanceUntil("declining restores composition", function()
      return host:status().view.level == "composition"
    end, 240)
    Drive.focusConfirm(game)
    Drive.send(game, { { type = "confirm" } })
    Drive.acceptAnswerPrompt(game, host)
    local result = Drive.takeResult(game, host, handle)
    Assert.isFalse(result.cancelled, "confirming YES accepts the greeting")
    -- The screen publishes its terminal payload once per open (that
    -- one-shot is pinned at the screen level by the map-journey suite);
    -- the host caches the publication while the child is live because the
    -- owning task polls host:result every tick across its restore/fade
    -- phases, so repeat host reads share the one terminal payload here.
    local reread = host:result(handle)
    Assert.isTrue(reread == result, "repeat host reads share the one terminal payload")
    -- The first pollable read lands while the owning task is still
    -- walking its restore/fade phases, so let the greeting script run to
    -- release before pinning the lease: same release boundary the first
    -- journey in this file uses.
    game:advanceUntil("the greeting script releases the field", function(snapshot)
      if snapshot.dialogue.modal then
        game:pressAction()
        return false
      end
      return snapshot.foregroundScript == nil and not snapshot.fieldLocked and not snapshot.dialogue.modal
    end, 480)
    Assert.equal(
      runtime.scripts.worldState:getVar(VAR_GREETING_RESULT),
      1,
      "an accepted greeting publishes its greeting result"
    )
    unbind(runtime, binding)
    Assert.equal(releases(), 1, "the per-open lease releases exactly once")
    Assert.equal(game:renderAttempts(), 0, "the answer journey stops before GPU rendering")
  end)
end

-- Switching list tabs from inside a word list never traps Back: the
-- script-owned greeting editor opens its slot browser, reaches a word
-- list, Select-switches to the other tab, and Backing out still returns
-- to composition; reopening preserves the switched tab, and a word
-- chosen after the round trip still accepts end to end.
function T.tests.switching_tabs_from_a_word_list_keeps_back_valid_through_the_script_owner()
  Fixture.withGame(Fixture.TOWN, function(game)
    Drive.requireScriptModules()
    local runtime = game.runtime
    local binding, releases = Drive.bindHeadlessEditor(runtime)
    local unbind =
      assert(runtime.unbindEasyChatPreparation, "the field runtime releases the word editor preparation binding")

    local host, handle = openGreetingEditor(game)
    Drive.waitEditorReady(game, host)
    local function viewLevel()
      return assert(host:status(), "the script-owned editor keeps its status").view.level
    end
    local function waitLevel(want, label, budget)
      for _ = 1, budget or 240 do
        if viewLevel() == want then
          return assert(host:status(), "the script-owned editor keeps its status")
        end
        game:step()
      end
      error("the script-owned editor never " .. label .. " (level=" .. tostring(viewLevel()) .. ")", 0)
    end
    -- Open the slot browser over the greeting sentence.
    Drive.send(game, { { type = "confirm" } })
    waitLevel("categories", "opens its browser", 240)
    -- Scan groups until a word list opens; empty groups reject in
    -- place, so the scan steps past them.
    local status = nil
    for _ = 1, 12 do
      status = assert(host:status(), "the script-owned editor keeps its status")
      if status.view.level == "list" then
        break
      end
      Assert.isTrue(
        status.view.level == "categories" or status.view.level == "abc",
        "the browser stays in its category lists, not " .. tostring(status.view.level)
      )
      Drive.send(game, { { type = "confirm" } })
      for _ = 1, 60 do
        game:step()
      end
      local opened = assert(host:status(), "the script-owned editor keeps its status")
      if opened.view.level == "list" then
        status = opened
        break
      end
      if opened.view.level == "composition" then
        Drive.send(game, { { type = "confirm" } })
        waitLevel("categories", "reopens its browser", 240)
      else
        Drive.send(game, { { type = "navigate", direction = "down" } })
      end
      status = nil
    end
    Assert.notNil(status, "the browser reaches a word list")
    Assert.equal(viewLevel(), "list", "the browser reaches a word list")
    -- Select switches the tab from inside the word list.
    Drive.send(game, { { type = "button", button = "select" } })
    status = waitLevel("categories", "switches its tab", 240)
    Assert.equal(status.view.browser.tab, "abc", "selecting from the list switches to ABC")
    -- Backing out of the switched categories must reach composition,
    -- never stall on the stale list.
    Drive.send(game, { { type = "cancel" } })
    local back = nil
    for _ = 1, 240 do
      game:step()
      if viewLevel() == "composition" then
        back = true
        break
      end
    end
    Assert.isTrue(back == true, "switching tabs from a word list never traps Back: cancel still returns to composition")
    -- Reopening preserves the switched tab with the cursor reset.
    Drive.send(game, { { type = "confirm" } })
    status = waitLevel("abc", "reopens its browser", 240)
    Assert.equal(status.view.browser.tab, "abc", "reopening preserves the selected tab")
    Assert.equal(status.view.browser.group, 0, "reopening resets the cursor to the first entry")
    -- A word chosen after the round trip still accepts end to end.
    for _ = 1, 27 do
      status = assert(host:status(), "the script-owned editor keeps its status")
      if status.view.level == "list" then
        break
      end
      Drive.send(game, { { type = "confirm" } })
      for _ = 1, 60 do
        game:step()
      end
      if viewLevel() == "composition" then
        Drive.send(game, { { type = "confirm" } })
        waitLevel("abc", "reopens its browser", 240)
      else
        Drive.send(game, { { type = "navigate", direction = "down" } })
      end
    end
    Assert.equal(viewLevel(), "list", "the reopened browser reaches a word list")
    Drive.send(game, { { type = "confirm" } })
    waitLevel("composition", "returns to composition after a word choice", 240)
    Assert.isNil(host:result(handle), "a word choice publishes nothing")
    Drive.focusConfirm(game)
    Drive.send(game, { { type = "confirm" } })
    Drive.acceptAnswerPrompt(game, host)
    local result = Drive.takeResult(game, host, handle)
    Assert.isFalse(result.cancelled, "confirming YES accepts the greeting")
    Assert.isTrue(result.message.words[1] ~= 0xFFFF, "the chosen word reaches the accepted greeting")
    game:advanceUntil("the greeting script releases the field", function(snapshot)
      if snapshot.dialogue.modal then
        game:pressAction()
        return false
      end
      return snapshot.foregroundScript == nil and not snapshot.fieldLocked and not snapshot.dialogue.modal
    end, 480)
    unbind(runtime, binding)
    Assert.equal(releases(), 1, "the per-open lease releases exactly once")
    Assert.equal(game:renderAttempts(), 0, "the tab-switch journey stops before GPU rendering")
  end)
end

-- A renderer-less ready bundle faults instead of manufacturing a blank
-- presentation: the injected seam port is the only committable renderer,
-- a legacy bundle without one propagates its attributed cause to the
-- owning script, and the trapped port never draws.
function T.tests.headless_ready_bundle_without_a_renderer_port_faults_loudly()
  Fixture.withGame(Fixture.TOWN, function(game)
    Drive.requireScriptModules()
    local runtime = game.runtime
    assert(runtime.easyChatState, "the field runtime owns the saved word state")
    local releases = 0
    local bind = assert(runtime.bindEasyChatPreparation, "the field runtime binds the word editor preparation lease")
    local unbind =
      assert(runtime.unbindEasyChatPreparation, "the field runtime releases the word editor preparation binding")
    local binding = bind(runtime, function()
      return {
        prepare = function()
          return { kind = "ready", assets = {} }
        end,
        release = function()
          releases = releases + 1
        end,
      }
    end)
    game:startScript(GREETING_SCRIPT)
    game:advanceUntil("the greeting interaction locks the field", function(snapshot)
      return snapshot.fieldLocked
    end, 480)
    game:advanceUntil("the greeting question opens its choice", function()
      if game:contextChoiceStatus() ~= nil then
        return true
      end
      if game:snapshot().dialogue.modal then
        game:pressAction()
      end
      return false
    end, 480)
    Drive.send(game, { { type = "confirm" } })
    for _ = 1, 120 do
      game:step()
    end
    Assert.isTrue(Fixture.scriptFaults(game) > 0, "a renderer-less ready bundle faults its owning script")
    local found = false
    for _, record in ipairs(game:hostEvents().records) do
      if
        record.name == "script.error"
        and tostring(record.payload and record.payload.message):find("renderer", 1, true) ~= nil
      then
        found = true
      end
    end
    Assert.isTrue(found, "the fault names the missing renderer port")
    Assert.equal(game:renderAttempts(), 0, "the failed open never draws")
    unbind(runtime, binding)
    Assert.equal(releases, 1, "the failed open still releases its lease exactly once")
  end)
end

-- A preparation failure is not a player cancel: the original error
-- propagates to the owning script, owned leases still release, and the
-- player stays where the last good scene left them.
function T.tests.preparation_failure_propagates_its_original_error()
  Fixture.withGame(Fixture.TOWN, function(game)
    Drive.requireScriptModules()
    local runtime = game.runtime
    assert(runtime.easyChatState, "the field runtime owns the saved word state")
    local releases = 0
    local bind = assert(runtime.bindEasyChatPreparation, "the field runtime binds the word editor preparation lease")
    local unbind =
      assert(runtime.unbindEasyChatPreparation, "the field runtime releases the word editor preparation binding")
    local binding = bind(runtime, function()
      return {
        prepare = function()
          error("acceptance injected editor preparation failure", 0)
        end,
        release = function()
          releases = releases + 1
        end,
      }
    end)
    local parked = game:snapshot().player

    game:startScript(GREETING_SCRIPT)
    game:advanceUntil("the greeting interaction locks the field", function(snapshot)
      return snapshot.fieldLocked
    end, 480)
    game:advanceUntil("the greeting question opens its choice", function()
      if game:contextChoiceStatus() ~= nil then
        return true
      end
      if game:snapshot().dialogue.modal then
        game:pressAction()
      end
      return false
    end, 480)
    Drive.send(game, { { type = "confirm" } })
    game:advanceUntil("the failed owner releases the field", function(snapshot)
      return snapshot.foregroundScript == nil and not snapshot.fieldLocked
    end, 480)
    local faults = Fixture.scriptFaults(game)
    Assert.isTrue(faults > 0, "a preparation failure faults its owning script")
    local found = false
    for _, record in ipairs(game:hostEvents().records) do
      if
        record.name == "script.error"
        and tostring(record.payload and record.payload.message):find(
          "acceptance injected editor preparation failure",
          1,
          true
        )
      then
        found = true
      end
    end
    Assert.isTrue(found, "the fault carries the original preparation error")
    local after = game:snapshot().player
    Assert.deepEqual(
      { after.fieldX, after.fieldZ },
      { parked.fieldX, parked.fieldZ },
      "the failed open retains the last good scene"
    )
    Assert.equal(
      runtime.scripts.worldState:getVar(VAR_GREETING_RESULT),
      0,
      "a failed open publishes no greeting result"
    )
    unbind(runtime, binding)
    Assert.equal(releases, 1, "the failed open still releases its lease exactly once")
    Assert.equal(game:renderAttempts(), 0, "the lifecycle journey stops before GPU rendering")
  end)
end

return T
