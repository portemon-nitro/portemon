-- Shared seams for source-timed native battle animation bodies. Each body in
-- this lane reproduces one overlay-07 battle animation callback whose native
-- implementation owns a fixed internal timeline instead of reading timing
-- words from the animation script (battle_anim_funcs.c,
-- battle_anim_effects.c, battle_anim_move_effects.c in the pinned
-- pret/pokeheartgold tree). This module owns the picture-overlay lifecycle,
-- the scene write/restore journal, and the fixed-point motion primitives the
-- bodies share; it never reads script words or producer tables.

local PresentationFxMath = require("libs.hgss.src.presentation.PresentationFxMath")

local Support = {}

Support.VALID_STATES = {
  pending = true,
  running = true,
  complete = true,
  cancelled = true,
}

Support.FX32_ONE = 4096
Support.FX32_SHIFT = 12

---@param kind string task kind under diagnosis
---@param detail string violated construction invariant
function Support.malformed(kind, detail)
  error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " " .. detail, 0)
end

---@param services table<string, unknown>|nil factory services record
---@param kind string task kind under diagnosis
---@return table<string, unknown> scene behind the owned picture overlay
function Support.checkScene(services, kind)
  if type(services) ~= "table" then
    Support.malformed(kind, "constructs without its services record")
  end
  local scene = services --[[@as table<string, unknown>]].scene
  if type(scene) ~= "table" then
    Support.malformed(kind, "constructs without its scene")
  end
  if type(scene.applyTaskPicturePatch) ~= "function" or type(scene.removeTaskPicturePatch) ~= "function" then
    Support.malformed(kind, "constructs without the scene picture overlay seam")
  end
  return scene --[[@as table<string, unknown>]]
end

---@param args table<string, unknown>|nil instruction-derived construction arguments
---@param kind string task kind under diagnosis
---@return table<string, unknown> compiled parameter record, never nil
function Support.parameters(args, kind)
  if args ~= nil and type(args) ~= "table" then
    Support.malformed(kind, "carries instruction arguments as a record")
  end
  local parameters = args ~= nil and args.parameters or nil
  if parameters == nil then
    return {}
  end
  if type(parameters) ~= "table" or parameters[1] ~= nil then
    Support.malformed(kind, "carries its parameters as a record")
  end
  return parameters --[[@as table<string, unknown>]]
end

-- Semantic picture targets resolving to the occurrence attacker side. Each
-- body resolves its own activation here so every picture it patches is one
-- the occurrence actually presents.
local ATTACKER_PICTURE_NAMES = {
  attacker = true,
  ["active-position-first"] = true,
  ["active-battler"] = true,
  ["active-battler-pair-when-enabled"] = true,
  ["all-battler-positions"] = true,
  ["attacker-related-position-when-paired"] = true,
}

local TARGET_PICTURE_NAMES = {
  target = true,
  ["active-position-second"] = true,
  ["opposing-battler"] = true,
  ["opposing-battler-pair-when-enabled"] = true,
  ["other-battler-positions"] = true,
  ["target-related-position-when-paired"] = true,
  ["first-battler-state-one-or-three"] = true,
  ["first-battler-state-five"] = true,
}

-- Native source battler state roles, keyed by the ordered battler side
-- types each state role selects.
local SOURCE_BATTLER_TYPES = {
  ["first-battler-state-zero-or-two"] = { [0] = true, [2] = true },
  ["first-battler-state-one-or-three"] = { [1] = true, [3] = true },
  ["first-battler-state-four"] = { [4] = true },
  ["first-battler-state-five"] = { [5] = true },
}

---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@return table<string, unknown>? combatant and activation pair behind the owned picture
function Support.activation(args, context)
  local activation = args.activation
  if type(activation) == "table" and type(activation.combatant) == "number" then
    return {
      combatant = activation.combatant,
      activation = activation.activation,
      pictureHeight = activation.pictureHeight,
      shadowHeight = activation.shadowHeight,
      portraitSelector = activation.portraitSelector,
    }
  end
  local topology = type(context) == "table" and context.topology or nil
  if type(topology) ~= "table" then
    return nil
  end
  local name = args.battlerTarget
  if type(name) ~= "string" then
    local parameters = args.parameters
    if type(parameters) == "table" and type(parameters.pictureTarget) == "string" then
      name = parameters.pictureTarget
    end
  end
  if type(name) ~= "string" then
    return nil
  end
  local sourceTypes = SOURCE_BATTLER_TYPES[name]
  if sourceTypes ~= nil then
    local sourceBattlers = type(context) == "table" and context.sourceBattlers or nil
    if type(sourceBattlers) ~= "table" then
      sourceBattlers = topology.sourceBattlers
    end
    if type(sourceBattlers) ~= "table" then
      return nil
    end
    for _, candidate in ipairs(sourceBattlers) do
      if type(candidate) == "table" and sourceTypes[candidate.sideType] == true then
        return {
          combatant = candidate.combatant,
          activation = candidate.activation,
          pictureHeight = candidate.pictureHeight,
          shadowHeight = candidate.shadowHeight,
          portraitSelector = candidate.portraitSelector,
        }
      end
    end
    local first = sourceBattlers[1]
    if type(first) == "table" and type(first.combatant) == "number" then
      return {
        combatant = first.combatant,
        activation = first.activation,
        pictureHeight = first.pictureHeight,
        shadowHeight = first.shadowHeight,
        portraitSelector = first.portraitSelector,
      }
    end
    return nil
  end
  local function addressed(record)
    if type(record) ~= "table" or type(record.combatant) ~= "number" then
      return nil
    end
    return {
      combatant = record.combatant,
      activation = record.activation,
      pictureHeight = record.pictureHeight,
      shadowHeight = record.shadowHeight,
      portraitSelector = record.portraitSelector,
    }
  end
  -- The paired names collect the same-side partner (native
  -- ROLE_ATTACKER_PARTNER / ROLE_DEFENDER_PARTNER through
  -- GetPartnerBattler): derivation by partner side type follows the
  -- base battler, the frozen partner binding is the fallback, and a
  -- solo base resolves to itself like the native role switch.
  local function partnerOr(base, partnerField)
    local partnerSideType = { [2] = 4, [4] = 2, [3] = 5, [5] = 3 }
    if type(base) == "table" and type(base.sideType) == "number" then
      local wanted = partnerSideType[
        base.sideType --[[@as integer]]
      ]
      local sources = type(context.sourceBattlers) == "table" and context.sourceBattlers or topology.sourceBattlers
      if wanted ~= nil and type(sources) == "table" then
        for _, candidate in ipairs(sources) do
          if type(candidate) == "table" and candidate.sideType == wanted and type(candidate.combatant) == "number" then
            return addressed(candidate)
          end
        end
      end
    end
    local partner = topology[partnerField]
    if type(partner) == "table" and type(partner.combatant) == "number" then
      return addressed(partner)
    end
    return addressed(base)
  end
  local attacker = topology.attacker --[[@as table<string, unknown>?]]
  if
    name == "active-battler-pair-when-enabled"
    or name == "attacker-related-position-when-paired"
    or name == "first-battler-for-active-position-first"
  then
    return partnerOr(attacker, "attackerPartner")
  end
  if ATTACKER_PICTURE_NAMES[name] == true then
    return addressed(attacker)
  end
  local targets = topology.targets --[[@as table<integer, table<string, unknown>>?]]
  local defender = topology.defender
  if type(defender) ~= "table" and type(targets) == "table" then
    defender = targets[1]
  end
  if
    name == "opposing-battler-pair-when-enabled"
    or name == "target-related-position-when-paired"
    or name == "first-battler-for-active-position-second"
  then
    return partnerOr(defender, "defenderPartner")
  end
  if TARGET_PICTURE_NAMES[name] == true then
    return addressed(defender)
  end
  return nil
end

-- BattleAnimSystem_GetBattlerHeight: the battler picture inset behind
-- the native scale alignment. The binding's anchored picture height is
-- that species fact; a lowered pictureInset parameter stands in only
-- when the binding carries none.
---@param parameters table<string, unknown> compiled parameter record
---@param activation table<string, unknown>? resolved picture activation
---@param kind string task kind under diagnosis
---@return integer battler picture inset in pixels
function Support.pictureInsetFor(parameters, activation, kind)
  local inset = type(activation) == "table" and activation.pictureHeight or parameters.pictureInset
  if inset == nil then
    return 0
  end
  if type(inset) ~= "number" or inset % 1 ~= 0 or inset < 0 then
    Support.malformed(kind, "carries its battler picture inset as a non-negative whole word")
  end
  return inset
end

---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under diagnosis
---@return table<string, unknown> combatant and activation pair behind the owned picture
function Support.requiredActivation(args, context, kind)
  local activation = Support.activation(args, context)
  if activation == nil then
    Support.malformed(kind, "addresses a battler picture the occurrence presents")
  end
  return activation --[[@as table<string, unknown>]]
end

---@param value unknown signed native pixel offset under clamping
---@return integer clamped offset in -32768..32767
function Support.clampOffset(value)
  local floored = math.floor(tonumber(value) or 0)
  if floored < -32768 then
    return -32768
  elseif floored > 32767 then
    return 32767
  end
  return floored
end

---@param value unknown native rotation angle index under clamping
---@return integer clamped angle index in 0..65535
function Support.clampRotation(value)
  local floored = math.floor(tonumber(value) or 0)
  if floored < 0 then
    return 0
  elseif floored > 65535 then
    return 65535
  end
  return floored
end

---@param value unknown native crop byte under wrapping
---@return integer wrapped byte in 0..255
function Support.wrapCropByte(value)
  return (math.floor(tonumber(value) or 0) % 256 + 256) % 256
end

---@param value unknown native blend coefficient under clamping
---@return integer clamped coefficient in 0..16
function Support.clampLevel(value)
  local floored = math.floor(tonumber(value) or 0)
  if floored < 0 then
    return 0
  elseif floored > 16 then
    return 16
  end
  return floored
end

---@param value unknown native RGB555 word under splitting
---@return { r: integer, g: integer, b: integer } native color channels
function Support.rgb555(value)
  local word = math.floor(tonumber(value) or 0) % 65536
  return {
    r = math.floor(word / 32) % 32,
    g = math.floor(word / 1024) % 32,
    b = math.floor(word / 32768) % 32,
  }
end

-- BattleAnimUtil_CalcStep: fx32 per-step delta of a start/end pair.
---@param start integer fixed-point start value
---@param finish integer fixed-point end value
---@param ticks integer positive step count
---@return integer fixed-point step
function Support.fxStep(start, finish, ticks)
  assert(type(ticks) == "number" and ticks >= 1, "fixed-point motion names a positive tick count")
  return PresentationFxMath.fxDiv(finish - start, ticks * Support.FX32_ONE)
end

---@class SourceTimedLinearMotion
---@field curX integer fixed-point current horizontal value
---@field curY integer fixed-point current vertical value
---@field x integer whole current horizontal value
---@field y integer whole current vertical value
---@field stepX integer fixed-point horizontal step
---@field stepY integer fixed-point vertical step
---@field remaining integer ticks left behind the motion
local LinearMotion = {}
LinearMotion.__index = LinearMotion

-- BattleAnimUtil_InitLinearMotion: whole-pixel interpolation with the exact
-- native fixed-point step and truncating low-word reads.
---@param startX integer start horizontal value in pixels
---@param endX integer end horizontal value in pixels
---@param startY integer start vertical value in pixels
---@param endY integer end vertical value in pixels
---@param ticks integer positive step count
---@return SourceTimedLinearMotion motion record
function Support.linear(startX, endX, startY, endY, ticks)
  local motion = setmetatable({
    x = math.floor(startX),
    y = math.floor(startY),
    curX = math.floor(startX) * Support.FX32_ONE,
    curY = math.floor(startY) * Support.FX32_ONE,
    stepX = Support.fxStep(math.floor(startX) * Support.FX32_ONE, math.floor(endX) * Support.FX32_ONE, ticks),
    stepY = Support.fxStep(math.floor(startY) * Support.FX32_ONE, math.floor(endY) * Support.FX32_ONE, ticks),
    remaining = ticks,
  }, LinearMotion)
  return motion
end

-- BattleAnimUtil_UpdateLinearMotion: advances one tick and reports whether
-- the motion still had ticks left (false means the native caller retires).
---@param self SourceTimedLinearMotion motion under advancement
---@return boolean active true while the motion had a tick to spend
function LinearMotion:step()
  if self.remaining == 0 then
    return false
  end
  self.curX = self.curX + self.stepX
  self.curY = self.curY + self.stepY
  self.x = math.floor(self.curX / Support.FX32_ONE)
  self.y = math.floor(self.curY / Support.FX32_ONE)
  self.remaining = self.remaining - 1
  return true
end

---@class SourceTimedScaleMotion
---@field curX integer fixed-point current horizontal scale in 1/256 units
---@field curY integer fixed-point current vertical scale in 1/256 units
---@field x integer whole current horizontal scale in 1/256 units
---@field y integer whole current vertical scale in 1/256 units
---@field stepX integer fixed-point horizontal scale step
---@field stepY integer fixed-point vertical scale step
---@field remaining integer ticks left behind the motion
local ScaleMotion = {}
ScaleMotion.__index = ScaleMotion

-- BattleAnimUtil_InitScaleMotionXY: source scale words are 1/100 units and
-- the native motion carries 1/256 scale in fixed point.
---@param startX integer start horizontal scale word
---@param endX integer end horizontal scale word
---@param startY integer start vertical scale word
---@param endY integer end vertical scale word
---@param divisor integer source scale divisor, usually 100
---@param ticks integer positive step count
---@return SourceTimedScaleMotion motion record
function Support.scaleMotion(startX, endX, startY, endY, divisor, ticks)
  assert(type(divisor) == "number" and divisor ~= 0, "scale motion names a nonzero divisor")
  local startScaleX = PresentationFxMath.truncDiv(math.floor(startX) * 256, math.floor(divisor))
  local endScaleX = PresentationFxMath.truncDiv(math.floor(endX) * 256, math.floor(divisor))
  local startScaleY = PresentationFxMath.truncDiv(math.floor(startY) * 256, math.floor(divisor))
  local endScaleY = PresentationFxMath.truncDiv(math.floor(endY) * 256, math.floor(divisor))
  return setmetatable({
    x = startScaleX,
    y = startScaleY,
    curX = startScaleX * Support.FX32_ONE,
    curY = startScaleY * Support.FX32_ONE,
    stepX = Support.fxStep(startScaleX * Support.FX32_ONE, endScaleX * Support.FX32_ONE, ticks),
    stepY = Support.fxStep(startScaleY * Support.FX32_ONE, endScaleY * Support.FX32_ONE, ticks),
    remaining = ticks,
  }, ScaleMotion)
end

-- BattleAnimUtil_UpdateScaleMotionXY: spends one tick before reading the new
-- scale, exactly like the native update.
---@param self SourceTimedScaleMotion motion under advancement
---@return boolean active true while the motion had a tick to spend
function ScaleMotion:step()
  if self.remaining == 0 then
    return false
  end
  self.remaining = self.remaining - 1
  self.curX = self.curX + self.stepX
  self.curY = self.curY + self.stepY
  self.x = math.floor(self.curX / Support.FX32_ONE)
  self.y = math.floor(self.curY / Support.FX32_ONE)
  return true
end

-- BattleAnimUtil_CalcScaleYOffset: half the height an 80-pixel picture (less
-- twice the battler inset) loses at the given 1/256 scale, rounded like the
-- native fixed-point helper.
---@param inset integer battler picture inset in pixels
---@param scale integer 1/256 scale under alignment
---@return integer vertical pivot offset in pixels
function Support.scaleYOffset(inset, scale)
  local height = (80 - math.floor(inset) * 2) * Support.FX32_ONE
  local scaled = PresentationFxMath.fxMul(height, math.floor(scale))
  local offset = height - PresentationFxMath.fxDiv(scaled, 256 * Support.FX32_ONE)
  local whole = math.floor(offset / Support.FX32_ONE)
  local frac = offset - whole * Support.FX32_ONE
  local pixels = whole
  if frac ~= 0 then
    pixels = math.floor((whole * Support.FX32_ONE + frac + Support.FX32_ONE / 2) / Support.FX32_ONE)
  end
  return PresentationFxMath.truncDiv(pixels, 2)
end

-- BattleAnimUtil_AlignPokepicToScale: writes the scaled picture's Y from its
-- authored baseline. Mode 1 mirrors the offset and drops the inset, exactly
-- like the native second-leg alignment.
---@param y integer authored picture Y
---@param inset integer battler picture inset in pixels
---@param scale integer 1/256 current scale
---@param mode integer native alignment mode, 0 or 1
---@return integer aligned picture Y
function Support.alignY(y, inset, scale, mode)
  local offset = Support.scaleYOffset(inset, scale)
  if mode == 1 then
    offset = -offset
    y = math.floor(y) - math.floor(inset)
  end
  return Support.clampOffset(math.floor(y) + offset)
end

-- BattleAnimUtil_InitSinMotion (battle_anim_emitter.c) plus
-- BattleAnimUtil_UpdateSinMotion (battle_anim_util.c): the native assigns the
-- frame count directly and derives the per-frame angle step as
-- (end - start) / duration, so the angle pair walks one authored range and
-- wraps to sixteen bits per frame. This is not
-- BattleAnimUtil_InitSinMotionFromStep (battle_anim_util.c), which instead
-- derives the frame count from a step count.
---@class SourceTimedSinMotion
---@field x integer current horizontal offset in pixels
---@field y integer current vertical offset in pixels
---@field angleX integer current horizontal angle index in 0..65535
---@field angleY integer current vertical angle index in 0..65535
---@field ampX integer horizontal amplitude in fx32
---@field ampY integer vertical amplitude in fx32
---@field stepX integer horizontal angle step per tick
---@field stepY integer vertical angle step per tick
---@field remaining integer ticks left behind the motion
local SinMotion = {}
SinMotion.__index = SinMotion

---@param startX integer horizontal angle index at the first tick
---@param endX integer horizontal angle index at the last tick
---@param startY integer vertical angle index at the first tick
---@param endY integer vertical angle index at the last tick
---@param ampX integer horizontal amplitude in fx32
---@param ampY integer vertical amplitude in fx32
---@param ticks integer positive frame count
---@return SourceTimedSinMotion motion record
function Support.sinMotion(startX, endX, startY, endY, ampX, ampY, ticks)
  assert(type(ticks) == "number" and ticks >= 1, "sinusoidal motions name a positive tick count")
  return setmetatable({
    x = 0,
    y = 0,
    angleX = math.floor(startX),
    angleY = math.floor(startY),
    ampX = math.floor(ampX),
    ampY = math.floor(ampY),
    stepX = PresentationFxMath.truncDiv(math.floor(endX) - math.floor(startX), ticks),
    stepY = PresentationFxMath.truncDiv(PresentationFxMath.u16(endY) - math.floor(startY), ticks),
    remaining = ticks,
  }, SinMotion)
end

-- BattleAnimUtil_UpdateSinMotion: one frame of the indexed sine and cosine
-- pair, narrowed to the native s16 offsets after the fixed-point shift.
---@param self SourceTimedSinMotion motion under advancement
---@return boolean active true while the motion had a tick to spend
function SinMotion:step()
  if self.remaining == 0 then
    return false
  end
  self.angleX = PresentationFxMath.u16(self.angleX + self.stepX)
  self.angleY = PresentationFxMath.u16(self.angleY + self.stepY)
  self.remaining = self.remaining - 1
  self.x = PresentationFxMath.s16(
    PresentationFxMath.arithmeticShift(
      PresentationFxMath.fxMul(PresentationFxMath.sinIdx(self.angleX), self.ampX),
      Support.FX32_SHIFT
    )
  )
  self.y = PresentationFxMath.s16(
    PresentationFxMath.arithmeticShift(
      PresentationFxMath.fxMul(PresentationFxMath.cosIdx(self.angleY), self.ampY),
      Support.FX32_SHIFT
    )
  )
  return true
end

-- ScanlineEffect_BuildWaveTable / ScanlineEffect_WaveTask
-- (scanline_effect.c): the wave table holds, per row, the sine of the
-- stepped angle scaled by the fx32 amplitude, and each wave tick
-- advances the table phase by speed/100 rows. Buffer index i is shown
-- on screen row i + 1, so the published 1-based row i + 2 carries the
-- negated register offset for buffer index i, and screen row `first`
-- itself stays unshifted.
---@param first integer first buffer index the wave drives
---@param last integer last buffer index the wave drives
---@param step integer per-row angle step
---@param amplitude integer fx32 wave amplitude in pixels
---@param speed integer wave phase speed per tick
---@param waveTick integer wave ticks spent, starting at 1
---@return table<integer, table<string, integer>> 192 per-row offsets
function Support.waveRows(first, last, step, amplitude, speed, waveTick)
  local rows = {}
  for index = 1, 192 do
    rows[index] = { x = 0, y = 0 }
  end
  local phase = math.floor(((waveTick - 1) * speed % 19200) / 100)
  for buffer = first, last do
    local screen = buffer + 1
    if screen <= 191 then
      local tableIndex = (phase + buffer - first) % 192
      local value = PresentationFxMath.arithmeticShift(
        PresentationFxMath.fxMul(PresentationFxMath.sinIdx(tableIndex * step), amplitude),
        Support.FX32_SHIFT
      )
      rows[screen + 1] = { x = 0 - value, y = 0 }
    end
  end
  return rows
end

-- BattleAnimUtil_InitShake / UpdateShake: the four-phase square shake.
---@class SourceTimedShake
---@field ampX integer horizontal amplitude in pixels
---@field ampY integer vertical amplitude in pixels
---@field interval integer ticks per phase step
---@field count integer remaining shake rounds
---@field phase integer phase inside the current round
---@field timer integer ticks spent inside the current phase step
---@field prevX integer previous horizontal offset
---@field prevY integer previous vertical offset
---@field x integer current horizontal offset
---@field y integer current vertical offset
local Shake = {}
Shake.__index = Shake

---@param ampX integer horizontal amplitude in pixels
---@param ampY integer vertical amplitude in pixels
---@param interval integer ticks per phase step
---@param count integer shake rounds
---@return SourceTimedShake shake record
function Support.shake(ampX, ampY, interval, count)
  return setmetatable({
    ampX = math.floor(ampX),
    ampY = math.floor(ampY),
    interval = math.floor(interval),
    count = math.floor(count),
    phase = 0,
    timer = math.floor(interval),
    prevX = -math.floor(ampX),
    prevY = -math.floor(ampY),
    x = 0,
    y = 0,
  }, Shake)
end

---@param self SourceTimedShake shake under advancement
---@return boolean active true while rounds remain
function Shake:step()
  if self.count == 0 then
    return false
  end
  self.timer = self.timer + 1
  if self.timer >= self.interval then
    self.timer = 0
    local prevX = self.prevX
    self.prevX = self.x
    self.x = prevX == 0 and 0 or -prevX
    local prevY = self.prevY
    self.prevY = self.y
    self.y = prevY == 0 and 0 or -prevY
    self.phase = self.phase + 1
    if self.phase >= 4 then
      self.phase = 0
      self.count = self.count - 1
    end
  end
  return true
end

---@class SourceTimedBody
---@field _kind string task kind behind the run
---@field _scene table<string, unknown> scene behind every owned write
---@field _advance fun(self: SourceTimedBody): boolean?|nil native phase-machine step
---@field _patched table<integer, table<string, unknown>> activations this body patched
---@field _persist boolean terminal patch survives completion
---@field _occurrenceKey string? occurrence journal owner behind persisted terminal writes
---@field _compositor boolean the body wrote the animation compositor
---@field _scrollSaved { x: integer, y: integer }? viewport snapshot behind owned restoration
---@field _lastScroll { x: integer, y: integer }? last applied viewport behind owned restoration
---@field _scalar boolean the body wrote the scalar blend patch
---@field _scanlineLayer string? BG layer whose scanline rows the body wrote
---@field _spriteDraw boolean the body holds a battler-sprite manager draw window
---@field _ticks integer source ticks advanced
---@field _duration integer? source ticks behind completion, absent for self-retiring bodies
---@field _state string pending, running, complete, or cancelled
---@field _cancelReason string? last cancellation cause under diagnosis
---@field _disposed boolean release has run
local Body = {}
Body.__index = Body

-- One source-timed body: the native phase machine lives in `advance`, which
-- returns true on the tick it retires. Writes publish through the journaled
-- helpers below so completion, cancellation, and disposal restore exactly
-- what this body owns and nothing else.
---@param kind string task kind under construction
---@param services table<string, unknown> factory services record
---@param fields table<string, unknown> body-specific initial fields
---@param advance fun(self: SourceTimedBody): boolean? native phase-machine step
---@return SourceTimedBody runnable body
function Support.newBody(kind, services, fields, advance)
  local scene = Support.checkScene(services, kind)
  local body = setmetatable({
    _kind = kind,
    _scene = scene,
    _advance = advance,
    _patched = {},
    _persist = false,
    _compositor = false,
    _scalar = false,
    _spriteDraw = false,
    _ticks = 0,
    _state = "pending",
    _disposed = false,
  }, Body)
  for field, value in pairs(fields or {}) do
    body[field] = value
  end
  return body
end

---@return table<string, unknown> scene behind the owned writes
function Body:scene()
  return self._scene
end

---@return integer source ticks advanced
function Body:ticks()
  return self._ticks
end

---@param activation table<string, unknown> activation under keying
---@return string
local function activationKey(activation)
  return tostring(activation.combatant) .. ":" .. tostring(activation.activation)
end

-- Publishes one picture overlay on an activation this body owns.
---@param activation table<string, unknown> combatant and activation pair
---@param patch table<string, unknown> rendered appearance writes
function Body:publishPicture(activation, patch)
  local scene = self._scene
  local ok, err = pcall(scene.applyTaskPicturePatch, scene, self, activation, patch)
  if not ok then
    self:_restoreOwned()
    error(err, 0)
  end
  local key = activationKey(activation)
  local recorded = false
  for _, owned in ipairs(self._patched) do
    if activationKey(owned) == key then
      recorded = true
      break
    end
  end
  if not recorded then
    self._patched[#self._patched + 1] = activation
  end
end

-- Writes the battlefield compositor fade this body owns.
---@param patch table<string, unknown> compositor write record
function Body:writeCompositor(patch)
  local scene = self._scene
  if type(scene.writeAnimationCompositor) ~= "function" or type(scene.restoreAnimationCompositor) ~= "function" then
    Support.malformed(self._kind, "fades through the scene compositor seam")
  end
  local ok, err = pcall(scene.writeAnimationCompositor, scene, self, "main", patch)
  if not ok then
    self:_restoreOwned()
    error(err, 0)
  end
  self._compositor = true
end

-- Moves the battlefield viewport, snapshotting it on the first write.
---@param x integer viewport horizontal position
---@param y integer viewport vertical position
function Body:writeScroll(x, y)
  local scene = self._scene
  if type(scene.scroll) ~= "function" or type(scene.applyScrollPatch) ~= "function" then
    Support.malformed(self._kind, "shakes through the scene viewport seam")
  end
  if self._scrollSaved == nil then
    local current = scene.scroll(scene)
    self._scrollSaved = { x = current.x, y = current.y }
  end
  scene.applyScrollPatch(scene, math.floor(x), math.floor(y))
  self._lastScroll = { x = math.floor(x), y = math.floor(y) }
end

-- Writes the shared blend-coefficient registers this body owns.
---@param patch table<string, unknown> scalar register writes
function Body:writeScalar(patch)
  local scene = self._scene
  if type(scene.applyTaskScalarPatch) ~= "function" or type(scene.removeTaskScalarPatch) ~= "function" then
    Support.malformed(self._kind, "blends through the scene scalar seam")
  end
  scene.applyTaskScalarPatch(scene, self, patch)
  self._scalar = true
end

-- Draws the shared battler-sprite manager every frame this body runs, the
-- native task's per-tick SpriteSystem_DrawSprites. Opens once; restoration
-- closes it.
function Body:drawBattlerSprites()
  if self._spriteDraw then
    return
  end
  local scene = self._scene
  if
    type(scene.openAnimationSpriteDrawWindow) ~= "function"
    or type(scene.closeAnimationSpriteDrawWindow) ~= "function"
  then
    Support.malformed(self._kind, "draws through the scene battler-sprite draw seam")
  end
  scene.openAnimationSpriteDrawWindow(scene, self)
  self._spriteDraw = true
end

-- Writes the scanline buffer this body owns for one main-engine BG layer.
---@param rows table<integer, table<string, integer>> 192 per-row offsets
---@param layer string BG layer role whose offset registers the rows drive
function Body:writeScanlineRows(rows, layer)
  local scene = self._scene
  if type(scene.writeScanlineRows) ~= "function" or type(scene.clearScanlineRows) ~= "function" then
    Support.malformed(self._kind, "waves through the scene scanline seam")
  end
  scene.writeScanlineRows(scene, rows, layer)
  self._scanlineLayer = layer
end

-- Frees the scanline buffer this body owns ahead of completion, as the
-- native wave disable does: the scene returns to its default layer and
-- later restoration no longer owns the rows.
function Body:clearScanlineRows()
  if self._scanlineLayer ~= nil then
    self._scene.clearScanlineRows(self._scene)
    self._scanlineLayer = nil
  end
end

-- Restores exactly the writes this body still owns. A completed body keeps
-- its terminal picture patch only when the native task leaves one behind.
---@param completed boolean? whether the run reached its own completion
function Body:_restoreOwned(completed)
  local scene = self._scene
  local keepPictures = completed == true and self._persist == true
  if keepPictures then
    if type(scene.commitTaskPicturePatch) == "function" and type(scene.writeBattlerAnimation) == "function" then
      for _, activation in ipairs(self._patched) do
        scene.commitTaskPicturePatch(scene, self, self._occurrenceKey or self, activation)
      end
    end
    self._patched = {}
  else
    for _, activation in ipairs(self._patched) do
      scene.removeTaskPicturePatch(scene, self, activation)
    end
    self._patched = {}
  end
  if self._compositor then
    self._compositor = false
    scene.restoreAnimationCompositor(scene, self, "main")
  end
  if self._scalar then
    self._scalar = false
    scene.removeTaskScalarPatch(scene, self)
  end
  if self._spriteDraw then
    self._spriteDraw = false
    scene.closeAnimationSpriteDrawWindow(scene, self)
  end
  if self._lastScroll ~= nil and self._scrollSaved ~= nil then
    local current = scene.scroll(scene)
    if current.x == self._lastScroll.x and current.y == self._lastScroll.y then
      scene.applyScrollPatch(scene, self._scrollSaved.x, self._scrollSaved.y)
    end
  end
  self._lastScroll = nil
  if self._scanlineLayer ~= nil then
    -- BattleAnimScanline_Free: the freed buffer leaves every row at the
    -- layer's own registers.
    scene.clearScanlineRows(scene)
    self._scanlineLayer = nil
  end
end

-- Advances one source tick. Bodies with their own native retirement report it
-- from `advance`; bodies with a compiled boundary retire on their last tick.
---@param tick table<string, unknown>? source tick under advancement
function Body:stepSourceTick(tick)
  local _ = tick
  if self._disposed or self._state == "complete" or self._state == "cancelled" then
    return
  end
  self._state = "running"
  self._ticks = self._ticks + 1
  local ok, advanced = pcall(self._advance, self)
  if not ok then
    self:_restoreOwned(false)
    error(advanced, 0)
  end
  local retired = advanced == true
  if not retired and self._duration ~= nil and self._ticks >= self._duration then
    retired = true
  end
  if retired then
    self._state = "complete"
    self:_restoreOwned(true)
  end
end

---@return string run state
function Body:status()
  assert(Support.VALID_STATES[self._state] == true, "source-timed bodies report a known run state")
  return self._state
end

---@param reason string cancellation cause under diagnosis
function Body:cancel(reason)
  if self._state == "complete" then
    return
  end
  self._state = "cancelled"
  self._cancelReason = reason
  self:_restoreOwned(false)
end

function Body:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  if self._state ~= "complete" then
    self:_restoreOwned(false)
  end
end

Support.Body = Body

return Support
