-- The player's input-driven terrain sounds (retail PlayerAvatar_PlayTerrainSounds,
-- PlayerAvatar_PlayFootstepSound and the wall-bump SEQ_SE_DP_WALL_HIT in
-- src/player_avatar_movement.c). Each ordinary input movement start -- a step,
-- a ledge jump, or a wall bump -- resolves to the effect cues retail plays:
-- puddle/shallow-water/mud sounds for the tile left, grass rustles unless the
-- player only bumped, and a footstep chosen by the entered tile's terrain
-- response id. Footsteps sound on every other continuous step (the avatar's
-- footstep toggle, which this object owns) and never on the bike or while
-- surfing. Pure policy: the caller plays the cues.

local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")

---@class FieldStepSounds.Cue
---@field sequence string
---@field footstep boolean? played at the footstep volume
---@field fieldBank boolean? played with the field music's bank

---@class FieldStepSounds
---@field private _toggle boolean
local FieldStepSounds = {}
FieldStepSounds.__index = FieldStepSounds

local PUDDLE = 22
local SHALLOW_WATER = 23
local PUDDLE_NO_SPLASHING = 29
local MUD = 164

local TWIGS = "SEQ_SE_GS_EDAPAKI"

-- sPlayerFootstepSounds, indexed by terrain response id (zero-based).
local FOOTSTEPS = {
  [0] = { sequence = "SEQ_SE_GS_ASHIOTO_A_WALK", fieldBank = false },
  { sequence = "SEQ_SE_GS_ASHIOTO_A", fieldBank = false },
  { sequence = "SEQ_SE_GS_OCHIBA", fieldBank = false },
  { sequence = TWIGS, fieldBank = false },
  { sequence = "SEQ_SE_GS_KUSA2", fieldBank = false },
  { sequence = "SEQ_SE_GS_ASHIOTO_B", fieldBank = true },
  { sequence = "SEQ_SE_GS_ASHIOTO_D", fieldBank = true },
  { sequence = "SEQ_SE_GS_ASHIOTO_D_2", fieldBank = false },
  { sequence = "SEQ_SE_GS_ASHIOTO_E", fieldBank = false },
  { sequence = "SEQ_SE_GS_ASHIOTO_B", fieldBank = true },
  { sequence = "SEQ_SE_GS_ASHIOTO_F", fieldBank = true },
  { sequence = "SEQ_SE_GS_ASHIOTO_D", fieldBank = false },
  { sequence = "SEQ_SE_GS_ASHIOTO_H", fieldBank = false },
  { sequence = "SEQ_SE_GS_ASHIOTO_G", fieldBank = false },
  { sequence = "SEQ_SE_DP_BOX02", fieldBank = false },
  { sequence = "SEQ_SE_DP_BOX01", fieldBank = false },
}
local RUN_FOOTSTEP = FOOTSTEPS[1]

local DELTAS = {
  north = { x = 0, z = -1 },
  south = { x = 0, z = 1 },
  west = { x = -1, z = 0 },
  east = { x = 1, z = 0 },
}

-- MapObject_IsWarpInDirection, including its switch fall-through: facing
-- north accepts every entrance direction on the standing tile, east only east.
local WARP_ENTRANCES_BY_FACING = {
  north = { "north", "south", "west", "east" },
  south = { "south", "west", "east" },
  west = { "west", "east" },
  east = { "east" },
}

---@return FieldStepSounds
function FieldStepSounds.new()
  return setmetatable({ _toggle = false }, FieldStepSounds)
end

-- The permission cell at a field tile, or nil outside the resident grid
-- (retail reads behavior 0xFF and response 0 there).
local function cellAt(map, fieldX, fieldZ)
  local collision = map.collision
  if collision == nil then
    return nil
  end
  local origin = assert(map.coordinateOrigin, "step sound map origin is required")
  local localX, localZ = fieldX - origin.x, fieldZ - origin.z
  if not collision:containsLocal(localX, localZ) then
    return nil
  end
  return collision:getLocal(localX, localZ)
end

local function isWarpInDirection(standing, ahead, direction)
  if MetatileBehavior.isDoor(ahead) then
    return true
  end
  local entrance = MetatileBehavior.warpEntranceDirection(standing)
  if entrance == nil then
    return false
  end
  for _, accepted in ipairs(WARP_ENTRANCES_BY_FACING[direction]) do
    if accepted == entrance then
      return true
    end
  end
  return false
end

local function quietsFootstep(behavior)
  return MetatileBehavior.isVeryTallGrass(behavior)
    or MetatileBehavior.isTallGrass(behavior)
    or behavior == PUDDLE
    or behavior == PUDDLE_NO_SPLASHING
    or behavior == SHALLOW_WATER
end

-- Resolve one input movement start into the effects it plays, in retail order.
---@param map { coordinateOrigin: { x: integer, z: integer }?, collision: CollisionGrid? }
---@param start FieldPlayer.InputMovementStart
---@return FieldStepSounds.Cue[]
function FieldStepSounds:cues(map, start)
  assert(type(start) == "table", "step sound start is required")
  local delta = assert(DELTAS[start.direction], "unknown step sound direction " .. tostring(start.direction))
  if start.kind == "turn" then
    -- PlayerAvatar_FootTurn: a turn leaves the toggle set.
    self._toggle = true
    return {}
  end
  assert(start.kind == "step" or start.kind == "jump" or start.kind == "bump", "unknown step sound kind")
  local here = cellAt(map, start.fieldX, start.fieldZ)
  local ahead = cellAt(map, start.fieldX + delta.x, start.fieldZ + delta.z)
  local standing = here and here.behavior
  local entering = ahead and ahead.behavior
  local cues = {}

  if start.kind == "bump" then
    local warp = ahead ~= nil and ahead.blocked and isWarpInDirection(standing, entering, start.direction)
    if not warp then
      cues[#cues + 1] = { sequence = "SEQ_SE_DP_WALL_HIT" }
    end
  end
  if standing == PUDDLE or standing == PUDDLE_NO_SPLASHING then
    cues[#cues + 1] = { sequence = "SEQ_SE_DP_FOOT3_0" }
  elseif standing == SHALLOW_WATER then
    cues[#cues + 1] = { sequence = "SEQ_SE_DP_FOOT3_1" }
  elseif standing == MUD then
    cues[#cues + 1] = { sequence = "SEQ_SE_DP_MARSH_WALK" }
  end
  if start.kind ~= "bump" then
    if MetatileBehavior.isVeryTallGrass(standing) or MetatileBehavior.isVeryTallGrass(entering) then
      cues[#cues + 1] = { sequence = "SEQ_SE_DP_KUSA" }
    end
    if MetatileBehavior.isTallGrass(standing) or MetatileBehavior.isTallGrass(entering) then
      cues[#cues + 1] = { sequence = "SEQ_SE_GS_KUSA2" }
    end
  end

  if quietsFootstep(standing) then
    return cues
  end
  local footstep = FOOTSTEPS[ahead and ahead.terrainResponseId or 0]
  if (footstep ~= nil and footstep.sequence == TWIGS) or not start.continuing then
    self._toggle = false
  else
    self._toggle = not self._toggle
  end
  if self._toggle or start.traversal ~= "walking" or footstep == nil then
    return cues
  end
  if footstep == FOOTSTEPS[0] and start.running then
    footstep = RUN_FOOTSTEP
  end
  cues[#cues + 1] = { sequence = footstep.sequence, footstep = true, fieldBank = footstep.fieldBank }
  return cues
end

return FieldStepSounds
