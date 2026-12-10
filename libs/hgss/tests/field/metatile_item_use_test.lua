-- The tile predicates behind the Bicycle and fishing-rod use checks.

local Assert = require("tests.support.Assert")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")

local T = {}

local RIVER_WATER = 16
local VERY_TALL_GRASS = 3
local MUD = 164
local BRIDGE_START = 112
local BRIDGE = 113

function T.bikes_refuse_very_tall_grass_and_mud_underfoot()
  Assert.isTrue(MetatileBehavior.isBikeHostileGround(VERY_TALL_GRASS))
  Assert.isTrue(MetatileBehavior.isBikeHostileGround(MUD))
  Assert.isFalse(MetatileBehavior.isBikeHostileGround(0))
end

-- ItemCheckUseFunc_FishingRod refuses only while the avatar's on-bridge
-- flag is set (MapObject_UpdateOnBridgeFlag): a deck entered through its
-- start tile refuses, but bridge tiles reached without that flag --
-- surfing under a bridge (behavior 115) or a warp onto the deck -- cast.
function T.rods_cast_into_water_ahead_unless_the_on_bridge_flag_is_set()
  Assert.isTrue(MetatileBehavior.canFishFrom(0, RIVER_WATER, false))
  Assert.isTrue(MetatileBehavior.canFishFrom(RIVER_WATER, RIVER_WATER, false), "a surfing player fishes too")
  Assert.isFalse(MetatileBehavior.canFishFrom(0, 0, false))
  Assert.isFalse(MetatileBehavior.canFishFrom(BRIDGE_START, RIVER_WATER, true))
  Assert.isFalse(MetatileBehavior.canFishFrom(BRIDGE, RIVER_WATER, true))
  Assert.isTrue(MetatileBehavior.canFishFrom(BRIDGE, RIVER_WATER, false), "a bridge tile without the flag casts")
  Assert.isTrue(
    MetatileBehavior.canFishFrom(115, RIVER_WATER, false),
    "surfing under a bridge casts from the over-water tile"
  )
end

return { tests = T }
