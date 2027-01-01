-- Source-timed native battle animation bodies: the sprite formation family.
-- Each entry maps one producer task kind to its body constructor and
-- reproduces one overlay-07 callback that spreads script-created copies of the
-- attacker's battler sprite into an afterimage formation
-- (battle_anim_move_effects.c in the pinned pret/pokeheartgold tree). See
-- Support.lua for the journaled write seams and the lifecycle every body
-- shares.

local Support = require("libs.hgss.src.presentation.sourceTimed.Support")

local SpriteFormation = {}

-- The natives in this family address their own battler
-- (BattleAnimSystem_GetAttacker), so the occurrence's attacker picture is the
-- one the body owns. A produced battlerTarget keeps its word; without one the
-- side resolves the presented activation directly, and the producer lowers no
-- battler target for these selectors. The shake branch below addresses the
-- defender instead, so the role names the side the native reads.
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under diagnosis
---@param role string? "attacker" or "target" side the native addresses
---@return table<string, unknown> combatant and activation pair behind the owned picture
local function ownedActivation(args, context, kind, role)
  if args.activation ~= nil or args.battlerTarget ~= nil then
    return Support.requiredActivation(args, context, kind)
  end
  return Support.requiredActivation({ battlerTarget = role or "attacker" }, context, kind)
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

-- gBattleAnimDarkSpriteDrawFlags (asm/battle_anim_data.s): the partner
-- afterimage of a battler is drawn only for battler types 2 and 5. A
-- battler the topology does not present keeps its afterimage hidden.
---@param context table<string, unknown> occurrence-bound playback context
---@param combatant number combatant whose partner copy is under reading
---@return boolean shown true when the partner copy draws
local function partnerShown(context, combatant)
  local topology = type(context) == "table" and context.topology or nil
  local candidates = {}
  if type(topology) == "table" then
    candidates[#candidates + 1] = topology.attacker
    candidates[#candidates + 1] = topology.defender
    if type(topology.targets) == "table" then
      for _, target in ipairs(topology.targets) do
        candidates[#candidates + 1] = target
      end
    end
    local sources = type(context.sourceBattlers) == "table" and context.sourceBattlers or topology.sourceBattlers
    if type(sources) == "table" then
      for _, candidate in ipairs(sources) do
        candidates[#candidates + 1] = candidate
      end
    end
  end
  for _, candidate in ipairs(candidates) do
    if type(candidate) == "table" and candidate.combatant == combatant then
      return candidate.sideType == 2 or candidate.sideType == 5
    end
  end
  return false
end

-- gBattleAnimSquashAfterimageDelays (asm/battle_anim_data.s): the frames each
-- of the three copies waits before its five-tick 100 -> 5 squash.
local SQUASH_AFTERIMAGE_DELAYS = { 2, 7, 13 }
local SQUASH_SCALE_START = 100
local SQUASH_SCALE_END = 5
local SQUASH_SCALE_DIVISOR = 100
local SQUASH_SCALE_TICKS = 5
local SQUASH_ROUNDS = 3
local SQUASH_BLEND_A = 12 -- reg_G2_BLDALPHA written by the callback
local SQUASH_BLEND_B = 6
local SQUASH_IDENTITY_SCALE = 256

---@class SourceTimedSquashCopy
---@field state string delay, scale, or done inside a squash round
---@field timer integer delay frames spent
---@field motion SourceTimedScaleMotion? scale leg under advancement

---@class SourceTimedThreeSpriteSquash
---@field _activation table<string, unknown> attacker picture the squash owns
---@field _inset integer battler picture height behind the row alignment
---@field _ownerKey string occurrence identity behind the three copies
---@field _phase string current native state
---@field _round integer squash rounds completed
---@field _copies SourceTimedSquashCopy[] the three afterimage copies

-- BattleAnimUtil_InitScaleMotionXY row of the squash and restore legs: the
-- source moves both axes between the same 1/100 scale words.
---@param startWord integer start scale word
---@param endWord integer end scale word
---@return SourceTimedScaleMotion scale motion record
local function squashMotion(startWord, endWord)
  return Support.scaleMotion(startWord, endWord, startWord, endWord, SQUASH_SCALE_DIVISOR, SQUASH_SCALE_TICKS)
end

-- One copy's stepped scale and aligned row for this frame.
---@param sourceTimedBody SourceTimedBody body under publication
---@param own SourceTimedThreeSpriteSquash run state behind the pose
---@param copyIndex integer copy under publication, 1..3
local function publishSquashCopy(sourceTimedBody, own, copyIndex)
  local motion = own._copies[copyIndex].motion --[[@as SourceTimedScaleMotion]]
  local scene = sourceTimedBody:scene()
  scene.setBattlerSpriteScale(scene, own._ownerKey, copyIndex - 1, motion.x, motion.y)
  scene.applyBattlerSpriteOffset(scene, own._ownerKey, copyIndex - 1, 0, Support.alignY(0, own._inset, motion.curY, 0))
end

-- BattleAnimFunc_AttackerSquashAfterimages (battle_anim_move_effects.c,
-- selector 22 of gBattleAnimFuncTable) runs three rounds in which three
-- translucent script-created copies of the attacker's battler sprite wait
-- out gBattleAnimSquashAfterimageDelays, squash to 5/100 over five ticks
-- each, and re-seat at full size through the show state before the next
-- round; the presented picture stays vanished for the whole run. After the
-- third round the copies turn opaque and grow back together, and the
-- destroy frame releases the picture.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable afterimage squash task
local function newThreeSpriteSquash(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind)
  local inset = Support.pictureInsetFor(parameters, activation, kind)
  local ownerKey = slotOwnerKey(context, kind)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedThreeSpriteSquash]]
    local phase = own._phase
    if phase == "done" then
      -- SQUASH_AFTERIMAGES default case: the source clears the picture crop
      -- (POKEPIC_VISIBLE goes FALSE) and destroys its task.
      self:publishPicture(own._activation, { vanished = false, pictureVisible = false })
      return true
    end
    self:drawBattlerSprites()
    if phase == "show-pic" then
      -- SQUASH_AFTERIMAGES_STATE_SHOW_PIC: the presented mon stays vanished
      -- behind its copies; the squash round starts on the following frame.
      self:publishPicture(own._activation, { vanished = true })
      own._phase = "squash"
      return false
    end
    if phase == "squash" then
      local done = 0
      for index = 1, 3 do
        local copy = own._copies[index]
        if copy.state == "delay" then
          -- SQUASH_AFTERIMAGE_STATE_DELAY: the frame that spends the delay
          -- only initializes the squash motion.
          copy.timer = copy.timer + 1
          if copy.timer >= SQUASH_AFTERIMAGE_DELAYS[index] then
            copy.motion = squashMotion(SQUASH_SCALE_START, SQUASH_SCALE_END)
            copy.state = "scale"
          end
        elseif copy.state == "scale" then
          -- SQUASH_AFTERIMAGE_STATE_SCALE: every stepped frame writes the
          -- affine pair and the aligned row; the exhausted frame only
          -- retires the copy, counted done from the next frame.
          if copy.motion:step() then
            publishSquashCopy(self, own, index)
          else
            copy.state = "done"
          end
        else
          done = done + 1
        end
      end
      if done < 3 then
        return false
      end
      own._round = own._round + 1
      if own._round >= SQUASH_ROUNDS then
        own._phase = "start-restore"
        return false
      end
      -- The round reset re-seats every copy at its authored scale and row
      -- and returns to the show state with the delay timers cleared.
      local scene = self:scene()
      for index = 1, 3 do
        local copy = own._copies[index]
        copy.state = "delay"
        copy.timer = 0
        copy.motion = nil
        scene.setBattlerSpriteScale(scene, own._ownerKey, index - 1, SQUASH_IDENTITY_SCALE, SQUASH_IDENTITY_SCALE)
        scene.applyBattlerSpriteOffset(scene, own._ownerKey, index - 1, 0, 0)
      end
      own._phase = "show-pic"
      return false
    end
    if phase == "start-restore" then
      -- SQUASH_AFTERIMAGES_STATE_START_RESTORE: every copy returns to the
      -- normal OAM mode and starts its restore motion.
      local scene = self:scene()
      for index = 1, 3 do
        scene.setBattlerSpriteOamMode(scene, own._ownerKey, index - 1, "normal")
        own._copies[index].motion = squashMotion(SQUASH_SCALE_END, SQUASH_SCALE_START)
      end
      own._phase = "restore"
      return false
    end
    -- SQUASH_AFTERIMAGES_STATE_RESTORE: stepped frames write each copy; the
    -- frame every copy exhausts hands over to the destroy frame.
    local done = 0
    for index = 1, 3 do
      if own._copies[index].motion:step() then
        publishSquashCopy(self, own, index)
      else
        done = done + 1
      end
    end
    if done >= 3 then
      own._phase = "done"
    end
    return false
  end
  local scene = Support.checkScene(services, kind)
  for _, name in ipairs({
    "setBattlerSpriteScale",
    "setBattlerSpriteOamMode",
    "setAnimationSpriteDrawPriority",
    "applyBattlerSpriteOffset",
  }) do
    if type(scene[name]) ~= "function" then
      Support.malformed(kind, "needs its scene " .. name .. " seam")
    end
  end
  local copies = {}
  for index = 1, 3 do
    copies[index] = { state = "delay", timer = 0, motion = nil }
  end
  local body = Support.newBody(kind, services, {
    _activation = activation,
    _inset = inset,
    _ownerKey = ownerKey,
    _phase = "show-pic",
    _round = 0,
    _copies = copies,
  }, advance)
  -- The callback puts every copy in XLU mode at its own draw priority and
  -- authored scale, and writes the battlefield blend pair, before its task
  -- starts; no state of the machine touches the pair again.
  for slot = 0, 2 do
    scene.setBattlerSpriteOamMode(scene, ownerKey, slot, "translucent")
    scene.setAnimationSpriteDrawPriority(scene, slot, slot + 1)
    scene.setBattlerSpriteScale(scene, ownerKey, slot, SQUASH_IDENTITY_SCALE, SQUASH_IDENTITY_SCALE)
  end
  body:writeScalar({ blendCoefficientA = SQUASH_BLEND_A, blendCoefficientB = SQUASH_BLEND_B })
  return body
end

SpriteFormation["pokemon-picture-three-sprite-affine-transition"] = newThreeSpriteSquash

-- BattleAnimUtil_InitValueMotion / UpdateValueMotion: the per-tick step is the
-- fixed-point step shifted back down as a whole value, so a ramp lands on its
-- endpoint or up to one unit short of it and never overshoots.
---@class SourceTimedValueRamp
---@field value integer current whole native value
---@field stepSize integer whole step per tick
---@field remaining integer ticks left behind the ramp
local ValueRamp = {}
ValueRamp.__index = ValueRamp

---@param start integer native value at the first tick
---@param finish integer native value after the last tick
---@param ticks integer positive step count
---@return SourceTimedValueRamp whole-value ramp
local function valueRamp(start, finish, ticks)
  assert(type(ticks) == "number" and ticks >= 1, "value ramps name a positive tick count")
  local stepSize = math.floor(
    Support.fxStep(math.floor(start) * Support.FX32_ONE, math.floor(finish) * Support.FX32_ONE, ticks)
      / Support.FX32_ONE
  )
  return setmetatable({ value = math.floor(start), stepSize = stepSize, remaining = ticks }, ValueRamp)
end

---@param self SourceTimedValueRamp ramp under advancement
---@return boolean active true while the ramp had a tick to spend
function ValueRamp:step()
  if self.remaining == 0 then
    return false
  end
  self.value = self.value + self.stepSize
  self.remaining = self.remaining - 1
  return true
end

-- POKEPIC_ZROT stores a 16-bit angle index, so a negative signed native value
-- lands on the word the register keeps.
---@param value integer signed native rotation angle
---@return integer clamped angle index in 0..65535
local function angleIndex(value)
  return Support.clampRotation(value % 65536)
end

-- A lowered script operand the native reads as an integer word.
---@param parameters table<string, unknown> compiled parameter record
---@param name string lowered operand name
---@param kind string task kind under diagnosis
---@return integer? whole lowered operand, absent when the producer lowered none
local function wholeOperand(parameters, name, kind)
  local value = parameters[name]
  if value == nil then
    return nil
  end
  if type(value) ~= "number" or value % 1 ~= 0 then
    Support.malformed(kind, "carries its " .. name .. " operand as a whole source word")
  end
  return value
end

-- gBattleAnimRockAttackerSteps (asm/battle_anim_data.s): five BattleAnimRockStep
-- rows of {angle, duration}. The rock machine plays every row twice, once from
-- its negative angle and once back, and the parity of the pass picks which leg
-- the row starts on.
local ROCK_ROTATION_STEPS = {
  { angle = 0x0E38, duration = 3 },
  { angle = 0x0AAA, duration = 3 },
  { angle = 0x071C, duration = 2 },
  { angle = 0x038E, duration = 2 },
  { angle = 0x0000, duration = 1 },
}

---@class SourceTimedRockRotation
---@field _activation table<string, unknown> attacker picture the rotation owns
---@field _phase string current native state
---@field _row integer gBattleAnimRockAttackerSteps row under play
---@field _flip boolean the next pass reads the row from its positive angle
---@field _rocking boolean the current pass still owns a rotation motion
---@field _motion SourceTimedValueRamp? rotation motion under advancement

-- BattleAnimTask_RockAttacker (battle_anim_move_effects.c): the start state
-- seats one row's motion and falls through into the rocking state on the same
-- frame, so a pass spends its duration frames turning the picture and one frame
-- finding the motion exhausted. The exhausted frame either returns to the start
-- state or leaves for the destroy frame once the fifth row is behind it.
---@param kind string task kind under construction
---@param activation table<string, unknown> attacker picture the rotation owns
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable rock rotation task
local function newRockRotation(kind, activation, services)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedRockRotation]]
    if own._phase == "end" then
      -- ROCK_ATTACKER default case: the source writes the upright angle back
      -- and destroys its task. The callback's POKEPIC_YPIVOT 100 rides the
      -- write, so the sway turns about a point below the picture centre.
      self:publishPicture(own._activation, { rotationZ = 0, pivotY = 100 })
      return true
    end
    if not own._rocking then
      -- ROCK_ATTACKER_STATE_START_ROCK reads the row before the parity flips
      -- and before the row index advances for the return leg.
      local row = ROCK_ROTATION_STEPS[own._row + 1]
      local from, to = -row.angle, row.angle
      if own._flip then
        from, to = row.angle, -row.angle
      end
      own._motion = valueRamp(from, to, row.duration)
      if own._flip then
        own._row = own._row + 1
      end
      own._flip = not own._flip
      own._rocking = true
    end
    local motion = own._motion --[[@as SourceTimedValueRamp]]
    if motion:step() then
      -- ROCK_ATTACKER_STATE_ROCK writes the turned angle every active frame.
      self:publishPicture(own._activation, { rotationZ = angleIndex(motion.value), pivotY = 100 })
      return false
    end
    own._rocking = false
    if own._row >= #ROCK_ROTATION_STEPS then
      own._phase = "end"
    end
    return false
  end
  return Support.newBody(kind, services, {
    _activation = activation,
    _phase = "rock",
    _row = 0,
    _flip = false,
    _rocking = false,
    _motion = nil,
  }, advance)
end

---@class SourceTimedDefenderShake
---@field _activation table<string, unknown> target picture the shake owns
---@field _phase string current native state
---@field _shake SourceTimedShake target displacement under advancement
---@field _sumX integer accumulated horizontal shake offset
---@field _sumY integer accumulated vertical shake offset

-- BattleAnimTask_ShakePic (battle_anim_move_effects.c): the init frame only
-- seats BattleAnimUtil_InitShake, every active frame writes the picture's
-- live position plus the shake offset, and the frame that finds the
-- rounds spent hands over to the destroy frame.
---@param kind string task kind under construction
---@param activation table<string, unknown> target picture the shake owns
---@param shake SourceTimedShake target displacement under advancement
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable target shake task
local function newTargetShake(kind, activation, shake, services)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedDefenderShake]]
    if own._phase == "init" then
      -- SHAKE_PIC_STATE_INIT seats the shake and returns without a write.
      own._phase = "shake"
      return false
    end
    if own._phase == "end" then
      -- SHAKE_PIC default case: the source destroys its task.
      return true
    end
    if own._shake:step() then
      -- SHAKE_PIC_STATE_SHAKE re-reads the live picture position every
      -- tick and adds the shake offset, so held offsets accumulate
      -- across frames instead of replaying against the authored row.
      own._sumX = own._sumX + own._shake.x
      own._sumY = own._sumY + own._shake.y
      self:publishPicture(own._activation, {
        pictureXOffset = Support.clampOffset(own._sumX),
        pictureYOffset = Support.clampOffset(own._sumY),
      })
      return false
    end
    own._phase = "end"
    return false
  end
  return Support.newBody(kind, services, {
    _activation = activation,
    _phase = "init",
    _shake = shake,
    _sumX = 0,
    _sumY = 0,
  }, advance)
end

-- BattleAnimFunc_RockOrShakeAttacker (battle_anim_move_effects.c, selector 27
-- of gBattleAnimFuncTable): the callback sets the attacker picture's Y pivot to
-- 100 and reads script arg 0 as its branch selector. A zero selector runs the
-- rock task on the attacker picture's Z rotation; any other selector shakes the
-- defender picture with script args 1..4 as amplitude, interval, and count (arg
-- 5 is stored in the work and never read). The scene presents one picture per
-- battler, so the body owns exactly the picture its branch writes.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable rock or shake task
local function newRockOrShakeAttacker(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local selector = wholeOperand(parameters, "shake", kind)
  if selector == nil or selector == 0 then
    return newRockRotation(kind, ownedActivation(args, context, kind), services)
  end
  local ampX = wholeOperand(parameters, "shakeAmpX", kind)
  local ampY = wholeOperand(parameters, "shakeAmpY", kind)
  local interval = wholeOperand(parameters, "shakeInterval", kind)
  local count = wholeOperand(parameters, "shakeCount", kind)
  if ampX == nil or ampY == nil or interval == nil or count == nil then
    Support.malformed(kind, "reads the shake amplitude, interval, and count words its selector names")
  end
  return newTargetShake(
    kind,
    ownedActivation(args, context, kind, "target"),
    Support.shake(
      math.floor(ampX --[[@as number]]),
      math.floor(ampY --[[@as number]]),
      math.floor(interval --[[@as number]]),
      math.floor(count --[[@as number]])
    ),
    services
  )
end

SpriteFormation["battle-background-picture-scroll-oscillation"] = newRockOrShakeAttacker

-- BattleAnimUtil_InitScaleMotionXY / InitScaleMotion divisor of every affine
-- pair the dark sprite jump seats, in 1/100 scale words.
local DARK_JUMP_SCALE_DIVISOR = 10
local DARK_JUMP_STRETCH_TICKS = 8 -- InitScaleMotionXY(stretch, 10, 10, 10, 20, 10, 8)
local DARK_JUMP_SHRINK_TICKS = 4 -- InitScaleMotion(scale, 10, 10, 1, 4)
local DARK_JUMP_STRETCH_TIMER = 6 -- work->partTimer behind the stretching frames
local DARK_JUMP_DELAY_TIMER = 2 -- work->timer behind the delay state
local DARK_JUMP_DROP_PIXELS = 64 -- the falling copy's reach above its row
local DARK_JUMP_PIVOT_PIXELS = 40 -- ManagedSprite_SetAffineTranslation(0, 40) of the falling copy
local DARK_JUMP_DROP_TICKS = 8 -- InitLinearMotion(drop, x, x, y - 64, y, 8)
local DARK_JUMP_SPRITE_WEIGHT = 8 -- work->blend end weight of the sprite side
local DARK_JUMP_BACKGROUND_WEIGHT = 16 -- and of the battlefield side
local DARK_JUMP_BLEND_TICKS = 8
local DARK_JUMP_DARKEN = 8 -- PaletteData_BlendPalettes toward black at coefficient 8

---@class SourceTimedAffinePairJump
---@field _ownerKey string occurrence identity behind the four copies
---@field _showAttackerPartner boolean whether the attacker partner copy draws
---@field _showDefenderPartner boolean whether the defender partner copy draws
---@field _inset integer battler picture height behind the row alignment
---@field _phase string current native state
---@field _part string current rise or drop part state
---@field _partTimer integer frames left inside the current part state
---@field _timer integer delay frames left behind the fall
---@field _stretch SourceTimedScaleMotion? stretched pair under advancement
---@field _scale SourceTimedScaleMotion? shrinking width leg under advancement
---@field _drop SourceTimedLinearMotion? falling leg under advancement
---@field _ramp SourceTimedLinearMotion? coefficient walk under advancement
---@field _rampDone boolean the queued walk reported its closing frame

-- BattleAnimUtil_AlignSpriteToScale rows the rising copy: the written picture Y
-- is that row plus half the height the current scale gains.
---@param sourceTimedBody SourceTimedBody body under publication
---@param own SourceTimedAffinePairJump run state behind the pose
---@param width integer whole 1/256 affine width
---@param height integer whole 1/256 affine height
---@param scale integer fixed-point scale behind the row alignment
local function publishRise(sourceTimedBody, own, width, height, scale)
  local scene = sourceTimedBody:scene()
  scene.setBattlerSpriteScale(scene, own._ownerKey, 0, width, height)
  scene.applyBattlerSpriteOffset(scene, own._ownerKey, 0, 0, Support.alignY(0, own._inset, scale, 0))
end

-- ManagedSprite_SetPositionXY of the falling copy against its authored row,
-- together with the affine pair it carries. The copy's (0, 40) affine
-- translation scales about a point forty pixels below its center, so the
-- row offset gains the pivot term 40 * (1 - heightScale / 256).
---@param sourceTimedBody SourceTimedBody body under publication
---@param own SourceTimedAffinePairJump run state behind the pose
local function publishDrop(sourceTimedBody, own)
  local stretch = own._stretch --[[@as SourceTimedScaleMotion]]
  local drop = own._drop --[[@as SourceTimedLinearMotion]]
  local scene = sourceTimedBody:scene()
  scene.setBattlerSpriteScale(scene, own._ownerKey, 1, stretch.x, stretch.y)
  local pivot = math.floor(DARK_JUMP_PIVOT_PIXELS * (256 - stretch.y) / 256)
  scene.applyBattlerSpriteOffset(scene, own._ownerKey, 1, 0, Support.clampOffset(drop.y + pivot))
end

-- BattleAnimFunc_DarkSpriteJump (battle_anim_effects.c, selector 32 of
-- gBattleAnimFuncTable): the machine walks the battlefield blend pair from 0/16
-- to 8/8, stretches the attacker's rising copy from 1.0 to twice its height,
-- shrinks its width to a tenth, hides it, drops the defender's falling copy from
-- sixty-four pixels above through an eight-frame fall and a widening landing
-- leg, and walks the pair back out. The callback never touches a Pokepic
-- attribute: it drives four script-created managed sprite copies. Slots 0
-- and 1 are XLU at OAM priority 1 and draw priority 100, darkened toward
-- black at coefficient 8 while shown; slots 2 and 3 are the partner
-- afterimages gated by gBattleAnimDarkSpriteDrawFlags. Both real pictures
-- stand still throughout.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable affine pair jump task
local function newAffinePairJump(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local attacker = ownedActivation(args, context, kind)
  local inset = Support.pictureInsetFor(parameters, attacker, kind)
  local defender = ownedActivation(args, context, kind, "target")
  local ownerKey = slotOwnerKey(context, kind)
  local showAttackerPartner = partnerShown(context, attacker.combatant --[[@as number]])
  local showDefenderPartner = partnerShown(context, defender.combatant --[[@as number]])
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedAffinePairJump]]
    self:drawBattlerSprites()
    -- The queued coefficient walk (BattleAnimUtil_StartBlendAlphaMotion) writes
    -- reg_G2_BLDALPHA once per tick; its closing frame only reports itself done.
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
    if phase == "fade-in" then
      -- DARK_JUMP_STATE_FADE_IN: BattleAnimUtil_SetBlendWithBattleBg(0, 16) then
      -- the walk toward the sprite and battlefield weights of 8.
      self:writeScalar({ blendCoefficientA = 0, blendCoefficientB = DARK_JUMP_BACKGROUND_WEIGHT })
      own._ramp = Support.linear(
        0,
        DARK_JUMP_SPRITE_WEIGHT,
        DARK_JUMP_BACKGROUND_WEIGHT,
        DARK_JUMP_SPRITE_WEIGHT,
        DARK_JUMP_BLEND_TICKS
      )
      own._rampDone = false
      own._phase = "wait-fade-in"
      return false
    end
    if phase == "wait-fade-in" then
      if not own._rampDone then
        return false
      end
      -- DARK_JUMP_STATE_WAIT_FADE_IN retired: BattleAnimTask_DarkSpriteJumpStartRise
      -- seats both motions, shows the rising copy, and writes its authored
      -- affine scale without aligning the row on this frame.
      own._stretch = Support.scaleMotion(10, 10, 10, 20, DARK_JUMP_SCALE_DIVISOR, DARK_JUMP_STRETCH_TICKS)
      own._scale = Support.scaleMotion(10, 1, 10, 1, DARK_JUMP_SCALE_DIVISOR, DARK_JUMP_SHRINK_TICKS)
      own._partTimer = DARK_JUMP_STRETCH_TIMER
      own._part = "stretch"
      own._phase = "rise"
      publishRise(self, own, own._stretch.x, own._stretch.y, own._stretch.curY)
      local scene = self:scene()
      scene.setAnimationSpriteDrawFlag(scene, 2, own._showAttackerPartner)
      scene.setAnimationSpriteDrawFlag(scene, 0, true)
      scene.setAnimationSpritePaletteBlend(scene, 0, DARK_JUMP_DARKEN, 0)
      return false
    end
    if phase == "rise" then
      if own._part == "stretch" then
        -- JUMP_RISE_STATE_STRETCH: the stretched pair writes its scale and the
        -- row aligned to it, and the frame after the seventh one re-seats the
        -- pair for the width leg.
        own._stretch:step()
        publishRise(self, own, own._stretch.x, own._stretch.y, own._stretch.curY)
        own._partTimer = own._partTimer - 1
        if own._partTimer < 0 then
          own._part = "scale"
          own._stretch = Support.scaleMotion(10, 1, 20, 20, DARK_JUMP_SCALE_DIVISOR, DARK_JUMP_SHRINK_TICKS)
        end
        return false
      end
      -- JUMP_RISE_STATE_SCALE: the stretch keeps advancing for the row, and the
      -- shrinking width leg supplies the written width.
      own._stretch:step()
      if own._scale:step() then
        publishRise(self, own, own._scale.x, own._stretch.y, own._stretch.curY)
        return false
      end
      own._part = "done"
      own._phase = "delay"
      own._timer = DARK_JUMP_DELAY_TIMER
      -- The exhausted frame hides the rising copy and its partner afterimage
      -- (ManagedSprite_SetDrawFlag); neither picture was ever posed.
      local scene = self:scene()
      scene.setAnimationSpriteDrawFlag(scene, 2, false)
      scene.setAnimationSpriteDrawFlag(scene, 0, false)
      return false
    end
    if phase == "delay" then
      own._timer = own._timer - 1
      if own._timer >= 0 then
        return false
      end
      -- DARK_JUMP_STATE_DELAY retired: BattleAnimTask_DarkSpriteJumpStartDrop
      -- seats the falling leg and the widening pair, shows the falling copy,
      -- and spends the leg's first step on this frame.
      own._drop = Support.linear(0, 0, -DARK_JUMP_DROP_PIXELS, 0, DARK_JUMP_DROP_TICKS)
      own._stretch = Support.scaleMotion(2, 10, 20, 10, DARK_JUMP_SCALE_DIVISOR, DARK_JUMP_DROP_TICKS)
      own._drop:step()
      own._partTimer = DARK_JUMP_STRETCH_TIMER
      own._part = "fall"
      own._phase = "drop"
      publishDrop(self, own)
      local scene = self:scene()
      scene.setAnimationSpriteDrawFlag(scene, 3, own._showDefenderPartner)
      scene.setAnimationSpriteDrawFlag(scene, 1, true)
      scene.setAnimationSpritePaletteBlend(scene, 1, DARK_JUMP_DARKEN, 0)
      return false
    end
    if phase == "drop" then
      if own._part == "fall" then
        -- JUMP_DROP_STATE_FALL: only the falling leg writes while the widening
        -- pair waits for the landing.
        own._partTimer = own._partTimer - 1
        own._drop:step()
        publishDrop(self, own)
        if own._partTimer < 0 then
          own._part = "land"
        end
        return false
      end
      -- JUMP_DROP_STATE_LAND: every frame, including the exhausted one, writes
      -- the widening pair; the falling leg has nothing left to spend.
      own._drop:step()
      local active = own._stretch:step()
      publishDrop(self, own)
      if active then
        return false
      end
      own._part = "done"
      own._phase = "fade-out"
      own._ramp = Support.linear(
        DARK_JUMP_SPRITE_WEIGHT,
        0,
        DARK_JUMP_SPRITE_WEIGHT,
        DARK_JUMP_BACKGROUND_WEIGHT,
        DARK_JUMP_BLEND_TICKS
      )
      own._rampDone = false
      return false
    end
    if phase == "fade-out" then
      -- DARK_JUMP_STATE_FADE_OUT retires on the frame the walk reports itself
      -- done, so the following frame is the destroy frame.
      if own._rampDone then
        own._phase = "end"
      end
      return false
    end
    -- DARK_JUMP_STATE_END: the source destroys its task without a write.
    return true
  end
  local body = Support.newBody(kind, services, {
    _ownerKey = ownerKey,
    _showAttackerPartner = showAttackerPartner,
    _showDefenderPartner = showDefenderPartner,
    _inset = inset or 0,
    _phase = "fade-in",
    _part = "stretch",
    _partTimer = 0,
    _timer = 0,
    _stretch = nil,
    _scale = nil,
    _drop = nil,
    _ramp = nil,
    _rampDone = false,
  }, advance)
  local scene = body:scene()
  for _, name in ipairs({
    "setBattlerSpriteScale",
    "setBattlerSpriteOamMode",
    "setAnimationSpritePriority",
    "setAnimationSpriteDrawPriority",
    "setAnimationSpriteDrawFlag",
    "setAnimationSpritePaletteBlend",
    "applyBattlerSpriteOffset",
  }) do
    if type(scene[name]) ~= "function" then
      Support.malformed(kind, "needs its scene " .. name .. " seam")
    end
  end
  -- The callback seats both dark copies in XLU mode at priority 1 and draw
  -- priority 100, hidden, with all four slots' draw flags cleared.
  for _, slot in ipairs({ 0, 1 }) do
    scene.setBattlerSpriteOamMode(scene, ownerKey, slot, "translucent")
    scene.setAnimationSpritePriority(scene, slot, 1)
    scene.setAnimationSpriteDrawPriority(scene, slot, 100)
  end
  for slot = 0, 3 do
    scene.setAnimationSpriteDrawFlag(scene, slot, false)
  end
  return body
end

SpriteFormation["pokemon-picture-managed-sprite-affine-pair-transition"] = newAffinePairJump

return SpriteFormation
