-- Source-timed native battle animation bodies: the shake and palette family.
-- Each entry maps one producer task kind to its body constructor and
-- reproduces one overlay-07 callback whose native machine owns a fixed
-- internal timeline instead of reading script timing words
-- (battle_anim_effects.c and battle_anim_move_effects.c in the pinned
-- pret/pokeheartgold tree). See Support.lua for the journaled write seams and
-- the lifecycle every body shares.

local Support = require("libs.hgss.src.presentation.sourceTimed.Support")

local ShakeAndPalette = {}

-- The natives in this family address their own battler
-- (BattleAnimSystem_GetAttacker or GetDefender), so the occurrence's picture
-- on that side is the one the body owns. A produced battlerTarget keeps its
-- word; without one the side resolves the presented activation directly, and
-- the producer lowers no battler target for these selectors.
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under diagnosis
---@param role string "attacker" or "defender" side the native addresses
---@return table<string, unknown> combatant and activation pair behind the owned picture
local function ownedActivation(args, context, kind, role)
  if args.activation ~= nil or args.battlerTarget ~= nil then
    return Support.requiredActivation(args, context, kind)
  end
  local battlerTarget = role == "attacker" and "attacker" or "target"
  return Support.requiredActivation({ battlerTarget = battlerTarget }, context, kind)
end

-- BattleAnimUtil_GetBattlerType: the native battler type of one presented
-- combatant, read from the occurrence topology.
---@param context table<string, unknown> occurrence-bound playback context
---@param combatant number combatant whose battler type is under reading
---@param kind string task kind under diagnosis
---@param detail string diagnosis when the occurrence does not present that side
---@return integer native battler type in 0..5
local function battlerType(context, combatant, kind, detail)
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
    -- Partner and across battlers the role sets address are not
    -- occurrence attacker/targets; the ordered source battlers
    -- present every live slot's native type.
    local sources = type(context.sourceBattlers) == "table" and context.sourceBattlers or topology.sourceBattlers
    if type(sources) == "table" then
      for _, candidate in ipairs(sources) do
        candidates[#candidates + 1] = candidate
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
  error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " " .. detail, 0)
end

-- BattleAnimUtil_GetBattlerSideSignByMode: the player side reads +1 and the
-- enemy side reads -1, which is the parity of the native battler side type.
---@param context table<string, unknown> occurrence-bound playback context
---@param activation table<string, unknown> combatant and activation pair under siding
---@param kind string task kind under diagnosis
---@return integer native side sign of the addressed battler
local function sideSign(context, activation, kind)
  local sideType = battlerType(context, activation.combatant, kind, "resolves the side of the battler it flashes")
  return sideType % 2 == 0 and 1 or -1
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

-- Pokepic_StartPaletteFade and the PokepicManager palette step
-- (src/pokepic.c, PokepicManager run of drawParam.fadeCur): a fade keeps its
-- current and end coefficient plus a per-step delay, the manager blends one
-- coefficient per frame and clears the fade-active flag on the frame that
-- shows the end coefficient. The battle animation tick and that manager frame
-- advance together, so a fade started on a tick shows its first coefficient
-- on that same tick.
---@class SourceTimedPaletteFade
---@field current integer coefficient the next tick shows
---@field finish integer end coefficient
---@field targetColor integer native RGB555 blend target
---@field active boolean the manager still walks the fade
---@field delayCounter integer draws left before the coefficient walks
---@field delayLength integer draws the coefficient holds (frames per step)
---@field shown integer coefficient the manager last blended
local PaletteFade = {}
PaletteFade.__index = PaletteFade

---@param start integer first coefficient
---@param finish integer end coefficient
---@param targetColor integer native RGB555 blend target
---@param framesPer integer? draws each coefficient holds before walking
---@return SourceTimedPaletteFade fade record
local function paletteFade(start, finish, targetColor, framesPer)
  return setmetatable({
    current = math.floor(start),
    finish = math.floor(finish),
    targetColor = targetColor,
    active = true,
    delayCounter = 0,
    delayLength = math.floor(framesPer or 0),
    shown = math.floor(start),
  }, PaletteFade)
end

-- One manager frame: reports the coefficient this tick shows and walks the
-- fade toward its end, holding each coefficient for framesPer+1 draws.
---@return integer shown coefficient applied on this tick
function PaletteFade:step()
  if not self.active then
    return self.shown
  end
  if self.delayCounter > 0 then
    self.delayCounter = self.delayCounter - 1
    return self.shown
  end
  self.shown = self.current
  self.delayCounter = self.delayLength
  if self.shown == self.finish then
    self.active = false
  elseif self.shown > self.finish then
    self.current = self.shown - 1
  else
    self.current = self.shown + 1
  end
  return self.shown
end

-- The scene palette-fade record for the presented picture. The body owns
-- the coefficient walk, so the scene blends the shown coefficient every frame.
---@param shown integer coefficient applied on this tick
---@return table<string, unknown> palette fade overlay
function PaletteFade:record(shown)
  return {
    start = Support.clampLevel(shown),
    finish = Support.clampLevel(self.finish),
    framesPer = 0,
    targetColor = self.targetColor,
  }
end

-- BattleAnimFunc_AttackerPulseWhite (battle_anim_move_effects.c, selector 13
-- of gBattleAnimFuncTable) reads gBattleAnimPulseWhiteSteps
-- (asm/battle_anim_data.s): two BattleAnimScaleStep rows, 100 -> 115 and
-- 115 -> 100 in 1/100 scale words over six ticks each, each wrapped in a
-- six-coefficient white palette fade in the opposite direction.
local PULSE_WHITE_STEPS = {
  { start = 100, finish = 115, ticks = 6 },
  { start = 115, finish = 100, ticks = 6 },
}
local PULSE_WHITE_SCALE_DIVISOR = 100
local PULSE_WHITE_FADE_LEVEL = 6
local PULSE_WHITE_TARGET_COLOR = 0x7FFF -- RGB_WHITE as a native RGB555 word
local PULSE_WHITE_ROUNDS = 4

---@class SourceTimedPalettePulse
---@field _activation table<string, unknown> attacker picture the pulse owns
---@field _phase string current native state
---@field _whitened integer next gBattleAnimPulseWhiteSteps row, 0 or 1
---@field _count integer pulses started so far
---@field _motion SourceTimedScaleMotion? pulse scale motion under advancement
---@field _fade SourceTimedPaletteFade? white palette fade under advancement

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable palette pulse task
local function newPalettePulse(kind, args, context, services)
  Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "attacker")
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedPalettePulse]]
    if own._phase == "start-pulse" then
      local row = PULSE_WHITE_STEPS[own._whitened + 1]
      own._motion =
        Support.scaleMotion(row.start, row.finish, row.start, row.finish, PULSE_WHITE_SCALE_DIVISOR, row.ticks)
      local whitening = own._whitened == 0
      own._fade = paletteFade(
        whitening and 0 or PULSE_WHITE_FADE_LEVEL,
        whitening and PULSE_WHITE_FADE_LEVEL or 0,
        PULSE_WHITE_TARGET_COLOR
      )
      own._whitened = whitening and 1 or 0
      own._count = own._count + 1
      own._phase = "pulse"
      -- The manager applies the started fade on this frame, and the machine
      -- writes no picture attributes on its initialization frame.
      own._fade:step()
      return false
    end
    if own._phase == "done" then
      -- PULSE_WHITE_STATE_PULSE retired after the fourth pulse: the source's
      -- default case destroys the task.
      return true
    end
    -- PULSE_WHITE_STATE_PULSE: every tick writes the affine pair, including
    -- the frame the scale motion and the palette fade have both finished.
    local stepped = own._motion:step()
    local shown = own._fade:step()
    if not stepped and not own._fade.active then
      own._phase = own._count < PULSE_WHITE_ROUNDS and "start-pulse" or "done"
    end
    self:publishPicture(own._activation, {
      affineMode = true,
      affineWidth = own._motion.x,
      affineHeight = own._motion.y,
      paletteFade = own._fade:record(shown),
    })
    return false
  end
  return Support.newBody(kind, services, {
    _activation = activation,
    _phase = "start-pulse",
    _whitened = 0,
    _count = 0,
    _motion = nil,
    _fade = nil,
  }, advance)
end

ShakeAndPalette["pokemon-picture-palette-pulse-position-transition"] = newPalettePulse

-- BattleAnimFunc_FadeInShrinkSprite (battle_anim_effects.c, selector 17). The
-- callback starts an eight-tick value motion 0 -> 16 and its opening
-- reg_G2_BLDALPHA pair 0/31, then the task walks the pair to 16/15 over eight
-- ticks, holds it thirty-three ticks, shrinks the copy from 14/10 to 10/10
-- over eight ticks, and destroys itself one frame after the exhausted scale
-- frame hides the copy. The shifted subject is a script-created battler
-- sprite copy (BattleAnimSystem_GetBattlerSprite slot 0, made by the effect
-- script): the callback puts it in XLU OAM mode at priority 1 and draw
-- priority 100, and the task draws the battler sprite manager every frame
-- while the copy fades and shrinks over the untouched attacker picture.
local FADE_SHRINK_BLEND_LEVEL = 16
local FADE_SHRINK_BLEND_TICKS = 8
local FADE_SHRINK_BLEND_BACKGROUND = 31 -- BattleAnimUtil_SetBlendWithBattleBg(0, 31)
local FADE_SHRINK_HOLD_LIMIT = 32
local FADE_SHRINK_START_SCALE = 14
local FADE_SHRINK_END_SCALE = 10
local FADE_SHRINK_SCALE_DIVISOR = 10
local FADE_SHRINK_SCALE_TICKS = 8

---@class SourceTimedFadeShrinkSprite
---@field _ownerKey string occurrence identity behind the shrinking copy
---@field _phase string current native state
---@field _blendCurrent integer fixed-point current blend coefficient
---@field _blendValue integer whole current sprite alpha weight
---@field _blendStep integer fixed-point blend coefficient step
---@field _blendTicks integer value-motion ticks left
---@field _timer integer hold frames spent
---@field _scale SourceTimedScaleMotion? shrink leg under advancement

-- reg_G2_BLDALPHA = value | ((31 - value) << 8): the sprite weight rises as
-- the battlefield weight falls.
---@param sourceTimedBody SourceTimedBody body under publication
---@param own SourceTimedFadeShrinkSprite run state behind the register write
local function publishFadeShrinkBlend(sourceTimedBody, own)
  sourceTimedBody:writeScalar({
    blendCoefficientA = own._blendValue,
    blendCoefficientB = FADE_SHRINK_BLEND_BACKGROUND - own._blendValue,
  })
end

---@param sourceTimedBody SourceTimedBody body under publication
---@param own SourceTimedFadeShrinkSprite run state behind the pose
local function publishFadeShrinkScale(sourceTimedBody, own)
  local scale = own._scale --[[@as SourceTimedScaleMotion]]
  local scene = sourceTimedBody:scene()
  scene.setBattlerSpriteScale(scene, own._ownerKey, 0, scale.x, scale.y)
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable fade-in and shrink task
local function newFadeShrinkSprite(kind, args, context, services)
  Support.parameters(args, kind)
  ownedActivation(args, context, kind, "attacker")
  local ownerKey = slotOwnerKey(context, kind)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedFadeShrinkSprite]]
    local phase = own._phase
    if phase ~= "done" then
      self:drawBattlerSprites()
    end
    if self:ticks() == 1 then
      -- A copy the script stages after the callback takes the callback's
      -- XLU mode and opening scale on the task's first frame.
      local scene = self:scene()
      scene.setBattlerSpriteOamMode(scene, own._ownerKey, 0, "translucent")
      publishFadeShrinkScale(self, own)
    end
    if phase == "fade-in" then
      -- FADE_SHRINK_STATE_FADE_IN: BattleAnimUtil_UpdateValueMotionFx then the
      -- untouched register pair on the frame the motion exhausts.
      local active = own._blendTicks ~= 0
      if active then
        own._blendCurrent = own._blendCurrent + own._blendStep
        own._blendValue = math.floor(own._blendCurrent / Support.FX32_ONE)
        own._blendTicks = own._blendTicks - 1
      end
      publishFadeShrinkBlend(self, own)
      if not active then
        own._phase = "hold"
        own._timer = 0
      end
      return false
    end
    if phase == "hold" then
      -- FADE_SHRINK_STATE_HOLD: thirty-three frames without a write.
      own._timer = own._timer + 1
      if own._timer > FADE_SHRINK_HOLD_LIMIT then
        own._phase = "shrink"
      end
      return false
    end
    if phase == "shrink" then
      local stepped = own._scale:step()
      -- FADE_SHRINK_STATE_SHRINK writes the copy's affine scale on every
      -- shrink frame, including the exhausted frame that then hides it.
      publishFadeShrinkScale(self, own)
      if not stepped then
        local scene = self:scene()
        scene.setAnimationSpriteDrawFlag(scene, 0, false)
        own._phase = "done"
      end
      return false
    end
    -- FADE_SHRINK_STATE_END: the source destroys its task.
    return true
  end
  local body = Support.newBody(kind, services, {
    _ownerKey = ownerKey,
    _phase = "fade-in",
    _blendCurrent = 0,
    _blendValue = 0,
    _blendStep = Support.fxStep(0, FADE_SHRINK_BLEND_LEVEL * Support.FX32_ONE, FADE_SHRINK_BLEND_TICKS),
    _blendTicks = FADE_SHRINK_BLEND_TICKS,
    _timer = 0,
    _scale = Support.scaleMotion(
      FADE_SHRINK_START_SCALE,
      FADE_SHRINK_END_SCALE,
      FADE_SHRINK_START_SCALE,
      FADE_SHRINK_END_SCALE,
      FADE_SHRINK_SCALE_DIVISOR,
      FADE_SHRINK_SCALE_TICKS
    ) --[[@as SourceTimedScaleMotion]],
  }, advance)
  local scene = body:scene()
  for _, name in ipairs({
    "setBattlerSpriteScale",
    "setBattlerSpriteOamMode",
    "setAnimationSpritePriority",
    "setAnimationSpriteDrawPriority",
    "setAnimationSpriteDrawFlag",
  }) do
    if type(scene[name]) ~= "function" then
      Support.malformed(kind, "needs its scene " .. name .. " seam")
    end
  end
  scene.setBattlerSpriteOamMode(scene, ownerKey, 0, "translucent")
  scene.setAnimationSpritePriority(scene, 0, 1)
  scene.setAnimationSpriteDrawPriority(scene, 0, 100)
  -- The callback writes the copy's opening 14/10 affine scale and its 0/31
  -- blend pair itself, before its task starts, and that pose is the one the
  -- shrink leg walks from.
  publishFadeShrinkScale(body, body --[[@as SourceTimedFadeShrinkSprite]])
  body:writeScalar({ blendCoefficientA = 0, blendCoefficientB = FADE_SHRINK_BLEND_BACKGROUND })
  return body
end

ShakeAndPalette["sprite-affine-scale-and-blend-transition"] = newFadeShrinkSprite

-- BattleAnimFunc_ShakeDefenderBlackFlash (battle_anim_effects.c, selector 18):
-- BattleAnimUtil_InitShake(4, 0, 1, 4) displaces the defender picture every
-- tick, the callback biases the first shake phase with the defender's side
-- sign, and Pokepic_StartPaletteFade(0, 16, 0, RGB_BLACK) walks the picture
-- palette to black. The frame that finds the fade finished starts the walk
-- back to the authored palette, the frame after that one writes the authored
-- X/Y, and the following frame destroys the task. In a same-side battler pair
-- the native also fades and hides the script-created battler sprite copy in
-- slot 1 and un-hides it at the end; the copy shakes and black-fades beside
-- the hidden picture while that pair holds.
local BLACK_FLASH_AMPLITUDE_X = 4
local BLACK_FLASH_AMPLITUDE_Y = 0
local BLACK_FLASH_INTERVAL_TICKS = 1
local BLACK_FLASH_ROUNDS = 4
local BLACK_FLASH_FADE_LEVEL = 16
local BLACK_FLASH_TARGET_COLOR = 0 -- RGB_BLACK

---@class SourceTimedBlackFlash
---@field _activation table<string, unknown> defender picture the flash owns
---@field _phase string current native state
---@field _shake SourceTimedShake defender shake under advancement
---@field _fade SourceTimedPaletteFade? black palette fade under advancement
---@field _withSprite boolean true while the same-side pair drives slot 1
---@field _ownerKey string? occurrence identity behind the staged copy
---@field _slotLevel integer palette coefficient the staged copy currently shows

-- POKEPIC_X = x + shake.x and POKEPIC_Y = y + shake.y address an absolute
-- picture center, which the scene carries as offsets from the presented
-- picture; the source shake is horizontal, so the vertical offset stays zero.
---@param own SourceTimedBlackFlash run state behind the pose
---@param shown integer palette coefficient this tick shows
---@return table<string, unknown> picture overlay behind the native writes
local function blackFlashPatch(own, shown)
  return {
    pictureXOffset = Support.clampOffset(own._shake.x),
    pictureYOffset = Support.clampOffset(own._shake.y),
    paletteFade = (own._fade --[[@as SourceTimedPaletteFade]]):record(shown),
  }
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable shake and black-flash task
local function newBlackFlash(kind, args, context, services)
  Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "defender")
  local attacker = ownedActivation(args, context, kind, "attacker")
  local attackerType = battlerType(context, attacker.combatant, kind, "resolves the attacker it flashes from")
  local defenderType = battlerType(context, activation.combatant, kind, "resolves the defender it flashes")
  -- The native drives the slot 1 copy only for the two same-side pairs:
  -- player slot 1 onto slot 2, and enemy slot 2 onto slot 1.
  local withSprite = (attackerType == 2 and defenderType == 4) or (attackerType == 5 and defenderType == 3)
  local ownerKey = withSprite and slotOwnerKey(context, kind) or nil
  if withSprite then
    local scene = Support.checkScene(services, kind)
    for _, name in ipairs({ "applyBattlerSpriteOffset", "setAnimationSpritePaletteBlend" }) do
      if type(scene[name]) ~= "function" then
        Support.malformed(kind, "shakes its staged copy through the scene " .. name .. " seam")
      end
    end
  end
  local sign = sideSign(context, activation, kind)
  local shake =
    Support.shake(BLACK_FLASH_AMPLITUDE_X, BLACK_FLASH_AMPLITUDE_Y, BLACK_FLASH_INTERVAL_TICKS, BLACK_FLASH_ROUNDS)
  -- The callback's `shake.x += BattleAnimUtil_GetBattlerSideSignByMode` biases
  -- the first phase, which the native toggle then carries around the cycle.
  shake.x = sign
  -- Drives the staged slot 1 copy beside the picture: the shake moves
  -- it by the same offsets, and its palette walks two coefficients per
  -- tick (PaletteData steps by two), reaching black before the picture
  -- and walking back as the picture fade-in starts.
  ---@param self SourceTimedBody body under advancement
  ---@param level integer palette coefficient the copy shows this tick
  local function driveCopy(self, level)
    local scene = self:scene()
    local own = self --[[@as SourceTimedBlackFlash]]
    scene.setAnimationSpritePaletteBlend(scene, 1, level, BLACK_FLASH_TARGET_COLOR)
    scene.applyBattlerSpriteOffset(
      scene,
      own._ownerKey, --[[@as string]]
      1,
      Support.clampOffset(own._shake.x),
      Support.clampOffset(own._shake.y)
    )
  end
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedBlackFlash]]
    own._shake:step()
    local phase = own._phase
    if phase == "fade-out" then
      local swapped = false
      if not own._fade.active then
        -- BLACK_FLASH_STATE_FADE_OUT retired: the black reached picture starts
        -- its walk back to the authored palette.
        own._fade = paletteFade(BLACK_FLASH_FADE_LEVEL, 0, BLACK_FLASH_TARGET_COLOR)
        own._phase = "fade-in"
        swapped = true
      end
      self:publishPicture(own._activation, blackFlashPatch(own, own._fade:step()))
      if own._withSprite and not swapped then
        own._slotLevel = math.min(BLACK_FLASH_FADE_LEVEL, own._slotLevel + 2)
        driveCopy(self, own._slotLevel)
      elseif own._withSprite then
        driveCopy(self, own._slotLevel)
      end
      return false
    end
    if phase == "fade-in" then
      if not own._fade.active then
        -- BLACK_FLASH_STATE_FADE_IN retired: the source writes the authored
        -- X/Y back before the next frame destroys the task. The same-side
        -- pair also un-hides the picture and reseats its copy.
        local patch = {
          pictureXOffset = 0,
          pictureYOffset = 0,
          paletteFade = own._fade:record(own._fade:step()),
        }
        if own._withSprite then
          patch.vanished = false
        end
        self:publishPicture(own._activation, patch)
        if own._withSprite then
          local scene = self:scene()
          scene.setAnimationSpritePaletteBlend(scene, 1, own._slotLevel, BLACK_FLASH_TARGET_COLOR)
          scene.applyBattlerSpriteOffset(scene, own._ownerKey, --[[@as string]] 1, 0, 0)
        end
        own._phase = "done"
        return false
      end
      self:publishPicture(own._activation, blackFlashPatch(own, own._fade:step()))
      if own._withSprite then
        own._slotLevel = math.max(0, own._slotLevel - 2)
        driveCopy(self, own._slotLevel)
      end
      return false
    end
    -- BLACK_FLASH_STATE_END: the source destroys its task.
    return true
  end
  -- The callback starts the black fade on the activation frame, and that
  -- frame's manager step shows its first coefficient.
  local fade = paletteFade(0, BLACK_FLASH_FADE_LEVEL, BLACK_FLASH_TARGET_COLOR)
  fade:step()
  local body = Support.newBody(kind, services, {
    _activation = activation,
    _phase = "fade-out",
    _shake = shake --[[@as SourceTimedShake]],
    _fade = fade,
    _withSprite = withSprite,
    _ownerKey = ownerKey,
    _slotLevel = 0,
  }, advance)
  if withSprite then
    -- The callback hides the picture and opens the copy's palette fade
    -- at level zero on the activation frame itself.
    body:publishPicture(activation, { vanished = true })
    local scene = body:scene()
    scene.setAnimationSpritePaletteBlend(scene, 1, 0, BLACK_FLASH_TARGET_COLOR)
  end
  return body
end

ShakeAndPalette["pokemon-picture-palette-fade"] = newBlackFlash

-- BattleAnimFunc_AttackerGrowFlashRed (battle_anim_move_effects.c,
-- selector 5): the attacker grows from 100 to arg0 with a shaking X
-- accumulated into the picture, flashes red three times, settles to
-- arg1, and resets to the authored scale. The shake accumulation and
-- the reset pose stay in the picture afterward, like the native
-- POKEPIC_X/affine attributes the task leaves behind.
local GROW_FLASH_RED = 31 -- RGB(31, 0, 0) as a native RGB555 word
local GROW_FLASH_LEVEL = 10
local GROW_FLASH_COUNT = 3
local GROW_FLASH_SHAKE_AMPLITUDE = 2
local GROW_FLASH_SHAKE_ROUNDS = 10

---@class SourceTimedGrowFlash
---@field _activation table<string, unknown> attacker picture the run owns
---@field _inset integer battler picture inset behind the row alignment
---@field _phase string current native state
---@field _motion SourceTimedScaleMotion? scale leg under advancement
---@field _shake SourceTimedShake? grow-leg shake under advancement
---@field _shakeX integer shake offset accumulated into the picture X
---@field _fade SourceTimedPaletteFade? red flash under advancement
---@field _flashCount integer completed flash cycles
---@field _growEnd integer first leg scale endpoint word
---@field _settleEnd integer settle leg scale endpoint word
---@field _settleTicks integer settle leg tick count

---@param parameters table<string, unknown> compiled parameter record
---@param field string parameter under validation
---@param min integer smallest admitted word
---@param max integer largest admitted word
---@param kind string task kind under diagnosis
---@return integer validated word
local function growFlashWord(parameters, field, min, max, kind)
  local value = parameters[field]
  if type(value) ~= "number" or value % 1 ~= 0 or value < min or value > max then
    Support.malformed(kind, "carries " .. field .. " as a whole word in " .. min .. ".." .. max)
  end
  return value --[[@as integer]]
end

---@param sourceTimedBody SourceTimedBody body under publication
---@param own SourceTimedGrowFlash run state behind the pose
---@param shown integer? palette coefficient this tick, when a fade shows
local function publishGrowFlash(sourceTimedBody, own, shown)
  local motion = own._motion --[[@as SourceTimedScaleMotion]]
  local patch = {
    affineMode = true,
    affineWidth = motion.x,
    affineHeight = motion.y,
    pictureXOffset = Support.clampOffset(own._shakeX),
    pictureYOffset = Support.alignY(0, own._inset, motion.curY, 0),
  }
  if shown ~= nil then
    patch.paletteFade = (own._fade --[[@as SourceTimedPaletteFade]]):record(shown)
  end
  sourceTimedBody:publishPicture(own._activation, patch)
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable grow-flash task
local function newGrowFlash(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "attacker")
  local growEnd = growFlashWord(parameters, "growEndScale", -0x8000, 0x7FFF, kind)
  local settleEnd = growFlashWord(parameters, "settleEndScale", -0x8000, 0x7FFF, kind)
  local growTicks = growFlashWord(parameters, "approachTicks", 1, 0xFFFFFFFF, kind)
  local settleTicks = growFlashWord(parameters, "settleTicks", 1, 0xFFFFFFFF, kind)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedGrowFlash]]
    local phase = own._phase
    if phase == "grow" then
      if own._motion:step() then
        own._shake:step()
        own._shakeX = own._shakeX + own._shake.x
        publishGrowFlash(self, own)
        return false
      end
      own._phase = "start-flash"
      return false
    end
    if phase == "start-flash" then
      own._fade = paletteFade(0, GROW_FLASH_LEVEL, GROW_FLASH_RED)
      own._phase = "flash-red"
      publishGrowFlash(self, own, own._fade:step())
      return false
    end
    if phase == "flash-red" then
      if own._fade.active then
        publishGrowFlash(self, own, own._fade:step())
        return false
      end
      own._fade = paletteFade(GROW_FLASH_LEVEL, 0, GROW_FLASH_RED)
      own._phase = "flash-back"
      publishGrowFlash(self, own, own._fade:step())
      return false
    end
    if phase == "flash-back" then
      if own._fade.active then
        publishGrowFlash(self, own, own._fade:step())
        return false
      end
      own._flashCount = own._flashCount + 1
      if own._flashCount >= GROW_FLASH_COUNT then
        own._motion =
          Support.scaleMotion(own._growEnd, own._settleEnd, own._growEnd, own._settleEnd, 100, own._settleTicks)
        own._phase = "scale-back"
      else
        own._phase = "start-flash"
      end
      return false
    end
    if phase == "scale-back" then
      if own._motion:step() then
        publishGrowFlash(self, own)
        return false
      end
      own._phase = "reset"
      return false
    end
    if phase == "reset" then
      -- GROW_FLASH_STATE_RESET_SCALE finds the exhausted leg done and
      -- writes the authored scale and row; the accumulated shake X
      -- stays in the picture, so the pose persists past completion.
      self._persist = true
      self:publishPicture(own._activation, {
        affineMode = true,
        affineWidth = 256,
        affineHeight = 256,
        pictureXOffset = Support.clampOffset(own._shakeX),
        pictureYOffset = 0,
      })
      own._phase = "done"
      return false
    end
    return true
  end
  return Support.newBody(kind, services, {
    _activation = activation,
    _occurrenceKey = context.occurrenceKey,
    _inset = Support.pictureInsetFor(parameters, activation, kind),
    _phase = "grow",
    _motion = Support.scaleMotion(100, growEnd, 100, growEnd, 100, growTicks),
    _shake = Support.shake(GROW_FLASH_SHAKE_AMPLITUDE, 0, 0, GROW_FLASH_SHAKE_ROUNDS),
    _shakeX = 0,
    _fade = nil,
    _flashCount = 0,
    _growEnd = growEnd,
    _settleEnd = settleEnd,
    _settleTicks = settleTicks,
  }, advance)
end

ShakeAndPalette["pokemon-picture-palette-fade-position-transition"] = newGrowFlash

-- BattleAnimTask_BattlerPaletteFade (battle_anim_funcs.c): the task fades
-- the picture palette from zero to its strength, holds its delay, fades
-- back to zero, and repeats the cycle its count times before destroying
-- itself. The partner roles create no task outside a double battle, so a
-- paired target without a partner retires on its first frame unwritten.
local PARTNER_SIDE_TYPES = { [2] = 4, [4] = 2, [3] = 5, [5] = 3 }

---@class SourceTimedRepeatedPaletteFade
---@field _activation table<string, unknown> picture the fade owns
---@field _skip boolean the paired role has no partner in this battle
---@field _phase string current native state
---@field _fade SourceTimedPaletteFade? palette walk under advancement
---@field _strength integer peak coefficient of each cycle
---@field _framesPer integer draws each coefficient holds
---@field _targetColor integer native RGB555 blend target
---@field _delay integer hold ticks left in the first cycle
---@field _count integer cycles left behind the run

-- Resolves the same-side partner record behind one base battler, or nil
-- when the battle fields no partner for it.
---@param context table<string, unknown> occurrence-bound playback context
---@param base table<string, unknown>? base battler record
---@param partnerField string topology partner binding name
---@return table<string, unknown>? partner topology record
local function partnerRecord(context, base, partnerField)
  if type(base) == "table" and type(base.sideType) == "number" then
    local wanted = PARTNER_SIDE_TYPES[
      base.sideType --[[@as integer]]
    ]
    local topology = type(context) == "table" and context.topology or nil
    local sources = type(context.sourceBattlers) == "table" and context.sourceBattlers
      or (type(topology) == "table" and topology.sourceBattlers or nil)
    if wanted ~= nil and type(sources) == "table" then
      for _, candidate in ipairs(sources) do
        if type(candidate) == "table" and candidate.sideType == wanted and type(candidate.combatant) == "number" then
          return candidate --[[@as table<string, unknown>]]
        end
      end
    end
  end
  local topology = type(context) == "table" and context.topology or nil
  local partner = type(topology) == "table" and topology[partnerField] or nil
  if type(partner) == "table" and type(partner.combatant) == "number" then
    return partner --[[@as table<string, unknown>]]
  end
  return nil
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable repeated palette fade task
local function newRepeatedPaletteFade(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local framesPer = growFlashWord(parameters, "framesPerStep", 0, 0xFFFFFFFF, kind)
  local strength = Support.clampLevel(growFlashWord(parameters, "fadeExtent", 0, 0xFFFFFFFF, kind))
  local targetColor = growFlashWord(parameters, "targetColor", -0x80000000, 0x7FFFFFFF, kind) % 0x8000
  local delay = growFlashWord(parameters, "pauseTicks", 0, 0xFFFFFFFF, kind)
  local count = growFlashWord(parameters, "repeatCount", 1, 0x7FFFFFFF, kind)
  local name = args.battlerTarget
  if type(name) ~= "string" and type(parameters.pictureTarget) == "string" then
    name = parameters.pictureTarget
  end
  local topology = type(context) == "table" and context.topology or nil
  local skip = false
  if name == "attacker-related-position-when-paired" then
    local attacker = type(topology) == "table" and topology.attacker or nil
    skip = type(attacker) == "table" and partnerRecord(context, attacker, "attackerPartner") == nil
  elseif name == "target-related-position-when-paired" then
    local defender = type(topology) == "table" and topology.defender or nil
    if defender == nil and type(topology) == "table" and type(topology.targets) == "table" then
      defender = topology.targets[1]
    end
    skip = type(defender) == "table" and partnerRecord(context, defender, "defenderPartner") == nil
  end
  local activation = Support.requiredActivation(args, context, kind)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedRepeatedPaletteFade]]
    if own._skip then
      return true
    end
    local phase = own._phase
    if phase == "end" then
      return true
    end
    if phase == "start-fade" then
      own._fade = paletteFade(0, own._strength, own._targetColor, own._framesPer)
      own._phase = "wait-fade"
    elseif phase == "wait-fade" then
      if
        not (own._fade --[[@as SourceTimedPaletteFade]]).active
      then
        own._phase = "hold"
      end
    elseif phase == "hold" then
      if own._delay > 0 then
        own._delay = own._delay - 1
        local shown = (own._fade --[[@as SourceTimedPaletteFade]]):step()
        self:publishPicture(own._activation, { paletteFade = own._fade:record(shown) })
        return false
      end
      own._fade = paletteFade(own._strength, 0, own._targetColor, own._framesPer)
      own._phase = "wait-restore"
    elseif phase == "wait-restore" then
      if
        not (own._fade --[[@as SourceTimedPaletteFade]]).active
      then
        own._count = own._count - 1
        own._phase = own._count <= 0 and "end" or "start-fade"
      end
    end
    local fade = own._fade --[[@as SourceTimedPaletteFade]]
    self:publishPicture(own._activation, { paletteFade = fade:record(fade:step()) })
    return false
  end
  return Support.newBody(kind, services, {
    _activation = activation,
    _skip = skip,
    _phase = "start-fade",
    _fade = nil,
    _strength = strength,
    _framesPer = framesPer,
    _targetColor = targetColor,
    _delay = delay,
    _count = count,
  }, advance)
end

ShakeAndPalette["pokemon-picture-repeated-palette-fade"] = newRepeatedPaletteFade

-- BattleAnimFunc_AttackerCircleFade (battle_anim_effects.c, selector 23): the
-- callback hides the attacker picture (POKEPIC_VANISHED), opens the
-- battlefield blend at 16/0 (BattleAnimUtil_SetBlendWithBattleBg) and starts
-- the 16/0 -> 0/16 coefficient walk plus BattleAnimUtil_InitCircleMotion(2,
-- 16), a sixteen-step sine orbit played twice. The orbit spins a
-- script-created battler sprite copy (BattleAnimSystem_GetBattlerSprite slot
-- 0) in XLU OAM mode around the picture center while the picture itself
-- stays vanished: the copy offset is the sin motion on the eight-pixel row
-- baseline, drawn through the battler sprite manager every frame. After the
-- orbit the machine waits seventeen frames, starts the reverse walk, and
-- restores the picture visibility on the frame that walk reports finished;
-- the frame after that one destroys the task.
local VANISH_ORBIT_STEPS = 16
local VANISH_ORBIT_MULTIPLIER = 2
local VANISH_ORBIT_TICKS = VANISH_ORBIT_STEPS * VANISH_ORBIT_MULTIPLIER
local VANISH_ORBIT_AMP_X = 0x20000 -- InitCircleMotion's 2 << 16, signed by the attacker side
local VANISH_ORBIT_AMP_Y = -0x8000
local VANISH_ORBIT_ROW = 8
local VANISH_DELAY_TICKS = 16
local VANISH_BLEND_LEVEL = 16
local VANISH_BLEND_TICKS = 32

---@class SourceTimedVanishRestore
---@field _activation table<string, unknown> attacker picture the run owns
---@field _ownerKey string occurrence identity behind the circling copy
---@field _phase string current native state
---@field _motion SourceTimedSinMotion circling copy orbit under advancement
---@field _orbit integer orbit ticks left
---@field _timer integer delay frames left
---@field _ramp SourceTimedLinearMotion? queued coefficient walk under advancement
---@field _rampDone boolean the queued walk reported its closing frame

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable vanish and restore task
local function newVanishRestore(kind, args, context, services)
  Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "attacker")
  local ownerKey = slotOwnerKey(context, kind)
  local sign = sideSign(context, activation, kind)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedVanishRestore]]
    -- The queued coefficient walk (BattleAnimUtil_StartBlendAlphaMotion) writes
    -- reg_G2_BLDALPHA once per tick and its closing frame only reports done.
    local ramp = own._ramp
    if ramp ~= nil then
      if ramp:step() then
        self:writeScalar({ blendCoefficientA = ramp.x, blendCoefficientB = ramp.y })
      else
        own._ramp = nil
        own._rampDone = true
      end
    end
    local phase = own._phase
    if phase ~= "done" then
      self:drawBattlerSprites()
    end
    if self:ticks() == 1 then
      local scene = self:scene()
      scene.setBattlerSpriteOamMode(scene, own._ownerKey, 0, "translucent")
    end
    if phase == "orbit" then
      if own._orbit > 0 then
        own._motion:step()
        local scene = self:scene()
        scene.applyBattlerSpriteOffset(scene, own._ownerKey, 0, own._motion.x, VANISH_ORBIT_ROW + own._motion.y)
        own._orbit = own._orbit - 1
        return false
      end
      -- CIRCLE_FADE_STATE_CIRCLE retired: the seventeen-frame delay starts.
      own._phase = "delay"
      own._timer = VANISH_DELAY_TICKS
      return false
    end
    if phase == "delay" then
      own._timer = own._timer - 1
      if own._timer >= 0 then
        return false
      end
      -- CIRCLE_FADE_STATE_DELAY retired: the reverse walk starts.
      own._phase = "blend"
      own._ramp = Support.linear(0, VANISH_BLEND_LEVEL, VANISH_BLEND_LEVEL, 0, VANISH_BLEND_TICKS)
      own._rampDone = false
      return false
    end
    if phase == "blend" then
      if not own._rampDone then
        return false
      end
      -- CIRCLE_FADE_STATE_FADE retired: POKEPIC_VANISHED goes back to FALSE
      -- and the copy's draw flag is re-enabled.
      local scene = self:scene()
      scene.setAnimationSpriteDrawFlag(scene, 0, true)
      self:publishPicture(own._activation, { vanished = false, pictureVisible = true })
      own._phase = "done"
      return false
    end
    -- CIRCLE_FADE_STATE_END: the source destroys its task.
    return true
  end
  local body = Support.newBody(kind, services, {
    _activation = activation,
    _ownerKey = ownerKey,
    _phase = "orbit",
    -- InitCircleMotion derives the angle step from the sixteen-step orbit,
    -- then doubles the duration: two full orbits at the sixteen-step pace.
    _motion = Support.sinMotion(
      0,
      0xFFFF,
      0,
      0xFFFF,
      VANISH_ORBIT_AMP_X * sign,
      VANISH_ORBIT_AMP_Y,
      VANISH_ORBIT_STEPS
    ) --[[@as SourceTimedSinMotion]],
    _orbit = VANISH_ORBIT_TICKS,
    _timer = 0,
    _ramp = Support.linear(VANISH_BLEND_LEVEL, 0, 0, VANISH_BLEND_LEVEL, VANISH_BLEND_TICKS) --[[@as SourceTimedLinearMotion]],
    _rampDone = false,
  }, advance)
  local scene = body:scene()
  for _, name in ipairs({
    "setBattlerSpriteOamMode",
    "applyBattlerSpriteOffset",
    "setAnimationSpriteDrawFlag",
  }) do
    if type(scene[name]) ~= "function" then
      Support.malformed(kind, "needs its scene " .. name .. " seam")
    end
  end
  local own = body --[[@as SourceTimedVanishRestore]]
  own._motion.remaining = VANISH_ORBIT_TICKS
  scene.setBattlerSpriteOamMode(scene, ownerKey, 0, "translucent")
  -- The callback hides the picture, writes the opening blend pair, and queues
  -- the first coefficient walk before its task starts.
  body:publishPicture(activation, { vanished = true, pictureVisible = false })
  body:writeScalar({ blendCoefficientA = VANISH_BLEND_LEVEL, blendCoefficientB = 0 })
  return body
end

ShakeAndPalette["pokemon-picture-vanish-and-restore-transition"] = newVanishRestore

-- POKEPIC_ZROT is a signed 16-bit angle store, so a negative native value
-- lands on the index the register keeps.
---@param value integer signed native rotation angle
---@return integer clamped angle index in 0..65535
local function angleIndex(value)
  return Support.clampRotation(value % 65536)
end

-- BattleAnimUtil_InitValueMotionFx / UpdateValueMotionFx: the motion keeps
-- the scaled current value in fixed point, writes the truncated whole value,
-- and retires on the frame its tick count is spent.
---@class SourceTimedValueMotionFx
---@field current integer fixed-point current value
---@field stepValue integer fixed-point step per tick
---@field value integer whole current value
---@field remaining integer ticks left behind the motion
local ValueMotionFx = {}
ValueMotionFx.__index = ValueMotionFx

---@param start integer whole value at the first tick
---@param finish integer whole value after the last tick
---@param ticks integer positive step count
---@return SourceTimedValueMotionFx value motion record
local function valueMotionFx(start, finish, ticks)
  return setmetatable({
    current = math.floor(start) * Support.FX32_ONE,
    stepValue = Support.fxStep(math.floor(start) * Support.FX32_ONE, math.floor(finish) * Support.FX32_ONE, ticks),
    value = math.floor(start),
    remaining = ticks,
  }, ValueMotionFx)
end

---@param self SourceTimedValueMotionFx motion under advancement
---@return boolean active true while the motion had a tick to spend
function ValueMotionFx:step()
  if self.remaining == 0 then
    return false
  end
  self.current = self.current + self.stepValue
  self.value = math.floor(self.current / Support.FX32_ONE)
  self.remaining = self.remaining - 1
  return true
end

-- BattleAnimFunc_WaddlePic (battle_anim_effects.c, selector 25): the callback
-- reads the authored X/Y of the picture its script operand names, sets the
-- picture's Y pivot to 50 and the step's X pivot to -16, and starts a
-- three-tick value motion to 0xAAA whose step the attacker's side sign
-- negates. The machine then runs four steps of nine frames each: a tilt frame
-- that only spends the value motion, two hop ticks that descend two pixels
-- while the tilt reaches 0xAAA, a landing that ramps the tilt back to zero
-- while the picture climbs home, and the frame that reports the step done.
-- That reporting frame also starts the next step and spends its tilt frame, so
-- the fourth step retires on the thirty-third frame and the destroy frame
-- takes the thirty-fourth. Every X/Y the native writes is this picture's own
-- authored position plus the hop, so the hop is published as a picture
-- offset. The step's alternating -16/+16 X pivot and the terminal 50 Y pivot
-- have no scene expression; the picture center is the pivot.
local WADDLE_TILT_ANGLE = 0xAAA
local WADDLE_TILT_TICKS = 3
local WADDLE_HOP_PIXELS = 2
local WADDLE_HOP_TICKS = 2
local WADDLE_RETURN_TICKS = 2
local WADDLE_STEPS = 4

---@class SourceTimedWaddlePic
---@field _activation table<string, unknown> picture the waddle owns
---@field _phase string current native state
---@field _stepState string frame inside the current step
---@field _steps integer steps behind the run
---@field _flip boolean the current step tilts the other way
---@field _tilt SourceTimedValueMotionFx tilt motion under advancement
---@field _hop SourceTimedLinearMotion? hop motion in picture offsets

-- BattleAnimTask_WaddlePicStartStep: the fresh tilt motion and its step sign.
---@param flip boolean whether the step negates the tilt
---@return SourceTimedValueMotionFx tilt motion of the started step
local function startWaddleStep(flip)
  local tilt = valueMotionFx(0, WADDLE_TILT_ANGLE, WADDLE_TILT_TICKS)
  if flip then
    tilt.stepValue = -tilt.stepValue
  end
  return tilt
end

-- The hop and landing legs walk the offset pair the native writes as absolute
-- X/Y; the X leg never leaves the authored column.
---@param fromY integer offset the leg starts at
---@param toY integer offset the leg ends at
---@param ticks integer positive tick count
---@return SourceTimedLinearMotion offset leg under advancement
local function waddleLeg(fromY, toY, ticks)
  return Support.linear(0, 0, fromY, toY, ticks)
end

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable waddle task
local function newWaddlePic(kind, args, context, services)
  Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "attacker")
  -- The native sides the whole run by the attacker's sign, whichever picture
  -- its operand names, and player-side attackers tilt with the positive step.
  local attacker = Support.requiredActivation({ battlerTarget = "attacker" }, context, kind)
  local flip = sideSign(context, attacker, kind) ~= 1
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedWaddlePic]]
    if own._phase == "end" then
      -- WADDLE_STATE_END: the source destroys its task without a write.
      return true
    end
    local stepState = own._stepState
    if stepState == "tilt" then
      -- WADDLE_STEP_STATE_TILT: the tilt motion is spent without being read,
      -- and the frame then drops into the hop.
      own._tilt:step()
      self:publishPicture(own._activation, {
        rotationZ = angleIndex(own._tilt.value),
        pivotX = own._flip and 16 or -16,
        pivotY = 50,
      })
      own._hop = waddleLeg(0, WADDLE_HOP_PIXELS, WADDLE_HOP_TICKS)
      own._stepState = "hop"
      return false
    end
    if stepState == "hop" then
      local tilting = own._tilt:step()
      local hop = own._hop --[[@as SourceTimedLinearMotion]]
      if hop:step() then
        local pose = {
          pictureXOffset = Support.clampOffset(hop.x),
          pictureYOffset = Support.clampOffset(hop.y),
          pivotX = own._flip and 16 or -16,
          pivotY = 50,
        }
        if tilting then
          pose.rotationZ = angleIndex(own._tilt.value)
        end
        self:publishPicture(own._activation, pose)
        return false
      end
      -- WADDLE_STEP_STATE_HOP retired: the landing starts from the two-pixel
      -- reach and the tilt value it stopped on.
      own._tilt = valueMotionFx(own._tilt.value, 0, WADDLE_TILT_TICKS)
      own._hop = waddleLeg(WADDLE_HOP_PIXELS, 0, WADDLE_RETURN_TICKS)
      own._stepState = "land"
      return false
    end
    if stepState == "land" then
      local hop = own._hop --[[@as SourceTimedLinearMotion]]
      local walked = hop:step()
      local tilting = own._tilt:step()
      if tilting then
        local pose = { rotationZ = angleIndex(own._tilt.value), pivotX = own._flip and 16 or -16, pivotY = 50 }
        if walked then
          pose.pictureXOffset = Support.clampOffset(hop.x)
          pose.pictureYOffset = Support.clampOffset(hop.y)
        end
        self:publishPicture(own._activation, pose)
        return false
      end
      if walked then
        self:publishPicture(own._activation, {
          pictureXOffset = Support.clampOffset(hop.x),
          pictureYOffset = Support.clampOffset(hop.y),
          pivotX = own._flip and 16 or -16,
          pivotY = 50,
        })
        return false
      end
      -- WADDLE_STEP_STATE_LAND retired: the exhausted frame writes the
      -- authored X/Y back with a zero Z rotation before the step is reported.
      self:publishPicture(own._activation, {
        pictureXOffset = 0,
        pictureYOffset = 0,
        rotationZ = 0,
        pivotX = own._flip and 16 or -16,
        pivotY = 50,
      })
      own._stepState = "done"
      return false
    end
    -- WADDLE_STEP_STATE_DONE: the step reports itself, and the machine either
    -- starts the next step on this same frame or leaves for WADDLE_STATE_END.
    own._steps = own._steps + 1
    if own._steps >= WADDLE_STEPS then
      own._phase = "end"
      return false
    end
    own._flip = not own._flip
    own._tilt = startWaddleStep(own._flip)
    own._tilt:step()
    self:publishPicture(own._activation, {
      rotationZ = angleIndex(own._tilt.value),
      pivotX = own._flip and 16 or -16,
      pivotY = 50,
    })
    own._hop = waddleLeg(0, WADDLE_HOP_PIXELS, WADDLE_HOP_TICKS)
    own._stepState = "hop"
    return false
  end
  return Support.newBody(kind, services, {
    _activation = activation,
    _phase = "step",
    _stepState = "tilt",
    _steps = 0,
    _flip = flip,
    _tilt = startWaddleStep(flip),
    _hop = nil,
  }, advance)
end

ShakeAndPalette["pokemon-picture-entry-offset-transition"] = newWaddlePic

-- BattleAnimFunc_SpriteDriftFade (battle_anim_move_effects.c, selector 26):
-- the callback picks the defender picture (script arg 0 zero) or the attacker
-- picture, drifts its script-created battler sprite copy (slot 0) twenty
-- pixels away from the picked battler's side sign over twenty ticks, opens
-- the masked battlefield blend at the helper's 26/5 defaults, and walks
-- reg_G2_BLDALPHA 31/0 -> 0/31 over fifteen frames on its own main-queue
-- task. The animation task then holds the exhausted pose on one more frame
-- and destroys itself on the next. The picked picture itself never moves;
-- the copy's offset stays behind after the task ends for the script to
-- hide later.
local DRIFT_PIXELS = 20
local DRIFT_TICKS = 20
local DRIFT_BLEND_START = 31
local DRIFT_BLEND_FINISH = 0
local DRIFT_BLEND_EVB = 31
local DRIFT_BLEND_TICKS = 15
local DRIFT_OPEN_EVA = 26 -- BattleAnimUtil_SetBlendWithMask(..., -1, -1)
local DRIFT_OPEN_EVB = 5

---@class SourceTimedSpriteDriftFade
---@field _ownerKey string occurrence identity behind the drifting copy
---@field _phase string current native state
---@field _motion SourceTimedLinearMotion drift motion in picture offsets
---@field _blend SourceTimedLinearMotion? coefficient walk under advancement

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable drift and fade task
local function newSpriteDriftFade(kind, args, context, services)
  Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "defender")
  local sign = sideSign(context, activation, kind)
  local ownerKey = slotOwnerKey(context, kind)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedSpriteDriftFade]]
    -- The queued coefficient walk (BattleAnimUtil_StartBlendAlphaMotion)
    -- writes reg_G2_BLDALPHA once per tick, and the closing frame that reports
    -- itself done writes nothing.
    local blend = own._blend
    if blend ~= nil then
      if blend:step() then
        self:writeScalar({ blendCoefficientA = blend.x, blendCoefficientB = blend.y })
      else
        own._blend = nil
      end
    end
    if own._phase == "retire" then
      -- The source destroys its task on the frame after the drift retired.
      return true
    end
    if self:ticks() == 1 then
      -- A copy the script stages after the callback takes the callback's
      -- XLU mode on this frame, and the manager draw opens with the drift.
      local scene = self:scene()
      scene.setBattlerSpriteOamMode(scene, own._ownerKey, 0, "translucent")
      self:drawBattlerSprites()
    end
    local motion = own._motion
    if not motion:step() then
      -- SPRITE_DRIFT_STATE_MOVE retired: this frame still places the copy on
      -- the held pose before the next frame destroys the task.
      own._phase = "retire"
    end
    local scene = self:scene()
    scene.applyBattlerSpriteOffset(
      scene,
      own._ownerKey,
      0,
      Support.clampOffset(motion.x),
      Support.clampOffset(motion.y)
    )
    return false
  end
  local scene = Support.checkScene(services, kind)
  for _, name in ipairs({ "setBattlerSpriteOamMode", "applyBattlerSpriteOffset" }) do
    if type(scene[name]) ~= "function" then
      Support.malformed(kind, "needs its scene " .. name .. " seam")
    end
  end
  local body = Support.newBody(kind, services, {
    _ownerKey = ownerKey,
    _phase = "drift",
    _motion = Support.linear(0, -DRIFT_PIXELS * sign, 0, DRIFT_PIXELS * sign, DRIFT_TICKS) --[[@as SourceTimedLinearMotion]],
    _blend = Support.linear(
      DRIFT_BLEND_START,
      DRIFT_BLEND_FINISH,
      DRIFT_BLEND_FINISH,
      DRIFT_BLEND_EVB,
      DRIFT_BLEND_TICKS
    ) --[[@as SourceTimedLinearMotion]],
  }, advance)
  scene.setBattlerSpriteOamMode(scene, ownerKey, 0, "translucent")
  -- The callback opens the masked blend pair and queues both motions before
  -- its task starts, so the first tick already spends one step of each.
  body:writeScalar({ blendCoefficientA = DRIFT_OPEN_EVA, blendCoefficientB = DRIFT_OPEN_EVB })
  return body
end

ShakeAndPalette["pokemon-picture-randomized-position-motion"] = newSpriteDriftFade

-- BattleAnimUtil_GetBattlerType rows: the Y each native battler type's
-- picture row sits on (gBattleAnimBattlerTypePositions, asm/battle_anim_data.s).
-- Only the difference between two rows is a picture-relative quantity, which
-- is why only the leg below reads it.
local BATTLER_ROWS = { [0] = 112, [1] = 48, [2] = 112, [3] = 50, [4] = 120, [5] = 42 }

-- BattleAnimFunc_SlideOutAndTransform (battle_anim_move_effects.c, selector
-- 71): the callback collects the pictures its script operand selects, sided by
-- the attacker's own side, and slides them through three fifteen-tick legs
-- between absolute picture columns: the near edge (335 or -80), the opposite
-- edge, then the attacker type column (the mon reloaded with the opposite
-- facing unless both battlers share a side). Every leg frame writes the
-- motion's X/Y, each leg start also writes the leg's picture depth and
-- requests a shadow Y adjust, and the frame after the third leg clears that
-- request and destroys the task. The exhausted frame of the first two
-- legs reloads the collected picture with the opposite facing (and back),
-- and each later leg starts from the truncated column the last leg reached.
--
-- The scene carries picture offsets relative to each picture's authored
-- column, so the absolute stops relativize against the collected picture's
-- own type column: leg endpoints are edge minus authored column, and the
-- return lands on the attacker type column minus the authored column. The
-- leg depth pops (POKEPIC_Z 10 / -650 against the authored picture depth)
-- ride the picture zOffset; the other collected pictures have no scene
-- expression.
local SLIDE_LEG_TICKS = 15
local SLIDE_LEG_COUNT = 3

-- gBattleAnimBattlerTypePositions X per native battler type (0..5), the
-- absolute picture columns the legs address.
local BATTLER_COLUMNS = { [0] = 64, [1] = 192, [2] = 40, [3] = 216, [4] = 80, [5] = 176 }

-- Authored picture depth (POKEPIC_Z) per native battler type, from the
-- same slot geometry: the legs' absolute depths relativize against the
-- collected picture's own depth.
local BATTLER_DEPTHS = { [0] = -512, [1] = -640, [2] = -512, [3] = -100, [4] = 0, [5] = -640 }

-- The picture the collected set names: the first selected set when the
-- producer lowered one, otherwise the attacker picture the collection falls
-- back on.
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under diagnosis
---@return table<string, unknown> combatant and activation pair behind the owned picture
local function selectedActivation(args, context, kind)
  local parameters = Support.parameters(args, kind)
  local sets = parameters.pictureSets
  if sets == nil then
    return ownedActivation(args, context, kind, "attacker")
  end
  if type(sets) ~= "table" or sets[1] ~= nil and type(sets[1]) ~= "string" then
    Support.malformed(kind, "carries its picture sets as named sets")
  end
  if sets[1] == nil then
    return ownedActivation(args, context, kind, "attacker")
  end
  local activation = Support.activation({ battlerTarget = sets[1] }, context)
  if activation == nil then
    Support.malformed(kind, "collects a battler picture the occurrence presents")
  end
  return activation --[[@as table<string, unknown>]]
end

---@class SourceTimedSlideOutTransform
---@field _activation table<string, unknown> picture the slide owns
---@field _legs table<integer, table<string, number>> per-leg offsets the run walks
---@field _leg integer legs behind the run
---@field _legStart boolean the next frame starts a leg
---@field _legY integer vertical offset of the current leg
---@field _zOffset integer depth offset of the current leg
---@field _lastX integer? truncated column the last leg reached
---@field _sameSide boolean the attacker and defender share a side
---@field _selector string? portrait selector currently published for the picture
---@field _shadowAdjustY boolean the run's shadow Y adjust request
---@field _motion SourceTimedLinearMotion? horizontal leg under advancement
---@field _phase string current native state

---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable slide and transform task
local function newSlideOutAndTransform(kind, args, context, services)
  local activation = selectedActivation(args, context, kind)
  local attacker = Support.requiredActivation({ battlerTarget = "attacker" }, context, kind)
  local defender = Support.requiredActivation({ battlerTarget = "target" }, context, kind)
  -- The native slides the attacker toward its own side and across to the
  -- opposite picture column, so a player-side attacker keeps the positive
  -- direction value of SLIDE_TRANSFORM's leg table.
  local direction = sideSign(context, attacker, kind)
  local attackerType = battlerType(context, attacker.combatant, kind, "resolves the row of the battler it slides")
  local defenderType = battlerType(context, defender.combatant, kind, "resolves the row of the battler it crosses")
  local rowShift = BATTLER_ROWS[defenderType] - BATTLER_ROWS[attackerType]
  local attackerColumn = BATTLER_COLUMNS[attackerType]
  local activationType =
    battlerType(context, activation.combatant, kind, "resolves the column of the picture it slides")
  local authoredColumn = BATTLER_COLUMNS[activationType]
  -- Player-side battler types are even, enemy-side odd: the facing
  -- reload only runs across sides.
  local sameSide = attackerType % 2 == defenderType % 2
  local authoredDepth = BATTLER_DEPTHS[activationType]
  local legDepths = direction > 0 and { 10, -650, authoredDepth } or { -650, 10, authoredDepth }
  local nearEdge = direction > 0 and 335 or -80
  local farEdge = direction > 0 and -80 or 335
  local legs = {
    { fromX = 0, toX = nearEdge - authoredColumn, y = 0, z = legDepths[1] - authoredDepth },
    {
      fromX = nearEdge - authoredColumn,
      toX = farEdge - authoredColumn,
      y = rowShift,
      z = legDepths[2] - authoredDepth,
    },
    {
      fromX = farEdge - authoredColumn,
      toX = attackerColumn - authoredColumn,
      y = 0,
      z = legDepths[3] - authoredDepth,
    },
  }
  -- The currently displayed portrait selector: the resolved activation
  -- may carry it, otherwise the scene's displayed selector answers.
  ---@param self SourceTimedBody body under advancement
  ---@return string? selector the picture currently displays
  local function displayedSelector(self)
    local own = self --[[@as SourceTimedSlideOutTransform]]
    -- The scene's merged picture state reflects any facing this run
    -- already published, so it answers before the activation record.
    local scene = self:scene()
    if type(scene.displayedPortraitSelector) == "function" then
      local shown = scene.displayedPortraitSelector(scene, own._activation)
      if type(shown) == "string" then
        return shown
      end
    end
    if type(own._activation.portraitSelector) == "string" then
      return own._activation.portraitSelector --[[@as string]]
    end
    return nil
  end
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedSlideOutTransform]]
    if own._phase == "end" then
      -- The source's default case clears the shadow adjust request and
      -- destroys its task.
      self:publishPicture(own._activation, { shadowAdjustY = false })
      return true
    end
    if own._selector == nil and not own._sameSide then
      own._selector = displayedSelector(self)
    end
    if own._legStart then
      -- SLIDE_TRANSFORM_STATE_START_LEG writes the leg's picture depth,
      -- requests the shadow Y adjust that stays on for the rest of the
      -- run, and falls through to the move on this same frame. Later
      -- legs start from the truncated column the last leg reached.
      local leg = own._legs[own._leg + 1]
      own._legStart = false
      own._legY = math.floor(leg.y)
      own._zOffset = math.floor(leg.z)
      own._shadowAdjustY = true
      local fromX = own._lastX ~= nil and own._lastX or math.floor(leg.fromX)
      own._motion = Support.linear(fromX, math.floor(leg.toX), 0, 0, SLIDE_LEG_TICKS)
    end
    local motion = own._motion --[[@as SourceTimedLinearMotion]]
    if motion:step() then
      local patch = {
        pictureXOffset = Support.clampOffset(motion.x),
        pictureYOffset = Support.clampOffset(own._legY),
        zOffset = own._zOffset,
        shadowAdjustY = own._shadowAdjustY,
      }
      if own._selector ~= nil then
        patch.portraitSelector = own._selector
      end
      self:publishPicture(own._activation, patch)
      return false
    end
    -- MOVE retired: the source counts the leg, reloads the collected
    -- picture with its opposite facing for the crossing leg (and back for the
    -- return), and still writes the held pose on this frame.
    own._leg = own._leg + 1
    own._lastX = motion.x
    if own._leg >= SLIDE_LEG_COUNT then
      own._phase = "end"
    else
      own._legStart = true
    end
    local patch = {
      pictureXOffset = Support.clampOffset(motion.x),
      pictureYOffset = Support.clampOffset(own._legY),
      zOffset = own._zOffset,
      shadowAdjustY = own._shadowAdjustY,
    }
    if not own._sameSide and own._leg < SLIDE_LEG_COUNT then
      local selector = own._selector or displayedSelector(self)
      if type(selector) == "string" then
        if selector:sub(-5) == "/back" then
          own._selector = selector:sub(1, -6) .. "/front"
        elseif selector:sub(-6) == "/front" then
          own._selector = selector:sub(1, -7) .. "/back"
        end
      end
    end
    if own._selector ~= nil then
      patch.portraitSelector = own._selector
    end
    self:publishPicture(own._activation, patch)
    return false
  end
  return Support.newBody(kind, services, {
    _activation = activation,
    _legs = legs,
    _leg = 0,
    _legStart = true,
    _legY = 0,
    _zOffset = 0,
    _lastX = nil,
    _sameSide = sameSide,
    _selector = nil,
    _shadowAdjustY = false,
    _motion = nil,
    _phase = "legs",
  }, advance)
end

ShakeAndPalette["pokemon-picture-selected-pair-transition"] = newSlideOutAndTransform

return ShakeAndPalette
