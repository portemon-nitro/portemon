-- FieldState translates every physical direction into FieldInput's single
-- source-aware cardinal input path.

local Assert = require("tests.support.Assert")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldShortcutSlide = require("game.hgss.src.field.FieldShortcutSlide")
local FieldInput = require("libs.hgss.src.field.FieldInput")
local BagCursor = require("libs.hgss.src.items.BagCursor")
local BagScreenState = require("game.hgss.src.field.BagScreenState")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local ItemFixture = require("libs.items.tests.item_fixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local PixelScale = require("libs.ui.src.PixelScale")
local HgssInputBindings = require("libs.hgss.src.ui.HgssInputBindings")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local InactiveMonNaming = require("tests.support.InactiveMonNaming")

local T = {}

local function inactiveMonNaming()
  return InactiveMonNaming.new()
end

local function stateWithInput(calls)
  local input = {}
  for _, name in ipairs({
    "pressDirection",
    "releaseDirection",
    "setStickAxis",
    "pointerDown",
    "pointerMove",
    "pointerUp",
    "pointerScroll",
    "pressMenu",
    "releaseMenu",
    "pressRegisteredSlot",
    "releaseRegisteredSlot",
    "pressAction",
    "releaseAction",
  }) do
    input[name] = function(_, ...)
      calls[#calls + 1] = { name, ... }
    end
  end
  return setmetatable({
    runtime = {
      input = input,
      actionKeys = {},
      cancelKeys = {},
      menuKeys = { tab = true },
      monNaming = inactiveMonNaming(),
      pcApplicationHost = {
        acceptsText = function()
          return false
        end,
      },
    },
    _menuPresses = {},
    _shortcutTabPresses = {},
    _suppressedHudPointers = {},
    _stalePointerTails = {},
  }, FieldState)
end

local joystick = {
  getID = function()
    return 7
  end,
}

function T.virtual_and_physical_gamepad_sources_remain_independent_in_real_field_input()
  local input = FieldInput.new()
  local state = setmetatable({
    runtime = { input = input, actionKeys = {}, cancelKeys = {}, menuKeys = {} },
    _menuPresses = {},
    _suppressedHudPointers = {},
    _shortcutTabPresses = {},
    _stalePointerTails = {},
  }, FieldState)
  local virtual = {
    getID = function()
      return -1
    end,
  }
  state:gamepadpressed(joystick, "dpdown")
  state:gamepadpressed(virtual, "dpup")
  Assert.equal(input:snapshot().heldDirection, "north", "the most recent virtual direction wins normally")
  state:gamepadreleased(virtual, "dpup")
  Assert.equal(
    input:snapshot().heldDirection,
    "south",
    "releasing virtual input reveals the still-held physical source"
  )
  state:gamepadpressed(joystick, "a")
  state:gamepadpressed(virtual, "a")
  state:gamepadreleased(virtual, "a")
  Assert.isTrue(input:snapshot().actionDown, "a virtual release never releases the physical action source")
  state:gamepadreleased(joystick, "a")
  Assert.isFalse(input:snapshot().actionDown)
  state:gamepadpressed(virtual, "x")
  Assert.equal(
    input:snapshot().menuPressedFeedbackSource,
    "virtual",
    "the virtual menu edge retains a system-vibration origin"
  )
  state:gamepadreleased(virtual, "x")
  state:gamepadreleased(joystick, "dpdown")
  Assert.isNil(input:snapshot().heldDirection)
end

function T.presented_battle_keeps_its_direct_touch_pointer_branch()
  local calls, received = {}, {}
  local state = stateWithInput(calls)
  state.battleEnvelope = {
    ownsInput = function()
      return true
    end,
    input = function(_, events)
      received[#received + 1] = events[1]
    end,
  }
  state:touchpressed(3, 210, 70)
  state:touchmoved(3, 214, 74)
  state:touchreleased(3, 214, 74)
  Assert.deepEqual(calls, {}, "battle-owned touches never fall through to field pointer or shortcuts")
  Assert.deepEqual(received, {
    { type = "pointer_down", pointerId = "touch:3", x = 210, y = 70 },
    { type = "pointer_move", pointerId = "touch:3", x = 214, y = 74 },
    { type = "pointer_up", pointerId = "touch:3", x = 214, y = 74 },
  })
end

function T.signpost_pointer_tap_emits_action_only_for_the_same_modal_gesture()
  local input = FieldInput.new()
  local generation = 1
  local signpost = {
    isModal = function()
      return true
    end,
    status = function()
      return { modalGeneration = generation }
    end,
  }
  local topology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 640, height = 480 },
    touch = true,
    role = "world",
  })
  local state = setmetatable({
    runtime = {
      input = input,
      signpost = signpost,
      screenTopology = topology,
      resizePresentation = function() end,
    },
    _menuPresses = {},
    _shortcutTabPresses = {},
    _suppressedHudPointers = {},
    _stalePointerTails = {},
  }, FieldState)

  state:touchpressed(1, 320, 240)
  state:touchmoved(1, 360, 240)
  state:touchreleased(1, 360, 240)
  Assert.isFalse(input:snapshot().actionPressed, "a drag does not acknowledge the signpost")

  state:touchpressed(2, 320, 240)
  generation = 2
  state:touchreleased(2, 320, 240)
  Assert.isFalse(input:snapshot().actionPressed, "a release from an earlier signpost is stale")

  state:touchpressed(3, 320, 240)
  state:touchreleased(3, 320, 240)
  Assert.isTrue(input:snapshot().actionPressed, "a fresh signpost tap becomes one Action edge")

  input:clearAll()
  state:touchpressed(4, 320, 240)
  local reflowedTopology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 640, height = 480 },
    safeRect = { x = 8, y = 0, width = 632, height = 480 },
    touch = true,
    role = "world",
  })
  state:_publishPresentationGeometry(640, 480, reflowedTopology)
  state:touchreleased(4, 320, 240)
  Assert.isFalse(input:snapshot().actionPressed, "same-size topology reflow cancels the signpost capture")
  Assert.isNil(state._signpostCapture, "the stale tail cannot retain signpost ownership")
  state:touchpressed(5, 320, 240)
  state:touchreleased(5, 320, 240)
  Assert.isTrue(input:snapshot().actionPressed, "a fresh post-invalidation tap still acknowledges the signpost")
end

function T.closed_hud_hit_uses_the_plan_that_was_presented()
  local state = stateWithInput({})
  local presented = {
    menu = { hit = { x = 20, y = 30, width = 44, height = 44 } },
    slots = {},
  }
  state._presentedClosedHudPlan = presented
  state._presentedClosedHudRevision = 0
  state._closedHudRevision = 0
  state._closedHudMenuPlan = function()
    error("pointer input must not resolve a second plan")
  end
  state.presentationResources = {
    shortcutAt = function()
      error("pointer input must use the presented geometry")
    end,
  }
  Assert.equal(state:_hitClosedHud(40, 50), "menu")
end

function T.closed_hud_hit_rejects_input_when_no_frame_presented_a_plan()
  local calls = {}
  local state = stateWithInput(calls)
  state._presentedClosedHudPlan = nil
  state._presentedClosedHudRevision = 0
  state._closedHudRevision = 0
  state:touchpressed(7, 40, 50)
  state:touchreleased(7, 40, 50)
  local activated = false
  for _, call in ipairs(calls) do
    activated = activated or call[1] == "pressMenu"
  end
  Assert.isFalse(activated, "a missing presented plan cannot activate the menu")
end

function T.virtual_press_rejected_by_entry_cover_is_not_replayed_after_readiness()
  local input = FieldInput.new()
  local covered = true
  local state = setmetatable({
    runtime = { input = input, actionKeys = {}, cancelKeys = {}, menuKeys = {} },
    _entryCoverActive = function()
      return covered
    end,
    _menuPresses = {},
    _suppressedHudPointers = {},
    _shortcutTabPresses = {},
    _stalePointerTails = {},
  }, FieldState)
  local virtual = {
    getID = function()
      return -1
    end,
  }
  state:gamepadpressed(virtual, "a")
  covered = false
  Assert.isFalse(input:snapshot().actionDown, "readiness changes do not replay a rejected virtual press")
  state:gamepadreleased(virtual, "a")
  Assert.isFalse(input:snapshot().actionDown)
  state:gamepadpressed(virtual, "a")
  Assert.isTrue(input:snapshot().actionDown, "a fresh virtual press follows the now-ready gate")
  state:gamepadreleased(virtual, "a")
end

function T.keyboard_dpad_stick_and_pointer_events_reach_the_unified_input()
  local calls = {}
  local state = stateWithInput(calls)

  state:keypressed("down")
  state:keyreleased("down")
  state:gamepadpressed(joystick, "dpup")
  state:gamepadreleased(joystick, "dpup")
  state:gamepadaxis(joystick, "leftx", -0.75)
  state:gamepadaxis(joystick, "lefty", 0.25)
  state:mousepressed(12, 34, 1)
  state:mousemoved(15, 36, 3, 2, false)
  state:mousereleased(15, 36, 1)
  state:wheelmoved(2, -3)
  state:touchpressed(9, 3, 4)
  state:touchmoved(9, 5, 6)
  state:touchreleased(9, 5, 6)

  Assert.deepEqual(calls, {
    { "pressDirection", "south", "key:down" },
    { "releaseDirection", "key:down" },
    { "pressDirection", "north", "gamepad:7:dpup" },
    { "releaseDirection", "gamepad:7:dpup" },
    { "setStickAxis", "gamepad:7:left", "x", -0.75 },
    { "setStickAxis", "gamepad:7:left", "y", 0.25 },
    { "pointerDown", "mouse:1", 12, 34 },
    { "pointerMove", "mouse:1", 15, 36 },
    { "pointerUp", "mouse:1", 15, 36 },
    { "pointerScroll", "mouse", 2, -3 },
    { "pointerDown", "touch:9", 3, 4 },
    { "pointerMove", "touch:9", 5, 6 },
    { "pointerUp", "touch:9", 5, 6 },
  })
end

-- A press on a visible closed-menu tab holds that tab's registered slot for
-- the pointer until it lifts, a press on the shoes button flips the lock once,
-- and neither reaches the field pointer; presses that miss the cluster, or
-- land while it is slid out, stay ordinary.
function T.closed_menu_tab_presses_hold_their_registered_slot()
  local calls = {}
  local state = stateWithInput(calls)
  local slide = FieldShortcutSlide.new(72)
  local bounds = { x = 0, y = 0, width = 256, height = 192 }
  state.runtime.shortcutSlide = slide
  state.runtime.viewport = { worldViewport = bounds }
  local toggles = 0
  state.runtime.fieldShortcuts = function()
    return { runningShoes = { locked = false }, registeredItems = { "icon_box" } }
  end
  state.runtime.toggleRunningShoesLock = function()
    toggles = toggles + 1
  end
  state._closedHudVisible = function()
    return true
  end
  state._closedHudAvailable = function()
    return not slide:isHidden()
  end
  state._hudMenuOwnersClear = function()
    return true
  end
  state._presentedClosedHudPlan = {
    menu = nil,
    shoes = { hit = { x = 180, y = 140, width = 32, height = 32 } },
    slots = { [1] = { hit = { x = 200, y = 60, width = 32, height = 32 } } },
  }
  state._presentedClosedHudRevision = 0
  state._closedHudRevision = 0
  state:touchpressed(3, 210, 70)
  state:touchreleased(3, 210, 70)
  state:mousepressed(190, 150, 1)
  Assert.equal(toggles, 1, "the shoes button toggles on the fresh press")
  state:mousereleased(190, 150, 1)
  Assert.equal(toggles, 1, "the release never toggles again")
  state:mousepressed(12, 34, 1)
  state:mousereleased(12, 34, 1)
  while not slide:isHidden() do
    slide:updateFixed(true)
  end
  state:mousepressed(210, 70, 1)
  Assert.deepEqual(calls, {
    { "pressRegisteredSlot", 1, "touch:3" },
    { "releaseRegisteredSlot", 1, "touch:3" },
    { "pointerDown", "mouse:1", 12, 34 },
    { "pointerUp", "mouse:1", 12, 34 },
    { "pointerDown", "mouse:1", 210, 70 },
  })
end

-- A fresh press on the presented ringing Pokegear icon answers the call
-- through the same Action edge the button sends, and its gesture tail never
-- reaches the field pointer. A press that misses the icon, lands after the
-- ring went quiet, or lands while another owner holds the field stays an
-- ordinary field pointer.
function T.a_press_on_the_presented_ringing_icon_sends_one_action_edge()
  local calls = {}
  local state = stateWithInput(calls)
  local ringing = true
  state.runtime.incomingCalls = {
    notification = function()
      return ringing and { name = "MOM" } or false
    end,
  }
  local ownersClear = true
  state._hudMenuOwnersClear = function()
    return ownersClear
  end
  state._presentedCallRing = {
    placement = assert(PixelScale.placeFixed({ x = 0, y = 0, width = 512, height = 384 }, 256, 192)),
    rect = { x = 16, y = 142, width = 60, height = 32 },
  }

  state:touchpressed(1, 40, 290)
  state:touchmoved(1, 300, 200)
  state:touchreleased(1, 300, 200)
  state:mousepressed(150, 346, 1)
  state:mousereleased(150, 346, 1)
  Assert.deepEqual(calls, {
    { "pressAction", "touch:1" },
    { "releaseAction", "touch:1" },
    { "pressAction", "mouse:1" },
    { "releaseAction", "mouse:1" },
  }, "each press on the ringing icon answers once and consumes its tail")

  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  state:mousepressed(200, 100, 1)
  state:mousereleased(200, 100, 1)
  ownersClear = false
  state:mousepressed(40, 290, 1)
  state:mousereleased(40, 290, 1)
  ownersClear = true
  ringing = false
  state:mousepressed(40, 290, 1)
  state:mousereleased(40, 290, 1)
  Assert.deepEqual(calls, {
    { "pointerDown", "mouse:1", 200, 100 },
    { "pointerUp", "mouse:1", 200, 100 },
    { "pointerDown", "mouse:1", 40, 290 },
    { "pointerUp", "mouse:1", 40, 290 },
    { "pointerDown", "mouse:1", 40, 290 },
    { "pointerUp", "mouse:1", 40, 290 },
  }, "misses, held fields, and quiet rings stay ordinary field pointers")
end

function T.typed_text_reaches_input_only_while_a_naming_screen_is_active()
  local calls = {}
  local state = stateWithInput(calls)
  state.runtime.input.textInput = function(_, text)
    calls[#calls + 1] = { "textInput", text }
  end

  state:textinput("é")
  Assert.deepEqual(calls, {})

  state.runtime.monNaming.isActive = function()
    return true
  end
  state:textinput("é")
  Assert.deepEqual(calls, { { "textInput", "é" } })

  calls = {}
  state.runtime.monNaming.isActive = function()
    return false
  end
  state.runtime.pcApplicationHost.acceptsText = function()
    return true
  end
  state:textinput("B")
  Assert.deepEqual(calls, { { "textInput", "B" } })
end

function T.only_the_primary_mouse_button_drives_menu_pointer_activation()
  local calls = {}
  local state = stateWithInput(calls)

  state:mousepressed(12, 34, 2)
  state:mousemoved(15, 36, 3, 2, true)
  state:mousereleased(15, 36, 2)

  Assert.deepEqual(calls, {})
end

function T.releasing_one_of_two_keys_for_the_same_direction_releases_its_own_source()
  local calls = {}
  local state = stateWithInput(calls)

  state:keypressed("w")
  state:keypressed("up")
  state:keyreleased("w")

  Assert.deepEqual(calls, {
    { "pressDirection", "north", "key:w" },
    { "pressDirection", "north", "key:up" },
    { "releaseDirection", "key:w" },
  })
end

-- The field honors the shared physical binding authority: every manifest
-- action/cancel/menu alias drives field input, so centralizing the aliases
-- cannot silently drop a field key and the keypad Enter expansion flows.
-- Escape reaches cancel input instead of the host quit, and removed aliases
-- stay inert.
-- The presented battle consumes the shared UI direction vocabulary that
-- every native child controller (bag, party, picker) validates.
function T.battle_owned_keys_and_dpad_navigate_with_ui_directions()
  local received = {}
  local state = stateWithInput({})
  state.battleEnvelope = {
    ownsInput = function()
      return true
    end,
    input = function(_, events)
      received[#received + 1] = events[1].direction
    end,
  }

  for _, key in ipairs({ "up", "down", "left", "right", "w", "s", "a", "d" }) do
    state:_routeBattleKey(key)
  end
  for _, button in ipairs({ "dpup", "dpdown", "dpleft", "dpright" }) do
    state:_routeBattleGamepadButton("gamepad:7:" .. button, button)
  end

  Assert.deepEqual(received, {
    "up",
    "down",
    "left",
    "right",
    "up",
    "down",
    "left",
    "right",
    "up",
    "down",
    "left",
    "right",
  })
end

function T.shared_binding_aliases_drive_field_action_cancel_and_menu()
  local calls = {}
  local input = {}
  for _, name in ipairs({
    "pressAction",
    "releaseAction",
    "pressCancel",
    "releaseCancel",
    "pressMenu",
    "releaseMenu",
    "pressUiButton",
    "releaseUiButton",
  }) do
    input[name] = function(_, ...)
      calls[#calls + 1] = { name, ... }
    end
  end
  -- The menu copy API is part of the shared authority; fall back to the
  -- requested alias only so field routing stays observable either way.
  local menuKeys = HgssInputBindings.menuKeys ~= nil and HgssInputBindings.menuKeys() or { tab = true }
  local state = setmetatable({
    runtime = {
      input = input,
      actionKeys = HgssInputBindings.actionKeys(),
      cancelKeys = HgssInputBindings.cancelKeys(),
      menuKeys = menuKeys,
    },
    _menuPresses = {},
    _suppressedHudPointers = {},
    _shortcutTabPresses = {},
    _stalePointerTails = {},
  }, FieldState)

  -- Host quit is stubbed so the test observes input routing, not process exit.
  local quitCalls = 0
  local eventRef = love.event
  local quitRef = eventRef.quit
  eventRef.quit = function()
    quitCalls = quitCalls + 1
  end
  local ok, err = pcall(function()
    for _, key in ipairs({ "space", "return", "kpenter" }) do
      state:keypressed(key)
      state:keyreleased(key)
    end
    for _, key in ipairs({ "backspace", "delete", "escape" }) do
      state:keypressed(key)
      state:keyreleased(key)
    end
    state:keypressed("tab")
    state:keyreleased("tab")
    for _, key in ipairs({ "z", "x", "m" }) do
      state:keypressed(key)
      state:keyreleased(key)
    end
  end)
  eventRef.quit = quitRef
  Assert.isTrue(ok, "field key translation never raises: " .. tostring(err))

  Assert.equal(quitCalls, 0, "field Escape must reach cancel input, never the host quit")
  Assert.deepEqual(calls, {
    { "pressAction", "key:space" },
    { "releaseAction", "key:space" },
    { "pressAction", "key:return" },
    { "releaseAction", "key:return" },
    { "pressAction", "key:kpenter" },
    { "releaseAction", "key:kpenter" },
    { "pressCancel", "key:backspace" },
    { "releaseCancel", "key:backspace" },
    { "pressCancel", "key:delete" },
    { "releaseCancel", "key:delete" },
    { "pressCancel", "key:escape" },
    { "releaseCancel", "key:escape" },
    { "pressMenu", "key:tab" },
    { "releaseMenu", "key:tab" },
    { "pressUiButton", "x", "key:x" },
    { "releaseUiButton", "x", "key:x" },
  })
end

-- Release mirrors press: one physical key may drive several held semantic
-- states (Action, Cancel, Menu, and a direction all bound to one key), and
-- every matching binding releases, never just the first -- so an overlap can
-- never leave a held state stuck after the key is released.
function T.releasing_a_key_releases_every_semantic_state_it_pressed()
  local calls = {}
  local input = {}
  for _, name in ipairs({
    "pressAction",
    "releaseAction",
    "pressCancel",
    "releaseCancel",
    "pressMenu",
    "releaseMenu",
    "pressDirection",
    "releaseDirection",
  }) do
    input[name] = function(_, ...)
      calls[#calls + 1] = { name, ... }
    end
  end
  local state = setmetatable({
    runtime = {
      input = input,
      actionKeys = { w = true },
      cancelKeys = { w = true },
      menuKeys = { w = true },
    },
    _menuPresses = {},
    _suppressedHudPointers = {},
    _shortcutTabPresses = {},
    _stalePointerTails = {},
  }, FieldState)

  state:keypressed("w")
  state:keyreleased("w")

  Assert.deepEqual(calls, {
    { "pressAction", "key:w" },
    { "pressCancel", "key:w" },
    { "pressMenu", "key:w" },
    { "pressDirection", "north", "key:w" },
    { "releaseAction", "key:w" },
    { "releaseCancel", "key:w" },
    { "releaseMenu", "key:w" },
    { "releaseDirection", "key:w" },
  })
end

function T.focus_loss_discards_stale_stick_axes_before_refocus()
  local input = FieldInput.new()
  local state = setmetatable({
    runtime = {
      input = input,
      actionKeys = {},
      cancelKeys = {},
      menuKeys = {},
      monNaming = inactiveMonNaming(),
    },
    _menuPresses = {},
    _suppressedHudPointers = {},
    _shortcutTabPresses = {},
    _stalePointerTails = {},
  }, FieldState)

  state:gamepadaxis(joystick, "leftx", -0.75)
  state:focus(false)
  state:gamepadaxis(joystick, "lefty", 0.25)

  Assert.deepEqual(input:uiSnapshot(1), {})
end

function T.focus_loss_does_not_leave_a_keyboard_direction_stuck_after_refocus()
  local input = FieldInput.new()
  local state = setmetatable({
    runtime = {
      input = input,
      actionKeys = {},
      cancelKeys = {},
      menuKeys = {},
      monNaming = inactiveMonNaming(),
    },
    _menuPresses = {},
    _suppressedHudPointers = {},
    _shortcutTabPresses = {},
    _stalePointerTails = {},
  }, FieldState)

  state:keypressed("down")
  state:focus(false)
  state:keypressed("right")
  state:keyreleased("right")

  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, pressedDirection = "east", actionDown = false, cancelDown = false, menuDown = false }
  )
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
end

function T.open_bag_stays_controllable_across_window_blur()
  local input = FieldInput.new()
  local state = setmetatable({
    runtime = {
      input = input,
      actionKeys = {},
      cancelKeys = {},
      menuKeys = {},
      monNaming = inactiveMonNaming(),
    },
    _menuPresses = {},
    _suppressedHudPointers = {},
    _shortcutTabPresses = {},
    _stalePointerTails = {},
  }, FieldState)

  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  Assert.isTrue(bag:add("POTION", 5))
  Assert.isTrue(bag:add("POKE_BALL", 3))
  Assert.isTrue(bag:add("GREAT_BALL", 2))
  local box = {
    width = 512,
    height = 384,
    topologyObject = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 512, height = 384 },
      touch = false,
      role = "world",
    }),
  }
  local tabs = {}
  for index = 0, 7 do
    tabs[index + 1] = { x = index * 32, y = 0, width = 32, height = 32 }
  end
  local slots = {}
  local shapes = {
    { { 0, 32, 128, 42 }, { 48, 56 } },
    { { 128, 32, 128, 42 }, { 176, 56 } },
    { { 0, 74, 128, 44 }, { 48, 96 } },
    { { 128, 74, 128, 44 }, { 176, 96 } },
    { { 0, 118, 128, 36 }, { 48, 136 } },
    { { 128, 118, 128, 36 }, { 176, 136 } },
  }
  for index, shape in ipairs(shapes) do
    slots[index] = {
      rect = { x = shape[1][1], y = shape[1][2], width = shape[1][3], height = shape[1][4] },
      iconCenter = { x = shape[2][1], y = shape[2][2] },
    }
  end
  local pockets = { "items", "medicine", "balls", "tmhm", "berries", "mail", "battle_items", "key_items" }
  local heroStates = {}
  for _, pocket in ipairs(pockets) do
    heroStates[#heroStates + 1] =
      { pocket = pocket, pose = "pocket." .. pocket .. ".pose", pattern = "pocket." .. pocket .. ".pattern" }
  end
  local cursor = BagCursor.new()
  cursor:setPocket("balls")
  local function framingRecord(angleXDegrees, angleYDegrees, distance, modelY)
    return { angleXDegrees = angleXDegrees, angleYDegrees = angleYDegrees, distance = distance, modelY = modelY }
  end
  local framingByGender = {}
  for _, gender in ipairs({ "male", "female" }) do
    local records = {}
    for index, pocket in ipairs(pockets) do
      records[pocket] = framingRecord(index, 2 * index, 100 + 10 * index, 5 + index)
    end
    framingByGender[gender] = records
  end
  local screen = BagScreenState.new({
    service = bag,
    monCatalog = {
      moveByNativeId = function()
        error("test catalog lookup is not exercised", 0)
      end,
    },
    cursor = cursor,
    manifest = {
      hero = {
        animations = {
          states = heroStates,
          material = { male = "bag.male.material", female = "bag.female.material" },
        },
        presentation = {
          framing = {
            transitionTicks = 7,
            baseline = { male = framingRecord(0, 0, 100, 5), female = framingRecord(1, 1, 110, 6) },
            byGender = framingByGender,
          },
        },
      },
      interactive = {
        pocketTabs = { rects = tabs },
        itemSlots = { slots = slots },
        pageIndicator = { rect = { x = 80, y = 168, width = 56, height = 16 }, textAt = { x = 0, y = 0 } },
        pageArrows = {
          previous = {
            visual = { image = "bag/page-arrow-previous", width = 16, height = 16 },
            center = { x = 24, y = 176 },
            hitRect = { x = 0, y = 168, width = 40, height = 24 },
          },
          next = {
            visual = { image = "bag/page-arrow-next", width = 16, height = 16 },
            center = { x = 64, y = 176 },
            hitRect = { x = 40, y = 168, width = 40, height = 24 },
          },
        },
        cancel = {
          rect = { x = 192, y = 168, width = 64, height = 24 },
          textRect = { x = 192, y = 168, width = 56, height = 16 },
        },
        selectionEntry = { totalTicks = 3 },
        text = {
          selectedItem = {
            segments = {
              { kind = "text", value = "The " },
              { kind = "item" },
              { kind = "text", value = " is selected." },
            },
          },
          movePrompt = {
            segments = {
              { kind = "text", value = "Move " },
              { kind = "item" },
              { kind = "text", value = "?" },
            },
          },
          tmBoot = { segments = { { kind = "text", value = "Booted up a TM." } } },
          hmBoot = { segments = { { kind = "text", value = "Booted up an HM." } } },
          teachConfirm = {
            segments = {
              { kind = "text", value = "It contained\n" },
              { kind = "move" },
              { kind = "text", value = ".\rTeach " },
              { kind = "move" },
              { kind = "text", value = "\nto a Pokémon?" },
            },
          },
          tossConfirm = {
            segments = {
              { kind = "text", value = "Toss " },
              { kind = "quantity" },
              { kind = "text", value = " " },
              { kind = "item" },
              { kind = "text", value = "?" },
            },
          },
          tossResult = {
            segments = {
              { kind = "text", value = "Threw away " },
              { kind = "quantity" },
              { kind = "text", value = " " },
              { kind = "item" },
              { kind = "text", value = "." },
            },
          },
          escapeRopeHaveFollower = { segments = { { kind = "text", value = "with you" } } },
          escapeRopeNotNow = { segments = { { kind = "text", value = "not now" } } },
          escapeRopeNotHere = {
            segments = {
              { kind = "text", value = "words echoed... " },
              { kind = "player" },
              { kind = "text", value = "! But not now." },
            },
          },
        },
        feedback = { totalTicks = 4 },
        moveTransition = { unchanged = { totalTicks = 3 }, changed = { totalTicks = 5 } },
        overlays = {
          descriptionFallback = {
            frame = { x = 0, y = 144, width = 256, height = 48 },
            textRect = { x = 20, y = 144, width = 236, height = 48 },
          },
          tossPrompt = { x = 200, y = 48, shape = "compact", initialSelection = "yes" },
        },
      },
    },
    uiManifest = FieldUiFixture.manifest(),
    textPolicy = { interGlyphDelay = 0, glyphBudget = 512, abAcceleration = true },
    heroGender = "male",
    measureDisplay = function()
      return {
        width = box.width,
        height = box.height,
        topology = box.topologyObject,
        pixelRatio = 1,
        signature = "field-state-input-test:" .. box.width .. "x" .. box.height,
      }
    end,
  })
  for _ = 1, 20 do
    if screen:status().phase == "interactive" then
      break
    end
    screen:updateFixed({})
  end
  Assert.equal(screen:status().phase, "interactive", "the Bag opening gate settles before the blur journey")
  Assert.equal(screen:status().selected.item, "POKE_BALL", "setup browses the stocked pocket")

  input:beginUi(0)
  state:keypressed("down")
  state:focus(false)
  state:focus(true)
  Assert.deepEqual(input:uiSnapshot(1), {}, "stale pre-blur input must not replay after blur")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false },
    "blur clears the stale held direction"
  )
  state:keypressed("right")
  local events = input:uiSnapshot(2)
  Assert.deepEqual(events, { { type = "navigate", direction = "right" } }, "fresh input reaches the open bag")
  screen:updateFixed(events)
  Assert.equal(screen:status().selected.item, "GREAT_BALL", "the open bag answers fresh navigation after blur")
  state:keyreleased("right")
  screen:dispose()
end

function T.gamepad_dpad_and_left_stick_drive_normal_field_movement()
  local input = FieldInput.new()
  local state =
    setmetatable({ runtime = { input = input, actionKeys = {}, cancelKeys = {}, menuKeys = {} } }, FieldState)

  state:gamepadpressed(joystick, "dpdown")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = "south", pressedDirection = "south", actionDown = false, cancelDown = false, menuDown = false }
  )
  state:gamepadreleased(joystick, "dpdown")
  state:gamepadaxis(joystick, "leftx", -0.75)
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = "west", pressedDirection = "west", actionDown = false, cancelDown = false, menuDown = false }
  )
end

function T.keyboard_menu_key_and_gamepad_west_face_drive_the_semantic_menu_button()
  local calls = {}
  local state = stateWithInput(calls)
  state:keypressed("tab")
  state:keyreleased("tab")
  state:gamepadpressed(joystick, "x")
  state:gamepadreleased(joystick, "x")
  Assert.deepEqual(calls, {
    { "pressMenu", "key:tab" },
    { "releaseMenu", "key:tab" },
    { "pressMenu", "gamepad:7:x" },
    { "releaseMenu", "gamepad:7:x" },
  })
end

function T.field_state_dispatches_using_the_runtime_menu_key_table()
  local calls = {}
  local state = stateWithInput(calls)
  state.runtime.menuKeys = { n = true }
  state:keypressed("m")
  state:keypressed("n")
  Assert.deepEqual(calls, {
    { "pressMenu", "key:n" },
  })
end

function T.menu_button_edges_reach_the_runtime_input_source_aware_model()
  local input = FieldInput.new()
  local state =
    setmetatable({ runtime = { input = input, actionKeys = {}, cancelKeys = {}, menuKeys = { m = true } } }, FieldState)

  state:keypressed("m")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = true, menuPressed = true }
  )
  state:keypressed("m")
  Assert.deepEqual(
    input:snapshot(),
    { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = true },
    "a repeat press of the held menu key produces no second edge"
  )
  state:keyreleased("m")
  Assert.deepEqual(input:snapshot(), { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false })
end

function T.focus_loss_clears_physical_input_and_cancels_presentation_capture()
  local cleared, cancelled = 0, 0
  local state = setmetatable({
    runtime = {
      input = {
        clearAll = function()
          cleared = cleared + 1
        end,
      },
      applicationHost = {
        cancelPointerCapture = function()
          cancelled = cancelled + 1
        end,
      },
      monNaming = inactiveMonNaming(),
    },
    _menuPresses = {},
    _suppressedHudPointers = {},
    _shortcutTabPresses = {},
    _stalePointerTails = {},
  }, FieldState)
  state:focus(false)
  Assert.equal(cleared, 1, "blur clears held and edge state")
  Assert.equal(cancelled, 1, "blur delegates presentation capture cancellation")
  state:focus(true)
  Assert.equal(cleared, 1, "regaining focus clears nothing")
  Assert.equal(cancelled, 1, "regaining focus cancels nothing")
end

function T.default_update_does_not_measure_display_or_resize_runtime()
  local updates, measureCalls, resizes = 0, 0, {}
  local state = setmetatable({
    runtime = {
      monNaming = inactiveMonNaming(),
      session = {
        takeNavigationFailure = function()
          return false
        end,
        navigationMarker = function()
          return nil
        end,
      },
      update = function()
        updates = updates + 1
        Assert.equal(#resizes, 0, "ordinary update does not publish display geometry")
      end,
      resizePresentation = function(_, width, height, measured)
        resizes[#resizes + 1] = { width, height, measured }
      end,
      starterChoice = nil,
    },
    displayContext = {
      measure = function()
        measureCalls = measureCalls + 1
      end,
    },
    actorPresentation = {
      sync = function() end,
    },
    _menuPresses = {},
    _suppressedHudPointers = {},
    _shortcutTabPresses = {},
    _stalePointerTails = {},
  }, FieldState)
  state:update(0.016)
  state:update(0.016)
  Assert.equal(updates, 2, "ordinary updates reach the runtime")
  Assert.equal(measureCalls, 0, "ordinary updates do not measure display facts")
  Assert.equal(#resizes, 0, "ordinary updates retain settled geometry")
end

function T.deferred_route_refusal_emits_one_touch_rejection()
  local failures, effects = 1, {}
  local state = setmetatable({
    runtime = {
      update = function() end,
      session = {
        takeNavigationFailure = function()
          if failures == 0 then
            return false
          end
          failures = failures - 1
          return true
        end,
        navigationMarker = function()
          return nil
        end,
      },
      monNaming = inactiveMonNaming(),
    },
    actorPresentation = {
      sync = function()
        return true
      end,
    },
    _navigationHapticSource = "touch",
    _hapticFeedback = function(kind, source)
      effects[#effects + 1] = { kind, source }
    end,
    _advanceStarterPreparation = function() end,
    _syncStarterPresentationInput = function() end,
    _advanceEntryCover = function() end,
    _trackIncomingCallNotice = function() end,
    _updateGameplayHold = function() end,
    _advanceApplicationWarmup = function() end,
    _sampleOverlayFps = function() end,
    _menuPresses = {},
    _suppressedHudPointers = {},
    _shortcutTabPresses = {},
    _stalePointerTails = {},
  }, FieldState)
  state:update(0.016)
  state:update(0.016)
  Assert.deepEqual(effects, { { "reject", "touch" } }, "a deferred no-route result pulses once after planning")
  Assert.isNil(state._navigationHapticSource, "the result retires its originating pointer")
end

return { tests = T }
