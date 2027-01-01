-- The bundle-native HGSS touchscreen list menu: row geometry and wrapped
-- focus controls for MenuSurface, plus the prepared-tile frame (the
-- touchscreen_list_menu.c top/side/separator/bottom groups) painted from
-- prepared leaves. Leaves are 1-based (index = decomp tile + 1) and paint
-- through their own draw(graphics, x, y); the caller owns row fills and
-- label ink through the drawLabel callback, which also receives the
-- blink-selected state (the caller toggles blinkSelected every two ticks
-- during press feedback; the frame highlight itself never blinks).

local MenuSurface = require("libs.ui.src.MenuSurface")

---@class MenuListMenu.TileLeaf
---@field draw fun(self: MenuListMenu.TileLeaf, graphics: love.graphics, x: number, y: number)

-- Row geometry is one fixed contract (24px pitch, 16px rows,
-- first row one border tile below the outer top): rowRects and
-- draw derive from the same constants, so hit/focus rects can
-- never disagree with what is painted.
---@class MenuListMenu.RowRectsSpec
---@field x number inner row x
---@field topY number outer frame top y
---@field width number
---@field rowCount integer

---@class MenuListMenu.ControlsSpec
---@field layer string
---@field rects MenuSurface.Rect[]
---@field roles string[]
---@field actionKind string
---@field idPrefix string?
---@field gesture string?
---@field includeRole boolean? when false, actions carry only kind and index (default true)

---@class MenuListMenu.LabelState
---@field focused boolean
---@field selected boolean

---@class MenuListMenu.DrawSpec
---@field tiles MenuListMenu.TileLeaf[] prepared leaves, 1-based
---@field x number outer left tile x
---@field topY number outer top tile y
---@field widthTiles integer middle tiles per border row
---@field rowCount integer
---@field focused integer zero-based focused row
---@field blinkSelected boolean?
---@field drawLabel fun(graphics: love.graphics, rowIndex: integer, rect: MenuSurface.Rect, state: MenuListMenu.LabelState)

local MenuListMenu = {}

-- Frame tile groups as 1-based prepared-leaf indexes (decomp groups
-- 0/3/6/9 shifted by one), with the highlighted variants HIGHLIGHT
-- leaves later and the separator above the focused row
-- SEPARATOR_BELOW leaves later, exactly as ListMenuFrame offsets them.
MenuListMenu.TOP = 1
MenuListMenu.SIDE = 4
MenuListMenu.SEPARATOR = 7
MenuListMenu.BOTTOM = 10
MenuListMenu.HIGHLIGHT = 12
MenuListMenu.SEPARATOR_BELOW = 18

local TOP, SIDE, SEPARATOR, BOTTOM = MenuListMenu.TOP, MenuListMenu.SIDE, MenuListMenu.SEPARATOR, MenuListMenu.BOTTOM
local HIGHLIGHT, SEPARATOR_BELOW = MenuListMenu.HIGHLIGHT, MenuListMenu.SEPARATOR_BELOW

local TILE = 8
local DEFAULT_PITCH, DEFAULT_ROW_HEIGHT, DEFAULT_FIRST_ROW_OFFSET = 24, 16, 8

---@param value unknown
---@return boolean
local function isFinite(value)
  return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

---@param value unknown
---@param name string
---@return number
local function finiteField(value, name)
  assert(isFinite(value), name .. " must be a finite number")
  return value --[[@as number]]
end

---@param value unknown
---@param name string
---@return integer
local function integerField(value, name)
  assert(
    type(value) == "number" and value % 1 == 0 and value > -math.huge and value < math.huge,
    name .. " must be an integer"
  )
  return value --[[@as integer]]
end

---@param value unknown
---@param name string
---@param allowEmpty boolean
---@return integer count
local function denseCount(value, name, allowEmpty)
  assert(type(value) == "table", name .. " must be a table")
  local list = value --[[@as table<integer, unknown>]]
  local count = 0
  for key in pairs(list) do
    assert(type(key) == "number" and key % 1 == 0 and key >= 1, name .. " must be a dense array")
    count = count + 1
  end
  assert(count == #list, name .. " must be a dense array")
  assert(allowEmpty or count > 0, name .. " must be nonempty")
  return count
end

-- Dense row rectangles inside the frame: row i sits at
-- topY + DEFAULT_FIRST_ROW_OFFSET + DEFAULT_PITCH*i — the same
-- geometry draw paints.
---@param spec MenuListMenu.RowRectsSpec
---@return MenuSurface.Rect[]
function MenuListMenu.rowRects(spec)
  assert(type(spec) == "table", "list menu row rects need a spec")
  for key in pairs(spec) do
    assert(
      key == "x" or key == "topY" or key == "width" or key == "rowCount",
      "list menu row rects name unknown field " .. tostring(key) .. " (geometry is fixed)"
    )
  end
  local x = finiteField(spec.x, "list menu row x")
  local topY = finiteField(spec.topY, "list menu row topY")
  local width = finiteField(spec.width, "list menu row width")
  assert(width > 0, "list menu row width must be positive")
  local rowCount = integerField(spec.rowCount, "list menu row count")
  assert(rowCount >= 1, "list menu row count must be at least 1")
  local rects = {}
  for index = 0, rowCount - 1 do
    rects[index + 1] = {
      x = x,
      y = topY + DEFAULT_FIRST_ROW_OFFSET + DEFAULT_PITCH * index,
      width = width,
      height = DEFAULT_ROW_HEIGHT,
    }
  end
  return rects
end

-- One focusable MenuSurface control per row: wrap-around up/down
-- neighbors (the last row wraps to the first), an activate-on-down
-- gesture by default, and an action carrying the caller's kind, the
-- zero-based row index, and (unless includeRole is false) the row's
-- role string. The rect serves as both the control rect and its hit
-- rect.
---@param spec MenuListMenu.ControlsSpec
---@return MenuSurface.Node[]
function MenuListMenu.controls(spec)
  assert(type(spec) == "table", "list menu controls need a spec")
  assert(type(spec.layer) == "string" and spec.layer ~= "", "list menu controls need a nonempty layer")
  assert(type(spec.actionKind) == "string" and spec.actionKind ~= "", "list menu controls need a nonempty action kind")
  local idPrefix = spec.idPrefix or "listrow"
  assert(type(idPrefix) == "string" and idPrefix ~= "", "list menu control id prefix must be a nonempty string")
  local gesture = spec.gesture or "activateOnDown"
  assert(type(gesture) == "string" and gesture ~= "", "list menu control gesture must be a nonempty string")
  assert(
    spec.includeRole == nil or type(spec.includeRole) == "boolean",
    "list menu control role inclusion must be a boolean"
  )
  local includeRole = spec.includeRole ~= false
  local rectCount = denseCount(spec.rects, "list menu control rects", false)
  local roleCount = denseCount(spec.roles, "list menu control roles", false)
  assert(rectCount == roleCount, "list menu controls need one role per rect")
  local rects = spec.rects --[[@as MenuSurface.Rect[] ]]
  local roles = spec.roles --[[@as string[] ]]
  for index = 1, rectCount do
    assert(type(rects[index]) == "table", "list menu control rects carry rectangles")
    assert(type(roles[index]) == "string" and roles[index] ~= "", "list menu control roles are nonempty strings")
  end
  local controls = {}
  for index = 0, rectCount - 1 do
    local previous = (index + rectCount - 1) % rectCount
    local next = (index + 1) % rectCount
    local rect = rects[index + 1]
    local action = { kind = spec.actionKind, index = index }
    if includeRole then
      action.role = roles[index + 1]
    end
    controls[index + 1] = MenuSurface.control({
      id = idPrefix .. index,
      layer = spec.layer,
      gesture = gesture,
      focusable = true,
      neighbors = {
        up = { idPrefix .. previous },
        down = { idPrefix .. next },
      },
      rect = rect,
      hitRect = rect,
      action = action,
      children = MenuSurface.list({}),
    })
  end
  return controls
end

---@param graphics love.graphics
---@param tiles MenuListMenu.TileLeaf[]
---@param tileIndex integer 1-based prepared leaf index
---@param x number
---@param y number
local function drawTile(graphics, tiles, tileIndex, x, y)
  local leaf = tiles[tileIndex]
  assert(leaf ~= nil and type(leaf.draw) == "function", "list menu tile " .. tileIndex .. " is selected")
  leaf:draw(graphics, x, y)
end

-- One three-tile border row: left at x, middles stepping one tile per
-- column, right one tile past the last middle.
---@param graphics love.graphics
---@param tiles MenuListMenu.TileLeaf[]
---@param base integer 1-based left leaf of the group
---@param x number
---@param y number
---@param widthTiles integer
local function drawBorderRow(graphics, tiles, base, x, y, widthTiles)
  drawTile(graphics, tiles, base, x, y)
  for column = 1, widthTiles do
    drawTile(graphics, tiles, base + 1, x + TILE * column, y)
  end
  drawTile(graphics, tiles, base + 2, x + TILE * (widthTiles + 1), y)
end

-- Paints the framed list over prepared leaves, mirroring the Berry Pots
-- renderer: highlighted top border when the first row is focused, side
-- tiles highlighted on the focused row, the separator below the focused
-- row at +HIGHLIGHT and above it at +SEPARATOR_BELOW, highlighted bottom
-- border when the last row is focused. No fill is painted: drawLabel
-- owns each row's background and ink, receiving the row rect and the
-- focused/selected state.
---@param graphics love.graphics
---@param spec MenuListMenu.DrawSpec
function MenuListMenu.draw(graphics, spec)
  assert(graphics ~= nil, "list menu drawing requires its graphics namespace")
  assert(type(spec) == "table", "list menu drawing needs a spec")
  local tileCount = denseCount(spec.tiles, "list menu tiles", false)
  -- Every group the frame can touch, including the highlighted
  -- variants and the separator above the focused row (base
  -- SEPARATOR + SEPARATOR_BELOW, three leaves), must be supplied
  -- and drawable before anything paints.
  assert(tileCount >= 27, "list menu tiles cover the frame groups")
  for _, base in ipairs({
    TOP,
    TOP + HIGHLIGHT,
    SIDE,
    SIDE + HIGHLIGHT,
    SEPARATOR,
    SEPARATOR + HIGHLIGHT,
    SEPARATOR + SEPARATOR_BELOW,
    BOTTOM,
    BOTTOM + HIGHLIGHT,
  }) do
    for offset = 0, 2 do
      local leaf = spec.tiles[base + offset]
      assert(leaf ~= nil and type(leaf.draw) == "function", "list menu tile " .. (base + offset) .. " is selected")
    end
  end
  local tiles = spec.tiles --[[@as MenuListMenu.TileLeaf[] ]]
  local x = finiteField(spec.x, "list menu x")
  local topY = finiteField(spec.topY, "list menu topY")
  local widthTiles = integerField(spec.widthTiles, "list menu width tiles")
  assert(widthTiles >= 0, "list menu width tiles must be at least 0")
  local rowCount = integerField(spec.rowCount, "list menu row count")
  assert(rowCount >= 1, "list menu row count must be at least 1")
  local focused = integerField(spec.focused, "list menu focused row")
  assert(focused >= 0 and focused < rowCount, "list menu focused row is out of range")
  assert(
    spec.blinkSelected == nil or type(spec.blinkSelected) == "boolean",
    "list menu blinkSelected must be a boolean"
  )
  assert(type(spec.drawLabel) == "function", "list menu drawing needs its label callback")
  local rightX = x + TILE * (widthTiles + 1)
  drawBorderRow(graphics, tiles, TOP + (focused == 0 and HIGHLIGHT or 0), x, topY, widthTiles)
  for row = 0, rowCount - 1 do
    local rect = {
      x = x + TILE,
      y = topY + DEFAULT_FIRST_ROW_OFFSET + DEFAULT_PITCH * row,
      width = widthTiles * TILE,
      height = DEFAULT_ROW_HEIGHT,
    }
    local isFocused = row == focused
    local sideBase = SIDE + (isFocused and HIGHLIGHT or 0)
    for step = 0, 1 do
      drawTile(graphics, tiles, sideBase, x, rect.y + TILE * step)
      drawTile(graphics, tiles, sideBase + 2, rightX, rect.y + TILE * step)
    end
    spec.drawLabel(graphics, row, rect, {
      focused = isFocused,
      selected = isFocused and spec.blinkSelected ~= false,
    })
    if row < rowCount - 1 then
      local separatorBase = SEPARATOR
      if isFocused then
        separatorBase = separatorBase + HIGHLIGHT
      elseif focused == row + 1 then
        separatorBase = separatorBase + SEPARATOR_BELOW
      end
      drawBorderRow(graphics, tiles, separatorBase, x, rect.y + DEFAULT_ROW_HEIGHT, widthTiles)
    end
  end
  drawBorderRow(
    graphics,
    tiles,
    BOTTOM + (focused == rowCount - 1 and HIGHLIGHT or 0),
    x,
    topY + DEFAULT_PITCH * rowCount,
    widthTiles
  )
end

return MenuListMenu
