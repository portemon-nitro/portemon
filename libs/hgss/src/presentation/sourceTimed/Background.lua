-- Source-timed native battle animation bodies: the background wave family.
-- Each entry maps one producer task kind to its body constructor and
-- reproduces one overlay-07 callback that waves a scanline effect over a
-- battler picture (battle_anim_effects.c, battle_anim_move_effects.c in the
-- pinned pret/pokeheartgold tree). See Support.lua for the journaled write
-- seams and the lifecycle every body shares.

local PresentationFxMath = require("libs.hgss.src.presentation.PresentationFxMath")
local Support = require("libs.hgss.src.presentation.sourceTimed.Support")

local Background = {}

-- The natives in this family address one battler of their own
-- (BattleAnimSystem_GetDefender for the defender wave,
-- BattleAnimSystem_GetAttacker for the attacker wave), so the occurrence's
-- picture on that side is the one the body owns. A produced battlerTarget
-- keeps its word; without one the side resolves the presented activation
-- directly, and the producer lowers no battler target for these selectors.
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param kind string task kind under diagnosis
---@param role string "attacker" or "target" side the native addresses
---@return table<string, unknown> combatant and activation pair behind the owned picture
local function ownedActivation(args, context, kind, role)
  if args.activation ~= nil or args.battlerTarget ~= nil then
    return Support.requiredActivation(args, context, kind)
  end
  return Support.requiredActivation({ battlerTarget = role }, context, kind)
end

-- The occurrence topology binding behind one presented combatant.
---@param context table<string, unknown> occurrence-bound playback context
---@param combatant number combatant whose binding is under reading
---@return table<string, unknown>? frozen topology binding
local function topologyBinding(context, combatant)
  local topology = type(context) == "table" and context.topology or nil
  if type(topology) ~= "table" then
    return nil
  end
  local candidates = { topology.attacker }
  local targets = topology.targets
  if type(targets) == "table" then
    for _, target in ipairs(targets) do
      candidates[#candidates + 1] = target
    end
  end
  for _, candidate in ipairs(candidates) do
    if type(candidate) == "table" and candidate.combatant == combatant then
      return candidate
    end
  end
  return nil
end

-- BattleAnimUtil_GetBattlerType: the native battler type of one presented
-- combatant, read from the occurrence topology.
---@param context table<string, unknown> occurrence-bound playback context
---@param combatant number combatant whose battler type is under reading
---@param kind string task kind under diagnosis
---@return integer native battler type in 0..5
local function battlerType(context, combatant, kind)
  local binding = topologyBinding(context, combatant)
  local sideType = binding ~= nil and binding.sideType or nil
  if type(sideType) == "number" and sideType % 1 == 0 and sideType >= 0 and sideType <= 5 then
    return math.floor(sideType)
  end
  error("BATTLE_EFFECT_TASK_MALFORMED: kind " .. kind .. " resolves the battler type of the picture it waves", 0)
end

-- BattleAnimFunc_WaveDefenderOnBg (battle_anim_effects.c): the callback
-- blends the effect layer over the battlefield (0/16 opening pair), puts
-- the battler sprite copy in front of the 3D layer for the drawn battler
-- types or raises the effect layer for the rest, waves the effect layer
-- (step 910, amplitude 5.0 pixels, speed 100), and starts the
-- twenty-four tick coefficient walk; the blend machine then holds until
-- its down counter drops below zero before starting the mirrored walk.
local DEFENDER_BLEND_IN_START_A = 0
local DEFENDER_BLEND_IN_END_A = 8
local DEFENDER_BLEND_IN_START_B = 16
local DEFENDER_BLEND_IN_END_B = 8
local DEFENDER_BLEND_OUT_START_A = 8
local DEFENDER_BLEND_OUT_END_A = 0
local DEFENDER_BLEND_OUT_START_B = 8
local DEFENDER_BLEND_OUT_END_B = 16
local DEFENDER_BLEND_TICKS = 24
local DEFENDER_HOLD_TICKS = 32
-- BattleAnimSystem_GetBasePriority.
local BASE_BG_PRIORITY = 1

-- The callback draws its battler sprite copy only for these two native
-- battler types (BATTLER_TYPE_PLAYER_SIDE_SLOT_1 and
-- BATTLER_TYPE_ENEMY_SIDE_SLOT_2) and leaves it undrawn for every other type,
-- so the task's hide state only reaches the pokepic when the copy is drawn.
local DEFENDER_DRAWN_TYPES = {
  [2] = true,
  [5] = true,
}

---@class SourceTimedDefenderWave
---@field _activation table<string, unknown> defender picture the wave owns
---@field _hidesPicture boolean the callback drew the sprite copy the hide state reads
---@field _first integer first buffer row the wave drives
---@field _last integer last buffer row the wave drives
---@field _taskState string current native task state
---@field _blendState string current native blend state
---@field _ramp SourceTimedLinearMotion? coefficient pair under advancement
---@field _timer integer hold ticks left

---@param startA integer first EVA coefficient
---@param endA integer last EVA coefficient
---@param startB integer first EVB coefficient
---@param endB integer last EVB coefficient
---@return SourceTimedLinearMotion coefficient walk record
local function blendWalk(startA, endA, startB, endB)
  return Support.linear(startA, endA, startB, endB, DEFENDER_BLEND_TICKS) --[[@as SourceTimedLinearMotion]]
end

-- BattleAnimFunc_WaveDefenderOnBg (battle_anim_effects.c, selector 20 of
-- gBattleAnimFuncTable): the callback stages the defender as a wavy scanline
-- effect layer, hides the pokepic when the battler sprite copy is drawn,
-- cross-fades the effect layer over the battlefield for twenty-four ticks,
-- holds, fades back, and destroys its task on the frame after the reverse
-- walk reports done. The MAIN_BG palette blend toward black at level 8
-- and the effect layer's character and tilemap clear stay unreproduced:
-- the script's next CopyBattlerToBg reloads the palette in the same
-- frame, so the ghost shows undarkened.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable defender wave task
local function newDefenderWave(kind, args, context, services)
  Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "target")
  local sideType = battlerType(context, activation.combatant, kind)
  local binding = topologyBinding(context, activation.combatant)
  local pictureY = binding ~= nil and binding.pictureY or nil
  local shadowHeight = binding ~= nil and binding.shadowHeight or nil
  if type(pictureY) ~= "number" or type(shadowHeight) ~= "number" then
    Support.malformed(kind, "places the effect layer from the defender's pokepic anchor")
  end
  local center = math.floor(pictureY --[[@as number]]) - math.floor(shadowHeight --[[@as number]])
  local waveFirst = math.max(center - 40, 0)
  local waveLast = math.min(center + 40, 191)
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedDefenderWave]]
    local ramp = own._ramp
    local rampDone = false
    if ramp ~= nil then
      if ramp:step() then
        -- BattleAnimTask_BlendAlphaMotion writes the stepped pair every
        -- tick of the walk over the callback's staged plane masks.
        self:writeCompositor({
          blend = { mode = "alpha", eva = ramp.x, evb = ramp.y, evy = 0 },
        })
      else
        own._ramp = nil
        rampDone = true
      end
    end
    if own._taskState ~= "end" then
      self:writeScanlineRows(
        Support.waveRows(own._first, own._last, 910, 5 * Support.FX32_ONE, 100, self:ticks()),
        "transition"
      )
    end
    local state = own._taskState
    if state == "hide-pic" then
      -- WAVE_ON_BG_STATE_HIDE_PIC: the drawn battler sprite copy covers the
      -- defender, so the pokepic vanishes one frame after the callback and
      -- keeps drawing when the callback left the copy undrawn. The script
      -- copies the battler onto the effect layer after this callback, and
      -- that copy command rewrites the effect layer priority, so the
      -- raised priority is written again on this frame.
      self:drawBattlerSprites()
      local scene = self:scene()
      if own._hidesPicture then
        scene.setAnimationSpriteDrawFlag(scene, 0, true)
        scene.setAnimationSpritePriority(scene, 0, 2)
        self:publishPicture(own._activation, { vanished = true, pictureVisible = false })
      else
        self:writeCompositor({ priority = { transition = BASE_BG_PRIORITY, world3d = BASE_BG_PRIORITY + 1 } })
      end
      own._taskState = "wave"
      return false
    end
    if state == "wave" then
      local blend = own._blendState
      if blend == "blend-in" then
        -- WAVE_BLEND_STATE_WAIT_BLEND_IN retires on the walk's closing frame.
        if rampDone then
          own._blendState = "hold"
          own._timer = DEFENDER_HOLD_TICKS
        end
        return false
      end
      if blend == "hold" then
        -- WAVE_BLEND_STATE_HOLD counts down and starts the mirrored walk on
        -- the frame its pre-decrement drops below zero.
        own._timer = own._timer - 1
        if own._timer < 0 then
          own._blendState = "blend-out"
          own._ramp = blendWalk(
            DEFENDER_BLEND_OUT_START_A,
            DEFENDER_BLEND_OUT_END_A,
            DEFENDER_BLEND_OUT_START_B,
            DEFENDER_BLEND_OUT_END_B
          )
        end
        return false
      end
      if blend == "blend-out" then
        -- WAVE_BLEND_STATE_BLEND_OUT frees the scanline wave on the closing
        -- frame of the mirrored walk and only then reaches its done state.
        if rampDone then
          own._blendState = "done"
        end
        return false
      end
      -- WAVE_BLEND_STATE_DONE reports done, which advances the task state.
      own._taskState = "end"
      return false
    end
    -- WAVE_ON_BG_STATE_END: POKEPIC_VANISHED goes back to FALSE, the effect
    -- layer's character data and tilemap are cleared, both BG priorities are
    -- restored, and the task is destroyed. Only a picture this body hid is
    -- published again; the layer and priority writes have no scene expression.
    if own._hidesPicture then
      self:publishPicture(own._activation, { vanished = false, pictureVisible = true })
    end
    return true
  end
  local scene = Support.checkScene(services, kind)
  for _, name in ipairs({ "setAnimationSpriteDrawFlag", "setAnimationSpritePriority" }) do
    if type(scene[name]) ~= "function" then
      Support.malformed(kind, "needs its scene " .. name .. " seam")
    end
  end
  local body = Support.newBody(kind, services, {
    _activation = activation,
    _hidesPicture = DEFENDER_DRAWN_TYPES[sideType] == true,
    _first = waveFirst,
    _last = waveLast,
    _taskState = "hide-pic",
    _blendState = "blend-in",
    _ramp = blendWalk(
      DEFENDER_BLEND_IN_START_A,
      DEFENDER_BLEND_IN_END_A,
      DEFENDER_BLEND_IN_START_B,
      DEFENDER_BLEND_IN_END_B
    ),
    _timer = 0,
  }, advance)
  -- BattleAnimUtil_SetBlendBgOverBattleBg writes the opening coefficient
  -- pair before the first scheduled frame, and that frame's walk step
  -- re-writes it. Drawn battler types put sprite copy 0 in front at
  -- priority 2; the rest raise the effect layer over the 3D layer and
  -- leave the copy undrawn.
  body:writeCompositor({
    blend = { mode = "alpha", eva = DEFENDER_BLEND_IN_START_A, evb = DEFENDER_BLEND_IN_START_B, evy = 0 },
    firstTarget = { world3d = false, window = false, transition = true, battlefield = false },
    secondTarget = { world3d = true, window = false, transition = false, battlefield = true },
    objTargets = { first = false, second = true },
  })
  if DEFENDER_DRAWN_TYPES[sideType] == true then
    scene.setAnimationSpriteDrawFlag(scene, 0, true)
    scene.setAnimationSpritePriority(scene, 0, 2)
  else
    scene.setAnimationSpriteDrawFlag(scene, 0, false)
    body:writeCompositor({ priority = { transition = BASE_BG_PRIORITY, world3d = BASE_BG_PRIORITY + 1 } })
  end
  return body
end

Background["battle-background-picture-wipe-transition"] = newDefenderWave

-- BattleAnimTask_WobbleDefenderOnBgSetPhase: every phase restarts the wave
-- angle at 0x7FFF with a sixteen-tick timer and its own slope and fx32
-- amplitude.
local WOBBLE_ANGLE = 0x7FFF
local WOBBLE_TIMER = 16
local WOBBLE_PHASES = {
  { slope = 5, amplitude = 16 * Support.FX32_ONE },
  { slope = -5, amplitude = -16 * Support.FX32_ONE },
  { slope = 10, amplitude = 20 * Support.FX32_ONE },
}
-- BattleAnimTask_WobbleDefenderOnBgUpdateScanlines: the rows from eight
-- above the picture top through eight below its 80-row bottom, and the
-- per-row angle step.
local WOBBLE_ROWS_ABOVE = 8
local WOBBLE_ROWS_BELOW = 88
local WOBBLE_ANGLE_STEP = 409
local SCREEN_ROWS = 192
-- BattleAnimFunc_WobbleDefenderOnBg moves the 3D layer (BG0) behind the
-- effect layer (BG2) for these two native battler types
-- (BATTLER_TYPE_ENEMY_SIDE_SLOT_1 and BATTLER_TYPE_PLAYER_SIDE_SLOT_2):
-- BG2 takes the base priority and BG0 the base priority plus one.
local WOBBLE_RAISED_TYPES = {
  [3] = true,
  [4] = true,
}
---@class SourceTimedDefenderWobble
---@field _activation table<string, unknown> defender picture the wobble hides
---@field _owner string occurrence journal owner behind the effect layer clear
---@field _center integer native row of the defender's pokepic less its shadow height
---@field _top integer native row of the effect-layer picture top
---@field _taskState string current native task state
---@field _phase integer zero-based phase index
---@field _slope integer per-row horizontal slope in tenths of a pixel
---@field _amplitude integer fx32 wave amplitude
---@field _timer integer wobble ticks left in the phase
---@field _alternation integer one-pixel amplitude alternation sign

-- BattleAnimTask_WobbleDefenderOnBgUpdateScanlines: one full scanline
-- buffer for the effect layer. The pass flips the alternation first; each
-- row in range offsets its horizontal register by the sine of the fixed
-- phase angle stepped per row, scaled by the amplitude widened or narrowed
-- by one pixel on alternate row pairs, plus the row's truncated slope from
-- the picture center. The native writes row L's word at buffer index L - 1
-- because the HBlank DMA loads it ahead of row L, so row L shows it. The
-- scene samples a row at its position less the row offset, so the
-- register offset enters negated.
---@param own SourceTimedDefenderWobble wobble under advancement
---@return table<integer, table<string, integer>> 192 per-row offsets
local function wobbleRows(own)
  local rows = {}
  for index = 1, SCREEN_ROWS do
    rows[index] = { x = 0, y = 0 }
  end
  local start = math.max(own._top - WOBBLE_ROWS_ABOVE, 0)
  local finish = math.min(own._top + WOBBLE_ROWS_BELOW, SCREEN_ROWS)
  own._alternation = -own._alternation
  local swing = own._alternation * Support.FX32_ONE
  for line = start, finish - 1 do
    local amplitude = line % 4 >= 2 and own._amplitude + swing or own._amplitude - swing
    local sine = PresentationFxMath.sinIdx(WOBBLE_ANGLE + (line - start) * WOBBLE_ANGLE_STEP)
    local offset = PresentationFxMath.arithmeticShift(PresentationFxMath.fxMul(sine, amplitude), Support.FX32_SHIFT)
    offset = offset + PresentationFxMath.truncDiv((line - own._center) * own._slope, 10)
    rows[line + 1] = { x = 0 - offset, y = 0 }
  end
  return rows
end

-- BattleAnimFunc_WobbleDefenderOnBg (battle_anim_effects.c, selector 37 of
-- gBattleAnimFuncTable): the callback hides the defender's pokepic behind
-- the effect-layer copy CopyBattlerToBg drew, starts a scanline effect on
-- the effect layer's horizontal register, and raises the effect layer over
-- the 3D layer for the two inner battler types. The task runs three phases
-- of one set-phase tick and seventeen wobble ticks, each rewriting the
-- scanline buffer, then restores the pokepic, frees the scanline effect,
-- restores both BG priorities, and clears the effect layer's character
-- data and tilemap on its fifty-fifth tick. The battle-system
-- semi-invulnerability gate on both pokepic writes has no occurrence fact,
-- so the defender always hides.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable defender wobble task
local function newDefenderWobble(kind, args, context, services)
  Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "target")
  local sideType = battlerType(context, activation.combatant, kind)
  local binding = topologyBinding(context, activation.combatant) --[[@as table<string, unknown>]]
  local pictureY, shadowHeight = binding.pictureY, binding.shadowHeight
  if type(pictureY) ~= "number" or type(shadowHeight) ~= "number" then
    Support.malformed(kind, "places the effect layer from the defender's pokepic anchor")
  end
  local owner = context.occurrenceKey
  if type(owner) ~= "string" or owner == "" then
    Support.malformed(kind, "clears the effect layer under its occurrence")
  end
  local scene = Support.checkScene(services, kind)
  if type(scene.writeAnimationPlane) ~= "function" then
    Support.malformed(kind, "clears the effect layer through the scene plane seam")
  end
  local center = math.floor(pictureY --[[@as number]]) - math.floor(shadowHeight --[[@as number]])
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedDefenderWobble]]
    local state = own._taskState
    if state == "set-phase" then
      -- WOBBLE_STATE_SET_PHASE loads the phase and writes its first pass.
      local phase = WOBBLE_PHASES[own._phase + 1]
      own._slope = phase.slope
      own._amplitude = phase.amplitude
      own._timer = WOBBLE_TIMER
      self:writeScanlineRows(wobbleRows(own), "transition")
      own._taskState = "wobble"
      return false
    end
    if state == "wobble" then
      -- WOBBLE_STATE_WOBBLE writes one pass per tick and moves on once
      -- its pre-decremented timer drops below zero.
      own._timer = own._timer - 1
      self:writeScanlineRows(wobbleRows(own), "transition")
      if own._timer < 0 then
        own._phase = own._phase + 1
        own._taskState = own._phase < #WOBBLE_PHASES and "set-phase" or "end"
      end
      return false
    end
    -- WOBBLE_STATE_END: the pokepic shows again, the scanline effect and
    -- the priority writes go back with the body's owned writes, and the
    -- effect layer clears under the occurrence that drew it.
    self:publishPicture(own._activation, { vanished = false, pictureVisible = true })
    local ownScene = self:scene()
    ownScene.writeAnimationPlane(ownScene, own._owner, "main", "bg2", { cleared = true })
    return true
  end
  local body = Support.newBody(kind, services, {
    _activation = activation,
    _owner = owner,
    _center = center,
    _top = center - 40,
    _taskState = "set-phase",
    _phase = 0,
    _slope = 0,
    _amplitude = 0,
    _timer = 0,
    _alternation = 1,
  }, advance)
  body:publishPicture(activation, { vanished = true, pictureVisible = false })
  if WOBBLE_RAISED_TYPES[sideType] == true then
    body:writeCompositor({ priority = { transition = BASE_BG_PRIORITY, world3d = BASE_BG_PRIORITY + 1 } })
  end
  return body
end

Background["pokemon-picture-target-background-slide"] = newDefenderWobble

-- BattleAnimFunc_WaveAttackerOnBg (battle_anim_move_effects.c): the callback
-- starts the sixteen-tick coefficient walk, the wave gate waits for it, the
-- wave runs for 120 frames, and the mirrored walk follows before the restore.
local ATTACKER_BLEND_IN_START_A = 16
local ATTACKER_BLEND_IN_END_A = 2
local ATTACKER_BLEND_IN_START_B = 2
local ATTACKER_BLEND_IN_END_B = 16
local ATTACKER_BLEND_OUT_START_A = 2
local ATTACKER_BLEND_OUT_END_A = 16
local ATTACKER_BLEND_OUT_START_B = 16
local ATTACKER_BLEND_OUT_END_B = 2
local ATTACKER_BLEND_TICKS = 16
local ATTACKER_WAVE_TICKS = 120

---@class SourceTimedAttackerWave
---@field _activation table<string, unknown> attacker picture the wave owns
---@field _ownerKey string occurrence identity behind the battler sprite copies
---@field _planeOwner string occurrence journal owner behind the effect layer binding
---@field _taskState string current native task state
---@field _ramp SourceTimedLinearMotion? coefficient pair under advancement
---@field _timer integer wave frames spent

-- The occurrence identity behind the script-staged battler sprite copies.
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

-- BattleAnimFunc_WaveAttackerOnBg (battle_anim_move_effects.c, selector 55 of
-- gBattleAnimFuncTable): the callback turns battler sprite 0 into the
-- object window and sprite 1 into a translucent copy, stages a battle
-- background copy on BG2 behind the window, hides the pokepic,
-- cross-fades the translucent copy for sixteen ticks, waves the effect
-- layer (rows 0..160, step 364, amplitude 12.0 pixels, speed 200) for
-- 120 frames, fades back, restores POKEPIC_VANISHED, and destroys its
-- task on the frame after that restore, clearing the window and BG2.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable attacker wave task
local function newAttackerWave(kind, args, context, services)
  Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "attacker")
  local ownerKey = slotOwnerKey(context, kind)
  local planeOwner = context.occurrenceKey or ownerKey
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedAttackerWave]]
    local ramp = own._ramp
    local rampDone = false
    if ramp ~= nil then
      if ramp:step() then
        -- BattleAnimTask_BlendAlphaMotion writes the stepped pair every
        -- tick of the walk over the callback's staged plane masks.
        self:writeCompositor({
          blend = { mode = "alpha", eva = ramp.x, evb = ramp.y, evy = 0 },
        })
      else
        own._ramp = nil
        rampDone = true
      end
    end
    local state = own._taskState
    if state == "hide-pic" then
      -- WAVE_ATTACKER_STATE_HIDE_PIC: the object window covers the attacker
      -- silhouette, so the pokepic vanishes on the first scheduled frame.
      -- Copies staged in the callback's own quantum take their OAM modes
      -- on this frame, before the sprite manager draws.
      self:drawBattlerSprites()
      local scene = self:scene()
      scene.setBattlerSpriteOamMode(scene, own._ownerKey, 0, "object-window")
      scene.setBattlerSpriteOamMode(scene, own._ownerKey, 1, "translucent")
      self:publishPicture(own._activation, { vanished = true })
      own._taskState = "start-wave"
      return false
    end
    if state == "start-wave" then
      -- WAVE_ATTACKER_STATE_START_WAVE starts the wave only once the walk
      -- reports done, so the wave never overlaps the opening fade.
      if rampDone then
        own._timer = 0
        own._taskState = "wave"
      end
      return false
    end
    if state == "wave" then
      -- WAVE_ATTACKER_STATE_WAVE counts its own frames and frees the wave on
      -- the frame the count reaches 120, starting the mirrored walk there.
      own._timer = own._timer + 1
      if own._timer >= ATTACKER_WAVE_TICKS then
        self:clearScanlineRows()
        own._ramp = Support.linear(
          ATTACKER_BLEND_OUT_START_A,
          ATTACKER_BLEND_OUT_END_A,
          ATTACKER_BLEND_OUT_START_B,
          ATTACKER_BLEND_OUT_END_B,
          ATTACKER_BLEND_TICKS
        ) --[[@as SourceTimedLinearMotion]]
        own._taskState = "fade-out"
      else
        self:writeScanlineRows(Support.waveRows(0, 160, 364, 0xC000, 200, own._timer), "transition")
      end
      return false
    end
    if state == "fade-out" then
      -- WAVE_ATTACKER_STATE_FADE_OUT restores POKEPIC_VANISHED on the closing
      -- frame of the mirrored walk.
      if not rampDone then
        return false
      end
      self:publishPicture(own._activation, { vanished = false })
      own._taskState = "end"
      return false
    end
    -- The default state hides every window and resets the BG2 layer before
    -- destroying the task; the journaled compositor restore drops the
    -- window masks with the run.
    local ownScene = self:scene()
    ownScene.writeAnimationPlane(ownScene, own._planeOwner, "main", "bg2", { cleared = true, source = false })
    return true
  end
  local scene = Support.checkScene(services, kind)
  if type(scene.setBattlerSpriteOamMode) ~= "function" or type(scene.writeAnimationPlane) ~= "function" then
    Support.malformed(kind, "stages its copies and effect layer through the scene seams")
  end
  local body = Support.newBody(kind, services, {
    _activation = activation,
    _ownerKey = ownerKey,
    _planeOwner = planeOwner,
    _taskState = "hide-pic",
    _ramp = Support.linear(
      ATTACKER_BLEND_IN_START_A,
      ATTACKER_BLEND_IN_END_A,
      ATTACKER_BLEND_IN_START_B,
      ATTACKER_BLEND_IN_END_B,
      ATTACKER_BLEND_TICKS
    ) --[[@as SourceTimedLinearMotion]],
    _timer = 0,
  }, advance)
  -- The callback's own writes: slot 0 becomes the object window and slot 1
  -- the translucent copy, the WINOUT split shows the copied battle
  -- background inside the silhouette only, and BG2 carries that copy.
  scene.setBattlerSpriteOamMode(scene, ownerKey, 0, "object-window")
  scene.setBattlerSpriteOamMode(scene, ownerKey, 1, "translucent")
  body:writeCompositor({
    firstTarget = { world3d = false, window = false, transition = false, battlefield = false },
    secondTarget = { world3d = true, window = false, transition = false, battlefield = true },
    objTargets = { first = false, second = false },
    windows = {
      objWindow = {
        mask = { world3d = true, window = true, transition = true, battlefield = false, objects = true },
      },
      outside = {
        mask = { world3d = true, window = true, transition = false, battlefield = true, objects = true },
      },
    },
  })
  scene.writeAnimationPlane(scene, planeOwner, "main", "bg2", { source = "battlefield", cleared = false })
  return body
end

Background["pokemon-picture-vanish-affine-transition"] = newAttackerWave

-- gBattleAnimShakeBattlefieldAmplitudes (asm/battle_anim_data.s): the eight
-- s16 words the shake walks in order.
local SHAKE_FLASH_AMPLITUDES = { 12, 10, 8, 6, 4, 2, 1, 0 }
-- BattleAnimUtil_InitShake(amplitude, 0, 0, 5): a zero interval spends one of
-- the four phases per tick, so one amplitude takes twenty ticks and the next
-- call reports the exhausted counter.
local SHAKE_FLASH_INTERVAL = 0
local SHAKE_FLASH_ROUNDS = 5
-- work->flashFrames = 3 blends the battle BG palette for the start frame and
-- the two frames after it; PaletteData_BlendPalettes(..., 0xFF, 10, target)
-- blends ten sixteenths toward the alternating target color.
local SHAKE_FLASH_FRAMES = 3
local SHAKE_FLASH_BLEND = 10
-- PaletteData_BeginPaletteFade(PLTTBUF_MAIN_BG_F, mask, wait 1, cur 0, end 10,
-- RGB_BLACK): a two-coefficient step every other frame, so the darken
-- publishes 0, 2, 4, 6, 8, and 10 across ten frames.
local SHAKE_FLASH_DARKEN_TICKS = 10
local SHAKE_FLASH_DARKEN_STEP = 2
local SHAKE_FLASH_BLACK = { r = 0, g = 0, b = 0 }
local SHAKE_FLASH_WHITE = { r = 31, g = 31, b = 31 }

---@class SourceTimedBattlefieldFlashShake
---@field _pictures table<integer, table<string, unknown>> collected pictures the shake owns
---@field _taskState string current native task state
---@field _shake SourceTimedShake? the amplitude round under advancement
---@field _shakeCount integer amplitudes already spent
---@field _white integer alternating flash selector, 0 for black and 1 for white
---@field _flashFrames integer blend frames left inside the current flash
---@field _fadeFrame integer frames spent inside the opening darken
---@field _scrollY integer authored viewport row behind every shake write

-- BattleAnimFunc_ShakeBattlefieldFlashing (battle_anim_move_effects.c,
-- selector 24 of gBattleAnimFuncTable): the callback darkens the battle BG
-- palette, then repeats the amplitude table: each round shakes every
-- collected battler picture and the battlefield BG3 layer for twenty ticks
-- while a three-frame palette blink alternates between black and white, and
-- the task destroys itself one frame after the last round reports exhausted.
-- BattleAnimUtil_CollectPicsByFlags selects the attacker and defender pictures
-- in a single battle (BATTLE_ANIM_ROLE_ATTACKER | BATTLE_ANIM_ROLE_DEFENDER)
-- and all four battler pictures in a double battle (BATTLE_ANIM_ROLE_ALL).
-- The battle BG palette mask
-- and the palette fade buffers have no scene expression beyond the compositor
-- fade, and the BG3 Y register and its immediate commit stay unreproduced.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable battlefield flash shake task
local function newBattlefieldFlashShake(kind, args, context, services)
  Support.parameters(args, kind)
  local attacker = ownedActivation(args, context, kind, "attacker")
  local defender = ownedActivation(args, context, kind, "target")
  local pictures = { attacker, defender }
  local topology = type(context) == "table" and context.topology or nil
  local sources = type(context) == "table" and context.sourceBattlers or nil
  if type(sources) ~= "table" and type(topology) == "table" then
    sources = topology.sourceBattlers
  end
  if type(sources) == "table" then
    local doubles = false
    for _, candidate in ipairs(sources) do
      if type(candidate) == "table" and type(candidate.sideType) == "number" and candidate.sideType >= 2 then
        doubles = true
        break
      end
    end
    if doubles then
      pictures = {}
      local seen = {}
      for _, candidate in ipairs(sources) do
        if type(candidate) == "table" and type(candidate.combatant) == "number" then
          local key = tostring(candidate.combatant) .. ":" .. tostring(candidate.activation)
          if seen[key] ~= true then
            seen[key] = true
            pictures[#pictures + 1] = {
              combatant = candidate.combatant,
              activation = candidate.activation,
              pictureHeight = candidate.pictureHeight,
            }
          end
        end
      end
      if #pictures < 1 then
        pictures = { attacker, defender }
      end
    end
  end
  ---@param self SourceTimedBody body under advancement
  ---@param own SourceTimedBattlefieldFlashShake body under its own fields
  ---@param offset integer horizontal shake offset in pixels
  local function shakePictures(self, own, offset)
    -- SHAKE_FIELD_FLASH_STATE_SHAKE writes POKEPIC_X as the shake offset over
    -- each collected picture's authored X; the scene keeps that as a relative
    -- offset. BgSetPosTextAndCommit(GF_BG_LYR_MAIN_3, X) moves the battlefield
    -- background layer's own horizontal register, which the scene expresses as
    -- the battlefield viewport.
    local pictureXOffset = Support.clampOffset(offset)
    for _, picture in ipairs(own._pictures) do
      self:publishPicture(picture, { pictureXOffset = pictureXOffset })
    end
    if own._scrollY == nil then
      own._scrollY = self:scene():scroll().y
    end
    self:writeScroll(pictureXOffset, own._scrollY)
  end
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedBattlefieldFlashShake]]
    if own._taskState == "darken" then
      -- SHAKE_FIELD_FLASH_STATE_DARKEN arms the battle BG palette fade; its
      -- opening application leaves the palette on its authored colors.
      self:writeCompositor({ battlefieldFade = { color = SHAKE_FLASH_BLACK, amount = 0 } })
      own._taskState = "wait-darken"
      return false
    end
    if own._taskState == "wait-darken" then
      -- SHAKE_FIELD_FLASH_STATE_WAIT_DARKEN polls the palette fade buffers and
      -- advances on the frame the fade task clears its own buffer bit, so the
      -- last darken coefficient and the first blink share that frame.
      own._fadeFrame = own._fadeFrame + 1
      if own._fadeFrame < SHAKE_FLASH_DARKEN_TICKS then
        if own._fadeFrame % 2 == 1 then
          local amount = ((own._fadeFrame + 1) / 2) * SHAKE_FLASH_DARKEN_STEP
          self:writeCompositor({ battlefieldFade = { color = SHAKE_FLASH_BLACK, amount = amount } })
        end
        return false
      end
      own._taskState = "start-shake"
    end
    if own._taskState == "start-shake" then
      -- SHAKE_FIELD_FLASH_STATE_START_SHAKE opens the next amplitude round and
      -- the blink the round starts with, then falls through into its shake.
      own._shake =
        Support.shake(SHAKE_FLASH_AMPLITUDES[own._shakeCount + 1], 0, SHAKE_FLASH_INTERVAL, SHAKE_FLASH_ROUNDS)
      self:writeCompositor({
        battlefieldFade = {
          color = own._white == 0 and SHAKE_FLASH_BLACK or SHAKE_FLASH_WHITE,
          amount = SHAKE_FLASH_BLEND,
        },
      })
      own._flashFrames = SHAKE_FLASH_FRAMES
      own._white = own._white == 0 and 1 or 0
      own._shakeCount = own._shakeCount + 1
      own._taskState = "shake"
    end
    if own._taskState == "shake" then
      -- SHAKE_FIELD_FLASH_STATE_SHAKE spends one shake tick, then counts the
      -- blink down and re-writes both the collected picture X words and the
      -- battlefield layer X, including on the tick the shake exhausts.
      local shake = own._shake --[[@as SourceTimedShake]]
      if not shake:step() then
        own._taskState = own._shakeCount >= #SHAKE_FLASH_AMPLITUDES and "end" or "start-shake"
      end
      if own._flashFrames > 0 then
        own._flashFrames = own._flashFrames - 1
        if own._flashFrames == 0 then
          -- PaletteData_BlendPalettes(PLTTBUF_MAIN_BG, 0xFF, 0, 0) returns the
          -- battle BG palette to its opaque colors.
          self:writeCompositor({ battlefieldFade = { color = SHAKE_FLASH_BLACK, amount = 0 } })
        end
      end
      shakePictures(self, own, shake.x)
      return false
    end
    -- The default state destroys the task and frees its work.
    return true
  end
  return Support.newBody(kind, services, {
    _pictures = pictures,
    _taskState = "darken",
    _shake = nil,
    _shakeCount = 0,
    _white = 0,
    _flashFrames = 0,
    _fadeFrame = 0,
    _scrollY = nil,
  }, advance)
end

Background["battle-background-picture-palette-scroll"] = newBattlefieldFlashShake

-- BattleAnimFunc_WindowSweepFlashWhite (battle_anim_effects.c): the callback
-- arms an eight-tick window interior sweep, waits seven frames, fades the
-- battle BG palette to white over sixteen coefficients, then fades it back.
local WINDOW_SWEEP_TICKS = 8
local WINDOW_SWEEP_DELAY_TICKS = 7
local WINDOW_SWEEP_FADE_LEVEL = 16
-- SelectedPaletteData_SetTimedFadeParams with wait 0 advances two coefficients
-- per frame, so the white fade and the return fade take eight frames each.
local WINDOW_SWEEP_FADE_STEP = 2
local WINDOW_SWEEP_WHITE = { r = 31, g = 31, b = 31 }

-- Window 0 shows every plane inside while the battlefield hides
-- outside, so the sweep closes the battlefield toward the centre and
-- leaves the backdrop showing around it.
local SWEEP_INSIDE_MASK = { world3d = true, window = true, transition = true, battlefield = true, objects = true }
local SWEEP_OUTSIDE_MASK = { world3d = true, window = true, transition = true, battlefield = false, objects = true }

---@class SourceTimedWindowSweepFlash
---@field _taskState string current native task state
---@field _timer integer delay frames left before the white fade
---@field _sweep SourceTimedLinearMotion? window interior sweep under advancement
---@field _fade { cur: integer, finish: integer }? scheduled palette fade under advancement

-- BattleAnimFunc_WindowSweepFlashWhite (battle_anim_effects.c, selector 41 of
-- gBattleAnimFuncTable): WINDOW_SWEEP_STATE_INIT arms
-- BattleAnimUtil_InitLinearMotion(127, 0, 0, 0, 8) for the window interior,
-- DELAY counts its seven frames down, SWEEP walks the interior while the
-- palette rises to white, WAIT_FLASH closes the window and starts the return
-- fade, WAIT_RESTORE holds until it clears, and END destroys the task.
-- WINDOW_SWEEP_STATE_INIT opens window 0 over the whole screen and the
-- sweep walks its interior edges; the windowed palette update itself
-- has no scene expression, so the surrounding backdrop keeps its base
-- colour while the battlefield plane takes the flash.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param _ table<string, unknown> unused occurrence context, this native owns no picture
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable window sweep flash task
local function newWindowSweepFlash(kind, args, _, services)
  Support.parameters(args, kind)
  ---@param self SourceTimedBody body under advancement
  ---@param left integer window left column
  ---@param width integer window opening width
  local function publishSweepWindow(self, left, width)
    self:writeCompositor({
      windows = {
        win0 = { x = left, y = 0, width = width, height = 191, mask = SWEEP_INSIDE_MASK },
        outside = { mask = SWEEP_OUTSIDE_MASK },
      },
    })
  end
  ---@param self SourceTimedBody body under advancement
  ---@param own SourceTimedWindowSweepFlash body under its own fields
  local function applyFadeStep(self, own)
    local fade = own._fade
    if fade == nil then
      return
    end
    -- The scheduled palette task applies one coefficient per frame and clears
    -- its own selected-buffer bit on the frame it applies the last one.
    self:writeCompositor({ battlefieldFade = { color = WINDOW_SWEEP_WHITE, amount = fade.cur } })
    if fade.cur == fade.finish then
      own._fade = nil
    elseif fade.cur < fade.finish then
      fade.cur = math.min(fade.cur + WINDOW_SWEEP_FADE_STEP, fade.finish)
    else
      fade.cur = math.max(fade.cur - WINDOW_SWEEP_FADE_STEP, fade.finish)
    end
  end
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    local own = self --[[@as SourceTimedWindowSweepFlash]]
    applyFadeStep(self, own)
    local state = own._taskState
    if state == "init" then
      -- WINDOW_SWEEP_STATE_INIT: GX_SetVisibleWnd(W0) with the interior
      -- registers spanning the whole screen (255 by 191).
      own._sweep = Support.linear(127, 0, 0, 0, WINDOW_SWEEP_TICKS) --[[@as SourceTimedLinearMotion]]
      publishSweepWindow(self, 0, 255)
      own._timer = WINDOW_SWEEP_DELAY_TICKS
      own._taskState = "delay"
      return false
    end
    if state == "delay" then
      -- WINDOW_SWEEP_STATE_DELAY pre-decrements, so the seventh frame leaves
      -- the counter below zero and starts the white fade.
      own._timer = own._timer - 1
      if own._timer < 0 then
        own._fade = { cur = 0, finish = WINDOW_SWEEP_FADE_LEVEL }
        applyFadeStep(self, own)
        own._taskState = "sweep"
      end
      return false
    end
    if state == "sweep" then
      -- WINDOW_SWEEP_STATE_SWEEP spends a sweep tick, writing the signed
      -- interior edges (127 - x at the left, x + 128 at the right), and
      -- steps into the flash gate on the frame the motion exhausts.
      local sweep = own._sweep --[[@as SourceTimedLinearMotion]]
      if not sweep:step() then
        own._taskState = "wait-flash"
      else
        publishSweepWindow(self, 127 - sweep.x, 2 * sweep.x + 1)
      end
      return false
    end
    if state == "wait-flash" then
      -- WINDOW_SWEEP_STATE_WAIT_FLASH waits for the white fade, closes the
      -- window, and starts the return fade from the white endpoint.
      if own._fade == nil then
        self:writeCompositor({
          windows = {
            win0 = { x = 0, y = 0, width = 255, height = 191, mask = SWEEP_INSIDE_MASK },
            outside = { mask = SWEEP_INSIDE_MASK },
          },
        })
        own._fade = { cur = WINDOW_SWEEP_FADE_LEVEL, finish = 0 }
        applyFadeStep(self, own)
        own._taskState = "wait-restore"
      end
      return false
    end
    if state == "wait-restore" then
      -- WINDOW_SWEEP_STATE_WAIT_RESTORE retires the state machine once the
      -- return fade clears its buffers.
      if own._fade == nil then
        own._taskState = "end"
      end
      return false
    end
    -- WINDOW_SWEEP_STATE_END frees the work and destroys the task.
    return true
  end
  return Support.newBody(kind, services, {
    _taskState = "init",
    _timer = 0,
    _sweep = nil,
    _fade = nil,
  }, advance)
end

Background["battle-display-window-palette-transition"] = newWindowSweepFlash

---@class SourceTimedObjWindowBackgroundAppearance
---@field _activation table<string, unknown> attacker picture whose silhouette feeds the window
---@field _silhouette boolean the body still owns the scene silhouette

-- The silhouette seam is not one of the journaled Support writes, so the body
-- releases it on the frame BattleAnimTask_EndObjWindow clears the window and on
-- cancellation, whichever lands first.
---@param body SourceTimedBody body under release
local function releaseSilhouette(body)
  local own = body --[[@as SourceTimedObjWindowBackgroundAppearance]]
  if own._silhouette ~= true then
    return
  end
  own._silhouette = false
  local scene = body:scene()
  scene.setObjWindowSilhouette(scene, nil)
end

-- BattleAnimFunc_ShowBattleBgInObjWindow (battle_anim_funcs.c, selector 56 of
-- gBattleAnimFuncTable): the callback reads and discards its first script
-- word, loads the battle background copy onto BG2, turns battler sprite 0 into
-- the object window at 1.2 affine scale, writes the WINOUT plane split, and
-- arms BattleAnimTask_EndObjWindow. That task clears the object-window
-- DISPCNT mask, resets the BG2 layer, and destroys itself on its own frame, so
-- the appearance lives exactly one source tick. The scene presents the battler
-- silhouette as the window coverage through its compositor, so the unreproduced
-- details are the BG2 copy load (BattleAnimBackground_LoadBattleBgToLayerDefault
-- stages the default battle background, which the scene already presents as its
-- battlefield), the sprite's GX_OAM_MODE_OBJWND mode, its
-- NNS_G2D_RND_AFFINE_OVERWRITE_DOUBLE 1.2 scale, and the priority writes: no
-- copy exists to reveal, so the inside mask keeps the battlefield plane instead
-- of punching the mon-shaped hole the native BG3 mask would leave.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable object-window background appearance
local function newObjWindowBackgroundAppearance(kind, args, context, services)
  Support.parameters(args, kind)
  local activation = ownedActivation(args, context, kind, "attacker")
  local scene = Support.checkScene(services, kind)
  if type(scene.setObjWindowSilhouette) ~= "function" then
    Support.malformed(kind, "presents its object window through the scene silhouette seam")
  end
  ---@param self SourceTimedBody body under advancement
  ---@return boolean? retired
  local function advance(self)
    -- BattleAnimTask_EndObjWindow: the window masks drop with the journaled
    -- compositor restore and the silhouette clears here.
    releaseSilhouette(self)
    return true
  end
  local body = Support.newBody(kind, services, {
    _activation = activation,
    _silhouette = false,
  }, advance)
  -- The callback's own writes, one frame before EndObjWindow runs: the WINOUT
  -- pair splits the planes around the object window, and battler sprite 0 (the
  -- attacker's) becomes the window coverage.
  body:writeCompositor({
    windows = {
      objWindow = {
        mask = { world3d = true, window = true, transition = true, battlefield = true },
      },
      outside = {
        mask = { world3d = true, window = true, transition = false, battlefield = true },
      },
    },
  })
  scene.setObjWindowSilhouette(scene, activation)
  local own = body --[[@as table<string, unknown>]]
  own._silhouette = true
  -- The native task owns the window until it destroys itself, so cancellation
  -- has to clear the silhouette the journaled restore cannot reach.
  local baseCancel = body.cancel
  local function cancel(self, reason)
    if self._state ~= "complete" then
      releaseSilhouette(self)
    end
    return baseCancel(self, reason)
  end
  own.cancel = cancel
  local baseDispose = body.dispose
  local function dispose(self)
    if self._state ~= "complete" then
      releaseSilhouette(self)
    end
    return baseDispose(self)
  end
  own.dispose = dispose
  return body
end

Background["battle-sprite-affine-appearance-transition"] = newObjWindowBackgroundAppearance

return Background
