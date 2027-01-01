-- Source-timed native battle animation bodies: the scale and offset picture
-- family. Each entry maps one producer task kind to its body constructor and
-- reproduces one overlay-07 callback whose native machine owns a fixed
-- internal timeline instead of reading script timing words
-- (battle_anim_move_effects.c and battle_anim_effects.c in the pinned
-- pret/pokeheartgold tree). See Support.lua for the journaled write seams and
-- the lifecycle every body shares.

local Support = require("libs.hgss.src.presentation.sourceTimed.Support")

local ScaleMotion = {}

-- Authored 1.0 in the scene's 8.8 picture affine units (POKEPIC_AFFINEW/H 256).
local AFFINE_ONE = 256

-- Native side sign (BattleAnimUtil_GetBattlerSideSignByMode): the player side
-- reads +1 and the enemy side reads -1, which is the parity of the native
-- battler side type.
---@param context table<string, unknown> occurrence-bound playback context
---@param activation table<string, unknown> combatant and activation pair under siding
---@param kind string task kind under diagnosis
---@return integer native side sign of the moved battler
local function sideSign(context, activation, kind)
  local topology = type(context) == "table" and context.topology or nil
  local candidates = {}
  if type(topology) == "table" then
    candidates[#candidates + 1] = topology.attacker
    local targets = topology.targets
    if type(targets) == "table" then
      for _, target in ipairs(targets) do
        candidates[#candidates + 1] = target
      end
    end
  end
  for _, candidate in ipairs(candidates) do
    if type(candidate) == "table" and candidate.combatant == activation.combatant then
      local sideType = candidate.sideType
      if type(sideType) == "number" and sideType % 1 == 0 and sideType >= 0 and sideType <= 5 then
        return sideType % 2 == 0 and 1 or -1
      end
    end
  end
  error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " resolves the side of the battler it moves", 0)
end

-- The occurrence identity behind the script-staged battler sprite copies:
-- the same launch, packet, and occurrence words the slot staging reads.
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under diagnosis
---@return string occurrence owner key behind the battler sprite slots
local function slotOwnerKey(context, kind)
  local occurrenceId = type(context) == "table" and (context.occurrenceId or context.programKey) or nil
  if
    type(context) ~= "table"
    or type(context.launchId) ~= "string"
    or type(context.packetId) ~= "number"
    or (type(occurrenceId) ~= "number" and type(occurrenceId) ~= "string")
  then
    Support.malformed(kind, "retains source occurrence identity")
  end
  return context.launchId .. ":" .. tostring(context.packetId) .. ":" .. tostring(occurrenceId)
end

-- BattleAnimUtil_GetBattlerType: the native battler type of one presented
-- combatant, read from the occurrence topology.
---@param context table<string, unknown> occurrence-bound playback context
---@param combatant number combatant whose battler type is under reading
---@param kind string task kind under diagnosis
---@return integer native battler type in 0..5
local function battlerType(context, combatant, kind)
  local topology = type(context) == "table" and context.topology or nil
  local candidates = {}
  if type(topology) == "table" then
    candidates[#candidates + 1] = topology.attacker
    local targets = topology.targets
    if type(targets) == "table" then
      for _, target in ipairs(targets) do
        candidates[#candidates + 1] = target
      end
    end
  end
  for _, candidate in ipairs(candidates) do
    if type(candidate) == "table" and candidate.combatant == combatant then
      local sideType = candidate.sideType
      if type(sideType) == "number" and sideType % 1 == 0 and sideType >= 0 and sideType <= 5 then
        return math.floor(sideType)
      end
    end
  end
  error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " resolves the battler type it draws", 0)
end

-- The natives in this family address their own battler
-- (BattleAnimSystem_GetAttacker or GetDefender), so the occurrence's picture
-- on that side is the one the body owns. A produced battlerTarget keeps its
-- word; without one the side resolves the presented activation directly.
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under diagnosis
---@param role string "attacker" or "defender" side the native addresses
---@return table<string, unknown> combatant and activation pair behind the owned picture
local function ownedActivation(args, context, kind, role)
  if args.activation == nil and args.battlerTarget == nil then
    local topology = type(context) == "table" and context.topology or nil
    local battler = nil
    if type(topology) == "table" then
      if role == "attacker" then
        battler = topology.attacker
      else
        local targets = topology.targets
        battler = type(targets) == "table" and targets[1] or nil
      end
    end
    if type(battler) == "table" and type(battler.combatant) == "number" then
      return {
        combatant = battler.combatant,
        activation = battler.activation,
        pictureHeight = battler.pictureHeight,
        shadowHeight = battler.shadowHeight,
      }
    end
    Support.malformed(kind, "addresses a battler picture the occurrence presents")
  end
  return Support.requiredActivation(args, context, kind)
end

-- BattleAnimSystem_GetBattlerHeight: the battler picture inset behind
-- the native scale alignment, resolved from the binding's anchored
-- picture height (Support.pictureInsetFor).
---@param parameters table<string, unknown> compiled parameter record
---@param activation table<string, unknown> resolved picture activation
---@param kind string task kind under diagnosis
---@return integer battler picture inset in pixels
local function pictureInset(parameters, activation, kind)
  return Support.pictureInsetFor(parameters, activation, kind)
end

-- POKEPIC_ZROT is a 16-bit angle index, so a negative signed tilt wraps into
-- the register exactly like the native store.
---@param value integer signed native rotation angle
---@return integer clamped angle index in 0..65535
local function angleIndex(value)
  return Support.clampRotation(value % 65536)
end

---@class SourceTimedScaleValueRamp
---@field value integer current whole native value
---@field stepSize integer whole step per tick
---@field remaining integer ticks left behind the ramp
local ValueRamp = {}
ValueRamp.__index = ValueRamp

-- BattleAnimUtil_InitValueMotion / UpdateValueMotion: the per-tick step is the
-- fixed-point step shifted back down, so the ramp spends its last tick on the
-- endpoint and never overshoots it.
---@param start integer native value at the first tick
---@param finish integer native value after the last tick
---@param ticks integer positive step count
---@return SourceTimedScaleValueRamp whole-value ramp
local function valueRamp(start, finish, ticks)
  assert(type(ticks) == "number" and ticks >= 1, "value ramps name a positive tick count")
  local stepSize =
    math.floor(Support.fxStep(start * Support.FX32_ONE, finish * Support.FX32_ONE, ticks) / Support.FX32_ONE)
  return setmetatable({ value = start, stepSize = stepSize, remaining = ticks }, ValueRamp)
end

---@param self SourceTimedScaleValueRamp ramp under advancement
---@return boolean active true while the ramp had a tick to spend
function ValueRamp:step()
  if self.remaining == 0 then
    return false
  end
  self.value = self.value + self.stepSize
  self.remaining = self.remaining - 1
  return true
end

-- BattleAnimFunc_AttackerRecoilTilt (battle_anim_move_effects.c, selector 9 of
-- gBattleAnimFuncTable): the attacker recoils 32 pixels away from the defender
-- over three ticks, tilts 0xE38 into its own side over eight ticks, waits two,
-- returns over two, holds for 32, untilts over four, and restores the authored
-- X/Y/ZROT on the retirement tick. The native also sets the picture's OAM
-- pivot: YPIVOT 40 and XPIVOT signed by the two battlers' sides, both riding
-- the live picture position, so the tilt turns about that offset pivot.
local RECOIL_PIXELS = -32
local RECOIL_TICKS = 3
local RECOIL_RETURN_TICKS = 2
local TILT_ANGLE = 0xE38
local TILT_TICKS = 8
local TILT_WAIT_TICKS = 2
local TILT_HOLD_TICKS = 32
local UNTILT_TICKS = 4

---@class SourceTimedRecoilTilt
---@field _activation table<string, unknown> attacker picture the tilt owns
---@field _pivotX integer native X pivot behind the live recoil offset
---@field _phase string current native state
---@field _offset SourceTimedLinearMotion horizontal recoil motion
---@field _rotation SourceTimedScaleValueRamp Z-rotation ramp
---@field _timer integer countdown behind the native wait and hold states

-- The source writes the picture position with the re-initialized offset
-- around each recoil leg, so every pose carries the offset pair and the
-- current Z rotation together.
---@param sourceTimedBody SourceTimedBody body under advancement
---@param own SourceTimedRecoilTilt tilt state behind the pose
local function publishRecoilTilt(sourceTimedBody, own)
  sourceTimedBody:publishPicture(own._activation --[[@as table<string, unknown>]], {
    pictureXOffset = Support.clampOffset(own._offset.x),
    pictureYOffset = Support.clampOffset(own._offset.y),
    rotationZ = angleIndex(own._rotation.value),
    pivotX = own._offset.x + own._pivotX,
    pivotY = 40,
  })
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable recoil and tilt task
local function newRecoilTilt(kind, args, context, services)
  Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "attacker")
  local sign = sideSign(context, activation, kind)
  local defender = ownedActivation(args, context, kind, "defender")
  local defenderSign = sideSign(context, defender, kind)
  local pivotX
  if sign == 1 and defenderSign == 1 then
    pivotX = -40
  elseif sign == -1 and defenderSign == -1 then
    pivotX = 40
  else
    pivotX = 40 * defenderSign
  end
  -- The source recoils to -32 pixels and multiplies that step and the rotation
  -- step by BattleAnimUtil_GetBattlerSideSignByMode, so an enemy-side attacker
  -- recoils and tilts the other way.
  local rotation = valueRamp(0, TILT_ANGLE, TILT_TICKS)
  rotation.stepSize = rotation.stepSize * sign
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedRecoilTilt]]
    local phase = own._phase
    if phase == "recoil" then
      if own._offset:step() then
        publishRecoilTilt(self, own)
        return false
      end
      -- RECOIL_TILT_STATE_RECOIL retired: the source re-initializes the
      -- offset motion from its whole-pixel reach back to zero.
      own._offset = Support.linear(own._offset.x, 0, 0, 0, RECOIL_RETURN_TICKS)
      own._phase = "tilt"
      return false
    end
    if phase == "tilt" then
      if own._rotation:step() then
        publishRecoilTilt(self, own)
        return false
      end
      -- RECOIL_TILT_STATE_TILT retired: the untilt ramps from the reached
      -- angle back to zero while the wait counts its two ticks down to -1.
      own._rotation = valueRamp(own._rotation.value, 0, UNTILT_TICKS)
      own._phase = "wait-tilt"
      own._timer = TILT_WAIT_TICKS
      return false
    end
    if phase == "wait-tilt" then
      own._timer = own._timer - 1
      if own._timer < 0 then
        own._phase = "return"
      end
      return false
    end
    if phase == "return" then
      if own._offset:step() then
        publishRecoilTilt(self, own)
        return false
      end
      -- RECOIL_TILT_STATE_RETURN retired: the tilt holds its reached angle
      -- while the source waits out its hold counter.
      own._phase = "hold"
      own._timer = TILT_HOLD_TICKS
      return false
    end
    if phase == "hold" then
      own._timer = own._timer - 1
      if own._timer < 0 then
        own._phase = "untilt"
      end
      return false
    end
    if phase == "untilt" then
      if own._rotation:step() then
        publishRecoilTilt(self, own)
        return false
      end
      own._phase = "finish"
      return false
    end
    -- RECOIL_TILT_STATE_FINISH: the source writes the authored X and Y and a
    -- zero rotation, then destroys its task on this same tick.
    publishRecoilTilt(self, own)
    return true
  end
  return Support.newBody(kind, services, {
    _activation = activation,
    _pivotX = pivotX,
    _phase = "recoil",
    _offset = Support.linear(0, RECOIL_PIXELS * sign, 0, 0, RECOIL_TICKS) --[[@as SourceTimedLinearMotion]],
    _rotation = rotation --[[@as SourceTimedScaleValueRamp]],
    _timer = 0,
  }, advance)
end

ScaleMotion["pokemon-picture-battler-pair-scale-transition"] = newRecoilTilt

-- gBattleAnimAttackerStretchSteps (asm/battle_anim_data.s) holds three
-- BattleAnimScaleStepXY rows in 1/100 scale words, each with its own tick
-- count; BattleAnimFunc_AttackerStretchSteps (battle_anim_move_effects.c,
-- selector 14) starts one row, then writes the affine pair and the
-- scale-aligned picture row until that row's motion exhausts.
local STRETCH_STEPS = {
  { startX = 100, endX = 150, startY = 100, endY = 50, duration = 8 },
  { startX = 150, endX = 50, startY = 50, endY = 150, duration = 8 },
  { startX = 50, endX = 100, startY = 150, endY = 100, duration = 8 },
}

---@class SourceTimedStretchSteps
---@field _activation table<string, unknown> attacker picture the rows own
---@field _inset integer battler picture inset behind the row alignment
---@field _phase string current native state
---@field _row integer next source row behind the run
---@field _motion SourceTimedScaleMotion? row motion under advancement

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable stretch-steps task
local function newStretchSteps(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "attacker")
  local inset = pictureInset(parameters, activation, kind)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedStretchSteps]]
    if own._phase == "start-row" then
      local row = STRETCH_STEPS[own._row]
      own._motion = Support.scaleMotion(row.startX, row.endX, row.startY, row.endY, 100, row.duration)
      own._row = own._row + 1
      own._phase = "step"
      return false
    end
    if own._phase == "done" then
      return true
    end
    if not own._motion:step() then
      own._phase = own._row > #STRETCH_STEPS and "done" or "start-row"
    end
    -- STRETCH_STEPS_STATE_STEP writes the affine pair and the aligned row on
    -- every tick, including the tick the row's scale motion exhausts.
    local motion = own._motion --[[@as SourceTimedScaleMotion]]
    self:publishPicture(own._activation, {
      affineMode = true,
      affineWidth = motion.x,
      affineHeight = motion.y,
      pictureYOffset = Support.alignY(0, own._inset, motion.curY, 0),
    })
    return false
  end
  return Support.newBody(kind, services, {
    _activation = activation,
    _inset = inset,
    _phase = "start-row",
    _row = 1,
    _motion = nil,
  }, advance)
end

ScaleMotion["pokemon-picture-table-driven-position-transition"] = newStretchSteps

-- BattleAnimFunc_AttackerHop (battle_anim_move_effects.c, selector 19) walks
-- the three gBattleAnimAttackerHopScales rows together with the matching
-- gBattleAnimAttackerHopOffsets rows (asm/battle_anim_data.s), three rounds
-- of three legs, then destroys its task. Each leg writes the affine pair and
-- the hop row aligned to the current scale.
local HOP_SCALES = {
  { startX = 100, endX = 120, startY = 100, endY = 80, duration = 5 },
  { startX = 120, endX = 100, startY = 80, endY = 120, duration = 5 },
  { startX = 100, endX = 100, startY = 120, endY = 100, duration = 5 },
}
local HOP_OFFSETS = {
  { startY = 0, endY = 16, duration = 5 },
  { startY = 16, endY = 0, duration = 5 },
  { startY = 0, endY = 0, duration = 5 },
}
local HOP_SCALE_DIVISOR = 100
local HOP_ROUNDS = 3

---@class SourceTimedAttackerHop
---@field _activation table<string, unknown> attacker picture the hop owns
---@field _inset integer battler picture inset behind the row alignment
---@field _phase string current native state
---@field _hop integer next source leg behind the run
---@field _round integer completed source rounds
---@field _scale SourceTimedScaleMotion? leg scale motion under advancement
---@field _row SourceTimedLinearMotion? leg hop motion under advancement

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable attacker-hop task
local function newAttackerHop(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "attacker")
  local inset = pictureInset(parameters, activation, kind)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedAttackerHop]]
    if own._phase == "start-hop" then
      local scale = HOP_SCALES[own._hop]
      local offset = HOP_OFFSETS[own._hop]
      own._scale =
        Support.scaleMotion(scale.startX, scale.endX, scale.startY, scale.endY, HOP_SCALE_DIVISOR, scale.duration)
      own._row = Support.linear(0, 0, offset.startY, offset.endY, offset.duration)
      own._hop = own._hop + 1
      own._phase = "hop"
      return false
    end
    if own._phase == "done" then
      return true
    end
    if own._phase == "round-boundary" then
      -- The native round reset leaves the state at HOP, so one more
      -- exhausted HOP frame writes the held pose before START_HOP
      -- initializes the next round's first leg.
      local scale = own._scale --[[@as SourceTimedScaleMotion]]
      local row = own._row --[[@as SourceTimedLinearMotion]]
      self:publishPicture(own._activation, {
        affineMode = true,
        affineWidth = scale.x,
        affineHeight = scale.y,
        pictureYOffset = Support.alignY(row.y, own._inset, scale.curY, 0),
      })
      own._phase = "start-hop"
      return false
    end
    local done = 0
    local scale = own._scale --[[@as SourceTimedScaleMotion]]
    local row = own._row --[[@as SourceTimedLinearMotion]]
    if not scale:step() then
      done = done + 1
    end
    if not row:step() then
      done = done + 1
    end
    if done >= 2 then
      if own._hop > #HOP_SCALES then
        own._round = own._round + 1
        own._hop = 1
        own._phase = own._round >= HOP_ROUNDS and "done" or "round-boundary"
      else
        own._phase = "start-hop"
      end
    end
    self:publishPicture(own._activation, {
      affineMode = true,
      affineWidth = scale.x,
      affineHeight = scale.y,
      pictureYOffset = Support.alignY(row.y, own._inset, scale.curY, 0),
    })
    return false
  end
  return Support.newBody(kind, services, {
    _activation = activation,
    _inset = inset,
    _phase = "start-hop",
    _hop = 1,
    _round = 0,
    _scale = nil,
    _row = nil,
  }, advance)
end

ScaleMotion["pokemon-picture-repeated-scale-position-transition"] = newAttackerHop

-- BattleAnimFunc_StretchShakeDefender (battle_anim_effects.c, selector 43):
-- one four-tick stretch to 7/10 by 30/10 wrapped in a two-round horizontal
-- shake of two pixels, then the three-tick reciprocal restore, then the
-- authored X, Y and 1.0 affine pair on the retirement tick.
local STRETCH_SHAKE_START_X = 10
local STRETCH_SHAKE_END_X = 7
local STRETCH_SHAKE_START_Y = 10
local STRETCH_SHAKE_END_Y = 30
local STRETCH_SHAKE_DIVISOR = 10
local STRETCH_SHAKE_OUT_TICKS = 4
local STRETCH_SHAKE_BACK_TICKS = 3
local STRETCH_SHAKE_REPEATS = 1
local STRETCH_SHAKE_AMPLITUDE = 2
local STRETCH_SHAKE_INTERVAL = 1
local STRETCH_SHAKE_ROUNDS = 2

---@class SourceTimedStretchShake
---@field _activation table<string, unknown> defender picture the stretch owns
---@field _inset integer battler picture inset behind the row alignment
---@field _phase string current native state
---@field _repeats integer remaining stretch and restore cycles
---@field _shake SourceTimedShake horizontal source shake
---@field _shakeX integer last published shake offset
---@field _motion SourceTimedScaleMotion? leg scale motion under advancement
---@field _affineWidth integer last stepped horizontal scale
---@field _affineHeight integer last stepped vertical scale
---@field _curScaleY integer last stepped vertical scale in fixed point

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable stretch and shake task
local function newStretchShake(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "defender")
  local inset = pictureInset(parameters, activation, kind)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedStretchShake]]
    if own._phase == "stretch-start" then
      own._motion = Support.scaleMotion(
        STRETCH_SHAKE_START_X,
        STRETCH_SHAKE_END_X,
        STRETCH_SHAKE_START_Y,
        STRETCH_SHAKE_END_Y,
        STRETCH_SHAKE_DIVISOR,
        STRETCH_SHAKE_OUT_TICKS
      )
      own._phase = "stretch"
    elseif own._phase == "restore-start" then
      own._motion = Support.scaleMotion(
        STRETCH_SHAKE_END_X,
        STRETCH_SHAKE_START_X,
        STRETCH_SHAKE_END_Y,
        STRETCH_SHAKE_START_Y,
        STRETCH_SHAKE_DIVISOR,
        STRETCH_SHAKE_BACK_TICKS
      )
      own._phase = "restore"
    end
    if own._phase ~= "stretch" and own._phase ~= "restore" then
      -- STRETCH_SHAKE_STATE_END: the source restores the authored X, Y and the
      -- 1.0 affine pair, then destroys its task.
      self:publishPicture(own._activation, {
        affineMode = true,
        affineWidth = AFFINE_ONE,
        affineHeight = AFFINE_ONE,
        pictureXOffset = 0,
        pictureYOffset = 0,
      })
      return true
    end
    if own._shake:step() then
      -- UpdateShakePokepic writes X = x + shake.x and Y = y + shake.y, and the
      -- scale alignment below rewrites Y from the authored row; the source
      -- amplitudes are horizontal only, so the shake publishes as X.
      own._shakeX = own._shake.x
    end
    local motion = own._motion --[[@as SourceTimedScaleMotion]]
    local stepped = motion:step()
    if stepped then
      own._affineWidth = motion.x
      own._affineHeight = motion.y
      own._curScaleY = motion.curY
    end
    self:publishPicture(own._activation, {
      affineMode = true,
      affineWidth = own._affineWidth,
      affineHeight = own._affineHeight,
      pictureXOffset = Support.clampOffset(own._shakeX),
      pictureYOffset = Support.alignY(0, own._inset, own._curScaleY, 0),
    })
    if stepped then
      return false
    end
    if own._phase == "stretch" then
      own._phase = "restore-start"
      return false
    end
    own._repeats = own._repeats - 1
    own._phase = own._repeats <= 0 and "done" or "stretch-start"
    return false
  end
  return Support.newBody(kind, services, {
    _activation = activation,
    _inset = inset,
    _phase = "stretch-start",
    _repeats = STRETCH_SHAKE_REPEATS,
    _shake = Support.shake(STRETCH_SHAKE_AMPLITUDE, 0, STRETCH_SHAKE_INTERVAL, STRETCH_SHAKE_ROUNDS) --[[@as SourceTimedShake]],
    _shakeX = 0,
    _motion = nil,
    _affineWidth = AFFINE_ONE,
    _affineHeight = AFFINE_ONE,
    _curScaleY = AFFINE_ONE,
  }, advance)
end

ScaleMotion["pokemon-picture-reciprocal-position-palette-transition"] = newStretchShake

-- BattleAnimFunc_ShrinkSpriteOnDefender (battle_anim_move_effects.c, selector
-- 58): ten ticks shrinking slot 0 of the defender's script-created battler
-- sprites from 100/100 to 20/100, aligned to the defender picture row, then
-- a tick that hides slots 0 and 1 and destroys the task (the source repeats
-- its second hide and leaves the third copy drawn). The defender picture
-- itself stays at full size throughout.
local SHRINK_START_SCALE = 100
local SHRINK_END_SCALE = 20
local SHRINK_SCALE_DIVISOR = 100
local SHRINK_TICKS = 10

---@class SourceTimedShrinkSprite
---@field _ownerKey string occurrence identity behind the shrinking copies
---@field _inset integer battler picture inset behind the row alignment
---@field _shadowHeight integer defender shadow lift behind the copy row
---@field _motion SourceTimedScaleMotion shrink motion under advancement

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable shrink task
local function newShrinkSprite(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "defender")
  local inset = pictureInset(parameters, activation, kind)
  local shadowHeight = activation.shadowHeight
  if shadowHeight == nil then
    shadowHeight = 0
  end
  if type(shadowHeight) ~= "number" or shadowHeight % 1 ~= 0 or shadowHeight < 0 then
    Support.malformed(kind, "carries its battler shadow height as a non-negative whole word")
  end
  local ownerKey = slotOwnerKey(context, kind)
  local defenderType = battlerType(context, activation.combatant --[[@as number]], kind)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedShrinkSprite]]
    local scene = self:scene()
    if not own._motion:step() then
      -- The exhausted frame hides slots 0 and 1 and destroys the task; the
      -- source repeats the second hide and never hides slot 2.
      scene.setAnimationSpriteDrawFlag(scene, 0, false)
      scene.setAnimationSpriteDrawFlag(scene, 1, false)
      return true
    end
    self:drawBattlerSprites()
    scene.setBattlerSpriteScale(scene, own._ownerKey, 0, own._motion.x, own._motion.y)
    -- The copy's base row sits a shadow height above the picture row the
    -- source aligns from, so the offset gains that lift.
    scene.applyBattlerSpriteOffset(
      scene,
      own._ownerKey,
      0,
      0,
      Support.clampOffset(own._shadowHeight + Support.alignY(0, own._inset, own._motion.curY, 0))
    )
    return false
  end
  local scene = Support.checkScene(services, kind)
  for _, name in ipairs({
    "setBattlerSpriteScale",
    "applyBattlerSpriteOffset",
    "setAnimationSpritePriority",
    "setAnimationSpriteDrawPriority",
    "setAnimationSpriteDrawFlag",
  }) do
    if type(scene[name]) ~= "function" then
      Support.malformed(kind, "needs its scene " .. name .. " seam")
    end
  end
  local body = Support.newBody(kind, services, {
    _ownerKey = ownerKey,
    _inset = inset,
    _shadowHeight = shadowHeight,
    _motion = Support.scaleMotion(
      SHRINK_START_SCALE,
      SHRINK_END_SCALE,
      SHRINK_START_SCALE,
      SHRINK_END_SCALE,
      SHRINK_SCALE_DIVISOR,
      SHRINK_TICKS
    ) --[[@as SourceTimedScaleMotion]],
  }, advance)
  -- Every copy sits at the base OAM priority; the draw list order follows
  -- the defender's battler type.
  local drawPriorities = (defenderType == 1 or defenderType == 2) and { 30, 50, 70 } or { 60, 70, 50 }
  for slot = 0, 2 do
    scene.setAnimationSpritePriority(scene, slot, 1)
    scene.setAnimationSpriteDrawPriority(scene, slot, drawPriorities[slot + 1])
  end
  return body
end

ScaleMotion["pokemon-picture-three-sprite-position-wave-transition"] = newShrinkSprite

-- BattleAnimFunc_SquashSprite (battle_anim_move_effects.c, selector 70) runs
-- its first machine frame inside the callback (BattleAnim_CreateTaskAndRun):
-- fifteen frames raise reg_G2_BLDALPHA from 0/15 to 15/0 while slots 0 and 2
-- palette-blend toward white, five frames squash slot 0 to 1.8 by 0.2 before
-- the fifth hides it (the float32 height step lands just above the 0.2 hide
-- threshold on the fourth frame), then the source frees both palette blends
-- and slot 2 blends back from white before the task destroys itself. Slot 0
-- stands 32 pixels beside the attacker on the defender-height row; its OAM
-- mode is never touched here.
local SQUASH_BLEND_TICKS = 15
local SQUASH_SQUASH_TICKS = 5
local SQUASH_SCALE_STEP = 0.2
local SQUASH_START_EVA = 0
local SQUASH_START_EVB = 15
local SQUASH_PALETTE_LEVELS = 15
local SQUASH_PALETTE_TICKS = 16
local SQUASH_PALETTE_COLOR = 0x7FFF -- RGB_WHITE as a native RGB555 word
local SQUASH_SIDE_OFFSET = 32
local SQUASH_START_BLEND_FRAME = SQUASH_BLEND_TICKS + SQUASH_SQUASH_TICKS + 1
local SQUASH_RETIRE_FRAME = SQUASH_START_BLEND_FRAME + SQUASH_PALETTE_TICKS + 1

---@class SourceTimedSquashSprite
---@field _ownerKey string occurrence identity behind the squashing copies
---@field _offsetX integer slot 0 column offset beside the attacker
---@field _offsetY integer slot 0 row offset from the copy base row
---@field _frame integer native machine frame reached
---@field _eva integer current source sprite alpha weight
---@field _evb integer current source background alpha weight
---@field _palette integer current source white blend level of slot 0
---@field _palette2 integer current source white blend level of slot 2
---@field _affineWidth integer last stepped horizontal scale
---@field _affineHeight integer last stepped vertical scale

-- Writes slot 0's authored copy pose (scale beside the attacker) and both
-- copies' white palette levels for this frame. The blend keeps its register
-- pair while the squash frames run, exactly like the untouched hardware
-- register.
---@param sourceTimedBody SourceTimedBody body under publication
---@param own SourceTimedSquashSprite run state behind the pose
local function publishSquash(sourceTimedBody, own)
  local scene = sourceTimedBody:scene()
  scene.setBattlerSpriteScale(scene, own._ownerKey, 0, own._affineWidth, own._affineHeight)
  scene.applyBattlerSpriteOffset(scene, own._ownerKey, 0, own._offsetX, own._offsetY)
  scene.setAnimationSpritePaletteBlend(scene, 0, Support.clampLevel(own._palette), SQUASH_PALETTE_COLOR)
  scene.setAnimationSpritePaletteBlend(scene, 2, Support.clampLevel(own._palette2), SQUASH_PALETTE_COLOR)
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable squash task
local function newSquashSprite(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "attacker")
  local defender = Support.requiredActivation({ battlerTarget = "target" }, context, kind)
  local defenderHeight = Support.pictureInsetFor(parameters, defender, kind)
  local shadowHeight = activation.shadowHeight
  if shadowHeight == nil then
    shadowHeight = 0
  end
  if type(shadowHeight) ~= "number" or shadowHeight % 1 ~= 0 or shadowHeight < 0 then
    Support.malformed(kind, "carries its battler shadow height as a non-negative whole word")
  end
  local ownerKey = slotOwnerKey(context, kind)
  -- The side sign is +1 on the player side and -1 on the enemy side, so the
  -- -32 pixel source offset lands beside the attacker on its far side. The
  -- copy row is the attacker type row plus the defender height, which is
  -- the defender height plus the attacker shadow lift over the copy base.
  local sign = sideSign(context, activation, kind)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedSquashSprite]]
    own._frame = own._frame + 1
    local frame = own._frame
    if frame <= SQUASH_BLEND_TICKS then
      own._eva = own._eva + 1
      own._evb = own._evb - 1
      own._palette = math.min(SQUASH_PALETTE_LEVELS, frame - 1)
      own._palette2 = own._palette
      self:writeScalar({ blendCoefficientA = own._eva, blendCoefficientB = own._evb })
      self:drawBattlerSprites()
      publishSquash(self, own)
      return false
    end
    local squashFrame = frame - SQUASH_BLEND_TICKS
    if squashFrame <= SQUASH_SQUASH_TICKS then
      own._palette = SQUASH_PALETTE_LEVELS
      own._palette2 = SQUASH_PALETTE_LEVELS
      self:drawBattlerSprites()
      if squashFrame == SQUASH_SQUASH_TICKS then
        publishSquash(self, own)
        local scene = self:scene()
        scene.setAnimationSpriteDrawFlag(scene, 0, false)
        return false
      end
      own._affineWidth = math.floor((1 + SQUASH_SCALE_STEP * squashFrame) * 256)
      own._affineHeight = math.floor((1 - SQUASH_SCALE_STEP * squashFrame) * 256)
      publishSquash(self, own)
      return false
    end
    if frame < SQUASH_RETIRE_FRAME then
      -- SQUASH_SPRITE_STATE_START_BLEND frees both blends and starts the
      -- reverse blend on slot 2; WAIT_BLEND then walks it back to authored.
      self:drawBattlerSprites()
      own._palette2 = math.max(0, SQUASH_PALETTE_LEVELS - (frame - SQUASH_START_BLEND_FRAME))
      publishSquash(self, own)
      return false
    end
    return true
  end
  local scene = Support.checkScene(services, kind)
  for _, name in ipairs({
    "setBattlerSpriteScale",
    "applyBattlerSpriteOffset",
    "setAnimationSpritePriority",
    "setAnimationSpriteDrawPriority",
    "setAnimationSpriteDrawFlag",
    "setAnimationSpritePaletteBlend",
  }) do
    if type(scene[name]) ~= "function" then
      Support.malformed(kind, "needs its scene " .. name .. " seam")
    end
  end
  local body = Support.newBody(kind, services, {
    _ownerKey = ownerKey,
    _offsetX = -SQUASH_SIDE_OFFSET * sign,
    _offsetY = defenderHeight + shadowHeight,
    _frame = 0,
    _eva = SQUASH_START_EVA,
    _evb = SQUASH_START_EVB,
    _palette = 0,
    _palette2 = 0,
    _affineWidth = AFFINE_ONE,
    _affineHeight = AFFINE_ONE,
  }, advance)
  -- Slot 0 heads the draw list at the attacker-side OAM priority, drawn.
  scene.setAnimationSpritePriority(scene, 0, sign > 0 and 1 or 2)
  scene.setAnimationSpriteDrawPriority(scene, 0, 0)
  scene.setAnimationSpriteDrawFlag(scene, 0, true)
  advance(body)
  return body
end

ScaleMotion["pokemon-picture-affine-blend-palette-transition"] = newSquashSprite

-- BattleAnimFunc_ShakeAndScaleBattler (battle_anim_funcs.c, selector 53):
-- the attacker scales from 100/100 to the first scale word while the
-- two-pixel shake (BattleAnimUtil_InitShake(2, 0, 0, 10)) adds into its X
-- every tick, then the task spends one transition tick, counts its u8 delay
-- (the tick after it re-initializes the second leg without a write), scales
-- from the first word to the second, spends one transition tick, writes the
-- authored scale and row, and destroys itself on the next tick. Every scale
-- write realigns the row from the picture's base Y. The native never restores
-- the accumulated shake X; the scene drops it with the rest of the owned
-- overlay when the task retires.
local SHAKE_SCALE_DIVISOR = 100
local SHAKE_SCALE_AMPLITUDE = 2
local SHAKE_SCALE_INTERVAL = 0
local SHAKE_SCALE_ROUNDS = 10

---@class SourceTimedShakeAndScale
---@field _activation table<string, unknown> attacker picture the run owns
---@field _inset integer battler picture inset behind the row alignment
---@field _phase string current native state
---@field _motion SourceTimedScaleMotion current leg scale motion
---@field _shake SourceTimedShake horizontal source shake
---@field _shakeX integer shake offset accumulated into the picture X
---@field _timer integer delay ticks counted
---@field _delay integer delay ticks before the second leg
---@field _firstScale integer second leg start scale word
---@field _secondScale integer second leg end scale word
---@field _secondTicks integer second leg tick count

---@param parameters table<string, unknown> compiled parameter record
---@param field string parameter under validation
---@param min integer smallest admitted word
---@param max integer largest admitted word
---@param kind string task kind under diagnosis
---@return integer validated word
local function boundedWord(parameters, field, min, max, kind)
  local value = parameters[field]
  if type(value) ~= "number" or value % 1 ~= 0 or value < min or value > max then
    Support.malformed(kind, "carries " .. field .. " as a whole word in " .. min .. ".." .. max)
  end
  return value --[[@as integer]]
end

---@param sourceTimedBody SourceTimedBody body under publication
---@param own SourceTimedShakeAndScale run state behind the pose
---@param width integer horizontal 1/256 scale
---@param height integer vertical 1/256 scale
---@param rowOffset integer aligned picture row offset
local function publishShakeAndScale(sourceTimedBody, own, width, height, rowOffset)
  sourceTimedBody:publishPicture(own._activation, {
    affineMode = true,
    affineWidth = width,
    affineHeight = height,
    pictureXOffset = Support.clampOffset(own._shakeX),
    pictureYOffset = rowOffset,
  })
end

---@param sourceTimedBody SourceTimedBody body under publication
---@param own SourceTimedShakeAndScale run state behind the pose
local function publishScaleStep(sourceTimedBody, own)
  local motion = own._motion
  publishShakeAndScale(sourceTimedBody, own, motion.x, motion.y, Support.alignY(0, own._inset, motion.curY, 0))
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable shake and scale task
local function newShakeAndScale(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local firstScale = boundedWord(parameters, "firstScale", -0x8000, 0x7FFF, kind)
  local secondScale = boundedWord(parameters, "secondScale", -0x8000, 0x7FFF, kind)
  local firstTicks = boundedWord(parameters, "firstDurationTicks", 1, 0xFFFFFFFF, kind)
  local secondTicks = boundedWord(parameters, "secondDurationTicks", 1, 0xFFFFFFFF, kind)
  local delay = boundedWord(parameters, "phaseDelayTicks", 0, 0xFF, kind)
  local activation = ownedActivation(args, context, kind, "attacker")
  local inset = pictureInset(parameters, activation, kind)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedShakeAndScale]]
    local phase = own._phase
    if phase == "shake" then
      if not own._motion:step() then
        own._phase = "delay"
        return false
      end
      own._shake:step()
      own._shakeX = own._shakeX + own._shake.x
      publishScaleStep(self, own)
      return false
    end
    if phase == "delay" then
      own._timer = own._timer + 1
      if own._timer <= own._delay then
        return false
      end
      own._motion = Support.scaleMotion(
        own._firstScale,
        own._secondScale,
        own._firstScale,
        own._secondScale,
        SHAKE_SCALE_DIVISOR,
        own._secondTicks
      )
      own._phase = "scale"
      return false
    end
    if phase == "scale" then
      if own._motion:step() then
        publishScaleStep(self, own)
      else
        own._phase = "restore"
      end
      return false
    end
    if phase == "restore" then
      -- SHAKE_SCALE_STATE_RESTORE steps the exhausted second leg, which
      -- reports done at once, so the source writes the authored scale and
      -- base Y on this tick. The accumulated shake X stays in POKEPIC_X
      -- natively, so the restored pose persists past completion.
      self._persist = true
      publishShakeAndScale(self, own, AFFINE_ONE, AFFINE_ONE, 0)
      own._phase = "destroy"
      return false
    end
    return true
  end
  return Support.newBody(kind, services, {
    _activation = activation,
    _occurrenceKey = context.occurrenceKey,
    _inset = inset,
    _phase = "shake",
    _motion = Support.scaleMotion(100, firstScale, 100, firstScale, SHAKE_SCALE_DIVISOR, firstTicks),
    _shake = Support.shake(SHAKE_SCALE_AMPLITUDE, 0, SHAKE_SCALE_INTERVAL, SHAKE_SCALE_ROUNDS),
    _shakeX = 0,
    _timer = 0,
    _delay = delay,
    _firstScale = firstScale,
    _secondScale = secondScale,
    _secondTicks = secondTicks,
  }, advance)
end

-- BattleAnimFunc_StretchBattler (battle_anim_funcs.c, selector 42):
-- BattleAnim_CreateTaskAndRun runs the first START_STRETCH frame inside
-- the callback, applying the first anisotropic X/Y scale step. Each leg
-- steps the fixed-point scale motion; successful stretch/restore steps
-- align the picture bottom, exhausted legs transition without writing,
-- hold frames drain before the restore leg, and the low-word count
-- repeats stretch/restore before the terminal affine reset.
---@class SourceTimedStretchBattler
---@field _activation table<string, unknown> picture activation the stretch owns
---@field _inset integer shadow inset behind the row alignment
---@field _baseY integer picture Y offset captured at construction
---@field _phase string current native state
---@field _startX integer start horizontal scale word
---@field _endX integer end horizontal scale word
---@field _startY integer start vertical scale word
---@field _endY integer end vertical scale word
---@field _divisor integer source scale divisor
---@field _count integer remaining stretch/restore cycles
---@field _holdFrames integer remaining hold frames before restore
---@field _stretchTicks integer stretch leg step count
---@field _restoreTicks integer restore leg step count
---@field _motion SourceTimedScaleMotion? current leg fixed-point motion
---@field _alignedY integer last scale-aligned picture row offset

---@param sourceTimedBody SourceTimedBody body under publication
---@param own SourceTimedStretchBattler run state behind the pose
local function publishStretchBattler(sourceTimedBody, own)
  local motion = own._motion --[[@as SourceTimedScaleMotion]]
  sourceTimedBody:publishPicture(own._activation --[[@as table<string, unknown>]], {
    affineMode = true,
    affineWidth = motion.x,
    affineHeight = motion.y,
    pictureYOffset = own._alignedY,
  })
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable stretch-battler task
local function newStretchBattler(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local startX = boundedWord(parameters, "startScaleX", -0x8000, 0x7FFF, kind)
  local endX = boundedWord(parameters, "endScaleX", -0x8000, 0x7FFF, kind)
  local startY = boundedWord(parameters, "startScaleY", -0x8000, 0x7FFF, kind)
  local endY = boundedWord(parameters, "endScaleY", -0x8000, 0x7FFF, kind)
  local divisor = boundedWord(parameters, "scaleDivisor", -0x8000, 0x7FFF, kind)
  if divisor == 0 then
    Support.malformed(kind, "carries a nonzero scale divisor")
  end
  local cycleCount = boundedWord(parameters, "cycleCount", 0, 0xFFFF, kind)
  local holdTicks = boundedWord(parameters, "holdTicks", 0, 0xFFFF, kind)
  local stretchTicks = boundedWord(parameters, "stretchTicks", 0, 0xFFFF, kind)
  local restoreTicks = boundedWord(parameters, "restoreTicks", 0, 0xFFFF, kind)
  local activation = Support.requiredActivation(args, context, kind)
  local shadowHeight = activation.shadowHeight
  if shadowHeight == nil then
    shadowHeight = 0
  end
  if type(shadowHeight) ~= "number" or shadowHeight % 1 ~= 0 or shadowHeight < 0 then
    Support.malformed(kind, "carries its battler shadow height as a non-negative whole word")
  end
  local inset = shadowHeight + 16
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedStretchBattler]]
    local phase = own._phase
    if phase == "start-stretch" then
      own._motion = own._stretchTicks > 0
          and Support.scaleMotion(own._startX, own._endX, own._startY, own._endY, own._divisor, own._stretchTicks)
        or nil
      if own._motion ~= nil and own._motion:step() then
        -- The native first step runs the uniform updater, which advances
        -- the Y scale by the X step; every later stretch step is exact.
        local motion = own._motion --[[@as SourceTimedScaleMotion]]
        motion.curY = motion.curY - motion.stepY + motion.stepX
        motion.y = math.floor(motion.curY / Support.FX32_ONE)
        publishStretchBattler(self, own)
      end
      own._phase = "stretch"
      return false
    end
    if phase == "stretch" then
      if own._motion ~= nil and own._motion:step() then
        own._alignedY = Support.alignY(own._baseY, own._inset, own._motion.curY, 0)
        publishStretchBattler(self, own)
      else
        own._phase = "hold"
      end
      return false
    end
    if phase == "hold" then
      if own._holdFrames > 0 then
        own._holdFrames = own._holdFrames - 1
        return false
      end
      own._phase = "start-restore"
    end
    if own._phase == "start-restore" then
      own._motion = own._restoreTicks > 0
          and Support.scaleMotion(own._endX, own._startX, own._endY, own._startY, own._divisor, own._restoreTicks)
        or nil
      if own._motion ~= nil and own._motion:step() then
        publishStretchBattler(self, own)
      end
      own._phase = "restore"
      return false
    end
    if own._phase == "restore" then
      if own._motion ~= nil and own._motion:step() then
        own._alignedY = Support.alignY(own._baseY, own._inset, own._motion.curY, 0)
        publishStretchBattler(self, own)
        return false
      end
      own._count = own._count - 1
      own._phase = own._count <= 0 and "end" or "start-stretch"
      return false
    end
    -- END resets the affine pair to authored 1.0 and frees the task;
    -- dropping the owned overlay restores that authored presentation.
    return true
  end
  local body = Support.newBody(kind, services, {
    _activation = activation,
    _inset = inset,
    _phase = "start-stretch",
    _startX = startX,
    _endX = endX,
    _startY = startY,
    _endY = endY,
    _divisor = divisor,
    _count = cycleCount,
    _holdFrames = holdTicks,
    _stretchTicks = stretchTicks,
    _restoreTicks = restoreTicks,
    _motion = nil,
    _baseY = 0,
    _alignedY = 0,
  }, advance)
  local present = body:scene():pictureState(activation)
  if type(present) == "table" and type(present.pictureYOffset) == "number" then
    local own = body --[[@as SourceTimedStretchBattler]]
    own._baseY = math.floor(present.pictureYOffset)
    own._alignedY = own._baseY
  end
  -- BattleAnim_CreateTaskAndRun executes the initial START_STRETCH frame
  -- inside the callback rather than on the first scheduled tick.
  advance(body)
  return body
end

ScaleMotion["pokemon-picture-stretch-battler-transition"] = newStretchBattler

ScaleMotion["pokemon-picture-two-phase-scale-transition"] = newShakeAndScale

return ScaleMotion
