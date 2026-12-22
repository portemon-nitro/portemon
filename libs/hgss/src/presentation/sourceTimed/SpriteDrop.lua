-- Source-timed native battle animation body: the battler-sprite stepwise
-- drop. Reproduces BattleAnimFunc_DropSpriteStepwise (selector 75 of
-- gBattleAnimFuncTable, battle_anim_move_effects.c in the pinned
-- pret/pokeheartgold tree), which keeps one script-created battler sprite
-- drawn for a fixed duration and, when stepwise, sinks it behind an OBJ
-- window on a randomized drop schedule. See Support.lua for the journaled
-- write seams and the lifecycle every body shares.

local Support = require("libs.hgss.src.presentation.sourceTimed.Support")

local SpriteDrop = {}

local KIND = "battle-sprite-stepwise-drop"

-- BattleAnimSystem_GetBgPriority over the lowered priority kind: the OAM
-- priority ManagedSprite_SetPriority writes on the copy.
local OAM_PRIORITY = { front = 0, middle = 1, back = 3 }

-- G2_SetWnd0Position rectangles of the two window modes. Mode 0 spans
-- (0, 160)-(128, 192); mode 1 writes x1 = 128 > x2 = 0, which the DS
-- window hardware wraps to the right half from x = 128.
local DROP_WINDOWS = {
  ["player-side"] = { x = 0, y = 160, width = 128, height = 32 },
  ["enemy-side"] = { x = 128, y = 86, width = 128, height = 106 },
}

-- Window 0 inside planes BG0..BG3 without OBJ; outside planes BG0..BG3 and
-- OBJ; both with color effects enabled.
local INSIDE_MASK = { world3d = true, window = true, transition = true, battlefield = true, objects = false }
local OUTSIDE_MASK = { world3d = true, window = true, transition = true, battlefield = true, objects = true }

-- The callback's placement draw priorities by battler type: the standard
-- pattern puts the copy behind the farther doubles battlers' slots (player
-- slot 1, enemy slot 2) and ahead of the nearer ones; reversed swaps them.
-- Solo battler types match no case and keep the base draw priority.
local PLACEMENT_DRAW_PRIORITY = {
  standard = { [2] = 20, [3] = 10, [4] = 10, [5] = 20 },
  reversed = { [2] = 10, [3] = 20, [4] = 20, [5] = 10 },
}

local FALL_STEP = 4
local MAX_DROPS = 20

-- The fixed early drop windows of BattleAnimTask_DropSpriteStepwiseUpdate:
-- each random state drops on a nonzero LCRandom() % 2 while `drops` still
-- equals the window index, and the closing state forces the drop.
local RANDOM_STATES = {
  [5] = { drops = 0, step = 4 },
  [6] = { drops = 0, step = 4 },
  [10] = { drops = 1, step = 4 },
  [11] = { drops = 1, step = 4 },
  [15] = { drops = 2, step = 4 },
  [16] = { drops = 2, step = 4 },
  [22] = { drops = 3, step = 8 },
  [23] = { drops = 3, step = 8 },
}
local FORCED_STATES = {
  [7] = { drops = 1, step = 4 },
  [12] = { drops = 2, step = 4 },
  [17] = { drops = 3, step = 4 },
  [24] = { drops = 4, step = 8 },
}

---@class SourceTimedSpriteDrop
---@field _ownerKey string occurrence identity behind the sprite slot
---@field _slot integer battler-sprite slot the native task owns
---@field _nativeDuration integer native duration word
---@field _stepwise boolean the stepwise drop runs
---@field _window table<string, integer> window 0 rectangle
---@field _random fun(bound: integer): integer occurrence LCRandom stream
---@field _noTask boolean the callback returned before creating its task
---@field _nativeState integer native common.state[0]
---@field _drops integer native drop counter
---@field _fallStart integer native random fall start state
---@field _offsetY integer cumulative ManagedSprite_OffsetPositionXY drop

---@param parameters table<string, unknown> lowered parameter record
---@param name string boolean field under reading
---@return boolean
local function flag(parameters, name)
  local value = parameters[name]
  if type(value) ~= "boolean" then
    Support.malformed(KIND, "carries " .. name .. " as a boolean")
  end
  return value --[[@as boolean]]
end

---@param parameters table<string, unknown> lowered parameter record
---@param name string whole-number field under reading
---@param max integer inclusive upper bound
---@return integer
local function whole(parameters, name, max)
  local value = parameters[name]
  if type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value > max then
    Support.malformed(KIND, "carries " .. name .. " as a whole word in 0.." .. max)
  end
  return value --[[@as integer]]
end

---@param self SourceTimedBody body under advancement
---@param step integer pixels the sprite drops
local function drop(self, step)
  local own = self --[[@as SourceTimedSpriteDrop]]
  own._offsetY = own._offsetY + step
  local scene = self:scene()
  scene.applyBattlerSpriteOffset(scene, own._ownerKey, own._slot, 0, own._offsetY)
end

-- BattleAnimTask_DropSpriteStepwiseUpdate for one native state. The random
-- draw comes first in each `LCRandom() % 2 && drops == n` test, so every
-- random state draws whatever the drop count.
---@param self SourceTimedBody body under advancement
local function update(self)
  local own = self --[[@as SourceTimedSpriteDrop]]
  local scene = self:scene()
  local state = own._nativeState
  if state == 0 then
    local window = own._window
    self:writeCompositor({
      windows = {
        win0 = { x = window.x, y = window.y, width = window.width, height = window.height, mask = INSIDE_MASK },
        outside = { mask = OUTSIDE_MASK },
      },
    })
    own._fallStart = own._random(5) + 35
    return
  end
  local random = RANDOM_STATES[state]
  if random ~= nil then
    if own._random(2) ~= 0 and own._drops == random.drops then
      own._drops = own._drops + 1
      drop(self, random.step)
    end
    return
  end
  local forced = FORCED_STATES[state]
  if forced ~= nil then
    if own._drops ~= forced.drops then
      own._drops = own._drops + 1
      drop(self, forced.step)
    end
    return
  end
  if state > own._fallStart then
    if own._drops < MAX_DROPS then
      drop(self, FALL_STEP)
      own._drops = own._drops + 1
    else
      scene.setAnimationSpriteDrawFlag(scene, own._slot, false)
    end
  end
end

-- One frame of BattleAnimTask_DropSpriteStepwise: the stepwise update, the
-- state increment, then either the retirement (window reset, hidden
-- sprite) or the frame's manager draw.
---@param self SourceTimedBody body under advancement
---@return boolean retired
local function advance(self)
  local own = self --[[@as SourceTimedSpriteDrop]]
  if own._noTask then
    return true
  end
  self:drawBattlerSprites()
  if own._stepwise then
    update(self)
  end
  own._nativeState = own._nativeState + 1
  if own._nativeState >= own._nativeDuration then
    local scene = self:scene()
    scene.setAnimationSpriteDrawFlag(scene, own._slot, false)
    return true
  end
  return false
end

-- BattleAnimFunc_DropSpriteStepwise. The callback writes the copy's OAM
-- priority and base draw priority, then either hides the copy and returns
-- without a task (singles with a behind-battler placement) or applies the
-- placement draw-priority pattern and starts the per-frame task. The fall's
-- `y > 130` early hide reads the copy's absolute OAM Y, which lives in the
-- renderer's settled-row and species geometry rather than the scene, so only
-- the twenty-drop hide is reproduced.
---@param kind string task kind under construction
---@param args table<string, unknown> instruction-derived construction arguments
---@param context table<string, unknown> occurrence-bound playback context
---@param services table<string, unknown> factory services record
---@return SourceTimedBody runnable drop task
local function newSpriteDrop(kind, args, context, services)
  local parameters = Support.parameters(args, kind)
  local slot = whole(parameters, "spriteContextSlot", 4)
  local duration = whole(parameters, "durationTicks", 0xFFFFFFFF)
  local stepwise = flag(parameters, "stepwiseDrop")
  local hideInSingles = flag(parameters, "hideWhenNotDoubleBattle")
  local baseDrawPriorityEnabled = flag(parameters, "baseDrawPriorityEnabled")
  local baseDrawPriority = whole(parameters, "baseDrawPriority", 0xFFFFFFFF)
  local placementBattler = parameters.drawPriorityBattler
  local placementPattern = parameters.drawPriorityPattern
  -- A placement mode outside 0..3 matches no native case: the copy keeps
  -- only its base draw priority.
  local placed = placementBattler == "attacker" or placementBattler == "defender"
  if
    placed and (not baseDrawPriorityEnabled or PLACEMENT_DRAW_PRIORITY[placementPattern] == nil)
    or not placed and (placementBattler ~= "none" or placementPattern ~= "unchanged")
  then
    Support.malformed(kind, "carries a known draw-priority placement")
  end
  local priorityName = parameters.spritePriority
  if priorityName ~= "unchanged" and OAM_PRIORITY[priorityName] == nil then
    Support.malformed(kind, "carries a known sprite priority kind")
  end
  local window = DROP_WINDOWS[parameters.dropWindow]
  if window == nil then
    Support.malformed(kind, "carries a known drop window")
  end
  local topology = type(context) == "table" and context.topology or nil
  local attacker = type(topology) == "table" and topology.attacker or nil
  local sideType = type(attacker) == "table" and attacker.sideType or nil
  if type(sideType) ~= "number" or sideType % 1 ~= 0 or sideType < 0 or sideType > 5 then
    Support.malformed(kind, "resolves its attacker battler type")
  end
  local random = context.random
  if stepwise and type(random) ~= "function" then
    Support.malformed(kind, "draws its stepwise drop from the occurrence random stream")
  end
  local launchId, packetId, occurrenceId =
    context.launchId, context.packetId, context.occurrenceId or context.programKey
  if
    type(launchId) ~= "string"
    or type(packetId) ~= "number"
    or (type(occurrenceId) ~= "number" and type(occurrenceId) ~= "string")
  then
    Support.malformed(kind, "retains source occurrence identity")
  end
  local body = Support.newBody(kind, services, {
    _ownerKey = launchId .. ":" .. tostring(packetId) .. ":" .. tostring(occurrenceId),
    _slot = slot,
    _nativeDuration = duration,
    _stepwise = stepwise,
    _window = window,
    _random = random,
    _noTask = false,
    _nativeState = 0,
    _drops = 0,
    _fallStart = 0,
    _offsetY = 0,
  }, advance)
  local scene = body:scene()
  for _, name in ipairs({
    "setAnimationSpritePriority",
    "setAnimationSpriteDrawPriority",
    "setAnimationSpriteDrawFlag",
    "applyBattlerSpriteOffset",
  }) do
    if type(scene[name]) ~= "function" then
      Support.malformed(kind, "needs its scene " .. name .. " seam")
    end
  end
  if priorityName ~= "unchanged" then
    scene.setAnimationSpritePriority(scene, slot, OAM_PRIORITY[priorityName])
  end
  if baseDrawPriorityEnabled then
    scene.setAnimationSpriteDrawPriority(scene, slot, baseDrawPriority)
  end
  -- BATTLER_TYPE_SOLO_* (0, 1) mark a single battle.
  if hideInSingles and sideType < 2 then
    scene.setAnimationSpriteDrawFlag(scene, slot, false)
    local own = body --[[@as SourceTimedSpriteDrop]]
    own._noTask = true
    return body
  end
  if placed then
    local placement = placementBattler == "attacker" and attacker
      or type(topology) == "table" and topology.defender
      or nil
    local placementType = type(placement) == "table" and placement.sideType or nil
    local drawPriority = PLACEMENT_DRAW_PRIORITY[placementPattern][placementType]
    if drawPriority ~= nil then
      scene.setAnimationSpriteDrawPriority(scene, slot, drawPriority)
    end
  end
  return body
end

SpriteDrop[KIND] = newSpriteDrop

return SpriteDrop
