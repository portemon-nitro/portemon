-- The pure two-pane Safari decoration presentation: the main (upper)
-- engine carries the 3D preview viewport over its backdrop, the sub
-- (lower) engine carries the six-cell object list, its back row, and
-- the page cells. True dual surfaces use fullscreen main on world
-- and sub on auxiliary; wide single displays place main left and sub
-- right; tall and native-like stack the pair. Every pane keeps both
-- full native surfaces visible; only the below-1x leaf uses
-- fractional scale. Draw and pointer inverse share the identical
-- plan. The retail cursor is domain state owned by the controller,
-- so plan controls are touch targets only; keyboard navigation
-- never routes through a second focus mirror. Pure geometry: no
-- love, no input capture.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local MenuSurface = require("libs.ui.src.MenuSurface")

---@class SafariDecorationInterface
local SafariDecorationInterface = {}

SafariDecorationInterface.MAIN_NATIVE = { id = "main", width = 256, height = 192 }
SafariDecorationInterface.SUB_NATIVE = { id = "sub", width = 256, height = 192 }

-- The finite modal input key behind the per-open session: active only
-- while the committed bundle admits input.
SafariDecorationInterface.INPUT_KEY = "safari-decoration"
SafariDecorationInterface.INACTIVE_INPUT_KEY = "safari-decoration-inactive"

local LAYER = "controls"

-- Native touch hitboxes on the sub screen: six cells in two columns
-- of three rows (tile rows (row+1)*5 = pixels 40/80/120, 32px tall),
-- the back cell at the lower right, and the two page cells along the
-- bottom edge. These tables are the one geometry source for both
-- paint and pointer admission: the renderer draws each row, cursor,
-- and prompt from the same rectangles the plan hit-tests.
local CELL_RECTS = {
  { x = 0, y = 40, width = 128, height = 32 },
  { x = 128, y = 40, width = 128, height = 32 },
  { x = 0, y = 80, width = 128, height = 32 },
  { x = 128, y = 80, width = 128, height = 32 },
  { x = 0, y = 120, width = 128, height = 32 },
  { x = 128, y = 120, width = 128, height = 32 },
}
local BACK_RECT = { x = 192, y = 168, width = 64, height = 24 }
local PAGE_PREV_RECT = { x = 9, y = 164, width = 46, height = 24 }
local PAGE_NEXT_RECT = { x = 49, y = 164, width = 46, height = 24 }
-- Retail Yes/No prompt placement: the source template carries BG
-- tile coordinates (x=26, y=4) and the native hitbox code multiplies
-- by eight, giving the native-pixel rows below on the sub screen.
local YES_RECT = { x = 208, y = 32, width = 48, height = 32 }
local NO_RECT = { x = 208, y = 64, width = 48, height = 32 }

SafariDecorationInterface.CELL_RECTS = CELL_RECTS
SafariDecorationInterface.BACK_RECT = BACK_RECT
SafariDecorationInterface.PAGE_PREV_RECT = PAGE_PREV_RECT
SafariDecorationInterface.PAGE_NEXT_RECT = PAGE_NEXT_RECT
SafariDecorationInterface.YES_RECT = YES_RECT
SafariDecorationInterface.NO_RECT = NO_RECT

-- A control carries no stand-in paint rectangle: the renderer paints
-- rows and the prompt from these same rects, so visible geometry and
-- hit geometry cannot drift apart.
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

---@param view table<string, unknown> controller view
---@return table<string, string[]> stage kind allowlist
function SafariDecorationInterface.stageKinds(view)
  local stage = assert(view.stage, "decoration views carry their stage")
  if stage == "selectObject" then
    return { "cell", "back", "pagePrev", "pageNext" }
  elseif stage == "confirmPlace" then
    return { "yes", "no" }
  elseif stage == "message" then
    return { "cell" }
  end
  error("decoration views carry a native stage: " .. tostring(stage), 0)
end

-- Builds the sub-pane touch surface for one semantic view. Cell and
-- page controls carry their native touch hit in the frozen action;
-- the screen translates an activation into the controller's native
-- touch choice, exactly like the retail touch handlers.
---@param view table<string, unknown> controller view
---@param commands table<string, unknown> the screen's one executable command binding
---@return MenuSurface.Plan
function SafariDecorationInterface.buildSurface(view, commands)
  local stage = view.stage
  local controls = {}
  if stage == "selectObject" then
    for hit = 0, 5 do
      local rect = CELL_RECTS[hit + 1]
      -- Stable semantic identity: the object itself (or the empty
      -- slot on this page), never the page-local hit alone, so a
      -- capture held across a page turn cannot release onto the
      -- next page's same-rectangle object.
      local entry = view.entries and view.entries[hit + 1] or nil
      local objectId = entry and entry.objectId or nil
      local id = objectId ~= nil and ("cell:" .. objectId) or ("cell-empty:" .. view.page .. ":" .. hit)
      controls[#controls + 1] =
        touchControl(id, rect, { kind = "cell", hit = hit, objectId = objectId, page = view.page })
    end
    controls[#controls + 1] = touchControl("back", BACK_RECT, { kind = "back" })
    controls[#controls + 1] = touchControl("pagePrev", PAGE_PREV_RECT, { kind = "pagePrev" })
    controls[#controls + 1] = touchControl("pageNext", PAGE_NEXT_RECT, { kind = "pageNext" })
  elseif stage == "confirmPlace" then
    controls[#controls + 1] = touchControl("yes", YES_RECT, { kind = "yes" })
    controls[#controls + 1] = touchControl("no", NO_RECT, { kind = "no" })
  elseif stage == "message" then
    controls[#controls + 1] = touchControl(
      "dismiss",
      { x = 0, y = 0, width = 256, height = 192 },
      { kind = "cell", hit = 0 }
    )
  else
    error("decoration views carry a native stage: " .. tostring(stage), 0)
  end
  local subset = {}
  for _, kind in ipairs(SafariDecorationInterface.stageKinds(view)) do
    subset[kind] = assert(commands[kind], "decoration command binding needs its " .. kind .. " definition")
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
    render = SafariDecorationInterface.render,
    mapInput = SafariDecorationInterface.mapInput,
  }
end

---@param geometry table<string, unknown>
---@param inputKey string
---@param view table<string, unknown> committed screen status
---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, unknown>
local function pairPlan(geometry, inputKey, view, commands)
  local main = assert(geometry.placements[SafariDecorationInterface.MAIN_NATIVE.id], "a pair places main")
  local sub = assert(geometry.placements[SafariDecorationInterface.SUB_NATIVE.id], "a pair places sub")
  local controllerView = assert(view.view, "decoration plans resolve from the controller view")
  return {
    panes = {
      { id = SafariDecorationInterface.MAIN_NATIVE.id, placement = main, interactive = false },
      { id = SafariDecorationInterface.SUB_NATIVE.id, placement = sub, interactive = true },
    },
    frames = geometry.frames or {},
    content = { menuSurface = SafariDecorationInterface.buildSurface(controllerView, commands) },
    inputKey = inputKey,
    render = SafariDecorationInterface.render,
    mapInput = SafariDecorationInterface.mapInput,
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
      [SafariDecorationInterface.MAIN_NATIVE.id] = placement(mainRect),
      [SafariDecorationInterface.SUB_NATIVE.id] = placement(subRect),
    },
    frames = {},
  }, inputKey, view, commands)
  return plan
end

---@param view table<string, unknown> committed screen status
---@return string input key
local function inputKeyFor(view)
  if view.preparing == true then
    return SafariDecorationInterface.INACTIVE_INPUT_KEY
  end
  return SafariDecorationInterface.INPUT_KEY
end

---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, fun(context: table<string, unknown>, view: table<string, unknown>): table<string, unknown>>
function SafariDecorationInterface.defaults(commands)
  assert(type(commands) == "table", "the decoration interface binds its command set")

  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function dualDisplay(context, view)
    local inputKey = inputKeyFor(view)
    local geometry =
      ApplicationLayout.nativeDual(context, SafariDecorationInterface.MAIN_NATIVE, SafariDecorationInterface.SUB_NATIVE)
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[SafariDecorationInterface.MAIN_NATIVE.id] == nil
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
    local geometry =
      ApplicationLayout.sideBySide(context, SafariDecorationInterface.MAIN_NATIVE, SafariDecorationInterface.SUB_NATIVE)
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[SafariDecorationInterface.MAIN_NATIVE.id] == nil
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
    local geometry =
      ApplicationLayout.stacked(context, SafariDecorationInterface.MAIN_NATIVE, SafariDecorationInterface.SUB_NATIVE)
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[SafariDecorationInterface.MAIN_NATIVE.id] == nil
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
function SafariDecorationInterface.render(resources, view, plan)
  local graphics = assert(resources.graphics, "decoration rendering requires its host graphics namespace")
  local assets = view.assets
  local renderer = type(assets) == "table" and assets.renderer or nil
  assert(
    type(renderer) == "table" and type(renderer.drawPair) == "function",
    "decoration rendering requires its committed renderer port"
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
function SafariDecorationInterface.mapInput(event, _, _)
  if event.outside == true then
    return nil
  end
  if event.paneId ~= SafariDecorationInterface.SUB_NATIVE.id then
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

return SafariDecorationInterface
