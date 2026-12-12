-- Safari two-pane geometry contract: the customizer's engine MAIN is
-- the physical lower touch screen (GX_DISP_SELECT_SUB_MAIN) while the
-- decoration's SUB is, Yes/No prompt rows are native pixels (tile
-- coordinates times eight), and pressing the rendered prompt rect
-- on the interactive pane activates it while the same point on the
-- other pane does nothing. Pure plan geometry: no ROM, no renderer.

local Assert = require("tests.support.Assert")
local MenuSurface = require("libs.ui.src.MenuSurface")
local SafariAreaCustomizerInterface = require("game.hgss.src.safari.SafariAreaCustomizerInterface")
local SafariDecorationInterface = require("game.hgss.src.safari.SafariDecorationInterface")

local T = {
  metadata = {
    tags = { "safari" },
  },
  tests = {},
}

---@param kinds string[]
---@return table<string, unknown> permissive command binding
local function commandsFor(kinds)
  local commands = {}
  for _, kind in ipairs(kinds) do
    commands[kind] = { gestures = { activateOnDown = true }, execute = function() end }
  end
  return commands
end

---@param width integer
---@param height integer
---@return table<string, unknown> undersized context forcing fractional pairs
local function tinyContext(width, height)
  local surface = {
    id = "tiny",
    rect = { x = 0, y = 0, width = width, height = height },
    safeRect = { x = 0, y = 0, width = width, height = height },
  }
  return {
    measurement = { pixelRatio = 1 },
    primary = { surface = surface },
  }
end

---@param plan table<string, unknown>
---@param paneId string
---@return table<string, unknown> pane
local function paneById(plan, paneId)
  for _, pane in ipairs(plan.panes) do
    if pane.id == paneId then
      return pane
    end
  end
  error("plan carries no pane " .. paneId, 0)
end

---@param rect table<string, integer>
---@return integer, integer center point
local function center(rect)
  return rect.x + math.floor(rect.width / 2), rect.y + math.floor(rect.height / 2)
end

function T.tests.customizer_main_engine_is_the_interactive_lower_pane()
  local commands = commandsFor({ "yes", "no" })
  local defaults = SafariAreaCustomizerInterface.defaults(commands)
  local status = {
    preparing = false,
    view = { stage = "confirmArea", page = 0, cursorPos = 0, selectedSlot = 0 },
  }
  local plan = defaults.tall(tinyContext(120, 120), status)
  local main = paneById(plan, "main")
  local sub = paneById(plan, "sub")
  Assert.isTrue(main.interactive, "engine MAIN is the interactive (touch) pane")
  Assert.isFalse(sub.interactive, "engine SUB is the non-interactive upper pane")
  Assert.isTrue(
    main.placement.frame.y > sub.placement.frame.y,
    "engine MAIN sits below engine SUB on the physical stack"
  )

  -- The confirmation prompt lives on MAIN at the native-pixel rows
  -- (tile x=26,y=16 times eight), and pressing its rendered center
  -- hits the plan's yes control.
  Assert.deepEqual(
    { SafariAreaCustomizerInterface.YES_RECT.x, SafariAreaCustomizerInterface.YES_RECT.y },
    { 208, 128 },
    "customizer YES is the tile-to-pixel converted row"
  )
  Assert.deepEqual(
    { SafariAreaCustomizerInterface.NO_RECT.x, SafariAreaCustomizerInterface.NO_RECT.y },
    { 208, 160 },
    "customizer NO is the next native row"
  )
  local surface = plan.content.menuSurface
  local yes = assert(MenuSurface.targetById(surface, "yes"), "the plan carries the yes control")
  Assert.deepEqual(yes.hitRect, SafariAreaCustomizerInterface.YES_RECT, "paint and hit share the yes rect")
  local cx, cy = center(SafariAreaCustomizerInterface.YES_RECT)
  local hit = MenuSurface.hitTest(surface, cx, cy)
  Assert.notNil(hit, "the rendered yes center hits a control")
  Assert.equal(hit.action.kind, "yes", "the rendered yes center activates yes")

  -- Pointer mapping honors only the MAIN pane identity: the same
  -- press on the other pane is consumed without an event.
  local accepted = SafariAreaCustomizerInterface.mapInput({
    type = "pointer_down",
    paneId = "main",
    x = cx,
    y = cy,
    pointerId = 1,
  })
  Assert.notNil(accepted, "a MAIN pane press maps to touch")
  local rejected = SafariAreaCustomizerInterface.mapInput({
    type = "pointer_down",
    paneId = "sub",
    x = cx,
    y = cy,
    pointerId = 1,
  })
  Assert.isNil(rejected, "a SUB pane press maps to nothing")
end

function T.tests.decoration_prompt_rows_are_native_pixels_on_the_sub_pane()
  local commands = commandsFor({ "yes", "no" })
  local defaults = SafariDecorationInterface.defaults(commands)
  local status = {
    preparing = false,
    view = { stage = "confirmPlace", page = 0, entries = {} },
  }
  local plan = defaults.tall(tinyContext(120, 120), status)
  local main = paneById(plan, "main")
  local sub = paneById(plan, "sub")
  Assert.isFalse(main.interactive, "the decoration preview pane is non-interactive")
  Assert.isTrue(sub.interactive, "the list pane is the interactive one")
  Assert.isTrue(
    sub.placement.frame.y > main.placement.frame.y,
    "the decoration SUB pane sits below MAIN"
  )
  Assert.deepEqual(
    { SafariDecorationInterface.YES_RECT.x, SafariDecorationInterface.YES_RECT.y },
    { 208, 32 },
    "decoration YES is tile (26,4) in native pixels"
  )
  Assert.deepEqual(
    { SafariDecorationInterface.NO_RECT.x, SafariDecorationInterface.NO_RECT.y },
    { 208, 64 },
    "decoration NO is the following native row"
  )
  local surface = plan.content.menuSurface
  local cx, cy = center(SafariDecorationInterface.NO_RECT)
  local hit = MenuSurface.hitTest(surface, cx, cy)
  Assert.notNil(hit, "the rendered no center hits a control")
  Assert.equal(hit.action.kind, "no", "the rendered no center activates no")
  Assert.isNil(
    SafariDecorationInterface.mapInput({ type = "pointer_down", paneId = "main", x = cx, y = cy, pointerId = 2 }),
    "a press on the preview pane maps to nothing"
  )
  Assert.notNil(
    SafariDecorationInterface.mapInput({ type = "pointer_down", paneId = "sub", x = cx, y = cy, pointerId = 2 }),
    "a press on the sub pane maps to touch"
  )

  -- List rows: hit rects start at the native 40px stride, matching
  -- the painted frames and cursor.
  Assert.deepEqual(
    { SafariDecorationInterface.CELL_RECTS[1].y, SafariDecorationInterface.CELL_RECTS[3].y, SafariDecorationInterface.CELL_RECTS[5].y },
    { 40, 80, 120 },
    "cell rows sit at native tile rows (row+1)*5 tiles"
  )
end

-- Native touch rectangles transcribed from
-- gSafariAreaCustomizerSlotHitboxes / gSafariAreaCustomizerAreaHitboxes
-- (top/bottom/left/right bytes): 64x64 picture rects, cancel at
-- (192,168,64,24), page arrows at the top (prev x64..96, next
-- x160..192, y6..26). Paint centers and hit centers are the same
-- points, and every slot-menu row stays inside the pane.
function T.tests.customizer_controls_use_the_native_hitboxes()
  local function assertHit(surface, id, rect)
    local target = assert(MenuSurface.targetById(surface, id), "control " .. id .. " exists")
    Assert.deepEqual(
      { target.hitRect.x, target.hitRect.y, target.hitRect.width, target.hitRect.height },
      { rect.x, rect.y, rect.width, rect.height },
      "control " .. id .. " hits its native rect"
    )
    local hit = MenuSurface.hitTest(surface, center(rect))
    Assert.notNil(hit, "the native rect center hits " .. id)
    Assert.equal(hit.action.kind, target.action.kind, "the center activates " .. id)
  end

  local slotSurface = SafariAreaCustomizerInterface.buildSurface({ stage = "selectSlot", selectedSlot = 0 }, commandsFor({ "slot", "exit" }))
  for slot = 0, 5 do
    local rect = { x = 24 + 72 * (slot % 3), y = 24 + 72 * math.floor(slot / 3), width = 64, height = 64 }
    assertHit(slotSurface, "slot:" .. slot, rect)
  end
  assertHit(slotSurface, "exit", { x = 192, y = 168, width = 64, height = 24 })

  local areaSurface = SafariAreaCustomizerInterface.buildSurface({ stage = "selectArea", page = 0, cursorPos = 0, selectedSlot = 0 }, commandsFor({ "area", "exit", "pagePrev", "pageNext" }))
  for cursor = 0, 5 do
    local rect = { x = 16 + 80 * (cursor % 3), y = 24 + 72 * math.floor(cursor / 3), width = 64, height = 64 }
    assertHit(areaSurface, "area:" .. cursor, rect)
  end
  assertHit(areaSurface, "pagePrev", { x = 64, y = 6, width = 32, height = 20 })
  assertHit(areaSurface, "pageNext", { x = 160, y = 6, width = 32, height = 20 })
  assertHit(areaSurface, "exit", { x = 192, y = 168, width = 64, height = 24 })
  -- The exported rect tables are the same geometry the surface hits.
  Assert.deepEqual(SafariAreaCustomizerInterface.PAGE_PREV_RECT, { x = 64, y = 6, width = 32, height = 20 }, "prev arrow rect is exported for paint")
  Assert.deepEqual(SafariAreaCustomizerInterface.PAGE_NEXT_RECT, { x = 160, y = 6, width = 32, height = 20 }, "next arrow rect is exported for paint")
  Assert.deepEqual(SafariAreaCustomizerInterface.EXIT_RECT, { x = 192, y = 168, width = 64, height = 24 }, "cancel rect is exported for paint")

  -- The slot menu is the native touchscreen list menu: rows are
  -- the inner windows at (x+1, y+1+3i) tiles over the measured
  -- width, so the frame border and the 8px separators between
  -- rows are dead, and row rects derive from the supplied width.
  local widthTiles = 10
  for slot = 0, 5 do
    local menuSurface = SafariAreaCustomizerInterface.buildSurface(
      { stage = "slotMenu", selectedSlot = slot, menuIndex = 0 },
      commandsFor({ "menu" }),
      widthTiles
    )
    local origin = SafariAreaCustomizerInterface.MENU_POSITIONS[slot + 1]
    for index = 0, 2 do
      local row = assert(MenuSurface.targetById(menuSurface, "menu:" .. index), "menu row exists")
      Assert.deepEqual(
        { row.hitRect.x, row.hitRect.y, row.hitRect.width, row.hitRect.height },
        { origin.x + 8, origin.y + 8 + index * 24, widthTiles * 8, 16 },
        "menu row " .. index .. " of slot " .. slot .. " is the native inner window"
      )
      Assert.isTrue(row.hitRect.x + row.hitRect.width <= 256, "menu row " .. index .. " of slot " .. slot .. " fits the pane")
      Assert.isTrue(row.hitRect.y + row.hitRect.height <= 192, "menu row " .. index .. " of slot " .. slot .. " fits vertically")
      local hit = MenuSurface.hitTest(menuSurface, center(row.hitRect))
      Assert.notNil(hit, "the visible menu row center hits")
      Assert.equal(hit.action.index, index, "the row activates its own index")
    end
    Assert.isNil(
      MenuSurface.hitTest(menuSurface, origin.x + 4, origin.y + 12),
      "a tap on the frame border activates nothing"
    )
    Assert.isNil(
      MenuSurface.hitTest(menuSurface, origin.x + 12, origin.y + 28),
      "a tap on the separator activates nothing"
    )
  end
end

function T.tests.customizer_slot_menu_opens_at_the_selected_slot_position()
  local commands = commandsFor({ "menu" })
  local view = { stage = "slotMenu", selectedSlot = 4 }
  local surface = SafariAreaCustomizerInterface.buildSurface(view, commands, 10)
  local origin = SafariAreaCustomizerInterface.MENU_POSITIONS[5]
  local row = assert(MenuSurface.targetById(surface, "menu:1"), "the slot menu carries its rows")
  Assert.equal(row.hitRect.x, origin.x + 8, "menu rows sit one tile inside the frame origin")
  Assert.equal(
    row.hitRect.y,
    origin.y + 8 + SafariAreaCustomizerInterface.MENU_ROW_PITCH,
    "the second menu row sits one native row pitch below the first"
  )
end

return T
