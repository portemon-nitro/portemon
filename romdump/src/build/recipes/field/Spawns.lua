-- Builds the spawns emit.bundle finalize payload from the frozen
-- destination tables: the teleport landing index and its marker.

local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local FieldMoveSources = require("romdump.src.config.FieldMoveSources")

local literal = require("romdump.src.build.recipes.field.FieldEntry").literal

-- Builds the spawns finalize payload. The root is leafless: the index is
-- a pure projection of the frozen FieldMoveSources destination tables,
-- so the payload is built at request time from `romSha1` (the verified
-- source identity from the frozen profile) with no adopted results.
local function buildSpawnsFinalize(romSha1)
  local Hashing = require("romdump.src.digest.Hashing")
  local spawns = {}
  for key, entry in pairs(FieldMoveSources.SPAWN_DESTINATIONS) do
    assert(type(key) == "string" and key ~= "", "spawn destinations key on spawn names")
    assert(type(entry) == "table", "spawn destinations carry records")
    assert(type(entry.map) == "string" and entry.map ~= "", "spawn destinations name a map")
    assert(
      type(entry.fieldX) == "number" and entry.fieldX % 1 == 0 and entry.fieldX >= 0,
      "spawn destinations carry tiles"
    )
    assert(
      type(entry.fieldZ) == "number" and entry.fieldZ % 1 == 0 and entry.fieldZ >= 0,
      "spawn destinations carry tiles"
    )
    spawns[key] = { map = entry.map, fieldX = entry.fieldX, fieldZ = entry.fieldZ }
  end
  local blackoutSpawns = {}
  for key, entry in pairs(FieldMoveSources.BLACKOUT_DESTINATIONS) do
    assert(type(key) == "string" and key ~= "", "blackout destinations key on spawn names")
    assert(type(entry) == "table", "blackout destinations carry records")
    assert(type(entry.map) == "string" and entry.map ~= "", "blackout destinations name a map")
    assert(type(entry.fieldX) == "number" and entry.fieldX % 1 == 0 and entry.fieldX >= 0, "blackout x is a tile")
    assert(type(entry.fieldZ) == "number" and entry.fieldZ % 1 == 0 and entry.fieldZ >= 0, "blackout z is a tile")
    assert(entry.facing == "north", "retail death destinations face north")
    blackoutSpawns[key] = { map = entry.map, fieldX = entry.fieldX, fieldZ = entry.fieldZ, facing = entry.facing }
  end
  local specialSpawns = {}
  for key, entry in pairs(FieldMoveSources.SPECIAL_SPAWN_DESTINATIONS) do
    assert(type(key) == "string" and key ~= "", "special destinations key on spawn names")
    assert(type(entry) == "table", "special destinations carry records")
    assert(type(entry.map) == "string" and entry.map ~= "", "special destinations name a map")
    assert(type(entry.fieldX) == "number" and entry.fieldX % 1 == 0 and entry.fieldX >= 0, "special x is a tile")
    assert(type(entry.fieldZ) == "number" and entry.fieldZ % 1 == 0 and entry.fieldZ >= 0, "special z is a tile")
    assert(entry.warpId == -1, "special destinations carry the unset warp id")
    assert(entry.direction == "south", "special destinations use the standard arrival facing")
    specialSpawns[key] = {
      map = entry.map,
      fieldX = entry.fieldX,
      fieldZ = entry.fieldZ,
      warpId = entry.warpId,
      direction = entry.direction,
    }
  end
  local deathWarpByMap = {}
  for key, entry in pairs(FieldMoveSources.BLACKOUT_DESTINATIONS) do
    if FieldMoveSources.DEATH_WARP_ELIGIBLE[key] == true then
      assert(type(entry.map) == "string" and entry.map ~= "", "eligible death destinations name a map")
      assert(deathWarpByMap[entry.map] == nil, "death maps name one owning spawn: " .. entry.map)
      deathWarpByMap[entry.map] = key
    end
  end
  local flypoints = {}
  for flypointKey, spawnKey in pairs(FieldMoveSources.FLYPOINT_SPAWNS) do
    assert(type(flypointKey) == "string" and flypointKey ~= "", "fly landings key on flypoint identities")
    local destination = spawns[spawnKey]
    assert(type(destination) == "table", "fly landing names a cited spawn destination: " .. tostring(spawnKey))
    flypoints[flypointKey] = {
      map = destination.map,
      fieldX = destination.fieldX,
      fieldZ = destination.fieldZ,
      spawnKey = spawnKey,
    }
  end
  local index = {
    schema = FieldMapDataCache.SPAWN_INDEX_SCHEMA,
    spawns = spawns,
    flypoints = flypoints,
    blackoutSpawns = blackoutSpawns,
    specialSpawns = specialSpawns,
    deathWarpByMap = deathWarpByMap,
  }
  assert(FieldMapDataCache.hasSpawnDestinations(index.spawns), "compiled spawn destinations satisfy the family record")
  assert(
    FieldMapDataCache.hasBlackoutDestinations(index.blackoutSpawns),
    "compiled blackout destinations satisfy the family record"
  )
  assert(
    FieldMapDataCache.hasSpecialSpawnDestinations(index.specialSpawns),
    "compiled special destinations satisfy the family record"
  )
  assert(
    FieldMapDataCache.hasDeathWarpByMap(index.deathWarpByMap),
    "compiled death-refresh reverse map satisfies the family record"
  )
  local marker = FieldMapDataCache.spawnIndexMarker(
    romSha1,
    Hashing.hashLua({
      spawns = spawns,
      flypoints = flypoints,
      blackoutSpawns = blackoutSpawns,
      specialSpawns = specialSpawns,
      deathWarpByMap = deathWarpByMap,
    })
  )
  return {
    records = {
      { role = "index", kind = "lua", value = literal(index) },
      { role = "marker", kind = "bytes", value = marker },
    },
    references = {},
  }
end

local function families(_)
  return {
    {
      name = "spawns",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        index = { kind = "file", path = FieldMapDataCache.spawnIndexPath() },
        marker = { kind = "file", path = FieldMapDataCache.spawnIndexMarkerPath() },
      },
      size = "normal",
    },
  }
end

return {
  buildSpawnsFinalize = buildSpawnsFinalize,
  families = families,
}
