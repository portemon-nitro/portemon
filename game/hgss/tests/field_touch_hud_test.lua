-- The closed-field touch affordances over the shared shortcut geometry: the
-- bottom-left menu probe sends one semantic menu edge and never the field
-- pointer, committed shortcut visibility gates both paint and hit, hit
-- targets stay large and disjoint inside the usable rect, modal owners
-- reject the whole closed HUD, and geometry changes forget held captures.

local Assert = require("tests.support.Assert")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldSession = require("libs.hgss.src.field.FieldSession")
local FieldShortcutSlide = require("game.hgss.src.field.FieldShortcutSlide")
local FieldInput = require("libs.hgss.src.field.FieldInput")
local FieldPresentationResources = require("game.hgss.src.field.FieldPresentationResources")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local StartMenuInterface = require("game.hgss.src.field.StartMenuInterface")
local InactiveMonNaming = require("tests.support.InactiveMonNaming")

local T = {}

local BOUNDS = { x = 0, y = 0, width = 256, height = 192 }
local MENU_PROBE = { x = 28, y = 164 }
local TAB_PROBE = { x = 210, y = 70 }

local function shortcutResources(width, height, pixelRatio)
  local manifest = FieldUiFixture.manifest()
  FieldUiFixture.addStartMenuIconContract(manifest)
  local measurement = {
    width = width,
    height = height,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = width, height = height },
      touch = true,
      role = "world",
    }),
    pixelRatio = pixelRatio or 1,
    signature = "test:" .. width .. "x" .. height,
  }
  local function measureDisplay()
    return measurement
  end
  return {
    uiManifest = manifest,
    _shortcutLayout = ApplicationPresentation.new(StartMenuInterface.defaults()),
    _measureDisplay = measureDisplay,
  }
end

local function devicePort(shortcuts, touchMode)
  return {
    current = function()
      return {
        schema = "portemon-device-preferences-v2",
        volumePercent = 80,
        touchMode = touchMode or "tap",
        shortcuts = shortcuts,
        vibration = false,
        gamepadLayout = "auto",
        performanceOverlay = "off",
      }
    end,
  }
end

local function inputProfile(keyboardPresent, physicalGamepadPresent, family)
  return {
    current = function()
      return {
        family = family or "pointer",
        physicalGamepadPresent = physicalGamepadPresent,
        keyboardPresent = keyboardPresent,
        lastController = nil,
      }
    end,
  }
end

local function singleTouchTopology(width, height)
  return ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = width, height = height },
    safeRect = { x = 0, y = 0, width = width, height = height },
    touch = true,
    role = "world",
  })
end

-- A FieldState double over the real input owner and the real shortcut
-- slide: only the closed-HUD geometry seam is stubbed, answering the tab
-- area and declining the menu probe, so routing and capture stay real.
local function hudState(calls, options)
  options = options or {}
  local slide = FieldShortcutSlide.new(72)
  local toggles = 0
  local resources = {
    closedHudMenuPlan = function()
      return { menu = { hit = { x = 8, y = 144, width = 40, height = 40 } } }
    end,
    shortcutAt = function(_, registeredCount, shoesVisible, _, _, x, y)
      if x == TAB_PROBE.x and y == TAB_PROBE.y and registeredCount >= 1 then
        return 1
      end
      if x == 190 and y == 150 and shoesVisible then
        return "running_shoes"
      end
      return nil
    end,
  }
  local input = {}
  for _, name in ipairs({ "pressDirection", "pointerDown", "pointerMove", "pointerUp", "pressMenu", "releaseMenu" }) do
    input[name] = function(_, ...)
      calls[#calls + 1] = { name, ... }
    end
  end
  function input.pressRegisteredSlot(_, slot, source)
    calls[#calls + 1] = { "pressRegisteredSlot", slot, source }
  end
  function input.releaseRegisteredSlot(_, slot, source)
    calls[#calls + 1] = { "releaseRegisteredSlot", slot, source }
  end
  local state = setmetatable({
    runtime = {
      input = input,
      actionKeys = {},
      cancelKeys = {},
      menuKeys = { tab = true },
      monNaming = InactiveMonNaming.new(),
      shortcutSlide = slide,
      viewport = { worldViewport = BOUNDS },
      devicePreferences = options.devicePreferences or devicePort("auto"),
      inputProfile = options.profile or inputProfile(false, false),
      fieldShortcuts = function()
        return { runningShoes = { locked = false }, registeredItems = { "icon_box" } }
      end,
      toggleRunningShoesLock = function()
        toggles = toggles + 1
      end,
    },
    presentationResources = resources,
    _hapticFeedback = options.hapticFeedback,
    topologyProvider = function(width, height)
      return singleTouchTopology(width, height)
    end,
    _shortcutTabPresses = {},
    _menuPresses = {},
    _suppressedHudPointers = {},
    _stalePointerTails = {},
  }, FieldState)
  state._presentedClosedHudPlan = {
    menu = { hit = { x = 8, y = 144, width = 40, height = 40 } },
    shoes = { hit = { x = 190, y = 150, width = 32, height = 32 } },
    slots = { [1] = { hit = { x = TAB_PROBE.x - 16, y = TAB_PROBE.y - 16, width = 32, height = 32 } } },
  }
  state._closedHudRevision = 0
  state._presentedClosedHudRevision = 0
  return state, toggles
end

local function hasCall(calls, name, source)
  for _, call in ipairs(calls) do
    if call[1] == name and (source == nil or call[2] == source or call[3] == source) then
      return true
    end
  end
  return false
end

function T.closed_menu_probe_sends_one_semantic_menu_edge_and_never_the_field_pointer()
  local calls = {}
  local effects = {}
  local state = hudState(calls, {
    hapticFeedback = function(kind, source)
      effects[#effects + 1] = { kind, source }
    end,
  })
  state:touchpressed(7, MENU_PROBE.x, MENU_PROBE.y)
  Assert.isFalse(hasCall(calls, "pressMenu", "touch:7"), "menu activation waits for the completed click")
  state:touchreleased(7, MENU_PROBE.x, MENU_PROBE.y)
  Assert.isTrue(hasCall(calls, "pressMenu", "touch:7"), "the menu probe must press the semantic menu source")
  Assert.isTrue(hasCall(calls, "releaseMenu", "touch:7"), "the menu probe must release its own menu source")
  Assert.isFalse(hasCall(calls, "pointerDown", "touch:7"), "a consumed menu gesture never reaches the field pointer")
  Assert.isFalse(hasCall(calls, "pointerUp", "touch:7"), "the menu release never reaches the field pointer either")
  Assert.deepEqual(effects, {}, "menu feedback waits for the admitted semantic outcome")
end

function T.closed_menu_drag_does_not_activate()
  local calls = {}
  local effects = {}
  local state = hudState(calls, {
    hapticFeedback = function(kind, source)
      effects[#effects + 1] = { kind, source }
    end,
  })
  state:touchpressed(7, MENU_PROBE.x, MENU_PROBE.y)
  state:touchmoved(7, MENU_PROBE.x + FieldInput.TOUCH_DRAG_THRESHOLD_PIXELS + 1, MENU_PROBE.y, 0, 0)
  state:touchreleased(7, MENU_PROBE.x, MENU_PROBE.y)
  Assert.isFalse(hasCall(calls, "pressMenu", "touch:7"), "dragged menu gestures do not activate")
  Assert.deepEqual(effects, {}, "a cancelled gesture has no acceptance effect")
end

function T.hidden_shortcuts_leave_their_host_area_to_the_field()
  local calls = {}
  local state = hudState(calls, { devicePreferences = devicePort("off") })
  state:touchpressed(7, TAB_PROBE.x, TAB_PROBE.y)
  state:touchreleased(7, TAB_PROBE.x, TAB_PROBE.y)
  Assert.isFalse(
    hasCall(calls, "pressRegisteredSlot", "touch:7"),
    "a hidden shortcut tab must not hold its registered slot"
  )
  Assert.isTrue(
    hasCall(calls, "pointerDown", "touch:7"),
    "the declined tab press falls through to the ordinary field pointer"
  )
end

function T.pad_mode_disables_world_touch_but_keeps_mouse_navigation()
  local calls = {}
  local state = hudState(calls, { devicePreferences = devicePort("auto", "pad") })
  Assert.isFalse(state:_acceptsWorldPointer(true), "PAD mode declines real world touches")
  Assert.isTrue(state:_acceptsWorldPointer(false), "the committed touch mode does not disable desktop mouse input")
end

function T.automatic_shortcuts_follow_host_facts_not_incidental_input()
  local visibleCalls = {}
  local visible = hudState(visibleCalls, { profile = inputProfile(false, false) })
  visible:touchpressed(7, TAB_PROBE.x, TAB_PROBE.y)
  visible:touchreleased(7, TAB_PROBE.x, TAB_PROBE.y)
  Assert.isTrue(
    hasCall(visibleCalls, "pressRegisteredSlot", "touch:7"),
    "a touch display with no observed keyboard or pad shows the cluster"
  )
  local hiddenCalls = {}
  local hidden = hudState(hiddenCalls, { profile = inputProfile(true, false, "keyboard") })
  hidden:touchpressed(7, TAB_PROBE.x, TAB_PROBE.y)
  hidden:touchreleased(7, TAB_PROBE.x, TAB_PROBE.y)
  Assert.isFalse(
    hasCall(hiddenCalls, "pressRegisteredSlot", "touch:7"),
    "an observed keyboard hides the automatic cluster without changing the committed choice"
  )
  Assert.isTrue(
    hasCall(hiddenCalls, "pointerDown", "touch:7"),
    "the hidden tab press falls through to the ordinary field pointer"
  )
end

function T.open_start_menu_keeps_its_natural_scale_on_high_dpi_displays()
  local resources = shortcutResources(512, 384, 2)
  local pane = resources._shortcutLayout:resolve(resources._measureDisplay(), {}).panes[1]
  local scale = assert(pane and pane.placement and pane.placement.scale, "the shortcut layout resolves its scale")
  Assert.equal(scale, 2, "the open Start Menu keeps the natural host fit instead of inheriting the closed-HUD cap")
end

function T.closed_hud_resolves_the_two_physical_pixel_cap_once()
  for _, ratio in ipairs({ 1, 1.5, 2, 3 }) do
    local resources = shortcutResources(1024, 768, ratio)
    resources.textRenderer = {
      textWidth = function()
        return 40
      end,
    }
    local bounds = { x = 0, y = 0, width = 1024, height = 768 }
    local plan = assert(FieldPresentationResources.closedHudMenuPlan(resources, bounds, nil, 0, false, 0))
    Assert.near(
      plan.placement.scale * ratio,
      2,
      1e-9,
      "the closed-HUD placement reaches two physical pixels per source pixel when space permits"
    )
  end
end

function T.combined_closed_hud_plan_keeps_menu_and_shortcuts_independently_reachable()
  local resources = shortcutResources(256, 192)
  local bounds = BOUNDS
  resources.textRenderer = {
    textWidth = function()
      return 40
    end,
  }
  resources.textRenderer = {
    textWidth = function()
      return 40
    end,
  }
  local profile = { family = "keyboard" }
  local menu = assert(FieldPresentationResources.closedHudMenuRect(resources, bounds, profile))
  local menuX = math.floor(menu.hit.x + menu.hit.width / 2)
  local menuY = math.floor(menu.hit.y + menu.hit.height / 2)
  Assert.equal(
    FieldPresentationResources.shortcutAt(resources, 1, false, 0, bounds, menuX, menuY, profile),
    "menu",
    "the combined plan gives the visible menu its own target"
  )
  local slotX, slotY
  for y = 0, bounds.height - 1 do
    for x = 0, bounds.width - 1 do
      if FieldPresentationResources.shortcutAt(resources, 1, false, 0, bounds, x, y, profile) == 1 then
        slotX, slotY = x, y
        break
      end
    end
    if slotX ~= nil then
      break
    end
  end
  Assert.notNil(slotX, "the registered shortcut remains reachable beside the menu")
end

function T.narrow_closed_hud_gives_the_menu_first_refusal_inside_its_hit_bounds()
  local resources = shortcutResources(240, 180)
  local bounds = { x = 0, y = 0, width = 240, height = 180 }
  resources.textRenderer = {
    textWidth = function()
      return 40
    end,
  }
  local profile = { family = "keyboard" }
  Assert.isNil(
    FieldPresentationResources.closedHudMenuRect(resources, bounds, profile),
    "the closed HUD is omitted when the narrow viewport cannot fit its plan"
  )
  Assert.isNil(
    FieldPresentationResources.shortcutAt(resources, 1, false, 0, bounds, 100, 100, profile),
    "an omitted narrow HUD advertises no shortcut targets"
  )
end

function T.shortcut_hit_targets_cover_44_host_pixels_and_stay_disjoint()
  local resources = shortcutResources(256, 192)
  local answered = {}
  for y = 0, BOUNDS.height - 1 do
    for x = 0, BOUNDS.width - 1 do
      local hit = FieldPresentationResources.shortcutAt(resources, 2, true, 0, BOUNDS, x, y)
      if hit ~= nil then
        local slot = answered[hit]
        if slot == nil then
          slot = { minX = x, maxX = x, minY = y, maxY = y }
          answered[hit] = slot
        else
          slot.minX = math.min(slot.minX, x)
          slot.maxX = math.max(slot.maxX, x)
          slot.minY = math.min(slot.minY, y)
          slot.maxY = math.max(slot.maxY, y)
        end
      end
    end
  end
  local first = assert(answered[1], "the first tab answers somewhere")
  local second = assert(answered[2], "the second tab answers somewhere")
  for _, slot in ipairs({ first, second }) do
    Assert.isTrue(slot.maxX - slot.minX + 1 >= 44, "shortcut hit width reaches 44 host pixels")
    Assert.isTrue(slot.maxY - slot.minY + 1 >= 44, "shortcut hit height reaches 44 host pixels")
  end
  local disjoint = first.maxX < second.minX
    or second.maxX < first.minX
    or first.maxY < second.minY
    or second.maxY < first.minY
  Assert.isTrue(disjoint, "adjacent shortcut hits never overlap")
  local shoes = assert(answered.running_shoes, "the shoes button answers somewhere")
  Assert.isTrue(shoes.maxX - shoes.minX + 1 >= 44, "shoes hit width reaches 44 host pixels")
  Assert.isTrue(shoes.maxY - shoes.minY + 1 >= 44, "shoes hit height reaches 44 host pixels")
end

function T.shortcut_hit_boundaries_include_and_exclude_on_adjacent_pixels()
  local resources = shortcutResources(256, 192)
  local edge = nil
  for x = 190, 220 do
    if FieldPresentationResources.shortcutAt(resources, 1, false, 0, BOUNDS, x, TAB_PROBE.y) == 1 then
      edge = x
      break
    end
  end
  Assert.notNil(edge, "the first tab starts answering inside the scan")
  Assert.isNil(
    FieldPresentationResources.shortcutAt(resources, 1, false, 0, BOUNDS, edge - 1, TAB_PROBE.y),
    "the pixel left of the tab edge misses"
  )
  Assert.isNil(
    FieldPresentationResources.shortcutAt(resources, 1, false, 0, BOUNDS, 190, TAB_PROBE.y),
    "points left of the tabs miss"
  )
  Assert.isNil(
    FieldPresentationResources.shortcutAt(resources, 1, false, 0, BOUNDS, TAB_PROBE.x, 98),
    "the pixel below the first tab misses"
  )
  Assert.equal(
    FieldPresentationResources.shortcutAt(resources, 1, false, 0, BOUNDS, TAB_PROBE.x, 97),
    1,
    "the last row of the first tab answers"
  )
end

function T.fully_clipped_shortcuts_have_no_hit_region_during_the_return_slide()
  local resources = shortcutResources(256, 192)
  local bounds = BOUNDS
  resources.textRenderer = {
    textWidth = function()
      return 40
    end,
  }
  local profile = { family = "keyboard" }
  local plan = assert(FieldPresentationResources.closedHudPlan(resources, bounds, 1, false, 64, profile, true))
  Assert.isNil(plan.slots[1], "the wholly clipped tab has no hit rectangle in the plan")
  for x = bounds.x, bounds.x + bounds.width - 1 do
    Assert.isNil(
      FieldPresentationResources.shortcutAt(resources, 1, false, 64, bounds, x, 170),
      "a tab that has not re-entered the viewport cannot answer a touch"
    )
  end
end

function T.sliding_plan_rectangles_stay_bounded_and_disjoint()
  local resources = shortcutResources(256, 192)
  resources.textRenderer = {
    textWidth = function()
      return 40
    end,
  }
  local profile = { family = "keyboard" }
  for _, offset in ipairs({ 0, 16, 48, 64, 72 }) do
    local plan = FieldPresentationResources.closedHudPlan(resources, BOUNDS, 2, true, offset, profile, true)
    if plan ~= nil then
      local entries = { assert(plan.menu).hit }
      for slot = 1, 2 do
        local entry = plan.slots[slot]
        if entry ~= nil then
          entries[#entries + 1] = entry.hit
        end
      end
      if plan.shoes ~= nil then
        entries[#entries + 1] = plan.shoes.hit
      end
      for first = 1, #entries do
        local a = entries[first]
        Assert.isTrue(a.x >= BOUNDS.x and a.y >= BOUNDS.y, "hit rectangles start inside the viewport")
        Assert.isTrue(
          a.x + a.width <= BOUNDS.width and a.y + a.height <= BOUNDS.height,
          "hit rectangles end inside the viewport"
        )
        for second = first + 1, #entries do
          local b = entries[second]
          local disjoint = a.x + a.width <= b.x
            or b.x + b.width <= a.x
            or a.y + a.height <= b.y
            or b.y + b.height <= a.y
          Assert.isTrue(disjoint, "visible controls have pairwise disjoint hit rectangles")
        end
      end
    end
  end
end

function T.menu_slides_left_with_the_shared_hud_offset()
  local resources = shortcutResources(256, 192)
  resources.textRenderer = {
    textWidth = function()
      return 40
    end,
  }
  local profile = { family = "keyboard" }
  local rest = assert(FieldPresentationResources.closedHudPlan(resources, BOUNDS, 0, false, 0, profile, true))
  local slid = assert(FieldPresentationResources.closedHudPlan(resources, BOUNDS, 0, false, 16, profile, true))
  Assert.equal(
    slid.menu.visual.x,
    rest.menu.visual.x - 16,
    "the menu tracks the shared slide offset toward the left edge"
  )
  Assert.equal(slid.menu.hit.y, rest.menu.hit.y, "the menu keeps its row while sliding")
  local menuX = math.floor(slid.menu.hit.x + slid.menu.hit.width / 2)
  local menuY = math.floor(slid.menu.hit.y + slid.menu.hit.height / 2)
  Assert.equal(
    FieldPresentationResources.shortcutAt(resources, 0, false, 16, BOUNDS, menuX, menuY, profile, true),
    "menu",
    "hit testing follows the slid menu"
  )
  Assert.isNil(
    FieldPresentationResources.closedHudPlan(resources, BOUNDS, 0, false, 200, profile, true),
    "a fully slid menu leaves no plan behind"
  )
end

function T.menu_button_paints_transparent_label_with_badge_left_of_text()
  local realGraphics = assert(love and love.graphics, "the HUD test runs inside the L\214VE process")
  local captured = {}
  local stubGraphics = {
    push = function() end,
    pop = function() end,
    origin = function() end,
    intersectScissor = function() end,
    translate = function() end,
    scale = function() end,
    setColor = function() end,
    rectangle = function() end,
    getLineWidth = function()
      return 1
    end,
    setLineWidth = function() end,
    newQuad = function()
      return {}
    end,
  }
  love.graphics = stubGraphics
  local ok, err = pcall(function()
    local resources = setmetatable({
      textRenderer = {
        fontDef = { palette = { [2] = { 1, 1, 1 }, [3] = { 0, 0, 0 }, [16] = { 255, 255, 255 } } },
        textWidth = function()
          return 40
        end,
        drawTextWithPalette = function(_, label, x, _, palette)
          captured.label = label
          captured.labelX = x
          captured.palette = palette
        end,
      },
      _inputGlyphLease = {
        width = 64,
        height = 64,
        drawQuad = function(_, _, _, x, _, _, sx, sy)
          captured.badgeX = x
          captured.badgeScaleX = sx
          captured.badgeScaleY = sy
        end,
      },
    }, FieldPresentationResources)
    resources:drawClosedHudMenu({
      visualLogical = { x = 0, y = 0, width = 100, height = 22 },
      hint = { x = 1, y = 2, width = 10, height = 12 },
    }, {
      frame = { x = 0, y = 0, width = 100, height = 22 },
      scale = 1,
      origin = { x = 0, y = 0 },
      clipRect = { x = 0, y = 0, width = 100, height = 22 },
    })
    -- captured inside the pcall while the stub graphics are installed
  end)
  love.graphics = realGraphics
  if not ok then
    error(err, 0)
  end
  Assert.equal(captured.label, "MENU")
  local palette = assert(captured.palette, "the menu label draws through a palette")
  Assert.equal(
    palette.background.a,
    0,
    "the label background stays transparent over the green face"
  )
  Assert.deepEqual(
    { palette.foreground.r, palette.foreground.g, palette.foreground.b },
    { 255, 255, 255 },
    "the label ink is white over the green face"
  )
  Assert.equal(captured.badgeX, 8, "the key badge rides the button's left pad")
  Assert.equal(captured.badgeScaleX, 0.75, "the key badge draws under native size")
  Assert.equal(captured.badgeScaleY, 0.75, "the key badge keeps uniform scale")
  Assert.equal(
    captured.labelX,
    captured.badgeX + 10 * 0.75 + 4,
    "the label starts past the scaled badge plus the badge gap"
  )
end

function T.transition_closes_the_closed_hud_input_gate()
  local state = setmetatable({
    runtime = {
      transition = { phase = "fade_out" },
      destinationWorldPresentable = function()
        return true
      end,
      overworld = {
        isPresent = function()
          return true
        end,
      },
    },
    battleEnvelope = nil,
  }, FieldState)
  Assert.isFalse(
    state:_hudMenuOwnersClear(),
    "a warp transition still closes the closed-HUD input gate"
  )
  state.runtime.transition.phase = "idle"
  Assert.isTrue(state:_hudMenuOwnersClear(), "an idle transition reopens the input gate")
end

-- The real roaming guard rejects while dialogue owns the field; the
-- closed-HUD press must decline exactly there instead of toggling shoes or
-- holding a slot.
local function roamingSession(dialogueModal, battleActive)
  return setmetatable({
    dialogue = {
      isModal = function()
        return dialogueModal
      end,
    },
    signpost = {
      isModal = function()
        return false
      end,
    },
    menuHost = {
      isModal = function()
        return false
      end,
    },
    contextChoice = {
      isActive = function()
        return false
      end,
    },
    scriptScheduler = {
      playerMovementLocked = function()
        return false
      end,
    },
    pokegearApplications = {
      isActive = function()
        return false
      end,
    },
    battleActive = battleActive,
  }, { __index = FieldSession })
end

function T.modal_owners_reject_closed_hud_presses()
  local dialogueSession = roamingSession(true, false)
  Assert.isFalse(
    FieldSession.isRoamingFree(dialogueSession),
    "the existing roaming guard already rejects while dialogue owns the field"
  )
  local battleSession = roamingSession(false, true)
  Assert.isFalse(FieldSession.isRoamingFree(battleSession), "the existing roaming guard already rejects in battle")
  for _, session in ipairs({ dialogueSession, battleSession }) do
    local calls = {}
    local state = hudState(calls)
    state.runtime.session = session
    state:touchpressed(7, TAB_PROBE.x, TAB_PROBE.y)
    state:touchreleased(7, TAB_PROBE.x, TAB_PROBE.y)
    Assert.isFalse(
      hasCall(calls, "pressRegisteredSlot", "touch:7"),
      "a modal owner must decline the closed-HUD tab press"
    )
    Assert.isTrue(
      hasCall(calls, "pointerDown", "touch:7"),
      "the declined press falls through instead of holding gameplay state"
    )
  end
end

function T.open_start_menu_rejects_closed_hud_presses_through_the_hidden_slide()
  local calls = {}
  local state = hudState(calls)
  local slide = assert(state.runtime.shortcutSlide, "the closed HUD owns its slide")
  slide:updateFixed(true)
  while not slide:isHidden() do
    slide:updateFixed(true)
  end
  state:touchpressed(7, TAB_PROBE.x, TAB_PROBE.y)
  Assert.isTrue(hasCall(calls, "pointerDown", "touch:7"), "a slid-out tab falls through to the field pointer")
  Assert.isFalse(hasCall(calls, "pressRegisteredSlot", "touch:7"), "a slid-out tab holds no slot")
end

function T.application_owns_a_pointer_over_the_closed_menu_affordance()
  local calls = {}
  local effects = {}
  local state = hudState(calls, {
    hapticFeedback = function(kind, source)
      effects[#effects + 1] = { kind, source }
    end,
  })
  state.runtime.applicationHost = {
    isActive = function()
      return true
    end,
  }
  state:touchpressed(7, MENU_PROBE.x, MENU_PROBE.y)
  state:touchreleased(7, MENU_PROBE.x, MENU_PROBE.y)
  Assert.isTrue(hasCall(calls, "pointerDown", "touch:7"), "the active application receives its overlapping press")
  Assert.isTrue(hasCall(calls, "pointerUp", "touch:7"), "the active application receives its matching release")
  Assert.isFalse(hasCall(calls, "pressMenu", "touch:7"), "the dormant menu button captures no application gesture")
  Assert.deepEqual(effects, {}, "the dormant menu emits no acceptance effect")
end

function T.captured_shortcut_gestures_never_leak_into_the_field_pointer_lane()
  local calls = {}
  local state = hudState(calls)
  state:touchpressed(7, TAB_PROBE.x, TAB_PROBE.y)
  state:touchmoved(7, 12, 34)
  state:touchreleased(7, 12, 34)
  Assert.isTrue(hasCall(calls, "pressRegisteredSlot", "touch:7"), "the tab press holds its slot")
  Assert.isTrue(hasCall(calls, "releaseRegisteredSlot", "touch:7"), "the tab release frees its slot exactly once")
  local moves, ups = 0, 0
  for _, call in ipairs(calls) do
    if call[1] == "pointerMove" and call[2] == "touch:7" then
      moves = moves + 1
    end
    if call[1] == "pointerUp" and call[2] == "touch:7" then
      ups = ups + 1
    end
  end
  Assert.equal(moves, 0, "a captured HUD gesture never moves the field pointer")
  Assert.equal(ups, 0, "a captured HUD gesture never releases into the field pointer")
end

function T.geometry_change_forgets_held_hud_captures()
  local calls = {}
  local state = hudState(calls)
  state.runtime.resizePresentation = function() end
  state:touchpressed(7, TAB_PROBE.x, TAB_PROBE.y)
  state:resize(512, 384)
  Assert.isNil(
    state._shortcutTabPresses["touch:7"],
    "remeasure must forget the held HUD capture so its stale tail stays suppressed"
  )
end

function T.focus_loss_clears_held_shortcut_sources_before_a_fresh_press()
  local input = FieldInput.new()
  local state = setmetatable({
    runtime = {
      input = input,
      actionKeys = {},
      cancelKeys = {},
      menuKeys = { tab = true },
      monNaming = InactiveMonNaming.new(),
      shortcutSlide = FieldShortcutSlide.new(72),
      viewport = { worldViewport = BOUNDS },
      fieldShortcuts = function()
        return { runningShoes = { locked = false }, registeredItems = { "icon_box" } }
      end,
      toggleRunningShoesLock = function() end,
    },
    presentationResources = {
      shortcutAt = function(_, registeredCount, _, _, _, _, _)
        if registeredCount >= 1 then
          return 1
        end
        return nil
      end,
    },
    _shortcutTabPresses = {},
    _menuPresses = {},
    _suppressedHudPointers = {},
    _stalePointerTails = {},
    _presentedClosedHudPlan = {
      slots = { [1] = { hit = { x = TAB_PROBE.x - 16, y = TAB_PROBE.y - 16, width = 32, height = 32 } } },
    },
    _closedHudRevision = 0,
    _presentedClosedHudRevision = 0,
  }, FieldState)
  state:touchpressed(7, TAB_PROBE.x, TAB_PROBE.y)
  Assert.equal(input:snapshot().registeredSlotPressed, 1, "the tab press holds its slot")
  state:focus(false)
  Assert.equal(
    input:snapshot().registeredSlotPressed,
    nil,
    "focus loss clears the held slot without emitting a second edge"
  )
  state:touchreleased(7, TAB_PROBE.x, TAB_PROBE.y)
  Assert.equal(input:snapshot().registeredSlotPressed, nil, "the stale tail releases nothing")
  state._presentedClosedHudPlan = {
    slots = { [1] = { hit = { x = TAB_PROBE.x - 16, y = TAB_PROBE.y - 16, width = 32, height = 32 } } },
  }
  state._presentedClosedHudRevision = state._closedHudRevision
  state:touchpressed(7, TAB_PROBE.x, TAB_PROBE.y)
  Assert.equal(input:snapshot().registeredSlotPressed, 1, "a fresh press after focus loss holds its slot again")
  state:touchreleased(7, TAB_PROBE.x, TAB_PROBE.y)
end

-- The MENU button label rides a dark shadow for contrast against the green
-- face, and the face carries its intermediate mid-band between the split
-- tones (tmp/menushades.png): the shadow matches the reference dark gray
-- and one mid-band rect paints in the inner-border green at the split.
function T.menu_button_uses_dark_shadow_and_mid_face_shading()
  local realGraphics = assert(love and love.graphics, "the HUD test runs inside the L\214VE process")
  local capturedPalette = nil
  local rects = {}
  local current = { 1, 1, 1, 1 }
  local stubGraphics = {
    push = function() end,
    pop = function() end,
    origin = function() end,
    intersectScissor = function() end,
    translate = function() end,
    scale = function() end,
    setColor = function(r, g, b, a)
      current = { r, g, b, a }
    end,
    rectangle = function(mode, x, y, w, h)
      rects[#rects + 1] = { mode = mode, x = x, y = y, w = w, h = h, color = { current[1], current[2], current[3], current[4] } }
    end,
    getLineWidth = function()
      return 1
    end,
    setLineWidth = function() end,
    newQuad = function()
      return {}
    end,
  }
  love.graphics = stubGraphics
  local ok, err = pcall(function()
    local resources = setmetatable({
      textRenderer = {
        fontDef = { palette = { [2] = { 1, 1, 1 }, [3] = { 0, 0, 0 }, [16] = { 255, 255, 255 } } },
        textWidth = function()
          return 40
        end,
        drawTextWithPalette = function(_, _, _, _, palette)
          capturedPalette = palette
        end,
      },
    }, FieldPresentationResources)
    resources:drawClosedHudMenu({
      visualLogical = { x = 0, y = 0, width = 100, height = 22 },
      hint = nil,
    }, {
      frame = { x = 0, y = 0, width = 100, height = 22 },
      scale = 1,
      origin = { x = 0, y = 0 },
      clipRect = { x = 0, y = 0, width = 100, height = 22 },
    })
  end)
  love.graphics = realGraphics
  if not ok then
    error(err, 0)
  end
  local palette = assert(capturedPalette, "the menu label draws through a palette")
  Assert.deepEqual(
    { palette.shadow.r, palette.shadow.g, palette.shadow.b },
    { 105, 105, 105 },
    "the label shadow is the darker reference gray"
  )
  local midGreen = { 24 / 255, 170 / 255, 89 / 255, 1 }
  local found = false
  for _, rect in ipairs(rects) do
    local color = rect.color
    if
      math.abs(color[1] - midGreen[1]) < 1e-9
      and math.abs(color[2] - midGreen[2]) < 1e-9
      and math.abs(color[3] - midGreen[3]) < 1e-9
      and rect.w == 94
      and rect.h == 2
      and rect.x == 3
      and rect.y == 11
    then
      found = true
    end
  end
  Assert.isTrue(found, "the face carries its intermediate mid-band at the split")
end

return { tests = T }
