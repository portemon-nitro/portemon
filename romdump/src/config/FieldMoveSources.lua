-- Verified source move/badge/map/object policy facts for field-move
-- eligibility and map compilation. Producer-only: runtime packages work
-- with the semantic keys projected into generated records, never with the
-- numeric source identities pinned here. Pure data plus small resolvers;
-- no love dependency and no I/O.
--
-- Source basis: the retail ROM's field-move check table and eligibility
-- predicates and its local field data initializer (whose default lastSpawn is
-- the mother's spawn id).
-- The obstacle sprite table below starts empty: entries land only with a
-- cited ROM correlation (the map object script invoking the matching
-- field_* standard script), never from sprite-name heuristics.

local FieldMoveSources = {}

-- The complete field-check table: every move the party menu can offer.
FieldMoveSources.MOVE_KEYS = {
  "cut",
  "fly",
  "surf",
  "strength",
  "flash",
  "rock_smash",
  "waterfall",
  "whirlpool",
  "rock_climb",
  "dig",
  "teleport",
  "headbutt",
  "sweet_scent",
  "chatter",
}

-- Semantic badge order shared with the durable progression owner.
FieldMoveSources.BADGE_ORDER = {
  "zephyr",
  "hive",
  "plain",
  "fog",
  "storm",
  "mineral",
  "glacier",
  "rising",
  "boulder",
  "cascade",
  "thunder",
  "rainbow",
  "soul",
  "marsh",
  "volcano",
  "earth",
}

-- The badge gate per move, from the source check predicates. Moves without
-- an entry need no badge: Flash gates on live weather, Headbutt/Sweet
-- Scent/Chatter/Dig/Teleport gate on map state instead.
FieldMoveSources.badgeGate = {
  cut = "hive",
  surf = "fog",
  strength = "plain",
  fly = "storm",
  rock_smash = "zephyr",
  waterfall = "rising",
  whirlpool = "glacier",
  rock_climb = "earth",
}

-- The Ruins of Alph first rooms that carry the source Flash and Escape
-- Rope exceptions (CheckUseFlashInAlphChamber, CheckUseEscapeRopeInAlphChamber);
-- both also require the fixed tile and facing at runtime.
FieldMoveSources.ALPH_FLASH_ROOM_SYMBOL = "MAP_RUINS_OF_ALPH_SOUTHEAST_ENTRANCE_FIRST_ROOM"
FieldMoveSources.ALPH_ESCAPE_ROPE_ROOM_SYMBOL = "MAP_RUINS_OF_ALPH_NORTHEAST_ENTRANCE_FIRST_ROOM"

-- Ice Path B2F carries the source Strength exception.
FieldMoveSources.ICE_PATH_B2F_SYMBOL = "MAP_ICE_PATH_B2F"

-- The Union Room link-battle map and the Colosseum battle rooms reject
-- every external field check: the retail checks gate on the UNION and
-- COLOSSEUM load types together (field_move.c, with MAP_LOAD_TYPE_COLOSSEUM
-- from include/constants/field/map_load.h), the COLOSSEUM load type is
-- entered only by CallTask_WarpToColosseum (field_warp_tasks.c), and the
-- only script callers of ScrCmd_WarpToColosseum target the single and
-- multi Wi-Fi battle areas (scr_seq_0004). Both battle rooms therefore run
-- under the COLOSSEUM load type and join the Union Room here.
FieldMoveSources.UNION_COLOSSEUM_SYMBOLS = {
  MAP_UNION = true,
  MAP_WIFI_SINGLE_BATTLE_AREA = true,
  MAP_WIFI_MULTI_BATTLE_AREA = true,
}

-- The default respawn is the mother's house spawn (GetMomSpawnId), pinned
-- against the frozen spawn catalog.
FieldMoveSources.MOTHER_SPAWN_ID = 1
FieldMoveSources.MOTHER_SPAWN_NAME = "SPAWN_NEW_BARK"

-- Source numeric badge indexes (retail ROM badge constants) in
-- semantic order: Johto 0..7, Kanto 8..15. The lowering resolves numbers
-- here so generic script code only ever sees semantic badge keys.
FieldMoveSources.BADGE_KEYS = {
  "zephyr",
  "hive",
  "plain",
  "fog",
  "storm",
  "mineral",
  "glacier",
  "rising",
  "boulder",
  "cascade",
  "thunder",
  "rainbow",
  "soul",
  "marsh",
  "volcano",
  "earth",
}

---@param index integer
---@return string|nil
function FieldMoveSources.badgeKeyForIndex(index)
  if type(index) ~= "number" or index % 1 ~= 0 then
    return nil
  end
  return FieldMoveSources.BADGE_KEYS[index + 1]
end
-- Teleport landing table: spawn key -> outdoor arrival map plus
-- destination-global tiles, transcribed from the retail ROM
-- sSpawnMaps (30 rows; macro columns flagIdx, isBlackoutSpawn,
-- isFlyPoint, deathSpawnMapNo, deathSpawnX, deathSpawnY,
-- flyPointMapNo, flyPointX, flyPointY, specialWarpMapNo, specialWarpX,
-- specialWarpY). Entries below take the FLY-point columns
-- (GetFlyWarpData reads entry offsets +6/+8/+10): Teleport arrives
-- outdoors at the last-healed vicinity, like Fly, never inside the
-- blackout-interior death columns. Coordinates are destination-global
-- tiles: the fly values track real geography (Cherrygrove west of New
-- Bark, Violet north, Azalea southwest, and so on down both regions).
--
-- Entries are keyed by location identity (the fly/death map columns),
-- cross-checked name-by-name against the frozen spawn catalog
-- (romdump/src/catalog/hgss/spawns.lua) and the retail ROM's spawn constants
-- (SPAWN_NEW_BARK = 1 .. SPAWN_ROCK_TUNNEL = 30): every row's fly map
-- matches its spawn name except rows 5-8, where the file order reads
-- CIANWOOD, GOLDENROD, OLIVINE, ECRUTEAK against catalog ids
-- 5 = GOLDENROD, 6 = ECRUTEAK, 7 = OLIVINE, 8 = CIANWOOD. Location
-- identity governs here: a Goldenrod heal resolves to Goldenrod even
-- where row position disagrees, and the runtime never consumes numeric
-- source identities. Two rows diverge between fly and special columns
-- and keep the fly value: FRONTIER (special = MAP_ROUTE_40) and
-- POKEATHLON (special = MAP_ROUTE_35). Source carries no arrival
-- facing; the runtime stamps the standard arrival facing instead.
FieldMoveSources.SPAWN_DESTINATIONS = {
  SPAWN_NEW_BARK = { map = "MAP_NEW_BARK", fieldX = 695, fieldZ = 397 },
  SPAWN_CHERRYGROVE = { map = "MAP_CHERRYGROVE", fieldX = 564, fieldZ = 392 },
  SPAWN_VIOLET = { map = "MAP_VIOLET", fieldX = 497, fieldZ = 272 },
  SPAWN_AZALEA = { map = "MAP_AZALEA", fieldX = 410, fieldZ = 461 },
  SPAWN_GOLDENROD = { map = "MAP_GOLDENROD", fieldX = 352, fieldZ = 369 },
  SPAWN_ECRUTEAK = { map = "MAP_ECRUTEAK", fieldX = 397, fieldZ = 184 },
  SPAWN_OLIVINE = { map = "MAP_OLIVINE", fieldX = 272, fieldZ = 258 },
  SPAWN_CIANWOOD = { map = "MAP_CIANWOOD", fieldX = 187, fieldZ = 370 },
  SPAWN_MAHOGANY = { map = "MAP_MAHOGANY", fieldX = 534, fieldZ = 184 },
  SPAWN_LAKE_OF_RAGE = { map = "MAP_LAKE_OF_RAGE", fieldX = 536, fieldZ = 90 },
  SPAWN_BLACKTHORN = { map = "MAP_BLACKTHORN", fieldX = 674, fieldZ = 177 },
  SPAWN_MT_SILVER = { map = "MAP_MOUNT_SILVER", fieldX = 820, fieldZ = 266 },
  SPAWN_PALLET = { map = "MAP_PALLET", fieldX = 1033, fieldZ = 364 },
  SPAWN_VIRIDIAN = { map = "MAP_VIRIDIAN", fieldX = 1032, fieldZ = 263 },
  SPAWN_PEWTER = { map = "MAP_PEWTER", fieldX = 1048, fieldZ = 107 },
  SPAWN_CERULEAN = { map = "MAP_CERULEAN", fieldX = 1309, fieldZ = 132 },
  SPAWN_LAVENDER = { map = "MAP_LAVENDER", fieldX = 1418, fieldZ = 235 },
  SPAWN_VERMILION = { map = "MAP_VERMILION", fieldX = 1297, fieldZ = 295 },
  SPAWN_CELADON = { map = "MAP_CELADON", fieldX = 1231, fieldZ = 238 },
  SPAWN_FUCHSIA = { map = "MAP_FUCHSIA", fieldX = 1209, fieldZ = 440 },
  SPAWN_CINNABAR = { map = "MAP_CINNABAR_ISLAND", fieldX = 1039, fieldZ = 503 },
  SPAWN_INDIGO = { map = "MAP_INDIGO_PLATEAU", fieldX = 912, fieldZ = 201 },
  SPAWN_SAFFRON = { map = "MAP_SAFFRON", fieldX = 1294, fieldZ = 243 },
  SPAWN_SAFARI = { map = "MAP_SAFARI_ZONE_GATE", fieldX = 82, fieldZ = 303 },
  SPAWN_FRONTIER = { map = "MAP_BATTLE_FRONTIER_FRONTIER_ACCESS", fieldX = 8, fieldZ = 15 },
  SPAWN_POKEATHLON = { map = "MAP_POKEATHLON_DOME", fieldX = 42, fieldZ = 23 },
  SPAWN_VICTORY_ROAD = { map = "MAP_ROUTE_26", fieldX = 909, fieldZ = 297 },
  SPAWN_UNION_CAVE = { map = "MAP_ROUTE_32", fieldX = 468, fieldZ = 419 },
  SPAWN_MT_MOON = { map = "MAP_ROUTE_3", fieldX = 1167, fieldZ = 107 },
  SPAWN_ROCK_TUNNEL = { map = "MAP_ROUTE_10", fieldX = 1426, fieldZ = 164 },
}

-- Flypoint flags set on entering a fly map (retail FlypointFlagAction,
-- called from FieldSystem_ResetStateOnWarp and _OnMapConnection):
-- fly map symbol -> zero-based flypoint flag index, for the sSpawnMaps rows
-- whose isFlyPoint column is set. Rows 5-8 pair their maps with the
-- numeric flypoints shown here (Cianwood sets 15, Goldenrod 16, Olivine 17,
-- Ecruteak 18), matching the region map's own flypoint table. The
-- Pokeathlon, Victory Road, Union Cave, Mt. Moon, and Rock Tunnel rows are
-- not fly points and set nothing.
FieldMoveSources.ENTRY_FLYPOINTS = {
  MAP_NEW_BARK = 11,
  MAP_CHERRYGROVE = 12,
  MAP_VIOLET = 13,
  MAP_AZALEA = 14,
  MAP_CIANWOOD = 15,
  MAP_GOLDENROD = 16,
  MAP_OLIVINE = 17,
  MAP_ECRUTEAK = 18,
  MAP_MAHOGANY = 19,
  MAP_LAKE_OF_RAGE = 20,
  MAP_BLACKTHORN = 21,
  MAP_MOUNT_SILVER = 22,
  MAP_PALLET = 0,
  MAP_VIRIDIAN = 1,
  MAP_PEWTER = 2,
  MAP_CERULEAN = 3,
  MAP_LAVENDER = 4,
  MAP_VERMILION = 5,
  MAP_CELADON = 6,
  MAP_FUCHSIA = 7,
  MAP_CINNABAR_ISLAND = 8,
  MAP_INDIGO_PLATEAU = 9,
  MAP_SAFFRON = 10,
  MAP_SAFARI_ZONE_GATE = 30,
  MAP_BATTLE_FRONTIER_FRONTIER_ACCESS = 31,
}

-- Retail sSpawnMaps death-refresh eligibility, transcribed from the
-- isBlackoutSpawn column (MapHeader_GetSpawnIdForDeathWarp only refreshes
-- the heal spawn when the entered map's death row carries the flag).
-- Twenty-five spawns refresh on entry; five never do: the lake, Pallet,
-- Cinnabar, the Pokeathlon dome, and the Victory Road gate keep the
-- recorded spawn even though whiteout still relocates through their death
-- destinations. Location identity governs, matching the death table below.
FieldMoveSources.DEATH_WARP_ELIGIBLE = {
  SPAWN_NEW_BARK = true,
  SPAWN_CHERRYGROVE = true,
  SPAWN_VIOLET = true,
  SPAWN_AZALEA = true,
  SPAWN_CIANWOOD = true,
  SPAWN_GOLDENROD = true,
  SPAWN_OLIVINE = true,
  SPAWN_ECRUTEAK = true,
  SPAWN_MAHOGANY = true,
  SPAWN_BLACKTHORN = true,
  SPAWN_MT_SILVER = true,
  SPAWN_VIRIDIAN = true,
  SPAWN_PEWTER = true,
  SPAWN_CERULEAN = true,
  SPAWN_LAVENDER = true,
  SPAWN_VERMILION = true,
  SPAWN_CELADON = true,
  SPAWN_FUCHSIA = true,
  SPAWN_INDIGO = true,
  SPAWN_SAFFRON = true,
  SPAWN_SAFARI = true,
  SPAWN_FRONTIER = true,
  SPAWN_UNION_CAVE = true,
  SPAWN_MT_MOON = true,
  SPAWN_ROCK_TUNNEL = true,
}

-- Retail sSpawnMaps death destinations, keyed by the same semantic spawn
-- identity as the outdoor table. Coordinates are local to the death map.
FieldMoveSources.BLACKOUT_DESTINATIONS = {
  SPAWN_NEW_BARK = { map = "MAP_NEW_BARK_PLAYER_HOUSE_1F", fieldX = 6, fieldZ = 8, facing = "north" },
  SPAWN_CHERRYGROVE = { map = "MAP_CHERRYGROVE_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_VIOLET = { map = "MAP_VIOLET_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_AZALEA = { map = "MAP_AZALEA_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_CIANWOOD = { map = "MAP_CIANWOOD_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_GOLDENROD = { map = "MAP_GOLDENROD_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_OLIVINE = { map = "MAP_OLIVINE_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_ECRUTEAK = { map = "MAP_ECRUTEAK_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_MAHOGANY = { map = "MAP_MAHOGANY_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_LAKE_OF_RAGE = { map = "MAP_LAKE_OF_RAGE", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_BLACKTHORN = { map = "MAP_BLACKTHORN_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_MT_SILVER = { map = "MAP_MOUNT_SILVER_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_PALLET = { map = "MAP_PALLET", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_VIRIDIAN = { map = "MAP_VIRIDIAN_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_PEWTER = { map = "MAP_PEWTER_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_CERULEAN = { map = "MAP_CERULEAN_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_LAVENDER = { map = "MAP_LAVENDER_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_VERMILION = { map = "MAP_VERMILION_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_CELADON = { map = "MAP_CELADON_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_FUCHSIA = { map = "MAP_FUCHSIA_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_CINNABAR = { map = "MAP_CINNABAR_ISLAND_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_INDIGO = { map = "MAP_POKEMON_LEAGUE_ENTRANCE", fieldX = 6, fieldZ = 21, facing = "north" },
  SPAWN_SAFFRON = { map = "MAP_SAFFRON_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_SAFARI = { map = "MAP_SAFARI_ZONE_GATE_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_FRONTIER = { map = "MAP_FRONTIER_ACCESS_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_POKEATHLON = { map = "MAP_POKEATHLON_DOME", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_VICTORY_ROAD = { map = "MAP_ROUTE_22_POKEMON_LEAGUE_RECEPTION_GATE", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_UNION_CAVE = { map = "MAP_ROUTE_32_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_MT_MOON = { map = "MAP_ROUTE_3_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
  SPAWN_ROCK_TUNNEL = { map = "MAP_ROUTE_10_POKECENTER_1F", fieldX = 8, fieldZ = 13, facing = "north" },
}

-- Retail sSpawnMaps special-warp destinations, keyed by the same semantic
-- spawn identity as the outdoor and death tables. Transcribed from
-- sSpawnMaps (30 rows; the specialWarpMapNo/X/Y
-- columns): every row's special map matches its outdoor arrival except
-- FRONTIER (special = MAP_ROUTE_40, 0xED, 0x10B) and POKEATHLON
-- (special = MAP_ROUTE_35, 0x16A, 0x10B). Coordinates are
-- destination-global tiles. GetSpecialSpawnWarpData stamps warp -1 and
-- the south facing, so every record carries them literally. Rows whose
-- special map equals the outdoor arrival still publish an independent
-- record here: runtime consumers never alias one namespace from another.
FieldMoveSources.SPECIAL_SPAWN_DESTINATIONS = {
  SPAWN_NEW_BARK = { map = "MAP_NEW_BARK", fieldX = 695, fieldZ = 397, warpId = -1, direction = "south" },
  SPAWN_CHERRYGROVE = { map = "MAP_CHERRYGROVE", fieldX = 564, fieldZ = 392, warpId = -1, direction = "south" },
  SPAWN_VIOLET = { map = "MAP_VIOLET", fieldX = 497, fieldZ = 272, warpId = -1, direction = "south" },
  SPAWN_AZALEA = { map = "MAP_AZALEA", fieldX = 410, fieldZ = 461, warpId = -1, direction = "south" },
  SPAWN_GOLDENROD = { map = "MAP_GOLDENROD", fieldX = 352, fieldZ = 369, warpId = -1, direction = "south" },
  SPAWN_ECRUTEAK = { map = "MAP_ECRUTEAK", fieldX = 397, fieldZ = 184, warpId = -1, direction = "south" },
  SPAWN_OLIVINE = { map = "MAP_OLIVINE", fieldX = 272, fieldZ = 258, warpId = -1, direction = "south" },
  SPAWN_CIANWOOD = { map = "MAP_CIANWOOD", fieldX = 187, fieldZ = 370, warpId = -1, direction = "south" },
  SPAWN_MAHOGANY = { map = "MAP_MAHOGANY", fieldX = 534, fieldZ = 184, warpId = -1, direction = "south" },
  SPAWN_LAKE_OF_RAGE = { map = "MAP_LAKE_OF_RAGE", fieldX = 536, fieldZ = 90, warpId = -1, direction = "south" },
  SPAWN_BLACKTHORN = { map = "MAP_BLACKTHORN", fieldX = 674, fieldZ = 177, warpId = -1, direction = "south" },
  SPAWN_MT_SILVER = { map = "MAP_MOUNT_SILVER", fieldX = 820, fieldZ = 266, warpId = -1, direction = "south" },
  SPAWN_PALLET = { map = "MAP_PALLET", fieldX = 1033, fieldZ = 364, warpId = -1, direction = "south" },
  SPAWN_VIRIDIAN = { map = "MAP_VIRIDIAN", fieldX = 1032, fieldZ = 263, warpId = -1, direction = "south" },
  SPAWN_PEWTER = { map = "MAP_PEWTER", fieldX = 1048, fieldZ = 107, warpId = -1, direction = "south" },
  SPAWN_CERULEAN = { map = "MAP_CERULEAN", fieldX = 1309, fieldZ = 132, warpId = -1, direction = "south" },
  SPAWN_LAVENDER = { map = "MAP_LAVENDER", fieldX = 1418, fieldZ = 235, warpId = -1, direction = "south" },
  SPAWN_VERMILION = { map = "MAP_VERMILION", fieldX = 1297, fieldZ = 295, warpId = -1, direction = "south" },
  SPAWN_CELADON = { map = "MAP_CELADON", fieldX = 1231, fieldZ = 238, warpId = -1, direction = "south" },
  SPAWN_FUCHSIA = { map = "MAP_FUCHSIA", fieldX = 1209, fieldZ = 440, warpId = -1, direction = "south" },
  SPAWN_CINNABAR = { map = "MAP_CINNABAR_ISLAND", fieldX = 1039, fieldZ = 503, warpId = -1, direction = "south" },
  SPAWN_INDIGO = { map = "MAP_INDIGO_PLATEAU", fieldX = 912, fieldZ = 201, warpId = -1, direction = "south" },
  SPAWN_SAFFRON = { map = "MAP_SAFFRON", fieldX = 1294, fieldZ = 243, warpId = -1, direction = "south" },
  SPAWN_SAFARI = { map = "MAP_SAFARI_ZONE_GATE", fieldX = 82, fieldZ = 303, warpId = -1, direction = "south" },
  SPAWN_FRONTIER = { map = "MAP_ROUTE_40", fieldX = 237, fieldZ = 267, warpId = -1, direction = "south" },
  SPAWN_POKEATHLON = { map = "MAP_ROUTE_35", fieldX = 362, fieldZ = 267, warpId = -1, direction = "south" },
  SPAWN_VICTORY_ROAD = { map = "MAP_ROUTE_26", fieldX = 909, fieldZ = 297, warpId = -1, direction = "south" },
  SPAWN_UNION_CAVE = { map = "MAP_ROUTE_32", fieldX = 468, fieldZ = 419, warpId = -1, direction = "south" },
  SPAWN_MT_MOON = { map = "MAP_ROUTE_3", fieldX = 1167, fieldZ = 107, warpId = -1, direction = "south" },
  SPAWN_ROCK_TUNNEL = { map = "MAP_ROUTE_10", fieldX = 1426, fieldZ = 164, warpId = -1, direction = "south" },
}

-- The retail fly destinations' landing identities: each semantic flypoint the
-- region map names resolves to the cited spawn record of the same place, so a
-- confirmed flypoint lands where the source's own Fly warp does. The keys are
-- the region-map flypoint identities; the values are the cited spawn keys.
FieldMoveSources.FLYPOINT_SPAWNS = {
  ["hg.flypoint.new-bark"] = "SPAWN_NEW_BARK",
  ["hg.flypoint.cherrygrove"] = "SPAWN_CHERRYGROVE",
  ["hg.flypoint.violet"] = "SPAWN_VIOLET",
  ["hg.flypoint.azalea"] = "SPAWN_AZALEA",
  ["hg.flypoint.goldenrod"] = "SPAWN_GOLDENROD",
  ["hg.flypoint.ecruteak"] = "SPAWN_ECRUTEAK",
  ["hg.flypoint.olivine"] = "SPAWN_OLIVINE",
  ["hg.flypoint.cianwood"] = "SPAWN_CIANWOOD",
  ["hg.flypoint.mahogany"] = "SPAWN_MAHOGANY",
  ["hg.flypoint.lake-of-rage"] = "SPAWN_LAKE_OF_RAGE",
  ["hg.flypoint.blackthorn"] = "SPAWN_BLACKTHORN",
  ["hg.flypoint.mount-silver"] = "SPAWN_MT_SILVER",
  ["hg.flypoint.pallet"] = "SPAWN_PALLET",
  ["hg.flypoint.viridian"] = "SPAWN_VIRIDIAN",
  ["hg.flypoint.pewter"] = "SPAWN_PEWTER",
  ["hg.flypoint.cerulean"] = "SPAWN_CERULEAN",
  ["hg.flypoint.lavender"] = "SPAWN_LAVENDER",
  ["hg.flypoint.vermilion"] = "SPAWN_VERMILION",
  ["hg.flypoint.celadon"] = "SPAWN_CELADON",
  ["hg.flypoint.fuchsia"] = "SPAWN_FUCHSIA",
  ["hg.flypoint.cinnabar"] = "SPAWN_CINNABAR",
  ["hg.flypoint.indigo-plateau"] = "SPAWN_INDIGO",
  ["hg.flypoint.saffron"] = "SPAWN_SAFFRON",
  ["hg.flypoint.safari"] = "SPAWN_SAFARI",
  ["hg.flypoint.frontier"] = "SPAWN_FRONTIER",
  ["hg.flypoint.pokeathlon"] = "SPAWN_POKEATHLON",
  ["hg.flypoint.victory-road"] = "SPAWN_VICTORY_ROAD",
}

---@param spawnKey string|nil
---@return table<string, unknown>|nil a fresh destination record, never a live table
function FieldMoveSources.spawnDestinationForKey(spawnKey)
  if type(spawnKey) ~= "string" then
    return nil
  end
  local entry = FieldMoveSources.SPAWN_DESTINATIONS[spawnKey]
  if type(entry) ~= "table" then
    return nil
  end
  return { map = entry.map, fieldX = entry.fieldX, fieldZ = entry.fieldZ }
end

-- Rock Smash item tables (the retail ROM's three 8-entry item tables, indexed
-- by the drawn item index) keyed by the table type the per-map member names
-- (0 default, 1 Ruins of Alph, 2 Cliff Cave). The Alph and Cliff Cave tables
-- differ per game version.
FieldMoveSources.ROCK_SMASH_ITEM_TABLES = {
  [0] = {
    heartgold = {
      "MAX_ETHER",
      "REVIVE",
      "HEART_SCALE",
      "RED_SHARD",
      "BLUE_SHARD",
      "GREEN_SHARD",
      "YELLOW_SHARD",
      "STAR_PIECE",
    },
    soulsilver = {
      "MAX_ETHER",
      "REVIVE",
      "HEART_SCALE",
      "RED_SHARD",
      "BLUE_SHARD",
      "GREEN_SHARD",
      "YELLOW_SHARD",
      "STAR_PIECE",
    },
  },
  [1] = {
    heartgold = {
      "RED_SHARD",
      "YELLOW_SHARD",
      "HELIX_FOSSIL",
      "MAX_ETHER",
      "BLUE_SHARD",
      "GREEN_SHARD",
      "OLD_AMBER",
      "MAX_REVIVE",
    },
    soulsilver = {
      "BLUE_SHARD",
      "GREEN_SHARD",
      "DOME_FOSSIL",
      "MAX_ETHER",
      "RED_SHARD",
      "YELLOW_SHARD",
      "OLD_AMBER",
      "MAX_REVIVE",
    },
  },
  [2] = {
    heartgold = {
      "MAX_ETHER",
      "PEARL",
      "BIG_PEARL",
      "RED_SHARD",
      "YELLOW_SHARD",
      "CLAW_FOSSIL",
      "CLAW_FOSSIL",
      "RARE_BONE",
    },
    soulsilver = {
      "MAX_ETHER",
      "PEARL",
      "BIG_PEARL",
      "BLUE_SHARD",
      "GREEN_SHARD",
      "ROOT_FOSSIL",
      "ROOT_FOSSIL",
      "RARE_BONE",
    },
  },
}

-- Headbutt slot interval widths (the retail ROM's headbutt slot roll over
-- 0..99: 50, 15, 15, 10, 5, 5).
FieldMoveSources.HEADBUTT_SLOT_WEIGHTS = { 50, 15, 15, 10, 5, 5 }

FieldMoveSources.OBSTACLE_KINDS = {
  "cut_tree",
  "smash_rock",
  "strength_boulder",
}

-- Sprite id -> obstacle kind, verified against ROM script correlations.
-- Empty until the first cited entry: the compiler decorates only proven
-- identities, and an undecorated actor fails obstacle checks loudly.
--
-- Cited entries (the retail ROM's field-move check table maps facing-object
-- sprites to check flags: SPRITE_TREE (86) -> TREE, SPRITE_ROCK (84) -> ROCK,
-- SPRITE_BREAKROCK (85) -> BREAKROCK; the
-- menu entries std_menu_cut/strength/rock_smash consume the same facing
-- object):
-- ROM correlation on the canonical SoulSilver dump (540 maps, 2667 object
-- events): sprite 86 appears 48 times (all with per-object presence flags
-- 16..22, e.g. MAP_ROUTE_2/MAP_ROUTE_9), sprite 84 appears 33 times, and
-- sprite 85 appears 103 times (e.g. MAP_BURNED_TOWER_1F/MAP_ROUTE_3).
-- The identities are live shipped data used through the same facing-object
-- mechanism, never sprite-name heuristics.
local SPRITE_OBSTACLE_KINDS = {
  [86] = "cut_tree",
  [84] = "strength_boulder",
  [85] = "smash_rock",
}

---@param spriteId integer
---@return string|nil
function FieldMoveSources.obstacleKindForSprite(spriteId)
  return SPRITE_OBSTACLE_KINDS[spriteId]
end

FieldMoveSources.SPRITE_OBSTACLE_KINDS = SPRITE_OBSTACLE_KINDS

return FieldMoveSources
