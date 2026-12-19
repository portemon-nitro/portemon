-- Title and shortcut companion entry: the Main Menu action beside New Game,
-- one-save skip, last-selected resume, and the standalone route's return to
-- the Main Menu. Cross-version selection needs both edition ROMs and is
-- capability-skipped when only one ready version exists.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Fixture = require("tests.support.PokewalkerFixture")
local Journey = require("tests.support.PokewalkerJourney")
local MainMenuComposition = require("app.src.mainmenu.MainMenuComposition")
local SaveFs = require("libs.storage.src.SaveFs")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map-data:7",
      "map:7",
      "audio-bank:730",
      "pokewalker:global",
      "mon-catalog:global",
    },
    tags = { "pokewalker", "entry", "acceptance" },
  },
  tests = {},
}

local template

local function templateRecord(versionId)
  if template == nil or template.versionId ~= versionId then
    template = Journey.templateRecord(versionId)
  end
  return Journey.copy(template)
end

local function withMainMenu(versionId, saveCount, width, height, fn)
  local store = Journey.isolatedStore()
  local saveIds = {}
  for index = 1, saveCount do
    saveIds[index] = Journey.seedSave(store, templateRecord(versionId), "WALKER" .. index)
  end
  local results = {}
  local saveFs = SaveFs.global(store.backend)
  local originalGlobal = SaveFs.global
  SaveFs.global = function(backendOverride)
    Assert.isNil(backendOverride, "the Main Menu must use its global save root")
    return saveFs
  end
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local menuOk, menuOrError = xpcall(function()
    return MainMenuComposition.new({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      onResult = function(result)
        results[#results + 1] = result
      end,
      width = width or 640,
      height = height or 480,
    })
  end, debug.traceback)
  SaveFs.global = originalGlobal
  if not menuOk then
    release()
    error(menuOrError, 0)
  end
  local menu = menuOrError
  local ok, err = xpcall(function()
    fn(menu, saveIds, results)
  end, debug.traceback)
  local disposeOk, disposeError = pcall(function()
    menu:dispose()
  end)
  release()
  if not ok then
    error(err, 0)
  end
  if not disposeOk then
    error(disposeError, 0)
  end
end

local function globalAction(view, id)
  for _, action in ipairs(assert(view.globalActions, "the menu publishes its global actions")) do
    if action.id == id then
      return action
    end
  end
  return nil
end

function T.tests.title_entry_sits_beside_new_game_whenever_a_save_exists()
  local versionId = AcceptanceHarness.defaultVersion()
  withMainMenu(versionId, 1, 640, 480, function(menu, _, results)
    local view = assert(menu:view(), "the menu publishes its view")
    local walker = globalAction(view, "pokewalker")
    Assert.notNil(walker, "an eligible save puts the companion entry beside New Game")
    Assert.equal(walker.kind, "pokewalker", "the entry carries its typed result kind")
    local layout = assert(view.layout.global.actions, "global actions carry layout rectangles")
    local walkerRect = assert(layout.pokewalker, "the companion entry has a hit rectangle")
    local newGameRect = assert(layout["new-game"], "New Game keeps its hit rectangle")
    Assert.isTrue(walkerRect.x + walkerRect.width <= newGameRect.x + newGameRect.width, "the entry stays beside New Game")
    Assert.isTrue(
      walkerRect.y >= newGameRect.y
        and walkerRect.y + walkerRect.height <= newGameRect.y + newGameRect.height
        or walkerRect.x >= newGameRect.x + newGameRect.width
        or newGameRect.x >= walkerRect.x + walkerRect.width,
      "the companion entry never overlaps New Game"
    )
    Assert.isTrue(walkerRect.x >= 0 and walkerRect.y >= 0, "the companion entry is on screen")
    menu:keypressed("left")
    Assert.equal(menu:view().focusedId, "new-game", "setup focuses New Game beside the entry")
    menu:keypressed("escape")
    Assert.deepEqual(results, { { kind = "quit" } }, "escape at the root keeps the established quit route")
  end)

  withMainMenu(versionId, 0, 320, 240, function(menu)
    local view = assert(menu:view())
    Assert.isNil(globalAction(view, "pokewalker"), "an empty catalog offers no entry to nowhere")
    local layout = assert(view.layout.global.actions)
    local newGameRect = assert(layout["new-game"])
    Assert.isTrue(newGameRect.x >= 0 and newGameRect.y >= 0, "New Game stays on screen at small widths")
  end)
end

local function openMode(opts)
  local Mode = Journey.modeModule()
  Assert.isTrue(type(Mode.new) == "function", "the companion route constructs through PokewalkerMode.new")
  return Mode.new({
    versionId = opts.versionId,
    cacheFs = opts.cacheFs,
    assetRuntime = opts.assetRuntime,
    store = opts.store,
    stepSource = opts.source,
    nativeWalker = opts.native,
    origin = opts.origin or "title",
    lastSelectedSaveId = opts.lastSelectedSaveId,
    width = opts.width or 640,
    height = opts.height or 480,
    displayContext = Fixture.displayContext(),
    onResult = opts.onResult or function() end,
  })
end

local function modeView(mode)
  if type(mode.view) == "function" then
    return assert(mode:view(), "the companion route publishes its view")
  end
  Assert.isTrue(type(mode.status) == "function", "the companion route publishes a view or status")
  return assert(mode:status())
end

function T.tests.standalone_route_skips_picker_for_one_save_and_resumes_the_last_selected()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local ok, err = xpcall(function()
    local store = Journey.isolatedStore()
    local saveId = Journey.seedSave(store, templateRecord(versionId), "SOLO")
    local source = Journey.countingSource(0, "ready")
    local results = {}
    local mode = openMode({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      store = store,
      source = source,
      lastSelectedSaveId = nil,
      onResult = function(result)
        results[#results + 1] = result
      end,
    })
    local view = modeView(mode)
    Assert.equal(view.saveId, saveId, "one actionable save skips the picker")
    Assert.isNil(view.picker, "one actionable save shows no picker")
    Assert.equal(view.versionId, versionId, "the route binds the selected version")
    Assert.equal(store.saves, 0, "opening the route writes no save")
    Assert.isTrue(type(mode.close) == "function", "the route closes through PokewalkerMode.close")
    -- B at home closes the walker; with one actionable save the route
    -- leaves for the Main Menu.
    mode:gamepadpressed(nil, "b")
    Assert.equal(#results, 1, "closing the walker ends the single-save route once")
    Assert.equal(results[1].kind, "main_menu", "closing the route returns to the Main Menu")
    mode:close()

    local secondId = Journey.seedSave(store, templateRecord(versionId), "SECOND")
    local resumedResults = {}
    local resumed = openMode({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      store = store,
      source = source,
      origin = "shortcut",
      native = Journey.fakeNative({ pending = { kind = "pokewalker" } }),
      lastSelectedSaveId = secondId,
      onResult = function(result)
        resumedResults[#resumedResults + 1] = result
      end,
    })
    local resumedView = modeView(resumed)
    Assert.equal(resumedView.saveId, secondId, "a shortcut resumes the last valid selection directly")
    resumed:close()
    Assert.equal(resumedResults[1].kind, "main_menu", "the shortcut route also returns to the Main Menu")

    local stale = openMode({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      store = store,
      source = source,
      origin = "shortcut",
      lastSelectedSaveId = "save-missing",
      onResult = function() end,
    })
    local staleView = modeView(stale)
    Assert.isTrue(type(staleView.picker) == "table", "a deleted last selection falls back to the picker")
    Assert.isTrue(type(stale.select) == "function", "the picker selects through PokewalkerMode.select")
    stale:select(saveId)
    Assert.equal(modeView(stale).saveId, saveId, "picker selection opens the chosen save")
    stale:close()
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

function T.tests.cross_version_selection_hands_off_the_requested_version(context)
  local harness = AcceptanceHarness.new()
  if #harness.versions < 2 then
    context:skip("cross-version companion selection needs a HeartGold ROM dump beside SoulSilver")
  end
  local firstCache, firstRuntime, releaseFirst = Journey.assetRuntime(harness.versions[1])
  local ok, err = xpcall(function()
    local store = Journey.isolatedStore()
    local firstId = Journey.seedSave(store, templateRecord(harness.versions[1]), "FIRST")
    local secondId = Journey.seedSave(store, templateRecord(harness.versions[2]), "SECOND")
    local source = Journey.countingSource(0, "ready")
    local mode = openMode({
      versionId = harness.versions[1],
      cacheFs = firstCache,
      assetRuntime = firstRuntime,
      store = store,
      source = source,
      lastSelectedSaveId = "save-missing",
      onResult = function() end,
    })
    local view = modeView(mode)
    Assert.isTrue(type(view.picker) == "table", "two actionable saves across versions show the picker")
    mode:select(secondId)
    local selected = modeView(mode)
    Assert.isNil(selected.saveId, "a foreign save never opens in the origin epoch's mode")
    local request = mode:takePendingVersionRequest()
    Assert.notNil(request, "the foreign selection records one App-owned version request")
    Assert.equal(request.versionId, harness.versions[2], "the request names the save's version")
    Assert.equal(request.saveId, secondId, "the request carries the exact chosen save")
    Assert.equal(request.origin, "title", "the request preserves the route origin")
    Assert.isNil(mode:takePendingVersionRequest(), "the version request is delivered exactly once")
    mode:close()
  end, debug.traceback)
  releaseFirst()
  if not ok then
    error(err, 0)
  end

  local secondCache, secondRuntime, releaseSecond = Journey.assetRuntime(harness.versions[2])
  local ok2, err2 = xpcall(function()
    local store = Journey.isolatedStore()
    local firstId = Journey.seedSave(store, templateRecord(harness.versions[1]), "FIRST")
    local secondId = Journey.seedSave(store, templateRecord(harness.versions[2]), "SECOND")
    local mode = openMode({
      versionId = harness.versions[2],
      cacheFs = secondCache,
      assetRuntime = secondRuntime,
      store = store,
      source = Journey.countingSource(0, "ready"),
      initialSaveId = secondId,
      onResult = function() end,
    })
    local selected = modeView(mode)
    Assert.equal(selected.saveId, secondId, "the handed-off epoch opens the exact chosen save")
    Assert.equal(selected.versionId, harness.versions[2], "the opened session uses the save's own version")
    Assert.isTrue(selected.saveId ~= firstId, "the other save stays untouched")
    mode:close()
  end, debug.traceback)
  releaseSecond()
  if not ok2 then
    error(err2, 0)
  end
end

return T
