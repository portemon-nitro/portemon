-- Pokewalker device face: pure geometry and hit testing over the fixed
-- 256x192 pane, the LCD palette ordering, and the paint contract the
-- screen relies on (LCD area left unpainted, labels through the text
-- renderer, pressed/dimmed buttons) against a recording graphics fake.

local Assert = require("tests.support.Assert")
local Device = require("game.hgss.src.pokewalker.PokewalkerDevice")

local T = {}

local function rects()
  local all = {}
  for name, rect in pairs(Device.BUTTON_RECTS) do
    all[#all + 1] = { name = "button " .. name, rect = rect }
  end
  for name, rect in pairs(Device.KEY_RECTS) do
    all[#all + 1] = { name = "key " .. name, rect = rect }
  end
  all[#all + 1] = { name = "lcd", rect = Device.LCD_RECT }
  return all
end

local function overlaps(a, b)
  return a.x < b.x + b.width and b.x < a.x + a.width and a.y < b.y + b.height and b.y < a.y + a.height
end

local function centre(rect)
  return rect.x + rect.width / 2, rect.y + rect.height / 2
end

function T.rects_lie_inside_the_pane_and_the_lcd_is_the_native_frame_at_2x()
  for _, entry in ipairs(rects()) do
    local rect = entry.rect
    Assert.isTrue(rect.x >= 0 and rect.y >= 0, entry.name .. " starts inside the pane")
    Assert.isTrue(
      rect.x + rect.width <= Device.WIDTH and rect.y + rect.height <= Device.HEIGHT,
      entry.name .. " ends inside the pane"
    )
  end
  Assert.equal(Device.LCD_RECT.width, 96 * 2, "the LCD is 96 wide at 2x")
  Assert.equal(Device.LCD_RECT.height, 64 * 2, "the LCD is 64 high at 2x")
end

function T.buttons_keys_and_lcd_never_overlap()
  local all = rects()
  for first = 1, #all do
    for second = first + 1, #all do
      Assert.isFalse(overlaps(all[first].rect, all[second].rect), all[first].name .. " vs " .. all[second].name)
    end
  end
end

function T.hit_testing_resolves_each_control_and_nothing_over_the_lcd()
  for name, rect in pairs(Device.BUTTON_RECTS) do
    local x, y = centre(rect)
    Assert.equal(Device.buttonAt(x, y), name, name .. " button centre")
    Assert.equal(Device.keyAt(x, y), nil, name .. " button centre is no key")
  end
  for name, rect in pairs(Device.KEY_RECTS) do
    local x, y = centre(rect)
    Assert.equal(Device.keyAt(x, y), name, name .. " key centre")
    Assert.equal(Device.buttonAt(x, y), nil, name .. " key centre is no button")
  end
  local x, y = centre(Device.LCD_RECT)
  Assert.equal(Device.buttonAt(x, y), nil, "the LCD is not a button")
  Assert.equal(Device.keyAt(x, y), nil, "the LCD is not a key")
  local left = Device.BUTTON_RECTS.left
  Assert.equal(Device.buttonAt(left.x - 3, left.y), "left", "hit areas pad the drawn button")
  Assert.equal(Device.buttonAt(left.x - 4, left.y), nil, "padding stops at 3px")
end

function T.lcd_shades_are_distinct_and_ordered_light_to_dark()
  Assert.equal(#Device.LCD_SHADES, 4, "four LCD indices")
  local previous = math.huge
  for index, shade in ipairs(Device.LCD_SHADES) do
    local luminance = 0.2126 * shade[1] + 0.7152 * shade[2] + 0.0722 * shade[3]
    Assert.isTrue(luminance < previous, "shade " .. index .. " is darker than the one before")
    previous = luminance
  end
end

local function recordingGraphics()
  local graphics = { calls = {}, color = { 1, 1, 1, 1 } }
  function graphics.setColor(r, g, b, a)
    graphics.color = { r, g, b, a }
  end
  for _, name in ipairs({ "polygon", "rectangle", "circle" }) do
    graphics[name] = function(mode, ...)
      graphics.calls[#graphics.calls + 1] = { name = name, mode = mode, args = { ... }, color = graphics.color }
    end
  end
  return graphics
end

local function recordingText()
  local text = { drawn = {} }
  function text:textWidth(content)
    return #content * 4
  end
  function text:drawText(content, x, y)
    self.drawn[#self.drawn + 1] = { content = content, x = x, y = y }
  end
  return text
end

local function circleFor(graphics, name)
  local cx, cy = centre(Device.BUTTON_RECTS[name])
  for _, call in ipairs(graphics.calls) do
    if call.name == "circle" and call.args[1] == cx and call.args[2] == cy + 1 then
      return call
    end
  end
  return nil
end

function T.draw_paints_the_shell_within_the_pane_and_leaves_the_lcd_to_the_caller()
  local graphics = recordingGraphics()
  Device.draw(graphics, { keys = {}, dimmed = false, text = recordingText() })
  local polygons = 0
  for _, call in ipairs(graphics.calls) do
    if call.name == "polygon" then
      polygons = polygons + 1
      local vertices = call.args[1]
      for index = 1, #vertices, 2 do
        Assert.isTrue(vertices[index] >= 8 and vertices[index] <= 248, "shell vertex x stays in the shell")
        Assert.isTrue(vertices[index + 1] >= 4 and vertices[index + 1] <= 188, "shell vertex y stays in the shell")
      end
    end
    if call.name == "rectangle" then
      local x, y, width, height = call.args[1], call.args[2], call.args[3], call.args[4]
      Assert.isFalse(
        overlaps({ x = x, y = y, width = width, height = height }, Device.LCD_RECT)
          and not (width == 200 and height == 136),
        "nothing but the bezel paints over the LCD area"
      )
    end
  end
  Assert.isTrue(polygons >= 3, "red, band, and white shell regions are painted")
end

-- Point inside a convex polygon given as a flat x,y vertex list.
local function insideConvex(vertices, x, y)
  local sign = 0
  local count = #vertices / 2
  for index = 0, count - 1 do
    local ax, ay = vertices[index * 2 + 1], vertices[index * 2 + 2]
    local nextIndex = (index + 1) % count
    local bx, by = vertices[nextIndex * 2 + 1], vertices[nextIndex * 2 + 2]
    local cross = (bx - ax) * (y - ay) - (by - ay) * (x - ax)
    if cross ~= 0 then
      local side = cross > 0 and 1 or -1
      if sign ~= 0 and side ~= sign then
        return false
      end
      sign = side
    end
  end
  return true
end

function T.shell_keys_sit_inside_the_painted_shell()
  local graphics = recordingGraphics()
  Device.draw(graphics, { keys = {}, dimmed = false, text = recordingText() })
  local lowest = nil
  for _, call in ipairs(graphics.calls) do
    if call.name == "polygon" then
      local vertices = call.args[1]
      local maxY = 0
      for index = 2, #vertices, 2 do
        maxY = math.max(maxY, vertices[index])
      end
      if lowest == nil or maxY >= lowest.maxY then
        lowest = { vertices = vertices, maxY = maxY }
      end
    end
  end
  local shell = assert(lowest, "the lower shell half is painted").vertices
  for name, rect in pairs(Device.KEY_RECTS) do
    for _, corner in ipairs({
      { rect.x, rect.y },
      { rect.x + rect.width, rect.y },
      { rect.x, rect.y + rect.height },
      { rect.x + rect.width, rect.y + rect.height },
    }) do
      Assert.isTrue(insideConvex(shell, corner[1], corner[2]), name .. " key corner lies on the shell")
    end
  end
end

function T.draw_labels_keys_pressed_buttons_and_dimming()
  local text = recordingText()
  local plain = recordingGraphics()
  Device.draw(plain, { keys = { left = "BACK" }, dimmed = false, text = text })
  Assert.equal(#text.drawn, 1, "only the supplied key label is drawn")
  Assert.equal(text.drawn[1].content, "BACK", "the label goes through the text renderer")
  local key = Device.KEY_RECTS.left
  Assert.isTrue(
    text.drawn[1].x >= key.x and text.drawn[1].x + 16 <= key.x + key.width,
    "the label is centred inside its key"
  )

  local pressed = recordingGraphics()
  Device.draw(pressed, { keys = {}, pressed = { center = true }, dimmed = false, text = recordingText() })
  Assert.isTrue(circleFor(pressed, "center") ~= nil, "a pressed button is drawn 1px lower")
  Assert.equal(circleFor(plain, "center"), nil, "an unpressed button is not shifted")

  local dimmed = recordingGraphics()
  Device.draw(dimmed, { keys = {}, dimmed = true, text = recordingText() })
  local overlays = 0
  for _, call in ipairs(dimmed.calls) do
    if call.name == "circle" and call.color[1] == 0 and call.color[4] == 0.5 then
      overlays = overlays + 1
    end
  end
  Assert.equal(overlays, 3, "dimming overlays each device button once")
end

return { tests = T }
