-- Lower-layer contracts for Main Menu focus, catalog state, layout, and failures.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local FakeGraphics = require("tests.support.FakeGraphics")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local MainMenuController = require("app.src.mainmenu.MainMenuController")
local MainMenuLayout = require("app.src.mainmenu.MainMenuLayout")
local MainMenuRenderer = require("app.src.mainmenu.MainMenuRenderer")
local MainMenuState = require("app.src.mainmenu.MainMenuState")

local T = {}

local RETURN_ICON_SIZE = 20

local function globalActions()
  return { { id = "new-game", kind = "new_game" } }
end

local function twoGlobalActions()
  return {
    { id = "new-game", kind = "new_game" },
    { id = "game-selection", kind = "game_selection" },
  }
end

local function save(id, canContinue)
  return {
    id = id,
    saveId = id,
    playerName = id,
    playTimeLabel = "0:00",
    canContinue = canContinue ~= false,
    canDelete = true,
  }
end

local function saves(ids)
  local result = {}
  for _, id in ipairs(ids) do
    result[#result + 1] = save(id)
  end
  return result
end

local function fakeRenderer()
  return { draw = function() end, dispose = function() end }
end

local function state(options)
  options = options or {}
  options.saveStore = options.saveStore or {
    listMetadata = function()
      return {}
    end,
  }
  options.readyVersions = options.readyVersions or { "heartgold" }
  options.width = options.width or 640
  options.height = options.height or 480
  options.renderer = options.renderer or fakeRenderer()
  return MainMenuState.new(options)
end

-- Pointer input arrives in host units while layout geometry is logical:
-- forward layout points through the published placement like production.
-- A press pairs down with its release so session capture never leaks
-- across clicks the way production event pairs do not.
local function pressAt(menu, logicalX, logicalY)
  local published = menu:view()
  local placement = assert(published.presentation.panes[1].placement, "pointer input needs the published placement")
  local hostX, hostY = LayoutGeometry.logicalToHost(placement, logicalX, logicalY)
  menu:mousepressed(hostX, hostY, 1)
  menu:mousereleased(hostX, hostY, 1)
end

function T.controller_reaches_both_global_actions_and_returns_their_actual_kinds()
  local controller = MainMenuController.new(twoGlobalActions(), {})
  Assert.deepEqual(controller:snapshot().focus, { region = "global", actionId = "new-game" })
  Assert.deepEqual(controller:activate(), { kind = "new_game" })
  controller:move("right")
  Assert.equal(
    controller:snapshot().focus.actionId,
    "new-game",
    "Right from New Game with no saves must stay on New Game"
  )
  controller:move("left")
  Assert.equal(
    controller:snapshot().focus.actionId,
    "game-selection",
    "Left from New Game is the only route into Return"
  )
  Assert.deepEqual(controller:activate(), { kind = "game_selection" }, "activation preserves the action kind")
  controller:move("right")
  Assert.equal(controller:snapshot().focus.actionId, "new-game", "Right exits Return")
end

function T.state_filters_other_game_saves_and_keeps_unattributable_recovery_cards()
  local menu = state({
    saveStore = {
      listMetadata = function()
        return {
          {
            saveId = "save-00000001",
            versionId = "heartgold",
            playerData = { profile = { name = "GOLD" } },
            playTimeSeconds = 60,
          },
          {
            saveId = "save-00000002",
            versionId = "soulsilver",
            playerData = { profile = { name = "SILVER" } },
            playTimeSeconds = 120,
          },
          {
            saveId = "save-00000003",
            versionId = "soulsilver",
            error = Errors.new("GAME_SAVE_SCHEMA_UNSUPPORTED", "save version is unreadable"),
          },
          {
            saveId = "save-00000004",
            error = Errors.new("GAME_SAVE_SCHEMA_UNSUPPORTED", "save has no readable version"),
          },
        }
      end,
    },
    readyVersions = { "heartgold" },
    width = 320,
    height = 180,
  })
  local view = menu:view()
  Assert.equal(#view.globalActions, 2, "the start menu exposes New Game and Back to game selection")
  Assert.equal(#view.saves, 2, "healthy and corrupt saves from another game are filtered from this game's menu")
  Assert.equal(view.saves[1].saveId, "save-00000001")
  Assert.isTrue(view.saves[1].canContinue)
  Assert.equal(view.saves[2].saveId, "save-00000004")
  Assert.notNil(view.saves[2].errorSummary, "an unattributable error keeps its recovery affordance")
  Assert.isTrue(view.saves[2].canDelete)

  local layout = view.layout
  local newGame = assert(layout.global.actions["new-game"], "New Game needs reachable geometry")
  local back = assert(layout.global.actions["game-selection"], "the return action needs reachable geometry")
  Assert.equal(newGame.y, back.y, "global actions share one footer row at the compact height")
  Assert.equal(newGame.height, back.height, "global actions share one footer height")
  Assert.equal(back.width, back.height, "Return is an icon-sized square")
  Assert.isTrue(back.x + back.width <= newGame.x, "Return sits left of New Game")
  Assert.isTrue(newGame.width > back.width, "New Game consumes the rest of the footer row")
  Assert.isTrue(
    layout.saves.viewport.y + layout.saves.viewport.height <= math.min(newGame.y, back.y),
    "the save list never renders behind either global action"
  )
end

function T.gamepad_can_return_from_the_start_menu_without_quitting()
  local results = {}
  local menu = state({
    saveStore = {
      listMetadata = function()
        return {}
      end,
    },
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  menu.controller:focusGlobal("new-game")
  menu:gamepadpressed({}, "dpleft")
  Assert.equal(menu:view().focusedId, "game-selection")
  menu:gamepadpressed({}, "a")
  Assert.deepEqual(results, { { kind = "game_selection" } })

  menu.controller:focusGlobal("new-game")
  local back = assert(menu:view().layout.global.actions["game-selection"])
  pressAt(menu, back.x + back.width / 2, back.y + back.height / 2)
  Assert.deepEqual(
    results,
    { { kind = "game_selection" }, { kind = "game_selection" } },
    "the same resolved action accepts touch and gamepad input"
  )
end

function T.controller_defaults_to_existing_save_and_reaches_global_action()
  local controller = MainMenuController.new(globalActions(), saves({ "one", "two" }))
  Assert.deepEqual(controller:snapshot().focus, { region = "saves", saveId = "one", lane = "body" })
  controller:move("right")
  Assert.deepEqual(controller:snapshot().focus, { region = "saves", saveId = "one", lane = "overflow" })
  Assert.isNil(controller:snapshot().popup)
  controller:move("left")
  Assert.deepEqual(controller:snapshot().focus, { region = "saves", saveId = "one", lane = "body" })
  controller:move("left")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "left from a save body must reach New Game directly"
  )
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "one", lane = "body" },
    "right from New Game must return to the remembered save"
  )
  controller:move("down")
  Assert.deepEqual(controller:snapshot().focus, { region = "saves", saveId = "two", lane = "body" })
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "down from the final save must reach the global action"
  )
  controller:move("left")
  Assert.deepEqual(controller:snapshot().focus, { region = "global", actionId = "new-game" })
  controller:move("up")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "two", lane = "body" },
    "up from New Game must wrap to the last save body"
  )
end

function T.controller_back_closes_confirmation_then_popup_without_quitting()
  local controller = MainMenuController.new(globalActions(), saves({ "one" }))
  controller:focusSave("one", "overflow")
  Assert.isTrue(controller:activate() == nil)
  Assert.isTrue(controller:activate() == nil)
  Assert.isTrue(controller:back())
  Assert.isNil(controller:snapshot().confirmation)
  Assert.notNil(controller:snapshot().popup)
  Assert.isTrue(controller:back())
  Assert.isNil(controller:snapshot().popup)
  Assert.isFalse(controller:back())
end

function T.controller_navigation_is_explicit_and_modal_state_captures_input()
  local controller = MainMenuController.new(globalActions(), saves({ "one", "two" }))
  controller:move("down")
  Assert.deepEqual(controller:snapshot().focus, { region = "saves", saveId = "two", lane = "body" })
  controller:move("right")
  Assert.isTrue(controller:activate() == nil)
  Assert.deepEqual(controller:snapshot().popup, { saveId = "two", focusedAction = "delete" })
  controller:move("down")
  Assert.isTrue(controller:activate() == nil)
  Assert.deepEqual(controller:snapshot().confirmation, { saveId = "two", focusedAction = "cancel" })
  controller:move("right")
  Assert.deepEqual(controller:snapshot().confirmation, { saveId = "two", focusedAction = "delete" })
  Assert.deepEqual(controller:activate(), { kind = "delete", saveId = "two" })
  Assert.isNil(controller:snapshot().popup)
  Assert.isNil(controller:snapshot().confirmation)
end

function T.controller_preserves_semantic_focus_and_selects_a_neighbor_after_removal()
  local controller = MainMenuController.new(globalActions(), saves({ "one", "two", "three" }))
  controller:focusSave("two", "overflow")
  controller:setCatalog(globalActions(), saves({ "one", "three" }))
  Assert.deepEqual(controller:snapshot().focus, { region = "saves", saveId = "three", lane = "overflow" })
  Assert.isNil(controller:snapshot().popup)
  controller:focusSave("one", "body")
  controller:setCatalog(globalActions(), {})
  Assert.deepEqual(controller:snapshot().focus, { region = "global", actionId = "new-game" })
end

function T.controller_catalog_replacement_clamps_overflow_focus_to_body_without_delete()
  local controller = MainMenuController.new(globalActions(), saves({ "one", "two", "three" }))
  controller:focusSave("two", "overflow")
  local replacements = saves({ "one", "three" })
  replacements[2].canDelete = false
  controller:setCatalog(globalActions(), replacements)
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "three", lane = "body" },
    "replacing an overflow-focused save with one without overflow must resolve to its body"
  )
  local layout =
    MainMenuLayout.compute(globalActions(), replacements, controller:snapshot().focus, 320, 180, 0, nil, nil, false)
  local card = assert(layout.saves.cards["three"], "the focused save needs card geometry")
  Assert.isTrue(
    card.body.y >= layout.saves.viewport.y
      and card.body.y + card.body.height <= layout.saves.viewport.y + layout.saves.viewport.height,
    "the clamped body focus must stay visible"
  )
  local refreshed = MainMenuController.new(globalActions(), saves({ "one" }))
  refreshed:focusSave("one", "overflow")
  local locked = saves({ "one" })
  locked[1].canDelete = false
  refreshed:setCatalog(globalActions(), locked)
  Assert.deepEqual(
    refreshed:snapshot().focus,
    { region = "saves", saveId = "one", lane = "body" },
    "a catalog refresh that revokes delete must resolve overflow focus to the body"
  )
end

function T.controller_keeps_overflow_at_the_list_edges()
  local controller = MainMenuController.new(globalActions(), saves({ "one", "two" }))
  controller:focusSave("one", "overflow")
  controller:move("up")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "up from the first save overflow must reach the global action"
  )
  controller:focusSave("two", "overflow")
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "down from the last save overflow must reach the global action"
  )
end

function T.layout_separates_global_and_scrollable_save_regions()
  local list = saves({ "one", "two", "three", "four", "five" })
  local layout = MainMenuLayout.compute(
    globalActions(),
    list,
    { region = "saves", saveId = "five", lane = "overflow" },
    320,
    180,
    0,
    nil,
    nil,
    false
  )
  Assert.notNil(layout.global.actions["new-game"])
  Assert.notNil(layout.saves.viewport)
  Assert.isTrue(layout.saves.offset > 0)
  local newGame = layout.global.actions["new-game"]
  Assert.isTrue(
    newGame.y >= layout.saves.viewport.y + layout.saves.viewport.height,
    "New Game must sit below the scrollable save viewport"
  )
  local rescrolled = MainMenuLayout.compute(
    globalActions(),
    list,
    { region = "global", actionId = "new-game" },
    320,
    180,
    layout.saves.offset,
    nil,
    nil,
    false
  )
  Assert.equal(rescrolled.global.actions["new-game"].y, newGame.y)
  Assert.equal(rescrolled.saves.offset, layout.saves.offset)
end

function T.layout_focuses_popup_inside_the_viewport_and_keeps_hit_regions_disjoint()
  local layout = MainMenuLayout.compute(
    globalActions(),
    { save("one") },
    { region = "saves", saveId = "one", lane = "overflow" },
    240,
    160,
    0,
    { saveId = "one", focusedAction = "delete" },
    nil,
    false
  )
  local card = assert(layout.saves.cards.one)
  Assert.isFalse(MainMenuLayout.contains(card.body, card.overflow.x + 1, card.overflow.y + 1))
  Assert.isTrue(layout.popup.box.x >= 0 and layout.popup.box.y >= 0)
  Assert.isTrue(layout.popup.box.x + layout.popup.box.width <= 240)
  Assert.isTrue(layout.popup.box.y + layout.popup.box.height <= 160)
end

function T.pointer_overflow_focuses_the_lane_without_continuing()
  local results = {}
  local menu = state({
    saveStore = {
      listMetadata = function()
        return {
          {
            saveId = "save-00000001",
            versionId = "heartgold",
            playerData = { profile = { name = "PLAYER" } },
            playTimeSeconds = 0,
          },
        }
      end,
      load = function()
        error("overflow must not load a save")
      end,
    },
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  local published = menu:view()
  local card = assert(published.layout.saves.cards["save-00000001"])
  -- Query before pressing: once the overflow popup opens, the shared hit
  -- test truthfully reports the modal, so the underlying save hit must
  -- be established first.
  local placement = assert(published.presentation.panes[1].placement, "the menu plan carries its placement")
  local hostX, hostY = LayoutGeometry.logicalToHost(placement, card.overflow.x + 1, card.overflow.y + 1)
  Assert.deepEqual(menu:hitTest(hostX, hostY), {
    region = "saves",
    saveId = "save-00000001",
    lane = "overflow",
  })
  pressAt(menu, card.overflow.x + 1, card.overflow.y + 1)
  Assert.deepEqual(results, {})
  Assert.deepEqual(menu:view().focus, { region = "saves", saveId = "save-00000001", lane = "overflow" })
end

function T.clipped_save_cards_cannot_be_pointer_activated()
  local entries = {}
  for index = 1, 5 do
    entries[#entries + 1] = {
      saveId = string.format("save-%08d", index),
      versionId = "heartgold",
      playerData = { profile = { name = "PLAYER" } },
      playTimeSeconds = 0,
    }
  end
  local results = {}
  local menu = state({
    saveStore = {
      listMetadata = function()
        return entries
      end,
      load = function(_, saveId)
        return entries[tonumber(saveId:sub(-1))]
      end,
    },
    width = 320,
    height = 180,
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  menu:keypressed("down")
  menu:keypressed("down")
  menu:keypressed("down")
  menu:keypressed("down")
  local layout = menu:view().layout
  local clipped = assert(layout.saves.cards["save-00000001"])
  Assert.isTrue(clipped.body.y < layout.saves.viewport.y)
  menu:mousepressed(clipped.body.x + 1, clipped.body.y + 1, 1)
  Assert.deepEqual(results, {})
  Assert.isNil(menu:hitTest(clipped.body.x + 1, clipped.body.y + 1).saveId)
end

function T.state_publishes_separate_catalogs_and_preserves_initial_save_focus()
  local menu = state({
    saveStore = {
      listMetadata = function()
        return {
          {
            saveId = "save-00000001",
            versionId = "heartgold",
            playerData = { profile = { name = "PLAYER" } },
            playTimeSeconds = 60,
          },
        }
      end,
    },
  })
  local view = menu:view()
  Assert.equal(view.focusedId, "save-00000001")
  Assert.equal(#view.globalActions, 2)
  Assert.equal(#view.saves, 1)
  Assert.isNil(view.items)
end

function T.state_translates_catalog_failures_to_recoverable_state_and_emits_continue_as_an_intent()
  local catalogFailure = Errors.new("GAME_SAVE_CATALOG_INVALID", "catalog unreadable")
  local menu = state({ saveStore = {
    listMetadata = function()
      error(catalogFailure)
    end,
  } })
  Assert.equal(menu:view().catalogError, "catalog unreadable")
  Assert.equal(menu:view().focusedId, "new-game")

  -- Continue is an intent carrying the selected save id, not a validity
  -- claim: the owning route validates the record strictly after field core
  -- and location geometry are ready. Nothing loads here.
  local results = {}
  local intentMenu = state({
    saveStore = {
      listMetadata = function()
        return {
          {
            saveId = "save-00000001",
            versionId = "heartgold",
            playerData = { profile = { name = "PLAYER" } },
            playTimeSeconds = 0,
          },
        }
      end,
      load = function()
        error("Continue must not load before preparation", 0)
      end,
    },
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  intentMenu:keypressed("return")
  Assert.deepEqual(results, { { kind = "continue", saveId = "save-00000001" } })
  Assert.isTrue(intentMenu:view().saves[1].canContinue)
end

function T.saves_for_an_unselected_version_cannot_enter_the_editor()
  local menu = state({
    saveStore = {
      listMetadata = function()
        return {
          {
            saveId = "save-00000002",
            versionId = "soulsilver",
            playerData = { profile = { name = "PLAYER" } },
            playTimeSeconds = 0,
          },
        }
      end,
    },
    readyVersions = { "heartgold" },
  })

  Assert.equal(#menu:view().saves, 0, "healthy saves from another game are not managed in this menu")
  Assert.equal(menu:view().focusedId, "new-game")
end

function T.state_deletes_unavailable_save_only_after_confirmation()
  local entries = {
    { saveId = "save-00000001", playerData = {}, versionId = "heartgold", playTimeSeconds = 0 },
  }
  local deleted = 0
  local menu = state({
    saveStore = {
      listMetadata = function()
        return entries
      end,
      delete = function(_, saveId)
        Assert.equal(saveId, "save-00000001")
        deleted = deleted + 1
        entries = {}
        return true
      end,
    },
  })
  menu:keypressed("right")
  menu:keypressed("return")
  Assert.equal(deleted, 0)
  menu:keypressed("return")
  Assert.equal(deleted, 0)
  menu:keypressed("right")
  menu:keypressed("return")
  Assert.equal(deleted, 1)
  Assert.equal(menu:view().focusedId, "new-game")
end

function T.state_recomputes_the_pokewalker_action_after_catalog_changes()
  local available = true
  local entries = {
    { saveId = "save-1", playerData = {}, versionId = "heartgold", playTimeSeconds = 0 },
  }
  local menu = state({
    saveStore = {
      listMetadata = function()
        return entries
      end,
    },
    pokewalkerAvailable = function()
      return available
    end,
  })
  local function hasWalker()
    for _, action in ipairs(menu:view().globalActions) do
      if action.kind == "pokewalker" then
        return true
      end
    end
    return false
  end
  Assert.isTrue(hasWalker(), "the walker action follows its owner predicate")
  available = false
  menu:refresh()
  Assert.isFalse(hasWalker(), "deleting the last save removes the walker action")
  available = true
  menu:refresh()
  Assert.isTrue(hasWalker(), "a later loadable save restores the walker action")
end

function T.catalog_error_banner_stays_pinned_above_the_scrolled_cards()
  local many = saves({ "one", "two", "three", "four", "five" })
  local layout = MainMenuLayout.compute(
    twoGlobalActions(),
    many,
    { region = "saves", saveId = "five", lane = "body" },
    320,
    240,
    0,
    nil,
    nil,
    true
  )
  Assert.isTrue(layout.saves.offset > 0, "focusing the last card scrolls the list")
  local banner = assert(layout.catalogErrorRect, "the error banner has geometry")
  Assert.equal(banner.y, layout.saves.viewport.y, "the banner stays pinned to the top of the save region")
  Assert.isTrue(banner.y + banner.height <= layout.saves.cardsViewport.y, "cards begin below the pinned banner")
  local card = assert(layout.saves.cards["five"])
  Assert.isTrue(card.frame.y >= layout.saves.cardsViewport.y, "scrolled cards stay inside the cards viewport")
end

function T.state_keeps_delete_failure_visible_and_save_available_for_retry()
  local failure = Errors.new("GAME_SAVE_DELETE_FAILED", "save could not be deleted")
  local entries = {
    { saveId = "save-00000001", playerData = {}, versionId = "heartgold", playTimeSeconds = 0 },
  }
  local menu = state({
    saveStore = {
      listMetadata = function()
        return entries
      end,
      delete = function()
        error(failure)
      end,
    },
  })
  menu:keypressed("tab")
  menu:keypressed("return")
  menu:keypressed("right")
  menu:keypressed("return")
  local view = menu:view()
  Assert.equal(view.catalogError, "save could not be deleted")
  Assert.equal(view.focusedId, "save-00000001")
  Assert.notNil(view.layout.saves.cards["save-00000001"])
end

-- The shared keyboard aliases drive Main Menu actions: confirm activates the
-- focused entry, cancel backs out toward quit, and the menu alias requests
-- save deletion where the controller permits it. Removed aliases stay inert.
function T.shared_aliases_activate_back_out_and_request_delete()
  local results = {}
  local menu = state({
    saveStore = {
      listMetadata = function()
        return { { saveId = "one", playerData = {}, versionId = "heartgold", playTimeSeconds = 0 } }
      end,
    },
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  Assert.equal(menu.controller:snapshot().focus.saveId, "one")
  menu:keypressed("tab")
  Assert.deepEqual(
    menu.controller:snapshot().popup,
    { saveId = "one", focusedAction = "delete" },
    "the menu alias requests deletion for the focused save"
  )
  menu:keypressed("delete")
  Assert.isNil(menu.controller:snapshot().popup, "the delete key backs out as cancel")
  Assert.deepEqual(results, {})
  menu:keypressed("tab")
  Assert.notNil(menu.controller:snapshot().popup)
  menu:keypressed("escape")
  Assert.isNil(menu.controller:snapshot().popup, "escape backs out as cancel")
  Assert.deepEqual(results, {})
  local pressedBefore = #results
  for _, key in ipairs({ "z", "x", "m" }) do
    menu:keypressed(key)
  end
  Assert.isNil(menu.controller:snapshot().popup, "removed aliases never request deletion")
  Assert.equal(#results, pressedBefore, "removed aliases emit no menu result")
  menu:keypressed("backspace")
  Assert.deepEqual(results, { { kind = "quit" } }, "cancel with nothing to close quits")
end

function T.overflow_vertical_movement_falls_back_to_body_without_overflow_control()
  local list = saves({ "one", "two", "three" })
  list[2].canDelete = false
  local controller = MainMenuController.new(globalActions(), list)
  controller:focusSave("one", "overflow")
  controller:move("down")
  Assert.deepEqual(controller:snapshot().focus, { region = "saves", saveId = "two", lane = "body" })
  controller:focusSave("three", "overflow")
  controller:move("up")
  Assert.deepEqual(controller:snapshot().focus, { region = "saves", saveId = "two", lane = "body" })
  controller:focusSave("three", "body")
  controller:move("left")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "left from a save body must reach New Game"
  )
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "three", lane = "body" },
    "right from New Game must return to the remembered save"
  )
end

function T.deep_saves_scroll_while_new_game_stays_fixed_and_direct()
  local ids = {}
  for index = 1, 12 do
    ids[#ids + 1] = string.format("save-%02d", index)
  end
  local list = saves(ids)
  local controller = MainMenuController.new(globalActions(), list)
  controller:focusSave("save-12", "body")
  local layout =
    MainMenuLayout.compute(globalActions(), list, controller:snapshot().focus, 640, 480, 0, nil, nil, false)
  local newGame = layout.global.actions["new-game"]
  Assert.isTrue(newGame.y >= layout.saves.viewport.y + layout.saves.viewport.height)
  Assert.notNil(layout.saves.scrollIndicators)
  Assert.notNil(layout.saves.scrollIndicators.up)
  Assert.isNil(layout.saves.scrollIndicators.down)
  local card = assert(layout.saves.cards["save-12"])
  Assert.isTrue(card.frame.y + card.frame.height <= layout.saves.viewport.y + layout.saves.viewport.height)
  controller:move("left")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "left from the final save body must reach New Game"
  )
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "save-12", lane = "body" },
    "right from New Game must return to the remembered save body"
  )
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "down from the final save must reach the global action"
  )
  local relaid = MainMenuLayout.compute(
    globalActions(),
    list,
    controller:snapshot().focus,
    640,
    480,
    layout.saves.offset,
    nil,
    nil,
    false
  )
  Assert.equal(relaid.global.actions["new-game"].y, newGame.y)
  Assert.notNil(relaid.saves.scrollIndicators.up)
end

function T.pointer_confirmation_click_activates_the_clicked_action()
  local entries = {
    {
      saveId = "save-00000001",
      versionId = "heartgold",
      playerData = { profile = { name = "PLAYER" } },
      playTimeSeconds = 0,
    },
  }
  local deleted = 0
  local menu = state({
    saveStore = {
      listMetadata = function()
        return entries
      end,
      delete = function(_, saveId)
        Assert.equal(saveId, "save-00000001")
        deleted = deleted + 1
        entries = {}
        return true
      end,
    },
  })
  menu:keypressed("right")
  menu:keypressed("return")
  menu:keypressed("down")
  menu:keypressed("return")
  menu:keypressed("right")
  Assert.equal(menu.controller.confirmation.focusedAction, "delete")
  local confirmation = assert(menu:layout().confirmation)
  pressAt(
    menu,
    confirmation.delete.x + confirmation.delete.width / 2,
    confirmation.delete.y + confirmation.delete.height / 2
  )
  Assert.equal(deleted, 1)
  Assert.isNil(menu.controller.confirmation)
  Assert.isNil(menu.controller.popup)

  entries = {
    {
      saveId = "save-00000001",
      versionId = "heartgold",
      playerData = { profile = { name = "PLAYER" } },
      playTimeSeconds = 0,
    },
  }
  local cancelMenu = state({
    saveStore = {
      listMetadata = function()
        return entries
      end,
      delete = function()
        error("cancel click must not delete")
      end,
    },
  })
  cancelMenu:keypressed("right")
  cancelMenu:keypressed("return")
  cancelMenu:keypressed("down")
  cancelMenu:keypressed("return")
  cancelMenu:keypressed("right")
  Assert.equal(cancelMenu.controller.confirmation.focusedAction, "delete")
  local cancelBox = assert(cancelMenu:layout().confirmation)
  pressAt(cancelMenu, cancelBox.cancel.x + cancelBox.cancel.width / 2, cancelBox.cancel.y + cancelBox.cancel.height / 2)
  Assert.isNil(cancelMenu.controller.confirmation)
  Assert.notNil(cancelMenu.controller.popup)
end

function T.vertical_moves_wrap_between_new_game_and_edge_saves()
  local controller = MainMenuController.new(globalActions(), saves({ "one", "two", "three" }))
  controller:focusSave("two", "body")
  controller:move("down")
  Assert.deepEqual(controller:snapshot().focus, { region = "saves", saveId = "three", lane = "body" })
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "down from the final save body must reach the global action"
  )
  controller:focusGlobal("new-game")
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "one", lane = "body" },
    "down from New Game must wrap to the first save body"
  )
  controller:move("up")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "up from the first save must return to New Game"
  )
  controller:move("up")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "three", lane = "body" },
    "up from New Game must wrap to the last save body"
  )
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "down from the last save must return to New Game"
  )
  controller:focusSave("two", "body")
  controller:move("up")
  Assert.deepEqual(controller:snapshot().focus, { region = "saves", saveId = "one", lane = "body" })
  controller:focusSave("one", "body")
  controller:move("up")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "up from the first save must reach the global action"
  )
end

function T.horizontal_moves_cross_between_new_game_and_saves_through_the_remembered_save()
  local controller = MainMenuController.new(globalActions(), saves({ "one", "two" }))
  controller:focusSave("two", "body")
  controller:move("left")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "left from a save body must reach New Game"
  )
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "two", lane = "body" },
    "right from New Game must return to the remembered save"
  )
  controller:focusSave("one", "body")
  controller:move("right")
  Assert.deepEqual(controller:snapshot().focus, { region = "saves", saveId = "one", lane = "overflow" })
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "one", lane = "overflow" },
    "right from overflow must not cross regions"
  )
  controller:move("left")
  Assert.deepEqual(controller:snapshot().focus, { region = "saves", saveId = "one", lane = "body" })
  controller:move("left")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "left from a save body must reach New Game"
  )
  controller:move("left")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "left from New Game must stay"
  )
end

function T.overflow_lane_vertical_move_falls_back_to_body_without_overflow()
  local entries = {
    save("one"),
    { id = "two", saveId = "two", playerName = "two", playTimeLabel = "0:00", canContinue = true, canDelete = false },
  }
  local controller = MainMenuController.new(globalActions(), entries)
  controller:focusSave("one", "overflow")
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "two", lane = "body" },
    "moving down the overflow lane onto a save without overflow must resolve to its body"
  )
end

function T.confirmation_supports_direct_semantic_selection()
  local controller = MainMenuController.new(globalActions(), saves({ "one" }))
  Assert.isTrue(
    type(controller.focusConfirmation) == "function",
    "confirmation needs a direct semantic selection operation instead of simulated movement"
  )
  controller:focusSave("one", "overflow")
  controller:activate()
  controller:activate()
  Assert.equal(controller:snapshot().confirmation.focusedAction, "cancel")
  controller:focusConfirmation("delete")
  Assert.equal(controller:snapshot().confirmation.focusedAction, "delete")
  Assert.deepEqual(controller:snapshot().popup, { saveId = "one", focusedAction = "delete" })
  controller:focusConfirmation("cancel")
  Assert.equal(controller:snapshot().confirmation.focusedAction, "cancel")
  Assert.throws(function()
    controller:focusConfirmation("remove")
  end, "unknown confirmation actions must fail loudly")
end

local function catalogEntry(saveId, name, playTimeSeconds)
  return {
    saveId = saveId,
    versionId = "heartgold",
    playerData = { profile = { name = name } },
    playTimeSeconds = playTimeSeconds,
  }
end

function T.pointer_click_on_focused_delete_action_confirms_deletion()
  local entries = { catalogEntry("save-00000001", "PLAYER", 60) }
  local deleted = 0
  local results = {}
  local menu = state({
    saveStore = {
      listMetadata = function()
        return entries
      end,
      delete = function(_, saveId)
        Assert.equal(saveId, "save-00000001")
        deleted = deleted + 1
        entries = {}
        return true
      end,
    },
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  menu:keypressed("right")
  menu:keypressed("return")
  menu:keypressed("down")
  menu:keypressed("return")
  Assert.equal(menu:view().confirmation.focusedAction, "cancel")
  menu:keypressed("right")
  Assert.equal(menu:view().confirmation.focusedAction, "delete")
  local confirmation = assert(menu:view().layout.confirmation, "confirmation needs hit geometry")
  local deleteRect = confirmation.delete
  pressAt(menu, deleteRect.x + deleteRect.width / 2, deleteRect.y + deleteRect.height / 2)
  Assert.equal(deleted, 1, "clicking the focused Delete action must delete without toggling selection")
  Assert.deepEqual(results, {}, "deletion must not publish Continue")
  Assert.isNil(menu:view().layout.saves.cards["save-00000001"])
  Assert.equal(menu:view().focusedId, "new-game")
end

function T.single_save_places_tall_continue_above_a_short_fixed_new_game()
  local layout = MainMenuLayout.compute(
    globalActions(),
    saves({ "one" }),
    { region = "saves", saveId = "one", lane = "body" },
    640,
    480,
    0,
    nil,
    nil,
    false
  )
  local card = assert(layout.saves.cards.one, "the single save needs card geometry")
  local newGame = assert(layout.global.actions["new-game"], "New Game needs global geometry")
  Assert.isTrue(
    card.frame.y + card.frame.height <= newGame.y,
    "the Continue card must sit above New Game, not below it"
  )
  Assert.isTrue(card.frame.height > newGame.height, "the Continue card must be taller than New Game")
  Assert.isTrue(
    layout.saves.viewport.y + layout.saves.viewport.height <= newGame.y,
    "New Game must sit below the save region instead of sharing its top edge"
  )
end

function T.scroll_state_pins_new_game_and_reports_edge_availability()
  local ids = {}
  for index = 1, 8 do
    ids[#ids + 1] = string.format("save-%d", index)
  end
  local top = MainMenuLayout.compute(
    globalActions(),
    saves(ids),
    { region = "saves", saveId = "save-1", lane = "body" },
    320,
    180,
    0,
    nil,
    nil,
    false
  )
  Assert.equal(top.saves.offset, 0)
  Assert.isNil(top.saves.canScrollUp, "edge availability has a single shape")
  Assert.isNil(top.saves.canScrollDown, "edge availability has a single shape")
  Assert.isNil(top.saves.scrollIndicators.up, "nothing above the top viewport edge needs an indicator")
  Assert.notNil(top.saves.scrollIndicators.down, "content below the top viewport edge needs an indicator")
  local bottom = MainMenuLayout.compute(
    globalActions(),
    saves(ids),
    { region = "saves", saveId = "save-8", lane = "body" },
    320,
    180,
    top.saves.offset,
    nil,
    nil,
    false
  )
  Assert.isTrue(bottom.saves.offset > 0, "many saves must scroll their save viewport")
  local focusedCard = assert(bottom.saves.cards["save-8"], "the focused save needs card geometry")
  Assert.isTrue(
    focusedCard.body.y >= bottom.saves.viewport.y
      and focusedCard.body.y + focusedCard.body.height <= bottom.saves.viewport.y + bottom.saves.viewport.height,
    "scrolling must keep the focused save card visible"
  )
  Assert.equal(bottom.saves.canScrollUp, nil, "edge availability has a single shape")
  Assert.equal(bottom.saves.canScrollDown, nil, "edge availability has a single shape")
  Assert.notNil(bottom.saves.scrollIndicators.up, "content above the bottom viewport edge needs an indicator")
  Assert.isNil(bottom.saves.scrollIndicators.down, "nothing below the bottom viewport edge needs an indicator")
  local topNewGame = assert(top.global.actions["new-game"])
  local bottomNewGame = assert(bottom.global.actions["new-game"])
  Assert.equal(bottomNewGame.x, topNewGame.x)
  Assert.equal(bottomNewGame.y, topNewGame.y)
  local visible = MainMenuLayout.compute(
    globalActions(),
    saves({ "one" }),
    { region = "saves", saveId = "one", lane = "body" },
    640,
    480,
    0,
    nil,
    nil,
    false
  )
  Assert.isNil(visible.saves.scrollIndicators.up)
  Assert.isNil(visible.saves.scrollIndicators.down)
end

function T.layout_resize_retains_overscroll_until_navigation_reveals_focus()
  local ids = {}
  for index = 1, 12 do
    ids[#ids + 1] = string.format("save-%d", index)
  end
  local list = saves(ids)
  local controller = MainMenuController.new(globalActions(), list)
  controller:focusSave("save-12", "body")
  local compact =
    MainMenuLayout.compute(globalActions(), list, controller:snapshot().focus, 320, 180, 0, nil, nil, false)
  local large = MainMenuLayout.compute(
    globalActions(),
    list,
    controller:snapshot().focus,
    640,
    480,
    compact.saves.offset,
    nil,
    nil,
    false
  )
  local focused = assert(large.saves.cards["save-12"])
  Assert.isTrue(large.saves.offset > large.saves.totalContentHeight - large.saves.viewport.height)
  Assert.equal(large.saves.offset, compact.saves.offset, "resize retains the prior logical offset")
  Assert.isTrue(focused.frame.y >= large.saves.viewport.y)
  Assert.isTrue(focused.frame.y + focused.frame.height <= large.saves.viewport.y + large.saves.viewport.height)

  controller:move("up")
  local moved = MainMenuLayout.compute(
    globalActions(),
    list,
    controller:snapshot().focus,
    640,
    480,
    large.saves.offset,
    nil,
    nil,
    false
  )
  Assert.isTrue(moved.saves.offset < large.saves.offset, "navigation reveals the newly focused preceding card")
  local movedFocus = assert(moved.saves.cards["save-11"])
  Assert.equal(movedFocus.frame.y, moved.saves.viewport.y, "the preceding card aligns to the viewport start")
  Assert.isTrue(movedFocus.frame.y + movedFocus.frame.height <= moved.saves.viewport.y + moved.saves.viewport.height)
end

local SELECTED_RIM = { 1, 58 / 255, 58 / 255 }
local NEUTRAL_RIM = { 48 / 255, 73 / 255, 97 / 255 }
local CARD_FACE = { 0xFB / 255, 0xFB / 255, 0xFB / 255 }

local function nearColor(recorded, expected)
  for index = 1, 3 do
    if math.abs(recorded[index] - expected[index]) > 0.02 then
      return false
    end
  end
  return true
end

local function recordedRectangles(graphics)
  return graphics.rectangles
end

local function hasRimColor(rectangles, expected)
  for _, record in ipairs(rectangles) do
    if nearColor(record.color, expected) then
      return true
    end
  end
  return false
end

local function overlaps(record, rect)
  return record.x < rect.x + rect.width
    and rect.x < record.x + record.w
    and record.y < rect.y + rect.height
    and rect.y < record.y + record.h
end

local function hasRimColorOverlapping(rectangles, expected, rect)
  for _, record in ipairs(rectangles) do
    if nearColor(record.color, expected) and overlaps(record, rect) then
      return true
    end
  end
  return false
end

-- The selected parent card underpaints the nested overflow region by design;
-- the unfocused overflow inset is face-colored so only its "..." copy shows,
-- and that face paint is drawn after the parent chrome and covers the
-- region. Assert paint order instead of paint-list region purity: the
-- topmost record over the inset must be the card face, whatever the parent
-- selection painted beneath it.
local function overflowInsetCoversParentSelection(rectangles, rect)
  local last = nil
  for _, record in ipairs(rectangles) do
    if overlaps(record, rect) then
      last = record
    end
  end
  return last ~= nil and nearColor(last.color, CARD_FACE)
end

-- Deterministic source advance shared by every headless text double, matching
-- the production textWidth boundary the renderer right-aligns against.
local GLYPH_ADVANCE = 7

local function recordingText(calls)
  return {
    textWidth = function(_, value)
      return #value * GLYPH_ADVANCE
    end,
    drawText = function(_, text, x, y)
      calls[#calls + 1] = { text = text, x = x, y = y }
    end,
    drawTextWithPalette = function(_, text, x, y, palette)
      -- Launcher copy draws at logical coordinates under one root
      -- placement: record the logical point as passed.
      calls[#calls + 1] = { text = text, x = x, y = y, palette = palette }
    end,
  }
end

local CARD_TONE = { r = 123, g = 45, b = 67 }

local function menuRenderer(text, graphics)
  return MainMenuRenderer.new({ text = text, graphics = graphics, versionId = "heartgold" })
end

local function drawnMenu(entries, width, height, setup)
  local graphics = FakeGraphics.new({ imageSizes = { { RETURN_ICON_SIZE, RETURN_ICON_SIZE } } })
  local calls = {}
  local renderer = menuRenderer(recordingText(calls), graphics)
  local menu = state({
    saveStore = {
      listMetadata = function()
        return entries
      end,
    },
    width = width,
    height = height,
    renderer = { draw = function() end, dispose = function() end },
  })
  if setup then
    setup(menu)
  end
  local current = menu:view()
  renderer:draw(current, current.presentation)
  return { graphics = graphics, calls = calls, view = current, menu = menu }
end

function T.focused_continue_uses_selected_rim_while_other_cards_stay_neutral()
  local drawn =
    drawnMenu({ catalogEntry("save-00000001", "PLAYER", 60), catalogEntry("save-00000002", "OTHER", 120) }, 640, 480)
  local rectangles = recordedRectangles(drawn.graphics)
  Assert.isTrue(hasRimColor(rectangles, SELECTED_RIM), "the focused Continue card must use the selected rim color")
  Assert.isTrue(hasRimColor(rectangles, NEUTRAL_RIM), "unfocused cards must keep the neutral rim color")
  local focusedCard = assert(drawn.view.layout.saves.cards["save-00000001"])
  Assert.isTrue(
    overflowInsetCoversParentSelection(rectangles, assert(focusedCard.overflow)),
    "the unfocused overflow control must disappear into the card face, covering the parent selection"
  )
end

function T.overflow_focus_marks_only_the_overflow_control()
  local drawn = drawnMenu({ catalogEntry("save-00000001", "PLAYER", 60) }, 640, 480, function(menu)
    menu:keypressed("right")
  end)
  Assert.deepEqual(drawn.view.focus, { region = "saves", saveId = "save-00000001", lane = "overflow" })
  local rectangles = recordedRectangles(drawn.graphics)
  local card = assert(drawn.view.layout.saves.cards["save-00000001"])
  Assert.isTrue(
    hasRimColorOverlapping(rectangles, SELECTED_RIM, assert(card.overflow)),
    "the overflow control needs its own unmistakable selected rim"
  )
  Assert.isFalse(
    hasRimColorOverlapping(rectangles, SELECTED_RIM, card.body),
    "overflow focus must return the Continue body to its neutral rim"
  )
end

function T.new_game_focus_uses_the_selected_rim_grammar()
  local drawn = drawnMenu({}, 640, 480)
  Assert.deepEqual(drawn.view.focus, { region = "global", actionId = "new-game" })
  local rectangles = recordedRectangles(drawn.graphics)
  local newGame = assert(drawn.view.layout.global.actions["new-game"])
  Assert.isTrue(
    hasRimColorOverlapping(rectangles, SELECTED_RIM, newGame),
    "the focused New Game panel must use the selected rim color"
  )
end

function T.confirmation_focus_marks_only_the_active_action()
  local drawn = drawnMenu({ catalogEntry("save-00000001", "PLAYER", 60) }, 640, 480, function(menu)
    menu:keypressed("right")
    menu:keypressed("return")
    menu:keypressed("down")
    menu:keypressed("return")
    menu:keypressed("right")
  end)
  Assert.equal(drawn.view.confirmation.focusedAction, "delete")
  local rectangles = recordedRectangles(drawn.graphics)
  local confirmation = assert(drawn.view.layout.confirmation, "confirmation needs hit geometry")
  Assert.isTrue(
    hasRimColorOverlapping(rectangles, SELECTED_RIM, confirmation.delete),
    "the focused confirmation action must use the selected rim color"
  )
  Assert.isFalse(
    hasRimColorOverlapping(rectangles, SELECTED_RIM, confirmation.cancel),
    "the unfocused confirmation action must not look selected"
  )
end

function T.principal_copy_tracks_the_menu_scale_and_restores_transforms()
  local drawn = drawnMenu({ catalogEntry("save-00000001", "PLAYER", 60) }, 640, 480)
  local placement = assert(drawn.view.presentation.panes[1].placement, "the menu plan carries its placement")
  local menuScale = assert(placement.scale, "the menu placement carries its host scale")
  local foundMenuScale = false
  for _, transform in ipairs(drawn.graphics.transforms) do
    if transform[1] == "scale" then
      Assert.near(transform[2], menuScale, 1e-9, "menu text must track the menu host scale")
      Assert.near(transform[3], menuScale, 1e-9, "menu text must track the menu host scale")
      foundMenuScale = true
    end
  end
  Assert.isTrue(foundMenuScale, "principal menu copy must render through the scaled font path")
  Assert.equal(drawn.graphics.pushDepth(), 0, "text scaling must restore graphics transforms after each draw")
  Assert.isTrue(#drawn.calls > 0, "the menu must draw principal copy")
end

function T.continue_card_announces_heading_facts_and_hides_brand_text()
  local drawn = drawnMenu({ catalogEntry("save-00000001", "PLAYER", 60) }, 640, 480)
  local seenHeading, seenName, seenPlayTime, seenBrand = false, false, false, false
  local expectedPlayTime = assert(drawn.view.saves[1].playTimeLabel)
  for _, call in ipairs(drawn.calls) do
    if call.text == "CONTINUE" then
      seenHeading = true
    end
    if call.text == "PLAYER" then
      seenName = true
    end
    if call.text == expectedPlayTime then
      seenPlayTime = true
    end
    if call.text == "portemon" then
      seenBrand = true
    end
  end
  Assert.isTrue(seenHeading, "the Continue card must announce its CONTINUE heading")
  Assert.isTrue(seenName, "the Continue card must show the player name")
  Assert.isTrue(seenPlayTime, "the Continue card must show the play time")
  Assert.isFalse(seenBrand, "the save screen must not displace its hierarchy with brand text")
end

local function rectListSnapshot(rectangles)
  local snapshot = {}
  for _, record in ipairs(rectangles) do
    snapshot[#snapshot + 1] = string.format(
      "%s|%s|%s|%s|%s|%s|%s|%s|%s",
      record.mode,
      record.x,
      record.y,
      record.w,
      record.h,
      record.color[1],
      record.color[2],
      record.color[3],
      record.color[4]
    )
  end
  return snapshot
end

function T.scroll_indicators_track_viewport_edge_availability()
  local entries = {}
  for index = 1, 8 do
    entries[#entries + 1] = catalogEntry(string.format("save-%08d", index), "PLAYER", 60)
  end
  local scrolled = drawnMenu(entries, 320, 180, function(menu)
    for _ = 1, 7 do
      menu:keypressed("down")
    end
  end)
  Assert.isTrue(scrolled.view.layout.saves.offset > 0, "the scroll setup must overflow the save viewport")
  local viewport = scrolled.view.layout.saves.viewport
  local marks = assert(scrolled.view.layout.saves.scrollIndicators)
  Assert.notNil(marks.up, "content above the viewport needs an indicator")
  local function drawWithMarks(up, down)
    local graphics = FakeGraphics.new({ imageSizes = { { RETURN_ICON_SIZE, RETURN_ICON_SIZE } } })
    local renderer = menuRenderer(recordingText({}), graphics)
    local shaped = scrolled.view
    shaped.layout.saves.scrollIndicators = { up = up, down = down }
    renderer:draw(shaped, shaped.presentation)
    return recordedRectangles(graphics)
  end
  local indicated = rectListSnapshot(drawWithMarks(marks.up, marks.down))
  local suppressed = rectListSnapshot(drawWithMarks(nil, nil))
  local differs = #indicated ~= #suppressed
  if not differs then
    for index, signature in ipairs(indicated) do
      if suppressed[index] ~= signature then
        differs = true
        break
      end
    end
  end
  Assert.isTrue(differs, "scroll indicators must respond to edge availability")
  local edgeBand = { x = viewport.x + viewport.width - 32, y = viewport.y, width = 32, height = viewport.height }
  local cards = scrolled.view.layout.saves.cards
  local marked = drawWithMarks(marks.up, marks.down)
  local foundEdgeMark = false
  for _, record in ipairs(marked) do
    if overlaps(record, edgeBand) then
      local insideCard = false
      for _, card in pairs(cards) do
        if overlaps(record, card.frame) then
          insideCard = true
          break
        end
      end
      if not insideCard then
        foundEdgeMark = true
        break
      end
    end
  end
  Assert.isTrue(foundEdgeMark, "the scroll mark must sit near the save viewport right edge")
end

function T.layout_reports_full_scroll_availability()
  local one = saves({ "one" })
  local body = { region = "saves", saveId = "one", lane = "body" }
  local fitted = MainMenuLayout.compute(globalActions(), one, body, 640, 480, 0, nil, nil, false)
  Assert.isNil(fitted.saves.canScrollUp, "edge availability has a single shape")
  Assert.isNil(fitted.saves.canScrollDown, "edge availability has a single shape")
  Assert.isNil(fitted.saves.scrollIndicators.up)
  Assert.isNil(fitted.saves.scrollIndicators.down)

  local ids = {}
  for index = 1, 12 do
    ids[#ids + 1] = string.format("mid-%02d", index)
  end
  local many = saves(ids)
  local middle = MainMenuLayout.compute(
    globalActions(),
    many,
    { region = "saves", saveId = "mid-06", lane = "body" },
    640,
    480,
    500,
    nil,
    nil,
    false
  )
  Assert.isTrue(middle.saves.offset > 0, "a middle save must scroll content above the viewport")
  Assert.isNil(middle.saves.canScrollUp, "edge availability has a single shape")
  Assert.isNil(middle.saves.canScrollDown, "edge availability has a single shape")
  local up = assert(middle.saves.scrollIndicators.up, "content above needs an indicator")
  local down = assert(middle.saves.scrollIndicators.down, "content below needs an indicator")
  local viewport = middle.saves.viewport
  for _, mark in ipairs({ up, down }) do
    Assert.isTrue(mark.x >= viewport.x and mark.x + mark.width <= viewport.x + viewport.width)
    Assert.isTrue(mark.y >= viewport.y and mark.y + mark.height <= viewport.y + viewport.height)
    for _, card in pairs(middle.saves.cards) do
      Assert.isTrue(
        mark.x >= card.frame.x + card.frame.width,
        "scroll marks must sit beside the save cards instead of overlapping them"
      )
    end
  end
end

function T.confirmation_selection_is_inert_without_an_active_confirmation()
  local controller = MainMenuController.new(globalActions(), saves({ "one" }))
  Assert.isFalse(controller:focusConfirmation("cancel"))
  Assert.isFalse(controller:focusConfirmation("delete"))
  Assert.isNil(controller:snapshot().confirmation)
  Assert.isNil(controller:snapshot().popup)
end

function T.renderer_requires_a_supported_game_version()
  local graphics = FakeGraphics.new()
  Assert.throws(function()
    MainMenuRenderer.new({ text = recordingText({}), graphics = graphics })
  end, "construction without a game version must fail")
  Assert.throws(function()
    MainMenuRenderer.new({ text = recordingText({}), graphics = graphics, versionId = "unknown" })
  end, "construction with an unknown game version must fail")
  local renderer = MainMenuRenderer.new({
    text = recordingText({}),
    graphics = graphics,
    versionId = "heartgold",
  })
  Assert.notNil(renderer, "a supported game version must construct the launcher")
  renderer:dispose()
end

function T.card_faces_use_a_white_launcher_face_without_the_old_gradient()
  local drawn = drawnMenu({ catalogEntry("save-00000001", "PLAYER", 60) }, 640, 480)
  local rectangles = recordedRectangles(drawn.graphics)
  Assert.isTrue(hasRimColor(rectangles, { 1, 1, 1 }), "every card face must use the white launcher face")
  Assert.isFalse(
    hasRimColor(rectangles, { CARD_TONE.r / 255, CARD_TONE.g / 255, CARD_TONE.b / 255 }),
    "the retired selector tone must not remain on any launcher card"
  )
  for _, retired in ipairs({
    { 0.97, 0.96, 0.9 },
    { 0.89, 0.87, 0.77 },
    { 1, 0.87, 0.82 },
    { 0.94, 0.72, 0.66 },
  }) do
    Assert.isFalse(hasRimColor(rectangles, retired), "the old gradient face must not remain on any card")
  end
end

function T.renderer_needs_no_intro_manifest_once_the_launcher_owns_its_palette()
  local graphics = FakeGraphics.new()
  local renderer = MainMenuRenderer.new({
    text = recordingText({}),
    graphics = graphics,
    versionId = "soulsilver",
  })
  Assert.notNil(renderer, "launcher construction must not require the intro manifest")
  renderer:dispose()
end

function T.renderer_dispose_releases_its_text_exactly_once()
  local releases = 0
  local text = recordingText({})
  text.release = function()
    releases = releases + 1
  end
  local renderer = menuRenderer(text, FakeGraphics.new())
  renderer:dispose()
  renderer:dispose()
  Assert.equal(releases, 1, "the owned menu text must be released exactly once")
end

function T.body_focus_selects_the_entire_continue_frame()
  local drawn = drawnMenu({ catalogEntry("save-00000001", "PLAYER", 60) }, 640, 480)
  Assert.deepEqual(drawn.view.focus, { region = "saves", saveId = "save-00000001", lane = "body" })
  local rectangles = recordedRectangles(drawn.graphics)
  local card = assert(drawn.view.layout.saves.cards["save-00000001"])
  local rightEdge = {
    x = card.frame.x + card.frame.width - 8,
    y = card.frame.y + math.floor(card.frame.height / 2),
    width = 4,
    height = 4,
  }
  Assert.isTrue(
    hasRimColorOverlapping(rectangles, SELECTED_RIM, rightEdge),
    "body focus must carry the selected rim around the entire Continue frame, including its right edge"
  )
  Assert.isTrue(
    overflowInsetCoversParentSelection(rectangles, assert(card.overflow)),
    "the unfocused overflow control must disappear into the card face, covering the parent selection"
  )
end

-- Headless text doubles carry no fontDef, so the renderer falls back to the
-- canonical ROM line advance; profile-row bottoms below add that advance.
local PROFILE_LINE_HEIGHT = 16
-- Card chrome depth below the face at the renderer's resolve scale: 1px
-- border plus the 2px rim plus the 2px inner border. Profile ink must clear
-- it so the button edge never touches the text.
local BOTTOM_CHROME = 5

function T.continue_profile_rows_keep_bottom_padding_inside_the_card()
  local drawn = drawnMenu({ catalogEntry("save-00000001", "PLAYER", 60) }, 640, 480)
  local card = assert(drawn.view.layout.saves.cards["save-00000001"])
  local lastBottom = nil
  for _, call in ipairs(drawn.calls) do
    if call.text ~= "..." and call.text ~= "NEW GAME" and call.text ~= "BACK TO GAME" and call.text ~= "SELECTION" then
      local bottom = call.y + PROFILE_LINE_HEIGHT
      if lastBottom == nil or bottom > lastBottom then
        lastBottom = bottom
      end
    end
  end
  lastBottom = assert(lastBottom, "the Continue card must draw profile rows")
  Assert.isTrue(
    lastBottom <= card.frame.y + card.frame.height - BOTTOM_CHROME,
    "the Continue profile rows must keep bottom padding inside the card instead of touching the button edge"
  )
end

function T.continue_overflow_inlay_matches_the_card_face()
  local drawn = drawnMenu({ catalogEntry("save-00000001", "PLAYER", 60) }, 640, 480)
  local card = assert(drawn.view.layout.saves.cards["save-00000001"])
  local overflow = assert(card.overflow, "the Continue card needs its overflow inlay")
  -- Probe the right rim band: inside the outer border, vertically centered
  -- to dodge the rounded corners.
  local probe = {
    x = overflow.x + overflow.width - 3,
    y = overflow.y + overflow.height / 2 - 2,
    width = 2,
    height = 4,
  }
  local last = nil
  for _, record in ipairs(recordedRectangles(drawn.graphics)) do
    if overlaps(record, probe) then
      last = record
    end
  end
  last = assert(last, "the overflow inlay must paint its rim band")
  Assert.isTrue(
    nearColor(last.color, CARD_FACE),
    "the unfocused Continue overflow inlay must disappear into the card face"
  )
end

function T.saves_reach_new_game_horizontally_and_remember_the_focused_save()
  local controller = MainMenuController.new(globalActions(), saves({ "one", "two", "three" }))
  controller:focusSave("two", "body")
  controller:move("left")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "Left from any save body must reach New Game directly"
  )
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "two", lane = "body" },
    "Right from New Game must return to the remembered save"
  )
  controller:focusSave("one", "body")
  controller:move("left")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "Left from the first save body must also reach New Game"
  )
  controller:setCatalog(globalActions(), saves({ "three" }))
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "three", lane = "body" },
    "removing the remembered save must make Right choose the first remaining save"
  )
  controller:focusSave("three", "body")
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "Down from the final save must reach the global action"
  )
  controller:focusGlobal("new-game")
  controller:move("up")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "three", lane = "body" },
    "Up from New Game must wrap to the last save body"
  )
  controller:focusGlobal("new-game")
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "three", lane = "body" },
    "Down from New Game must wrap to the first save body"
  )
  local empty = MainMenuController.new(globalActions(), {})
  empty:move("right")
  Assert.deepEqual(
    empty:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "Right with zero saves must stay on New Game"
  )
end

function T.popup_and_confirmation_geometry_scales_with_the_menu_scale()
  local cases = {
    { width = 200, height = 150, scale = 1 },
    { width = 320, height = 240, scale = 1 },
    { width = 640, height = 480, scale = 2 },
    { width = 1280, height = 720, scale = 3 },
  }
  for _, case in ipairs(cases) do
    local focus = { region = "saves", saveId = "one", lane = "overflow" }
    local layout = MainMenuLayout.compute(
      globalActions(),
      saves({ "one" }),
      focus,
      case.width,
      case.height,
      0,
      { saveId = "one", focusedAction = "delete" },
      { saveId = "one", focusedAction = "cancel" },
      false
    )
    Assert.isNil(layout.uiScale, "logical layout carries no presentation scale")
    local popup = assert(layout.popup, "popup geometry is required")
    Assert.equal(popup.box.width, 144, "popup width is logical")
    Assert.equal(popup.box.height, 56, "popup height is logical")
    Assert.isTrue(popup.box.x >= 0 and popup.box.y >= 0, "popup must stay inside the viewport")
    Assert.isTrue(
      popup.box.x + popup.box.width <= case.width and popup.box.y + popup.box.height <= case.height,
      "popup must stay contained in the viewport"
    )
    local confirmation = assert(layout.confirmation, "confirmation geometry is required")
    Assert.equal(confirmation.cancel.height, 36, "confirmation cancel height is logical")
    Assert.equal(confirmation.delete.height, 36, "confirmation delete height is logical")
    Assert.isTrue(confirmation.box.x >= 0 and confirmation.box.y >= 0, "confirmation must stay inside the viewport")
    Assert.isTrue(
      confirmation.box.x + confirmation.box.width <= case.width
        and confirmation.box.y + confirmation.box.height <= case.height,
      "confirmation must stay contained in the viewport"
    )
    Assert.isTrue(confirmation.cancel.width > 0 and confirmation.cancel.height > 0, "cancel action must stay positive")
    Assert.isTrue(confirmation.delete.width > 0 and confirmation.delete.height > 0, "delete action must stay positive")
    Assert.isFalse(
      MainMenuLayout.contains(confirmation.cancel, confirmation.delete.x + 1, confirmation.delete.y + 1),
      "confirmation actions must stay disjoint"
    )
    if case.width == 200 then
      local popupLayout = MainMenuLayout.compute(
        globalActions(),
        saves({ "one" }),
        focus,
        case.width,
        case.height,
        0,
        { saveId = "one", focusedAction = "delete" },
        nil,
        false
      )
      local popupView = { popup = { saveId = "one" } }
      local smallPopup = assert(popupLayout.popup)
      local popupHit = MainMenuLayout.hitTest(
        popupLayout,
        popupView,
        smallPopup.actions.delete.x + smallPopup.actions.delete.width / 2,
        smallPopup.actions.delete.y + smallPopup.actions.delete.height / 2
      )
      Assert.equal(popupHit.region, "popup", "small-host popup actions remain pointer reachable")
      Assert.equal(popupHit.lane, "delete")
      local confirmationHit = MainMenuLayout.hitTest(
        layout,
        { confirmation = { saveId = "one" } },
        confirmation.delete.x + confirmation.delete.width / 2,
        confirmation.delete.y + confirmation.delete.height / 2
      )
      Assert.equal(confirmationHit.region, "confirmation", "small-host confirmation remains pointer reachable")
      Assert.equal(confirmationHit.lane, "delete")
    end
  end
end

function T.collection_edge_vertical_moves_reach_global_and_restore_remembered_lane()
  local controller = MainMenuController.new(globalActions(), saves({ "one", "two", "three" }))
  controller:focusSave("one", "body")
  controller:move("up")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "Up from the first save body must reach the global action"
  )
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "one", lane = "body" },
    "Right from global must restore the remembered first save body"
  )
  controller:focusSave("one", "overflow")
  controller:move("up")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "Up from the first save overflow must reach the global action"
  )
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "one", lane = "overflow" },
    "Right from global must restore the remembered overflow lane"
  )
  controller:focusSave("three", "body")
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "Down from the last save body must reach the global action"
  )
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "three", lane = "body" },
    "Right from global must restore the remembered last save body"
  )
  controller:focusSave("three", "overflow")
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "Down from the last save overflow must reach the global action"
  )
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "three", lane = "overflow" },
    "Right from global must restore the remembered last overflow lane"
  )
  controller:focusSave("two", "body")
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "three", lane = "body" },
    "interior Down must preserve the body lane"
  )
  controller:focusSave("two", "overflow")
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "three", lane = "overflow" },
    "interior Down must preserve the overflow lane"
  )
  local single = MainMenuController.new(globalActions(), saves({ "only" }))
  single:focusSave("only", "body")
  single:move("up")
  Assert.deepEqual(
    single:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "Up from the only save must reach the global action"
  )
  single:focusSave("only", "body")
  single:move("down")
  Assert.deepEqual(
    single:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "Down from the only save must reach the global action"
  )
  local empty = MainMenuController.new(globalActions(), {})
  empty:move("right")
  Assert.deepEqual(
    empty:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "Right with zero saves must stay on the global action"
  )
end

function T.global_right_falls_back_to_body_when_the_remembered_overflow_is_locked()
  local controller = MainMenuController.new(globalActions(), saves({ "one", "two" }))
  controller:focusSave("one", "overflow")
  controller:move("up")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "Up from the first save overflow must reach the global action"
  )
  local locked = saves({ "one", "two" })
  locked[1].canDelete = false
  controller:setCatalog(globalActions(), locked)
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "one", lane = "body" },
    "Right must fall back to the body when the remembered save lost its overflow"
  )
end

function T.delete_confirmation_responds_to_horizontal_arrows_only()
  local controller = MainMenuController.new(globalActions(), saves({ "one" }))
  controller:focusSave("one", "overflow")
  Assert.isTrue(controller:activate() == nil)
  Assert.isTrue(controller:activate() == nil)
  Assert.deepEqual(controller:snapshot().confirmation, { saveId = "one", focusedAction = "cancel" })
  controller:move("right")
  Assert.equal(controller:snapshot().confirmation.focusedAction, "delete")
  controller:move("up")
  Assert.equal(controller:snapshot().confirmation.focusedAction, "delete")
  controller:move("down")
  Assert.equal(controller:snapshot().confirmation.focusedAction, "delete")
  controller:move("left")
  Assert.equal(controller:snapshot().confirmation.focusedAction, "cancel")
  controller:move("down")
  Assert.equal(controller:snapshot().confirmation.focusedAction, "cancel")
  controller:move("up")
  Assert.equal(controller:snapshot().confirmation.focusedAction, "cancel")
end

function T.launcher_cards_use_white_faces_blue_inner_borders_and_roomy_content()
  local drawn = drawnMenu({ catalogEntry("save-00000001", "PLAYER", 60) }, 640, 480)
  local rectangles = recordedRectangles(drawn.graphics)
  Assert.isTrue(hasRimColor(rectangles, { 1, 1, 1 }), "save cards must use a white face")
  Assert.isTrue(
    hasRimColor(rectangles, { 162 / 255, 227 / 255, 219 / 255 }),
    "save cards must use the blue inner border"
  )
  local card = assert(drawn.view.layout.saves.cards["save-00000001"])
  local headingX
  for _, call in ipairs(drawn.calls) do
    if call.text == "CONTINUE" then
      headingX = call.x
    end
  end
  Assert.notNil(headingX, "the Continue card must draw its heading")
  assert(headingX)
  Assert.equal(headingX, card.frame.x + 10, "card content must sit 10 logical pixels inside the card")
end

function T.launcher_copy_uses_neutral_gray_text_shadow()
  local drawn = drawnMenu({ catalogEntry("save-00000001", "PLAYER", 60) }, 640, 480)
  local shadow
  for _, call in ipairs(drawn.calls) do
    if call.palette and call.palette.shadow then
      shadow = call.palette.shadow
      break
    end
  end
  Assert.notNil(shadow, "launcher copy must draw through the palette path with a shadow role")
  assert(shadow)
  Assert.equal(shadow.r, 140, "launcher text shadow must be neutral gray")
  Assert.equal(shadow.g, 140, "launcher text shadow must be neutral gray")
  Assert.equal(shadow.b, 140, "launcher text shadow must be neutral gray")
end

local function versionedBackgroundDraw(versionId)
  local graphics = FakeGraphics.new({ imageSizes = { { RETURN_ICON_SIZE, RETURN_ICON_SIZE } } })
  local calls = {}
  local renderer = MainMenuRenderer.new({
    text = recordingText(calls),
    graphics = graphics,
    versionId = versionId,
  })
  local menu = state({
    saveStore = {
      listMetadata = function()
        return {}
      end,
    },
    width = 640,
    height = 480,
  })
  local current = menu:view()
  renderer:draw(current, current.presentation)
  return recordedRectangles(graphics)
end

function T.launcher_background_follows_the_active_game_version()
  local heartgold = versionedBackgroundDraw("heartgold")
  Assert.isTrue(hasRimColor(heartgold, { 195 / 255, 130 / 255, 48 / 255 }), "heartgold must own its backdrop fill")
  local soulsilver = versionedBackgroundDraw("soulsilver")
  Assert.isTrue(hasRimColor(soulsilver, { 97 / 255, 97 / 255, 251 / 255 }), "soulsilver must own its backdrop fill")
end

function T.launcher_rejects_an_unknown_game_version()
  Assert.throws(function()
    MainMenuRenderer.new({
      text = recordingText({}),
      graphics = FakeGraphics.new(),
      versionId = "unknown",
    })
  end, "an unknown game version must fail launcher construction")
end

function T.global_vertical_wrap_selects_edge_save_bodies()
  local controller = MainMenuController.new(globalActions(), saves({ "one", "two", "three" }))
  controller:focusGlobal("new-game")
  controller:move("up")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "three", lane = "body" },
    "up from New Game must wrap to the last save body"
  )
  controller:focusGlobal("new-game")
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "one", lane = "body" },
    "down from New Game must wrap to the first save body"
  )
  controller:focusSave("one", "body")
  controller:move("up")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "up from the first save must return to New Game"
  )
  controller:focusSave("three", "body")
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "down from the last save must return to New Game"
  )
end

function T.global_wrap_lands_on_the_body_lane_from_overflow_memory()
  local controller = MainMenuController.new(globalActions(), saves({ "one", "two", "three" }))
  controller:focusSave("two", "overflow")
  controller:focusGlobal("new-game")
  controller:move("up")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "three", lane = "body" },
    "crossing from New Game to the saves must land on the body lane"
  )
  controller:focusGlobal("new-game")
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "one", lane = "body" },
    "crossing from New Game to the saves must land on the body lane"
  )
  controller:focusSave("one", "overflow")
  controller:move("up")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "up from the first save overflow must return to New Game"
  )
  controller:focusSave("three", "overflow")
  controller:move("down")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "down from the last save overflow must return to New Game"
  )
end

function T.global_wrap_with_zero_and_single_save_catalogs()
  local empty = MainMenuController.new(globalActions(), {})
  empty:move("up")
  Assert.deepEqual(
    empty:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "up with zero saves must stay on New Game"
  )
  empty:move("down")
  Assert.deepEqual(
    empty:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "down with zero saves must stay on New Game"
  )
  empty:move("left")
  Assert.deepEqual(empty:snapshot().focus, { region = "global", actionId = "new-game" })
  empty:move("right")
  Assert.deepEqual(empty:snapshot().focus, { region = "global", actionId = "new-game" })

  local single = MainMenuController.new(globalActions(), saves({ "only" }))
  single:focusGlobal("new-game")
  single:move("up")
  Assert.deepEqual(
    single:snapshot().focus,
    { region = "saves", saveId = "only", lane = "body" },
    "up from New Game with one save must select that save body"
  )
  single:focusGlobal("new-game")
  single:move("down")
  Assert.deepEqual(
    single:snapshot().focus,
    { region = "saves", saveId = "only", lane = "body" },
    "down from New Game with one save must select that save body"
  )
  single:focusSave("only", "body")
  single:move("up")
  Assert.deepEqual(
    single:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "up from the only save must return to New Game"
  )
  single:focusSave("only", "body")
  single:move("down")
  Assert.deepEqual(
    single:snapshot().focus,
    { region = "global", actionId = "new-game" },
    "down from the only save must return to New Game"
  )
end

function T.global_right_still_restores_the_remembered_save_after_wrap()
  local controller = MainMenuController.new(globalActions(), saves({ "one", "two", "three" }))
  controller:focusSave("two", "overflow")
  controller:focusGlobal("new-game")
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "two", lane = "overflow" },
    "right from New Game must restore the remembered save lane when still valid"
  )
  controller:focusGlobal("new-game")
  controller:setCatalog(globalActions(), saves({ "one", "three" }))
  controller:move("right")
  Assert.deepEqual(
    controller:snapshot().focus,
    { region = "saves", saveId = "one", lane = "body" },
    "right from New Game must fall back to the first save body when remembered is gone"
  )
  local locked = saves({ "one", "two" })
  locked[1].canDelete = false
  local overflowed = MainMenuController.new(globalActions(), saves({ "one", "two" }))
  overflowed:focusSave("one", "overflow")
  overflowed:setCatalog(globalActions(), locked)
  overflowed:focusGlobal("new-game")
  overflowed:move("right")
  Assert.deepEqual(
    overflowed:snapshot().focus,
    { region = "saves", saveId = "one", lane = "body" },
    "right must fall back to the save body when the remembered overflow lane is locked"
  )
end

local PROFILE_BLUE = { foreground = { r = 0, g = 113, b = 251 }, shadow = { r = 0, g = 81, b = 251 } }

-- Text double that records the active graphics scale with every palette draw
-- and measures with a deterministic width so alignment can be recomputed
-- from the same observable boundary the renderer must use.
local function scaledRecordingText(calls, graphics)
  return {
    textWidth = function(_, value)
      return #value * GLYPH_ADVANCE
    end,
    drawTextWithPalette = function(_, value, x, y, palette)
      -- Text draws at logical coordinates under one root placement: record
      -- the logical point as passed plus the active root scale behind it.
      local activeScale = 1
      for index = #graphics.transforms, 1, -1 do
        local transform = graphics.transforms[index]
        if transform[1] == "scale" then
          activeScale = transform[2]
          break
        end
      end
      calls[#calls + 1] = { text = value, x = x, y = y, scale = activeScale, palette = palette }
    end,
  }
end

local function scaledDrawnMenu(entries, width, height)
  local graphics = FakeGraphics.new({ imageSizes = { { RETURN_ICON_SIZE, RETURN_ICON_SIZE } } })
  local calls = {}
  local renderer =
    MainMenuRenderer.new({ text = scaledRecordingText(calls, graphics), graphics = graphics, versionId = "heartgold" })
  local menu = state({
    saveStore = {
      listMetadata = function()
        return entries
      end,
    },
    width = width,
    height = height,
    renderer = { draw = function() end, dispose = function() end },
  })
  local current = menu:view()
  renderer:draw(current, current.presentation)
  return { graphics = graphics, calls = calls, view = current }
end

function T.continue_body_focus_uses_rounded_selected_chrome_without_a_square_ring()
  local drawn = drawnMenu({ catalogEntry("save-00000001", "PLAYER", 60) }, 640, 480)
  Assert.deepEqual(drawn.view.focus, { region = "saves", saveId = "save-00000001", lane = "body" })
  local card = assert(drawn.view.layout.saves.cards["save-00000001"])
  local frame = assert(card.frame)
  local rectangles = recordedRectangles(drawn.graphics)
  local roundedSelected = false
  for _, record in ipairs(rectangles) do
    if nearColor(record.color, SELECTED_RIM) and overlaps(record, frame) then
      if record.rx ~= nil and record.rx > 0 then
        roundedSelected = true
      else
        error("the Continue body must not paint a square manual focus ring", 0)
      end
    end
  end
  Assert.isTrue(roundedSelected, "body focus must select the Continue card through rounded button chrome")
  Assert.isTrue(
    overflowInsetCoversParentSelection(rectangles, assert(card.overflow)),
    "the unfocused overflow control must disappear into the card face, covering the parent selection"
  )
end

function T.continue_text_scales_exactly_with_the_menu_scale()
  local cases = {
    { width = 320, height = 240, scale = 1.25 },
    { width = 640, height = 480, scale = 2.5 },
    { width = 1280, height = 720, scale = 3 },
  }
  for _, case in ipairs(cases) do
    local drawn = scaledDrawnMenu({ catalogEntry("save-00000001", "PLAYER", 60) }, case.width, case.height)
    local placement = assert(drawn.view.presentation.panes[1].placement, "the menu plan carries its placement")
    Assert.near(placement.scale, case.scale, 1e-9, "viewport must select menu scale " .. case.scale)
    Assert.isTrue(#drawn.calls > 0, "the menu must draw copy at scale " .. case.scale)
    for _, call in ipairs(drawn.calls) do
      Assert.near(call.scale, case.scale, 1e-9, "menu text must track the menu scale: " .. call.text)
    end
  end
end

function T.continue_card_shows_cased_profile_rows_in_retail_blue()
  local drawn = scaledDrawnMenu({ catalogEntry("save-00000001", "Goldie", 4980) }, 640, 480)
  Assert.equal(drawn.view.saves[1].playTimeLabel, "1:23")
  local card = assert(drawn.view.layout.saves.cards["save-00000001"])
  local body = assert(card.body)
  local positions = {}
  for _, call in ipairs(drawn.calls) do
    if call.text == "GOLDIE" then
      error("the Continue card must preserve the stored player-name casing", 0)
    end
    positions[call.text] = positions[call.text] or {}
    positions[call.text][#positions[call.text] + 1] = call
  end
  local wanted = { "PLAYER", "Goldie", "TIME", "1:23", "BADGES", "0" }
  local order = {}
  for index, call in ipairs(drawn.calls) do
    for _, text in ipairs(wanted) do
      if call.text == text and order[text] == nil then
        order[text] = index
      end
    end
  end
  for _, text in ipairs(wanted) do
    Assert.notNil(order[text], "the Continue card must draw " .. text)
  end
  for index = 2, #wanted do
    Assert.isTrue(order[wanted[index - 1]] < order[wanted[index]], "profile rows must read PLAYER/TIME/BADGES in order")
  end
  local blockWidth = 0.62 * body.width
  local blockLeft = body.x + (body.width - blockWidth) / 2
  local blockRight = blockLeft + blockWidth
  local previousY = nil
  for row = 1, 3 do
    local label = assert(positions[wanted[(row - 1) * 2 + 1]][1], "profile label is required")
    local value = assert(positions[wanted[(row - 1) * 2 + 2]][1], "profile value is required")
    Assert.notNil(label.palette, "profile copy must draw through the palette path")
    Assert.equal(label.palette.foreground.r, PROFILE_BLUE.foreground.r, "profile copy uses retail blue")
    Assert.equal(label.palette.foreground.g, PROFILE_BLUE.foreground.g, "profile copy uses retail blue")
    Assert.equal(label.palette.foreground.b, PROFILE_BLUE.foreground.b, "profile copy uses retail blue")
    Assert.equal(label.palette.shadow.r, PROFILE_BLUE.shadow.r, "profile copy uses the dark blue shadow")
    Assert.equal(label.palette.shadow.g, PROFILE_BLUE.shadow.g, "profile copy uses the dark blue shadow")
    Assert.equal(label.palette.shadow.b, PROFILE_BLUE.shadow.b, "profile copy uses the dark blue shadow")
    Assert.equal(value.palette.foreground.r, PROFILE_BLUE.foreground.r, "profile values use retail blue")
    Assert.equal(value.palette.foreground.g, PROFILE_BLUE.foreground.g, "profile values use retail blue")
    Assert.equal(value.palette.foreground.b, PROFILE_BLUE.foreground.b, "profile values use retail blue")
    Assert.near(label.x, blockLeft, 0.51, "profile labels share the centered block left edge")
    Assert.near(
      value.x + #wanted[(row - 1) * 2 + 2] * GLYPH_ADVANCE,
      blockRight,
      0.51,
      "profile values share the centered block right edge"
    )
    Assert.equal(label.y, value.y, "each profile label shares its value baseline")
    Assert.isTrue(label.y >= body.y and value.y >= body.y, "profile rows must stay inside the Continue body")
    Assert.isTrue(
      label.x >= body.x and value.x + #wanted[(row - 1) * 2 + 2] * GLYPH_ADVANCE <= body.x + body.width,
      "profile rows must stay inside the Continue body"
    )
    if previousY ~= nil then
      Assert.isTrue(label.y > previousY, "profile rows must run top to bottom")
    end
    previousY = label.y
  end
end

function T.continue_card_shows_the_durable_badge_count()
  local entry = catalogEntry("save-00000001", "Goldie", 4980)
  entry.playerData.profile.badges = { zephyr = true, hive = true, storm = true }
  local drawn = scaledDrawnMenu({ entry }, 640, 480)
  Assert.equal(drawn.view.saves[1].badgeCount, 3)
  local seen = false
  for _, call in ipairs(drawn.calls) do
    if call.text == "3" then
      seen = true
    end
  end
  Assert.isTrue(seen, "the Continue card must draw the durable badge count")
end

function T.unavailable_saves_show_error_summary_without_profile_rows()
  local drawn = scaledDrawnMenu({
    {
      saveId = "save-00000001",
      versionId = "heartgold",
      error = "save could not be loaded",
    },
  }, 640, 480)
  Assert.isFalse(drawn.view.saves[1].canContinue, "the fixture must exercise the unavailable save path")
  local seenError = false
  for _, call in ipairs(drawn.calls) do
    Assert.isNil(
      ({ PLAYER = true, TIME = true, BADGES = true })[call.text],
      "unavailable saves must not fabricate profile rows: " .. call.text
    )
    if call.text == "SAVE COULD NOT BE LOADED" then
      seenError = true
    end
  end
  Assert.isTrue(seenError, "unavailable saves keep their error summary")
end

function T.overflow_focus_keeps_the_parent_card_neutral()
  local graphics = FakeGraphics.new({ imageSizes = { { RETURN_ICON_SIZE, RETURN_ICON_SIZE } } })
  local calls = {}
  local renderer = menuRenderer(recordingText(calls), graphics)
  local menu = state({
    saveStore = {
      listMetadata = function()
        return { catalogEntry("save-00000001", "Goldie", 4980) }
      end,
    },
    width = 640,
    height = 480,
    renderer = { draw = function() end, dispose = function() end },
  })
  menu:keypressed("right")
  local current = menu:view()
  Assert.deepEqual(current.focus, { region = "saves", saveId = "save-00000001", lane = "overflow" })
  renderer:draw(current, current.presentation)
  local rectangles = recordedRectangles(graphics)
  local card = assert(current.layout.saves.cards["save-00000001"])
  Assert.isFalse(
    hasRimColorOverlapping(rectangles, SELECTED_RIM, card.body),
    "overflow focus must return the Continue body to its neutral rim"
  )
  Assert.isTrue(
    hasRimColorOverlapping(rectangles, SELECTED_RIM, assert(card.overflow)),
    "overflow focus must select the overflow control itself"
  )
  local seenPlayer, seenBadges = false, false
  for _, call in ipairs(calls) do
    if call.text == "Goldie" then
      seenPlayer = true
    end
    if call.text == "BADGES" then
      seenBadges = true
    end
  end
  Assert.isTrue(seenPlayer, "overflow focus must keep the cased profile rows visible")
  Assert.isTrue(seenBadges, "overflow focus must keep every profile row visible")
end

function T.profile_rows_stay_inside_the_continue_body_at_supported_scales()
  local cases = {
    { width = 320, height = 240, scale = 1.25 },
    { width = 1280, height = 720, scale = 3 },
  }
  local wanted = { "PLAYER", "Goldie", "TIME", "1:23", "BADGES", "0" }
  for _, case in ipairs(cases) do
    local drawn = scaledDrawnMenu({ catalogEntry("save-00000001", "Goldie", 4980) }, case.width, case.height)
    local placement = assert(drawn.view.presentation.panes[1].placement, "the menu plan carries its placement")
    Assert.near(placement.scale, case.scale, 1e-9, "viewport must select menu scale " .. case.scale)
    local body = assert(drawn.view.layout.saves.cards["save-00000001"].body)
    local overflow = assert(drawn.view.layout.saves.cards["save-00000001"].overflow)
    local previousY = nil
    for _, text in ipairs(wanted) do
      local found = nil
      for _, call in ipairs(drawn.calls) do
        if call.text == text then
          found = call
          break
        end
      end
      Assert.notNil(found, "the Continue card must draw " .. text .. " at scale " .. case.scale)
      assert(found)
      local right = found.x + #text * GLYPH_ADVANCE
      Assert.isTrue(found.x >= body.x, "profile copy must stay inside the Continue body: " .. text)
      Assert.isTrue(right <= body.x + body.width, "profile copy must stay inside the Continue body: " .. text)
      Assert.isTrue(found.y >= body.y, "profile rows must stay inside the Continue body: " .. text)
      Assert.isTrue(found.y <= body.y + body.height, "profile rows must stay inside the Continue body: " .. text)
      Assert.isTrue(
        right <= overflow.x or found.x >= overflow.x + overflow.width,
        "profile rows must stay horizontally clear of the overflow control: " .. text
      )
      if previousY ~= nil then
        Assert.isTrue(found.y >= previousY, "profile rows must run top to bottom at scale " .. case.scale)
      end
      previousY = found.y
    end
  end
end

function T.layout_result_carries_no_presentation_scale()
  local layout = MainMenuLayout.compute(
    globalActions(),
    saves({ "one" }),
    { region = "saves", saveId = "one", lane = "body" },
    640,
    480,
    0,
    nil,
    nil,
    false
  )
  Assert.isNil(layout.uiScale, "logical layout must not carry a presentation scale")
end

function T.state_view_publishes_a_presentation_plan()
  local menu = state({ width = 640, height = 480 })
  local published = menu:view()
  local plan =
    assert(published.presentation, "Main Menu must publish its presentation plan beside its semantic snapshot")
  Assert.isTrue(type(plan.panes) == "table" and #plan.panes >= 1, "the menu plan must carry its content panes")
  Assert.isTrue(
    type(plan.render) == "function" and type(plan.mapInput) == "function",
    "the menu plan must carry its matched render and input callbacks"
  )
end

function T.hit_test_resolves_confirmation_modal_precedence()
  local menu = state({
    saveStore = {
      listMetadata = function()
        return {
          {
            saveId = "save-00000001",
            versionId = "heartgold",
            playerData = { profile = { name = "PLAYER" } },
            playTimeSeconds = 60,
          },
        }
      end,
    },
    width = 640,
    height = 480,
  })
  menu:keypressed("right")
  menu:keypressed("return")
  Assert.notNil(menu:view().popup, "overflow activation must open the save popup")
  menu:keypressed("down")
  menu:keypressed("return")
  Assert.notNil(menu:view().confirmation, "popup activation must open the delete confirmation")
  local published = menu:view()
  local deleteRect = assert(published.layout.confirmation).delete
  local placement = assert(published.presentation.panes[1].placement, "the menu plan carries its placement")
  local hostX, hostY =
    LayoutGeometry.logicalToHost(placement, deleteRect.x + deleteRect.width / 2, deleteRect.y + deleteRect.height / 2)
  local hit = menu:hitTest(hostX, hostY)
  Assert.equal(hit.region, "confirmation", "the confirmation delete control must win hit precedence")
  Assert.equal(hit.saveId, "save-00000001", "the confirmation hit must name its owning save")
end

function T.pointer_transition_during_dispatch_does_not_resolve_after_dispose()
  -- Production replaces (and disposes) the menu synchronously inside
  -- onResult via Game:setState; the in-flight pointer dispatch must stop
  -- instead of resolving again against the released session.
  local results = {}
  local menu = nil
  menu = state({
    saveStore = {
      listMetadata = function()
        return {}
      end,
    },
    onResult = function(result)
      results[#results + 1] = result
      assert(menu ~= nil, "menu must exist when the result fires")
      menu:dispose()
    end,
  })
  local published = menu:view()
  local action = assert(published.layout.global.actions["new-game"], "New Game needs hit geometry")
  pressAt(menu, action.x + action.width / 2, action.y + action.height / 2)
  Assert.deepEqual(results, { { kind = "new_game" } })
  menu:mousepressed(1, 1, 1)
  menu:mousereleased(1, 1, 1)
  menu:keypressed("return")
end

function T.accepted_menu_gestures_emit_one_borrowed_cue_and_passive_inputs_stay_silent()
  local cues = 0
  local results = {}
  local menu = state({
    saveStore = {
      listMetadata = function()
        return {
          catalogEntry("save-00000001", "Goldie", 60),
          catalogEntry("save-00000002", "Silver", 120),
        }
      end,
    },
    audio = {
      playMenuCue = function()
        cues = cues + 1
      end,
    },
    onResult = function(result)
      results[#results + 1] = result
    end,
  })

  menu:keypressed("down")
  Assert.equal(cues, 1, "keyboard focus movement emits one cue")
  menu:gamepadpressed(nil, "dpup")
  Assert.equal(cues, 2, "gamepad focus movement emits the same semantic cue")
  menu:wheelmoved(0, -1)
  Assert.equal(cues, 3, "one wheel step emits one focus cue")

  menu:keypressed("left")
  Assert.equal(cues, 4, "moving focus onto New Game emits one cue")
  menu:keypressed("return")
  Assert.equal(cues, 5, "accepted keyboard activation emits one cue")
  Assert.deepEqual(results, { { kind = "new_game" } }, "cue emission leaves menu actions intact")

  local action = assert(menu:view().layout.global.actions["new-game"])
  pressAt(menu, action.x + action.width / 2, action.y + action.height / 2)
  Assert.equal(cues, 6, "pointer focus plus activation is one gesture and one cue")
  local current = menu:view()
  local placement = assert(current.presentation.panes[1].placement)
  local touchX, touchY =
    LayoutGeometry.logicalToHost(placement, action.x + action.width / 2, action.y + action.height / 2)
  menu:touchpressed("finger", touchX, touchY)
  menu:touchreleased("finger", touchX, touchY)
  Assert.equal(cues, 7, "touch focus plus activation emits one cue, without a release duplicate")
  menu:mousemoved(1, 1, 0, 0, false)
  menu:mousereleased(1, 1, 1)
  Assert.equal(cues, 7, "pointer movement and release alone are silent")

  menu:keypressed("down")
  Assert.equal(cues, 8, "moving back to a save card emits one focus cue")
  menu:keypressed("right")
  Assert.equal(cues, 9, "moving onto the overflow action emits one focus cue")
  menu:keypressed("return")
  Assert.notNil(menu:view().popup, "the accepted overflow action opens its popup")
  Assert.equal(cues, 10, "opening the menu popup emits one activation cue")
  menu:keypressed("escape")
  Assert.isNil(menu:view().popup, "Back closes the popup")
  Assert.equal(cues, 11, "accepted Back emits one semantic cue")
  menu:keypressed("x")
  Assert.equal(cues, 11, "an unsupported/no-op key is silent")
end

function T.continue_edit_delete_and_disabled_menu_gestures_cue_only_when_accepted()
  local cues, results = 0, {}
  local audio = {
    playMenuCue = function()
      cues = cues + 1
    end,
  }
  local entries = {
    catalogEntry("save-00000001", "Goldie", 60),
    catalogEntry("save-00000002", "Silver", 120),
  }
  local function newMenu()
    return state({
      saveStore = {
        listMetadata = function()
          return entries
        end,
      },
      audio = audio,
      onResult = function(result)
        results[#results + 1] = result
      end,
    })
  end
  local menu = newMenu()

  local card = assert(menu:view().layout.saves.cards["save-00000001"])
  pressAt(menu, card.body.x + card.body.width / 2, card.body.y + card.body.height / 2)
  Assert.equal(cues, 1, "clicking a Continue card emits one cue")
  local published = menu:view()
  local placement = assert(published.presentation.panes[1].placement)
  local touchX, touchY =
    LayoutGeometry.logicalToHost(placement, card.body.x + card.body.width / 2, card.body.y + card.body.height / 2)
  menu:touchpressed("continue", touchX, touchY)
  menu:touchreleased("continue", touchX, touchY)
  Assert.equal(cues, 2, "touching a Continue card emits one cue without a release duplicate")
  Assert.deepEqual(results, {
    { kind = "continue", saveId = "save-00000001" },
    { kind = "continue", saveId = "save-00000001" },
  })
  menu:dispose()

  cues, results = 0, {}
  menu = newMenu()
  card = assert(menu:view().layout.saves.cards["save-00000001"])
  local overflow = assert(card.overflow)
  pressAt(menu, overflow.x + overflow.width / 2, overflow.y + overflow.height / 2)
  Assert.equal(cues, 1, "opening a save's pointer menu emits one cue")
  local edit = assert(menu:view().layout.popup.actions.edit)
  pressAt(menu, edit.x + edit.width / 2, edit.y + edit.height / 2)
  Assert.equal(cues, 2, "choosing Edit emits one cue")
  Assert.deepEqual(results, { { kind = "edit", saveId = "save-00000001" } })
  menu:dispose()

  cues, results = 0, {}
  menu = newMenu()
  menu:keypressed("right")
  menu:keypressed("return")
  Assert.equal(cues, 2, "keyboard focus and popup activation each emit one cue")
  menu:keypressed("down")
  Assert.equal(cues, 3, "choosing Delete in the popup emits one cue")
  menu:keypressed("return")
  Assert.equal(cues, 4, "opening the delete confirmation emits one cue")
  Assert.notNil(menu:view().confirmation)
  menu:keypressed("escape")
  Assert.equal(cues, 5, "canceling confirmation emits one Back cue")
  menu:keypressed("escape")
  Assert.equal(cues, 6, "canceling the popup emits one Back cue")
  Assert.deepEqual(results, {}, "canceling does not delete or route a save")
  menu:dispose()

  cues, results = 0, {}
  menu = state({
    saveStore = {
      listMetadata = function()
        return { catalogEntry("broken", "", 0) }
      end,
    },
    audio = audio,
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  card = assert(menu:view().layout.saves.cards.broken)
  pressAt(menu, card.body.x + card.body.width / 2, card.body.y + card.body.height / 2)
  Assert.equal(cues, 0, "a disabled Continue action is silent")
  Assert.deepEqual(results, {}, "a disabled Continue action does not route")
  menu:dispose()
end

function T.unchanged_and_disabled_menu_gestures_stay_silent_while_accepted_ones_cue_once()
  local cues = 0
  local results = {}
  local menu = state({
    saveStore = {
      listMetadata = function()
        return {
          catalogEntry("save-00000001", "Goldie", 60),
          catalogEntry("save-00000002", "Silver", 120),
        }
      end,
    },
    audio = {
      playMenuCue = function(kind)
        Assert.equal(kind, "select", "menu navigation uses the selection effect")
        cues = cues + 1
      end,
    },
    onResult = function(result)
      results[#results + 1] = result
    end,
  })

  menu:wheelmoved(0, 0)
  Assert.equal(cues, 0, "zero wheel movement is silent")
  menu:keypressed("down")
  Assert.equal(cues, 1, "keyboard focus movement emits one cue")
  menu:keypressed("down")
  Assert.equal(cues, 2, "wrapping onto New Game emits one cue")
  menu:keypressed("left")
  Assert.equal(cues, 3, "moving from New Game to Back emits one cue")
  menu:keypressed("left")
  Assert.equal(cues, 3, "navigation that keeps Back focused is silent")
  menu:keypressed("x")
  Assert.equal(cues, 3, "a no-op key on Back is silent")
  menu:keypressed("right")
  Assert.equal(cues, 4, "returning to New Game emits one cue")
  menu:keypressed("right")
  Assert.equal(cues, 5, "moving from New Game to the remembered save emits one cue")

  -- The pointer batch both focuses and activates one save card, so the
  -- whole click still carries a single selection effect.
  local card = assert(menu:view().layout.saves.cards["save-00000002"])
  pressAt(menu, card.body.x + card.body.width / 2, card.body.y + card.body.height / 2)
  Assert.equal(cues, 6, "a focus-then-activate pointer click emits one cue")
  Assert.deepEqual(results, { { kind = "continue", saveId = "save-00000002" } })
  menu:mousemoved(1, 1, 0, 0, false)
  menu:mousereleased(1, 1, 1)
  Assert.equal(cues, 6, "pointer movement and release alone are silent")
  menu:dispose()

  local disabledCues = 0
  local disabledResults = {}
  local disabled = state({
    saveStore = {
      listMetadata = function()
        return { catalogEntry("broken", "", 0) }
      end,
    },
    audio = {
      playMenuCue = function()
        disabledCues = disabledCues + 1
      end,
    },
    onResult = function(result)
      disabledResults[#disabledResults + 1] = result
    end,
  })
  local broken = assert(disabled:view().layout.saves.cards.broken)
  pressAt(disabled, broken.body.x + broken.body.width / 2, broken.body.y + broken.body.height / 2)
  Assert.equal(disabledCues, 0, "a disabled Continue action is silent")
  Assert.deepEqual(disabledResults, {}, "a disabled Continue action does not route")
  disabled:dispose()
end

function T.menu_cue_scope_recovers_after_synchronous_callback_and_audio_failures()
  -- A result callback that disposes the menu still leaves one cue behind
  -- and later inputs stay inert on the disposed instance.
  local disposeCues = 0
  local disposeResults = {}
  local disposing = nil
  disposing = state({
    saveStore = {
      listMetadata = function()
        return {}
      end,
    },
    audio = {
      playMenuCue = function()
        disposeCues = disposeCues + 1
      end,
    },
    onResult = function(result)
      disposeResults[#disposeResults + 1] = result
      assert(disposing ~= nil, "menu must exist when the result fires")
      disposing:dispose()
    end,
  })
  disposing:keypressed("return")
  Assert.equal(disposeCues, 1, "activation cues once before disposal")
  Assert.deepEqual(disposeResults, { { kind = "new_game" } })
  Assert.equal(disposing._cueBatchDepth, 0, "disposal keeps the cue scope balanced")
  Assert.equal(disposing._cueBatchEmitted, false, "disposal clears the cue latch")
  disposing:keypressed("return")
  Assert.equal(disposeCues, 1, "a disposed menu never cues again")
  Assert.equal(#disposeResults, 1, "a disposed menu sends no second result")

  -- A throwing result callback propagates while the cue scope is restored,
  -- so a still-live menu cues normally on the next input.
  local resultCues = 0
  local resultResults = {}
  local throwing = state({
    saveStore = {
      listMetadata = function()
        return {}
      end,
    },
    audio = {
      playMenuCue = function()
        resultCues = resultCues + 1
      end,
    },
    onResult = function()
      error("result failed")
    end,
  })
  local ok, err = pcall(function()
    throwing:keypressed("return")
  end)
  Assert.isFalse(ok, "a throwing result callback propagates")
  Assert.isTrue(
    string.find(tostring(err), "result failed", 1, true) ~= nil,
    "the original callback failure reaches the caller"
  )
  Assert.equal(resultCues, 1, "activation cues once before the callback throws")
  Assert.equal(throwing._cueBatchDepth, 0, "a throwing callback restores the cue depth")
  Assert.equal(throwing._cueBatchEmitted, false, "a throwing callback clears the cue latch")
  throwing.onResult = function(result)
    resultResults[#resultResults + 1] = result
  end
  throwing:keypressed("return")
  Assert.equal(resultCues, 2, "a recovered menu cues again on new input")
  Assert.deepEqual(resultResults, { { kind = "new_game" } })
  throwing:dispose()

  -- A throwing borrowed cue keeps its failure visible without poisoning the
  -- next input; the accepted focus movement itself is retained.
  local audioCues = 0
  local audioMenu = state({
    saveStore = {
      listMetadata = function()
        return {
          catalogEntry("save-00000001", "Goldie", 60),
          catalogEntry("save-00000002", "Silver", 120),
        }
      end,
    },
    audio = {
      playMenuCue = function()
        audioCues = audioCues + 1
        error("speaker failed")
      end,
    },
    onResult = function()
      error("audio failure must not route a result")
    end,
  })
  local audioOk, audioErr = pcall(function()
    audioMenu:keypressed("down")
  end)
  Assert.isFalse(audioOk, "a throwing cue callback propagates")
  Assert.isTrue(
    string.find(tostring(audioErr), "speaker failed", 1, true) ~= nil,
    "the original cue failure reaches the caller"
  )
  Assert.equal(audioCues, 1, "the failed cue attempted exactly once")
  Assert.equal(audioMenu._cueBatchDepth, 0, "a throwing cue restores the cue depth")
  Assert.equal(audioMenu._cueBatchEmitted, false, "a throwing cue clears the cue latch")
  audioMenu.audio = {
    playMenuCue = function()
      audioCues = audioCues + 1
    end,
  }
  audioMenu.onResult = function() end
  audioMenu:keypressed("down")
  Assert.equal(audioCues, 2, "a recovered menu cues again on new input")
  audioMenu:dispose()

  -- A nested input from inside a result callback shares the outer cue
  -- budget, while the following independent input cues normally.
  local nestedCues = 0
  local nestedResults = {}
  local nested = nil
  nested = state({
    saveStore = {
      listMetadata = function()
        return {
          catalogEntry("save-00000001", "Goldie", 60),
          catalogEntry("save-00000002", "Silver", 120),
        }
      end,
    },
    audio = {
      playMenuCue = function()
        nestedCues = nestedCues + 1
      end,
    },
    onResult = function(result)
      nestedResults[#nestedResults + 1] = result
      if #nestedResults == 1 then
        assert(nested ~= nil, "menu must exist when the result fires")
        nested:keypressed("down")
      end
    end,
  })
  nested:keypressed("return")
  Assert.equal(nestedCues, 1, "nested input shares the outer cue budget")
  Assert.deepEqual(nestedResults, { { kind = "continue", saveId = "save-00000001" } })
  Assert.equal(nested._cueBatchDepth, 0, "nested input keeps the cue scope balanced")
  nested:keypressed("down")
  Assert.equal(nestedCues, 2, "the next independent input cues normally")
  nested:dispose()
end

function T.successive_accepted_inputs_cue_again_and_dispose_releases_borrowed_audio()
  local cues = 0
  local results = {}
  local menu = state({
    saveStore = {
      listMetadata = function()
        return {}
      end,
    },
    audio = {
      playMenuCue = function()
        cues = cues + 1
      end,
    },
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  menu:keypressed("return")
  Assert.equal(cues, 1, "an accepted activation cues once")
  Assert.equal(menu._cueBatchDepth, 0, "a successful input leaves a clean cue scope")
  menu:keypressed("return")
  Assert.equal(cues, 2, "the next accepted input cues again once the outer scope cleared")
  Assert.deepEqual(results, { { kind = "new_game" }, { kind = "new_game" } })
  menu:dispose()
  Assert.isNil(menu.audio, "disposal releases the borrowed cue callback")
  menu:keypressed("return")
  Assert.equal(cues, 2, "a disposed menu never cues again")
  Assert.equal(#results, 2, "a disposed menu sends no further result")
end

function T.return_action_is_a_square_footer_button_left_of_new_game()
  local cases = {
    { width = 320, height = 180 },
    { width = 256, height = 192 },
    { width = 640, height = 480 },
    { width = 1024, height = 320 },
    { width = 320, height = 640 },
  }
  for _, case in ipairs(cases) do
    local layout = MainMenuLayout.compute(
      twoGlobalActions(),
      {},
      { region = "global", actionId = "new-game" },
      case.width,
      case.height,
      0,
      nil,
      nil,
      false
    )
    local newGame = assert(layout.global.actions["new-game"])
    local back = assert(layout.global.actions["game-selection"])
    local label = case.width .. "x" .. case.height
    Assert.equal(newGame.y, back.y, "footer actions share a row at " .. label)
    Assert.equal(newGame.height, back.height, "footer actions share a height at " .. label)
    Assert.equal(back.width, back.height, "Return is a square at " .. label)
    Assert.isTrue(back.x + back.width <= newGame.x, "Return sits left of New Game at " .. label)
    Assert.isTrue(newGame.width > back.width, "New Game consumes the remaining row at " .. label)
    Assert.isTrue(
      layout.saves.viewport.y + layout.saves.viewport.height <= math.min(newGame.y, back.y),
      "the save viewport stays above both footer buttons at " .. label
    )
  end

  local single = MainMenuLayout.compute(
    globalActions(),
    {},
    { region = "global", actionId = "new-game" },
    320,
    180,
    0,
    nil,
    nil,
    false
  )
  local only = assert(single.global.actions["new-game"])
  Assert.isNil(single.global.actions["game-selection"])
  Assert.isTrue(only.width > only.height, "a lone New Game keeps the full footer row")
end

local function expectAction(controller, actionId, message)
  Assert.equal(controller:snapshot().focus.actionId, actionId, message)
end

local function expectReturnIsLeaf(controller)
  for _, direction in ipairs({ "left", "up", "down" }) do
    controller:move(direction)
    expectAction(controller, "game-selection", "Return must not move on " .. direction)
  end
end

function T.return_action_has_an_exact_directional_graph_without_saves()
  local empty = MainMenuController.new(twoGlobalActions(), {})
  empty:move("right")
  expectAction(empty, "new-game", "Right with no saves must stay on New Game")
  empty:move("left")
  expectAction(empty, "game-selection", "Left from New Game must enter Return with no saves")
  expectReturnIsLeaf(empty)
  empty:move("right")
  expectAction(empty, "new-game", "Right exits Return")
end

function T.return_action_has_an_exact_directional_graph_with_saves()
  for _, ids in ipairs({ { "one" }, { "one", "two", "three" } }) do
    local controller = MainMenuController.new(twoGlobalActions(), saves(ids))
    controller:focusGlobal("new-game")
    controller:move("left")
    expectAction(controller, "game-selection", "Left from New Game must enter Return")
    expectReturnIsLeaf(controller)
    controller:move("right")
    expectAction(controller, "new-game", "Right exits Return")
    controller:move("right")
    Assert.equal(controller:snapshot().focus.saveId, ids[1], "Right from New Game must restore the remembered save")
    for _, id in ipairs(ids) do
      for _, lane in ipairs({ "body", "overflow" }) do
        controller:focusSave(id, lane)
        for _, direction in ipairs({ "up", "down", "left", "right" }) do
          controller:move(direction)
          local focus = controller:snapshot().focus
          Assert.isFalse(
            focus.region == "global" and focus.actionId == "game-selection",
            "no save lane may lead directly to Return: " .. id .. "/" .. lane .. " " .. direction
          )
          controller:focusSave(id, lane)
        end
      end
    end
  end
end

local function datedEntry(saveId, name, modifiedAt, versionId)
  local entry = catalogEntry(saveId, name, 60)
  entry.versionId = versionId or "heartgold"
  entry.modifiedAt = modifiedAt
  return entry
end

function T.saves_are_ordered_by_modification_time_with_a_stable_undated_tail()
  local entries = {
    datedEntry("save-00000010", "TENTH", 50),
    datedEntry("save-00000009", "NINTH", math.huge),
    datedEntry("save-00000008", "EIGHTH", nil),
    datedEntry("save-00000007", "SEVENTH", 100),
    datedEntry("save-00000006", "SIXTH", 200),
    datedEntry("save-00000005", "FIFTH", 0 / 0),
    datedEntry("save-00000004", "FOURTH", 100),
    datedEntry("save-00000003", "THIRD", -5),
    datedEntry("save-00000002", "SECOND", 99999, "soulsilver"),
    datedEntry("save-00000001", "FIRST", 100),
    { versionId = "heartgold", playTimeSeconds = 0, error = Errors.new("GAME_SAVE_SCHEMA_UNSUPPORTED", "unreadable") },
  }
  local function delete(_, saveId)
    for index, entry in ipairs(entries) do
      if entry.saveId == saveId then
        table.remove(entries, index)
        break
      end
    end
    return true
  end
  local menu = state({
    saveStore = {
      listMetadata = function()
        return entries
      end,
      delete = delete,
    },
  })
  local current = menu:view()
  local ids = {}
  for _, item in ipairs(current.saves) do
    ids[#ids + 1] = item.saveId or item.id
  end
  Assert.deepEqual(ids, {
    "save-00000006",
    "save-00000007",
    "save-00000004",
    "save-00000001",
    "save-00000010",
    "save-00000003",
    "save-00000009",
    "save-00000008",
    "save-00000005",
    "unavailable-save-11",
  }, "dated saves descend, ties keep catalog order, undated and recovery cards stay last")
  Assert.equal(current.focusedId, "save-00000006", "the newest saved card starts focused")
  Assert.equal(#entries, 11, "catalog input must not be truncated")
  Assert.equal(entries[1].saveId, "save-00000010", "catalog input order must not be rearranged in place")
  Assert.equal(entries[5].modifiedAt, 200, "catalog timestamps must not be rewritten")

  menu.controller:focusSave("save-00000004", "body")
  entries[7].modifiedAt = 1000
  menu:refresh()
  local refreshed = menu:view()
  Assert.equal(refreshed.saves[1].saveId, "save-00000004", "a refresh must reorder to the new last-saved card")
  Assert.deepEqual(
    refreshed.focus,
    { region = "saves", saveId = "save-00000004", lane = "body" },
    "semantic focus survives reordering"
  )

  menu:keypressed("right")
  menu:keypressed("return")
  menu:keypressed("down")
  menu:keypressed("return")
  menu:keypressed("right")
  menu:keypressed("return")
  local afterDelete = menu:view()
  Assert.isNil(afterDelete.layout.saves.cards["save-00000004"], "the focused card must be removed once")
  Assert.equal(afterDelete.focusedId, "save-00000006", "deletion must focus the adjacent remaining card")
end

function T.return_icon_is_acquired_on_first_draw_and_released_once()
  local calls = {}
  local graphics = FakeGraphics.new({ imageSizes = { { RETURN_ICON_SIZE, RETURN_ICON_SIZE } } })
  local renderer = MainMenuRenderer.new({
    text = recordingText(calls),
    graphics = graphics,
    versionId = "heartgold",
  })
  Assert.equal(#graphics.images, 0, "menu construction must not acquire a GPU icon")
  local menu = state({ saveStore = {
    listMetadata = function()
      return {}
    end,
  } })
  local current = menu:view()
  local back = assert(current.layout.global.actions["game-selection"])

  renderer:draw(current, current.presentation)
  Assert.equal(#graphics.images, 1, "the icon is acquired lazily on the first actual draw")
  local icon = assert(graphics.images[1])
  Assert.deepEqual(
    { icon:getDimensions() },
    { RETURN_ICON_SIZE, RETURN_ICON_SIZE },
    "the icon is a native 20x20 raster"
  )
  Assert.equal(#icon.filters, 1, "the icon sets one filter pair")
  Assert.equal(icon.filters[1].min, "nearest", "the icon uses nearest minification")
  Assert.equal(icon.filters[1].mag, "nearest", "the icon uses nearest magnification")
  local iconDraw
  for _, record in ipairs(graphics.draws) do
    if record.image == icon then
      iconDraw = record
    end
  end
  iconDraw = assert(iconDraw, "the acquired icon must be drawn inside Return")
  local drawX = iconDraw.x - (iconDraw.ox or 0) * (iconDraw.sx or 1)
  local drawY = iconDraw.y - (iconDraw.oy or 0) * (iconDraw.sy or 1)
  Assert.near(drawX, back.x + math.floor((back.width - RETURN_ICON_SIZE) / 2), 1, "the icon is centered in the square")
  Assert.near(drawY, back.y + math.floor((back.height - RETURN_ICON_SIZE) / 2), 1, "the icon is centered in the square")
  for _, call in ipairs(calls) do
    Assert.isFalse(
      call.text == "BACK TO GAME" or call.text == "SELECTION",
      "Return must be icon-only without its superseded label"
    )
  end
  local seenNewGame = false
  for _, call in ipairs(calls) do
    if call.text == "NEW GAME" then
      seenNewGame = true
    end
  end
  Assert.isTrue(seenNewGame, "New Game keeps its generated-font label")

  local drawsBefore = #graphics.draws
  renderer:draw(current, current.presentation)
  Assert.equal(#graphics.images, 1, "subsequent draws reuse the cached icon")
  Assert.equal(#graphics.draws - drawsBefore, 1, "each draw reuses the single cached icon once")

  renderer:dispose()
  renderer:dispose()
  Assert.equal(icon.releaseCount, 1, "dispose releases the owned icon exactly once")
end

function T.failed_icon_acquisition_has_no_cached_image()
  local graphics = FakeGraphics.new({ imageSizes = { { RETURN_ICON_SIZE, RETURN_ICON_SIZE } }, failOnImageCall = 1 })
  local renderer = MainMenuRenderer.new({
    text = recordingText({}),
    graphics = graphics,
    versionId = "heartgold",
  })
  local menu = state({ saveStore = {
    listMetadata = function()
      return {}
    end,
  } })
  local current = menu:view()
  local ok, err = pcall(function()
    renderer:draw(current, current.presentation)
  end)
  Assert.isFalse(ok, "a failed icon acquisition must propagate")
  Assert.isTrue(
    tostring(err):find("sign-out-left.png", 1, true) ~= nil,
    "the acquisition diagnostic names the required icon"
  )
  Assert.equal(#graphics.images, 0, "a failed image must not be cached")
  renderer:dispose()
end

function T.a_wrong_size_icon_is_released_and_not_cached()
  local graphics = FakeGraphics.new({ imageSizes = { { 16, 16 } } })
  local renderer = MainMenuRenderer.new({
    text = recordingText({}),
    graphics = graphics,
    versionId = "heartgold",
  })
  local menu = state({ saveStore = {
    listMetadata = function()
      return {}
    end,
  } })
  local current = menu:view()
  local ok, err = pcall(function()
    renderer:draw(current, current.presentation)
  end)
  Assert.isFalse(ok, "a wrongly sized icon must fail at paint")
  Assert.isTrue(tostring(err):find("sign-out-left.png", 1, true) ~= nil, "the size diagnostic names the required icon")
  Assert.equal(#graphics.images, 1, "the rejected icon was acquired once")
  Assert.equal(graphics.images[1].releaseCount, 1, "the rejected icon must be released before the error")
  renderer:dispose()
  Assert.equal(graphics.images[1].releaseCount, 1, "the rejected icon must not be released again")
end

function T.state_publishes_the_pokewalker_global_action_only_when_reachable()
  local results = {}
  local menu = state({
    pokewalkerAvailable = true,
    width = 320,
    height = 180,
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  local view = menu:view()
  local walker
  for _, action in ipairs(view.globalActions) do
    if action.id == "pokewalker" then
      walker = action
    end
  end
  Assert.notNil(walker, "a reachable companion adds its footer action")
  Assert.equal(walker.kind, "pokewalker", "the footer action carries the pokewalker result kind")
  local layout = view.layout.global.actions
  local walkerRect = assert(layout.pokewalker, "the companion action needs reachable geometry at small widths")
  local newGameRect = assert(layout["new-game"])
  local overlaps = walkerRect.x < newGameRect.x + newGameRect.width
    and newGameRect.x < walkerRect.x + walkerRect.width
    and walkerRect.y < newGameRect.y + newGameRect.height
    and newGameRect.y < walkerRect.y + walkerRect.height
  Assert.isFalse(overlaps, "the companion action never overlaps New Game")
  menu.controller:focusGlobal("pokewalker")
  menu:keypressed("return")
  Assert.deepEqual(results, { { kind = "pokewalker" } }, "activating the footer action emits the pokewalker result")

  local hidden = state({})
  for _, action in ipairs(hidden:view().globalActions) do
    Assert.isTrue(action.id ~= "pokewalker", "an unreachable companion hides the footer action entirely")
  end
end

return { tests = T }
