-- Lua-owned field-map source policy consumed by the field-map-data
-- producer path: trainer identity ranges/sight rules, placeholder-map
-- exclusion, header-type transition environments, and the semantic battle
-- backgrounds backing presented-battle scene selection. Pure data plus
-- small resolvers; no love dependency and no I/O. Moved here from
-- FieldMapDataCompiler so the native map-data operation receives evaluated
-- data instead of compiling Lua-owned selection into C++.

local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local Errors = require("libs.errors.src.Errors")
local MapReference = require("romdump.src.catalog.hgss.maps")
local FieldObjectMovement = require("libs.assets.src.field.FieldObjectMovement")

local MapSources = {}

-- include/constants/std_script.h: an object whose raw script id falls inside a
-- trainer group addresses that group's shared trainer scripts rather than this
-- map's own bank. Every trainer entry of a group aliases the one talk body, the
-- entry at LAST_TRAINER_INDEX is the approach scene, and a trainer's native
-- identity is its own offset plus FIRST_TRAINER_INDEX. The two groups differ
-- only in which engagement slot of a native double pair the object fills.
MapSources.FIRST_TRAINER_INDEX = 1
MapSources.LAST_TRAINER_INDEX = 740
MapSources.TRAINER_SCRIPT_MEMBER = 953
MapSources.TRAINER_TALK_SCRIPT_INDEX = 738
MapSources.TRAINER_APPROACH_SCRIPT_INDEX = 739
MapSources.TRAINER_RANGES = {
  { rangeStart = 3000, partner = "first" },
  { rangeStart = 5000, partner = "second" },
}

-- src/map_object_behavior.c::MapObject_GetTrainerSightType: object types 4..8
-- see along their facing like type 1, while types 0 and 3 never sight. The
-- sight reach is the object's own param0.
MapSources.TRAINER_SIGHT_TYPES = {
  [0] = 0,
  [1] = 1,
  [2] = 2,
  [3] = 3,
  [4] = 1,
  [5] = 1,
  [6] = 1,
  [7] = 1,
  [8] = 1,
}

-- Catalog header symbols without field-data members. Direct compilation
-- remains strict, while aggregate enumeration omits records that have no
-- field data to publish.
MapSources.NON_FIELD_MAP_SYMBOLS = {
  MAP_NOTHING = true,
  MAP_UNDERGROUND = true,
}

MapSources.TRANSITION_ENVIRONMENT_BY_MAP_TYPE = {
  CAVE = "cave",
  CITY_TOWN = "outdoors",
  ROUTE = "outdoors",
  INTERIOR = "building",
  POKEMON_CENTER = "building",
}

local battleBackgrounds = {}
for _, background in ipairs(BattlePresentationCache.BACKGROUNDS) do
  battleBackgrounds[background] = true
end
MapSources.BATTLE_BACKGROUNDS = battleBackgrounds

-- Validated accessor over the pinned HGSS map-header reference catalog
-- (romdump/src/catalog/hgss/maps.lua). Records are immutable by convention;
-- callers must not mutate them.
local catalogById = {}
local catalogBySymbol = {}
local CATALOG_COUNT = 540
assert(MapReference.schema == 2, "unsupported HGSS map reference schema")
assert(MapReference.count == CATALOG_COUNT, "HGSS map reference must contain 540 records")
for id = 0, CATALOG_COUNT - 1 do
  local source = assert(MapReference.byId[id], "missing HGSS map reference id " .. id)
  assert(source.id == id, "HGSS map reference id mismatch at " .. id)
  assert(not catalogBySymbol[source.symbol], "duplicate HGSS map symbol " .. source.symbol)
  catalogById[id] = source
  catalogBySymbol[source.symbol] = id
end
local catalog = { VERSION = "hgss-map-catalog-v1" }
function catalog.get(idOrSymbol)
  local id = idOrSymbol
  if type(idOrSymbol) == "string" then
    id = catalogBySymbol[idOrSymbol]
  end
  local record = id ~= nil and catalogById[id] or nil
  if not record then
    return nil,
      Errors.new("MAP_CATALOG_UNKNOWN", "no catalog record for " .. tostring(idOrSymbol), { key = idOrSymbol })
  end
  return record
end
function catalog.require(idOrSymbol)
  local record, err = catalog.get(idOrSymbol)
  if not record then
    error(err)
  end
  return record
end
function catalog.areaForMapHeader(mapHeaderId)
  return catalogById[mapHeaderId]
end
function catalog.idForSymbol(symbol)
  return catalogBySymbol[symbol]
end
function catalog.symbolForId(mapId)
  local record = catalogById[mapId]
  return record and record.symbol or nil
end
function catalog.all()
  local id = -1
  local function nextRecord()
    id = id + 1
    if id == CATALOG_COUNT then
      return nil
    end
    return catalogById[id]
  end
  return nextRecord
end
MapSources.catalog = catalog

-- Ascending ids of every catalog map except the placeholder symbols with
-- no field-data members (NON_FIELD_MAP_SYMBOLS above).
---@return integer[]
function MapSources.supportedMapIds()
  local ids = {}
  local seen = {}
  for record in catalog.all() do
    if not MapSources.NON_FIELD_MAP_SYMBOLS[record.symbol] and not seen[record.id] then
      seen[record.id] = true
      ids[#ids + 1] = record.id
    end
  end
  table.sort(ids)
  return ids
end

-- Raw object-movement selector -> semantic movement name, ascending by raw
-- id. Each name is validated against the runtime movement profile owner.
local movementNames = {
  "stationary", "player", "look_around", "wander_around", "wander_north_south",
  "wander_west_east", "look_north_west", "look_north_east", "look_south_west", "look_south_east",
  "look_north_south_west", "look_north_south_east", "look_north_west_east", "look_south_west_east", "look_north",
  "look_south", "look_west", "look_east", "rotate_counterclockwise", "rotate_clockwise",
  "walk_back_and_forth", "walk_north_east_west_south", "walk_east_west_south_north", "walk_south_north_east_west", "walk_west_south_north_east",
  "walk_west_east_south_north", "walk_north_west_east_south", "walk_south_north_west_east", "walk_east_south_north_west", "walk_west_north_south_east",
  "walk_north_south_east_west", "walk_east_west_north_south", "walk_south_east_west_north", "walk_east_north_south_west", "walk_north_south_west_east",
  "walk_west_east_north_south", "walk_south_west_east_north", "walk_north_west_south_east", "walk_south_east_north_west", "walk_west_south_east_north",
  "walk_east_north_west_south", "walk_north_east_south_west", "walk_south_west_north_east", "walk_west_north_east_south", "walk_east_south_west_north",
  "look_north_south", "look_west_east", "null_slot", "follow_player", "vs_seeker_spin",
  "follow_partner", "disguise_snow", "disguise_sand", "disguise_rock", "disguise_grass",
  "follow_transition_a", "follow_transition_b",
}
MapSources.objectMovementTypes = {}
for rawMovement, name in ipairs(movementNames) do
  assert(FieldObjectMovement.isType(name), "source movement has no semantic profile")
  MapSources.objectMovementTypes[#MapSources.objectMovementTypes + 1] = { id = rawMovement - 1, value = name }
end

return MapSources
