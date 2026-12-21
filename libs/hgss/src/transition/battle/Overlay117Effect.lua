-- Owns one overlay 117 Team Rocket transition task.
--
-- The native family has two shapes behind one loader. The grunt intro
-- flashes the main screen twice, launches six "R" sprites that fly to the
-- screen center while shrinking and rotating, hides each on arrival, then
-- fades before deleting its sprites. The executive worker opens a middle
-- window over its banner screens, slides the portrait in while the name
-- window follows it, runs a brightness transition, slides the portrait
-- out, and fades to black before teardown. Route data selects the shape:
-- routes with a trainer record block run the worker, routes with only a
-- sprite set run the intro.

local Overlay114Sprites = require("libs.hgss.src.transition.battle.Overlay114Sprites")

local Overlay117Effect = {}
Overlay117Effect.__index = Overlay117Effect

local FX32 = 4096

-- Raw palette-fade words from the pinned intro callback. The first word
-- bounds the host-visible steps; the native completion gate is
-- hardware-side, so the words are reported raw, never converted.
local INTRO_FADE_ARGS = { 0xC, 1, 4, 0, 3, 0x22 }

-- Raw worker counts and coefficients.
local WORKER_SCROLL_TICKS = 12
local WORKER_SCROLL_STEP = 24
local WORKER_OPEN_WAIT = 13
local WORKER_BLEND_INIT = 12
local WORKER_BLEND_STEP = 4
local WORKER_BLEND_MAX = 0x10
local WORKER_BRIGHTNESS_ARGS = { 8, 0, 0x10, 0x1E }
local WORKER_BRIGHTNESS_SENTINEL = 0x14A5
local WORKER_FINAL_FADE_ARGS = { 4, 1, 0, 4, 0, 0x7FFF }
local WORKER_SPRITE_START_X = 320
local WORKER_SPRITE_CENTER_X = 128
local WORKER_SPRITE_CENTER_Y = 128
local WORKER_SPRITE_EXIT_X = -96
local WORKER_WINDOW_X = 0
local WORKER_WINDOW_Y = 20

local INTRO_SPRITE_COUNT = 6

-- Flight path of one grunt sprite: start and end points with an initial
-- velocity per axis, a launch delay in ticks, and a signed rotation target
-- in native rotation units.
local INTRO_MOTIONS = {
  {
    startX = 260,
    endX = 128,
    velocityX = -30,
    startY = 0,
    endY = 100,
    velocityY = 20,
    delay = 4,
    rotation = 0xFFFF * 2,
  },
  { startX = -16, endX = 128, velocityX = 30, startY = 160, endY = 100, velocityY = -20, delay = 3, rotation = 0xFFFF },
  {
    startX = 0,
    endX = 128,
    velocityX = 30,
    startY = -16,
    endY = 100,
    velocityY = 20,
    delay = 4,
    rotation = -0xFFFF * 3,
  },
  {
    startX = 140,
    endX = 128,
    velocityX = -10,
    startY = 160,
    endY = 100,
    velocityY = -20,
    delay = 2,
    rotation = -0xFFFF * 2,
  },
  {
    startX = 260,
    endX = 128,
    velocityX = -30,
    startY = 80,
    endY = 100,
    velocityY = 1,
    delay = 3,
    rotation = -0xFFFF * 3,
  },
  { startX = 0, endX = 128, velocityX = 30, startY = 160, endY = 100, velocityY = -20, delay = 3, rotation = 0xFFFF },
}

---@param value integer
---@return integer
local function roundFx(value)
  return math.floor((value + 2048) / FX32)
end

---@param numerator integer
---@param denominator integer
---@return integer
local function fxDivide(numerator, denominator)
  return (math.modf(numerator * FX32 / denominator))
end

---@param start integer
---@param finish integer
---@param velocity integer
---@param duration integer
---@return table<string, integer>
local function newQuadratic(start, finish, velocity, duration)
  local remaining = finish - start - roundFx(velocity * duration * FX32)
  local numerator = roundFx(remaining * 8192)
  local acceleration = fxDivide(numerator, duration * duration * FX32)
  return {
    start = start,
    finish = finish,
    velocity = velocity,
    acceleration = acceleration,
    duration = duration,
    tick = 0,
    value = start,
  }
end

---@param task table<string, integer>
---@return integer
---@return boolean
local function stepQuadratic(task)
  local tick = task.tick
  local linear = roundFx(task.velocity * tick * FX32)
  local square = tick * tick * FX32
  local curved = roundFx(task.acceleration * square)
  task.value = task.start + linear + fxDivide(curved, 2 * FX32)
  task.tick = tick + 1
  if task.tick > task.duration then
    task.tick = task.duration
    return task.finish, true
  end
  return task.value, false
end

---@param start integer
---@param finish integer
---@param duration integer
---@return table<string, integer>
local function newLinear(start, finish, duration)
  return { start = start, finish = finish, duration = duration, frame = 0, value = start }
end

---@param task table<string, integer>
---@return boolean
local function stepLinear(task)
  task.value = task.start + math.modf((task.finish - task.start) * task.frame / task.duration)
  if task.frame + 1 <= task.duration then
    task.frame = task.frame + 1
    return false
  end
  task.frame = task.duration
  return true
end

---@class Overlay117Flash
---@field target integer
---@field count integer
---@field frame integer
---@field returning boolean
---@field flashes integer
---@field value integer

-- One native helper-flash run: the main screen brightness pulses between
-- zero and the target `count` times over three-tick ramps.
---@param target integer signed brightness endpoint
---@param count integer pulse count
---@return Overlay117Flash
local function newFlash(target, count)
  return { target = target, count = count, frame = 0, returning = false, flashes = 0, value = 0 }
end

---@param flash Overlay117Flash
---@return boolean done
---@return integer brightness
local function stepFlash(flash)
  local start = flash.returning == false and 0 or flash.target
  local finish = flash.returning == false and flash.target or 0
  flash.value = start + math.modf((finish - start) * flash.frame / 3)
  flash.frame = flash.frame + 1
  if flash.frame > 3 then
    flash.frame = 0
    if flash.returning == false then
      flash.returning = true
    else
      flash.flashes = flash.flashes + 1
      if flash.flashes >= flash.count then
        return true, flash.value
      end
      flash.returning = false
    end
  end
  return false, flash.value
end

---@param reference unknown
---@param resources table<string, unknown>
---@return table<string, unknown>
local function loaded(reference, resources)
  assert(type(reference) == "string" and reference ~= "", "overlay 117 asset reference is semantic")
  local value = resources[reference]
  assert(type(value) == "table", "overlay 117 selected resource is loaded: " .. reference)
  return value
end

-- Rasterizes one executive background screen the way the native loader
-- writes it: 4bpp characters through the screen map onto palette bank 0,
-- colour 0 transparent so lower planes show through.
---@param group table<string, unknown> background palette/character keys
---@param resources table<string, unknown>
---@param mapKey string staged screen resource key
---@return { width: integer, height: integer, pixels: string }
local function rasterizeBackground(group, resources, mapKey)
  local palette = loaded(group.palette, resources)
  local characters = loaded(group.character, resources)
  local map = loaded(mapKey, resources)
  assert(characters.depth == 3, "overlay 117 background characters are 4bpp")
  assert(type(map.width) == "number" and map.width % 8 == 0 and map.width > 0, "background map width is tile aligned")
  assert(
    type(map.height) == "number" and map.height % 8 == 0 and map.height > 0,
    "background map height is tile aligned"
  )
  local width, height = map.width, map.height
  local columns = width / 8
  local tileCount = #characters.tiles / 32
  local transparent = string.char(0, 0, 0, 0)
  local rows = {}
  for y = 0, height - 1 do
    local row = {}
    local tileRow = math.floor(y / 8)
    for x = 0, width - 1 do
      local entry = map.entries[tileRow * columns + math.floor(x / 8) + 1]
      local pixel = transparent
      if entry ~= nil then
        assert(entry.tile < tileCount, "background map entry names a decoded character")
        local px = entry.flipH and 7 - x % 8 or x % 8
        local py = entry.flipV and 7 - y % 8 or y % 8
        local byte = string.byte(characters.tiles, entry.tile * 32 + py * 4 + math.floor(px / 2) + 1)
        local index = px % 2 == 0 and byte % 16 or math.floor(byte / 16)
        if index ~= 0 then
          local color = assert(palette.colors[index + 1], "background pixel is within palette bank zero")
          pixel = string.char(color.r, color.g, color.b, 255)
        end
      end
      row[x + 1] = pixel
    end
    rows[y + 1] = table.concat(row)
  end
  return { width = width, height = height, pixels = table.concat(rows) }
end

---@param sprites table[]
---@param uploadedImages table<unknown, unknown> image records to uploaded host handles
local function animateSprites(sprites, uploadedImages)
  for _, sprite in ipairs(sprites) do
    sprite.frameTicks = sprite.frameTicks + 1
    if sprite.frameTicks >= sprite.duration then
      sprite.frameTicks = 0
      sprite.frameIndex = sprite.frameIndex % #sprite.frames + 1
      local frame = sprite.frames[sprite.frameIndex]
      sprite.image = frame.image
      sprite.imageHandle = uploadedImages and uploadedImages[frame.image] or nil
      sprite.affine = frame.affine
      sprite.duration = frame.duration
    end
  end
end

---@param group table<string, string> semantic sprite resource references
---@param resources table<string, unknown> decoded route resources
---@param label string owner behind diagnostics
---@return table[] rendered sprite frames
local function renderFrames(group, resources, label)
  local palette = assert(resources[group.palette], label .. " sprite palette is loaded")
  local characters = assert(resources[group.character], label .. " sprite characters are loaded")
  local cells = assert(resources[group.cell], label .. " sprite cells are loaded")
  local animation = assert(resources[group.animation], label .. " sprite animation is loaded")
  assert(type(palette.colors) == "table", label .. " sprite palette is decoded")
  assert(type(characters.tiles) == "string", label .. " sprite characters are decoded")
  assert(type(cells.cells) == "table" and #cells.cells > 0, label .. " sprite cells are decoded")
  local sequences = assert(animation.anims, label .. " sprite animation carries decoded sequences")
  local frames = {}
  for _, sourceFrame in ipairs(assert(sequences[1].frames, label .. " sprite animation has frames")) do
    local cell = assert(cells.cells[sourceFrame.cell + 1], label .. " animation frame selects a decoded cell")
    frames[#frames + 1] = {
      image = Overlay114Sprites.renderCell(characters, palette, cell, 0),
      affine = {
        translateX = sourceFrame.translateX,
        translateY = sourceFrame.translateY,
        scaleX = sourceFrame.scaleX,
        scaleY = sourceFrame.scaleY,
        rotation = sourceFrame.rotation,
      },
      duration = sourceFrame.duration,
    }
  end
  assert(#frames > 0, label .. " sprite animation has a drawable frame")
  return frames
end

---@param route table<string, unknown> source-normalized route
---@param resources table<string, unknown> decoded route resources
---@param context table<string, unknown>? launch context carrying expanded message text
---@return table<string, unknown>
function Overlay117Effect.new(route, resources, context)
  assert(type(route) == "table" and type(resources) == "table", "overlay 117 requires its selected route and resources")
  assert(
    route.role == "trainer-transition" and route.task == nil,
    "overlay 117 family accepts trainer routes without an intro task"
  )
  local groups = assert(route.assetGroups, "overlay 117 route selects its resource groups")
  if groups.record ~= nil then
    local backgroundGroup = assert(groups.background, "rocket trainer selects its background screens")
    local screens = assert(backgroundGroup.maps, "rocket background screens are declared")
    assert(#screens == 3, "rocket background carries its scroll, banner, and slide screens")
    local backgroundImages = {}
    for index, mapKey in ipairs(screens) do
      backgroundImages[index] = rasterizeBackground(backgroundGroup, resources, mapKey)
    end
    local messageRoute = assert(route.messages and route.messages[1], "rocket trainer routes print a name message")
    local text = assert(
      context and context.messageText and context.messageText[messageRoute],
      "rocket trainer receives its expanded name text"
    )
    local namePalette = loaded(
      assert(groups.nameWindow and groups.nameWindow.palette, "rocket trainer loads the name window palette"),
      resources
    ).colors
    local foreground = assert(namePalette[2], "name window palette carries text colour 1")
    local shadow = assert(namePalette[3], "name window palette carries text colour 2")
    local frames = renderFrames(groups.record, resources, "rocket trainer")
    local sprites = {
      {
        image = frames[1].image,
        affine = frames[1].affine,
        frames = frames,
        frameIndex = 1,
        frameTicks = 0,
        duration = frames[1].duration,
        position = { x = WORKER_SPRITE_START_X * FX32, y = WORKER_SPRITE_CENTER_Y * FX32 },
        visible = false,
      },
    }
    return setmetatable({
      _route = route,
      _resources = resources,
      _context = context,
      _shape = "worker",
      _sourcePhase = 0,
      _sprites = sprites,
      _uploadedImages = nil,
      _imageHandles = nil,
      _backgroundGroup = backgroundGroup,
      _backgroundScreens = screens,
      _backgroundImages = backgroundImages,
      _backgroundHandles = nil,
      _backgroundIndex = 1,
      _backgroundVisible = false,
      _backgroundScrollX = 0,
      _window = {
        x = WORKER_WINDOW_X,
        y = WORKER_WINDOW_Y,
        width = 16,
        height = 2,
        scrollX = 0,
        visible = false,
        messageRoute = messageRoute,
        text = text,
        palette = {
          foreground = { r = foreground.r, g = foreground.g, b = foreground.b },
          shadow = { r = shadow.r, g = shadow.g, b = shadow.b },
          background = { r = 0, g = 0, b = 0, a = 0 },
        },
      },
      _windowOpen = nil,
      _windowOpenHeight = 0,
      _slideOut = nil,
      _spriteX = WORKER_SPRITE_START_X * FX32,
      _timer = 0,
      _blendTimer = 0,
      _blendAlpha = WORKER_BLEND_INIT,
      _brightness = nil,
      _screenBrightness = nil,
      _flash = nil,
      _fade = nil,
      _planesEnabled = false,
      _disposed = false,
      _started = false,
    }, Overlay117Effect)
  end
  local spriteGroup = assert(groups.sprite, "overlay 117 intro route selects its sprite set")
  local frames = renderFrames(spriteGroup, resources, "rocket intro")
  local first = frames[1]
  local sprites = {}
  for index = 1, INTRO_SPRITE_COUNT do
    sprites[index] = {
      image = first.image,
      affine = first.affine,
      frames = frames,
      frameIndex = 1,
      frameTicks = 0,
      duration = first.duration,
      position = { x = 0, y = 0 },
      visible = false,
    }
  end
  return setmetatable({
    _route = route,
    _resources = resources,
    _context = context,
    _shape = "intro",
    _sourcePhase = 0,
    _sprites = sprites,
    _flight = {},
    _next = 0,
    _timer = 0,
    _uploadedImages = nil,
    _imageHandles = nil,
    _flash = nil,
    _screenBrightness = nil,
    _fade = nil,
    _planesEnabled = false,
    _disposed = false,
    _started = false,
  }, Overlay117Effect)
end

---@param graphics table<string, function> host graphics namespace
function Overlay117Effect:prepareGraphics(graphics)
  assert(not self._disposed and not self._started, "overlay 117 uploads sprite images before start")
  assert(self._uploadedImages == nil, "overlay 117 sprite images upload exactly once")
  local records = {}
  for _, sprite in ipairs(self._sprites) do
    for _, frame in ipairs(sprite.frames) do
      records[#records + 1] = frame.image
    end
  end
  if self._backgroundImages ~= nil then
    for _, image in ipairs(self._backgroundImages) do
      records[#records + 1] = image
    end
  end
  local uploaded, handles = Overlay114Sprites.uploadImages(graphics, records)
  self._uploadedImages = uploaded
  self._imageHandles = handles
  for _, sprite in ipairs(self._sprites) do
    sprite.imageHandle = uploaded[sprite.image]
  end
  if self._backgroundImages ~= nil then
    self._backgroundHandles = {}
    for index, image in ipairs(self._backgroundImages) do
      self._backgroundHandles[index] = uploaded[image]
    end
  end
end

function Overlay117Effect:start()
  assert(not self._started, "overlay 117 source task starts exactly once")
  self._started = true
end

---@return boolean complete when the native task has released its resources
function Overlay117Effect:stepSourceTick()
  assert(not self._disposed, "disposed overlay 117 task cannot advance")
  assert(self._started, "overlay 117 source task advances after start")
  if self._shape == "intro" then
    local done = self:_stepIntro()
    if not done then
      animateSprites(self._sprites, self._uploadedImages)
      self:_applyFlight()
    end
    return done
  end
  local done = self:_stepWorker()
  if not done then
    animateSprites(self._sprites, self._uploadedImages)
  end
  return done
end

-- Advances every launched grunt sprite along its flight path; a sprite
-- whose horizontal path finishes hides where it landed.
function Overlay117Effect:_applyFlight()
  for index = 1, INTRO_SPRITE_COUNT do
    local flight = self._flight[index]
    if flight ~= nil then
      local sprite = self._sprites[index]
      local _, done = stepQuadratic(flight.x)
      stepQuadratic(flight.y)
      stepQuadratic(flight.scale)
      stepLinear(flight.rotation)
      sprite.position = { x = flight.x.value, y = flight.y.value }
      sprite.affine.scaleX = flight.scale.value / FX32
      sprite.affine.scaleY = flight.scale.value / FX32
      local rotationUnits = ((flight.rotation.value % 65536) + 65536) % 65536
      sprite.affine.rotation = rotationUnits / 65536 * 360
      if done then
        self._flight[index] = nil
        sprite.visible = false
      end
    end
  end
end

---@return boolean complete
function Overlay117Effect:_stepIntro()
  local phase = self._sourcePhase
  if phase == 0 then
    self._planesEnabled = true
    self._sourcePhase = 1
  elseif phase == 1 then
    self._flash = newFlash(-16, 2)
    self._sourcePhase = 2
  elseif phase == 2 then
    local done, value = stepFlash(assert(self._flash))
    self._screenBrightness = value
    if done then
      self._flash = nil
      self._screenBrightness = nil
      self._next = 1
      self._timer = INTRO_MOTIONS[1].delay
      self._sourcePhase = 3
    end
  elseif phase == 3 then
    self._timer = self._timer - 1
    if self._timer < 0 then
      local motion = INTRO_MOTIONS[self._next]
      self._flight[self._next] = {
        x = newQuadratic(motion.startX * FX32, motion.endX * FX32, motion.velocityX * FX32, 8),
        y = newQuadratic(motion.startY * FX32, motion.endY * FX32, motion.velocityY * FX32, 8),
        scale = newQuadratic(2 * FX32, 41, -0x666, 8),
        rotation = newLinear(0, motion.rotation, 8),
      }
      local sprite = self._sprites[self._next]
      sprite.visible = true
      sprite.position = { x = motion.startX * FX32, y = motion.startY * FX32 }
      sprite.affine = {
        translateX = 0,
        translateY = 0,
        scaleX = 2,
        scaleY = 2,
        rotation = 0,
      }
      self._next = self._next + 1
      if self._next > INTRO_SPRITE_COUNT then
        self._sourcePhase = 4
      else
        self._timer = INTRO_MOTIONS[self._next].delay
      end
    end
  elseif phase == 4 then
    local settled = true
    for index = 1, INTRO_SPRITE_COUNT do
      if self._flight[index] ~= nil then
        settled = false
      end
    end
    if settled then
      self._fade = { args = INTRO_FADE_ARGS, frame = 0 }
      self._sourcePhase = 5
    end
  elseif phase == 5 then
    local fade = assert(self._fade)
    fade.frame = fade.frame + 1
    if fade.frame >= fade.args[1] then
      self._sourcePhase = 6
    end
  elseif phase == 6 then
    self._sourcePhase = 7
  elseif phase == 7 then
    self:dispose()
    return true
  else
    error("overlay 117 intro task entered an unknown phase")
  end
  return false
end

-- One slide-in tick: the blend timer ramps while the portrait eases
-- toward the center, and the name window starts following it.
function Overlay117Effect:_stepSlideIn()
  local blendDone = false
  if self._blendTimer <= WORKER_BLEND_MAX then
    self._blendTimer = self._blendTimer + WORKER_BLEND_STEP
    if self._blendTimer > WORKER_BLEND_MAX then
      self._blendTimer = WORKER_BLEND_MAX
      blendDone = true
    end
  end
  self._blendAlpha = self._blendTimer
  self._spriteX = self._spriteX + math.modf((WORKER_SPRITE_CENTER_X * FX32 - self._spriteX) * 2 / 3)
  local sprite = self._sprites[1]
  sprite.position = { x = self._spriteX, y = WORKER_SPRITE_CENTER_Y * FX32 }
  if math.floor(self._spriteX / FX32) <= WORKER_SPRITE_CENTER_X + 2 then
    self._spriteX = WORKER_SPRITE_CENTER_X * FX32
    sprite.position.x = self._spriteX
    if blendDone then
      self._brightness = { args = WORKER_BRIGHTNESS_ARGS, frame = 0, sentinel = WORKER_BRIGHTNESS_SENTINEL }
      self._screenBrightness = 16
      self._sourcePhase = 8
    end
  end
  if self._blendTimer > WORKER_BLEND_STEP then
    self._window.visible = true
  end
  self._window.scrollX = -(math.floor(self._spriteX / FX32) + 8)
end

---@return boolean complete
function Overlay117Effect:_stepWorker()
  if self._flash ~= nil then
    local done, value = stepFlash(self._flash)
    if done then
      self._flash = nil
      self._screenBrightness = nil
    else
      self._screenBrightness = value
    end
  end
  local phase = self._sourcePhase
  if phase == 0 then
    self._planesEnabled = true
    self._flash = newFlash(16, 1)
    self._sourcePhase = 1
  elseif phase == 1 then
    self._backgroundVisible = true
    self._backgroundIndex = 1
    self._timer = WORKER_SCROLL_TICKS
    self._sourcePhase = 2
    self._backgroundScrollX = self._backgroundScrollX + WORKER_SCROLL_STEP
    self._timer = self._timer - 1
    if self._timer <= 0 then
      self._sourcePhase = 3
    end
  elseif phase == 2 then
    self._backgroundScrollX = self._backgroundScrollX + WORKER_SCROLL_STEP
    self._timer = self._timer - 1
    if self._timer <= 0 then
      self._sourcePhase = 3
    end
  elseif phase == 3 then
    self._backgroundIndex = 2
    self._windowOpen = newQuadratic(0, 96 * FX32, 4 * FX32, 4)
    self._sourcePhase = 4
    self._backgroundScrollX = self._backgroundScrollX + WORKER_SCROLL_STEP
    local _, done = stepQuadratic(assert(self._windowOpen))
    self._windowOpenHeight = math.floor(self._windowOpen.value / FX32)
    if done then
      self._backgroundScrollX = 0
      self._timer = WORKER_OPEN_WAIT
      self._sourcePhase = 5
    end
  elseif phase == 4 then
    self._backgroundScrollX = self._backgroundScrollX + WORKER_SCROLL_STEP
    local _, done = stepQuadratic(assert(self._windowOpen))
    self._windowOpenHeight = math.floor(self._windowOpen.value / FX32)
    if done then
      self._backgroundScrollX = 0
      self._timer = WORKER_OPEN_WAIT
      self._sourcePhase = 5
    end
  elseif phase == 5 then
    self._timer = self._timer - 1
    if self._timer <= 0 then
      self._sourcePhase = 6
    end
  elseif phase == 6 then
    self._backgroundIndex = 3
    self._backgroundScrollX = 0
    self._blendTimer = 0
    self._sprites[1].visible = true
    self._sourcePhase = 7
    self:_stepSlideIn()
  elseif phase == 7 then
    self:_stepSlideIn()
  elseif phase == 8 then
    local brightness = assert(self._brightness)
    brightness.frame = brightness.frame + 1
    self._screenBrightness = math.max(16 - 2 * brightness.frame, 0)
    if brightness.frame >= brightness.args[1] then
      self._screenBrightness = nil
      self._timer = 16
      self._sourcePhase = 9
    end
  elseif phase == 9 then
    self._timer = self._timer - 1
    if self._timer <= 0 then
      self._slideOut = newQuadratic(self._spriteX, WORKER_SPRITE_EXIT_X * FX32, 2 * FX32, 8)
      self._sourcePhase = 10
    end
  elseif phase == 10 then
    local _, done = stepQuadratic(assert(self._slideOut))
    self._spriteX = self._slideOut.value
    self._sprites[1].position = { x = self._spriteX, y = WORKER_SPRITE_CENTER_Y * FX32 }
    local windowX = -(math.floor(self._spriteX / FX32) + 8)
    if windowX < 0 then
      self._window.scrollX = windowX
      self._window.visible = true
    else
      self._window.visible = false
    end
    if done then
      self._fade = { args = WORKER_FINAL_FADE_ARGS, frame = 0 }
      self._sourcePhase = 11
    end
  elseif phase == 11 then
    local fade = assert(self._fade)
    fade.frame = fade.frame + 1
    if fade.frame >= fade.args[1] then
      self._sourcePhase = 12
    end
  elseif phase == 12 then
    self:dispose()
    return true
  else
    error("overlay 117 worker task entered an unknown phase")
  end
  return false
end

---@return table<string, unknown> current source task outputs for the native compositor
function Overlay117Effect:frame()
  assert(not self._disposed, "disposed overlay 117 task has no frame")
  local output = {
    sourcePhase = self._sourcePhase,
    routeKey = self._route.key,
    shape = self._shape,
    sprites = self._sprites,
    planesEnabled = self._planesEnabled,
    screenBrightness = self._screenBrightness,
    requiresCurrentFieldLayers = true,
    ownsResources = not self._disposed and self._resources ~= nil,
  }
  if self._shape == "intro" then
    output.family = "rocket-intro"
    output.paletteFade = self._fade
  else
    output.family = "rocket-trainer"
    local index = self._backgroundIndex
    output.background = {
      group = self._backgroundGroup,
      screen = self._backgroundScreens[index],
      visible = self._backgroundVisible,
      image = self._backgroundImages[index],
      imageHandle = self._backgroundHandles and self._backgroundHandles[index] or nil,
      scrollX = self._backgroundScrollX,
    }
    output.window = self._window
    output.windowOpenHeight = self._windowOpenHeight
    output.blendAlpha = self._blendAlpha
    output.brightness = self._brightness
    output.paletteFade = self._fade
  end
  return output
end

function Overlay117Effect:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self._sprites = {}
  self._resources = nil
  self._backgroundImages = nil
  self._backgroundHandles = nil
  self._window = nil
  self._windowOpen = nil
  self._slideOut = nil
  self._brightness = nil
  self._fade = nil
  self._flash = nil
  if self._imageHandles ~= nil then
    for _, image in ipairs(self._imageHandles) do
      image:release()
    end
  end
  self._uploadedImages = nil
  self._imageHandles = nil
end

return Overlay117Effect
