-- Production-composed Main Menu save-management contracts. The menu state,
-- save catalog, version validation, and derived cache remain real; only the
-- persistent save-root host boundary and result publication are observed.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local GameSaveStore = require("libs.hgss.src.save.GameSaveStore")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local SaveFs = require("libs.storage.src.SaveFs")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = { "field-runtime", "map-data:7", "map:7" },
    tags = { "product", "menu", "save-management" },
  },
  tests = {},
}

local namespaceSerial = 0
local templateRecord

local function isolatedBackend(namespace, modtimes)
  local fs = love.filesystem
  local function map(path)
    return namespace .. "/" .. path:gsub("^saves/", "")
  end
  local function getInfo(path)
    local info = fs.getInfo(map(path))
    if modtimes == nil or type(info) ~= "table" or info.type ~= "file" then
      return info
    end
    local saveId = path:match("^saves/games/(save%-%d+)%.lua$")
    if saveId == nil or modtimes[saveId] == nil then
      return info
    end
    local controlled = {}
    for key, value in pairs(info) do
      controlled[key] = value
    end
    controlled.modtime = modtimes[saveId]
    return controlled
  end
  return {
    write = function(_, path, data)
      return fs.write(map(path), data)
    end,
    read = function(_, path)
      return fs.read(map(path))
    end,
    getInfo = function(_, path)
      return getInfo(path)
    end,
    createDirectory = function(_, path)
      return fs.createDirectory(map(path))
    end,
    remove = function(_, path)
      return fs.remove(map(path))
    end,
    replace = function(_, sourcePath, destinationPath)
      return os.rename(
        fs.getSaveDirectory() .. "/" .. map(sourcePath),
        fs.getSaveDirectory() .. "/" .. map(destinationPath)
      )
    end,
  }
end

local function removeTree(path)
  local fs = love.filesystem
  local info = fs.getInfo(path)
  if info == nil then
    return
  end
  if info.type == "directory" then
    for _, child in ipairs(fs.getDirectoryItems(path)) do
      removeTree(path .. "/" .. child)
    end
  end
  assert(fs.remove(path), "acceptance cleanup must remove " .. path)
end

local function renderTrap(fn)
  local names = { "newShader", "newCanvas", "newImage", "newMesh", "newQuad", "draw" }
  local originals = {}
  local attempts = 0
  for _, name in ipairs(names) do
    originals[name] = love.graphics[name]
    love.graphics[name] = function()
      attempts = attempts + 1
      error("Main Menu acceptance attempted love.graphics." .. name, 2)
    end
  end
  local ok, result = xpcall(fn, debug.traceback)
  for name, original in pairs(originals) do
    love.graphics[name] = original
  end
  if not ok then
    error(result, 0)
  end
  Assert.equal(attempts, 0, "Main Menu acceptance must stop before GPU rendering")
  return result
end

local function freshRecord(versionId)
  local game = AcceptanceHarness.new():boot({
    versionId = versionId,
    map = "MAP_BURNED_TOWER_1F",
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  local ok, result = xpcall(function()
    game:waitForFieldReady()
    return assert(game.runtime:captureGameSave(), "fresh production runtime must provide a save record")
  end, debug.traceback)
  local closeOk, closeError = pcall(function()
    game:close()
  end)
  if not closeOk then
    error(closeError, 0)
  end
  if not ok then
    error(result, 0)
  end
  return result
end

local function copyRecord(record, saveId, name, playTimeSeconds)
  local copy = {}
  for key, value in pairs(record) do
    copy[key] = value
  end
  copy.saveId = saveId
  copy.playTimeSeconds = playTimeSeconds

  local playerData = {}
  for key, value in pairs(record.playerData) do
    playerData[key] = value
  end
  local profile = {}
  for key, value in pairs(record.playerData.profile) do
    profile[key] = value
  end
  profile.name = name
  playerData.profile = profile
  copy.playerData = playerData
  return copy
end

local function seedRecords(saveFs, count, corruptSave)
  local store = GameSaveStore.new(saveFs)
  local saveIds = {}
  for index = 1, count do
    local saveId = store:reserve()
    saveIds[index] = saveId
    store:publishFirst(copyRecord(templateRecord, saveId, "PLAYER" .. index, index * 60))
  end
  if corruptSave then
    saveFs:write("games/" .. corruptSave .. ".lua", "return { schema = 'not-a-game-save' }")
  end
  return saveIds
end

local function withMenu(count, width, height, options, fn)
  namespaceSerial = namespaceSerial + 1
  local namespace = "acceptance/main-menu/" .. namespaceSerial
  local backend = isolatedBackend(namespace, options and options.modtimes)
  local saveFs = SaveFs.global(backend)
  local saveIds = seedRecords(saveFs, count, options and options.corruptSave)
  local results = {}
  local originalGlobal = SaveFs.global
  SaveFs.global = function(backendOverride)
    assert(backendOverride == nil, "app menu must use its global save root")
    return saveFs
  end
  local compositionOk, MainMenuComposition = pcall(require, "app.src.mainmenu.MainMenuComposition")
  if not compositionOk then
    SaveFs.global = originalGlobal
    removeTree(namespace)
    error("the app-owned Main Menu composition is unavailable", 0)
  end
  -- The menu borrows the selected epoch's CPU owners; the test releases them
  -- after the menu disposed.
  local cacheFs = GeneratedCacheFixture.reader(templateRecord.versionId)
  local assetRuntime, releaseAssetRuntime = SelectedAssetRuntimeFixture.new(cacheFs)
  local menuOk, menuOrError = xpcall(function()
    return MainMenuComposition.new({
      versionId = templateRecord.versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      onResult = function(result)
        results[#results + 1] = result
      end,
      width = width,
      height = height,
    })
  end, debug.traceback)
  SaveFs.global = originalGlobal
  if not menuOk then
    removeTree(namespace)
    releaseAssetRuntime()
    error(menuOrError, 0)
  end
  local menu = menuOrError
  local ok, err = xpcall(function()
    renderTrap(function()
      fn(menu, saveIds, results, saveFs)
    end)
  end, debug.traceback)
  local disposeOk, disposeError = pcall(function()
    menu:dispose()
  end)
  releaseAssetRuntime()
  removeTree(namespace)
  if not ok then
    error(err, 0)
  end
  if not disposeOk then
    error(disposeError, 0)
  end
end

local function view(menu)
  return assert(menu:view(), "Main Menu must publish a production view")
end

-- Pointer input arrives in host units while layout geometry is logical:
-- forward layout points through the published placement like production.
-- A press pairs down with its release so session capture never leaks
-- across clicks the way production event pairs do not.
local function press(menu, logicalX, logicalY)
  local published = view(menu)
  local placement = assert(published.presentation.panes[1].placement, "pointer input needs the published placement")
  local hostX, hostY = LayoutGeometry.logicalToHost(placement, logicalX, logicalY)
  menu:mousepressed(hostX, hostY, 1)
  menu:mousereleased(hostX, hostY, 1)
end

local function center(rect)
  return rect.x + rect.width / 2, rect.y + rect.height / 2
end

local function pressGamepad(menu, button)
  menu:gamepadpressed("acceptance", button)
end

local function assertDeletionSequence(menu, useGamepad)
  local function pressConfirm()
    if useGamepad then
      pressGamepad(menu, "a")
    else
      menu:keypressed("return")
    end
  end
  local function pressCancel()
    if useGamepad then
      pressGamepad(menu, "b")
    else
      menu:keypressed("escape")
    end
  end

  if useGamepad then
    pressGamepad(menu, "dpdown")
  else
    menu:keypressed("down")
  end
  pressConfirm()
  Assert.notNil(view(menu).confirmation, "Delete must open a confirmation modal")
  pressCancel()
  Assert.notNil(view(menu).popup, "cancel must return to the save overflow popup")
  pressConfirm()
  if useGamepad then
    pressGamepad(menu, "dpright")
    pressGamepad(menu, "a")
  else
    menu:keypressed("right")
    menu:keypressed("return")
  end
end

local function openOverflowByKeyboard(menu)
  menu:keypressed("down")
  local focusedSaveId = view(menu).focusedId
  Assert.isTrue(focusedSaveId ~= "new-game", "overflow setup must focus a save")
  menu:keypressed("right")
  menu:keypressed("return")
  Assert.equal(view(menu).popup.saveId, focusedSaveId, "keyboard overflow must own the focused save")
  return focusedSaveId
end

local function openOverflowByGamepad(menu)
  pressGamepad(menu, "dpdown")
  local focusedSaveId = view(menu).focusedId
  Assert.isTrue(focusedSaveId ~= "new-game", "overflow setup must focus a save")
  pressGamepad(menu, "dpright")
  pressGamepad(menu, "a")
  Assert.equal(view(menu).popup.saveId, focusedSaveId, "gamepad overflow must own the focused save")
  return focusedSaveId
end

function T.tests.zero_and_one_save_boots_choose_the_correct_initial_continue_path()
  local versionId = AcceptanceHarness.defaultVersion()
  if templateRecord == nil then
    templateRecord = freshRecord(versionId)
  end

  withMenu(0, 640, 480, nil, function(menu, _, results)
    Assert.equal(view(menu).focusedId, "new-game")
    menu:keypressed("return")
    Assert.equal(results[1].kind, "new_game", "zero-save confirmation must publish New Game")
  end)

  withMenu(1, 640, 480, nil, function(menu, saveIds, results)
    local initial = view(menu)
    Assert.equal(initial.focusedId, saveIds[1], "an existing save must be the default focus")
    Assert.equal(#initial.saves, 1, "save records must be separate from global actions")
    Assert.equal(
      #initial.globalActions,
      3,
      "New Game, the companion entry, and Back to game selection remain separate global actions"
    )
    Assert.equal(initial.globalActions[1].id, "new-game")
    Assert.equal(initial.globalActions[2].id, "pokewalker")
    Assert.equal(initial.globalActions[3].id, "game-selection")
    menu:keypressed("return")
    Assert.equal(results[1].kind, "continue", "save confirmation must publish Continue")
    Assert.equal(results[1].saveId, saveIds[1])
  end)
end

function T.tests.many_saves_scroll_without_moving_the_fixed_new_game_action()
  local versionId = AcceptanceHarness.defaultVersion()
  if templateRecord == nil then
    templateRecord = freshRecord(versionId)
  end

  withMenu(8, 320, 180, nil, function(menu, saveIds)
    for _ = 1, #saveIds - 1 do
      menu:keypressed("down")
    end
    local scrolled = view(menu)
    Assert.equal(scrolled.focusedId, saveIds[1], "down navigation must reach the oldest save")
    local saves = assert(scrolled.layout.saves, "save cards need their own scroll viewport")
    Assert.isTrue(saves.offset > 0, "many saves must scroll their save viewport")
    local focusedCard = assert(saves.cards[saveIds[1]])
    Assert.isTrue(
      focusedCard.body.y >= saves.viewport.y
        and focusedCard.body.y + focusedCard.body.height <= saves.viewport.y + saves.viewport.height,
      "scrolling must keep the focused save card visible"
    )
    local globalAction = assert(scrolled.layout.global.actions["new-game"])
    menu:keypressed("left")
    Assert.equal(view(menu).focusedId, "new-game", "Left from a save body must reach New Game directly")
    local globalFocus = view(menu)
    Assert.equal(globalFocus.layout.global.actions["new-game"].y, globalAction.y)
    Assert.equal(globalFocus.layout.global.actions["new-game"].x, globalAction.x)
    menu:keypressed("down")
    Assert.equal(view(menu).focusedId, saveIds[8], "Down from New Game must wrap to the first save")
    menu:keypressed("up")
    Assert.equal(view(menu).focusedId, "new-game", "Up from the first save must return to New Game")
    menu:keypressed("up")
    Assert.equal(view(menu).focusedId, saveIds[1], "Up from New Game must wrap to the last save")
    menu:keypressed("down")
    Assert.equal(view(menu).focusedId, "new-game", "Down from the last save must return to New Game")
    menu:keypressed("right")
    Assert.equal(view(menu).focusedId, saveIds[1], "Right from New Game must return to the remembered save")
    menu:resize(640, 240)
    menu:keypressed("up")
    Assert.equal(view(menu).focusedId, saveIds[2], "semantic navigation must survive resize")
  end)
end

function T.tests.overflow_delete_confirmation_is_input_independent_and_never_continues()
  local versionId = AcceptanceHarness.defaultVersion()
  if templateRecord == nil then
    templateRecord = freshRecord(versionId)
  end

  withMenu(3, 640, 480, { corruptSave = "save-00000001" }, function(menu, saveIds, results)
    local focusedSaveId = openOverflowByKeyboard(menu)
    Assert.deepEqual(results, {}, "opening overflow must not activate Continue")
    assertDeletionSequence(menu, false)
    local afterDelete = view(menu)
    Assert.isNil(afterDelete.layout.saves.cards[focusedSaveId], "confirmed deletion must remove the save")
    Assert.equal(afterDelete.focusedId, saveIds[1], "deletion must focus the next available save")
    Assert.notNil(afterDelete.layout.saves.cards[saveIds[1]].overflow, "unavailable saves need the same overflow path")
    Assert.notNil(afterDelete.globalActions, "New Game must remain visible after deletion")
  end)

  withMenu(3, 640, 480, { corruptSave = "save-00000001" }, function(menu, saveIds, results)
    local focusedSaveId = openOverflowByGamepad(menu)
    Assert.deepEqual(results, {}, "gamepad overflow must not activate Continue")
    assertDeletionSequence(menu, true)
    local afterDelete = view(menu)
    Assert.isNil(afterDelete.layout.saves.cards[focusedSaveId])
    Assert.equal(afterDelete.focusedId, saveIds[1])
    Assert.notNil(afterDelete.globalActions)
  end)

  withMenu(3, 640, 480, { corruptSave = "save-00000001" }, function(menu, saveIds, results)
    local initial = view(menu)
    local card = assert(initial.layout.saves.cards[saveIds[3]], "pointer run needs the visible save overflow")
    local x, y = center(card.overflow)
    press(menu, x, y)
    Assert.equal(view(menu).popup.saveId, saveIds[3], "pointer overflow must focus its owning save")
    Assert.deepEqual(results, {}, "pointer overflow must not activate Continue")

    local deleteRect = assert(view(menu).layout.popup.actions.delete)
    x, y = center(deleteRect)
    press(menu, x, y)
    Assert.notNil(view(menu).confirmation)
    menu:keypressed("escape")
    Assert.notNil(view(menu).popup)
    menu:keypressed("return")
    menu:keypressed("right")
    menu:keypressed("return")
    Assert.isNil(view(menu).layout.saves.cards[saveIds[3]])
  end)
end

function T.tests.keyboard_focused_delete_action_activates_by_pointer_click()
  local versionId = AcceptanceHarness.defaultVersion()
  if templateRecord == nil then
    templateRecord = freshRecord(versionId)
  end

  withMenu(1, 640, 480, nil, function(menu, saveIds, results)
    menu:keypressed("right")
    menu:keypressed("return")
    menu:keypressed("down")
    menu:keypressed("return")
    Assert.equal(view(menu).confirmation.focusedAction, "cancel")
    menu:keypressed("right")
    Assert.equal(view(menu).confirmation.focusedAction, "delete")
    local deleteRect = assert(view(menu).layout.confirmation).delete
    press(menu, deleteRect.x + deleteRect.width / 2, deleteRect.y + deleteRect.height / 2)
    Assert.deepEqual(results, {}, "pointer confirmation must not publish Continue")
    Assert.isNil(
      view(menu).layout.saves.cards[saveIds[1]],
      "clicking the keyboard-focused Delete action must delete the save"
    )
    Assert.equal(view(menu).focusedId, "new-game")
  end)
end

function T.tests.new_game_vertical_wrap_reaches_edge_saves_through_keyboard()
  local versionId = AcceptanceHarness.defaultVersion()
  if templateRecord == nil then
    templateRecord = freshRecord(versionId)
  end

  withMenu(3, 640, 480, nil, function(menu)
    local catalogFirst = view(menu).focusedId
    Assert.isTrue(catalogFirst ~= "new-game", "three saves must start on a save")
    menu:keypressed("left")
    Assert.equal(view(menu).focusedId, "new-game", "left from a save body must reach New Game")
    menu:keypressed("down")
    Assert.equal(
      view(menu).focusedId,
      catalogFirst,
      "down from New Game must wrap to the first save through the production menu"
    )
    menu:keypressed("up")
    Assert.equal(view(menu).focusedId, "new-game", "up from the first save must return to New Game")
    menu:keypressed("up")
    local catalogLast = view(menu).focusedId
    Assert.isTrue(
      catalogLast ~= "new-game" and catalogLast ~= catalogFirst,
      "up from New Game must wrap to the last save through the production menu"
    )
    menu:keypressed("down")
    Assert.equal(view(menu).focusedId, "new-game", "down from the last save must return to New Game")
    menu:keypressed("down")
    Assert.equal(view(menu).focusedId, catalogFirst)
    menu:keypressed("up")
    Assert.equal(view(menu).focusedId, "new-game")
    menu:keypressed("right")
    Assert.equal(view(menu).focusedId, catalogFirst, "right from New Game must still restore the remembered save")
  end)
end

function T.tests.scroll_offset_stays_logical_across_a_host_scale_change()
  local versionId = AcceptanceHarness.defaultVersion()
  if templateRecord == nil then
    templateRecord = freshRecord(versionId)
  end

  withMenu(12, 320, 180, nil, function(menu, saveIds, results)
    for _ = 1, #saveIds - 1 do
      menu:keypressed("down")
    end
    Assert.equal(view(menu).focusedId, saveIds[1], "setup must focus the oldest save")
    Assert.isTrue(assert(view(menu).layout.saves).offset > 0, "setup must scroll the save viewport")
    menu:keypressed("left")
    Assert.equal(view(menu).focusedId, "new-game", "setup must park focus on New Game")
    local function firstVisible()
      local layout = view(menu).layout
      for _, saveId in ipairs(saveIds) do
        local body = layout.saves.cards[saveId].body
        if
          body.y >= layout.saves.viewport.y
          and body.y + body.height <= layout.saves.viewport.y + layout.saves.viewport.height
        then
          return saveId
        end
      end
      error("a scrolled menu must keep at least one save fully visible", 0)
    end
    local parked = firstVisible()
    menu:resize(640, 480)
    Assert.equal(view(menu).focusedId, "new-game", "a host scale change must not move focus")
    Assert.equal(firstVisible(), parked, "scroll position must survive a host scale change in logical units")
    menu:keypressed("down")
    local target = view(menu).focusedId
    Assert.isTrue(target ~= "new-game", "setup must focus a save for deletion")
    menu:keypressed("right")
    menu:keypressed("return")
    Assert.notNil(view(menu).popup, "overflow must own the focused save at the new scale")
    menu:keypressed("down")
    menu:keypressed("return")
    Assert.notNil(view(menu).confirmation, "popup activation must open the delete confirmation")
    local deleteRect = assert(view(menu).layout.confirmation).delete
    press(menu, deleteRect.x + deleteRect.width / 2, deleteRect.y + deleteRect.height / 2)
    Assert.isNil(view(menu).layout.saves.cards[target], "the confirmation delete button must delete once")
    Assert.deepEqual(results, {}, "deletion must not publish a route result")
  end)
end

function T.tests.two_action_footer_keeps_exact_edges_and_direct_pointer_activation()
  local versionId = AcceptanceHarness.defaultVersion()
  if templateRecord == nil then
    templateRecord = freshRecord(versionId)
  end

  withMenu(0, 320, 180, nil, function(menu, _, results)
    local published = view(menu)
    local newGame = assert(published.layout.global.actions["new-game"])
    local back = assert(published.layout.global.actions["game-selection"])
    Assert.equal(newGame.y, back.y, "the footer keeps one row at the compact native size")
    Assert.equal(newGame.height, back.height, "the footer keeps one height")
    Assert.equal(back.width, back.height, "Return is a square at the compact native size")
    Assert.isTrue(back.x + back.width <= newGame.x, "Return sits left of New Game")
    Assert.isTrue(
      published.layout.saves.viewport.y + published.layout.saves.viewport.height <= newGame.y,
      "the save viewport stays above the footer"
    )

    menu:keypressed("right")
    Assert.equal(view(menu).focusedId, "new-game", "Right with no saves must stay on New Game")
    menu:keypressed("left")
    Assert.equal(view(menu).focusedId, "game-selection", "Left from New Game enters Return")
    for _, key in ipairs({ "left", "up", "down" }) do
      menu:keypressed(key)
      Assert.equal(view(menu).focusedId, "game-selection", "Return must ignore " .. key)
    end
    menu:keypressed("right")
    Assert.equal(view(menu).focusedId, "new-game", "Right exits Return")
    pressGamepad(menu, "dpleft")
    Assert.equal(view(menu).focusedId, "game-selection", "the controller route enters Return from the left")
    pressGamepad(menu, "a")
    local backX, backY = center(back)
    press(menu, backX, backY)
    Assert.equal(#results, 2, "keyboard and pointer each activate Return once")
    for _, result in ipairs(results) do
      Assert.equal(result.kind, "game_selection", "Return must not publish Quit or a save result")
    end
  end)

  withMenu(2, 640, 480, nil, function(menu, _, results)
    local published = view(menu)
    local newGame = assert(published.layout.global.actions["new-game"])
    local walker = assert(published.layout.global.actions["pokewalker"])
    local back = assert(published.layout.global.actions["game-selection"])
    Assert.equal(newGame.y, back.y, "all footer actions stay on one row with saves")
    Assert.equal(walker.y, back.y, "the companion entry shares the footer row with saves")
    Assert.equal(back.width, back.height, "Return stays square with saves")
    Assert.isTrue(back.x + back.width <= walker.x, "the companion entry sits right of Return with saves")
    Assert.isTrue(walker.x + walker.width <= newGame.x, "New Game sits right of the companion entry with saves")
    local remembered = published.focusedId
    Assert.isTrue(remembered ~= "new-game", "setup must start on a save")

    menu:keypressed("left")
    Assert.equal(view(menu).focusedId, "new-game", "Left from a save body reaches New Game")
    menu:keypressed("left")
    Assert.equal(view(menu).focusedId, "pokewalker", "Left from New Game reaches the companion entry with saves")
    menu:keypressed("left")
    Assert.equal(view(menu).focusedId, "game-selection", "Left from the companion entry reaches Return with saves")
    for _, key in ipairs({ "up", "down", "left" }) do
      menu:keypressed(key)
      Assert.equal(view(menu).focusedId, "game-selection", "Return must not reach a save via " .. key)
    end
    menu:keypressed("right")
    Assert.equal(view(menu).focusedId, "pokewalker", "Right exits Return to the companion entry with saves")
    menu:keypressed("right")
    Assert.equal(view(menu).focusedId, "new-game", "Right from the companion entry reaches New Game")
    menu:keypressed("right")
    Assert.equal(view(menu).focusedId, remembered, "Right restores the remembered save")

    local backX, backY = center(back)
    press(menu, backX, backY)
    Assert.equal(#results, 1, "direct pointer activation emits one result from any focus")
    Assert.equal(results[1].kind, "game_selection", "the pointer route keeps the existing result kind")
  end)
end

function T.tests.save_order_follows_controlled_payload_modification_time()
  local versionId = AcceptanceHarness.defaultVersion()
  if templateRecord == nil then
    templateRecord = freshRecord(versionId)
  end

  local modtimes = {
    ["save-00000001"] = 300,
    ["save-00000002"] = 100,
    ["save-00000003"] = 200,
  }
  withMenu(3, 640, 480, { modtimes = modtimes }, function(menu, _, results, saveFs)
    local function publishedIds()
      local published = view(menu)
      local ids = {}
      for _, item in ipairs(published.saves) do
        ids[#ids + 1] = item.saveId
      end
      return ids, published
    end

    local ids, initial = publishedIds()
    Assert.deepEqual(ids, {
      "save-00000001",
      "save-00000003",
      "save-00000002",
    }, "saved cards follow descending payload modification time")
    Assert.equal(initial.focusedId, "save-00000001", "the newest saved card starts focused")

    menu:keypressed("down")
    menu:keypressed("down")
    local focusedBefore = view(menu).focusedId
    Assert.isTrue(focusedBefore ~= "new-game", "navigation setup must keep focus on a save")
    modtimes["save-00000002"] = 999
    menu:refresh()
    local reordered, refreshed = publishedIds()
    Assert.deepEqual(reordered, {
      "save-00000002",
      "save-00000001",
      "save-00000003",
    }, "a refresh reorders to the new last-saved card")
    Assert.deepEqual(
      refreshed.focus,
      { region = "saves", saveId = focusedBefore, lane = "body" },
      "a still-present focused save keeps its semantic identity across reordering"
    )

    menu:keypressed("right")
    menu:keypressed("return")
    menu:keypressed("down")
    menu:keypressed("return")
    menu:keypressed("right")
    menu:keypressed("return")
    local afterDelete = view(menu)
    Assert.isNil(afterDelete.layout.saves.cards["save-00000002"], "confirmation deletes the focused record")
    Assert.isFalse(saveFs:exists("games/save-00000002.lua", "file"), "the removed payload leaves the store")
    Assert.equal(afterDelete.focusedId, "save-00000001", "deletion keeps the existing adjacent fallback")
    Assert.deepEqual(results, {}, "save management never publishes a route result")
  end)
end

return T
