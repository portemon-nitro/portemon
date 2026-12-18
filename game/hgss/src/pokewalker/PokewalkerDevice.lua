-- The Pokewalker device face: a fixed 256x192 pane holding the shell,
-- LCD bezel, and the three device buttons. Geometry
-- and hit testing are pure; paint draws shiny hard plastic as
-- vertex-shaded meshes in pane coordinates under whatever transform the
-- caller installed, so it never clips with a screen-space scissor. Mesh
-- edges are antialiased by smooth outline strokes, whose feather LÖVE
-- keeps at one screen pixel under any scale. The LCD image itself is not
-- painted here; LCD_RECT is where the caller places it, between `draw`
-- and `drawOverlay`.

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
  left = { x = 76, y = 162, width = 16, height = 16 },
  center = { x = 117, y = 155, width = 22, height = 22 },
  right = { x = 164, y = 162, width = 16, height = 16 },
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

-- Writes one row-major LCD index raster (bytes 0..3) into image data
-- through the LCD palette.
---@param data love.ImageData at least width x height
---@param width integer
---@param height integer
---@param pixels string row-major LCD indices
function PokewalkerDevice.paintLcd(data, width, height, pixels)
  local shades = PokewalkerDevice.LCD_SHADES
  for y = 0, height - 1 do
    local rowBase = y * width
    for x = 0, width - 1 do
      local shade = shades[string.byte(pixels, rowBase + x + 1) + 1]
      data:setPixel(x, y, shade[1], shade[2], shade[3], 1)
    end
  end
end

-- Generous touch padding around each cap; the targets stay disjoint and
-- never reach the LCD.
local HIT_PAD = 9
local BUTTON_NAMES = { "left", "center", "right" }
local NOTHING_PRESSED = {}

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
  for _, name in ipairs(BUTTON_NAMES) do
    if contains(PokewalkerDevice.BUTTON_RECTS[name], x, y) then
      return name
    end
  end
  return nil
end

---@class PokewalkerDeviceShape: PokewalkerDeviceRect
---@field radius number corner radius; half the short side makes a pill or disc

---@type PokewalkerDeviceShape
local SHELL = { x = 8, y = 3, width = 240, height = 182, radius = 44 }
local BAND_TOP, BAND_BOTTOM = 92, 100
---@type PokewalkerDeviceShape
local BEZEL = { x = 28, y = 14, width = 200, height = 136, radius = 10 }
---@type PokewalkerDeviceShape
local IR_WINDOW = { x = 114, y = 6, width = 28, height = 5, radius = 2.5 }
-- The LCD window follows the bezel's rounding: its corners are the
-- bezel contour inset to the LCD edge.
local LCD_INSET = PokewalkerDevice.LCD_RECT.x - BEZEL.x
---@type PokewalkerDeviceShape
local LCD_WINDOW = {
  x = PokewalkerDevice.LCD_RECT.x,
  y = PokewalkerDevice.LCD_RECT.y,
  width = PokewalkerDevice.LCD_RECT.width,
  height = PokewalkerDevice.LCD_RECT.height,
  radius = BEZEL.radius - LCD_INSET,
}
-- The seam each button sits in, as a width around its disc.
local SEAM_WIDTH = 0.6
-- Core width of the antialiasing strokes; LÖVE adds a one-screen-pixel
-- feather on each side at any scale.
local STROKE_WIDTH = 0.5
-- Light falls from the upper left, as a unit direction in pane space.
local LIGHT_X, LIGHT_Y = -0.5, -0.866

local RED_TOP = hex(0xe4433c)
local RED_LOW = hex(0xbf2723)
local RED_RIM = hex(0x7c1310)
local RED_EDGE = hex(0x9a1b17)
local WHITE_TOP = hex(0xf0eee8)
local WHITE_LOW = hex(0xd6d2c7)
local WHITE_RIM = hex(0xa9a397)
local WHITE_EDGE = hex(0xb7b1a5)
local BAND = hex(0x1d1e21)
local BEZEL_TOP = hex(0x2b2c31)
local BEZEL_LOW = hex(0x141518)
local IR = hex(0x2a1416)
local CAP_TOP = hex(0xf3f1ec)
local CAP_LOW = hex(0xdedad2)
local CAP_SHADE = hex(0xaaa498)
local SEAM = hex(0x7a746a)
local SPECULAR = { 1, 1, 1 }

---@param a number[]
---@param b number[]
---@param t number
---@return number, number, number
local function mix(a, b, t)
  t = math.max(0, math.min(1, t))
  return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t
end

-- Moves r,g,b toward `target` by t.
---@param r number
---@param g number
---@param b number
---@param target number[]
---@param t number
---@return number, number, number
local function toward(r, g, b, target, t)
  t = math.max(0, math.min(1, t))
  return r + (target[1] - r) * t, g + (target[2] - g) * t, b + (target[3] - b) * t
end

---@param from number
---@param to number
---@param x number
---@return number 0 below `from`, 1 above `to`, smooth between
local function smoothstep(from, to, x)
  local t = math.max(0, math.min(1, (x - from) / (to - from)))
  return t * t * (3 - 2 * t)
end

-- A hard-edged band over the inset depth: full between `from` and `to`,
-- falling to nothing within `soft` outside them. Contour rings at the
-- band edges keep the interpolated falloff that short.
---@param from number
---@param to number
---@param soft number
---@return fun(d: number): number
local function band(from, to, soft)
  local function shaped(d)
    return smoothstep(from - soft, from, d) * (1 - smoothstep(to, to + soft, d))
  end
  return shaped
end

-- How squarely an outline normal faces the light, 0..1.
local function facing(nx, ny)
  return math.max(0, nx * LIGHT_X + ny * LIGHT_Y)
end

---@alias PokewalkerShade fun(x: number, y: number, d: number, nx: number, ny: number): number, number, number, number

-- Outline parameters of a rounded rectangle: each point is a fraction
-- across the core rectangle (the shape minus its rounding) plus the
-- outward normal the rounding extends along. Corners carry their arcs;
-- straight sides are subdivided so shading has vertices to vary across.
---@param shape PokewalkerDeviceShape
---@return { fx: number, fy: number, nx: number, ny: number }[]
local function outlineParams(shape)
  local coreWidth = shape.width - 2 * shape.radius
  local coreHeight = shape.height - 2 * shape.radius
  local arcSteps = math.max(12, math.ceil(shape.radius * 0.6))
  local params = {}
  local function side(fromX, fromY, toX, toY, length, nx, ny)
    local steps = math.ceil(length / 6)
    for step = 1, steps - 1 do
      local t = step / steps
      params[#params + 1] = { fx = fromX + (toX - fromX) * t, fy = fromY + (toY - fromY) * t, nx = nx, ny = ny }
    end
  end
  local function arc(fx, fy, fromAngle)
    for step = 0, arcSteps do
      local angle = fromAngle + step / arcSteps * math.pi / 2
      params[#params + 1] = { fx = fx, fy = fy, nx = math.cos(angle), ny = math.sin(angle) }
    end
  end
  side(0, 0, 1, 0, coreWidth, 0, -1)
  arc(1, 0, -math.pi / 2)
  side(1, 0, 1, 1, coreHeight, 1, 0)
  arc(1, 1, 0)
  side(1, 1, 0, 1, coreWidth, 0, 1)
  arc(0, 1, math.pi / 2)
  side(0, 1, 0, 0, coreHeight, -1, 0)
  arc(0, 0, math.pi)
  return params
end

-- Inset depths from the silhouette inward: the given rim depths, then
-- widening steps until the contours collapse at the shape's middle.
---@param shape PokewalkerDeviceShape
---@param rim number[]
---@return number[]
local function insetsFor(shape, rim)
  local depth = math.min(shape.width, shape.height) / 2
  local insets = {}
  for _, d in ipairs(rim) do
    insets[#insets + 1] = d
  end
  local d = insets[#insets]
  while d < depth do
    d = math.min(depth, d + math.max(2, d * 0.3))
    insets[#insets + 1] = d
  end
  return insets
end

---@class PokewalkerContourMesh
---@field mesh love.Mesh
---@field outline number[] flat x,y silhouette (first contour) for the edge stroke

-- A rounded shape as concentric contours, each the silhouette inset by
-- one of `insets` (negative grows it), joined into triangles and shaded
-- per vertex. Vertex y clamps into [clipTop, clipBottom], so the halves
-- of one silhouette share its exact outline.
---@param graphics table<string, unknown>
---@param shape PokewalkerDeviceShape
---@param insets number[]
---@param shade PokewalkerShade
---@param clipTop number?
---@param clipBottom number?
---@return PokewalkerContourMesh
local function contourMesh(graphics, shape, insets, shade, clipTop, clipBottom)
  local radius = shape.radius
  local coreX, coreY = shape.x + radius, shape.y + radius
  local coreWidth, coreHeight = shape.width - 2 * radius, shape.height - 2 * radius
  local params = outlineParams(shape)
  local top, bottom = clipTop or -math.huge, clipBottom or math.huge
  local vertices, outline = {}, {}
  for _, d in ipairs(insets) do
    local round, shrink = radius - d, 0
    if round < 0 then
      shrink, round = math.min(-round, coreWidth / 2, coreHeight / 2), 0
    end
    for _, p in ipairs(params) do
      local x = coreX + shrink + p.fx * (coreWidth - 2 * shrink) + round * p.nx
      local y = coreY + shrink + p.fy * (coreHeight - 2 * shrink) + round * p.ny
      y = math.max(top, math.min(bottom, y))
      local r, g, b, a = shade(x, y, d, p.nx, p.ny)
      vertices[#vertices + 1] = { x, y, 0, 0, r, g, b, a }
      if d == insets[1] and (#outline == 0 or outline[#outline - 1] ~= x or outline[#outline] ~= y) then
        outline[#outline + 1] = x
        outline[#outline + 1] = y
      end
    end
  end
  local count = #params
  local map = {}
  for ring = 0, #insets - 2 do
    for index = 0, count - 1 do
      local a = ring * count + index + 1
      local b = ring * count + (index + 1) % count + 1
      map[#map + 1], map[#map + 2], map[#map + 3] = a, b, a + count
      map[#map + 1], map[#map + 2], map[#map + 3] = b, b + count, a + count
    end
  end
  local mesh = graphics.newMesh(vertices, "triangles", "static") --[[@as love.Mesh]]
  mesh:setVertexMap(map)
  return { mesh = mesh, outline = outline }
end

-- The shell's specular crescent: a hard band just inside the rim, lit
-- where the outline faces the light and cut off sharply where it turns
-- away. The shell rim insets put rings on both band edges.
local shellCrescent = band(2.5, 5.5, 0.3)

---@param nx number
---@param ny number
---@param from number facing where the crescent starts
---@return number
local function crescentReach(nx, ny, from)
  return smoothstep(from, from + 0.25, facing(nx, ny))
end

---@type PokewalkerShade
local function redShade(_, y, d, nx, ny)
  local r, g, b = mix(RED_TOP, RED_LOW, (y - SHELL.y) / (BAND_TOP - SHELL.y))
  r, g, b = toward(r, g, b, RED_RIM, math.exp(-d / 1.8) * (0.6 - 0.3 * facing(nx, ny)))
  r, g, b = toward(r, g, b, SPECULAR, shellCrescent(d) * crescentReach(nx, ny, 0.55) * 0.85)
  r, g, b = toward(r, g, b, RED_RIM, math.max(0, 1 - (BAND_TOP - y) / 4) * 0.4)
  return r, g, b, 1
end

---@type PokewalkerShade
local function whiteShade(_, y, d, nx, ny)
  local r, g, b = mix(WHITE_TOP, WHITE_LOW, (y - BAND_BOTTOM) / (SHELL.y + SHELL.height - BAND_BOTTOM))
  r, g, b = toward(r, g, b, WHITE_RIM, math.exp(-d / 2) * (0.7 - 0.35 * facing(nx, ny)))
  r, g, b = toward(r, g, b, SPECULAR, shellCrescent(d) * crescentReach(nx, ny, 0.45) * 0.9)
  r, g, b = toward(r, g, b, WHITE_RIM, math.max(0, 1 - (y - BAND_BOTTOM) / 3) * 0.45)
  return r, g, b, 1
end

---@type PokewalkerShade
local function bandShade(_, y, d)
  local r, g, b = toward(BAND[1], BAND[2], BAND[3], { 0.32, 0.33, 0.36 }, math.max(0, 1 - (y - BAND_TOP) / 1.5))
  r, g, b = toward(r, g, b, { 0, 0, 0 }, math.exp(-d / 2) * 0.6)
  return r, g, b, 1
end

---@type PokewalkerShade
local function shadowShade(_, _, d)
  return 0, 0, 0, 0.4 * math.max(0, math.min(1, (d + 5) / 6)) ^ 2
end

local bezelLip = band(0.3, 0.9, 0.35)
local bezelGloss = band(1.8, 2.6, 0.25)

---@type PokewalkerShade
local function bezelShade(_, y, d, nx, ny)
  local r, g, b = mix(BEZEL_TOP, BEZEL_LOW, (y - BEZEL.y) / BEZEL.height)
  local lit = facing(nx, ny)
  r, g, b = toward(r, g, b, { 0.45, 0.46, 0.5 }, bezelLip(d) * (0.15 + 0.7 * lit))
  r, g, b = toward(r, g, b, SPECULAR, bezelGloss(d) * crescentReach(nx, ny, 0.5) * 0.35)
  -- The recess around the LCD: its lower lip faces the light.
  if d > 3 then
    r, g, b = toward(r, g, b, { 0.32, 0.33, 0.36 }, math.max(0, ny) * 0.5)
    r, g, b = toward(r, g, b, { 0, 0, 0 }, math.max(0, -ny) * 0.6)
  end
  return r, g, b, 1
end

---@type PokewalkerShade
local function irShade(_, y, d)
  local r, g, b = toward(IR[1], IR[2], IR[3], { 0.55, 0.35, 0.36 }, math.max(0, 1 - (y - IR_WINDOW.y - 1) / 1.5))
  r, g, b = toward(r, g, b, { 0, 0, 0 }, math.exp(-d / 0.8) * 0.4)
  return r, g, b, 1
end

local LCD_SHADOW_DEPTH = 3.5
local LCD_SHADOW_ALPHA = 0.8

-- The inner shadow the bezel casts onto the LCD's lit-side edges.
---@type PokewalkerShade
local function lcdShadowShade(_, _, d, nx, ny)
  return 0, 0, 0, LCD_SHADOW_ALPHA * (1 - smoothstep(0, LCD_SHADOW_DEPTH, d)) * facing(nx, ny)
end

local capBevel = band(-1, 0.8, 0.4)
local capGloss = band(1.5, 2.3, 0.3)

-- A hard plastic button cap of `radius` centred on the origin: a flat
-- top with a faint fall-off downward, a narrow bevel catching the light
-- on its upper left and shaded on its lower right, and a hard specular
-- crescent just inside the bevel. Rotating it half a turn lights it from
-- below, which reads as the cap pressed in.
---@param radius number
---@return PokewalkerShade
local function capShade(radius)
  local function shade(_, y, d, nx, ny)
    local r, g, b = mix(CAP_TOP, CAP_LOW, (y / radius + 1) / 2)
    local lit = nx * LIGHT_X + ny * LIGHT_Y
    r, g, b = toward(r, g, b, SPECULAR, capBevel(d) * math.max(0, lit) * 0.8)
    r, g, b = toward(r, g, b, CAP_SHADE, capBevel(d) * math.max(0, -lit) * 0.75)
    r, g, b = toward(r, g, b, SPECULAR, capGloss(d) * smoothstep(0.55, 0.85, lit))
    return r, g, b, 1
  end
  return shade
end

---@type PokewalkerShade
local function seamShade()
  return SEAM[1], SEAM[2], SEAM[3], 1
end

-- The firm shadow a cap throws onto the shell, offset down-right.
---@type PokewalkerShade
local function capShadowShade(_, _, d)
  return 0, 0, 0, 0.3 * smoothstep(-SEAM_WIDTH - 0.9, -SEAM_WIDTH, d)
end

---@param rect PokewalkerDeviceRect
---@return PokewalkerDeviceShape centred on the origin
local function centred(rect)
  local width, height = rect.width, rect.height
  return { x = -width / 2, y = -height / 2, width = width, height = height, radius = math.min(width, height) / 2 }
end

---@class PokewalkerDeviceParts
---@field shadow PokewalkerContourMesh
---@field red PokewalkerContourMesh
---@field white PokewalkerContourMesh
---@field band PokewalkerContourMesh
---@field ir PokewalkerContourMesh
---@field bezel PokewalkerContourMesh
---@field lcdShadow PokewalkerContourMesh
---@field lcdCorners love.Mesh bezel contour sectors repainted over the LCD's square corners
---@field arrows { left: love.Mesh, right: love.Mesh } recessed side-button arrow markers
---@field caps { left: PokewalkerContourMesh, center: PokewalkerContourMesh, right: PokewalkerContourMesh }
---@field seams { left: PokewalkerContourMesh, center: PokewalkerContourMesh, right: PokewalkerContourMesh }
---@field shadows { left: PokewalkerContourMesh, center: PokewalkerContourMesh, right: PokewalkerContourMesh }

-- Static meshes, built once per graphics context and kept for its life.
---@type table<table, PokewalkerDeviceParts>
local partsByGraphics = setmetatable({}, { __mode = "k" })

-- The bezel contour rings that cross the LCD's square corners. They are
-- a prefix of the full bezel insets so the corner sectors reproduce the
-- exact bezel triangles the LCD image covers.
local LCD_CORNER_RINGS = { 1.25, 1.55, 1.8, 2.05, 2.35, 2.6, 2.85, 3.3, 3.7, 4.0 }

-- The four LCD corner sectors as one triangle mesh: the bezel contour
-- around each corner arc from the outer gloss band to the LCD window,
-- using the same rings, vertices, and shading as the face's bezel. The
-- sectors extend into the visible bezel outside the LCD rectangle and
-- repaint the same bezel there, so the covered corners match exactly.
---@param graphics table<string, unknown>
---@return love.Mesh
local function lcdCornerMesh(graphics)
  local coreX, coreY = BEZEL.x + BEZEL.radius, BEZEL.y + BEZEL.radius
  local right = BEZEL.x + BEZEL.width - BEZEL.radius
  local bottom = BEZEL.y + BEZEL.height - BEZEL.radius
  local corners = {
    { cx = right, cy = coreY, from = -math.pi / 2 },
    { cx = right, cy = bottom, from = 0 },
    { cx = coreX, cy = bottom, from = math.pi / 2 },
    { cx = coreX, cy = coreY, from = math.pi },
  }
  local arcSteps = math.max(12, math.ceil(BEZEL.radius * 0.6))
  local stride = arcSteps + 1
  local vertices, map = {}, {}
  for _, corner in ipairs(corners) do
    local base = #vertices
    for _, d in ipairs(LCD_CORNER_RINGS) do
      local round = BEZEL.radius - d
      for step = 0, arcSteps do
        local angle = corner.from + step / arcSteps * math.pi / 2
        local nx, ny = math.cos(angle), math.sin(angle)
        local x = corner.cx + round * nx
        local y = corner.cy + round * ny
        local r, g, b = bezelShade(x, y, d, nx, ny)
        vertices[#vertices + 1] = { x, y, 0, 0, r, g, b, 1 }
      end
    end
    for ring = 0, #LCD_CORNER_RINGS - 2 do
      for step = 0, arcSteps - 1 do
        local a = base + ring * stride + step + 1
        local b = a + 1
        local c = a + stride
        local d = c + 1
        map[#map + 1], map[#map + 2], map[#map + 3] = a, b, c
        map[#map + 1], map[#map + 2], map[#map + 3] = b, d, c
      end
    end
  end
  local mesh = graphics.newMesh(vertices, "triangles", "static") --[[@as love.Mesh]]
  mesh:setVertexMap(map)
  return mesh
end

-- Recessed arrow facets for the left and right buttons: a shallow
-- triangular pit with a lit lower wall and a shadowed upper wall, kept
-- close to the cap tone so the marker stays subtle.
---@param graphics table<string, unknown>
---@param side "left"|"right"
---@return love.Mesh
local function arrowMesh(graphics, side)
  local floor = { mix(CAP_LOW, CAP_SHADE, 0.22) }
  local litColor = { toward(floor[1], floor[2], floor[3], SPECULAR, 0.12) }
  local shadowColor = { toward(floor[1], floor[2], floor[3], BEZEL_LOW, 0.1) }
  local sign = side == "left" and -1 or 1
  local radius = 5.2
  local outer = {
    { x = sign * radius, y = 0 },
    { x = -sign * radius / 2, y = -radius * math.sqrt(3) / 2 },
    { x = -sign * radius / 2, y = radius * math.sqrt(3) / 2 },
  }
  local centroid = { x = 0, y = 0 }
  local inner = {}
  for index, point in ipairs(outer) do
    inner[index] = { x = point.x * 0.75, y = point.y * 0.75 }
  end
  local vertices = {}
  local function emit(point, color)
    vertices[#vertices + 1] = { point.x, point.y, 0, 0, color[1], color[2], color[3], 1 }
  end
  for index = 1, 3 do
    local nextIndex = index % 3 + 1
    local mid = {
      x = (outer[index].x + outer[nextIndex].x) / 2,
      y = (outer[index].y + outer[nextIndex].y) / 2,
    }
    local dx, dy = mid.x - centroid.x, mid.y - centroid.y
    local length = math.sqrt(dx * dx + dy * dy)
    if length > 0 then
      dx, dy = dx / length, dy / length
    end
    local outwardLight = dx * LIGHT_X + dy * LIGHT_Y
    local inwardLight = -outwardLight
    local color
    if inwardLight > 0 then
      color = { toward(floor[1], floor[2], floor[3], litColor, inwardLight) }
    else
      color = { toward(floor[1], floor[2], floor[3], shadowColor, -inwardLight) }
    end
    emit(outer[index], color)
    emit(outer[nextIndex], color)
    emit(inner[nextIndex], color)
    emit(outer[index], color)
    emit(inner[nextIndex], color)
    emit(inner[index], color)
  end
  emit(inner[1], floor)
  emit(inner[2], floor)
  emit(inner[3], floor)
  return graphics.newMesh(vertices, "triangles", "static") --[[@as love.Mesh]]
end

---@param graphics table<string, unknown>
---@return PokewalkerDeviceParts
local function partsFor(graphics)
  local parts = partsByGraphics[graphics]
  if parts ~= nil then
    return parts
  end
  local shellRim = { 0, 0.6, 1.4, 2.2, 2.5, 2.8, 3.5, 4.5, 5.5, 5.8, 6.5, 8, 10 }
  local shellInsets = insetsFor(SHELL, shellRim)
  local capRim = { 0, 0.4, 0.8, 1.2, 1.5, 1.8, 2.0, 2.3, 2.6, 3.2 }
  local shadowShape =
    { x = SHELL.x, y = SHELL.y + 2, width = SHELL.width, height = SHELL.height, radius = SHELL.radius }
  parts = {
    shadow = contourMesh(graphics, shadowShape, { -5, -4, -3, -2, -1, 0, 1 }, shadowShade),
    red = contourMesh(graphics, SHELL, shellInsets, redShade, nil, BAND_TOP + 1),
    white = contourMesh(graphics, SHELL, shellInsets, whiteShade, BAND_BOTTOM - 1, nil),
    band = contourMesh(graphics, SHELL, shellInsets, bandShade, BAND_TOP, BAND_BOTTOM),
    ir = contourMesh(graphics, IR_WINDOW, insetsFor(IR_WINDOW, { 0, 0.5 }), irShade),
    bezel = contourMesh(
      graphics,
      BEZEL,
      insetsFor(BEZEL, { 0, 0.3, 0.6, 0.9, 1.25, 1.55, 1.8, 2.05, 2.35, 2.6, 2.85, 3.3, 3.7, 4.0, 4.5 }),
      bezelShade
    ),
    lcdShadow = contourMesh(graphics, LCD_WINDOW, { 0, 0.5, 1, 1.75, 2.5, LCD_SHADOW_DEPTH }, lcdShadowShade),
    lcdCorners = lcdCornerMesh(graphics),
    arrows = { left = arrowMesh(graphics, "left"), right = arrowMesh(graphics, "right") },
    caps = {},
    seams = {},
    shadows = {},
  }
  for _, name in ipairs(BUTTON_NAMES) do
    local cap = centred(PokewalkerDevice.BUTTON_RECTS[name])
    parts.caps[name] = contourMesh(graphics, cap, insetsFor(cap, capRim), capShade(cap.radius))
    parts.seams[name] = contourMesh(graphics, cap, { -SEAM_WIDTH, 0 }, seamShade)
    parts.shadows[name] =
      contourMesh(graphics, cap, { -SEAM_WIDTH - 0.9, -SEAM_WIDTH - 0.45, -SEAM_WIDTH, 0 }, capShadowShade)
  end
  partsByGraphics[graphics] = parts
  return parts
end

---@param graphics table<string, unknown>
---@param part PokewalkerContourMesh
---@param edge number[]?
local function fill(graphics, part, edge)
  graphics.setColor(1, 1, 1, 1)
  graphics.draw(part.mesh, 0, 0)
  if edge ~= nil then
    graphics.setColor(edge[1], edge[2], edge[3], 1)
    graphics.polygon("line", part.outline)
  end
end

---@class PokewalkerDeviceState
---@field pressed { left: boolean?, center: boolean?, right: boolean? }?
---@field dimmed boolean true while the device buttons are held/disabled

-- Paints the shadow, shell, band, IR window, bezel, and buttons in
-- pane coordinates. The LCD area inside the bezel is left for the
-- caller. Each button is a separate cap in a dark seam; a pressed cap
-- is lit from below and its shadow shortens; dimmed buttons fade toward
-- the shell. The caller's line style is restored and the colour is left
-- white.
---@param graphics table<string, unknown>
---@param state PokewalkerDeviceState
function PokewalkerDevice.draw(graphics, state)
  local parts = partsFor(graphics)
  local lineStyle, lineWidth = graphics.getLineStyle(), graphics.getLineWidth()
  graphics.setLineStyle("smooth")
  graphics.setLineWidth(STROKE_WIDTH)

  graphics.setColor(1, 1, 1, 1)
  graphics.draw(parts.shadow.mesh, 0, 0)
  fill(graphics, parts.red, RED_EDGE)
  fill(graphics, parts.white, WHITE_EDGE)
  fill(graphics, parts.band, BAND)
  fill(graphics, parts.ir, IR)
  fill(graphics, parts.bezel, BAND)

  local pressed = state.pressed or NOTHING_PRESSED
  local alpha = state.dimmed and 0.45 or 1
  for _, name in ipairs(BUTTON_NAMES) do
    local rect = PokewalkerDevice.BUTTON_RECTS[name]
    local cx, cy = rect.x + rect.width / 2, rect.y + rect.height / 2
    local radius = rect.width / 2
    local down = pressed[name] == true
    local tone = down and 0.93 or 1
    local drop = down and 0.4 or 1
    graphics.setColor(1, 1, 1, alpha)
    graphics.draw(parts.shadows[name].mesh, cx + 0.5 * drop, cy + 0.9 * drop)
    graphics.draw(parts.seams[name].mesh, cx, cy)
    graphics.setColor(SEAM[1], SEAM[2], SEAM[3], alpha)
    graphics.circle("line", cx, cy, radius + SEAM_WIDTH, 64)
    graphics.setColor(tone, tone, tone, alpha)
    graphics.draw(parts.caps[name].mesh, cx, cy, down and math.pi or 0)
    if name ~= "center" then
      graphics.setColor(tone, tone, tone, alpha)
      graphics.draw(parts.arrows[name], cx, cy)
    end
    graphics.setColor(SEAM[1], SEAM[2], SEAM[3], alpha)
    graphics.circle("line", cx, cy, radius, 64)
  end
  graphics.setLineStyle(lineStyle)
  graphics.setLineWidth(lineWidth)
  graphics.setColor(1, 1, 1, 1)
end

-- Paints over the LCD image the caller placed at LCD_RECT: the bezel's
-- rounded inner corners and the shadow its lip casts on the lit-side
-- edges. Line style is restored and the colour is left white.
---@param graphics table<string, unknown>
function PokewalkerDevice.drawOverlay(graphics)
  local parts = partsFor(graphics)
  local lineStyle, lineWidth = graphics.getLineStyle(), graphics.getLineWidth()
  graphics.setLineStyle("smooth")
  graphics.setLineWidth(STROKE_WIDTH)
  graphics.setColor(1, 1, 1, 1)
  graphics.draw(parts.lcdCorners, 0, 0)
  graphics.draw(parts.lcdShadow.mesh, 0, 0)
  graphics.setColor(BEZEL_LOW[1], BEZEL_LOW[2], BEZEL_LOW[3], 1)
  graphics.polygon("line", parts.lcdShadow.outline)
  graphics.setLineStyle(lineStyle)
  graphics.setLineWidth(lineWidth)
  graphics.setColor(1, 1, 1, 1)
end

return PokewalkerDevice
