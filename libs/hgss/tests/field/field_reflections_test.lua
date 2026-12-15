-- FieldReflections reproduces the map-object reflection lifecycle of the
-- retail ROM (MapObject_CreateReflection / MapObject_UpdateReflection in
-- map_object_update.c, the effects in field_reflection.c): a reflection
-- spawns when a step starts onto a reflective tile or a tile whose southern
-- neighbor is reflective, survives while the tile south of the object stays
-- reflective at each step end, and is drawn below the object with a
-- per-kind depth and a rippling X scale on water.

local Assert = require("tests.support.Assert")
local FieldReflections = require("libs.hgss.src.world.FieldReflections")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")

local T = { metadata = { capabilities = {} }, tests = {} }

local ICE, PUDDLE, RIVER, PUDDLE_QUIET, FLOOR = 32, 22, 16, 29, 0

-- A behavior grid keyed "x:z"; anything unlisted is plain floor.
local function grid(tiles)
  return function(fieldX, fieldZ)
    return tiles[fieldX .. ":" .. fieldZ] or FLOOR
  end
end

local function object(fieldX, fieldZ, overrides)
  local record = {
    key = "player",
    spriteId = 0,
    fieldX = fieldX,
    fieldZ = fieldZ,
    stepping = false,
    follower = false,
    large = false,
    x = fieldX + 0.5,
    y = 2,
    z = fieldZ + 0.5,
    lift = 0,
    visible = true,
  }
  for key, value in pairs(overrides or {}) do
    record[key] = value
  end
  if record.groundY == nil then
    record.groundY = record.y
  end
  return record
end

local function live(reflections, key)
  return reflections:status()[key or "player"]
end

function T.tests.a_step_onto_ice_spawns_a_floor_reflection_that_ends_where_the_south_tile_is_not_reflective()
  local reflections = FieldReflections.new()
  local behaviorAt = grid({ ["4:5"] = ICE })
  reflections:updateFixed({ object(5, 5) }, behaviorAt)
  Assert.isNil(live(reflections), "plain floor casts no reflection")

  -- The source moves the object's coordinates to the destination when the
  -- step starts, so the reflection appears with the first step update.
  reflections:updateFixed({ object(4, 5, { stepping = true }) }, behaviorAt)
  local status = assert(live(reflections), "a step onto ice spawns a reflection")
  Assert.equal(status.kind, "floor", "ice is a reflective floor")
  Assert.isFalse(status.large)

  reflections:updateFixed({ object(4, 5, { stepping = true }) }, behaviorAt)
  Assert.notNil(live(reflections), "the reflection lives for the whole step")

  -- MapObject_UpdateReflection tests only the tile south of the object.
  reflections:updateFixed({ object(4, 5) }, behaviorAt)
  Assert.isNil(live(reflections), "the step ends with no reflective tile to the south")
end

function T.tests.a_reflective_south_neighbor_keeps_the_reflection_and_the_kind_sticks()
  local reflections = FieldReflections.new()
  local behaviorAt = grid({ ["5:6"] = PUDDLE, ["4:6"] = ICE })
  reflections:updateFixed({ object(5, 5) }, behaviorAt)
  local status = assert(live(reflections), "a reflective south neighbor spawns at object creation")
  Assert.equal(status.kind, "puddle")

  reflections:updateFixed({ object(4, 5, { stepping = true }) }, behaviorAt)
  reflections:updateFixed({ object(4, 5) }, behaviorAt)
  status = assert(live(reflections), "the reflection survives a step that keeps a reflective south tile")
  Assert.equal(status.kind, "puddle", "a live reflection keeps the kind it spawned with")

  -- Standing on the reflective tile itself is not enough at a step end.
  reflections:updateFixed({ object(4, 6, { stepping = true }) }, behaviorAt)
  reflections:updateFixed({ object(4, 6) }, behaviorAt)
  Assert.isNil(live(reflections), "a non-reflective south tile clears it at the step end")
end

function T.tests.kinds_follow_the_source_behavior_predicates()
  local reflections = FieldReflections.new()
  local cases = { [RIVER] = "water", [PUDDLE] = "puddle", [PUDDLE_QUIET] = "floor", [ICE] = "floor", [45] = "floor" }
  for behavior, kind in pairs(cases) do
    reflections:clear()
    reflections:updateFixed({ object(1, 1) }, grid({ ["1:1"] = behavior }))
    Assert.equal(assert(live(reflections)).kind, kind, "behavior " .. behavior)
  end
end

function T.tests.a_teleport_respawns_without_an_arrival_and_a_sprite_change_restarts()
  local reflections = FieldReflections.new()
  local behaviorAt = grid({ ["9:9"] = ICE, ["5:6"] = ICE })
  reflections:updateFixed({ object(5, 5) }, behaviorAt)
  Assert.notNil(live(reflections))
  -- A placement sets START_MOVEMENT without END_MOVEMENT: the reflection
  -- stays live although nothing south of the new tile reflects.
  reflections:updateFixed({ object(9, 9) }, behaviorAt)
  Assert.notNil(live(reflections), "a placement never runs the step-end check")

  reflections:updateFixed({ object(1, 1, { spriteId = 7 }) }, behaviorAt)
  Assert.isNil(live(reflections), "a sprite change clears the reflection before respawning on plain floor")
end

function T.tests.objects_that_leave_drop_their_reflection()
  local reflections = FieldReflections.new()
  local behaviorAt = grid({ ["1:1"] = ICE })
  reflections:updateFixed({ object(1, 1), object(1, 1, { key = "npc" }) }, behaviorAt)
  Assert.notNil(live(reflections, "npc"))
  reflections:updateFixed({ object(1, 1) }, behaviorAt)
  Assert.isNil(live(reflections, "npc"), "an absent object's reflection is destroyed")
  Assert.notNil(live(reflections, "player"))
end

function T.tests.water_ripples_its_x_scale_between_the_source_bounds_and_floors_do_not()
  local reflections = FieldReflections.new()
  local behaviorAt = grid({ ["1:1"] = RIVER, ["3:3"] = ICE })
  local objects = { object(1, 1), object(3, 3, { key = "npc" }) }
  reflections:updateFixed(objects, behaviorAt)
  Assert.equal(live(reflections).scaleX, 1, "a new reflection starts unscaled")
  local scales = {}
  for tick = 1, 40 do
    reflections:updateFixed(objects, behaviorAt)
    scales[tick] = live(reflections).scaleX
    Assert.equal(live(reflections, "npc").scaleX, 1, "a floor reflection never ripples")
  end
  Assert.near(scales[1], 1 + 0x40 / 0x1000, 1e-9, "the scale steps 0x40 per update")
  Assert.near(scales[8], 0x1200 / 0x1000, 1e-9, "the scale stops at its maximum")
  Assert.near(scales[9], 0x1200 / 0x1000 - 0x40 / 0x1000, 1e-9, "then reverses")
  Assert.near(scales[24], 0xE00 / 0x1000, 1e-9, "and reverses again at its minimum")
  Assert.near(scales[25], 0xE00 / 0x1000 + 0x40 / 0x1000, 1e-9)
end

function T.tests.placement_applies_the_kind_depth_and_northward_offset_and_interpolates()
  local reflections = FieldReflections.new()
  reflections:updateFixed(
    { object(1, 1), object(3, 3, { key = "npc", y = 1 }) },
    grid({ ["1:1"] = RIVER, ["3:3"] = PUDDLE })
  )
  local water = reflections:placementInto({}, "player", 1)
  Assert.near(water.x, 1.5, 1e-9)
  Assert.near(water.y, 2 - 20 / 16, 1e-9, "water reflections sit 20 units below the ground")
  Assert.near(water.z, 1.5 - 7 / 16, 1e-9, "every reflection sits 7 units north of its object")
  local puddle = reflections:placementInto({}, "npc", 1)
  Assert.near(puddle.y, 1 - 14 / 16, 1e-9, "puddle reflections sit 14 units below the ground")

  reflections:updateFixed(
    { object(1, 1, { x = 2.5 }), object(3, 3, { key = "npc", y = 1 }) },
    grid({ ["1:1"] = RIVER, ["3:3"] = PUDDLE })
  )
  Assert.near(reflections:placementInto({}, "player", 0.5).x, 2, 1e-9, "draws interpolate between updates")
end

-- ReflectionEffect_CalcPosition follows the facing vector's X and Z. The
-- fishing sprite facing south (SPRITE_FISHINGHERO) instead reflects its Z
-- about 0x1800, and while the player fishes the follower's reflection drops
-- its lift term.
function T.tests.the_facing_vector_and_the_fishing_sprite_shift_the_placement()
  local reflections = FieldReflections.new()
  local behaviorAt = grid({ ["1:1"] = ICE, ["3:3"] = ICE })
  local function update(playerOverrides)
    reflections:updateFixed({
      object(1, 1, playerOverrides),
      object(3, 3, { key = "partner", follower = true, lift = 0.6 }),
    }, behaviorAt)
    return reflections:placementInto({}, "player", 1), reflections:placementInto({}, "partner", 1)
  end
  local floorY = 2 - 14 / 16
  local followerY = floorY - 0x514 / 0x10000

  local player, follower = update({ facing = "east", offsetX = 5 / 16, offsetZ = 0 })
  Assert.near(player.x, 1.5 + 5 / 16, 1e-9, "the facing vector's X shifts the reflection")
  Assert.near(player.z, 1.5 - 7 / 16, 1e-9)
  Assert.near(follower.y, followerY - 0.6 / 6, 1e-9, "a walking player leaves the follower's lift term")

  player = update({ facing = "south", offsetZ = 6 / 16 })
  Assert.near(player.z, 1.5 + 6 / 16 - 7 / 16, 1e-9, "the walking sprite follows the facing vector's Z")

  player, follower = update({ fishing = true, facing = "south", offsetZ = 6 / 16 })
  Assert.near(player.z, 1.5 + 1.5 / 16 - 6 / 16 - 7 / 16, 1e-9, "the south-facing fishing sprite reflects its Z")
  Assert.near(follower.y, followerY, 1e-9, "a fishing player zeroes the follower's lift term")

  player = update({ fishing = true, facing = "west", offsetX = -5 / 16, offsetZ = 0 })
  Assert.near(player.x, 1.5 - 5 / 16, 1e-9)
  Assert.near(player.z, 1.5 - 7 / 16, 1e-9, "only facing south changes the fishing Z")
end

function T.tests.placement_uses_snapped_terrain_height_before_reflection_depth()
  local reflections = FieldReflections.new()
  reflections:updateFixed(
    { object(1, 1, { y = 4, groundY = 0, offsetX = 0.25, offsetZ = -0.125 }) },
    grid({ ["1:1"] = ICE })
  )
  local placement = reflections:placementInto({}, "player", 1)
  Assert.near(placement.x, 1.75, 1e-9, "horizontal facing displacement shifts the reflection")
  Assert.near(placement.y, -14 / 16, 1e-9, "the snapped ground height is used before depth")
  Assert.near(placement.z, 1.5 - 0.125 - 7 / 16, 1e-9)
end

function T.tests.a_coordinate_frame_change_resets_reflection_interpolation()
  local reflections = FieldReflections.new()
  local behaviorAt = grid({ ["1:1"] = ICE, ["20:1"] = ICE })
  reflections:updateFixed({ object(1, 1, { frameKey = "map:1:0:0" }) }, behaviorAt)
  reflections:updateFixed({ object(20, 1, { frameKey = "map:1:32:0" }) }, behaviorAt)
  Assert.near(
    reflections:placementInto({}, "player", 0.5).x,
    20.5,
    1e-9,
    "a rebase does not interpolate the reflection away from its actor"
  )
end

function T.tests.a_reflection_survives_a_map_owner_change_until_its_step_ends()
  local reflections = FieldReflections.new()
  local firstMap, nextMap = {}, {}
  local behaviorAt = function(_, _, runtimeMap)
    return runtimeMap == firstMap and ICE or FLOOR
  end
  reflections:updateFixed({ object(1, 1, { runtimeMap = firstMap, frameKey = "map:1:0:0" }) }, behaviorAt)
  Assert.notNil(live(reflections))
  -- A seamless connection runs neither CreateReflection nor UpdateReflection
  -- in the source: the live kind persists across the owner change.
  reflections:updateFixed({ object(1, 1, { runtimeMap = nextMap, frameKey = "map:2:0:0" }) }, behaviorAt)
  Assert.notNil(live(reflections), "a map owner change retains the live reflection")
  reflections:updateFixed(
    { object(2, 1, { runtimeMap = nextMap, frameKey = "map:2:0:0", stepping = true }) },
    behaviorAt
  )
  reflections:updateFixed({ object(2, 1, { runtimeMap = nextMap, frameKey = "map:2:0:0" }) }, behaviorAt)
  Assert.isNil(live(reflections), "the next step end re-evaluates against the new owner")
end

function T.tests.a_frame_change_on_the_landing_tick_still_runs_the_step_end_check()
  local reflections = FieldReflections.new()
  local behaviorAt = grid({ ["4:5"] = ICE })
  reflections:updateFixed({ object(5, 5) }, behaviorAt)
  reflections:updateFixed({ object(4, 5, { stepping = true, frameKey = "map:1:0:0" }) }, behaviorAt)
  Assert.notNil(live(reflections))
  reflections:updateFixed({ object(4, 5, { frameKey = "map:1:32:0" }) }, behaviorAt)
  Assert.isNil(live(reflections), "landing on a south-plain tile clears even when the frame rolls that tick")
end

function T.tests.a_placement_mid_step_never_runs_the_step_end_check()
  local reflections = FieldReflections.new()
  local behaviorAt = grid({ ["4:5"] = ICE, ["9:10"] = RIVER })
  reflections:updateFixed({ object(5, 5) }, behaviorAt)
  reflections:updateFixed({ object(4, 5, { stepping = true }) }, behaviorAt)
  Assert.equal(assert(live(reflections)).kind, "floor")
  -- A placement interrupts the step: retail keeps the stale kind until the
  -- next genuine landing instead of clearing it at the interrupted tile.
  reflections:updateFixed({ object(9, 9) }, behaviorAt)
  Assert.equal(assert(live(reflections)).kind, "floor", "the interrupted step keeps its reflection kind")
end

function T.tests.a_reflection_without_ground_sits_at_zero_before_the_lift_term()
  local reflections = FieldReflections.new()
  local follower = object(1, 1, { key = "partner", follower = true, lift = 0.6 })
  follower.groundY = nil
  reflections:updateFixed({ follower }, grid({ ["1:1"] = RIVER }))
  Assert.near(
    reflections:placementInto({}, "partner", 1).y,
    -0.6 / 6 - 0x514 / 0x10000,
    1e-9,
    "with no terrain under the object the source pins Y to zero instead of subtracting the depth"
  )
end

function T.tests.update_field_keeps_reflections_with_their_resident_map()
  local reflections = FieldReflections.new()
  local function map(mapId, behavior, terrain)
    return {
      mapId = mapId,
      coordinateOrigin = { x = 0, z = 0 },
      terrain = terrain,
      collision = {
        containsLocal = function()
          return true
        end,
        getLocal = function()
          return { behavior = behavior }
        end,
      },
    }
  end
  local residentMap = map(
    2,
    ICE,
    TerrainSurface.new({
      plates = {
        {
          id = 0,
          minX = 0,
          minZ = 0,
          maxX = 32,
          maxZ = 32,
          normal = { x = 0.5, y = 0.8660254037844386, z = 0 },
          distance = 0,
          slopeClass = "slope",
        },
      },
    })
  )
  local actor = {
    actorId = "map:2:object:0",
    visualId = 7,
    numericState = function()
      return {
        resident = 1,
        hasWorldPosition = 1,
        visible = 1,
        fieldX = 3,
        fieldZ = 3,
        worldX = -12.5,
        worldY = 0,
        worldZ = -12.5,
        hasSurfaceId = 0,
      }
    end,
    scriptedMotionState = function()
      return nil
    end,
    getPresentationOffset = function()
      return { x = 0, y = 0, z = 0 }
    end,
  }
  local player = {
    actorId = "player",
    spriteId = 1,
    fieldX = 1,
    fieldZ = 1,
    worldX = -14.5,
    worldY = 0,
    worldZ = -14.5,
    surfaceId = nil,
    facing = "south",
    jumpLift = function()
      return 0
    end,
  }
  reflections:updateField({
    map = map(1, FLOOR),
    player = player,
    playerVisual = {
      actorId = "player",
      spriteId = 1,
      heldOffset = function()
        return 0, 0
      end,
    },
    playerAvatar = {
      visualState = function()
        return "walking"
      end,
    },
    actors = {
      currentMapId = 1,
      partnerId = function()
        return nil
      end,
      actorsOf = function()
        return {}
      end,
      forEachResidentActor = function(_, visit)
        visit(actor, residentMap)
      end,
    },
  })
  local key = "map:2:object:0"
  Assert.notNil(live(reflections, key), "a retained map actor keeps its own reflection")
  Assert.near(
    reflections:placementInto({}, key, 1).y,
    (-1.5 / 0.8660254037844386) - 14 / 16,
    1e-9,
    "reflection height snaps to the resident map's slope"
  )
end

-- The ground-height sample behind a reflection is cosmetic: when two terrain
-- surfaces tie exactly at an actor's position (duplicate covering records of
-- one floor), the sample keeps the actor's own height instead of crashing
-- the field update.
function T.tests.ambiguous_terrain_falls_back_to_the_actor_height()
  local reflections = FieldReflections.new()
  local flat = { x = 0, y = 1, z = 0 }
  local terrain = TerrainSurface.new({
    plates = {
      { id = 40, minX = 100, minZ = 100, maxX = 104, maxZ = 104, normal = flat, distance = 0 },
      { id = 1, minX = 0, minZ = 0, maxX = 32, maxZ = 32, normal = flat, distance = 0 },
      { id = 2, minX = 0, minZ = 0, maxX = 32, maxZ = 32, normal = flat, distance = 0 },
    },
  })
  local residentMap = {
    mapId = 2,
    coordinateOrigin = { x = 0, z = 0 },
    terrain = terrain,
    collision = {
      containsLocal = function()
        return true
      end,
      getLocal = function()
        return { behavior = ICE }
      end,
    },
  }
  local actor = {
    actorId = "map:2:object:0",
    visualId = 7,
    numericState = function()
      return {
        resident = 1,
        hasWorldPosition = 1,
        visible = 1,
        fieldX = 3,
        fieldZ = 3,
        worldX = -12.5,
        worldY = 0,
        worldZ = -12.5,
        hasSurfaceId = 1,
        surfaceId = 40,
      }
    end,
    scriptedMotionState = function()
      return nil
    end,
    getPresentationOffset = function()
      return { x = 0, y = 0, z = 0 }
    end,
  }
  local player = {
    actorId = "player",
    spriteId = 1,
    fieldX = 1,
    fieldZ = 1,
    worldX = -14.5,
    worldY = 0,
    worldZ = -14.5,
    surfaceId = nil,
    facing = "south",
    jumpLift = function()
      return 0
    end,
  }
  local plainMap = {
    mapId = 1,
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function()
        return true
      end,
      getLocal = function()
        return { behavior = FLOOR }
      end,
    },
  }
  reflections:updateField({
    map = plainMap,
    player = player,
    playerVisual = {
      actorId = "player",
      spriteId = 1,
      heldOffset = function()
        return 0, 0
      end,
    },
    playerAvatar = {
      visualState = function()
        return "walking"
      end,
    },
    actors = {
      partnerId = function()
        return nil
      end,
      forEachResidentActor = function(_, visit)
        visit(actor, residentMap)
      end,
    },
  })
  local key = "map:2:object:0"
  Assert.notNil(live(reflections, key), "the actor keeps its reflection on ambiguous terrain")
  Assert.near(
    reflections:placementInto({}, key, 1).y,
    -14 / 16,
    1e-9,
    "an exact tie keeps the actor height before the reflection depth"
  )
end

function T.tests.ordinary_reflections_hide_while_lifted_or_invisible()
  local reflections = FieldReflections.new()
  local behaviorAt = grid({ ["1:1"] = ICE })
  reflections:updateFixed({ object(1, 1) }, behaviorAt)
  Assert.isTrue(live(reflections).visible)
  reflections:updateFixed({ object(1, 1, { lift = 0.25 }) }, behaviorAt)
  Assert.isFalse(live(reflections).visible, "a jumping object hides its reflection")
  reflections:updateFixed({ object(1, 1, { visible = false }) }, behaviorAt)
  Assert.isFalse(live(reflections).visible, "an invisible object hides its reflection")
end

function T.tests.the_follower_reflection_stays_visible_while_lifted_and_sits_lower()
  local reflections = FieldReflections.new()
  local follower = object(1, 1, { key = "partner", follower = true, lift = 0.6 })
  reflections:updateFixed({ follower }, grid({ ["1:1"] = PUDDLE }))
  local status = assert(live(reflections, "partner"))
  Assert.isTrue(status.visible, "the follower reflection only hides while invisible")
  local placement = reflections:placementInto({}, "partner", 1)
  Assert.near(placement.y, 2 - 14 / 16 - 0.6 / 6 - 0x514 / 0x10000, 1e-9, "the follower sits 0x514 lower")
  Assert.near(placement.z, 1.5 - 7 / 16 - 1 / 16, 1e-9, "the follower draws one unit further north")
end

function T.tests.a_large_follower_spawns_from_its_wider_footprint_with_large_kinds()
  local reflections = FieldReflections.new()
  local function large(fieldX, fieldZ, stepping)
    return object(fieldX, fieldZ, { key = "partner", follower = true, large = true, stepping = stepping })
  end
  -- The south-west neighbor is the fifth tile the source probes.
  local behaviorAt = grid({ ["4:6"] = RIVER })
  reflections:updateFixed({ large(5, 5) }, behaviorAt)
  local status = assert(live(reflections, "partner"), "a large follower reflects from its south-west neighbor")
  Assert.equal(status.kind, "water")
  Assert.isTrue(status.large, "large followers use the large reflection kinds")
  Assert.near(reflections:placementInto({}, "partner", 1).y, 2 - 20 / 16 - 0x514 / 0x10000, 1e-9)

  -- East of the object is probed at step end too, unlike an ordinary object.
  reflections:updateFixed({ large(3, 6, true) }, behaviorAt)
  reflections:updateFixed({ large(3, 6) }, behaviorAt)
  Assert.notNil(live(reflections, "partner"), "the east neighbor keeps a large follower's reflection")
  reflections:updateFixed({ large(1, 6, true) }, behaviorAt)
  reflections:updateFixed({ large(1, 6) }, behaviorAt)
  Assert.isNil(live(reflections, "partner"))

  local small = FieldReflections.new()
  small:updateFixed({ object(5, 5, { key = "partner", follower = true }) }, behaviorAt)
  Assert.isNil(live(small, "partner"), "an ordinary follower probes only its own and south tiles")
end

return T
