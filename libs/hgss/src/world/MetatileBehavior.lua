-- MetatileBehavior: the TILE_BEHAVIOR_* metatile behavior byte vocabulary
-- (sequential enum, NONE = 255) plus the pure behavior predicates the field runtime
-- shares. The vocabulary lives below gameplay trigger policy so door-tile
-- enumeration and door lookup never depend on the whole TransitionTrigger
-- module. Pure domain module (no love).

local MetatileBehavior = {}

local LEDGE_DIRECTIONS = {}
local WALKING_ENCOUNTER_BEHAVIORS = {
  [2] = true,
  [3] = true,
  [5] = true,
  [8] = true,
  [11] = true,
  [16] = true,
  [18] = true,
  [21] = true,
  [37] = true,
  [42] = true,
  [114] = true,
  [119] = true,
  [123] = true,
  [166] = true,
  [167] = true,
}

-- TILE_BEHAVIOR_* values the field runtime names.
MetatileBehavior.BEHAVIOR = {
  TALL_GRASS = 2,
  SAND = 33,
  SAFARI_PLACED_OBJECT = 35,
  MUD = 164,
  VERY_TALL_GRASS = 3,
  HEADBUTT = 6,
  RIVER_WATER = 16,
  ICE = 32,
  WHIRLPOOL = 17,
  WATERFALL = 19,
  SEA_WATER = 21,
  JUMP_EAST = 56,
  JUMP_WEST = 57,
  JUMP_NORTH = 58,
  JUMP_SOUTH = 59,
  SLIDE_EAST = 64,
  SLIDE_WEST = 65,
  SLIDE_NORTH = 66,
  SLIDE_SOUTH = 67,
  STOP_SLIDING = 77,
  ROCK_CLIMB_NORTH_SOUTH = 75,
  ROCK_CLIMB_EAST_WEST = 76,
  LADDER_NORTH = 60,
  LADDER_SOUTH = 61,
  LADDER_DOWN = 62,
  WARP_STAIRS_EAST = 94,
  WARP_STAIRS_WEST = 95,
  WARP_ENTRANCE_EAST = 98,
  WARP_ENTRANCE_WEST = 99,
  WARP_ENTRANCE_NORTH = 100,
  WARP_ENTRANCE_SOUTH = 101,
  WARP_PANEL = 103,
  DOOR = 105,
  ESCALATOR_FLIP_FACE = 106,
  ESCALATOR = 107,
  WARP_EAST = 108,
  WARP_WEST = 109,
  WARP_NORTH = 110,
  WARP_SOUTH = 111,
  -- TILE_BEHAVIOR_128: objects behind it answer the Action button.
  COUNTER = 128,
  PC = 131,
}

LEDGE_DIRECTIONS[MetatileBehavior.BEHAVIOR.JUMP_EAST] = "east"
LEDGE_DIRECTIONS[MetatileBehavior.BEHAVIOR.JUMP_WEST] = "west"
LEDGE_DIRECTIONS[MetatileBehavior.BEHAVIOR.JUMP_NORTH] = "north"
LEDGE_DIRECTIONS[MetatileBehavior.BEHAVIOR.JUMP_SOUTH] = "south"

-- Whether a behavior byte is the DOOR metatile (behavior 105).
---@param behavior integer?
---@return boolean
function MetatileBehavior.isDoor(behavior)
  return behavior == MetatileBehavior.BEHAVIOR.DOOR
end

-- TILE_BEHAVIOR_* values flagged surfable by the source behavior flag table
-- (MetatileBehavior_IsSurfableWater).
local SURFABLE_WATER = {}
for _, behavior in ipairs({ 16, 17, 18, 19, 20, 21, 25, 42, 80, 81, 82, 83, 115, 120, 124 }) do
  SURFABLE_WATER[behavior] = true
end

---@param behavior integer?
---@return boolean
function MetatileBehavior.isSurfableWater(behavior)
  return SURFABLE_WATER[behavior] == true
end

-- Field_PlayerCanSurfOnTile: the facing tile must be surfable water and
-- the standing tile must not be behavior 34, nor a bridge tile while the
-- avatar's on-bridge flag is set (MapObject_UpdateOnBridgeFlag sets it on
-- bridge-start tiles, so the deck refuses but surfacing under a bridge or
-- a warp onto the deck does not). The flag arrives as a fact; absent reads
-- as unset, like every other predicate here reads an absent behavior.
---@param standing integer?
---@param facing integer?
---@param onBridge boolean? the avatar's on-bridge flag
---@return boolean
function MetatileBehavior.canSurfOnto(standing, facing, onBridge)
  if not MetatileBehavior.isSurfableWater(facing) then
    return false
  end
  if standing == 34 then
    return false
  end
  return not (onBridge == true and (standing == 112 or standing == 113 or standing == 114 or standing == 115))
end

-- MetatileBehavior_IsRockClimbInDirection: north/south facing needs the
-- north/south climb behavior, east/west facing the east/west one.
---@param behavior integer?
---@param facing string
---@return boolean
function MetatileBehavior.isRockClimbInDirection(behavior, facing)
  if facing == "north" or facing == "south" then
    return behavior == MetatileBehavior.BEHAVIOR.ROCK_CLIMB_NORTH_SOUTH
  end
  assert(facing == "east" or facing == "west", "rock climb needs a cardinal facing")
  return behavior == MetatileBehavior.BEHAVIOR.ROCK_CLIMB_EAST_WEST
end

---@param behavior integer?
---@return string?
function MetatileBehavior.fieldAction(behavior)
  if behavior == MetatileBehavior.BEHAVIOR.WATERFALL then
    return "waterfall"
  elseif behavior == MetatileBehavior.BEHAVIOR.WHIRLPOOL then
    return "whirlpool"
  elseif MetatileBehavior.isSurfableWater(behavior) then
    return "surf"
  elseif
    behavior == MetatileBehavior.BEHAVIOR.ROCK_CLIMB_EAST_WEST
    or behavior == MetatileBehavior.BEHAVIOR.ROCK_CLIMB_NORTH_SOUTH
  then
    return "rock_climb"
  end
  return nil
end

---@param behavior integer?
---@return string?
function MetatileBehavior.ledgeDirection(behavior)
  return LEDGE_DIRECTIONS[behavior]
end

---@param behavior integer?
---@return boolean
function MetatileBehavior.isTallGrass(behavior)
  return behavior == MetatileBehavior.BEHAVIOR.TALL_GRASS
end

---@param behavior integer?
---@return boolean
function MetatileBehavior.isVeryTallGrass(behavior)
  return behavior == MetatileBehavior.BEHAVIOR.VERY_TALL_GRASS
end

-- TILE_BEHAVIOR_MUD (MetatileBehavior_IsMud).
local MUD = MetatileBehavior.BEHAVIOR.MUD

-- MetatileBehavior_CanPlaceSafariObjectOnLand: behavior 0, sand, or
-- mud, and never a collision-blocked tile.
---@param behavior integer?
---@param blocked boolean?
---@return boolean
function MetatileBehavior.canPlaceSafariObjectOnLand(behavior, blocked)
  if blocked == true then
    return false
  end
  return behavior == 0 or behavior == MetatileBehavior.BEHAVIOR.SAND or behavior == MUD
end

-- The placed-object metatile the safari permission overlay writes.
---@param behavior integer?
---@return boolean
function MetatileBehavior.isSafariPlacedObject(behavior)
  return behavior == MetatileBehavior.BEHAVIOR.SAFARI_PLACED_OBJECT
end

-- MetatileBehavior_IsBridgeStart (112) and MetatileBehavior_IsBridge
-- (113-115): standing on these means standing on the bridge deck.
local BRIDGE = { [112] = true, [113] = true, [114] = true, [115] = true }

---@param behavior integer?
---@return boolean
function MetatileBehavior.isBridge(behavior)
  return BRIDGE[behavior] == true
end

---@param behavior integer?
---@return boolean
function MetatileBehavior.isBridgeStart(behavior)
  return behavior == 112
end

---@param behavior integer?
---@return boolean
function MetatileBehavior.isIce(behavior)
  return behavior == MetatileBehavior.BEHAVIOR.ICE
end

-- The spin-slide tiles (PlayerAvatar_TryStartSpinSlide): standing on one
-- starts the spin-slide task in the tile's own direction; STOP_SLIDING ends
-- it. The direction names are the field's cardinal facing names.
local SPIN_SLIDE_DIRECTIONS = {
  [MetatileBehavior.BEHAVIOR.SLIDE_EAST] = "east",
  [MetatileBehavior.BEHAVIOR.SLIDE_WEST] = "west",
  [MetatileBehavior.BEHAVIOR.SLIDE_NORTH] = "north",
  [MetatileBehavior.BEHAVIOR.SLIDE_SOUTH] = "south",
}

---@param behavior integer?
---@return string? direction the tile sends a spin-sliding player
function MetatileBehavior.spinSlideDirection(behavior)
  if behavior == nil then
    return nil
  end
  return SPIN_SLIDE_DIRECTIONS[behavior]
end

---@param behavior integer?
---@return boolean
function MetatileBehavior.isStopSliding(behavior)
  return behavior == MetatileBehavior.BEHAVIOR.STOP_SLIDING
end

-- ItemCheckUseFunc_Bicycle refuses to mount or dismount in very tall grass
-- or mud.
---@param standing integer?
---@return boolean
function MetatileBehavior.isBikeHostileGround(standing)
  return MetatileBehavior.isVeryTallGrass(standing) or standing == MUD
end

-- ItemCheckUseFunc_FishingRod: the facing tile must be surfable water,
-- and a bridge tile refuses only while the avatar's on-bridge flag is set.
---@param standing integer?
---@param facing integer?
---@param onBridge boolean? the avatar's on-bridge flag
---@return boolean
function MetatileBehavior.canFishFrom(standing, facing, onBridge)
  return MetatileBehavior.isSurfableWater(facing) and not (onBridge == true and BRIDGE[standing] == true)
end

---@param behavior integer?
---@return boolean
function MetatileBehavior.suppressesFollowerReaction(behavior)
  return behavior == 46 or behavior == 113 or behavior == 114
end

---@param behavior integer?
---@return boolean
function MetatileBehavior.canGenerateWalkingEncounters(behavior)
  return WALKING_ENCOUNTER_BEHAVIORS[behavior] == true
end

local WARP_ENTRANCE_DIRECTIONS = {
  [MetatileBehavior.BEHAVIOR.WARP_ENTRANCE_NORTH] = "north",
  [MetatileBehavior.BEHAVIOR.WARP_ENTRANCE_SOUTH] = "south",
  [MetatileBehavior.BEHAVIOR.WARP_ENTRANCE_WEST] = "west",
  [MetatileBehavior.BEHAVIOR.WARP_ENTRANCE_EAST] = "east",
}

---@param behavior integer?
---@return string?
function MetatileBehavior.warpEntranceDirection(behavior)
  return WARP_ENTRANCE_DIRECTIONS[behavior]
end

-- MetatileBehavior_HasReflectiveSurface, classified the way the reflection
-- spawner reads it: MetatileBehavior_IsReflective (the quiet puddle, ice, and
-- reflective floors) is a still floor, MetatileBehavior_IsPuddle a puddle,
-- and the rest (river water) water. Nil when the tile reflects nothing.
local REFLECTION_SURFACES = {
  [16] = "water",
  [22] = "puddle",
  [29] = "floor",
  [32] = "floor",
  [45] = "floor",
}

---@param behavior integer?
---@return "puddle"|"water"|"floor"|nil
function MetatileBehavior.reflectionSurface(behavior)
  return REFLECTION_SURFACES[behavior]
end

return MetatileBehavior
