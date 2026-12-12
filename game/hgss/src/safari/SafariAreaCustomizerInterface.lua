-- The pure two-pane Safari area customizer presentation: the main
-- (upper) engine shows the area pictures and cursors, the sub (lower)
-- engine repeats the slot grid and carries every touch control. True
-- dual surfaces use fullscreen main on world and sub on auxiliary;
-- wide single displays place main left and sub right; tall and
-- nativeLike stack the pair. Every pane keeps both full native
-- surfaces visible; only the below-1x leaf uses fractional scale.
-- Draw and pointer inverse share the identical plan. The retail
-- cursor is domain state owned by the controller, so plan controls
-- are touch targets only; keyboard navigation never routes through a
-- second focus mirror. Pure geometry: no love, no input capture.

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
local EXIT_RECT = { x = 192, y = 158, width = 56, height = 28 }
local MENU_X, MENU_Y, MENU_WIDTH, MENU_ROW_HEIGHT = 48, 36, 160, 32
local YES_RECT = { x = 144, y = 56, width = 96, height = 32 }
local NO_RECT = { x = 144, y = 96, width = 96, height = 32 }
local PAGE_PREV_RECT = { x = 8, y = 158, width = 48, height = 28 }
local PAGE_NEXT_RECT = { x = 200, y = 158, width = 48, height = 28 }

---@param center integer[]
---@param halfWidth integer
---@param halfHeight integer
---@return table<string, integer> rect
local function centeredRect(center, halfWidth, halfHeight)
  return {
    x = math.max(0, center[1] - halfWidth),
    y = math.max(0, center[2] - halfHeight),
    width = math.min(256, center[1] + halfWidth) - math.max(0, center[1] - halfWidth),
    height = math.min(192, center[2] + halfHeight) - math.max(0, center[2] - halfHeight),
  }
end

---@param id string
---@param rect table<string, integer>
---@param action table<string, unknown>
---@param cursorRect table<string, integer>?
---@return table<string, unknown> control node
local function touchControl(id, rect, action, cursorRect)
  local children = {}
  if cursorRect ~= nil then
    children[#children + 1] = MenuSurface.fill({
      layer = LAYER,
      rect = cursorRect,
      color = { r = 255, g = 255, b = 255, a = 48 },
    })
  end
  return MenuSurface.control({
    id = id,
    layer = LAYER,
    rect = rect,
    hitRect = rect,
    action = action,
    children = MenuSurface.list(children),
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

-- Builds the sub-pane touch surface for one semantic view. Slot and
-- area controls carry their semantic subject in the frozen action;
-- the screen translates an activation into the native cursor walk
-- plus confirm, exactly like the retail touch handlers.
---@param view table<string, unknown> controller view
---@param commands table<string, unknown> the screen's one executable command binding
---@return MenuSurface.Plan
function SafariAreaCustomizerInterface.buildSurface(view, commands)
  local stage = view.stage
  local controls = {}
  if stage == "selectSlot" then
    local cursorRect = centeredRect(SLOT_CENTERS[view.selectedSlot + 1], 36, 36)
    for slot = 0, 5 do
      controls[#controls + 1] = touchControl(
        "slot:" .. slot,
        centeredRect(SLOT_CENTERS[slot + 1], 36, 36),
        { kind = "slot", slot = slot },
        slot == view.selectedSlot and cursorRect or nil
      )
    end
    controls[#controls + 1] = touchControl("exit", EXIT_RECT, { kind = "exit" })
  elseif stage == "slotMenu" then
    for index = 0, 2 do
      local rect =
        { x = MENU_X, y = MENU_Y + index * MENU_ROW_HEIGHT, width = MENU_WIDTH, height = MENU_ROW_HEIGHT - 4 }
      controls[#controls + 1] =
        touchControl("menu:" .. index, rect, { kind = "menu", index = index }, index == view.menuIndex and rect or nil)
    end
  elseif stage == "selectArea" then
    local candidate = view.page * 6 + view.cursorPos
    for cursor = 0, 5 do
      local areaType = view.page * 6 + cursor
      controls[#controls + 1] = touchControl(
        "area:" .. areaType,
        centeredRect(AREA_CENTERS[cursor + 1], 40, 36),
        { kind = "area", areaType = areaType },
        areaType == candidate and centeredRect(AREA_CENTERS[cursor + 1], 40, 36) or nil
      )
    end
    controls[#controls + 1] = touchControl("pagePrev", PAGE_PREV_RECT, { kind = "pagePrev" })
    controls[#controls + 1] = touchControl("pageNext", PAGE_NEXT_RECT, { kind = "pageNext" })
    controls[#controls + 1] = touchControl("exit", EXIT_RECT, { kind = "exit" })
  elseif stage == "confirmArea" then
    controls[#controls + 1] = touchControl("yes", YES_RECT, { kind = "yes" }, view.confirmYes and YES_RECT or nil)
    controls[#controls + 1] = touchControl("no", NO_RECT, { kind = "no" }, view.confirmYes == false and NO_RECT or nil)
  elseif stage == "moveArea" then
    for slot = 0, 5 do
      controls[#controls + 1] = touchControl(
        "moveTo:" .. slot,
        centeredRect(SLOT_CENTERS[slot + 1], 36, 36),
        { kind = "moveTo", slot = slot },
        slot == view.cursorPos and centeredRect(SLOT_CENTERS[slot + 1], 36, 36) or nil
      )
    end
    controls[#controls + 1] = touchControl("exit", EXIT_RECT, { kind = "exit" })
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
  return {
    panes = {
      { id = SafariAreaCustomizerInterface.MAIN_NATIVE.id, placement = main, interactive = false },
      { id = SafariAreaCustomizerInterface.SUB_NATIVE.id, placement = sub, interactive = true },
    },
    frames = geometry.frames or {},
    content = { menuSurface = SafariAreaCustomizerInterface.buildSurface(controllerView, commands) },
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
  local mainRect = { x = 0, y = 0, width = 256, height = 192 }
  local subRect
  if horizontal then
    subRect = { x = 256, y = 0, width = 256, height = 192 }
  else
    subRect = { x = 0, y = 192, width = 256, height = 192 }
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
    local geometry = ApplicationLayout.nativeDual(
      context,
      SafariAreaCustomizerInterface.MAIN_NATIVE,
      SafariAreaCustomizerInterface.SUB_NATIVE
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
      SafariAreaCustomizerInterface.MAIN_NATIVE,
      SafariAreaCustomizerInterface.SUB_NATIVE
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
      SafariAreaCustomizerInterface.MAIN_NATIVE,
      SafariAreaCustomizerInterface.SUB_NATIVE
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

-- Maps one session-inverted pointer event into native sub-pane
-- coordinates. The application session already selected the topmost
-- interactive pane and inverted host units into native logical
-- coordinates exactly once: this leaf only honors events the session
-- tagged with the sub pane identity and forwards their native
-- coordinates untouched.
---@param event table<string, unknown> session-inverted logical input
---@return table<string, unknown>? logical touch event, or nil when consumed
function SafariAreaCustomizerInterface.mapInput(event, _, _)
  if event.outside == true then
    return nil
  end
  if event.paneId ~= SafariAreaCustomizerInterface.SUB_NATIVE.id then
    return nil
  end
  if type(event.x) ~= "number" or type(event.y) ~= "number" then
    return nil
  end
  local x, y = event.x, event.y
  if event.type == "pointer_down" then
    return { type = "touch", phase = "down", x = x, y = y, pane = "sub", pointerId = event.pointerId }
  elseif event.type == "pointer_move" then
    return { type = "touch", phase = "move", x = x, y = y, pane = "sub", pointerId = event.pointerId }
  elseif event.type == "pointer_up" then
    return { type = "touch", phase = "up", x = x, y = y, pane = "sub", pointerId = event.pointerId }
  end
  return nil
end

return SafariAreaCustomizerInterface
