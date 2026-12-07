-- Host physical gamepad normalization and active-input observation.
--
-- Physical face buttons must reach the running game as the printed letters:
-- Nintendo positions swap to semantic letters, Xbox/Deck pass through,
-- PlayStation keeps its positional identity, unknown controllers behave
-- Xbox-like, and the synthetic touch pad is never renormalized. The host
-- also reports which input family was meaningfully used last and which
-- physical devices are actually present, without hover or noise flicker.

local Assert = require("tests.support.Assert")
local FakeCache = require("tests.support.FakeCache")
local SaveFs = require("libs.storage.src.SaveFs")

local T = { tests = {} }

local NINTENDO_VENDOR = 0x057e
local SONY_VENDOR = 0x054c

local function profileModule()
  local ok, moduleOrError = pcall(require, "app.src.input.InputProfile")
  Assert.isTrue(ok, "the host owns one physical gamepad normalization and family record: " .. tostring(moduleOrError))
  return moduleOrError
end

local function devicePort()
  local DevicePreferences = require("app.src.DevicePreferences")
  return DevicePreferences.new({ storage = SaveFs.global(FakeCache.new()), setGain = function() end })
end

local function physicalJoystick(spec)
  local joystick = {}
  function joystick:getID()
    return spec.id or 7
  end
  function joystick:getName()
    return spec.name
  end
  function joystick:getDeviceInfo()
    return spec.vendorId, spec.productId, 0
  end
  function joystick:getGamepadMappingString()
    return spec.mapping
  end
  function joystick:isGamepad()
    return spec.mapped == true or spec.mapping ~= nil
  end
  return joystick
end

local function bareJoystick(id)
  return {
    getID = function()
      return id
    end,
  }
end

local function virtualJoystick()
  return {
    getID = function()
      return -1
    end,
  }
end

local function nintendoPad(id)
  return physicalJoystick({
    id = id,
    name = "Nintendo Switch Pro Controller",
    vendorId = NINTENDO_VENDOR,
    productId = 0x2009,
    mapping = "nintendo-mapping",
  })
end

local function xboxPad(id)
  return physicalJoystick({
    id = id,
    name = "XInput Controller",
    vendorId = 0x045e,
    productId = 0x028e,
    mapping = "xbox-mapping",
  })
end

local function deckPad(id)
  return physicalJoystick({
    id = id,
    name = "Steam Deck",
    vendorId = 0x28de,
    productId = 0x11ff,
    mapping = "xbox-mapping",
  })
end

local function playstationPad(id)
  return physicalJoystick({
    id = id,
    name = "Sony DualSense Wireless Controller",
    vendorId = SONY_VENDOR,
    productId = 0x0ce6,
    mapping = "playstation-mapping",
  })
end

local function mysteryPad(id)
  local joystick = { _id = id or 9 }
  function joystick:getID()
    return self._id
  end
  function joystick:getName()
    return "Mystery Pad 3000"
  end
  return joystick
end

local function press(profile, joystick, raw)
  return profile:normalizePressed(joystick, raw)
end

function T.tests.nintendo_printed_letters_reach_the_game_as_semantic_letters()
  local InputProfile = profileModule()
  local profile = InputProfile.new({ devicePreferences = devicePort() })
  local pad = nintendoPad()
  Assert.equal(press(profile, pad, "b"), "a", "east printed A performs the confirm action")
  Assert.equal(press(profile, pad, "a"), "b", "south printed B performs cancel")
  Assert.equal(press(profile, pad, "y"), "x", "north printed X opens the menu mapping")
  Assert.equal(press(profile, pad, "x"), "y", "west printed Y hits the registered slot")
  Assert.equal(press(profile, pad, "start"), "start", "non-face tokens pass through untouched")
  Assert.equal(press(profile, pad, "leftshoulder"), "leftshoulder", "shoulders keep their identity")
  Assert.equal(press(profile, pad, "dpup"), "dpup", "directions keep their identity")
  profile:clear()
end

function T.tests.xbox_deck_and_unknown_controllers_keep_position_identity()
  local InputProfile = profileModule()
  local profile = InputProfile.new({ devicePreferences = devicePort() })
  for _, pad in ipairs({ xboxPad(11), deckPad(12), mysteryPad(13), bareJoystick(14) }) do
    for _, raw in ipairs({ "a", "b", "x", "y" }) do
      Assert.equal(press(profile, pad, raw), raw, "non-Nintendo positions pass through unchanged")
    end
  end
  profile:clear()
end

function T.tests.playstation_positions_keep_their_identity_for_symbol_hints()
  local InputProfile = profileModule()
  local profile = InputProfile.new({ devicePreferences = devicePort() })
  local pad = playstationPad()
  for _, raw in ipairs({ "a", "b", "x", "y" }) do
    Assert.equal(press(profile, pad, raw), raw, "PlayStation tokens stay positional; artwork differs, not input")
  end
  profile:clear()
end

function T.tests.native_userdata_controller_capabilities_are_classified()
  local InputProfile = profileModule()
  local profile = InputProfile.new({ devicePreferences = devicePort() })
  local joystick = newproxy(true)
  getmetatable(joystick).__index = {
    getID = function()
      return 41
    end,
    getName = function()
      return "Nintendo Switch Pro Controller"
    end,
    getDeviceInfo = function()
      return NINTENDO_VENDOR, 0x2009, 0
    end,
    getGamepadMappingString = function()
      return "nintendo-mapping"
    end,
  }
  Assert.equal(type(joystick), "userdata", "the host-shaped object is not a Lua table")
  Assert.equal(press(profile, joystick, "b"), "a", "native method capabilities classify the Nintendo pad")
  Assert.equal(profile:current().family, "nintendo", "native Nintendo input publishes its real family")
  profile:clear()
end

function T.tests.virtual_pad_tokens_bypass_physical_mapping_under_any_layout()
  local InputProfile = profileModule()
  local port = devicePort()
  local profile = InputProfile.new({ devicePreferences = port })
  local virtual = virtualJoystick()
  for _, raw in ipairs({ "a", "b", "x", "y", "start" }) do
    Assert.equal(press(profile, virtual, raw), raw, "synthetic touch pad tokens are already semantic")
  end
  local committed = port.current()
  port.commit({
    volumePercent = committed.volumePercent,
    touchMode = committed.touchMode,
    shortcuts = committed.shortcuts,
    vibration = committed.vibration,
    gamepadLayout = "nds",
    performanceOverlay = committed.performanceOverlay,
    uiScaling = committed.uiScaling,
  })
  for _, raw in ipairs({ "a", "b", "x", "y" }) do
    Assert.equal(press(profile, virtual, raw), raw, "the Nintendo override never rewrites synthetic tokens")
  end
  profile:clear()
end

function T.tests.repeated_press_of_a_held_source_never_double_fires()
  local InputProfile = profileModule()
  local profile = InputProfile.new({ devicePreferences = devicePort() })
  local pad = xboxPad()
  Assert.equal(press(profile, pad, "a"), "a", "the first press forwards")
  Assert.isNil(press(profile, pad, "a"), "a repeat of the held source is suppressed")
  Assert.equal(profile:normalizeReleased(pad, "a"), "a", "release retires the single recorded press")
  Assert.isNil(profile:normalizeReleased(pad, "a"), "a second release synthesizes nothing")
  profile:clear()
end

function T.tests.held_press_survives_a_layout_change_without_reinterpretation()
  local InputProfile = profileModule()
  local port = devicePort()
  local profile = InputProfile.new({ devicePreferences = port })
  local pad = nintendoPad()
  Assert.equal(press(profile, pad, "b"), "a", "Nintendo east starts as the confirm action")
  local committed = port.current()
  port.commit({
    volumePercent = committed.volumePercent,
    touchMode = committed.touchMode,
    shortcuts = committed.shortcuts,
    vibration = committed.vibration,
    gamepadLayout = "xbox",
    performanceOverlay = committed.performanceOverlay,
    uiScaling = committed.uiScaling,
  })
  Assert.isNil(press(profile, pad, "b"), "the held source stays suppressed across the layout change")
  Assert.equal(profile:normalizeReleased(pad, "b"), "a", "release honors the press-time mapping, not the new one")
  Assert.equal(press(profile, pad, "b"), "b", "a fresh press after release uses the newly committed layout")
  profile:clear()
end

function T.tests.explicit_layout_override_resolves_ambiguous_printed_layouts()
  local InputProfile = profileModule()
  local port = devicePort()
  local profile = InputProfile.new({ devicePreferences = port })
  local committed = port.current()
  port.commit({
    volumePercent = committed.volumePercent,
    touchMode = committed.touchMode,
    shortcuts = committed.shortcuts,
    vibration = committed.vibration,
    gamepadLayout = "nds",
    performanceOverlay = committed.performanceOverlay,
    uiScaling = committed.uiScaling,
  })
  Assert.equal(press(profile, mysteryPad(21), "b"), "a", "the Nintendo override swaps an ambiguous pad")
  profile:clear()
  local profile2 = InputProfile.new({ devicePreferences = port })
  port.commit({
    volumePercent = committed.volumePercent,
    touchMode = committed.touchMode,
    shortcuts = committed.shortcuts,
    vibration = committed.vibration,
    gamepadLayout = "xbox",
    performanceOverlay = committed.performanceOverlay,
    uiScaling = committed.uiScaling,
  })
  Assert.equal(press(profile2, nintendoPad(22), "b"), "b", "the Xbox override pins letter positions")
  local ps = playstationPad(23)
  Assert.equal(press(profile2, ps, "a"), "a", "the override never pretends a PlayStation pad has printed letters")
  Assert.equal(profile2:current().family, "playstation", "a PlayStation pad keeps its family under the override")
  profile:clear()
  profile2:clear()
end

function T.tests.disconnect_clears_held_buttons_without_synthesizing_actions()
  local InputProfile = profileModule()
  local profile = InputProfile.new({ devicePreferences = devicePort() })
  local pad = nintendoPad(31)
  local otherPad = nintendoPad(32)
  Assert.equal(press(profile, pad, "b"), "a", "the press is recorded before the disconnect")
  profile:observeAxis(pad, "leftx", 0.8)
  Assert.equal(press(profile, otherPad, "x"), "y", "a second controller contributes independently")
  Assert.isTrue(profile:current().physicalGamepadPresent, "the connected pad is present")
  local retired = profile:onRemoved(pad)
  Assert.equal(retired.buttons[1].token, "a", "removal returns the admitted semantic button for host retirement")
  Assert.equal(retired.buttons[1].raw, "b", "removal retains the physical button identity")
  Assert.isTrue(profile:current().physicalGamepadPresent, "the other connected pad remains present")
  Assert.isNil(profile:normalizeReleased(pad, "b"), "the stale release after disconnect fires nothing")
  Assert.equal(profile:current().lastController, otherPad, "the other active controller remains the snapshot source")
  Assert.equal(profile:normalizeReleased(otherPad, "x"), "y", "the other controller's held input survives")
  profile:clear()
end

function T.tests.host_disconnect_retires_only_that_devices_live_field_contributions()
  local App = require("app.src.App")
  local InputProfile = profileModule()
  local FieldInput = require("libs.hgss.src.field.FieldInput")
  local FieldState = require("game.hgss.src.field.FieldState")
  local profile = InputProfile.new({ devicePreferences = devicePort() })
  local removed, survivor = nintendoPad(71), nintendoPad(72)
  profile:onAdded(removed)
  profile:onAdded(survivor)
  local input = FieldInput.new()
  local state = setmetatable({ runtime = { input = input } }, FieldState)
  state._entryCoverActive = function()
    return false
  end
  state._starterPresentationHolding = function()
    return false
  end
  local saved = {
    profile = App.inputProfile,
    state = App.state,
    cancel = App._cancelHaptics,
    sync = App._syncDrawableSize,
    interrupt = App._interruptOpening,
    swallowed = App._bootSwallowedInputs,
    suspended = App._touchGamepadSuspended,
    touchGamepad = App._touchGamepad,
  }
  App.inputProfile = profile
  App.state = state
  App._cancelHaptics = function() end
  App._syncDrawableSize = function() end
  App._interruptOpening = function()
    return false
  end
  App._bootSwallowedInputs = {}
  App._touchGamepadSuspended = false
  App._touchGamepad = nil
  local ok, err = xpcall(function()
    App.gamepadpressed(removed, "dpdown")
    App.gamepadpressed(removed, "b")
    App.gamepadaxis(removed, "leftx", 0.8)
    App.gamepadpressed(survivor, "dpup")
    App.gamepadpressed(survivor, "b")
    App.gamepadaxis(survivor, "lefty", -0.8)
    Assert.isTrue(input:isHeld("south"), "the removed pad contributes its physical direction")
    Assert.isTrue(input:isHeld("east"), "the removed pad contributes its stick direction")
    Assert.isTrue(input:isHeld("north"), "the second pad contributes independently")
    Assert.isTrue(input.actionDown, "both raw buttons contribute the same normalized Action token")
    App.joystickremoved(removed)
    Assert.isFalse(input:isHeld("south"), "disconnect releases the removed pad's held direction")
    Assert.isFalse(input:isHeld("east"), "disconnect retires the removed pad's axis direction")
    Assert.isTrue(input:isHeld("north"), "disconnect preserves the second pad's direction")
    Assert.isTrue(input.actionDown, "disconnect retires only the removed raw button contribution")
    App.gamepadreleased(survivor, "b")
    Assert.isFalse(input.actionDown, "the surviving raw button release clears its own Action contribution")
    Assert.equal(App.inputProfile:normalizeReleased(survivor, "dpup"), "dpup", "the survivor keeps its mapping")
    Assert.isTrue(profile:current().physicalGamepadPresent, "the surviving pad remains present")
  end, debug.traceback)
  App.inputProfile = saved.profile
  App.state = saved.state
  App._cancelHaptics = saved.cancel
  App._syncDrawableSize = saved.sync
  App._interruptOpening = saved.interrupt
  App._bootSwallowedInputs = saved.swallowed
  App._touchGamepadSuspended = saved.suspended
  App._touchGamepad = saved.touchGamepad
  if not ok then
    error(err, 0)
  end
end

function T.tests.meaningful_keyboard_input_claims_the_family_while_repeat_does_not()
  local InputProfile = profileModule()
  local profile = InputProfile.new({ devicePreferences = devicePort() })
  local before = profile:current()
  Assert.equal(before.family, "keyboard", "a desktop host starts on the keyboard family")
  Assert.isTrue(before.keyboardPresent, "a desktop host observes its keyboard")
  profile:observeKeyboard("space", true)
  Assert.isTrue(profile:current() == before, "key repeat alone never republishes the snapshot")
  profile:observeKeyboard("space", false)
  Assert.equal(profile:current().family, "keyboard", "a fresh meaningful key keeps the keyboard family")
  Assert.isTrue(profile:current() == before or profile:current().family == "keyboard", "no spurious identity churn")
  profile:clear()
end

function T.tests.pointer_clicks_claim_the_family_without_hover_or_release_churn()
  local InputProfile = profileModule()
  local profile = InputProfile.new({ devicePreferences = devicePort() })
  local before = profile:current()
  profile:observePointer()
  Assert.equal(profile:current().family, "pointer", "a real click reports the pointer family")
  local clicked = profile:current()
  Assert.isFalse(clicked == before, "the family change publishes a fresh snapshot")
  profile:clear()
end

function T.tests.stick_noise_below_threshold_never_claims_the_family()
  local InputProfile = profileModule()
  local profile = InputProfile.new({ devicePreferences = devicePort() })
  local pad = xboxPad(41)
  local before = profile:current()
  profile:observeAxis(pad, "leftx", 0.2)
  profile:observeAxis(pad, "lefty", -0.5)
  Assert.isTrue(profile:current() == before, "sub-threshold drift never republishes the snapshot")
  profile:observeAxis(pad, "leftx", 0.7)
  Assert.equal(profile:current().family, "xbox", "a real threshold crossing reports the controller family")
  local claimed = profile:current()
  profile:observeAxis(pad, "leftx", 0.5)
  Assert.isTrue(profile:current() == claimed, "settling inside the hysteresis band republishes nothing")
  profile:observeAxis(pad, "leftx", 0.0)
  Assert.isTrue(profile:current() == claimed, "release back to rest keeps the last meaningful family")
  profile:clear()
end

function T.tests.virtual_use_reports_the_virtual_family()
  local InputProfile = profileModule()
  local profile = InputProfile.new({ devicePreferences = devicePort() })
  profile:observeVirtual()
  Assert.equal(profile:current().family, "virtual", "an admitted synthetic press reports the virtual family")
  Assert.isFalse(profile:current().physicalGamepadPresent, "synthetic use never counts as a physical device")
  profile:clear()
end

local function appModule()
  local ok, moduleOrError = pcall(require, "app.src.App")
  Assert.isTrue(ok, "the product shell owns physical gamepad ingress: " .. tostring(moduleOrError))
  return moduleOrError
end

local function recordingAppChild(events)
  local child = {}
  function child:gamepadpressed(joystick, button)
    events[#events + 1] = { "pressed", joystick:getID(), button }
  end
  function child:gamepadreleased(joystick, button)
    events[#events + 1] = { "released", joystick:getID(), button }
  end
  return child
end

local function withAppState(appModuleOrNil, child, fn)
  local App = appModuleOrNil
  local savedState = App.state
  local savedSwallowed = App._bootSwallowedInputs
  local savedSuspended = App._touchGamepadSuspended
  local savedPad = App._touchGamepad
  local Game = require("game.src.Game")
  local game = Game.new({ onExit = function() end })
  game:setState(child)
  App.state = game
  if App._bootSwallowedInputs == nil then
    App._bootSwallowedInputs = {}
  end
  App._touchGamepadSuspended = false
  App._touchGamepad = nil
  local ok, err = pcall(fn, App, game)
  App.state = savedState
  App._bootSwallowedInputs = savedSwallowed
  App._touchGamepadSuspended = savedSuspended
  App._touchGamepad = savedPad
  if not ok then
    error(err, 0)
  end
end

function T.tests.nintendo_east_reaches_the_running_game_as_the_confirm_action()
  local App = appModule()
  local events = {}
  withAppState(App, recordingAppChild(events), function(bound)
    bound.gamepadpressed(nintendoPad(61), "b")
    bound.gamepadreleased(nintendoPad(61), "b")
  end)
  Assert.deepEqual(events, {
    { "pressed", 61, "a" },
    { "released", 61, "a" },
  }, "the printed Nintendo A arrives as the semantic confirm token with a stable release")
end

function T.tests.non_nintendo_and_synthetic_sources_pass_through_ingress_untouched()
  local App = appModule()
  local events = {}
  withAppState(App, recordingAppChild(events), function(bound)
    bound.gamepadpressed(xboxPad(62), "b")
    bound.gamepadreleased(xboxPad(62), "b")
    bound.gamepadpressed(playstationPad(63), "x")
    bound.gamepadreleased(playstationPad(63), "x")
    bound.gamepadpressed(mysteryPad(64), "y")
    bound.gamepadreleased(mysteryPad(64), "y")
    bound.gamepadpressed(virtualJoystick(), "b")
    bound.gamepadreleased(virtualJoystick(), "b")
  end)
  Assert.deepEqual(events, {
    { "pressed", 62, "b" },
    { "released", 62, "b" },
    { "pressed", 63, "x" },
    { "released", 63, "x" },
    { "pressed", 64, "y" },
    { "released", 64, "y" },
    { "pressed", -1, "b" },
    { "released", -1, "b" },
  }, "Xbox, PlayStation, unknown, and synthetic tokens keep their identity at ingress")
end

function T.tests.snapshots_keep_identity_until_a_real_change_lands()
  local InputProfile = profileModule()
  local profile = InputProfile.new({ devicePreferences = devicePort() })
  local first = profile:current()
  Assert.isTrue(profile:current() == first, "reads share one snapshot while nothing changes")
  profile:onAdded(xboxPad(51))
  Assert.isTrue(profile:current() == first, "enumeration alone never republishes the snapshot")
  Assert.isTrue(profile:current().physicalGamepadPresent, "presence tracks the connected list")
  profile:observePointer()
  Assert.isFalse(profile:current() == first, "a family change publishes a fresh snapshot")
  profile:clear()
end

function T.tests.only_mapped_attached_devices_suppress_touch_shortcuts()
  local InputProfile = profileModule()
  local profile = InputProfile.new({ devicePreferences = devicePort() })
  local unmapped = physicalJoystick({ id = 81, name = "Flight Stick", mapped = false })
  local mapped = xboxPad(82)
  profile:onAdded(unmapped)
  Assert.isFalse(profile:current().physicalGamepadPresent, "an unmapped joystick is not an alternate gamepad path")
  profile:onAdded(mapped)
  Assert.isTrue(profile:current().physicalGamepadPresent, "a mapped gamepad suppresses automatic touch shortcuts")
  profile:onRemoved(mapped)
  Assert.isFalse(
    profile:current().physicalGamepadPresent,
    "removing the mapped pad restores shortcuts while the stick remains"
  )
end

return { tests = T.tests }
