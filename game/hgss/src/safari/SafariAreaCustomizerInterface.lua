-- The pure two-pane Safari area customizer presentation. The retail
-- application selects GX_DISP_SELECT_SUB_MAIN: engine MAIN is the
-- lower touch screen and engine SUB is the upper screen. The plan
-- preserves that engine-to-physical mapping (MAIN interactive on the
-- auxiliary/lower pane, SUB non-interactive on the world/upper pane)
-- while shared ApplicationLayout stays untouched. Wide single
-- displays place SUB left and MAIN right; tall/nativeLike stack SUB
-- above MAIN. Every pane keeps both full native surfaces visible;
-- only the below-1x leaf uses fractional scale. Draw and pointer
-- inverse share the identical plan, and the exported geometry tables
-- below are the one source for both paint and hit rects. Keyboard
-- navigation stays controller policy over the same semantic actions
-- the plan binds. Pure geometry: no love, no input capture.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local MenuSurface = require("libs.ui.src.MenuSurface")

---@class SafariAreaCustomizerInterface
local SafariAreaCustomizerInterface = {}

SafariAreaCustomizerInterface.MAIN_NATIVE = { id = "main", width = 256, height = 192 }
SafariAreaCustomizerInterface.SUB_NATIVE = { id = "sub", width = 256, height = 192 }

-- The finite modal input key behind the per-open session: active only
-- while the committed bundle admits input.
SafariAreaCustomizerInterface.INPUT_KEY = "safari-area-customizer"
SafariAreaCustomizerInterface.INACTIVE_INPUT_KEY = "safari-area-customizer-inactive"

local LAYER = "controls"

-- Retail sprite-center grids: slot pictures sit at (56 + 72c, 56 + 72r)
-- and area-page pictures at (48 + 80c, 56 + 72r); touch rectangles
-- cover the picture cells around those centers.
local SLOT_CENTERS = {
  { 56, 56 },
  { 128, 56 },
  { 200, 56 },
  { 56, 128 },
  { 128, 128 },
  { 200, 128 },
}
local AREA_CENTERS = {
  { 48, 56 },
  { 128, 56 },
  { 208, 56 },
  { 48, 128 },
  { 128, 128 },
  { 208, 128 },
}
-- Native touch rectangles (gSafariAreaCustomizerSlotHitboxes /
-- gSafariAreaCustomizerAreaHitboxes, top/bottom/left/right bytes):
-- 64x64 picture rects, the cancel rect at the foot of the pane,
-- and the page arrows along the top edge.
local EXIT_RECT = { x = 192, y = 168, width = 64, height = 24 }
local PAGE_PREV_RECT = { x = 64, y = 6, width = 32, height = 20 }
local PAGE_NEXT_RECT = { x = 160, y = 6, width = 32, height = 20 }

---@param slot integer zero-based slot
---@return table<string, integer> rect
local function slotRect(slot)
  return { x = 24 + 72 * (slot % 3), y = 24 + 72 * math.floor(slot / 3), width = 64, height = 64 }
end

---@param cursor integer zero-based cursor within the page
---@return table<string, integer> rect
local function areaRect(cursor)
  return { x = 16 + 80 * (cursor % 3), y = 24 + 72 * math.floor(cursor / 3), width = 64, height = 64 }
end
-- The slot menu opens at the retail per-slot tile position
-- (gSafariAreaCustomizerSlotMenuPositions: (12,2) (21,2) (10,2)
-- (12,9) (21,9) (10,9) tiles), converted to native pixels here so
-- paint and hit geometry share the one origin table.
local MENU_POSITIONS = {
  { x = 96, y = 16 },
  { x = 168, y = 16 },
  { x = 80, y = 16 },
  { x = 96, y = 72 },
  { x = 168, y = 72 },
  { x = 80, y = 72 },
}
-- The slot menu is the shared touchscreen list menu
-- (TouchscreenListMenu_Create with width 0): its middle width in
-- tiles is the widest Font4 label measured at preparation (the
-- margin is the template's zero xOffset, rounded up to tiles), so
-- the width arrives with the committed assets instead of living
-- here. Each option's touch row is the native inner window at
-- (x+1, y+1+3i) tiles: 16px high on a 24px pitch, excluding the
-- frame border and separators retail rejects.
local MENU_ROW_PITCH = 24
-- Retail Yes/No prompt placement: the source template carries BG
-- tile coordinates (x=26, y=16) and the native hitbox code multiplies
-- by eight, giving the native-pixel rows below on engine MAIN (the
-- physical lower/touch screen).
local YES_RECT = { x = 208, y = 128, width = 48, height = 32 }
local NO_RECT = { x = 208, y = 160, width = 48, height = 32 }

SafariAreaCustomizerInterface.SLOT_CENTERS = SLOT_CENTERS
SafariAreaCustomizerInterface.AREA_CENTERS = AREA_CENTERS
SafariAreaCustomizerInterface.MENU_POSITIONS = MENU_POSITIONS
SafariAreaCustomizerInterface.MENU_ROW_PITCH = MENU_ROW_PITCH
SafariAreaCustomizerInterface.YES_RECT = YES_RECT
SafariAreaCustomizerInterface.NO_RECT = NO_RECT
SafariAreaCustomizerInterface.EXIT_RECT = EXIT_RECT
SafariAreaCustomizerInterface.PAGE_PREV_RECT = PAGE_PREV_RECT
SafariAreaCustomizerInterface.PAGE_NEXT_RECT = PAGE_NEXT_RECT
SafariAreaCustomizerInterface.slotRect = slotRect
SafariAreaCustomizerInterface.areaRect = areaRect

-- A control carries no stand-in paint rectangle: the renderer paints
-- cursors, the slot menu, and the prompt from these same rects.
---@param id string
---@param rect table<string, integer>
---@param action table<string, unknown>
---@return table<string, unknown> control node
local function touchControl(id, rect, action)
  return MenuSurface.control({
    id = id,
    layer = LAYER,
    gesture = "activateOnDown",
    rect = rect,
    hitRect = rect,
    action = action,
    children = MenuSurface.list({}),
  })
end

-- The exit control carries the localized Cancel label (bank-429
-- message 4, the native text object's string) centered over its own
-- rect, so the visible label and the hit rect are one control.
---@return table<string, unknown> control node
local function exitControl()
  return MenuSurface.control({
    id = "exit",
    layer = LAYER,
    gesture = "activateOnDown",
    rect = EXIT_RECT,
    hitRect = EXIT_RECT,
    action = { kind = "exit" },
    children = MenuSurface.list({
      MenuSurface.text({
        layer = LAYER,
        value = 4,
        role = "cancelLabel",
        placement = { mode = "point", at = { x = 224, y = 172 }, alignment = "center" },
      }),
    }),
  })
end

---@param view table<string, unknown> controller view
---@return table<string, string[]> stage kind allowlist
function SafariAreaCustomizerInterface.stageKinds(view)
  local stage = assert(view.stage, "customizer views carry their stage")
  if stage == "selectSlot" then
    return { "slot", "exit" }
  elseif stage == "slotMenu" then
    return { "menu" }
  elseif stage == "selectArea" then
    return { "area", "exit", "pagePrev", "pageNext" }
  elseif stage == "confirmArea" then
    return { "yes", "no" }
  elseif stage == "moveArea" then
    return { "moveTo", "exit" }
  end
  error("customizer views carry a native stage: " .. tostring(stage), 0)
end

-- Builds the MAIN-pane touch surface for one semantic view. Slot and
-- area controls carry their semantic subject in the frozen action;
-- the screen translates an activation into the native cursor walk
-- plus confirm, exactly like the retail touch handlers.
---@param view table<string, unknown> controller view
---@param commands table<string, unknown> the screen's one executable command binding
---@param menuWidthTiles integer? measured slot-menu middle width in tiles (required by the slotMenu stage)
---@return MenuSurface.Plan
function SafariAreaCustomizerInterface.buildSurface(view, commands, menuWidthTiles)
  local stage = view.stage
  local controls = {}
  if stage == "selectSlot" then
    for slot = 0, 5 do
      controls[#controls + 1] = touchControl("slot:" .. slot, slotRect(slot), { kind = "slot", slot = slot })
    end
    controls[#controls + 1] = exitControl()
  elseif stage == "slotMenu" then
    -- The controls are the native list menu's inner touch windows
    -- only; the framed sbox art and Font4 labels paint from the
    -- same origins and measured width in the renderer. Taps on
    -- the outer frame or a separator hit no control, as retail.
    assert(
      type(menuWidthTiles) == "number" and menuWidthTiles % 1 == 0 and menuWidthTiles >= 1,
      "slot-menu plans carry the measured menu width in tiles"
    )
    local menuOrigin = assert(MENU_POSITIONS[view.selectedSlot + 1], "slot menus open at their slot position")
    for index = 0, 2 do
      local rect = {
        x = menuOrigin.x + 8,
        y = menuOrigin.y + 8 + index * MENU_ROW_PITCH,
        width = menuWidthTiles * 8,
        height = 16,
      }
      controls[#controls + 1] = touchControl("menu:" .. index, rect, { kind = "menu", index = index })
    end
  elseif stage == "selectArea" then
    for cursor = 0, 5 do
      local areaType = view.page * 6 + cursor
      controls[#controls + 1] =
        touchControl("area:" .. areaType, areaRect(cursor), { kind = "area", areaType = areaType })
    end
    controls[#controls + 1] = touchControl("pagePrev", PAGE_PREV_RECT, { kind = "pagePrev" })
    controls[#controls + 1] = touchControl("pageNext", PAGE_NEXT_RECT, { kind = "pageNext" })
    controls[#controls + 1] = exitControl()
  elseif stage == "confirmArea" then
    controls[#controls + 1] = touchControl("yes", YES_RECT, { kind = "yes" })
    controls[#controls + 1] = touchControl("no", NO_RECT, { kind = "no" })
  elseif stage == "moveArea" then
    for slot = 0, 5 do
      controls[#controls + 1] = touchControl("moveTo:" .. slot, slotRect(slot), { kind = "moveTo", slot = slot })
    end
    controls[#controls + 1] = exitControl()
  else
    error("customizer views carry a native stage: " .. tostring(stage), 0)
  end
  -- Each stage admits only its own command subset under the one
  -- binding, like the mart witness: plan admission and the published
  -- stage scope then describe the same executable kinds.
  local subset = {}
  for _, kind in ipairs(SafariAreaCustomizerInterface.stageKinds(view)) do
    subset[kind] = assert(commands[kind], "customizer command binding needs its " .. kind .. " definition")
  end
  return MenuSurface.build(
    { LAYER },
    MenuSurface.group({
      children = MenuSurface.list(controls),
    }),
    { commands = subset }
  )
end

---@param inputKey string
---@return table<string, unknown> a valid inactive plan: no panes, dismissal still deliverable
local function inactivePlan(inputKey)
  return {
    panes = {},
    frames = {},
    content = {},
    inputKey = inputKey,
    render = SafariAreaCustomizerInterface.render,
    mapInput = SafariAreaCustomizerInterface.mapInput,
  }
end

---@param geometry table<string, unknown>
---@param inputKey string
---@param view table<string, unknown> committed screen status
---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, unknown>
local function pairPlan(geometry, inputKey, view, commands)
  local main = assert(geometry.placements[SafariAreaCustomizerInterface.MAIN_NATIVE.id], "a pair places main")
  local sub = assert(geometry.placements[SafariAreaCustomizerInterface.SUB_NATIVE.id], "a pair places sub")
  local controllerView = assert(view.view, "customizer plans resolve from the controller view")
  local assets = view.assets
  local menuWidthTiles = type(assets) == "table" and assets.menuWidthTiles or nil
  return {
    panes = {
      { id = SafariAreaCustomizerInterface.MAIN_NATIVE.id, placement = main, interactive = true },
      { id = SafariAreaCustomizerInterface.SUB_NATIVE.id, placement = sub, interactive = false },
    },
    frames = geometry.frames or {},
    content = {
      menuSurface = SafariAreaCustomizerInterface.buildSurface(controllerView, commands, menuWidthTiles),
    },
    inputKey = inputKey,
    render = SafariAreaCustomizerInterface.render,
    mapInput = SafariAreaCustomizerInterface.mapInput,
  }
end

---@param context table<string, unknown>
---@param horizontal boolean
---@param inputKey string
---@param view table<string, unknown> committed screen status
---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, unknown>
local function fractionalPair(context, horizontal, inputKey, view, commands)
  local primary = assert(context.primary, "fractional pair resolution requires its primary surface")
  local usable = ApplicationLayout.usableBounds(primary.surface)
  if usable == nil then
    return inactivePlan(inputKey)
  end
  local envelopeWidth = horizontal and 512 or 256
  local envelopeHeight = horizontal and 192 or 384
  local scale = math.min(usable.width / envelopeWidth, usable.height / envelopeHeight)
  assert(scale > 0, "fractional pair resolution requires drawable space")
  local originX = usable.x + (usable.width - envelopeWidth * scale) / 2
  local originY = usable.y + (usable.height - envelopeHeight * scale) / 2
  local function placement(rect)
    return {
      frame = {
        x = originX + rect.x * scale,
        y = originY + rect.y * scale,
        width = rect.width * scale,
        height = rect.height * scale,
      },
      origin = { x = originX + rect.x * scale, y = originY + rect.y * scale },
      scale = scale,
      logicalWidth = rect.width,
      logicalHeight = rect.height,
    }
  end
  -- SUB is the physical upper/left pane; MAIN (touch) is lower/right.
  local subRect = { x = 0, y = 0, width = 256, height = 192 }
  local mainRect
  if horizontal then
    mainRect = { x = 256, y = 0, width = 256, height = 192 }
  else
    mainRect = { x = 0, y = 192, width = 256, height = 192 }
  end
  local plan = pairPlan({
    placements = {
      [SafariAreaCustomizerInterface.MAIN_NATIVE.id] = placement(mainRect),
      [SafariAreaCustomizerInterface.SUB_NATIVE.id] = placement(subRect),
    },
    frames = {},
  }, inputKey, view, commands)
  return plan
end

---@param view table<string, unknown> committed screen status
---@return string input key
local function inputKeyFor(view)
  if view.preparing == true then
    return SafariAreaCustomizerInterface.INACTIVE_INPUT_KEY
  end
  return SafariAreaCustomizerInterface.INPUT_KEY
end

---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, fun(context: table<string, unknown>, view: table<string, unknown>): table<string, unknown>>
function SafariAreaCustomizerInterface.defaults(commands)
  assert(type(commands) == "table", "the customizer interface binds its command set")

  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function dualDisplay(context, view)
    local inputKey = inputKeyFor(view)
    -- Upper argument is SUB, lower is MAIN (GX_DISP_SELECT_SUB_MAIN).
    local geometry = ApplicationLayout.nativeDual(
      context,
      SafariAreaCustomizerInterface.SUB_NATIVE,
      SafariAreaCustomizerInterface.MAIN_NATIVE
    )
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[SafariAreaCustomizerInterface.MAIN_NATIVE.id] == nil
    then
      return inactivePlan(inputKey)
    end
    return pairPlan(geometry, inputKey, view, commands)
  end

  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function wide(context, view)
    local inputKey = inputKeyFor(view)
    local geometry = ApplicationLayout.sideBySide(
      context,
      SafariAreaCustomizerInterface.SUB_NATIVE,
      SafariAreaCustomizerInterface.MAIN_NATIVE
    )
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[SafariAreaCustomizerInterface.MAIN_NATIVE.id] == nil
    then
      return fractionalPair(context, true, inputKey, view, commands)
    end
    return pairPlan(geometry, inputKey, view, commands)
  end

  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function tall(context, view)
    local inputKey = inputKeyFor(view)
    local geometry = ApplicationLayout.stacked(
      context,
      SafariAreaCustomizerInterface.SUB_NATIVE,
      SafariAreaCustomizerInterface.MAIN_NATIVE
    )
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[SafariAreaCustomizerInterface.MAIN_NATIVE.id] == nil
    then
      return fractionalPair(context, false, inputKey, view, commands)
    end
    return pairPlan(geometry, inputKey, view, commands)
  end

  return {
    dualDisplay = dualDisplay,
    nativeLike = tall,
    wide = wide,
    tall = tall,
  }
end

-- Draws the committed whole bundle through the identical placements
-- the pointer inverse uses. Pending statuses draw black over their
-- native panes; nothing is acquired or updated here.
---@param resources table<string, unknown> host graphics plus prepared images
---@param view table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function SafariAreaCustomizerInterface.render(resources, view, plan)
  local graphics = assert(resources.graphics, "customizer rendering requires its host graphics namespace")
  local assets = view.assets
  local renderer = type(assets) == "table" and assets.renderer or nil
  assert(
    type(renderer) == "table" and type(renderer.drawPair) == "function",
    "customizer rendering requires its committed renderer port"
  )
  renderer:drawPair(graphics, view, plan)
end

-- Maps one session-inverted pointer event into native MAIN-pane
-- coordinates. The application session already selected the topmost
-- interactive pane and inverted host units into native logical
-- coordinates exactly once: this leaf only honors events the session
-- tagged with the main pane identity (the physical touch screen) and
-- forwards their native coordinates untouched.
---@param event table<string, unknown> session-inverted logical input
---@return table<string, unknown>? logical touch event, or nil when consumed
function SafariAreaCustomizerInterface.mapInput(event, _, _)
  if event.outside == true then
    return nil
  end
  if event.paneId ~= SafariAreaCustomizerInterface.MAIN_NATIVE.id then
    return nil
  end
  if type(event.x) ~= "number" or type(event.y) ~= "number" then
    return nil
  end
  local x, y = event.x, event.y
  if event.type == "pointer_down" then
    return { type = "touch", phase = "down", x = x, y = y, pane = "main", pointerId = event.pointerId }
  elseif event.type == "pointer_move" then
    return { type = "touch", phase = "move", x = x, y = y, pane = "main", pointerId = event.pointerId }
  elseif event.type == "pointer_up" then
    return { type = "touch", phase = "up", x = x, y = y, pane = "main", pointerId = event.pointerId }
  end
  return nil
end

return SafariAreaCustomizerInterface
