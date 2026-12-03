-- Recreates the six trainer encounter effects of overlay 119
-- (pokeheartgold/src/field/encounter_effect_trainer.c, effects 6..11) with
-- the helpers they drive: the screen flash and interpolators
-- (src/field/encounter_effect.c), the stripe and split window wipes
-- (encounter_effect_wipe.c), the rectangle trails and falling-block wipe
-- (encounter_effect_util.c), the HBlank BG0 wave (encounter_effect_particles.c,
-- encounter_effect_wave_direction.c, scanline_effect.c) and the rectangle
-- and circle palette fades (screen_fade.c, screen_wipe_effects.c).
--
-- One stepSourceTick is one retail frame in main-loop order: the main task
-- queue (HBlank wave task, effect task, flash task), the VBlank (queued
-- window registers, scanline double-buffer swap), the palette-fade update,
-- then the VWait tasks (wipe windows, master brightness). frame() reports
-- what that frame displays. Hardware windows whose right edge is pixel 255
-- open to the native edge so a wide viewport is never cut by a one-pixel
-- column.

local FxMath = require("libs.hgss.src.presentation.PresentationFxMath")
local Overlay114Sprites = require("libs.hgss.src.transition.battle.Overlay114Sprites")

---@class Overlay119Effect.Interp
---@field value integer
---@field start integer
---@field delta integer
---@field duration integer
---@field frame integer

---@class Overlay119Effect.Sprite
---@field oam integer creation order
---@field seq integer animation sequence whose first frame shows
---@field x integer fx32
---@field y integer fx32
---@field scaleX integer fx32
---@field scaleY integer fx32
---@field rotation integer u16 OAM angle
---@field priority integer draw priority
---@field visible boolean
---@field xlu boolean translucent OAM mode

---@class Overlay119Effect.Trail
---@field x Overlay119Effect.Interp
---@field y Overlay119Effect.Interp
---@field width integer
---@field height integer

---@class Overlay119Effect.BlockWipe
---@field started integer
---@field finished integer
---@field timer integer
---@field rects { x: integer, y: Overlay119Effect.Interp, drawn: { top: integer, left: integer }? }[]

local Overlay119Effect = {}
Overlay119Effect.__index = Overlay119Effect

local FX_ONE = 4096
local LINES = 192
local WIDTH = 256

local TERRAIN_BY_ROLE = {
  ["plain-trainer-fallback"] = "plain",
  ["water-trainer-fallback"] = "water",
  ["cave-trainer-fallback"] = "cave",
}

-- EncounterEffect_GetDefaultEffect: terrain picks the pair, night and late
-- night pick its second member.
local EFFECT_BY_CONTEXT = {
  plain = { day = "spin-apart", late = "spin-zoom" },
  water = { day = "ball-drop", late = "fade-spin" },
  cave = { day = "ball-fall", late = "rising-ball" },
}

-- gBlockWipeColumnOrder (asm/encounter_effect_data.s).
local BLOCK_COLUMN_ORDER = { 0, 2, 5, 7, 1, 6, 3, 4 }

local truncDiv = FxMath.truncDiv
local fxDiv = FxMath.fxDiv

---@param value integer fx32 value
---@return integer whole pixels (arithmetic shift)
local function pixels(value)
  return math.floor(value / FX_ONE)
end

---@param x2 integer hardware window right edge
---@return integer exclusive native right edge
local function windowRight(x2)
  return x2 >= 255 and WIDTH or x2
end

-- An HBlank handler configures the next line; line 0 follows VCOUNT 262.
---@param line integer displayed scanline
---@return integer the VCOUNT whose handler configured the line
local function hblankLine(line)
  return line == 0 and 262 or line - 1
end

-- EncounterEffectInterp_Init / _InitFx.
local function interpInit(start, finish, duration)
  return { value = start, start = start, delta = finish - start, duration = duration, frame = 0 }
end

local function advance(interp)
  if interp.frame + 1 <= interp.duration then
    interp.frame = interp.frame + 1
    return false
  end
  interp.frame = interp.duration
  return true
end

-- EncounterEffectInterp_Update: truncating integer division.
local function interpUpdate(interp)
  interp.value = truncDiv(interp.delta * interp.frame, interp.duration) + interp.start
  return advance(interp)
end

-- EncounterEffectInterp_UpdateFx: the same lerp through FX_Div's rounding.
local function interpUpdateFx(interp)
  interp.value = fxDiv(interp.delta * interp.frame, interp.duration * FX_ONE) + interp.start
  return advance(interp)
end

-- EncounterEffectQuadInterp_Init: start velocity plus the constant
-- acceleration that lands on the end value after the duration.
local function quadInit(start, finish, velocity, duration)
  local remaining = finish - start - velocity * duration
  return {
    value = start,
    start = start,
    velocity = velocity,
    acceleration = fxDiv(remaining * 2, duration * duration * FX_ONE),
    duration = duration,
    frame = 0,
  }
end

local function quadUpdate(interp)
  local frame = interp.frame
  local quad = interp.acceleration * frame * frame
  interp.value = interp.velocity * frame + fxDiv(quad, 2 * FX_ONE) + interp.start
  return advance(interp)
end

---@param route table<string, unknown> source-normalized route
---@param resources table<string, unknown> decoded route resources
---@param context table<string, unknown> immutable semantic launch context
---@param services { camera: table<string, function> } field transition services
---@return table<string, unknown>
function Overlay119Effect.new(route, resources, context, services)
  assert(type(route) == "table" and type(resources) == "table", "overlay 119 requires its selected route and resources")
  assert(type(context) == "table", "overlay 119 reads its launch terrain and time")
  local terrain = TERRAIN_BY_ROLE[route.role]
  assert(terrain ~= nil, "overlay 119 family accepts its three semantic fallback roles")
  assert(context.terrain == terrain, "selected route and captured terrain agree")
  local kind = EFFECT_BY_CONTEXT[terrain][context.timeOfDay]
  assert(kind ~= nil, "trainer transition routes carry their source time of day")
  local camera = assert(services and services.camera, "overlay 119 zooms the live field camera")
  assert(
    camera.captureTransitionState and camera.setDistanceTiles and camera.restoreTransitionState,
    "overlay 119 camera service exposes its transition distance"
  )
  local group = assert(route.assetGroups and route.assetGroups.sprite, "overlay 119 route selects its sprite resources")
  local palette = assert(resources[group.palette], "selected sprite palette is loaded")
  local characters = assert(resources[group.character], "selected sprite characters are loaded")
  local cells = assert(resources[group.cell], "selected sprite cells are loaded")
  local animation = assert(resources[group.animation], "selected sprite animation is loaded")
  local sequences = assert(animation.anims, "overlay 119 sprite animation carries decoded sequences")
  -- Sprites never enable animation (animActive stays 0), so each sequence
  -- shows its first frame.
  local poses = {}
  for index, sequence in ipairs(sequences) do
    local first = assert(sequence.frames and sequence.frames[1], "overlay 119 animation sequence has a frame")
    local cell = assert(cells.cells[first.cell + 1], "overlay 119 animation frame selects a decoded cell")
    poses[index - 1] = {
      image = Overlay114Sprites.renderCell(characters, palette, cell, 0),
      translateX = first.translateX,
      translateY = first.translateY,
      scaleX = first.scaleX,
      scaleY = first.scaleY,
      rotation = first.rotation,
    }
  end
  assert(poses[0] ~= nil, "overlay 119 sprite animation has a drawable sequence")
  if kind == "spin-zoom" then
    assert(poses[1] ~= nil and poses[2] ~= nil, "the spin-zoom wipe shows sequences 1 and 2")
  end
  return setmetatable({
    _route = route,
    _kind = kind,
    _poses = poses,
    _camera = camera,
    _cameraBase = nil,
    _cameraDistance = nil,
    _uploaded = nil,
    _handles = nil,
    _state = 0,
    _work = {},
    _sprites = {},
    _flash = nil,
    _fadeDone = false,
    _wipeDone = false,
    _brightness = 0,
    _wave = nil,
    _waveActive = false,
    _blend = nil,
    _stripe = nil,
    _split = nil,
    _cover = nil,
    _paletteFade = nil,
    _fadeWindow = nil,
    _fadeWindowQueue = nil,
    _rows = nil,
    _gatesFieldOnly = false,
    _offsets = nil,
    _started = false,
    _finished = false,
    _disposed = false,
  }, Overlay119Effect)
end

---@param graphics table<string, function> host graphics namespace
function Overlay119Effect:prepareGraphics(graphics)
  assert(not self._disposed and not self._started, "overlay 119 uploads sprite images before start")
  assert(self._uploaded == nil, "overlay 119 sprite images upload exactly once")
  local records = {}
  for seq = 0, #self._poses do
    records[#records + 1] = self._poses[seq].image
  end
  self._uploaded, self._handles = Overlay114Sprites.uploadImages(graphics, records)
end

function Overlay119Effect:start()
  assert(not self._started, "overlay 119 source task starts exactly once")
  assert(self._uploaded ~= nil, "overlay 119 uploads its sprites before it starts")
  self._started = true
  self._cameraBase = self._camera:captureTransitionState()
end

---@param count integer sprites the effect creates
---@param x integer fx32
---@param y integer fx32
function Overlay119Effect:_createSprites(count, x, y)
  for index = 1, count do
    self._sprites[index] = {
      oam = index,
      seq = 0,
      x = x,
      y = y,
      scaleX = FX_ONE,
      scaleY = FX_ONE,
      rotation = 0,
      priority = 0,
      visible = false,
      xlu = false,
    }
  end
end

---@param brightness integer flash target of the main screen
function Overlay119Effect:_startFlash(brightness)
  self._fadeDone = false
  self._flash = { state = 0, flashes = 0, count = 2, brightness = brightness, interp = nil }
end

-- Task_EncounterEffectFlash: inserted after the effect task, it runs in the
-- same frame; its brightness applies on the VWait queue.
function Overlay119Effect:_stepFlash()
  local flash = self._flash
  if flash == nil then
    return
  end
  if flash.state == 0 then
    flash.state = 1
  elseif flash.state == 1 then
    flash.interp = interpInit(0, flash.brightness, 3)
    flash.state = 2
  elseif flash.state == 2 then
    local done = interpUpdate(flash.interp)
    self._brightness = flash.interp.value
    if done then
      flash.state = 3
    end
  elseif flash.state == 3 then
    flash.interp = interpInit(flash.brightness, 0, 3)
    flash.state = 4
  elseif flash.state == 4 then
    local done = interpUpdate(flash.interp)
    self._brightness = flash.interp.value
    if done then
      flash.flashes = flash.flashes + 1
      flash.state = flash.flashes == flash.count and 5 or 1
    end
  else
    self._fadeDone = true
    self._flash = nil
  end
end

-- Camera_GetDistance, then a quadratic approach applied by Camera_SetDistance
-- (fx32 world units; one tile is 16 units).
---@param deltaFx integer
---@param velocity integer
---@param duration integer
function Overlay119Effect:_startCameraZoom(deltaFx, velocity, duration)
  local distance = math.floor(self._cameraBase.distanceTiles * 65536 + 0.5)
  self._cameraDistance = quadInit(distance, distance + deltaFx, velocity, duration)
end

function Overlay119Effect:_updateCameraZoom()
  local interp = assert(self._cameraDistance, "the camera zoom is initialized before it updates")
  quadUpdate(interp)
  self._camera:setDistanceTiles(interp.value / 65536)
end

-- EncounterEffectHBlankWave_Init: the VBlank DMA task starts with the
-- double buffer; the wave task only once the wave starts.
function Overlay119Effect:_initWave()
  local buffers = { {}, {} }
  for line = 0, LINES - 1 do
    buffers[1][line] = 0
    buffers[2][line] = 0
  end
  self._wave = {
    buffers = buffers,
    current = 1,
    frames = 0,
    task = false,
    phase = 0,
    displayed = nil,
    lastLine = 0,
  }
end

-- ScanlineEffect_StartWave(0, 191, 682, FX32_CONST(12), 800) on BG0HOFS.
function Overlay119Effect:_startWave()
  local wave = assert(self._wave)
  local table_ = {}
  local angle = 0
  for index = 0, LINES - 1 do
    table_[index] = math.floor(FxMath.fxMul(FxMath.sinIdx(angle), 12 * FX_ONE) / FX_ONE)
    angle = (angle + 682) % 65536
  end
  wave.table = table_
  wave.phase = 0
  wave.speed = 800
  -- The scanline task exists at once, so VBlank swaps and DMA start this
  -- frame; queued ahead of the running effect task, it first runs next frame.
  wave.task = true
  for line = 0, LINES - 1 do
    wave.buffers[1][line] = 0
    wave.buffers[2][line] = 0
  end
  self._waveActive = true
end

-- ScanlineEffect_WaveTask: adds the moving sine to the buffer being written.
function Overlay119Effect:_runWaveTask()
  local wave = self._wave
  if wave == nil or not wave.task then
    return
  end
  local buffer = wave.buffers[wave.current]
  local position = math.floor(wave.phase / 100)
  for line = 0, LINES - 1 do
    buffer[line] = FxMath.s16(buffer[line] + wave.table[position])
    position = (position + 1) % LINES
  end
  wave.phase = wave.phase + wave.speed
  if wave.phase >= LINES * 100 then
    wave.phase = wave.phase % (LINES * 100)
  elseif wave.phase < 0 then
    wave.phase = wave.phase + LINES * 100
  end
end

-- EncounterEffectHBlankWave_AlternateDirection(2).
function Overlay119Effect:_alternateWave()
  local wave = assert(self._wave)
  local buffer = wave.buffers[wave.current]
  for line = 0, LINES - 1 do
    if math.floor(line / 2) % 2 == 1 then
      buffer[line] = FxMath.s16(-buffer[line])
    end
  end
end

-- Task_EncounterEffectHBlankWave: every second VBlank swaps (and clears) the
-- written buffer; the HBlank DMA always shows the other one.
function Overlay119Effect:_waveVBlank()
  local wave = self._wave
  if wave == nil then
    return
  end
  if wave.frames >= 2 then
    if wave.task then
      wave.current = 3 - wave.current
      local buffer = wave.buffers[wave.current]
      for line = 0, LINES - 1 do
        buffer[line] = 0
      end
    end
    wave.frames = 0
  end
  if wave.task then
    wave.lastLine = wave.displayed and wave.displayed[LINES - 1] or 0
    local shown = {}
    local source = wave.buffers[3 - wave.current]
    for line = 0, LINES - 1 do
      shown[line] = source[line]
    end
    wave.displayed = shown
  end
  wave.frames = wave.frames + 1
end

---@return integer[]? per-line BG0 horizontal offsets the HBlank DMA shows
function Overlay119Effect:_waveOffsets()
  local wave = self._wave
  if wave == nil or wave.displayed == nil then
    return nil
  end
  local offsets = {}
  -- The DMA at the HBlank of line L feeds line L + 1; line 0 keeps the
  -- previous frame's last value.
  offsets[1] = wave.lastLine
  for line = 1, LINES - 1 do
    offsets[line + 1] = wave.displayed[line - 1]
  end
  return offsets
end

-- StripeWipe_Start; the window registers and HBlank task begin on VWait.
function Overlay119Effect:_startStripeWipe(stripeHeight, duration, start, finish, velocity)
  self._wipeDone = false
  self._stripe = {
    height = stripeHeight,
    offset = quadInit(start, finish, velocity, duration),
    state = "begin",
  }
end

-- SplitWipe_Start.
function Overlay119Effect:_startSplitWipe(duration, velocityX, velocityY)
  self._wipeDone = false
  self._split = {
    x = quadInit(0, 255 * FX_ONE, velocityX, duration),
    y = quadInit(0, 96 * FX_ONE, velocityY, duration),
    state = "begin",
  }
end

-- The VWait update tasks of both window wipes.
function Overlay119Effect:_stepWipeTasks()
  local stripe = self._stripe
  if stripe ~= nil then
    if stripe.state == "begin" or stripe.state == "run" then
      stripe.state = "run"
      if quadUpdate(stripe.offset) then
        stripe.state = "end"
      end
    elseif stripe.state == "end" then
      stripe.state = "closed"
      self._wipeDone = true
    end
  end
  local split = self._split
  if split ~= nil then
    if split.state == "begin" or split.state == "run" then
      split.state = "run"
      quadUpdate(split.y)
      if quadUpdate(split.x) then
        split.state = "end"
      end
    elseif split.state == "end" then
      split.state = "closed"
      self._wipeDone = true
    end
  end
end

-- BeginNormalPaletteFade(FADE_MAIN_ONLY, type, 0, RGB_BLACK, 8, 1): the
-- first fade call runs at once and begins the window wipe.
---@param kind "rect"|"circle" fade type 24 (centre rectangle) or 18 (closing circle)
function Overlay119Effect:_beginPaletteFade(kind)
  local fade = { kind = kind, state = "run", stepsLeft = 8, active = true }
  if kind == "rect" then
    -- sFadeFunc24Rect: window 0 grows from the centre to the screen and
    -- shows nothing inside.
    local start = { 128, 96, 128, 96 }
    local finish = { 0, 0, 255, 192 }
    fade.rect, fade.delta, fade.finish = {}, {}, finish
    for index = 1, 4 do
      fade.rect[index] = start[index] * 128
      fade.delta[index] = truncDiv((finish[index] - start[index]) * 128, 8)
    end
    self:_queueFadeWindow({ kind = "rect", rect = start })
  else
    -- sFadeFunc18Circle: window 0 shows everything inside a circle of
    -- radius 512 -> 0 centred below the screen at (128, 288).
    fade.radius = 512 * 128
    fade.radiusStep = truncDiv((0 - 512) * 128, 8)
    fade.commitRadius = fade.radius
    self:_queueFadeWindow({ kind = "circle" })
  end
  self._paletteFade = fade
end

---@param window table<string, unknown> queued window-register state
function Overlay119Effect:_queueFadeWindow(window)
  self._fadeWindowQueue = window
end

-- HandleFadeUpdateFrame for the one main-screen fade.
function Overlay119Effect:_updatePaletteFade()
  local fade = self._paletteFade
  if fade == nil or not fade.active then
    return
  end
  if fade.state == "run" then
    local stepsLeft = fade.stepsLeft - 1
    if stepsLeft > 0 then
      fade.stepsLeft = stepsLeft
      if fade.kind == "rect" then
        local rect = {}
        for index = 1, 4 do
          fade.rect[index] = fade.rect[index] + fade.delta[index]
          rect[index] = truncDiv(fade.rect[index], 128)
        end
        self:_queueFadeWindow({ kind = "rect", rect = rect })
      else
        fade.radius = fade.radius + fade.radiusStep
        fade.commitRadius = fade.radius
      end
    else
      -- The final step closes on the end windows: nothing shows.
      self:_queueFadeWindow({ kind = "cover" })
      fade.state = "cleanup"
    end
  else
    fade.active = false
  end
end

---@return boolean IsPaletteFadeFinished
function Overlay119Effect:_paletteFadeFinished()
  return self._paletteFade ~= nil and not self._paletteFade.active
end

-- Window registers queued by the fade flush on the next VBlank.
function Overlay119Effect:_flushFadeWindow()
  if self._fadeWindowQueue ~= nil then
    self._fadeWindow = self._fadeWindowQueue
    self._fadeWindowQueue = nil
  end
end

---@param sprite Overlay119Effect.Sprite effect sprite state
---@param x integer fx32
---@param y integer fx32
local function setPosition(sprite, x, y)
  sprite.x = x
  sprite.y = y
end

function Overlay119Effect:_spinZoom()
  local work, sprites = self._work, self._sprites
  local state = self._state
  if state == 0 then
    self:_createSprites(2, 128 * FX_ONE, 96 * FX_ONE)
    for index = 1, 2 do
      sprites[index].priority = (index - 1) * 2
    end
    self._state = 1
  elseif state == 1 then
    self:_startFlash(-16)
    self._state = 2
  elseif state == 2 then
    if self._fadeDone then
      self._state = 3
    end
  elseif state == 3 then
    work.scale = quadInit(41, FX_ONE, 2, 10)
    for _, sprite in ipairs(sprites) do
      sprite.visible = true
      sprite.scaleX, sprite.scaleY = work.scale.value, work.scale.value
    end
    work.rotation = interpInit(0, 0xFFFF, 10)
    self._state = 4
  elseif state == 4 then
    local done = quadUpdate(work.scale)
    interpUpdate(work.rotation)
    for _, sprite in ipairs(sprites) do
      sprite.scaleX, sprite.scaleY = work.scale.value, work.scale.value
    end
    sprites[1].rotation = FxMath.u16(work.rotation.value)
    sprites[2].rotation = FxMath.u16(work.rotation.value - 0x100)
    if done then
      self._state = 5
    end
  elseif state == 5 then
    self:_startStripeWipe(96, 6, 0, 255 * FX_ONE, 10 * FX_ONE)
    sprites[1].seq = 1
    sprites[2].seq = 2
    work.movement = quadInit(0, 255 * FX_ONE, 10 * FX_ONE, 6)
    self:_startCameraZoom(-500 * FX_ONE, -10 * FX_ONE, 6)
    sprites[1].rotation = 0
    sprites[2].rotation = 0
    self._state = 6
  elseif state == 6 then
    quadUpdate(work.movement)
    setPosition(sprites[1], 128 * FX_ONE - work.movement.value, 96 * FX_ONE)
    setPosition(sprites[2], 128 * FX_ONE + work.movement.value, 96 * FX_ONE)
    self:_updateCameraZoom()
    if self._wipeDone then
      self._state = 7
    end
  else
    self:_finish(-16)
  end
end

function Overlay119Effect:_spinApart()
  local work, sprites = self._work, self._sprites
  local state = self._state
  if state == 0 then
    self:_createSprites(2, 128 * FX_ONE, 0)
    self._state = 1
  elseif state == 1 then
    self:_startFlash(16)
    self._state = 2
  elseif state == 2 then
    if self._fadeDone then
      self._state = 3
    end
  elseif state == 3 or state == 4 then
    local done = false
    if state == 3 then
      work.position = interpInit(-192 * FX_ONE, 192 * FX_ONE, 8)
      sprites[1].visible = true
      sprites[2].visible = true
    else
      done = interpUpdateFx(work.position)
    end
    setPosition(sprites[1], 128 * FX_ONE - work.position.value, 64 * FX_ONE)
    setPosition(sprites[2], 128 * FX_ONE + work.position.value, 128 * FX_ONE)
    if state == 3 then
      work.rotation = interpInit(0, 0x1FFFE, 8)
      self._state = 4
    else
      interpUpdate(work.rotation)
      sprites[1].rotation = FxMath.u16(work.rotation.value)
      sprites[2].rotation = FxMath.u16(-work.rotation.value)
      if done then
        self._state = 5
      end
    end
  elseif state == 5 then
    self:_startSplitWipe(8, FX_ONE, FX_ONE)
    self:_startCameraZoom(-500 * FX_ONE, -10 * FX_ONE, 8)
    self._state = 6
  elseif state == 6 then
    self:_updateCameraZoom()
    if self._wipeDone then
      self._state = 7
    end
  else
    self:_finish(-16)
  end
end

function Overlay119Effect:_fadeSpin()
  local work, sprites = self._work, self._sprites
  local state = self._state
  if state == 0 then
    self:_initWave()
    work.timer = 12
    self:_createSprites(2, 128 * FX_ONE, 96 * FX_ONE)
    for index = 1, 2 do
      sprites[index].priority = index - 1
    end
    self._state = 1
  elseif state == 1 then
    self:_startFlash(-16)
    self._state = 2
  elseif state == 2 then
    work.timer = work.timer - 1
    if work.timer == 0 then
      self:_startWave()
    end
    if self._fadeDone then
      self._state = 3
    end
  elseif state == 3 then
    work.blend = interpInit(0, 16, 8)
    self._blend = work.blend.value
    for _, sprite in ipairs(sprites) do
      sprite.visible = true
      sprite.xlu = true
    end
    work.rotation = interpInit(0, 0xFFFF, 8)
    self._state = 4
  elseif state == 4 then
    local done = interpUpdate(work.blend)
    self._blend = work.blend.value
    local angle = FxMath.u16(work.rotation.value)
    if not interpUpdate(work.rotation) then
      sprites[1].rotation = FxMath.u16(work.rotation.value)
      sprites[2].rotation = angle
    else
      sprites[1].rotation = 0
      sprites[2].rotation = 0
    end
    if done then
      self._blend = nil
      for _, sprite in ipairs(sprites) do
        sprite.xlu = false
      end
      self._state = 5
    end
  elseif state == 5 then
    work.scale = quadInit(FX_ONE, 41, 410, 8)
    for _, sprite in ipairs(sprites) do
      sprite.scaleX, sprite.scaleY = work.scale.value, work.scale.value
    end
    self:_startCameraZoom(-500 * FX_ONE, -10 * FX_ONE, 8)
    self:_beginPaletteFade("rect")
    self._state = 6
  elseif state == 6 then
    local done = quadUpdate(work.scale)
    for _, sprite in ipairs(sprites) do
      sprite.scaleX, sprite.scaleY = work.scale.value, work.scale.value
    end
    self:_updateCameraZoom()
    if done and self:_paletteFadeFinished() then
      self._state = 7
    end
  else
    -- Only the lower screen is set black; the closed fade window already
    -- shows nothing on the main screen.
    self:_finish(nil)
    return
  end
  if self._waveActive then
    self:_alternateWave()
  end
end

-- RectTrail_Start: a filled rectangle moved across the BG3 window without
-- clearing, so it leaves a black trail.
local function startTrail(x, startY, endY, duration, width, height)
  return {
    x = interpInit(x, x, duration),
    y = interpInit(startY, endY, duration),
    width = width,
    height = height,
  }
end

function Overlay119Effect:_fillCover(top, bottom, left, right)
  if right <= 0 or bottom <= 0 or left == right or top == bottom then
    return
  end
  local cover = self._cover
  cover[#cover + 1] = {
    top = math.max(top, 0),
    bottom = math.min(bottom, 256),
    left = math.max(left, 0),
    right = math.min(right, 256),
  }
end

---@param trail Overlay119Effect.Trail started rectangle trail
---@return boolean done
function Overlay119Effect:_updateTrail(trail)
  local done = interpUpdate(trail.x)
  interpUpdate(trail.y)
  local left = trail.x.value - math.floor(trail.width / 2)
  local top = trail.y.value - math.floor(trail.height / 2)
  self:_fillCover(top, top + trail.height, left, left + trail.width)
  return done
end

function Overlay119Effect:_ballDrop()
  local work, sprites = self._work, self._sprites
  local state = self._state
  if state == 0 then
    self:_initWave()
    work.timer = 14
    self:_createSprites(3, 0, 0)
    work.y, work.rotation, work.trails, work.active = {}, {}, {}, {}
    self._cover = {}
    self._state = 1
  elseif state == 1 then
    self:_startFlash(16)
    self._state = 2
  elseif state == 2 then
    work.timer = work.timer - 1
    if work.timer == 0 then
      self:_startWave()
    end
    if self._fadeDone then
      work.timer = 6
      self._state = 3
    end
  elseif state >= 3 and state <= 5 then
    work.timer = work.timer - 1
    if work.timer < 0 then
      local index = state - 2
      local x = ({ 43, 215, 129 })[index]
      if index == 1 then
        self:_startCameraZoom(-500 * FX_ONE, -10 * FX_ONE, 16)
      end
      work.y[index] = interpInit(231, -32, 6)
      work.rotation[index] = interpInit(0, index == 2 and -0xFFFF or 0xFFFF, 6)
      work.trails[index] = startTrail(x, 312, 0, 6, 86, 64)
      setPosition(sprites[index], x * FX_ONE, 231 * FX_ONE)
      sprites[index].visible = true
      work.active[index] = true
      self._state = state + 1
      work.timer = ({ 4, 2 })[index]
    end
  elseif state == 6 then
    self:_updateCameraZoom()
    if not work.active[1] and not work.active[2] and not work.active[3] then
      self._state = 7
    end
  else
    self:_finish(-16)
    return
  end
  if self._waveActive then
    self:_alternateWave()
  end
  for index = 1, 3 do
    if work.active[index] then
      if self:_updateTrail(work.trails[index]) then
        work.active[index] = false
      end
      interpUpdate(work.y[index])
      interpUpdate(work.rotation[index])
      sprites[index].rotation = FxMath.u16(work.rotation[index].value)
      sprites[index].y = work.y[index].value * FX_ONE
    end
  end
end

function Overlay119Effect:_risingBall()
  local work, sprites = self._work, self._sprites
  local state = self._state
  if state == 0 then
    self:_createSprites(1, 128 * FX_ONE, -32 * FX_ONE)
    self._state = 1
  elseif state == 1 then
    self:_startFlash(-16)
    self._state = 2
  elseif state == 2 then
    if self._fadeDone then
      self._state = 3
    end
  elseif state == 3 then
    work.y = quadInit(0, 256 * FX_ONE, 2 * FX_ONE, 12)
    sprites[1].visible = true
    work.scaleX = quadInit(410, 2 * FX_ONE, 0, 12)
    work.scaleY = quadInit(410, 2 * FX_ONE, 0, 12)
    sprites[1].scaleX, sprites[1].scaleY = work.scaleX.value, work.scaleY.value
    work.rotation = interpInit(0, 0xFFFF, 12)
    self._state = 4
  elseif state == 4 then
    local done = quadUpdate(work.y)
    local x = 2 * 262144
    setPosition(sprites[1], x, work.y.value - math.floor(x / 4))
    quadUpdate(work.scaleX)
    quadUpdate(work.scaleY)
    sprites[1].scaleX, sprites[1].scaleY = work.scaleX.value, work.scaleY.value
    interpUpdate(work.rotation)
    sprites[1].rotation = FxMath.u16(work.rotation.value)
    if done then
      sprites[1].visible = false
      self._state = 5
    end
  elseif state == 5 then
    self:_startCameraZoom(-1000 * FX_ONE, 10 * FX_ONE, 8)
    self:_beginPaletteFade("circle")
    self._state = 6
  elseif state == 6 then
    self:_updateCameraZoom()
    if self:_paletteFadeFinished() then
      self._state = 7
    end
  else
    self:_finish(nil)
  end
end

function Overlay119Effect:_ballFall()
  local work, sprites = self._work, self._sprites
  local state = self._state
  if state == 0 then
    -- EncounterEffect_CreateSprite(..., 0, -32, ...) takes raw fx32 values.
    self:_createSprites(3, 0, -32)
    work.y, work.rotation, work.active = {}, {}, {}
    self._cover = {}
    self._state = 1
  elseif state == 1 then
    self:_startFlash(16)
    self._state = 2
  elseif state == 2 then
    if self._fadeDone then
      self._state = 3
      work.timer = 0
    end
  elseif state >= 3 and state <= 5 then
    work.timer = work.timer - 1
    if work.timer <= 0 then
      local index = state - 2
      local x = ({ 128, 208, 48 })[index]
      work.y[index] = interpInit(-32, 224, 5)
      setPosition(sprites[index], x * FX_ONE, -32 * FX_ONE)
      sprites[index].visible = true
      work.rotation[index] = interpInit(0, index == 2 and -0xFFFF or 0xFFFF, 5)
      work.active[index] = true
      self._state = state + 1
      work.timer = ({ 1, 3 })[index]
    end
  elseif state == 6 then
    if not work.active[1] and not work.active[2] and not work.active[3] then
      for _, sprite in ipairs(sprites) do
        sprite.visible = false
      end
      self._state = 7
    end
  elseif state == 7 then
    -- BlockWipe_Start(duration 1, delay 1, fill 15).
    work.blocks = { started = 0, finished = 0, timer = 0, rects = {} }
    self:_startCameraZoom(-1000 * FX_ONE, 10 * FX_ONE, 64)
    self._state = 8
  elseif state == 8 then
    local done = self:_updateBlockWipe(work.blocks)
    self:_updateCameraZoom()
    if done then
      self._state = 9
    end
  else
    self:_finish(-16)
    return
  end
  for index = 1, 3 do
    if work.active[index] then
      local done = interpUpdate(work.y[index])
      interpUpdate(work.rotation[index])
      if done then
        work.active[index] = false
      end
      sprites[index].y = work.y[index].value * FX_ONE
      sprites[index].rotation = FxMath.u16(work.rotation[index].value)
    end
  end
end

-- BlockWipe_Update: 32x32 black blocks fall one per frame, bottom row
-- first, until they cover the BG3 window. Each MovingRect clears its last
-- position before drawing the next one.
---@param blocks Overlay119Effect.BlockWipe started block wipe
---@return boolean done
function Overlay119Effect:_updateBlockWipe(blocks)
  if blocks.started < 48 then
    blocks.timer = blocks.timer - 1
    if blocks.timer <= 0 then
      blocks.timer = 1
      local block = blocks.started
      local x = BLOCK_COLUMN_ORDER[block % 8 + 1] * 32 + 16
      local y = math.floor(block / 8) * 32
      blocks.rects[block + 1] = { x = x, y = interpInit(-16 - y, 176 - y, 1), drawn = nil }
      blocks.started = blocks.started + 1
    end
  end
  local result = false
  for index = blocks.finished + 1, blocks.started do
    local rect = blocks.rects[index]
    if rect.drawn ~= nil then
      rect.drawn = nil
    end
    result = interpUpdate(rect.y)
    rect.drawn = { top = rect.y.value - 16, left = rect.x - 16 }
    if result then
      blocks.finished = blocks.finished + 1
    end
  end
  local cover = {}
  self._cover = cover
  for index = 1, blocks.started do
    local drawn = blocks.rects[index].drawn
    if drawn ~= nil then
      self:_fillCover(drawn.top, drawn.top + 32, drawn.left, drawn.left + 32)
    end
  end
  return blocks.finished >= 48 and result
end

-- The END state: the both-screens black brightness (when the effect sets
-- it) and the task's release.
---@param brightness integer? main-screen master brightness, nil when unchanged
function Overlay119Effect:_finish(brightness)
  if brightness ~= nil then
    self._brightness = brightness
  end
  self._finished = true
end

local RUNNERS = {
  ["spin-apart"] = Overlay119Effect._spinApart,
  ["spin-zoom"] = Overlay119Effect._spinZoom,
  ["ball-drop"] = Overlay119Effect._ballDrop,
  ["fade-spin"] = Overlay119Effect._fadeSpin,
  ["ball-fall"] = Overlay119Effect._ballFall,
  ["rising-ball"] = Overlay119Effect._risingBall,
}

---@return boolean complete when the effect task has finished
function Overlay119Effect:stepSourceTick()
  assert(not self._disposed, "disposed overlay 119 task cannot advance")
  assert(self._started, "overlay 119 source task advances after start")
  assert(not self._finished, "a finished overlay 119 task cannot advance")
  self:_runWaveTask()
  RUNNERS[self._kind](self)
  if self._finished then
    self:dispose()
    return true
  end
  self:_stepFlash()
  self:_flushFadeWindow()
  self:_waveVBlank()
  self:_updatePaletteFade()
  self:_stepWipeTasks()
  self:_composeDisplay()
  return false
end

---@param spans integer[][] visible spans under construction
---@param left integer
---@param right integer
local function addSpan(spans, left, right)
  left = math.max(left, 0)
  right = math.min(right, WIDTH)
  if right > left then
    spans[#spans + 1] = { left, right }
  end
end

---@param covered { left: integer, right: integer }[] covered spans on one line
---@return integer[][] the line's uncovered spans
local function complement(covered)
  table.sort(covered, function(a, b)
    return a.left < b.left
  end)
  local spans = {}
  local left = 0
  for _, span in ipairs(covered) do
    if span.left > left then
      spans[#spans + 1] = { left, span.left }
    end
    left = math.max(left, span.right)
  end
  if left < WIDTH then
    spans[#spans + 1] = { left, WIDTH }
  end
  return spans
end

-- CircleWipe_GetScanlineSpan.
local function circleSpan(radius, centerX, centerY, y)
  local pixelRadius = truncDiv(radius, 128)
  local distance = math.abs(y - centerY)
  if distance >= pixelRadius then
    return 0, 0
  end
  local halfWidth = math.floor(math.sqrt(pixelRadius * pixelRadius - distance * distance))
  local left = math.max(centerX - halfWidth, 0)
  return left, math.min(left + halfWidth * 2, 255)
end

-- Builds what the frame's windows, BG3 cover and BG0 scroll show.
function Overlay119Effect:_composeDisplay()
  local rows = nil
  local offsets = nil
  self._gatesFieldOnly = false
  local split, stripe, fadeWindow = self._split, self._stripe, self._fadeWindow
  if split ~= nil and split.state ~= "begin" then
    rows = {}
    local closed = split.state == "closed"
    local x, y = pixels(split.x.value), pixels(split.y.value)
    for line = 0, LINES - 1 do
      local spans = {}
      if not closed then
        if hblankLine(line) <= 96 then
          if line < 96 - y then
            addSpan(spans, 0, windowRight(255 - x))
          end
        elseif line >= 96 + y then
          addSpan(spans, x, windowRight(255))
        end
      end
      rows[line + 1] = spans
    end
  elseif stripe ~= nil and stripe.state ~= "begin" then
    rows, offsets = {}, {}
    local closed = stripe.state == "closed"
    local value = stripe.offset.value
    local registerOffset = pixels(value)
    for line = 0, LINES - 1 do
      local spans = {}
      local even = math.floor(hblankLine(line) / stripe.height) % 2 == 0
      local scroll = pixels(even and value or -value)
      offsets[line + 1] = closed and 0 or scroll
      if not closed then
        if scroll >= 0 then
          -- Window 0 shows every plane over [0, 255 - offset).
          addSpan(spans, 0, math.min(windowRight(255 - registerOffset), WIDTH - scroll))
        else
          -- Outside window 1 shows every plane right of (offset + 1); the
          -- 3D plane has no pixels left of its scroll.
          local x2 = (registerOffset + 1) % 256
          addSpan(spans, math.max(x2, -scroll), WIDTH)
        end
      end
      rows[line + 1] = spans
    end
  elseif fadeWindow ~= nil then
    rows = {}
    local fade = self._paletteFade
    for line = 0, LINES - 1 do
      local spans = {}
      if fadeWindow.kind == "rect" then
        local rect = fadeWindow.rect
        if line >= rect[2] and line < rect[4] then
          spans = complement({ { left = rect[1], right = windowRight(rect[3]) } })
        else
          addSpan(spans, 0, WIDTH)
        end
      elseif fadeWindow.kind == "circle" then
        local left, right = circleSpan(fade.commitRadius, 128, 288, line)
        addSpan(spans, left, windowRight(right))
      end
      rows[line + 1] = spans
    end
  elseif self._cover ~= nil and #self._cover > 0 then
    rows = {}
    self._gatesFieldOnly = true
    for line = 0, LINES - 1 do
      local covered = {}
      for _, rect in ipairs(self._cover) do
        if line >= rect.top and line < rect.bottom then
          covered[#covered + 1] = { left = rect.left, right = rect.right }
        end
      end
      rows[line + 1] = complement(covered)
    end
  end
  self._rows = rows
  self._offsets = offsets or self:_waveOffsets()
end

---@param sprite Overlay119Effect.Sprite effect sprite state
---@return table<string, unknown> sprite record for the field compositor
function Overlay119Effect:_presentSprite(sprite)
  local pose = self._poses[sprite.seq]
  local opacity = 1
  if sprite.xlu then
    opacity = (self._blend or 16) / 16
  end
  return {
    visible = sprite.visible,
    image = pose.image,
    imageHandle = self._uploaded[pose.image],
    position = { x = sprite.x, y = sprite.y },
    affine = {
      translateX = pose.translateX,
      translateY = pose.translateY,
      scaleX = pose.scaleX * sprite.scaleX / FX_ONE,
      scaleY = pose.scaleY * sprite.scaleY / FX_ONE,
      -- A positive OAM angle turns counter-clockwise on screen.
      rotation = pose.rotation - sprite.rotation * 360 / 65536,
    },
    opacity = opacity,
    sourceRotation = sprite.rotation,
  }
end

---@return table<string, unknown> current source task outputs for the native compositor
function Overlay119Effect:frame()
  assert(not self._disposed, "disposed overlay 119 task has no frame")
  -- OAM order: ascending draw priority, then creation; the first entry
  -- shows on top, so it is drawn last.
  local order = {}
  for _, sprite in ipairs(self._sprites) do
    order[#order + 1] = sprite
  end
  table.sort(order, function(a, b)
    if a.priority ~= b.priority then
      return a.priority > b.priority
    end
    return a.oam > b.oam
  end)
  local sprites = {}
  for _, sprite in ipairs(order) do
    sprites[#sprites + 1] = self:_presentSprite(sprite)
  end
  return {
    routeKey = self._route.key,
    family = "trainer-fallback",
    effect = self._kind,
    sourceState = self._state,
    sprites = sprites,
    screenBrightness = self._brightness,
    wipe = self._rows and { rows = self._rows, gatesFieldOnly = self._gatesFieldOnly } or nil,
    scanlineOffsets = self._offsets,
    requiresCurrentFieldLayers = true,
  }
end

function Overlay119Effect:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  if self._cameraBase ~= nil then
    self._camera:restoreTransitionState(self._cameraBase)
  end
  self._sprites = {}
  self._poses = {}
  if self._handles ~= nil then
    for _, image in ipairs(self._handles) do
      image:release()
    end
  end
  self._uploaded = nil
  self._handles = nil
end

return Overlay119Effect
