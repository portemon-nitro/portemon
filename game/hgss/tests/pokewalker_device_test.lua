-- Pokewalker device face: pure geometry and hit testing over the fixed
-- 256x192 pane, the LCD palette ordering, and the paint contract the
-- screen relies on (meshes inside the pane, controls off the LCD and on
-- the shell, pressed/dimmed buttons, an LCD overlay confined to its edges,
-- meshes built once) against a recording graphics fake.

local Assert = require("tests.support.Assert")
local Device = require("game.hgss.src.pokewalker.PokewalkerDevice")

local T = {}

local function rects()
  local all = {}
  for name, rect in pairs(Device.BUTTON_RECTS) do
    all[#all + 1] = { name = "button " .. name, rect = rect }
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

function T.buttons_and_lcd_never_overlap()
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
  end
  local x, y = centre(Device.LCD_RECT)
  Assert.equal(Device.buttonAt(x, y), nil, "the LCD is not a button")
  local left = Device.BUTTON_RECTS.left
  Assert.equal(Device.buttonAt(left.x - 9, left.y), "left", "hit areas give each button a generous target")
  Assert.equal(Device.buttonAt(left.x - 10, left.y), nil, "padding stops at 9px")
  local center = Device.BUTTON_RECTS.center
  Assert.isTrue(center.x - left.x - left.width > 16, "the side buttons sit apart from the centre button for touch")
  local pad = 9
  Assert.isTrue(
    left.x + left.width + pad <= center.x - pad and center.x + center.width + pad <= Device.BUTTON_RECTS.right.x - pad,
    "the padded touch targets stay disjoint"
  )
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
  local count = map ~= nil and #map or #call.mesh.vertices
  local function vertexAt(index)
    return map ~= nil and map[index] or index
  end
  for index = 1, count, 3 do
    local ax, ay = at(vertexAt(index))
    local bx, by = at(vertexAt(index + 1))
    local cx, cy = at(vertexAt(index + 2))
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
  local result = { dimmed = false }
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

function T.buttons_sit_on_the_opaque_shell()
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

function T.side_buttons_paint_subtle_recessed_arrow_facets()
  local graphics = recordingGraphics()
  Device.draw(graphics, state())
  for _, name in ipairs({ "left", "right" }) do
    local placed = drawnAt(graphics, Device.BUTTON_RECTS[name])
    Assert.equal(#placed, 3, name .. " button paints seam, cap, and recessed arrow")
    local arrow = placed[3]
    local darkest, brightest = math.huge, -1
    local minY, maxY = math.huge, -math.huge
    local points, radii = {}, {}
    for _, vertex in ipairs(arrow.mesh.vertices) do
      local luminance = (vertex[5] + vertex[6] + vertex[7]) / 3
      darkest = math.min(darkest, luminance)
      brightest = math.max(brightest, luminance)
      minY = math.min(minY, vertex[2])
      maxY = math.max(maxY, vertex[2])
      local key = string.format("%.3f,%.3f", vertex[1], vertex[2])
      if points[key] == nil then
        points[key] = { x = vertex[1], y = vertex[2] }
        radii[key] = math.sqrt(vertex[1] * vertex[1] + vertex[2] * vertex[2])
      end
    end
    local outerPoints, outerRadius = {}, 0
    for key, point in pairs(points) do
      if radii[key] > outerRadius + 1e-6 then
        outerRadius = radii[key]
        outerPoints = { point }
      elseif math.abs(radii[key] - outerRadius) <= 1e-6 then
        outerPoints[#outerPoints + 1] = point
      end
    end
    Assert.equal(#outerPoints, 3, name .. " arrow keeps three outer vertices")
    Assert.isTrue(outerRadius >= 5, name .. " arrow is large enough to read on the cap")
    Assert.isTrue(
      outerRadius <= Device.BUTTON_RECTS[name].width / 2 - 1,
      name .. " arrow keeps a border inside the cap"
    )
    local sumX, sumY = 0, 0
    for _, point in ipairs(outerPoints) do
      sumX, sumY = sumX + point.x, sumY + point.y
    end
    Assert.near(sumX / 3, 0, 0.01, name .. " arrow is centred on the cap")
    Assert.near(sumY / 3, 0, 0.01, name .. " arrow is centred on the cap")
    Assert.isTrue(brightest - darkest >= 0.05, name .. " arrow has lit and shadowed bevel walls")
    Assert.isTrue(brightest - darkest <= 0.35, name .. " arrow shading stays subtle")
    Assert.isTrue(darkest >= 0.35 and brightest <= 0.95, name .. " arrow tones stay close to the cap")
  end
  Assert.equal(#drawnAt(graphics, Device.BUTTON_RECTS.center), 2, "the centre button carries no arrow")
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

function T.overlay_rounds_and_shades_only_the_lcd_edges()
  local graphics = recordingGraphics()
  Device.draw(graphics, state())
  local built = graphics.meshes
  graphics.calls = {}
  Device.drawOverlay(graphics)
  Assert.equal(graphics.meshes, built, "the overlay shares the face's one-time meshes")
  local lcd = Device.LCD_RECT
  local cx, cy = centre(lcd)
  local middle = { x = lcd.x + 8, y = lcd.y + 8, width = lcd.width - 16, height = lcd.height - 16 }
  -- The corner sectors repaint the bezel ring the square LCD corners
  -- cover: the bezel outer bounds lie 4px outside the LCD rectangle.
  local bezel = { x = lcd.x - 4, y = lcd.y - 4, width = lcd.width + 8, height = lcd.height + 8 }
  local all = draws(graphics)
  Assert.isTrue(#all > 0, "the overlay paints meshes")
  local brightest = 0
  local shadowAlpha, shadowDepth = 0, 0
  for _, call in ipairs(all) do
    for _, vertex in ipairs(call.mesh.vertices) do
      brightest = math.max(brightest, (vertex[5] + vertex[6] + vertex[7]) / 3)
      if vertex[5] == 0 and vertex[6] == 0 and vertex[7] == 0 then
        shadowAlpha = math.max(shadowAlpha, vertex[8])
        if vertex[1] > lcd.x + 8 and vertex[1] < lcd.x + lcd.width - 8 then
          shadowDepth = math.max(shadowDepth, vertex[2] - lcd.y)
        end
      end
    end
    for _, t in ipairs(triangles(call)) do
      Assert.isFalse(insideTriangle(t, cx, cy), "the LCD middle stays uncovered")
      for index = 1, 6, 2 do
        local x, y = t[index], t[index + 1]
        Assert.isTrue(
          x >= bezel.x and x <= bezel.x + bezel.width and y >= bezel.y and y <= bezel.y + bezel.height,
          "the overlay stays within the bezel"
        )
        Assert.isFalse(
          overlaps({ x = x, y = y, width = 0.001, height = 0.001 }, middle),
          "the overlay keeps to the LCD edges"
        )
      end
    end
  end
  Assert.isTrue(brightest >= 0.35, "the corner sectors restore the bezel's gloss band")
  Assert.isTrue(shadowAlpha >= 0.75, "the LCD edge shadow darkens the recess")
  Assert.isTrue(shadowDepth >= 3.4, "the LCD edge shadow reaches deeper into the display")
  Assert.equal(graphics.lineStyle, "rough", "the caller's line style is restored")
  Assert.equal(graphics.lineWidth, 1, "the caller's line width is restored")
  Assert.equal(table.concat(graphics.color, ","), "1,1,1,1", "the colour is left white")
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
end

return { tests = T }
