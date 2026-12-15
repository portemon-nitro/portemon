-- The Unown Report opened from its registered slot: the existing
-- shortcut edge admits one private foreground script whose task
-- leaves the field, runs the same book the Bag opens, and restores
-- the exact map and tile on close, with no Bag or Start Menu
-- parent fabricated and no save capturing while it runs. A stale
-- or absent registration admits nothing. Boots stop before GPU
-- rendering; the per-open preparation lease is bound headlessly.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local BagSave = require("libs.hgss.src.save.BagSave")
local Drive = require("tests.support.UnownReportDrive")
local FieldState = require("game.hgss.src.field.FieldState")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump", "derived_assets" },
    derivedAssets = {
      "field-runtime",
      "map:315",
      "map-data:315",
      "audio-bank:1",
      "message-bank:1",
      "unown-report:global",
    },
    tags = { "field", "alph", "unown_report", "acceptance" },
  },
  tests = {},
}

local MAP = "MAP_RUINS_OF_ALPH_UNDERGROUND_HALL"
local REPORT = "UNOWN_REPORT"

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

local function withGame(fn)
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId)
      local gameState = FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = MAP, fieldX = 10, fieldZ = 10, facing = "south" },
      })
      gameState.bag = BagSave.empty()
      gameState.bag.pockets.key_items = { { item = REPORT, quantity = 1 } }
      return gameState
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = MAP,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game)
    Assert.isNil(
      game.runtime.errorText,
      "the production field must remain healthy: " .. tostring(game.runtime.errorText)
    )
    Assert.equal(game:renderAttempts(), 0, "the registered journey must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function pressShortcut(game, state, key)
  state:keypressed(key)
  game:step()
  state:keyreleased(key)
  game:step()
end

function T.tests.the_registered_shortcut_opens_directly_and_restores_the_field()
  withGame(function(game)
    local state = callbacks(game)
    local bag = assert(game.runtime.bagService, "the production field runtime owns the Bag")
    Assert.equal(bag:tryRegister(REPORT), "slot1", "the Report occupies a registered slot through its catalog metadata")
    Drive.seedCaughtUnown(game.runtime, 3)
    local binding, releases = Drive.bindHeadlessReport(game.runtime)
    local before = game:snapshot().player
    local revisionBefore = bag:revision()

    pressShortcut(game, state, "y")
    local host = Drive.waitHostOpen(game, "the registered Y shortcut")
    Drive.waitHostIdle(game, host)
    Assert.isNil(game.runtime:captureGameSave(), "no save captures while the registered Report runs")
    Assert.isTrue(game:snapshot().foregroundScript ~= nil, "one foreground script owns the registered book")
    local phase = Drive.bagHostStatus(game).phase
    Assert.isTrue(
      phase ~= "application" and phase ~= "menu",
      "the registered route fabricates no Bag or Start Menu parent"
    )

    local status = Drive.waitHostStatus(game, host, function(candidate)
      local view = Drive.viewOf(candidate)
      local page = view.page or view.pageIndex or view.currentPage
      return page == 0
    end, "the cover spread")
    _ = status
    Drive.pressDirectionEdge(game, "south")
    Drive.waitHostStatus(game, host, function(candidate)
      local view = Drive.viewOf(candidate)
      local page = view.page or view.pageIndex or view.currentPage
      return page == 1
    end, "the first form spread")
    Assert.equal(bag:quantity(REPORT), 1, "the registered visit consumes no item")

    Drive.pressCancelEdge(game)
    game:advanceUntil("closing the registered Report restores the field", function()
      return not Drive.hostActive(game.runtime) and game:snapshot().foregroundScript == nil
    end, 900)
    local after = game:snapshot().player
    Assert.equal(after.fieldX, before.fieldX, "the return lands on the same tile x")
    Assert.equal(after.fieldZ, before.fieldZ, "the return lands on the same tile z")
    Assert.equal(game:snapshot().mapSymbol, MAP, "the return lands on the same map")
    Assert.equal(bag:quantity(REPORT), 1, "closing consumes no item")
    Assert.equal(bag:revision(), revisionBefore, "the registered visit changes no inventory")
    Assert.equal(game.runtime.menuInputMode, "buttons", "the B close publishes buttons modality")
    Assert.equal(releases(), 1, "the registered per-open lease releases exactly once")
    Assert.notNil(game.runtime:captureGameSave(), "ordinary saving works again once idle")
    Drive.unbindReport(game.runtime, binding)
  end)
end

function T.tests.an_unregistered_or_stale_slot_admits_no_child()
  withGame(function(game)
    local state = callbacks(game)
    local bag = assert(game.runtime.bagService, "the production field runtime owns the Bag")
    Assert.deepEqual(bag:registeredItems(), {}, "the fresh profile has no registered item")
    pressShortcut(game, state, "y")
    for _ = 1, 180 do
      game:step()
    end
    Assert.isFalse(Drive.hostActive(game.runtime), "an unregistered slot opens no Report")
    Assert.isNil(game:snapshot().foregroundScript, "an unregistered slot starts no script")

    Assert.equal(bag:tryRegister(REPORT), "slot1", "setup registers the Report")
    Assert.isTrue(bag:unregister(REPORT), "setup removes the stale registration")
    pressShortcut(game, state, "y")
    pressShortcut(game, state, "u")
    for _ = 1, 180 do
      game:step()
    end
    Assert.isFalse(Drive.hostActive(game.runtime), "a removed registration opens no Report")
    Assert.isNil(game:snapshot().foregroundScript, "a removed registration starts no script")
    Assert.equal(bag:quantity(REPORT), 1, "refused shortcuts consume nothing")
  end)
end

return T
