-- The Unown Report opened from the live field Bag: Start Menu ->
-- Bag -> Key Items -> Use opens the nested book over the caught
-- history the live dex owner holds, the book turns and closes back
-- to the same Bag cursor with the item untouched, and no save
-- captures while it owns the field. Boots stop before GPU
-- rendering; the per-open preparation lease is bound headlessly at
-- its production seam.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local BagSave = require("libs.hgss.src.save.BagSave")
local Drive = require("tests.support.UnownReportDrive")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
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

-- Records caught forms through the live dex owner (the same
-- publication the capture path publishes), in the given order.
local function catchForms(game, forms)
  local mons = assert(game.runtime.monService, "live mon service required")
  local dex = assert(game.runtime.dexKnowledge, "live dex knowledge required")
  for _, form in ipairs(forms) do
    if mons:partyCount() == 0 then
      Assert.isTrue(
        mons:giveMon({ species = "UNOWN", level = 5, form = form, location = 7 }),
        "setup Unown joins through the live mon owner"
      )
    else
      local specimen = {}
      for key, value in pairs(mons:partyMon(0)) do
        specimen[key] = value
      end
      specimen.form = form
      dex
        :prepareChanges({
          observations = { { kind = "caught", specimen = dex:describe(specimen) } },
        })
        :publish()
    end
  end
end

local function formIdsOf(view)
  local rows = view.rows or view.forms or {}
  local ids = {}
  for index, row in ipairs(rows) do
    ids[index] = row.formId or row.form
  end
  return ids
end

function T.tests.the_bag_opens_the_report_and_returns_to_the_same_cursor()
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
    local state = callbacks(game)
    local bag = assert(game.runtime.bagService, "the production field runtime owns the Bag")
    Assert.equal(bag:quantity(REPORT), 1, "the seeded profile owns the Report item")
    game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_GOT_BAG })
    catchForms(game, { 9, 2, 26 })
    local binding, releases = Drive.bindHeadlessReport(game.runtime)

    Drive.openBag(game, state)
    Drive.focusBagItem(game, state, REPORT)
    local revisionBefore = bag:revision()
    local useSlot = Drive.openItemUseSlot(game, REPORT)
    Drive.selectActionSlot(game, state, useSlot)

    local view = Drive.waitReportChild(game)
    Assert.isNil(game.runtime:captureGameSave(), "no save captures while the nested Report owns the Bag")
    local child = Drive.reportChildView(game)
    local page = child.page or child.pageIndex or child.currentPage or Drive.viewOf(child).page
    Assert.equal(page, 0, "the Bag Report opens on the cover")
    Assert.equal(bag:quantity(REPORT), 1, "opening the Report consumes nothing")
    Assert.equal(bag:revision(), revisionBefore, "opening the Report changes no inventory")

    -- Down turns to the first form spread, which lists the live
    -- dex caught order (level zero), punctuation included.
    Drive.pressDirectionEdge(game, "south")
    game:advanceUntil("the Report turns to its first form spread", function()
      local current = Drive.reportChildView(game)
      local index = current.page or current.pageIndex or current.currentPage or Drive.viewOf(current).page
      return index == 1
    end, 360)
    child = Drive.reportChildView(game)
    local formPage = child
    if type(child.view) == "table" then
      formPage = child.view
    end
    Assert.deepEqual(
      formIdsOf(formPage),
      { 9, 2, 26 },
      "the form spread lists the authoritative caught order from the live dex owner"
    )
    Assert.deepEqual(
      game.runtime.dexKnowledge:caughtVariants("UNOWN"),
      { 9, 2, 26 },
      "the open book never rewrites the caught history it read"
    )

    local returned = Drive.closeReportToBag(game, REPORT)
    Assert.equal(returned.pocket, "key_items", "closing returns to the prior Bag pocket")
    Assert.equal(returned.selected.item, REPORT, "closing restores the Bag cursor on the Report")
    Assert.equal(bag:revision(), revisionBefore, "the whole visit leaves Bag revision unchanged")
    Assert.equal(game.runtime.menuInputMode, "buttons", "the B close publishes buttons modality")
    Assert.isFalse(Drive.hostActive(game.runtime), "the Bag route never starts the registered task host")
    Assert.equal(releases(), 1, "the nested per-open lease releases exactly once")
    Assert.notNil(game.runtime:captureGameSave(), "ordinary saving works once the Bag is idle again")
    Drive.unbindReport(game.runtime, binding)
    _ = view
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
