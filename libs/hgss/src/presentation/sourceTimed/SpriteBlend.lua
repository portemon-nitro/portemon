-- Source-timed native battle animation bodies: the battler sprite blend
-- family. BattleAnimFunc_BlendBattlerSprites (battle_anim_funcs.c, selector 38
-- of gBattleAnimFuncTable in the pinned pret/pokeheartgold tree) walks the
-- BLDALPHA pair over XLU battler sprite copies. See Support.lua for the
-- journaled write seams and the lifecycle every body shares.

local Support = require("libs.hgss.src.presentation.sourceTimed.Support")

local SpriteBlend = {}

-- BattleAnimUtil_SetBlendWithBattleBg maps a -1 coefficient word to these.
local DEFAULT_EVA = 26
local DEFAULT_EVB = 5

local SPRITE_SLOTS = {
  ["sprite-context-slot-0"] = 0,
  ["sprite-context-slot-1"] = 1,
  ["sprite-context-slot-2"] = 2,
  ["sprite-context-slot-3"] = 3,
}

---@param kind string task kind under diagnosis
---@param value unknown parameter under validation
---@param min integer inclusive lower bound
---@param max integer inclusive upper bound
---@param detail string violated construction invariant
---@return integer validated word
local function word(kind, value, min, max, detail)
  if type(value) ~= "number" or value % 1 ~= 0 or value < min or value > max then
    Support.malformed(kind, detail)
  end
  return value --[[@as integer]]
end

---@class SourceTimedSpriteBlend
---@field _ramp SourceTimedLinearMotion? coefficient walk, absent for a zero-length walk
---@field _ownerKey string? occurrence identity behind the script-staged copies
---@field _slots integer[] battler sprite slots put in XLU OAM mode

-- GX_OAM_MODE_XLU on each masked copy. The mode belongs to the sprite and
-- outlives the task natively, so it is never journaled; a copy the script
-- has not staged yet keeps its slot empty (the scene seam is silent).
---@param scene table<string, unknown> scene behind the copies
---@param ownerKey string? occurrence identity behind the copies
---@param slots integer[] slots under mode
local function setTranslucent(scene, ownerKey, slots)
  for _, slot in ipairs(slots) do
    scene.setBattlerSpriteOamMode(scene, ownerKey, slot, "translucent")
  end
end

-- BattleAnimFunc_BlendBattlerSprites: the callback sets every copy selected
-- by mask bits 0..3 to XLU, writes G2_SetBlendAlpha(NONE, battle BG | BG0,
-- startEva, startEvb), and starts BattleAnimUtil_StartBlendAlphaMotion
-- (startEva -> endEva, startEvb -> endEvb, u16 duration) beside its own task.
-- On each frame the main-queue blend task (priority 0) steps first and writes
-- BLDALPHA with negative channels clamped to zero; the frame its walk is
-- spent it only reports done. The animation task (priority 1100) then draws
-- the battler sprite manager, or destroys itself on that done frame, so a
-- D-frame walk retires on frame D + 1.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable sprite blend task
local function newSpriteBlend(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local startEva = word(kind, parameters.startCoefficientA, -0x8000, 0x7FFF, "starts from a signed EVA word")
  local endEva = word(kind, parameters.targetCoefficientA, -0x8000, 0x7FFF, "ends on a signed EVA word")
  local startEvb = word(kind, parameters.startCoefficientB, -0x8000, 0x7FFF, "starts from a signed EVB word")
  local endEvb = word(kind, parameters.targetCoefficientB, -0x8000, 0x7FFF, "ends on a signed EVB word")
  local duration = word(kind, parameters.durationTicks, 0, 0xFFFF, "walks over an unsigned frame count")
  local names = parameters.oamModeSpriteSlots
  if type(names) ~= "table" then
    Support.malformed(kind, "names its XLU sprite slots")
  end
  local slotNames = names --[[@as table<integer, unknown>]]
  local slots = {}
  for _, name in ipairs(slotNames) do
    local slot = SPRITE_SLOTS[name]
    if slot == nil then
      Support.malformed(kind, "names a battler sprite slot")
    end
    slots[#slots + 1] = slot
  end
  local ownerKey = nil
  if #slots > 0 then
    local occurrenceId = context.occurrenceId or context.programKey
    if
      type(context.launchId) ~= "string"
      or type(context.packetId) ~= "number"
      or (type(occurrenceId) ~= "number" and type(occurrenceId) ~= "string")
    then
      Support.malformed(kind, "retains source occurrence identity")
    end
    ownerKey = context.launchId .. ":" .. tostring(context.packetId) .. ":" .. tostring(occurrenceId)
  end

  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedSpriteBlend]]
    if self:ticks() == 1 and #own._slots > 0 then
      -- Script-staged copies created in the callback's own interpreter
      -- quantum are published on this frame, before the task's first draw.
      setTranslucent(self:scene(), own._ownerKey, own._slots)
    end
    local ramp = own._ramp
    if ramp == nil or not ramp:step() then
      -- The native walk leaves BLDALPHA at its end pair: normal
      -- completion keeps the final blend standing instead of restoring
      -- it. Cancellation still restores through the untouched flag.
      self._compositor = false
      return true
    end
    self:writeCompositor({
      blend = { mode = "alpha", eva = math.max(ramp.x, 0), evb = math.max(ramp.y, 0), evy = 0 },
    })
    if self:ticks() == 1 then
      self:drawBattlerSprites()
    end
    return false
  end

  local scene = Support.checkScene(services, kind)
  if #slots > 0 and type(scene.setBattlerSpriteOamMode) ~= "function" then
    Support.malformed(kind, "modes its copies through the scene sprite seam")
  end
  local body = Support.newBody(kind, services, {
    _ramp = duration > 0 and Support.linear(startEva, endEva, startEvb, endEvb, duration) or nil,
    _ownerKey = ownerKey,
    _slots = slots,
  }, advance)
  if #slots > 0 then
    setTranslucent(scene, ownerKey, slots)
  end
  body:writeCompositor({
    blend = {
      mode = "alpha",
      eva = startEva == -1 and DEFAULT_EVA or startEva,
      evb = startEvb == -1 and DEFAULT_EVB or startEvb,
      evy = 0,
    },
    firstTarget = { world3d = false, window = false, transition = false, battlefield = false },
    secondTarget = { world3d = true, window = false, transition = false, battlefield = true },
    objTargets = { first = false, second = false },
  })
  return body
end

SpriteBlend["battle-sprite-blend-alpha-transition"] = newSpriteBlend

-- BattleAnimFunc_PulseBattlerSprite (battle_anim_funcs.c, selector 35 of
-- gBattleAnimFuncTable): the callback puts one script-created battler
-- sprite copy in XLU mode at priority 1 and draw priority 100 under the
-- battle-bg blend pair (eva, 16 - eva), then the task pulses its affine
-- scale from start/divisor to end/divisor and back, bottom-aligned through
-- BattleAnimUtil_AlignSpriteToScale on every moving frame, for the scripted
-- repeat count. The opening frame only seats the start scale; the first
-- exhausted frame of each leg writes the held scale without aligning.
---@class SourceTimedScalePulse
---@field _ownerKey string occurrence identity behind the pulsing copy
---@field _slot integer battler sprite slot the pulse owns
---@field _inset integer battler picture inset behind the row alignment
---@field _phase string current native state
---@field _motion SourceTimedScaleMotion? current scale leg under advancement
---@field _count integer pulse repeats left behind the restore leg
---@field _start integer scripted start scale word
---@field _end integer scripted end scale word
---@field _divisor integer scripted scale divisor word
---@field _firstTicks integer scripted growing leg ticks
---@field _returnTicks integer scripted return leg ticks

---@param sourceTimedBody SourceTimedBody body under publication
---@param own SourceTimedScalePulse run state behind the pose
local function publishPulseScale(sourceTimedBody, own)
  local motion = own._motion --[[@as SourceTimedScaleMotion]]
  local scene = sourceTimedBody:scene()
  scene.setBattlerSpriteScale(scene, own._ownerKey, own._slot, motion.x, motion.y)
end

---@param sourceTimedBody SourceTimedBody body under advancement
---@param own SourceTimedScalePulse run state behind the pose
local function alignPulse(sourceTimedBody, own)
  local motion = own._motion --[[@as SourceTimedScaleMotion]]
  local scene = sourceTimedBody:scene()
  scene.applyBattlerSpriteOffset(scene, own._ownerKey, own._slot, 0, Support.alignY(0, own._inset, motion.curY, 0))
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable scale pulse task
local function newScalePulse(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local slot = word(kind, parameters.spriteContextSlot, 0, 4, "names its battler sprite slot")
  local eva = word(kind, parameters.blendCoefficient, 0, 16, "opens the blend at a hardware coefficient")
  local startScale = word(kind, parameters.scaleStart, -0x8000, 0x7FFF, "starts from a signed scale word")
  local endScale = word(kind, parameters.scaleEnd, -0x8000, 0x7FFF, "ends on a signed scale word")
  local divisor = word(kind, parameters.scaleDivisor, 1, 0x7FFF, "divides its scale words by a positive divisor")
  local count = word(kind, parameters.repeatCount, 0, 0xFFFFFFFF, "repeats a whole number of pulses")
  local firstTicks = word(kind, parameters.firstDurationTicks, 1, 0xFFFF, "grows over a positive tick count")
  local returnTicks = word(kind, parameters.returnDurationTicks, 1, 0xFFFF, "returns over a positive tick count")
  local activation = Support.requiredActivation(args, context, kind)
  local inset = Support.pictureInsetFor(parameters, activation, kind)
  local occurrenceId = context.occurrenceId or context.programKey
  if
    type(context.launchId) ~= "string"
    or type(context.packetId) ~= "number"
    or (type(occurrenceId) ~= "number" and type(occurrenceId) ~= "string")
  then
    Support.malformed(kind, "retains source occurrence identity")
  end
  local ownerKey = context.launchId .. ":" .. tostring(context.packetId) .. ":" .. tostring(occurrenceId)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedScalePulse]]
    local phase = own._phase
    if phase == "end" then
      -- PULSE_BATTLER_STATE_END: the source destroys its task without drawing.
      return true
    end
    self:drawBattlerSprites()
    if phase == "start-scale" then
      -- PULSE_BATTLER_STATE_START_SCALE: seat the start scale without aligning.
      own._motion = Support.scaleMotion(own._start, own._end, own._start, own._end, own._divisor, own._firstTicks)
      publishPulseScale(self, own)
      own._phase = "scale"
      return false
    end
    if phase == "scale" then
      local active = own._motion:step()
      publishPulseScale(self, own)
      if active then
        alignPulse(self, own)
      else
        own._phase = "start-restore"
      end
      return false
    end
    if phase == "start-restore" then
      -- PULSE_BATTLER_STATE_START_RESTORE: reseat the return leg, writing nothing.
      own._motion = Support.scaleMotion(own._end, own._start, own._end, own._start, own._divisor, own._returnTicks)
      own._phase = "restore"
      return false
    end
    -- PULSE_BATTLER_STATE_RESTORE: every frame writes the scale, moving
    -- frames also align; the exhausted frame spends one repeat.
    local active = own._motion:step()
    publishPulseScale(self, own)
    if active then
      alignPulse(self, own)
    else
      own._count = own._count - 1
      own._phase = own._count <= 0 and "end" or "start-scale"
    end
    return false
  end
  local scene = Support.checkScene(services, kind)
  for _, name in ipairs({
    "setBattlerSpriteScale",
    "applyBattlerSpriteOffset",
    "setAnimationSpritePriority",
    "setAnimationSpriteDrawPriority",
  }) do
    if type(scene[name]) ~= "function" then
      Support.malformed(kind, "needs its scene " .. name .. " seam")
    end
  end
  local body = Support.newBody(kind, services, {
    _ownerKey = ownerKey,
    _slot = slot,
    _inset = inset,
    _phase = "start-scale",
    _motion = nil,
    _count = count,
    _start = startScale,
    _end = endScale,
    _divisor = divisor,
    _firstTicks = firstTicks,
    _returnTicks = returnTicks,
  }, advance)
  setTranslucent(scene, ownerKey, { slot })
  scene.setAnimationSpritePriority(scene, slot, 1)
  scene.setAnimationSpriteDrawPriority(scene, slot, 100)
  body:writeScalar({ blendCoefficientA = eva, blendCoefficientB = 16 - eva })
  return body
end

SpriteBlend["pokemon-picture-managed-sprite-scale-pulse"] = newScalePulse

return SpriteBlend
