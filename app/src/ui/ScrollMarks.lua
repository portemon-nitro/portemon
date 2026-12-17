-- Scroll marks of a product card list: a gutter reserved at the list's
-- right edge whenever the content overflows, with an up mark while
-- content sits above the viewport and a down mark while content sits
-- below it. Geometry and paint are logical units.

local ScrollMarks = {}

local GUTTER = 14
local MARK_WIDTH = 12
local MARK_HEIGHT = 10
local EDGE_INSET = 6
local FACE = { 0.85, 0.88, 0.9, 1 }
local EDGE = { 0.35, 0.4, 0.45, 1 }

---@alias ScrollMarks.Rect { x: number, y: number, width: number, height: number }

---@param maxOffset number the list's largest scroll offset
---@return number gutter width the list reserves at its right edge
function ScrollMarks.gutter(maxOffset)
  return maxOffset > 0 and GUTTER or 0
end

---@param viewport ScrollMarks.Rect the list viewport
---@param offset number current scroll offset
---@param maxOffset number the list's largest scroll offset
---@return { up: ScrollMarks.Rect?, down: ScrollMarks.Rect? }
function ScrollMarks.layout(viewport, offset, maxOffset)
  local gutter = ScrollMarks.gutter(maxOffset)
  local x = viewport.x + viewport.width - gutter + math.floor((gutter - MARK_WIDTH) / 2)
  return {
    up = offset > 0 and { x = x, y = viewport.y + EDGE_INSET - 1, width = MARK_WIDTH, height = MARK_HEIGHT } or nil,
    down = offset < maxOffset and {
      x = x,
      y = viewport.y + viewport.height - EDGE_INSET + 1 - MARK_HEIGHT,
      width = MARK_WIDTH,
      height = MARK_HEIGHT,
    } or nil,
  }
end

---@param graphics love.graphics
---@param rect ScrollMarks.Rect
---@param isUp boolean
local function drawMark(graphics, rect, isUp)
  graphics.setColor(FACE[1], FACE[2], FACE[3], FACE[4])
  graphics.rectangle("fill", rect.x, rect.y, rect.width, rect.height)
  graphics.setColor(EDGE[1], EDGE[2], EDGE[3], EDGE[4])
  local middleX = rect.x + rect.width / 2
  local tipY = isUp and rect.y + 2 or rect.y + rect.height - 2
  local baseY = isUp and rect.y + rect.height - 2 or rect.y + 2
  graphics.polygon("fill", rect.x + 2, baseY, middleX, tipY, rect.x + rect.width - 2, baseY)
end

---@param graphics love.graphics
---@param marks { up: ScrollMarks.Rect?, down: ScrollMarks.Rect? }
function ScrollMarks.draw(graphics, marks)
  if marks.up ~= nil then
    drawMark(graphics, marks.up, true)
  end
  if marks.down ~= nil then
    drawMark(graphics, marks.down, false)
  end
end

return ScrollMarks
