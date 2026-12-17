-- Pokewalker device face: pure geometry and hit testing over the fixed
-- 256x192 pane, the LCD palette ordering, and the paint contract the
-- screen relies on (meshes inside the pane, controls off the LCD and on
-- the shell, labels through the text renderer, pressed/dimmed buttons,
-- meshes built once) against a recording graphics fake.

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
  local graphics = { calls = {}, meshes = 0, color = { 1, 1, 1, 1 }, lineStyle = "rough", lineWidth = 1 }
  function graphics.setColor(r, g, b, a)
    graphics.color = { r, g, b, a }
  end
  function graphics.getLineStyle()
    return graphics.lineStyle
  end
  function graphics.setLineStyle(style)
    graphics.lineStyle = style
  end
  function graphics.getLineWidth()
    return graphics.lineWidth
  end
  function graphics.setLineWidth(width)
    graphics.lineWidth = width
  end
  function graphics.newMesh(vertices, mode)
    graphics.meshes = graphics.meshes + 1
    local mesh = { vertices = vertices, mode = mode }
    function mesh:setVertexMap(map)
      self.map = map
    end
    return mesh
  end
  function graphics.draw(mesh, x, y, angle)
    graphics.calls[#graphics.calls + 1] =
      { name = "draw", mesh = mesh, x = x, y = y, angle = angle or 0, color = graphics.color }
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

local function draws(graphics)
  local result = {}
  for _, call in ipairs(graphics.calls) do
    if call.name == "draw" then
      result[#result + 1] = call
    end
  end
  return result
end

-- Pane-space triangles of one recorded mesh draw.
local function triangles(call)
  local cos, sin = math.cos(call.angle), math.sin(call.angle)
  local function at(index)
    local vertex = call.mesh.vertices[index]
    return call.x + vertex[1] * cos - vertex[2] * sin, call.y + vertex[1] * sin + vertex[2] * cos
  end
  local result = {}
  local map = call.mesh.map
  for index = 1, #map, 3 do
    local ax, ay = at(map[index])
    local bx, by = at(map[index + 1])
    local cx, cy = at(map[index + 2])
    result[#result + 1] = { ax, ay, bx, by, cx, cy }
  end
  return result
end

local function insideTriangle(t, x, y)
  local function side(ax, ay, bx, by)
    return (bx - ax) * (y - ay) - (by - ay) * (x - ax)
  end
  local a, b, c = side(t[1], t[2], t[3], t[4]), side(t[3], t[4], t[5], t[6]), side(t[5], t[6], t[1], t[2])
  return (a >= 0 and b >= 0 and c >= 0) or (a <= 0 and b <= 0 and c <= 0)
end

local function drawnAt(graphics, rect)
  local cx, cy = centre(rect)
  local result = {}
  for _, call in ipairs(draws(graphics)) do
    if call.x == cx and call.y == cy then
      result[#result + 1] = call
    end
  end
  return result
end

local function state(overrides)
  local result = { keys = { left = "BACK", right = "GIFTS" }, dimmed = false, text = recordingText() }
  for key, value in pairs(overrides or {}) do
    result[key] = value
  end
  return result
end

function T.draw_paints_meshes_inside_the_pane_and_keeps_controls_off_the_lcd()
  local graphics = recordingGraphics()
  Device.draw(graphics, state())
  local all = draws(graphics)
  Assert.isTrue(#all > 0, "the face is painted with meshes")
  for _, call in ipairs(all) do
    for _, t in ipairs(triangles(call)) do
      for index = 1, 6, 2 do
        Assert.isTrue(t[index] >= 0 and t[index] <= Device.WIDTH, "mesh x stays in the pane")
        Assert.isTrue(t[index + 1] >= 0 and t[index + 1] <= Device.HEIGHT, "mesh y stays in the pane")
      end
    end
  end
  local controls = {}
  for _, rect in pairs(Device.BUTTON_RECTS) do
    controls[#controls + 1] = rect
  end
  for _, rect in pairs(Device.KEY_RECTS) do
    controls[#controls + 1] = rect
  end
  for _, rect in ipairs(controls) do
    local placed = drawnAt(graphics, rect)
    Assert.isTrue(#placed > 0, "each control paints at its own centre")
    for _, call in ipairs(placed) do
      for _, t in ipairs(triangles(call)) do
        for index = 1, 6, 2 do
          Assert.isFalse(
            overlaps({ x = t[index], y = t[index + 1], width = 0.001, height = 0.001 }, Device.LCD_RECT),
            "controls never paint over the LCD"
          )
        end
      end
    end
  end
end

function T.shell_keys_and_buttons_sit_on_the_opaque_shell()
  local graphics = recordingGraphics()
  Device.draw(graphics, state())
  local shell = {}
  for _, call in ipairs(draws(graphics)) do
    local opaque = call.x == 0 and call.y == 0
    for _, vertex in ipairs(call.mesh.vertices) do
      opaque = opaque and vertex[8] == 1
    end
    if opaque then
      for _, t in ipairs(triangles(call)) do
        shell[#shell + 1] = t
      end
    end
  end
  local function onShell(x, y)
    for _, t in ipairs(shell) do
      if insideTriangle(t, x, y) then
        return true
      end
    end
    return false
  end
  for _, entry in ipairs(rects()) do
    if entry.name ~= "lcd" then
      local rect = entry.rect
      for _, corner in ipairs({
        { rect.x, rect.y },
        { rect.x + rect.width, rect.y },
        { rect.x, rect.y + rect.height },
        { rect.x + rect.width, rect.y + rect.height },
      }) do
        Assert.isTrue(onShell(corner[1], corner[2]), entry.name .. " corner lies on the shell")
      end
    end
  end
end

function T.meshes_are_built_once_per_graphics_and_caller_state_is_restored()
  local graphics = recordingGraphics()
  Device.draw(graphics, state())
  local built = graphics.meshes
  Assert.isTrue(built > 0, "the first paint builds the face meshes")
  Device.draw(graphics, state({ pressed = { left = true }, dimmed = true }))
  Assert.equal(graphics.meshes, built, "later paints reuse the meshes")
  Assert.equal(graphics.lineStyle, "rough", "the caller's line style is restored")
  Assert.equal(graphics.lineWidth, 1, "the caller's line width is restored")
  Assert.equal(table.concat(graphics.color, ","), "1,1,1,1", "the colour is left white")
end

function T.draw_labels_only_the_supplied_keys_inside_them()
  local text = recordingText()
  local graphics = recordingGraphics()
  Device.draw(graphics, { keys = { left = "BACK" }, dimmed = false, text = text })
  Assert.equal(#text.drawn, 1, "only the supplied key label is drawn")
  Assert.equal(text.drawn[1].content, "BACK", "the label goes through the text renderer")
  local key = Device.KEY_RECTS.left
  Assert.isTrue(
    text.drawn[1].x >= key.x and text.drawn[1].x + 16 <= key.x + key.width,
    "the label is centred inside its key"
  )
  Assert.equal(#drawnAt(graphics, Device.KEY_RECTS.right), 0, "an unlabelled key is not painted")
end

local function signature(calls)
  local parts = {}
  for _, call in ipairs(calls) do
    parts[#parts + 1] = string.format("%.3f:%s", call.angle, table.concat(call.color, ","))
  end
  return table.concat(parts, "|")
end

function T.pressed_buttons_repaint_only_themselves_and_dimming_fades_without_black()
  local plain = recordingGraphics()
  Device.draw(plain, state())
  local pressed = recordingGraphics()
  Device.draw(pressed, state({ pressed = { center = true } }))
  for name, rect in pairs(Device.BUTTON_RECTS) do
    local same = signature(drawnAt(plain, rect)) == signature(drawnAt(pressed, rect))
    Assert.equal(same, name ~= "center", name .. " button paint follows only its own press")
  end

  local dimmed = recordingGraphics()
  Device.draw(dimmed, state({ dimmed = true }))
  for name, rect in pairs(Device.BUTTON_RECTS) do
    for _, call in ipairs(drawnAt(dimmed, rect)) do
      Assert.isTrue(call.color[4] < 1, name .. " button fades while dimmed")
    end
  end
  for _, call in ipairs(dimmed.calls) do
    Assert.isFalse(
      call.name ~= "draw" and call.mode == "fill" and call.color[1] == 0 and call.color[2] == 0,
      "dimming paints no black overlay"
    )
  end
  for side, rect in pairs(Device.KEY_RECTS) do
    Assert.equal(signature(drawnAt(dimmed, rect)), signature(drawnAt(plain, rect)), side .. " key ignores dimming")
  end
end

return { tests = T }
