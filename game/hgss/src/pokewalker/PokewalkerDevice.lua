-- The Pokewalker device face: a fixed 256x192 pane holding the shell,
-- LCD bezel, three device buttons, and two context shell keys. Geometry
-- and hit testing are pure; paint draws glossy plastic as vertex-shaded
-- meshes in pane coordinates under whatever transform the caller
-- installed, so it never clips with a screen-space scissor. Mesh edges
-- are antialiased by smooth outline strokes, whose feather LÖVE keeps at
-- one screen pixel under any scale. The LCD image itself is not painted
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

local HIT_PAD = 3
local BUTTON_NAMES = { "left", "center", "right" }
local KEY_SIDES = { "left", "right" }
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

---@param x number pane x
---@param y number pane y
---@return "left"|"right"|nil
function PokewalkerDevice.keyAt(x, y)
  for _, name in ipairs(KEY_SIDES) do
    if contains(PokewalkerDevice.KEY_RECTS[name], x, y) then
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
local LINE_HEIGHT = 16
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
local DOME = hex(0xf7f5f0)
local DOME_SHADE = hex(0xb9b3a6)
local DOME_EDGE = hex(0xc9c3b7)
local SOCKET = hex(0x5a5246)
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

---@param center number
---@param width number
---@return fun(d: number): number gaussian bump over the inset depth
local function bump(center, width)
  local function shaped(d)
    local u = (d - center) / width
    return math.exp(-u * u)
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
  local arcSteps = math.max(6, math.ceil(shape.radius * 0.6))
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

local redCrescent = bump(4, 1.7)
local redSheen = bump(7, 5)
local whiteCrescent = bump(4.5, 2.2)

---@type PokewalkerShade
local function redShade(_, y, d, nx, ny)
  local r, g, b = mix(RED_TOP, RED_LOW, (y - SHELL.y) / (BAND_TOP - SHELL.y))
  r, g, b = toward(r, g, b, RED_RIM, math.exp(-d / 2.5) * (0.55 - 0.3 * facing(nx, ny)))
  local lit = facing(nx, ny)
  r, g, b = toward(r, g, b, SPECULAR, redSheen(d) * lit * 0.12 + redCrescent(d) * lit ^ 3 * 0.7)
  r, g, b = toward(r, g, b, RED_RIM, math.max(0, 1 - (BAND_TOP - y) / 5) * 0.35)
  return r, g, b, 1
end

---@type PokewalkerShade
local function whiteShade(_, y, d, nx, ny)
  local r, g, b = mix(WHITE_TOP, WHITE_LOW, (y - BAND_BOTTOM) / (SHELL.y + SHELL.height - BAND_BOTTOM))
  r, g, b = toward(r, g, b, WHITE_RIM, math.exp(-d / 3) * (0.6 - 0.35 * facing(nx, ny)))
  r, g, b = toward(r, g, b, SPECULAR, whiteCrescent(d) * facing(nx, ny) ^ 2 * 0.7)
  r, g, b = toward(r, g, b, WHITE_RIM, math.max(0, 1 - (y - BAND_BOTTOM) / 4) * 0.4)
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

local bezelLip = bump(0.6, 0.7)
local bezelGloss = bump(2.2, 0.9)

---@type PokewalkerShade
local function bezelShade(_, y, d, nx, ny)
  local r, g, b = mix(BEZEL_TOP, BEZEL_LOW, (y - BEZEL.y) / BEZEL.height)
  local lit = facing(nx, ny)
  r, g, b = toward(r, g, b, { 0.45, 0.46, 0.5 }, bezelLip(d) * (0.15 + 0.7 * lit))
  r, g, b = toward(r, g, b, SPECULAR, bezelGloss(d) * lit ^ 2 * 0.18)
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

-- A plastic dome or pill of `radius` centred on the origin: a shallow
-- surface lit from the upper left with a specular spot, ringed by a
-- soft edge. Rotating it half a turn lights it from below, which reads
-- as the dome pressed in.
---@param radius number
---@param halfWidth number
---@return PokewalkerShade
local function domeShade(radius, halfWidth)
  local function shade(x, y, d, nx, ny)
    local tilt = (1 - d / radius) * 0.75
    local diffuse = tilt * (nx * LIGHT_X + ny * LIGHT_Y) * 0.7 + math.sqrt(1 - tilt * tilt) * 0.75
    local r, g, b = mix(DOME_SHADE, DOME, (diffuse - 0.05) / 0.8)
    local sx, sy = (x / halfWidth + 0.3) * halfWidth / radius, y / radius + 0.42
    r, g, b = toward(r, g, b, SPECULAR, math.exp(-(sx * sx + sy * sy) / 0.07) * 0.9)
    r, g, b = toward(r, g, b, DOME_EDGE, math.exp(-d / 0.6) * 0.6)
    return r, g, b, 1
  end
  return shade
end

---@type PokewalkerShade
local function socketShade(_, _, d)
  return SOCKET[1], SOCKET[2], SOCKET[3], 0.3 * math.max(0, math.min(1, (d + 2.4) / 2.4)) ^ 2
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
---@field domes { left: PokewalkerContourMesh, center: PokewalkerContourMesh, right: PokewalkerContourMesh }
---@field sockets { left: PokewalkerContourMesh, center: PokewalkerContourMesh, right: PokewalkerContourMesh }
---@field key PokewalkerContourMesh
---@field keySocket PokewalkerContourMesh

-- Static meshes, built once per graphics context and kept for its life.
---@type table<table, PokewalkerDeviceParts>
local partsByGraphics = setmetatable({}, { __mode = "k" })

---@param graphics table<string, unknown>
---@return PokewalkerDeviceParts
local function partsFor(graphics)
  local parts = partsByGraphics[graphics]
  if parts ~= nil then
    return parts
  end
  local shellRim = { 0, 0.6, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 8, 10 }
  local shellInsets = insetsFor(SHELL, shellRim)
  local domeRim = { 0, 0.4, 0.9, 1.5, 2.2, 3 }
  local key = centred(PokewalkerDevice.KEY_RECTS.left)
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
      insetsFor(BEZEL, { 0, 0.4, 0.8, 1.3, 1.8, 2.3, 2.8, 3.3, 3.7, 4.5 }),
      bezelShade
    ),
    domes = {},
    sockets = {},
    key = contourMesh(graphics, key, insetsFor(key, domeRim), domeShade(key.radius, key.width / 2)),
    keySocket = contourMesh(graphics, key, { -2.4, -1.2, 0, 1 }, socketShade),
  }
  for _, name in ipairs(BUTTON_NAMES) do
    local dome = centred(PokewalkerDevice.BUTTON_RECTS[name])
    parts.domes[name] = contourMesh(graphics, dome, insetsFor(dome, domeRim), domeShade(dome.radius, dome.width / 2))
    parts.sockets[name] = contourMesh(graphics, dome, { -2.4, -1.2, 0, 1 }, socketShade)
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

---@class PokewalkerDeviceText
---@field drawText fun(self: PokewalkerDeviceText, content: string, x: number, y: number)
---@field textWidth fun(self: PokewalkerDeviceText, content: string): number

---@class PokewalkerDeviceState
---@field keys { left: string?, right: string? } labels of the shown context keys
---@field pressed { left: boolean?, center: boolean?, right: boolean? }?
---@field dimmed boolean true while the device buttons are held/disabled
---@field text PokewalkerDeviceText

-- Paints the shadow, shell, band, IR window, bezel, buttons, and keys in
-- pane coordinates. The LCD area inside the bezel is left for the
-- caller. A pressed button is lit from below; dimmed buttons fade toward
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
    local down = pressed[name] == true
    local tone = down and 0.93 or 1
    graphics.setColor(1, 1, 1, alpha)
    graphics.draw(parts.sockets[name].mesh, cx + 0.4, cy + 0.7)
    graphics.setColor(tone, tone, tone, alpha)
    graphics.draw(parts.domes[name].mesh, cx, cy, down and math.pi or 0)
    graphics.setColor(DOME_EDGE[1] * tone, DOME_EDGE[2] * tone, DOME_EDGE[3] * tone, alpha)
    graphics.circle("line", cx, cy, rect.width / 2, 48)
  end
  for _, side in ipairs(KEY_SIDES) do
    local label = state.keys[side]
    if label ~= nil then
      local rect = PokewalkerDevice.KEY_RECTS[side]
      local cx, cy = rect.x + rect.width / 2, rect.y + rect.height / 2
      local radius = rect.height / 2
      graphics.setColor(1, 1, 1, 1)
      graphics.draw(parts.keySocket.mesh, cx + 0.4, cy + 0.7)
      graphics.draw(parts.key.mesh, cx, cy)
      graphics.setColor(DOME_EDGE[1], DOME_EDGE[2], DOME_EDGE[3], 1)
      graphics.rectangle("line", rect.x, rect.y, rect.width, rect.height, radius, radius, 24)
      local text = state.text
      graphics.setColor(1, 1, 1, 1)
      text:drawText(
        label,
        rect.x + math.floor((rect.width - text:textWidth(label)) / 2),
        rect.y + math.floor((rect.height - LINE_HEIGHT) / 2)
      )
    end
  end
  graphics.setLineStyle(lineStyle)
  graphics.setLineWidth(lineWidth)
  graphics.setColor(1, 1, 1, 1)
end

return PokewalkerDevice
