-- The Pokewalker device face: a fixed 256x192 pane holding the shell,
-- LCD bezel, three device buttons, and two context shell keys. Geometry
-- and hit testing are pure; paint draws procedural shapes in pane
-- coordinates under whatever transform the caller installed, so it never
-- clips with a screen-space scissor. The LCD image itself is not painted
-- here; LCD_RECT is where the caller places it.

local PokewalkerDevice = {}

PokewalkerDevice.WIDTH = 256
PokewalkerDevice.HEIGHT = 192

---@class PokewalkerDeviceRect
---@field x integer
---@field y integer
---@field width integer
---@field height integer

---@type PokewalkerDeviceRect
PokewalkerDevice.LCD_RECT = { x = 32, y = 18, width = 192, height = 128 }

---@type { left: PokewalkerDeviceRect, center: PokewalkerDeviceRect, right: PokewalkerDeviceRect }
PokewalkerDevice.BUTTON_RECTS = {
  left = { x = 84, y = 162, width = 16, height = 16 },
  center = { x = 114, y = 155, width = 22, height = 22 },
  right = { x = 156, y = 162, width = 16, height = 16 },
}

---@type { left: PokewalkerDeviceRect, right: PokewalkerDeviceRect }
PokewalkerDevice.KEY_RECTS = {
  left = { x = 28, y = 156, width = 48, height = 12 },
  right = { x = 180, y = 156, width = 48, height = 12 },
}

local function hex(value)
  return {
    math.floor(value / 65536) % 256 / 255,
    math.floor(value / 256) % 256 / 255,
    value % 256 / 255,
  }
end

--- LCD palette by frame index 0..3 (index 1 is frame value 0), light to dark.
---@type number[][]
PokewalkerDevice.LCD_SHADES = { hex(0xb4bfa2), hex(0x8b9878), hex(0x58624b), hex(0x272c21) }

local RED = hex(0xd8322e)
local RED_HIGHLIGHT = hex(0xef5b53)
local WHITE = hex(0xf4f2ec)
local WHITE_SHADE = hex(0xd6d2c8)
local BLACK = hex(0x1d1e21)
local IR = hex(0x2a1416)
local PRESSED_WHITE = hex(0xcfcbc0)

local SHELL = { x = 8, y = 4, width = 240, height = 184, topRadius = 44, bottomRadius = 64 }
local BAND_TOP, BAND_BOTTOM = 92, 100
local BEZEL = { x = 28, y = 14, width = 200, height = 136, radius = 8 }
local IR_RECT = { x = 116, y = 6, width = 24, height = 5 }
local KEY_RADIUS = 6
local LINE_HEIGHT = 16
local HIT_PAD = 3

---@param rect PokewalkerDeviceRect
---@param x number
---@param y number
---@return boolean
local function contains(rect, x, y)
  return x >= rect.x - HIT_PAD
    and x < rect.x + rect.width + HIT_PAD
    and y >= rect.y - HIT_PAD
    and y < rect.y + rect.height + HIT_PAD
end

---@param x number pane x
---@param y number pane y
---@return "left"|"center"|"right"|nil
function PokewalkerDevice.buttonAt(x, y)
  for _, name in ipairs({ "left", "center", "right" }) do
    if contains(PokewalkerDevice.BUTTON_RECTS[name], x, y) then
      return name
    end
  end
  return nil
end

---@param x number pane x
---@param y number pane y
---@return "left"|"right"|nil
function PokewalkerDevice.keyAt(x, y)
  for _, name in ipairs({ "left", "right" }) do
    if contains(PokewalkerDevice.KEY_RECTS[name], x, y) then
      return name
    end
  end
  return nil
end

-- Horizontal distance from the shell's bounding edge to its rounded
-- outline at a shell-relative row.
---@param row number
---@return number
local function shellInset(row)
  local radius, offset
  if row < SHELL.topRadius then
    radius, offset = SHELL.topRadius, SHELL.topRadius - row
  elseif row > SHELL.height - SHELL.bottomRadius then
    radius, offset = SHELL.bottomRadius, row - (SHELL.height - SHELL.bottomRadius)
  else
    return 0
  end
  return radius - math.sqrt(math.max(0, radius * radius - offset * offset))
end

local polygonCache = {}

-- Convex polygon of the rounded shell silhouette between two pane rows.
---@param top number
---@param bottom number
---@return number[] vertices flat x,y list
local function shellBand(top, bottom)
  local key = top .. ":" .. bottom
  local cached = polygonCache[key]
  if cached ~= nil then
    return cached
  end
  local rows = { top }
  local function addCorner(first, last)
    for row = math.max(first, math.floor(top) + 1), math.min(last, math.ceil(bottom) - 1) do
      rows[#rows + 1] = row
    end
  end
  addCorner(SHELL.y, SHELL.y + SHELL.topRadius)
  addCorner(SHELL.y + SHELL.height - SHELL.bottomRadius, SHELL.y + SHELL.height)
  rows[#rows + 1] = bottom
  local vertices = {}
  for index = 1, #rows do
    vertices[#vertices + 1] = SHELL.x + shellInset(rows[index] - SHELL.y)
    vertices[#vertices + 1] = rows[index]
  end
  for index = #rows, 1, -1 do
    vertices[#vertices + 1] = SHELL.x + SHELL.width - shellInset(rows[index] - SHELL.y)
    vertices[#vertices + 1] = rows[index]
  end
  polygonCache[key] = vertices
  return vertices
end

local function setColor(graphics, color, alpha)
  graphics.setColor(color[1], color[2], color[3], alpha or 1)
end

---@param graphics table<string, unknown>
---@param name "left"|"center"|"right"
---@param pressed boolean
local function drawButton(graphics, name, pressed)
  local rect = PokewalkerDevice.BUTTON_RECTS[name]
  local cx = rect.x + rect.width / 2
  local cy = rect.y + rect.height / 2 + (pressed and 1 or 0)
  local radius = rect.width / 2
  if name == "center" then
    setColor(graphics, BLACK)
    graphics.circle("fill", cx, cy, radius)
    setColor(graphics, pressed and PRESSED_WHITE or WHITE)
    graphics.circle("fill", cx, cy, radius - 3)
  else
    setColor(graphics, pressed and { 0, 0, 0 } or BLACK)
    graphics.circle("fill", cx, cy, radius)
  end
end

---@param graphics table<string, unknown>
---@param side "left"|"right"
---@param label string
---@param text PokewalkerDeviceText
local function drawKey(graphics, side, label, text)
  local rect = PokewalkerDevice.KEY_RECTS[side]
  setColor(graphics, BLACK)
  graphics.rectangle("fill", rect.x, rect.y, rect.width, rect.height, KEY_RADIUS, KEY_RADIUS)
  setColor(graphics, WHITE)
  graphics.rectangle("fill", rect.x + 1, rect.y + 1, rect.width - 2, rect.height - 2, KEY_RADIUS - 1, KEY_RADIUS - 1)
  local textX = rect.x + math.floor((rect.width - text:textWidth(label)) / 2)
  local textY = rect.y + math.floor((rect.height - LINE_HEIGHT) / 2)
  graphics.setColor(1, 1, 1, 1)
  text:drawText(label, textX, textY)
end

---@class PokewalkerDeviceText
---@field drawText fun(self: PokewalkerDeviceText, content: string, x: number, y: number)
---@field textWidth fun(self: PokewalkerDeviceText, content: string): number

---@class PokewalkerDeviceState
---@field keys { left: string?, right: string? } labels of the shown context keys
---@field pressed { left: boolean?, center: boolean?, right: boolean? }?
---@field dimmed boolean true while the device buttons are held/disabled
---@field text PokewalkerDeviceText

-- Paints the shell, band, IR window, bezel, buttons, and keys in pane
-- coordinates. The LCD area inside the bezel is left for the caller.
---@param graphics table<string, unknown>
---@param state PokewalkerDeviceState
function PokewalkerDevice.draw(graphics, state)
  local shellBottom = SHELL.y + SHELL.height
  -- Red upper half with a 2px highlight along its top edge.
  setColor(graphics, RED_HIGHLIGHT)
  graphics.polygon("fill", shellBand(SHELL.y, BAND_TOP))
  setColor(graphics, RED)
  graphics.polygon("fill", shellBand(SHELL.y + 2, BAND_TOP))
  -- Black equator band, then the white lower half with a 3px shade along
  -- its bottom edge.
  setColor(graphics, BLACK)
  graphics.polygon("fill", shellBand(BAND_TOP, BAND_BOTTOM))
  setColor(graphics, WHITE_SHADE)
  graphics.polygon("fill", shellBand(BAND_BOTTOM, shellBottom))
  setColor(graphics, WHITE)
  graphics.polygon("fill", shellBand(BAND_BOTTOM, shellBottom - 3))
  setColor(graphics, IR)
  graphics.rectangle("fill", IR_RECT.x, IR_RECT.y, IR_RECT.width, IR_RECT.height, 3, 3)
  setColor(graphics, BLACK)
  graphics.rectangle("fill", BEZEL.x, BEZEL.y, BEZEL.width, BEZEL.height, BEZEL.radius, BEZEL.radius)

  local pressed = state.pressed or {}
  for _, name in ipairs({ "left", "center", "right" }) do
    drawButton(graphics, name, pressed[name] == true)
    if state.dimmed then
      local rect = PokewalkerDevice.BUTTON_RECTS[name]
      graphics.setColor(0, 0, 0, 0.5)
      graphics.circle("fill", rect.x + rect.width / 2, rect.y + rect.height / 2, rect.width / 2)
    end
  end
  for _, side in ipairs({ "left", "right" }) do
    local label = state.keys[side]
    if label ~= nil then
      drawKey(graphics, side, label, state.text)
    end
  end
  graphics.setColor(1, 1, 1, 1)
end

return PokewalkerDevice
