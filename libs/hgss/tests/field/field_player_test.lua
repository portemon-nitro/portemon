-- FieldPlayer tests freeze eight-tick commits, collision, buffering, and
-- continuous height sampling without depending on LÖVE or imported data.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local FieldPlayer = require("libs.hgss.src.actors.FieldPlayer")
local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")

local T = {}

local EMPTY_MAP_PROPS = {}
---@cast EMPTY_MAP_PROPS MapProps

local ROOT_HALF = math.sqrt(0.5)

local function throwsCode(code, fn)
  local err = Assert.throws(fn)
  Assert.isTrue(Errors.is(err), "expected a structured error, got " .. tostring(err))
  Assert.equal(err.code, code, "expected " .. code .. ", got " .. Errors.format(err))
  return err
end

local function near(actual, expected)
  Assert.isTrue(math.abs(actual - expected) <= 1e-9, string.format("expected %.9f, got %.9f", expected, actual))
end

local function runtimeMap(blocked, plates)
  plates = plates
    or {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 1,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
      {
        id = 1,
        minX = 1,
        minZ = 0,
        maxX = 3,
        maxZ = 32,
        normal = { x = -ROOT_HALF, y = ROOT_HALF, z = 0 },
        distance = -ROOT_HALF,
        slopeClass = "ramp-east",
      },
      {
        id = 2,
        minX = 3,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 2,
        slopeClass = "flat",
      },
    }
  return {
    mapId = 60,
    mapSymbol = "test-map",
    mapSection = "test-section",
    mapSectionNativeId = 7,
    followMode = "ALLOW",
    coordinateOrigin = { x = 0, z = 0 },
    scene = {},
    fieldData = {},
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function(_, x, z)
        return blocked and blocked[x .. ":" .. z] or false
      end,
      getLocal = function()
        return { blocked = false }
      end,
    },
    terrain = TerrainSurface.new({ plates = plates }),
    terrainDependencyHash = "test-terrain",
    mapProps = EMPTY_MAP_PROPS,
    fieldRegion = {},
    cameraType = 0,
    release = function() end,
    updateAnimated = function() end,
  } --[[@as RuntimeFieldMap]]
end

---@param map RuntimeFieldMap
---@param x integer
---@param z integer
---@param surfaceId integer
---@param facing FieldDirection?
---@return FieldPlayer
local function player(map, x, z, surfaceId, facing)
  return FieldPlayer.new({ currentMap = map, fieldX = x, fieldZ = z, surfaceId = surfaceId, facing = facing or "south" })
end

function T.escalator_motion_is_horizontal_and_does_not_change_height()
  local p = player(runtimeMap(), 0, 4, 0)
  local startX, _, startZ = p.worldX, p.worldY, p.worldZ
  Assert.isTrue(p:beginTransitionStep("east"))
  for _ = 1, 16 do
    p:updateFixed()
  end
  near(p.worldX, startX + 1)
  Assert.equal(p.worldY, p:renderPosition(0).y)
  near(p.worldZ, startZ)
  Assert.equal(p.fieldX, 1)
end

function T.ladder_source_presentation_preserves_logical_ownership()
  local cases = {
    { method = "beginTransitionLadderExit", facing = "north", y = 2, z = 0 },
    { method = "beginTransitionLadderExit", facing = "south", y = 0.5, z = -1.5 },
    { method = "beginTransitionLadderDownExit", facing = "south", y = -2, z = 0 },
  }
  for _, case in ipairs(cases) do
    local p = player(runtimeMap(), 0, 4, 0)
    local start = {
      fieldX = p.fieldX,
      fieldZ = p.fieldZ,
      localX = p.localX,
      localZ = p.localZ,
      surfaceId = p.surfaceId,
      worldX = p.worldX,
      worldY = p.worldY,
      worldZ = p.worldZ,
    }
    Assert.isTrue(p[case.method](p, case.facing))
    for _ = 1, 8 do
      p:updateFixed({})
    end
    near(p.worldX, start.worldX)
    near(p.worldY, start.worldY + case.y / 2)
    near(p.worldZ, start.worldZ + case.z / 2)
    Assert.equal(p.fieldX, start.fieldX)
    Assert.equal(p.fieldZ, start.fieldZ)
    Assert.equal(p.localX, start.localX)
    Assert.equal(p.localZ, start.localZ)
    Assert.equal(p.surfaceId, start.surfaceId)

    for _ = 1, 8 do
      p:updateFixed({})
    end
    near(p.worldX, start.worldX)
    near(p.worldY, start.worldY + case.y)
    near(p.worldZ, start.worldZ + case.z)
    Assert.equal(p.motion, "idle")
    Assert.equal(p.fieldX, start.fieldX)
    Assert.equal(p.fieldZ, start.fieldZ)
    Assert.equal(p.localX, start.localX)
    Assert.equal(p.localZ, start.localZ)
    Assert.equal(p.surfaceId, start.surfaceId)
  end
end

function T.held_stair_presentation_moves_into_anchor_without_logical_movement()
  for _, case in ipairs({
    { facing = "west", offset = 1 },
    { facing = "east", offset = -1 },
  }) do
    local p = player(runtimeMap(), 2, 4, 0)
    local anchor = { x = p.worldX, y = p.worldY, z = p.worldZ }
    local start = { x = anchor.x + case.offset, y = anchor.y + 1, z = anchor.z }
    local logical = { p.fieldX, p.fieldZ, p.localX, p.localZ, p.surfaceId }

    Assert.isTrue(p:beginTransitionHeldStair(start, case.facing))
    near(p.worldX, start.x)
    near(p.worldY, start.y)
    near(p.worldZ, start.z)
    Assert.equal(p.motion, "transition")
    Assert.deepEqual({ p.fieldX, p.fieldZ, p.localX, p.localZ, p.surfaceId }, logical)

    for _ = 1, FieldPlayer.WALK_STEP_TICKS / 2 do
      p:updateFixed({})
    end
    Assert.isTrue((case.offset > 0 and p.worldX > anchor.x) or (case.offset < 0 and p.worldX < anchor.x))
    Assert.equal(p.motion, "transition")
    Assert.deepEqual({ p.fieldX, p.fieldZ, p.localX, p.localZ, p.surfaceId }, logical)

    for _ = FieldPlayer.WALK_STEP_TICKS / 2 + 1, FieldPlayer.WALK_STEP_TICKS do
      p:updateFixed({})
    end
    near(p.worldX, anchor.x)
    near(p.worldY, anchor.y)
    near(p.worldZ, anchor.z)
    Assert.equal(p.motion, "idle")
    Assert.deepEqual({ p.fieldX, p.fieldZ, p.localX, p.localZ, p.surfaceId }, logical)
  end
end

local function tick(p, held, pressed)
  p:updateFixed({ heldDirection = held, pressedDirection = pressed })
end

function T.accepted_step_commits_on_exactly_tick_eight()
  local p = player(runtimeMap(), 0, 4, 0, "east")
  for index = 1, 7 do
    tick(p, "east", index == 1 and "east" or nil)
    Assert.equal(p.fieldX, 0)
    Assert.equal(p.motion, "walking")
  end
  tick(p, "east")
  Assert.equal(p.fieldX, 1)
  Assert.equal(p.surfaceId, 1)
  Assert.equal(p.motion, "idle")
  near(p.worldY, 0.5)
end

function T.run_step_commits_on_exactly_tick_four_at_run_speed()
  local p = player(runtimeMap(), 0, 4, 0, "east")
  for index = 1, 3 do
    p:updateFixed({ heldDirection = "east", pressedDirection = index == 1 and "east" or nil }, true)
    Assert.equal(p.fieldX, 0)
    Assert.equal(p.motion, "walking")
  end
  Assert.equal(p:movementTransaction().speed, "run")
  p:updateFixed({ heldDirection = "east" }, true)
  Assert.equal(p.fieldX, 1)
  Assert.equal(p.motion, "idle")
end

-- Rides until the player is idle again and returns the step's speed.
local function rideStep(p, held)
  p:updateFixed({ heldDirection = held, pressedDirection = held })
  local speed = p:movementTransaction().speed
  local ticks = 1
  while p.motion ~= "idle" do
    p:updateFixed({ heldDirection = held })
    ticks = ticks + 1
  end
  return speed, ticks
end

-- The bike accelerates one level per ridden step (retail
-- PlayerAvatar_GetBikeMovement): a 6-tick, a 4-tick, a 3-tick, then 2-tick
-- steps for as long as the rider keeps pedalling.
function T.cycling_accelerates_through_the_retail_bike_steps()
  local p = player(runtimeMap(), 4, 4, 2, "east")
  p:setCycling(true)
  local speeds = {}
  for _ = 1, 5 do
    local speed, ticks = rideStep(p, "east")
    speeds[#speeds + 1] = speed .. ":" .. ticks
  end
  Assert.deepEqual(speeds, { "slightly_fast:6", "run:4", "slightly_faster:3", "faster:2", "faster:2" })
  Assert.equal(p.fieldX, 9)
end

-- Releasing the pad at speed two or more coasts on in the facing direction,
-- one level slower per step, then stops; a slow bike stops at once.
function T.cycling_coasts_after_release_then_stops()
  local p = player(runtimeMap(), 4, 4, 2, "east")
  p:setCycling(true)
  for _ = 1, 4 do
    rideStep(p, "east")
  end
  Assert.equal(p.fieldX, 8)
  Assert.equal(rideStep(p, nil), "slightly_faster", "the top speed coasts at the level below")
  Assert.equal(rideStep(p, nil), "run")
  p:updateFixed({})
  Assert.equal(p.motion, "idle", "a bike below speed two stops")
  Assert.equal(p.fieldX, 10)
end

-- A stopped bike turns in place; a moving bike rides straight into the new
-- direction; a blocked ride stops the bike and drops its speed.
function T.cycling_turns_when_stopped_and_stops_on_a_wall()
  local p = player(runtimeMap({ ["6:3"] = true }), 4, 4, 2, "south")
  p:setCycling(true)
  p:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  Assert.equal(p.motion, "turning", "a stopped bike turns before riding")
  while p.motion ~= "idle" do
    p:updateFixed({ heldDirection = "east" })
  end
  Assert.equal(rideStep(p, "east"), "slightly_fast")
  Assert.equal(rideStep(p, "north"), "run", "a moving bike rides straight into a new direction")
  p:updateFixed({ heldDirection = "east" })
  Assert.equal(p.motion, "idle")
  Assert.equal(p.fieldX, 5)
  for _ = 2, FieldPlayer.WALL_BUMP_TICKS + 1 do
    p:updateFixed({})
  end
  p:updateFixed({ heldDirection = "north", pressedDirection = "north" })
  Assert.equal(p.motion, "turning", "the stopped bike turns again in place")
  while p.motion ~= "idle" do
    p:updateFixed({ heldDirection = "north" })
  end
  Assert.equal(rideStep(p, "north"), "slightly_fast", "the bump dropped the bike to its slowest step")
end

-- Retail PlayerAvatar_BikeRide: a bike bump leaves the avatar moving, so a
-- clear direction rides out of it at once and a blocked one bumps again,
-- neither turning first; a bump that settles with nothing held stops the
-- bike, which then turns.
function T.a_bike_bump_rides_or_bumps_into_a_new_direction_without_turning()
  local map = runtimeMap({ ["5:4"] = true, ["4:5"] = true })
  local p = player(map, 4, 4, 2, "east")
  p:setCycling(true)
  p:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  Assert.equal(p:takeInputMovementStart().kind, "bump")
  p:updateFixed({ heldDirection = "north", pressedDirection = "north" })
  Assert.equal(p.motion, "walking", "a clear direction rides out of the bump")
  Assert.equal(p.facing, "north")

  local blocked = player(map, 4, 4, 2, "east")
  blocked:setCycling(true)
  blocked:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  blocked:takeInputMovementStart()
  for _ = 2, FieldPlayer.WALL_BUMP_TICKS do
    blocked:updateFixed({ heldDirection = "south" })
  end
  blocked:updateFixed({ heldDirection = "south" })
  Assert.equal(blocked.motion, "idle")
  Assert.equal(blocked.facing, "south")
  Assert.equal(blocked:takeInputMovementStart().kind, "bump", "a blocked direction bumps without turning")

  local settled = player(map, 4, 4, 2, "east")
  settled:setCycling(true)
  settled:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  for _ = 2, FieldPlayer.WALL_BUMP_TICKS + 1 do
    settled:updateFixed({})
  end
  settled:updateFixed({ heldDirection = "north", pressedDirection = "north" })
  Assert.equal(settled.motion, "turning", "a settled bump stops the bike")
end

-- While another owner holds player input the bump still plays to its end
-- and keeps the avatar moving; PlayerAvatar_StopAndFace ends it at once and
-- stops the avatar, so the next new direction turns first.
function T.a_held_bump_plays_out_and_stop_and_face_ends_it()
  local map = runtimeMap({ ["1:4"] = true })
  local p = player(map, 0, 4, 0, "east")
  p:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  for _ = 2, FieldPlayer.WALL_BUMP_TICKS do
    p:playOutWallBump()
    Assert.isTrue(p:presentationState().locomotionActive, "a held bump keeps walking in place")
    Assert.isTrue(p:presentationState().ordinaryPoseDelta ~= nil, "a held bump keeps its cadence")
  end
  p:playOutWallBump()
  Assert.isFalse(p:presentationState().locomotionActive, "a held bump ends after sixteen updates")
  p:updateFixed({ heldDirection = "north", pressedDirection = "north" })
  Assert.equal(p.motion, "walking", "a bump finished under a hold still walks without turning")

  local stopped = player(map, 0, 4, 0, "east")
  stopped:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  stopped:stopAndFace()
  Assert.isFalse(stopped:presentationState().locomotionActive, "stopping ends the bump at once")
  stopped:updateFixed({ heldDirection = "north", pressedDirection = "north" })
  Assert.equal(stopped.motion, "turning", "a stopped avatar turns before it walks")

  local bike = player(runtimeMap({ ["5:4"] = true }), 4, 4, 2, "east")
  bike:setCycling(true)
  bike:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  bike:stopAndFace()
  bike:updateFixed({ heldDirection = "north", pressedDirection = "north" })
  Assert.equal(bike.motion, "turning", "a stopped bike turns before it rides")
end

-- ForcedMovement_CyclingRoadSlope: only a locked rider idle on the bridge
-- deck rolls south at the top speed; held input rides normally, and a wall
-- ahead faces the rider south and stops the bike.
function T.a_locked_idle_rider_rolls_down_the_bridge_deck()
  local map = runtimeMap({ ["4:9"] = true })
  map.collision.getLocal = function(_, _, z)
    return { blocked = false, behavior = z <= 8 and 113 or 0 }
  end
  local p = player(map, 4, 4, 2, "east")
  p:setCycling(true)
  p:updateFixed({})
  Assert.equal(p.motion, "idle", "an unlocked rider never rolls")
  p:setBikeLocked(true)
  Assert.isTrue(p:isBikeLocked())
  Assert.deepEqual({ rideStep(p, nil) }, { "faster", 2 }, "the deck rolls the rider south at the top step")
  Assert.equal(p.facing, "south")
  Assert.equal(p.fieldZ, 5)
  Assert.equal(rideStep(p, "east"), "faster", "held input rides on at the rolled speed")
  Assert.equal(p.fieldX, 5)
  p:setScriptPosition({ fieldX = 4, fieldZ = 8 })
  p:updateFixed({})
  Assert.equal(p.motion, "idle", "the wall ahead stops the roll")
  Assert.equal(p.facing, "south")
  p:setScriptPosition({ fieldX = 4, fieldZ = 12 })
  p:updateFixed({})
  Assert.equal(p.motion, "idle", "off the deck the lock never rolls")
end

-- MapObject_UpdateOnBridgeFlag: stepping on a bridge-start tile sets the
-- avatar's on-bridge flag, bridge tiles hold it, and the first
-- non-bridge tile clears it; a transport arrival restarts the flag.
function T.the_on_bridge_flag_follows_the_bridge_tiles_the_player_commits()
  local rows = { [6] = 0, [5] = 112, [4] = 113, [3] = 0 }
  local map = runtimeMap()
  map.collision.getLocal = function(_, _, z)
    return { blocked = false, behavior = rows[z] or 0 }
  end
  local p = player(map, 4, 6, 2, "north")
  Assert.isFalse(p.onBridge, "ordinary ground carries no flag")
  local function walkNorthTo(z)
    p:updateFixed({ heldDirection = "north", pressedDirection = "north" })
    for _ = 1, 24 do
      if p.fieldZ == z then
        return
      end
      p:updateFixed({ heldDirection = "north" })
    end
    Assert.equal(p.fieldZ, z, "the walk north commits")
  end
  walkNorthTo(5)
  Assert.isTrue(p.onBridge, "the bridge-start tile sets the flag")
  walkNorthTo(4)
  Assert.isTrue(p.onBridge, "the bridge deck holds the flag")
  walkNorthTo(3)
  Assert.isFalse(p.onBridge, "leaving the bridge clears the flag")
  p:setScriptPosition({ fieldX = 4, fieldZ = 5 })
  Assert.isTrue(p.onBridge, "a scripted arrival on the start tile sets it again")
  p:beginTransport()
  p:commitTransport(4, 6)
  Assert.isFalse(p.onBridge, "a transport arrival restarts the flag from its tile")
end

-- Every step started on the Bicycle is tallied once for the steps-biked
-- stat (PlayerAvatar_CountStep), and walking steps never are.
function T.biked_steps_are_tallied_once_per_ridden_step()
  local p = player(runtimeMap(), 4, 4, 2, "east")
  p:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  while p.motion ~= "idle" do
    p:updateFixed({})
  end
  Assert.equal(p:takeBikedSteps(), 0, "a walked step is not biked")
  p:setCycling(true)
  rideStep(p, "east")
  rideStep(p, "east")
  Assert.equal(p:takeBikedSteps(), 2, "each ridden step is tallied")
  Assert.equal(p:takeBikedSteps(), 0, "the tally drains once")
end

-- Ridden steps pedal the walk pose at the retail cadence of their speed
-- instead of publishing an ordinary walk or run speed.
function T.cycling_steps_publish_their_pose_cadence()
  local p = player(runtimeMap(), 4, 4, 2, "east")
  p:setCycling(true)
  p:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  local state = p:presentationState()
  Assert.isNil(state.ordinaryStepSpeed)
  Assert.equal(state.ordinaryPoseDelta, 1)
end

function T.run_is_ignored_while_turning_and_never_changes_a_blocked_step()
  local p = player(runtimeMap(), 0, 4, 0, "south")
  p:updateFixed({ heldDirection = "east", pressedDirection = "east" }, true)
  Assert.equal(p.motion, "turning", "a facing change turns in place before any run step")
  Assert.isNil(p:movementTransaction())
end

function T.held_perpendicular_direction_turns_then_walks_at_retail_cadence()
  local p = player(runtimeMap(), 0, 4, 0, "south")
  local start = {
    fieldX = p.fieldX,
    fieldZ = p.fieldZ,
    localX = p.localX,
    localZ = p.localZ,
    surfaceId = p.surfaceId,
    worldX = p.worldX,
    worldY = p.worldY,
    worldZ = p.worldZ,
  }

  local movementRevision = p:movementRevision()
  local firstResult = p:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  Assert.equal(p.facing, "east")
  Assert.equal(p.motion, "turning")
  Assert.equal(p.progressTicks, 0)
  Assert.equal(p.durationTicks, 3)
  Assert.isFalse(firstResult)
  Assert.equal(p.fieldX, start.fieldX)
  Assert.equal(p.fieldZ, start.fieldZ)
  Assert.equal(p.localX, start.localX)
  Assert.equal(p.localZ, start.localZ)
  Assert.equal(p.surfaceId, start.surfaceId)
  near(p.worldX, start.worldX)
  near(p.worldY, start.worldY)
  near(p.worldZ, start.worldZ)

  Assert.equal(p:movementRevision(), movementRevision)
  for waitTick = 1, 3 do
    local waitResult = p:updateFixed({ heldDirection = "east" })
    Assert.isFalse(waitResult)
    Assert.equal(p.facing, "east")
    Assert.equal(p.fieldX, start.fieldX)
    Assert.equal(p.fieldZ, start.fieldZ)
    Assert.equal(p.motion, waitTick == 3 and "idle" or "turning")
    Assert.equal(p:movementRevision(), movementRevision)
    near(p.worldX, start.worldX)
    near(p.worldY, start.worldY)
    near(p.worldZ, start.worldZ)
  end

  local walkResult = p:updateFixed({ heldDirection = "east" })
  Assert.isFalse(walkResult)
  Assert.equal(p.facing, "east")
  Assert.equal(p.motion, "walking")
  Assert.equal(p.fieldX, start.fieldX)
  Assert.equal(p.fieldZ, start.fieldZ)
  Assert.equal(p:movementRevision(), movementRevision)
  Assert.notNil(p:movementTransaction())
end

function T.quick_turn_tap_never_steps()
  local p = player(runtimeMap(), 0, 4, 0, "south")
  local movementRevision = p:movementRevision()

  p:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  local firstWaitResult = p:updateFixed({})
  Assert.isFalse(firstWaitResult)
  Assert.equal(p.motion, "turning")
  Assert.equal(p.facing, "east")
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.fieldZ, 4)

  for _ = 1, 2 do
    p:updateFixed({})
  end
  local result = p:updateFixed({})

  Assert.isFalse(result)
  Assert.equal(p.facing, "east")
  Assert.equal(p.motion, "idle")
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.fieldZ, 4)
  Assert.equal(p:movementRevision(), movementRevision)
  Assert.isNil(p:movementTransaction())
end

function T.different_facing_input_does_not_resolve_an_illegal_destination()
  local resolutionCalls = 0
  local map = runtimeMap({ ["0:3"] = true })
  map.collision.isBlockedLocal = function()
    resolutionCalls = resolutionCalls + 1
    return true
  end
  local p = player(map, 0, 4, 0, "south")

  Assert.isFalse(p:updateFixed({ heldDirection = "north", pressedDirection = "north" }))
  for _ = 1, 3 do
    Assert.isFalse(p:updateFixed({}))
  end
  Assert.equal(p.facing, "north")
  Assert.equal(p.motion, "idle")
  Assert.equal(p.fieldZ, 4)
  Assert.equal(resolutionCalls, 0)

  Assert.isFalse(p:updateFixed({ heldDirection = "north", pressedDirection = "north" }))
  Assert.equal(resolutionCalls, 1)
  Assert.equal(p.fieldZ, 4)
end

function T.disconnected_height_jump_is_rejected()
  local map = runtimeMap()
  map.terrain.plates[2].distance = 5 * ROOT_HALF
  local p = player(map, 0, 4, 0, "east")
  tick(p, "east", "east")
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.motion, "idle")
end

function T.walking_samples_monotonic_slope_height()
  local p = player(runtimeMap(), 0, 4, 0, "east")
  local heights = {}
  for index = 1, 16 do
    tick(p, "east", index == 1 and "east" or nil)
    heights[#heights + 1] = p.worldY
  end
  for index = 2, #heights do
    Assert.isTrue(heights[index] >= heights[index - 1], "height decreased on ascent")
  end
  Assert.equal(p.fieldX, 2)
  Assert.equal(p.surfaceId, 1)
  near(p.worldY, 1.5)
end

function T.latest_pressed_direction_buffers_during_a_step()
  local p = player(runtimeMap(), 0, 4, 0, "east")
  tick(p, "east", "east")
  for _ = 2, 4 do
    tick(p, "east")
  end
  tick(p, "south", "south")
  for _ = 6, 8 do
    tick(p, "south")
  end
  Assert.equal(p.fieldX, 1)
  Assert.equal(p.fieldZ, 4)
  tick(p, "south")
  Assert.equal(p.motion, "walking")
  for _ = 2, 8 do
    tick(p, "south")
  end
  Assert.equal(p.fieldZ, 5)
end

function T.released_direction_during_a_step_is_not_remembered_by_the_player()
  local p = player(runtimeMap(), 0, 4, 0, "east")
  tick(p, "east", "east")
  tick(p, nil, "north")
  for _ = 3, 8 do
    tick(p)
  end

  Assert.equal(p.motion, "idle")
  Assert.equal(p.facing, "east")
  tick(p)
  Assert.equal(p.motion, "idle")
  Assert.equal(p.facing, "east")
end

function T.render_position_interpolates_previous_and_current_fixed_points()
  local p = player(runtimeMap(), 0, 4, 0)
  tick(p, "east", "east")
  local point = p:renderPosition(0.5)
  Assert.equal(point.x, p.previousWorldX + (p.worldX - p.previousWorldX) * 0.5)
  Assert.equal(point.y, p.previousWorldY + (p.worldY - p.previousWorldY) * 0.5)
end

-- Occupancy is an injected predicate so FieldPlayer never imports the actor
-- manager; it only needs truthy/nil answers per destination cell.
---@param map RuntimeFieldMap
---@param x integer
---@param z integer
---@param surfaceId integer
---@param occupantCells table<string, string>
---@return FieldPlayer
local function occupyingPlayer(map, x, z, surfaceId, occupantCells)
  local p = FieldPlayer.new({
    currentMap = map,
    fieldX = x,
    fieldZ = z,
    surfaceId = surfaceId,
    facing = "east",
    occupancy = function(candidate)
      local key = candidate.fieldX .. ":" .. candidate.fieldZ .. ":" .. candidate.surfaceId
      return occupantCells[key] or nil
    end,
  })
  return p
end

function T.actor_on_the_resolved_destination_surface_blocks_the_step()
  local p = occupyingPlayer(runtimeMap(), 0, 4, 0, { ["1:4:1"] = "map:61:object:0" })
  tick(p, "east", "east")
  Assert.equal(p.facing, "east")
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.motion, "idle")
end

function T.actor_on_a_different_surface_does_not_block_the_same_cell()
  -- The east step resolves onto surface 1; an occupant on surface 0 at the
  -- same cell must not block it.
  local p = occupyingPlayer(runtimeMap(), 0, 4, 0, { ["1:4:0"] = "map:61:object:0" })
  tick(p, "east", "east")
  Assert.equal(p.motion, "walking")
  for _ = 2, 8 do
    tick(p, "east")
  end
  Assert.equal(p.fieldX, 1)
  Assert.equal(p.surfaceId, 1)
end

function T.terrain_rejection_takes_precedence_over_occupancy()
  -- A disconnected height jump fails surface resolution before occupancy is
  -- ever consulted.
  local map = runtimeMap()
  map.terrain.plates[2].distance = 5 * ROOT_HALF
  local p = occupyingPlayer(map, 0, 4, 0, { ["1:4:1"] = "map:61:object:0" })
  tick(p, "east", "east")
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.motion, "idle")
end

-- Flat plate at the given height over the given x range; the fixture map
-- covers z 0..32 and keeps collision over 0..31.
local function flatPlate(id, minX, maxX, distance)
  return {
    id = id,
    minX = minX,
    minZ = 0,
    maxX = maxX,
    maxZ = 32,
    normal = { x = 0, y = 1, z = 0 },
    distance = distance,
    slopeClass = "flat",
  }
end

-- Retail leaves some walkable tiles without any terrain plate (stair gaps
-- such as the Whirl Islands Lugia approach, where permission-free tiles
-- have no BDHC floor): an ordinary step onto a resident tile with no
-- walkable surface keeps the player's height and carries no surface,
-- exactly like the scripted path, instead of faulting.
function T.step_onto_a_tile_without_a_plate_keeps_height()
  local map = runtimeMap(nil, {
    flatPlate(0, 0, 1, 1),
    flatPlate(1, 3, 32, 5),
  })
  local p = player(map, 0, 4, 0, "east")
  local startY = p.worldY
  tick(p, "east", "east")
  Assert.equal(p.motion, "walking")
  for _ = 2, 8 do
    tick(p, "east")
  end
  Assert.equal(p.fieldX, 1)
  Assert.equal(p.fieldZ, 4)
  Assert.equal(p.motion, "idle")
  Assert.isNil(p.surfaceId, "no plate means no surface")
  Assert.equal(p.worldY, startY, "the player keeps its height")
end

-- A scripted walk onto a tile without a plate keeps the player's height and
-- carries no surface, as retail does where its height lookup finds no plate;
-- a later scripted walk back onto covered terrain resolves a surface again.
function T.scripted_walk_over_an_uncovered_tile_keeps_height_without_a_surface()
  local map = runtimeMap(nil, {
    flatPlate(0, 0, 1, 3),
    flatPlate(1, 2, 32, 3),
  })
  local p = player(map, 0, 4, 0)
  local startY = p.worldY
  local function scriptedWalk()
    p:beginScriptedAction({ action = "walk", direction = "east", speed = "normal" })
    for progress = 1, FieldPlayer.WALK_STEP_TICKS do
      p:advanceScriptedAction(progress, FieldPlayer.WALK_STEP_TICKS)
    end
    p:commitScriptedAction()
  end
  scriptedWalk()
  Assert.equal(p.fieldX, 1)
  Assert.isNil(p.surfaceId, "no plate means no surface")
  Assert.equal(p.worldY, startY, "the player keeps its height")
  scriptedWalk()
  Assert.equal(p.fieldX, 2)
  Assert.equal(p.surfaceId, 1, "covered terrain resolves a surface again")
end

-- A scripted action belongs to the script movement task that began it: the
-- ordinary field update must not advance the same action a second time, and
-- it must not erase the action's calibrated pose cadence. Advancing scripted
-- motion through the field update used to double the step rate, end the tile
-- early, and leave the movement task faulting on a motion it no longer owned.
function T.scripted_motion_is_advanced_by_its_script_owner_not_the_field_update()
  for _, case in ipairs({
    { speed = "normal", poseDelta = 1 },
    { speed = "fast", poseDelta = 2 },
  }) do
    local duration = assert(MovementCalibration.SPEED_TICKS[case.speed], "the walk speed must be calibrated")
    local p = player(runtimeMap(), 0, 4, 0, "east")
    p:beginScriptedAction({ action = "walk", direction = "east", speed = case.speed })
    for progress = 1, duration do
      p:advanceScriptedAction(progress, duration)
      Assert.equal(
        p:presentationState().scriptedPoseDelta,
        case.poseDelta,
        "the " .. case.speed .. " walk advances its own pose frames per scripted tick"
      )
      p:updateFixed({})
      Assert.equal(p.motion, "walking", "the field update never completes a scripted step")
      Assert.equal(p.fieldX, 0, "the scripted tile commits only through its owner")
    end
    Assert.equal(
      p:presentationState().scriptedPoseDelta,
      case.poseDelta,
      "the field update preserves the scripted cadence for the presentation clock"
    )
    p:commitScriptedAction()
    Assert.equal(p.fieldX, 1, "the scripted owner commits the tile")
    Assert.equal(p.motion, "idle")
  end
end

-- The script movement owner cancels its own scripted action; cancelling when
-- no scripted action exists must not touch an ordinary field step. The old
-- unconditional reset froze the physical interpolation mid-tile while the
-- logical tile stayed behind, so the next step started from a corrupted
-- world point.
function T.cancelling_an_absent_scripted_motion_keeps_an_ordinary_step()
  local p = player(runtimeMap(), 0, 4, 0, "east")
  tick(p, "east", "east")
  tick(p, "east")
  tick(p, "east")
  p:cancelScriptedMovement()
  Assert.equal(p.motion, "walking", "a script cancel must not stop an ordinary step")
  Assert.equal(p.fieldX, 0, "the ordinary step has committed nothing yet")
  for _ = 1, 5 do
    tick(p, "east")
  end
  Assert.equal(p.fieldX, 1, "the ordinary step still commits its destination tile")
  Assert.equal(p.motion, "idle")
end

function T.ambiguous_terrain_failure_is_not_a_blocked_step()
  -- Two equally-near surfaces cover the destination: ambiguous terrain must
  -- propagate instead of being swallowed as an ordinary collision.
  local map = runtimeMap(nil, {
    flatPlate(0, 0, 1, 0),
    flatPlate(1, 1, 32, 0),
    flatPlate(2, 1, 32, 0),
  })
  local p = player(map, 0, 4, 0)
  throwsCode("TERRAIN_SURFACE_AMBIGUOUS", function()
    p:tryStep("east")
  end)
end

function T.current_disconnected_terrain_failure_is_not_a_blocked_step()
  -- The player's own height lies off its claimed surface's plane and that
  -- surface does not cover the player's position: a coincident seam is not
  -- possible, so the inconsistent current terrain state must propagate.
  local map = runtimeMap(nil, {
    flatPlate(0, 2, 32, 0),
    flatPlate(1, 0, 32, 0),
  })
  local p = FieldPlayer.new({
    currentMap = map,
    fieldX = 0,
    fieldZ = 4,
    surfaceId = 0,
    facing = "south",
    initialWorldY = 1,
  })
  local err = throwsCode("TERRAIN_SURFACE_DISCONNECTED", function()
    p:tryStep("east")
  end)
  Assert.equal(err.context.kind, "current-inconsistent")
end

function T.out_of_coverage_step_remains_blocked()
  -- Stepping past the coverage edge is the intended edge-of-map contract: a
  -- blocked move, not an error.
  local p = player(runtimeMap(), 31, 4, 2, "east")
  tick(p, "east", "east")
  Assert.equal(p.fieldX, 31)
  Assert.equal(p.motion, "idle")
end

function T.occupancy_blocks_only_the_cell_it_names()
  local p = occupyingPlayer(runtimeMap(), 0, 4, 0, { ["3:4:2"] = "map:61:object:0" })
  tick(p, "east", "east")
  Assert.equal(p.motion, "walking")
  for _ = 2, 16 do
    tick(p, "east")
  end
  Assert.equal(p.fieldX, 2)
end

function T.scripted_step_walks_into_a_blocked_permission_cell()
  local p = player(runtimeMap({ ["0:3"] = true }), 0, 4, 0)
  Assert.isTrue(p:scriptedStep("north"))
  Assert.equal(p.facing, "north")
  Assert.equal(p.motion, "walking")
  for _ = 1, 7 do
    tick(p)
    Assert.equal(p.motion, "walking")
  end
  tick(p)
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.fieldZ, 3)
  Assert.equal(p.motion, "idle")
end

function T.scripted_step_ignores_dynamic_occupancy()
  local p = occupyingPlayer(runtimeMap(), 0, 4, 0, { ["1:4:1"] = "map:61:object:0" })
  Assert.isTrue(p:scriptedStep("east"))
  for _ = 1, 8 do
    tick(p)
  end
  Assert.equal(p.fieldX, 1)
  Assert.equal(p.surfaceId, 1)
end

function T.scripted_step_fails_without_a_destination_surface()
  local p = player(runtimeMap(), 0, 4, 0)
  Assert.isFalse(p:scriptedStep("west"))
  Assert.equal(p.motion, "idle")
  Assert.equal(p.fieldX, 0)
end

function T.scripted_step_rejects_an_elevation_jump()
  local map = runtimeMap()
  map.terrain.plates[2].distance = 5 * ROOT_HALF
  local p = player(map, 0, 4, 0)
  Assert.isFalse(p:scriptedStep("east"))
  Assert.equal(p.motion, "idle")
end

function T.scripted_step_requires_an_idle_player()
  local p = player(runtimeMap(), 0, 4, 0)
  tick(p, "east", "east")
  local ok, err = pcall(function()
    p:scriptedStep("east")
  end)
  Assert.isFalse(ok, "a scripted step cannot begin mid-walk")
  Assert.notNil(err)
end

-- These fixtures use the normalized HGSS behavior bytes that the production
-- collision contract already carries. They deliberately keep permission open:
-- traversal semantics must classify the behavior before ordinary stepping.
local NAVIGATION_BEHAVIORS = {
  riverWater = 16,
  whirlpool = 17,
  waterfall = 19,
  seaWater = 21,
  jumpEast = 56,
  jumpNorth = 57,
  jumpWest = 58,
  jumpSouth = 59,
  rockClimbEastWest = 75,
  rockClimbNorthSouth = 76,
}

local function behaviorMap(behavior, plates)
  local map = runtimeMap(nil, plates)
  map.collision.getLocal = function(_, x, z)
    if x == 1 and z == 4 then
      return { blocked = false, behavior = behavior }
    end
    return { blocked = false, behavior = 0 }
  end
  return map
end

function T.wrong_direction_and_invalid_ledge_landings_do_not_displace()
  local wrongDirectionMap = behaviorMap(NAVIGATION_BEHAVIORS.jumpEast)
  wrongDirectionMap.collision.getLocal = function(_, x, z)
    return { blocked = false, behavior = x == 0 and z == 3 and NAVIGATION_BEHAVIORS.jumpEast or 0 }
  end
  local wrongDirection = player(wrongDirectionMap, 0, 4, 0, "north")
  tick(wrongDirection, "north", "north")
  Assert.equal(wrongDirection.fieldX, 0)
  Assert.equal(wrongDirection.fieldZ, 4)
  Assert.equal(wrongDirection.motion, "idle")

  local blockedLandingMap = behaviorMap(NAVIGATION_BEHAVIORS.jumpEast)
  blockedLandingMap.collision.isBlockedLocal = function(_, x, z)
    return x == 2 and z == 4
  end
  local blockedLanding = player(blockedLandingMap, 0, 4, 0, "east")
  tick(blockedLanding, "east", "east")
  Assert.equal(blockedLanding.fieldX, 0)
  Assert.equal(blockedLanding.fieldZ, 4)
  Assert.equal(blockedLanding.motion, "idle")

  local occupiedLanding = player(behaviorMap(NAVIGATION_BEHAVIORS.jumpEast), 0, 4, 0, "east")
  occupiedLanding.occupancy = function(candidate)
    return candidate.fieldX == 2 and candidate.fieldZ == 4 and "map:61:object:0" or nil
  end
  tick(occupiedLanding, "east", "east")
  Assert.equal(occupiedLanding.fieldX, 0)
  Assert.equal(occupiedLanding.fieldZ, 4)
  Assert.equal(occupiedLanding.motion, "idle")

  local outOfCoverageMap = runtimeMap()
  outOfCoverageMap.collision.getLocal = function(_, x, z)
    return { blocked = false, behavior = x == 31 and z == 4 and NAVIGATION_BEHAVIORS.jumpEast or 0 }
  end
  local outOfCoverage = player(outOfCoverageMap, 30, 4, 2, "east")
  tick(outOfCoverage, "east", "east")
  Assert.equal(outOfCoverage.fieldX, 30)
  Assert.equal(outOfCoverage.fieldZ, 4)
  Assert.equal(outOfCoverage.motion, "idle")

  local uncoveredLanding = behaviorMap(NAVIGATION_BEHAVIORS.jumpEast, { flatPlate(0, 0, 2, 1), flatPlate(1, 3, 32, 5) })
  local uncoveredJumper = player(uncoveredLanding, 0, 4, 0, "east")
  local startY = uncoveredJumper.worldY
  Assert.isTrue(uncoveredJumper:tryStep("east"))
  Assert.equal(uncoveredJumper.motion, "jumping")
  for _ = 1, FieldPlayer.LEDGE_JUMP_TICKS do
    uncoveredJumper:updateFixed({})
  end
  Assert.equal(uncoveredJumper.fieldX, 2)
  Assert.equal(uncoveredJumper.fieldZ, 4)
  Assert.equal(uncoveredJumper.motion, "idle")
  Assert.isNil(uncoveredJumper.surfaceId, "no plate means no surface")
  Assert.equal(uncoveredJumper.worldY, startY, "the player keeps its height")
end

function T.field_move_behaviors_do_not_start_ordinary_walking()
  for _, behavior in pairs({
    NAVIGATION_BEHAVIORS.riverWater,
    NAVIGATION_BEHAVIORS.seaWater,
    NAVIGATION_BEHAVIORS.waterfall,
    NAVIGATION_BEHAVIORS.whirlpool,
    NAVIGATION_BEHAVIORS.rockClimbEastWest,
    NAVIGATION_BEHAVIORS.rockClimbNorthSouth,
  }) do
    local p = player(behaviorMap(behavior), 0, 4, 0, "east")
    tick(p, "east", "east")
    Assert.equal(p.fieldX, 0)
    Assert.equal(p.fieldZ, 4)
    Assert.equal(p.motion, "idle")
    Assert.equal(p.facing, "east")
  end
end

function T.direction_matching_ledge_commits_a_two_tile_sixteen_tick_jump()
  local p = player(behaviorMap(NAVIGATION_BEHAVIORS.jumpEast), 0, 4, 0, "east")
  local startX, startZ = p.fieldX, p.fieldZ
  local startWorldX, startWorldY = p.worldX, p.worldY

  tick(p, "east", "east")
  Assert.equal(p.motion, "jumping")
  for _ = 1, 14 do
    tick(p, "east")
    Assert.equal(p.fieldX, startX)
    Assert.equal(p.fieldZ, startZ)
    Assert.equal(p.motion, "jumping")
    Assert.isTrue(p.worldX > startWorldX and p.worldX < startWorldX + 2)
    Assert.isTrue(p.worldY > startWorldY)
  end

  local committed = p:updateFixed({ heldDirection = "east" })
  Assert.isTrue(committed)
  Assert.equal(p.fieldX, startX + 2)
  Assert.equal(p.fieldZ, startZ)
  Assert.equal(p.motion, "idle")
end

function T.normal_steps_preserve_source_surface_identity_for_effects()
  local map = runtimeMap()
  map.terrain:plate(0).cellKey = "0:0"
  map.terrain:plate(0).sourceSurfaceId = 0
  map.terrain:plate(1).cellKey = "0:0"
  map.terrain:plate(1).sourceSurfaceId = 1
  local p = player(map, 0, 4, 0, "east")

  Assert.isTrue(p:tryStep("east"))
  for _ = 1, FieldPlayer.WALK_STEP_TICKS do
    p:updateFixed({})
  end

  Assert.equal(p.fieldX, 1)
  Assert.equal(p.committedSourceCellKey, "0:0")
  Assert.equal(p.committedSourceSurfaceId, 1)
end

function T.direction_tap_during_a_turn_is_not_remembered_by_the_player()
  local p = player(runtimeMap(), 0, 4, 0, "south")
  tick(p, "north", "north")
  Assert.equal(p.motion, "turning")
  tick(p, nil, "west")
  Assert.equal(p.motion, "turning")
  Assert.equal(p.facing, "north")
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.fieldZ, 4)

  tick(p)
  Assert.equal(p.motion, "idle")

  tick(p)
  Assert.equal(p.motion, "idle")
  Assert.equal(p.facing, "north")
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.fieldZ, 4)
end

function T.physical_probe_occupancy_preserves_stable_source_identity()
  local queriedCandidate
  local map = runtimeMap()
  map.terrain.plates[1].cellKey = "0:0"
  map.terrain.plates[1].sourceSurfaceId = 0
  local coverage = {
    index = {},
    matrixMemberId = 1,
    loadCell = function() end,
    presentationLoader = nil,
    cells = {},
    anchorX = 0,
    anchorZ = 0,
    origin = { x = 0, y = 0, z = 0 },
    region = {},
    terrainDependencyHash = "test-coverage",
    released = false,
  }
  ---@cast coverage FieldCoverage
  map.coverage = coverage
  function coverage:containsGlobal()
    return false
  end
  map.probePhysicalCell = function()
    return {
      cellKey = "1:0",
      sourceSurfaceId = 0,
      worldY = 0,
      collision = { blocked = false },
    }
  end
  map.fieldRegion = {
    sourceSurface = function(_, cellKey, sourceSurfaceId)
      if cellKey == "1:0" and sourceSurfaceId == 0 then
        return 7
      end
      return nil
    end,
  }
  local p = FieldPlayer.new({
    currentMap = map,
    fieldX = 31,
    fieldZ = 4,
    surfaceId = 0,
    facing = "east",
    occupancy = function(candidate)
      queriedCandidate = candidate
      return candidate.cellKey == "1:0" and candidate.sourceSurfaceId == 0 and "solid-destination" or nil
    end,
  })

  Assert.isFalse(p:tryStep("east"))
  Assert.equal(queriedCandidate.fieldX, 32)
  Assert.equal(queriedCandidate.fieldZ, 4)
  Assert.isNil(queriedCandidate.surfaceId)
  Assert.equal(queriedCandidate.cellKey, "1:0")
  Assert.equal(queriedCandidate.sourceSurfaceId, 0)
end

function T.render_position_into_matches_the_snapshot_and_overwrites_caller_storage()
  local p = player(runtimeMap(), 0, 4, 0)
  tick(p, "east", "east")
  local snapshot = p:renderPosition(0.5)
  local out = { x = "stale", y = "stale", z = "stale" }
  local returned = p:renderPositionInto(out, 0.5)
  Assert.equal(returned, out, "renderPositionInto must return the caller-owned table")
  Assert.equal(out.x, snapshot.x)
  Assert.equal(out.y, snapshot.y)
  Assert.equal(out.z, snapshot.z)

  -- Advancing the player and reusing the same output table must overwrite it
  -- with the new interpolation without disturbing the earlier snapshot.
  local snapshotX, snapshotY, snapshotZ = snapshot.x, snapshot.y, snapshot.z
  for _ = 2, 8 do
    tick(p, "east")
  end
  p:renderPositionInto(out, 0.25)
  Assert.isTrue(out.x ~= snapshotX or out.y ~= snapshotY or out.z ~= snapshotZ, "live output must be overwritten")
  Assert.equal(snapshot.x, snapshotX, "an already-returned snapshot must not mutate on later reuse of live storage")
  Assert.equal(snapshot.y, snapshotY, "an already-returned snapshot must not mutate on later reuse of live storage")
  Assert.equal(snapshot.z, snapshotZ, "an already-returned snapshot must not mutate on later reuse of live storage")
end

-- presentationStateInto must overwrite every field presentationState()
-- returns, including clearing an optional field a prior tick left populated
-- on the caller's reused table (the stale-field regression the reuse
-- contract must not introduce).
function T.presentation_state_into_matches_the_snapshot_and_clears_stale_optional_fields()
  local p = player(runtimeMap(), 0, 4, 0, "east")
  local out = {
    locomotionActive = true,
    gesturePose = "stale",
    gestureTick = 7,
    gestureOffsetY = 99,
    ordinaryStepSpeed = "run",
  }
  local snapshot = p:presentationState()
  local returned = p:presentationStateInto(out)
  Assert.equal(returned, out, "presentationStateInto must return the caller-owned table")
  Assert.equal(out.locomotionActive, snapshot.locomotionActive)
  Assert.isNil(out.gesturePose, "a stale gesture pose from a prior tick must not survive reuse")
  Assert.isNil(out.gestureTick, "a stale gesture tick from a prior tick must not survive reuse")
  Assert.equal(out.gestureOffsetY, snapshot.gestureOffsetY)
  Assert.isNil(out.ordinaryStepSpeed, "a stale ordinary speed from a prior step must not survive reuse")

  tick(p, "east", "east")
  local walkingSnapshot = p:presentationState()
  p:presentationStateInto(out)
  Assert.equal(out.locomotionActive, walkingSnapshot.locomotionActive)
  Assert.equal(out.ordinaryStepSpeed, "normal", "active ordinary walking exposes its committed speed")
end

-- collisionCandidatesInto must overwrite the caller-owned array/records in
-- place: candidate identities are distinct within one call, values match the
-- allocating snapshot, and a shrinking candidate count clears the surplus
-- index instead of leaving a stale record visible.
function T.collision_candidates_into_matches_the_snapshot_and_shrinks_surplus_slots()
  local p = player(runtimeMap(), 0, 4, 0, "east")
  tick(p, "east", "east")
  local snapshot = p:collisionCandidates()
  Assert.equal(#snapshot, 2, "a mid-step player must report both current and destination candidates")

  local out = {}
  local returned = p:collisionCandidatesInto(out)
  Assert.equal(returned, out, "collisionCandidatesInto must return the caller-owned array")
  Assert.equal(#out, 2)
  Assert.isFalse(out[1] == out[2], "two candidates in one call must not alias the same record")
  Assert.deepEqual(out[1], snapshot[1])
  Assert.deepEqual(out[2], snapshot[2])

  local firstSlot = out[1]
  for _ = 2, 8 do
    tick(p, "east")
  end
  Assert.equal(p.motion, "idle")
  local idleSnapshot = p:collisionCandidates()
  Assert.equal(#idleSnapshot, 1)
  p:collisionCandidatesInto(out)
  Assert.equal(#out, 1, "an idle player must shrink the candidate array, not leave a stale second entry")
  Assert.equal(out[1], firstSlot, "the surviving candidate slot identity is reused across calls")
  Assert.deepEqual(out[1], idleSnapshot[1])
end

-- Allocating snapshot methods must remain independent: two calls return
-- distinct tables, and later player mutation never retroactively changes an
-- already-returned snapshot.
function T.allocating_snapshot_methods_remain_independent_across_calls()
  local p = player(runtimeMap(), 0, 4, 0)
  local firstRender = p:renderPosition(1)
  local firstPresentation = p:presentationState()
  local firstCandidates = p:collisionCandidates()
  tick(p, "east", "east")
  local secondRender = p:renderPosition(1)
  local secondPresentation = p:presentationState()
  local secondCandidates = p:collisionCandidates()
  Assert.isFalse(firstRender == secondRender, "renderPosition must allocate a fresh table per call")
  Assert.isFalse(firstPresentation == secondPresentation, "presentationState must allocate a fresh table per call")
  Assert.isFalse(firstCandidates == secondCandidates, "collisionCandidates must allocate a fresh array per call")
  Assert.equal(firstRender.x, p.previousWorldX, "an earlier snapshot must not be mutated by later ticks")
end

-- Occupancy is an injected predicate so FieldPlayer never imports the actor
-- manager; it only needs truthy/nil answers per destination cell.
---@param map RuntimeFieldMap
---@param x integer
---@param z integer
---@param surfaceId integer
---@param occupantCells table<string, string>
---@return FieldPlayer
local function occupyingPlayer2(map, x, z, surfaceId, occupantCells)
  local p = FieldPlayer.new({
    currentMap = map,
    fieldX = x,
    fieldZ = z,
    surfaceId = surfaceId,
    facing = "east",
    occupancy = function(candidate)
      local key = candidate.fieldX .. ":" .. candidate.fieldZ .. ":" .. candidate.surfaceId
      return occupantCells[key] or nil
    end,
  })
  return p
end

function T.actor_on_the_resolved_destination_surface_blocks_the_step()
  local p = occupyingPlayer2(runtimeMap(), 0, 4, 0, { ["1:4:1"] = "map:61:object:0" })
  tick(p, "east", "east")
  Assert.equal(p.facing, "east")
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.motion, "idle")
end

function T.actor_on_a_different_surface_does_not_block_the_same_cell()
  -- The east step resolves onto surface 1; an occupant on surface 0 at the
  -- same cell must not block it.
  local p = occupyingPlayer2(runtimeMap(), 0, 4, 0, { ["1:4:0"] = "map:61:object:0" })
  tick(p, "east", "east")
  Assert.equal(p.motion, "walking")
  for _ = 2, 8 do
    tick(p, "east")
  end
  Assert.equal(p.fieldX, 1)
  Assert.equal(p.surfaceId, 1)
end

function T.terrain_rejection_takes_precedence_over_occupancy()
  -- A disconnected height jump fails surface resolution before occupancy is
  -- ever consulted.
  local map = runtimeMap()
  map.terrain.plates[2].distance = 5 * ROOT_HALF
  local p = occupyingPlayer2(map, 0, 4, 0, { ["1:4:1"] = "map:61:object:0" })
  tick(p, "east", "east")
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.motion, "idle")
end

-- Flat plate at the given height over the given x range; the fixture map
-- covers z 0..32 and keeps collision over 0..31.
local function flatPlate2(id, minX, maxX, distance)
  return {
    id = id,
    minX = minX,
    minZ = 0,
    maxX = maxX,
    maxZ = 32,
    normal = { x = 0, y = 1, z = 0 },
    distance = distance,
    slopeClass = "flat",
  }
end

-- Retail leaves some walkable tiles without any terrain plate (stair gaps
-- such as the Whirl Islands Lugia approach, where permission-free tiles
-- have no BDHC floor): an ordinary step onto a resident tile with no
-- walkable surface keeps the player's height and carries no surface,
-- exactly like the scripted path, instead of faulting.
function T.step_onto_a_tile_without_a_plate_keeps_height()
  local map = runtimeMap(nil, {
    flatPlate2(0, 0, 1, 1),
    flatPlate2(1, 3, 32, 5),
  })
  local p = player(map, 0, 4, 0, "east")
  local startY = p.worldY
  tick(p, "east", "east")
  Assert.equal(p.motion, "walking")
  for _ = 2, 8 do
    tick(p, "east")
  end
  Assert.equal(p.fieldX, 1)
  Assert.equal(p.fieldZ, 4)
  Assert.equal(p.motion, "idle")
  Assert.isNil(p.surfaceId, "no plate means no surface")
  Assert.equal(p.worldY, startY, "the player keeps its height")
end

function T.consecutive_steps_over_tiles_without_plates_keep_height()
  local map = runtimeMap(nil, {
    flatPlate2(0, 0, 1, 1),
    flatPlate2(1, 3, 32, 5),
  })
  local p = player(map, 0, 4, 0, "east")
  local startY = p.worldY
  for _ = 1, 8 do
    tick(p, "east", _ == 1 and "east" or nil)
  end
  Assert.equal(p.fieldX, 1)
  Assert.isNil(p.surfaceId)
  for _ = 1, 8 do
    tick(p, "east", _ == 1 and "east" or nil)
  end
  Assert.equal(p.fieldX, 2)
  Assert.equal(p.fieldZ, 4)
  Assert.equal(p.motion, "idle")
  Assert.isNil(p.surfaceId, "still no plate under the second tile")
  Assert.equal(p.worldY, startY)
end

function T.scripted_walks_across_consecutive_plateless_tiles_keep_height()
  -- Scripted motion chained from a plateless tile (no committed surface)
  -- keeps height across further plateless tiles, as forced cutscene walks
  -- over stair gaps do.
  local map = runtimeMap(nil, {
    flatPlate2(0, 0, 1, 1),
    flatPlate2(1, 3, 32, 5),
  })
  local p = player(map, 0, 4, 0, "east")
  local startY = p.worldY
  for _ = 1, 2 do
    p:beginScriptedAction({ action = "walk", direction = "east", speed = "normal" })
    for _ = 1, FieldPlayer.WALK_STEP_TICKS do
      p:updateFixed({})
    end
    p:commitScriptedAction()
  end
  Assert.equal(p.fieldX, 2)
  Assert.isNil(p.surfaceId, "still no plate under the second tile")
  Assert.equal(p.worldY, startY)
end

function T.step_from_a_plateless_tile_back_onto_covered_terrain_resolves_a_surface()
  local map = runtimeMap(nil, {
    flatPlate2(0, 0, 1, 1),
    flatPlate2(1, 3, 32, 5),
  })
  local p = player(map, 0, 4, 0, "east")
  for _ = 1, 16 do
    tick(p, "east", _ == 1 and "east" or nil)
  end
  Assert.equal(p.fieldX, 2)
  Assert.isNil(p.surfaceId)
  for _ = 1, 8 do
    tick(p, "east", _ == 1 and "east" or nil)
  end
  Assert.equal(p.fieldX, 3)
  Assert.equal(p.surfaceId, 1, "covered terrain resolves a surface again")
  near(p.worldY, 5)
end

function T.blocked_permission_on_a_plateless_tile_stays_blocked()
  local map = runtimeMap({ ["1:4"] = true }, {
    flatPlate2(0, 0, 1, 1),
    flatPlate2(1, 3, 32, 5),
  })
  local p = player(map, 0, 4, 0, "east")
  tick(p, "east", "east")
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.fieldZ, 4)
  Assert.equal(p.motion, "idle")
end

function T.occupancy_is_not_consulted_for_steps_onto_plateless_tiles()
  -- Surfaceless positions never enter the occupancy index, so permission
  -- alone governs plateless steps; consulting it would fault on the missing
  -- surface identity.
  local map = runtimeMap(nil, {
    flatPlate2(0, 0, 1, 1),
    flatPlate2(1, 3, 32, 5),
  })
  local p = FieldPlayer.new({
    currentMap = map,
    fieldX = 0,
    fieldZ = 4,
    surfaceId = 0,
    facing = "east",
    occupancy = function()
      error("occupancy must not govern plateless steps")
    end,
  })
  for _ = 1, 8 do
    tick(p, "east", _ == 1 and "east" or nil)
  end
  Assert.equal(p.fieldX, 1)
  Assert.isNil(p.surfaceId)
end

-- A player standing on a plateless tile carries no stable source surface,
-- so there is no cross-cell continuity for the physical probe to follow:
-- in-window steps resolve locally, and the probe is never consulted.
function T.surfaceless_steps_stay_on_the_local_path_under_coverage()
  local map = runtimeMap(nil, {
    flatPlate2(0, 0, 1, 1),
    flatPlate2(1, 3, 32, 5),
  })
  map.coverage = {
    containsGlobal = function()
      return true
    end,
  }
  map.probePhysicalCell = function()
    error("surfaceless steps must not consult the physical probe")
  end
  local p = player(map, 0, 4, 0, "east")
  local startY = p.worldY
  for _ = 1, 16 do
    tick(p, "east", _ == 1 and "east" or nil)
  end
  Assert.equal(p.fieldX, 2)
  Assert.isNil(p.surfaceId)
  Assert.equal(p.worldY, startY)
end

-- Past the coverage window there is nothing local to resolve either: the
-- step stays blocked instead of faulting on the missing source identity.
function T.surfaceless_step_past_the_coverage_window_stays_blocked()
  local map = runtimeMap(nil, {
    flatPlate2(0, 0, 1, 1),
    flatPlate2(1, 2, 32, 1),
  })
  map.collision.containsLocal = function(_, x, z)
    return x >= 0 and x < 2 and z >= 0 and z < 32
  end
  map.coverage = {
    containsGlobal = function(_, fieldX)
      return fieldX < 2
    end,
  }
  map.probePhysicalCell = function()
    error("surfaceless steps must not consult the physical probe")
  end
  local p = player(map, 0, 4, 0, "east")
  for _ = 1, 8 do
    tick(p, "east", _ == 1 and "east" or nil)
  end
  Assert.equal(p.fieldX, 1)
  Assert.isNil(p.surfaceId)
  tick(p, "east", "east")
  Assert.equal(p.fieldX, 1)
  Assert.equal(p.motion, "idle")
end

function T.ambiguous_terrain_failure_is_not_a_blocked_step()
  -- Two equally-near surfaces cover the destination: ambiguous terrain must
  -- propagate instead of being swallowed as an ordinary collision.
  local map = runtimeMap(nil, {
    flatPlate2(0, 0, 1, 0),
    flatPlate2(1, 1, 32, 0),
    flatPlate2(2, 1, 32, 0),
  })
  local p = player(map, 0, 4, 0)
  throwsCode("TERRAIN_SURFACE_AMBIGUOUS", function()
    p:tryStep("east")
  end)
end

function T.current_disconnected_terrain_failure_is_not_a_blocked_step()
  -- The player's own height lies off its claimed surface's plane and that
  -- surface does not cover the player's position: a coincident seam is not
  -- possible, so the inconsistent current terrain state must propagate.
  local map = runtimeMap(nil, {
    flatPlate2(0, 2, 32, 0),
    flatPlate2(1, 0, 32, 0),
  })
  local p = FieldPlayer.new({
    currentMap = map,
    fieldX = 0,
    fieldZ = 4,
    surfaceId = 0,
    facing = "south",
    initialWorldY = 1,
  })
  local err = throwsCode("TERRAIN_SURFACE_DISCONNECTED", function()
    p:tryStep("east")
  end)
  Assert.equal(err.context.kind, "current-inconsistent")
end

function T.out_of_coverage_step_remains_blocked()
  -- Stepping past the coverage edge is the intended edge-of-map contract: a
  -- blocked move, not an error.
  local p = player(runtimeMap(), 31, 4, 2, "east")
  tick(p, "east", "east")
  Assert.equal(p.fieldX, 31)
  Assert.equal(p.motion, "idle")
end

function T.occupancy_blocks_only_the_cell_it_names()
  local p = occupyingPlayer2(runtimeMap(), 0, 4, 0, { ["3:4:2"] = "map:61:object:0" })
  tick(p, "east", "east")
  Assert.equal(p.motion, "walking")
  for _ = 2, 16 do
    tick(p, "east")
  end
  Assert.equal(p.fieldX, 2)
end

function T.scripted_step_walks_into_a_blocked_permission_cell()
  local p = player(runtimeMap({ ["0:3"] = true }), 0, 4, 0)
  Assert.isTrue(p:scriptedStep("north"))
  Assert.equal(p.facing, "north")
  Assert.equal(p.motion, "walking")
  for _ = 1, 7 do
    tick(p)
    Assert.equal(p.motion, "walking")
  end
  tick(p)
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.fieldZ, 3)
  Assert.equal(p.motion, "idle")
end

function T.scripted_step_ignores_dynamic_occupancy()
  local p = occupyingPlayer2(runtimeMap(), 0, 4, 0, { ["1:4:1"] = "map:61:object:0" })
  Assert.isTrue(p:scriptedStep("east"))
  for _ = 1, 8 do
    tick(p)
  end
  Assert.equal(p.fieldX, 1)
  Assert.equal(p.surfaceId, 1)
end

function T.scripted_step_fails_without_a_destination_surface()
  local p = player(runtimeMap(), 0, 4, 0)
  Assert.isFalse(p:scriptedStep("west"))
  Assert.equal(p.motion, "idle")
  Assert.equal(p.fieldX, 0)
end

function T.scripted_step_rejects_an_elevation_jump()
  local map = runtimeMap()
  map.terrain.plates[2].distance = 5 * ROOT_HALF
  local p = player(map, 0, 4, 0)
  Assert.isFalse(p:scriptedStep("east"))
  Assert.equal(p.motion, "idle")
end

function T.scripted_step_requires_an_idle_player()
  local p = player(runtimeMap(), 0, 4, 0)
  tick(p, "east", "east")
  local ok, err = pcall(function()
    p:scriptedStep("east")
  end)
  Assert.isFalse(ok, "a scripted step cannot begin mid-walk")
  Assert.notNil(err)
end

-- These fixtures use the normalized HGSS behavior bytes that the production
-- collision contract already carries. They deliberately keep permission open:
-- traversal semantics must classify the behavior before ordinary stepping.
local NAVIGATION_BEHAVIORS2 = {
  riverWater = 16,
  whirlpool = 17,
  waterfall = 19,
  seaWater = 21,
  jumpEast = 56,
  jumpNorth = 57,
  jumpWest = 58,
  jumpSouth = 59,
  rockClimbEastWest = 75,
  rockClimbNorthSouth = 76,
}

local function behaviorMap2(behavior, plates)
  local map = runtimeMap(nil, plates)
  map.collision.getLocal = function(_, x, z)
    if x == 1 and z == 4 then
      return { blocked = false, behavior = behavior }
    end
    return { blocked = false, behavior = 0 }
  end
  return map
end

function T.wrong_direction_and_invalid_ledge_landings_do_not_displace()
  local wrongDirectionMap = behaviorMap2(NAVIGATION_BEHAVIORS2.jumpEast)
  wrongDirectionMap.collision.getLocal = function(_, x, z)
    return { blocked = false, behavior = x == 0 and z == 3 and NAVIGATION_BEHAVIORS2.jumpEast or 0 }
  end
  local wrongDirection = player(wrongDirectionMap, 0, 4, 0, "north")
  tick(wrongDirection, "north", "north")
  Assert.equal(wrongDirection.fieldX, 0)
  Assert.equal(wrongDirection.fieldZ, 4)
  Assert.equal(wrongDirection.motion, "idle")

  local blockedLandingMap = behaviorMap2(NAVIGATION_BEHAVIORS2.jumpEast)
  blockedLandingMap.collision.isBlockedLocal = function(_, x, z)
    return x == 2 and z == 4
  end
  local blockedLanding = player(blockedLandingMap, 0, 4, 0, "east")
  tick(blockedLanding, "east", "east")
  Assert.equal(blockedLanding.fieldX, 0)
  Assert.equal(blockedLanding.fieldZ, 4)
  Assert.equal(blockedLanding.motion, "idle")

  local occupiedLanding = player(behaviorMap2(NAVIGATION_BEHAVIORS2.jumpEast), 0, 4, 0, "east")
  occupiedLanding.occupancy = function(candidate)
    return candidate.fieldX == 2 and candidate.fieldZ == 4 and "map:61:object:0" or nil
  end
  tick(occupiedLanding, "east", "east")
  Assert.equal(occupiedLanding.fieldX, 0)
  Assert.equal(occupiedLanding.fieldZ, 4)
  Assert.equal(occupiedLanding.motion, "idle")

  local outOfCoverageMap = runtimeMap()
  outOfCoverageMap.collision.getLocal = function(_, x, z)
    return { blocked = false, behavior = x == 31 and z == 4 and NAVIGATION_BEHAVIORS2.jumpEast or 0 }
  end
  local outOfCoverage = player(outOfCoverageMap, 30, 4, 2, "east")
  tick(outOfCoverage, "east", "east")
  Assert.equal(outOfCoverage.fieldX, 30)
  Assert.equal(outOfCoverage.fieldZ, 4)
  Assert.equal(outOfCoverage.motion, "idle")

  local uncoveredLanding =
    behaviorMap2(NAVIGATION_BEHAVIORS2.jumpEast, { flatPlate2(0, 0, 2, 1), flatPlate2(1, 3, 32, 5) })
  local uncoveredJumper = player(uncoveredLanding, 0, 4, 0, "east")
  local startY = uncoveredJumper.worldY
  Assert.isTrue(uncoveredJumper:tryStep("east"))
  Assert.equal(uncoveredJumper.motion, "jumping")
  for _ = 1, FieldPlayer.LEDGE_JUMP_TICKS do
    uncoveredJumper:updateFixed({})
  end
  Assert.equal(uncoveredJumper.fieldX, 2)
  Assert.equal(uncoveredJumper.fieldZ, 4)
  Assert.equal(uncoveredJumper.motion, "idle")
  Assert.isNil(uncoveredJumper.surfaceId, "no plate means no surface")
  Assert.equal(uncoveredJumper.worldY, startY, "the player keeps its height")
end

function T.field_move_behaviors_do_not_start_ordinary_walking()
  for _, behavior in pairs({
    NAVIGATION_BEHAVIORS2.riverWater,
    NAVIGATION_BEHAVIORS2.seaWater,
    NAVIGATION_BEHAVIORS2.waterfall,
    NAVIGATION_BEHAVIORS2.whirlpool,
    NAVIGATION_BEHAVIORS2.rockClimbEastWest,
    NAVIGATION_BEHAVIORS2.rockClimbNorthSouth,
  }) do
    local p = player(behaviorMap2(behavior), 0, 4, 0, "east")
    tick(p, "east", "east")
    Assert.equal(p.fieldX, 0)
    Assert.equal(p.fieldZ, 4)
    Assert.equal(p.motion, "idle")
    Assert.equal(p.facing, "east")
  end
end

function T.direction_matching_ledge_commits_a_two_tile_sixteen_tick_jump()
  local p = player(behaviorMap2(NAVIGATION_BEHAVIORS2.jumpEast), 0, 4, 0, "east")
  local startX, startZ = p.fieldX, p.fieldZ
  local startWorldX, startWorldY = p.worldX, p.worldY

  tick(p, "east", "east")
  Assert.equal(p.motion, "jumping")
  for _ = 1, 14 do
    tick(p, "east")
    Assert.equal(p.fieldX, startX)
    Assert.equal(p.fieldZ, startZ)
    Assert.equal(p.motion, "jumping")
    Assert.isTrue(p.worldX > startWorldX and p.worldX < startWorldX + 2)
    Assert.isTrue(p.worldY > startWorldY)
  end

  local committed = p:updateFixed({ heldDirection = "east" })
  Assert.isTrue(committed)
  Assert.equal(p.fieldX, startX + 2)
  Assert.equal(p.fieldZ, startZ)
  Assert.equal(p.motion, "idle")
end

function T.ledge_landing_onto_a_plateless_tile_keeps_height()
  local map = behaviorMap2(NAVIGATION_BEHAVIORS2.jumpEast, { flatPlate2(0, 0, 2, 1), flatPlate2(1, 3, 32, 5) })
  local p = player(map, 0, 4, 0, "east")
  local startY = p.worldY
  tick(p, "east", "east")
  Assert.equal(p.motion, "jumping")
  for _ = 1, 14 do
    tick(p, "east")
    Assert.equal(p.motion, "jumping")
  end
  Assert.isTrue(p:updateFixed({ heldDirection = "east" }))
  Assert.equal(p.fieldX, 2)
  Assert.equal(p.fieldZ, 4)
  Assert.equal(p.motion, "idle")
  Assert.isNil(p.surfaceId, "no plate means no surface")
  Assert.equal(p.worldY, startY, "the player keeps its height")
end

function T.normal_steps_preserve_source_surface_identity_for_effects()
  local map = runtimeMap()
  map.terrain:plate(0).cellKey = "0:0"
  map.terrain:plate(0).sourceSurfaceId = 0
  map.terrain:plate(1).cellKey = "0:0"
  map.terrain:plate(1).sourceSurfaceId = 1
  local p = player(map, 0, 4, 0, "east")

  Assert.isTrue(p:tryStep("east"))
  for _ = 1, FieldPlayer.WALK_STEP_TICKS do
    p:updateFixed({})
  end

  Assert.equal(p.fieldX, 1)
  Assert.equal(p.committedSourceCellKey, "0:0")
  Assert.equal(p.committedSourceSurfaceId, 1)
end

function T.direction_tap_during_a_turn_is_not_remembered_by_the_player()
  local p = player(runtimeMap(), 0, 4, 0, "south")
  tick(p, "north", "north")
  Assert.equal(p.motion, "turning")
  tick(p, nil, "west")
  Assert.equal(p.motion, "turning")
  Assert.equal(p.facing, "north")
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.fieldZ, 4)

  tick(p)
  Assert.equal(p.motion, "turning")

  tick(p)
  Assert.equal(p.motion, "idle")
  Assert.equal(p.facing, "north")
  Assert.equal(p.fieldX, 0)
  Assert.equal(p.fieldZ, 4)
end

function T.physical_probe_occupancy_preserves_stable_source_identity()
  local queriedCandidate
  local map = runtimeMap()
  map.terrain.plates[1].cellKey = "0:0"
  map.terrain.plates[1].sourceSurfaceId = 0
  local coverage = {
    index = {},
    matrixMemberId = 1,
    loadCell = function() end,
    presentationLoader = nil,
    cells = {},
    anchorX = 0,
    anchorZ = 0,
    origin = { x = 0, y = 0, z = 0 },
    region = {},
    terrainDependencyHash = "test-coverage",
    released = false,
  }
  ---@cast coverage FieldCoverage
  map.coverage = coverage
  function coverage:containsGlobal()
    return false
  end
  map.probePhysicalCell = function()
    return {
      cellKey = "1:0",
      sourceSurfaceId = 0,
      worldY = 0,
      collision = { blocked = false },
    }
  end
  map.fieldRegion = {
    sourceSurface = function(_, cellKey, sourceSurfaceId)
      if cellKey == "1:0" and sourceSurfaceId == 0 then
        return 7
      end
      return nil
    end,
  }
  local p = FieldPlayer.new({
    currentMap = map,
    fieldX = 31,
    fieldZ = 4,
    surfaceId = 0,
    facing = "east",
    occupancy = function(candidate)
      queriedCandidate = candidate
      return candidate.cellKey == "1:0" and candidate.sourceSurfaceId == 0 and "solid-destination" or nil
    end,
  })

  Assert.isFalse(p:tryStep("east"))
  Assert.equal(queriedCandidate.fieldX, 32)
  Assert.equal(queriedCandidate.fieldZ, 4)
  Assert.isNil(queriedCandidate.surfaceId)
  Assert.equal(queriedCandidate.cellKey, "1:0")
  Assert.equal(queriedCandidate.sourceSurfaceId, 0)
end

-- Shore/water rig for traversal-mode tests: walkable shore rows z<4 on
-- plate 0, surfable water rows z>=4 on plate 1 at a lower height. Water
-- is collision-blocked so swimming must come from the behavior rule,
-- never from ignoring collision.
local function shoreWaterMap()
  local map = runtimeMap(nil, {
    {
      id = 0,
      minX = 0,
      minZ = 0,
      maxX = 32,
      maxZ = 4,
      normal = { x = 0, y = 1, z = 0 },
      distance = 0,
      slopeClass = "flat",
    },
    {
      id = 1,
      minX = 0,
      minZ = 4,
      maxX = 32,
      maxZ = 32,
      normal = { x = 0, y = 1, z = 0 },
      distance = -0.5,
      slopeClass = "flat",
    },
  })
  map.collision.getLocal = function(_, _, z)
    if z >= 4 then
      return { blocked = true, behavior = 16 }
    end
    return { blocked = false, behavior = 0 }
  end
  map.collision.isBlockedLocal = function(_, _, z)
    return z >= 4
  end
  return map
end

function T.traversal_mode_defaults_to_walking_and_rejects_garbage()
  local p = player(shoreWaterMap(), 2, 2, 0)
  p:setTraversalMode("surfing")
  p:setTraversalMode("walking")
  local err = Assert.throws(function()
    p:setTraversalMode("cycling")
  end)
  Assert.notNil(tostring(err):find("traversal mode", 1, true), "the failure must name the traversal mode")
end

function T.walking_into_water_is_a_field_action_not_a_step()
  local p = player(shoreWaterMap(), 2, 3, 0, "south")
  Assert.isFalse(p:tryStep("south"))
  Assert.equal(p.fieldX, 2)
  Assert.equal(p.fieldZ, 3)
  Assert.isNil(p:resolveStep("south"))
end

function T.surfing_steps_onto_connected_water_with_real_height()
  local p = player(shoreWaterMap(), 2, 5, 1, "north")
  p:setTraversalMode("surfing")
  Assert.isTrue(p:tryStep("north"))
  for _ = 1, FieldPlayer.WALK_STEP_TICKS do
    p:updateFixed({})
  end
  Assert.equal(p.motion, "idle")
  Assert.equal(p.fieldX, 2)
  Assert.equal(p.fieldZ, 4)
  Assert.equal(p.surfaceId, 1)
  near(p.worldY, -0.5)
end

function T.surfing_toward_shore_initiates_disembark_without_committing()
  local p = player(shoreWaterMap(), 2, 4, 1, "north")
  p:setTraversalMode("surfing")
  Assert.equal(p:stepDecision("north").kind, "disembark")
  Assert.isFalse(p:tryStep("north"))
  Assert.equal(p.fieldX, 2)
  Assert.equal(p.fieldZ, 4)
  Assert.isNil(p:resolveStep("north"))
  local shore = p:resolveDisembarkStep("north")
  Assert.notNil(shore, "tap navigation needs the terrain-valid shore landing")
  Assert.equal(shore.fieldX, 2)
  Assert.equal(shore.fieldZ, 3)
end

function T.traverse_action_runs_planned_motion_at_walk_cadence()
  local p = player(shoreWaterMap(), 2, 3, 0, "south")
  p:setTraversalMode("surfing")
  p:beginScriptedAction({ action = "traverse", direction = "south", speed = "normal", mode = "surfing" })
  Assert.isTrue(p:isScriptedMoving())
  for progress = 1, FieldPlayer.WALK_STEP_TICKS - 1 do
    p:advanceScriptedAction(progress, FieldPlayer.WALK_STEP_TICKS)
    Assert.isTrue(p:isScriptedMoving())
  end
  p:advanceScriptedAction(FieldPlayer.WALK_STEP_TICKS, FieldPlayer.WALK_STEP_TICKS)
  p:commitScriptedAction()
  Assert.equal(p.fieldX, 2)
  Assert.equal(p.fieldZ, 4)
  Assert.equal(p.surfaceId, 1)
  near(p.worldY, -0.5)
end

-- The source keeps a jump's height in the map object's facing vector, apart
-- from its ground position: a ledge jump, a scripted jump, and a planned hop
-- (getting on or off the water) all report the height their arc adds above
-- the ground track, and nothing else lifts.
function T.jump_lift_reports_every_arc_above_the_ground_track()
  local function lifted(p, fromY, toY)
    local progress = p.progressTicks / p.durationTicks
    near(p:jumpLift(), p.worldY - (fromY + (toY - fromY) * progress))
    Assert.isTrue(p:jumpLift() > 0, "mid-arc the player is lifted")
  end

  local ledge = player(behaviorMap(NAVIGATION_BEHAVIORS.jumpEast), 0, 4, 0, "east")
  local fromY = ledge.worldY
  tick(ledge, "east", "east")
  Assert.equal(ledge.motion, "jumping")
  tick(ledge, "east")
  lifted(ledge, fromY, ledge.to.worldY)

  local scripted = player(runtimeMap(), 4, 4, 2, "east")
  fromY = scripted.worldY
  scripted:beginScriptedAction({ action = "jump", direction = "east", distance = "near", speed = "fast" })
  scripted:advanceScriptedAction(3, 8)
  lifted(scripted, fromY, scripted.to.worldY)

  local hop = player(shoreWaterMap(), 2, 3, 0, "south")
  hop:setTraversalMode("surfing")
  fromY = hop.worldY
  hop:beginScriptedAction({ action = "traverse", direction = "south", mode = "surfing", hop = true }, "tick")
  hop:updateFixed({})
  hop:updateFixed({})
  lifted(hop, fromY, hop.to.worldY)

  local walker = player(runtimeMap(), 4, 4, 2, "east")
  Assert.equal(walker:jumpLift(), 0, "standing lifts nothing")
  tick(walker, "east", "east")
  Assert.equal(walker:jumpLift(), 0, "walking lifts nothing")
end

function T.traverse_action_honors_an_explicit_planned_surface()
  local map = shoreWaterMap()
  map.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 32,
        maxZ = 32,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
      {
        id = 7,
        minX = 2,
        minZ = 4,
        maxX = 3,
        maxZ = 5,
        normal = { x = 0, y = 1, z = 0 },
        distance = 2,
        slopeClass = "flat",
      },
    },
  })
  local p = player(map, 2, 3, 0, "south")
  p:setTraversalMode("walking")
  p:beginScriptedAction({ action = "traverse", direction = "south", speed = "normal", mode = "walking", surfaceId = 7 })
  for progress = 1, FieldPlayer.WALK_STEP_TICKS do
    p:advanceScriptedAction(progress, FieldPlayer.WALK_STEP_TICKS)
  end
  p:commitScriptedAction()
  Assert.equal(p.surfaceId, 7)
  near(p.worldY, 2)
end

function T.traverse_cancellation_restores_the_committed_tile()
  local p = player(shoreWaterMap(), 2, 3, 0, "south")
  p:setTraversalMode("surfing")
  p:beginScriptedAction({ action = "traverse", direction = "south", speed = "normal", mode = "surfing" })
  p:advanceScriptedAction(1, FieldPlayer.WALK_STEP_TICKS)
  p:cancelScriptedMovement()
  Assert.equal(p.motion, "idle")
  Assert.equal(p.fieldX, 2)
  Assert.equal(p.fieldZ, 3)
  Assert.equal(p.surfaceId, 0)
end

-- The fixed field update owns "tick"-advancement scripted motion (field-move
-- traversal): advanceTickMotion progresses it one fixed tick without
-- ordinary input, settling the hop on its eighth tick, while caller-owned
-- and ordinary motion stay untouched.
function T.advance_tick_motion_progresses_only_tick_owned_scripted_motion()
  local hop = player(shoreWaterMap(), 2, 3, 0, "south")
  hop:setTraversalMode("surfing")
  hop:beginScriptedAction({ action = "traverse", direction = "south", mode = "surfing", hop = true }, "tick")
  for _ = 1, 7 do
    Assert.isTrue(hop:isScriptedMoving(), "the hop stays in flight")
    Assert.isFalse(hop:advanceTickMotion(), "the hop settles only on its eighth tick")
  end
  Assert.isTrue(hop:isScriptedMoving())
  Assert.isTrue(hop:advanceTickMotion(), "the hop settles on its eighth tick")
  Assert.isFalse(hop:isScriptedMoving())
  hop:commitScriptedAction()
  Assert.equal(hop.fieldX, 2)
  Assert.equal(hop.fieldZ, 4)
  Assert.equal(hop.surfaceId, 1)

  local caller = player(shoreWaterMap(), 2, 3, 0, "south")
  caller:setTraversalMode("surfing")
  caller:beginScriptedAction({ action = "traverse", direction = "south", speed = "normal", mode = "surfing" })
  local fromX, fromZ = caller.worldX, caller.worldZ
  Assert.isFalse(caller:advanceTickMotion(), "caller-owned motion never advances on the session tick")
  Assert.equal(caller.progressTicks, 0)
  Assert.equal(caller.worldX, fromX)
  Assert.equal(caller.worldZ, fromZ)

  local idle = player(shoreWaterMap(), 2, 3, 0, "south")
  Assert.isFalse(idle:advanceTickMotion(), "an idle player has no tick motion to advance")
  Assert.equal(idle.motion, "idle")
end

-- Retail PlayerAvatar_FootStep: a blocked step plays a sixteen-update slow
-- walk in place (movement 0x1C). The player never leaves its tile and stays
-- logically idle (field input remains stationary), the held direction bumps
-- again once the bump ends, and each bump publishes one input movement start.
function T.blocked_input_bumps_in_place_for_sixteen_updates_and_repeats_while_held()
  local map = runtimeMap({ ["1:4"] = true })
  local p = player(map, 0, 4, 0, "east")
  p:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  Assert.equal(p.motion, "idle", "a bump keeps the player logically idle")
  Assert.equal(p.fieldX, 0)
  Assert.isTrue(p:presentationState().locomotionActive, "the bump walks in place")
  local first = p:takeInputMovementStart()
  Assert.equal(first and first.kind, "bump")
  Assert.equal(first.direction, "east")
  Assert.equal(first.fieldX, 0)
  Assert.isNil(p:takeInputMovementStart(), "a start is drained once")

  local poseTicks = 0
  for _ = 2, FieldPlayer.WALL_BUMP_TICKS do
    p:updateFixed({ heldDirection = "east" })
    Assert.isNil(p:takeInputMovementStart(), "the bump does not restart before it ends")
    poseTicks = poseTicks + p:presentationState().ordinaryPoseDelta
  end
  Assert.equal(
    poseTicks,
    MovementCalibration.poseProgressTicks({ action = "walk_in_place", speed = "slow" }, FieldPlayer.WALL_BUMP_TICKS)
      - MovementCalibration.poseProgressTicks({ action = "walk_in_place", speed = "slow" }, 1),
    "the bump animates at the slow walk-in-place cadence"
  )

  p:updateFixed({ heldDirection = "east" })
  Assert.equal(p:takeInputMovementStart().kind, "bump", "after sixteen updates a held blocked direction bumps again")
  Assert.equal(p.fieldX, 0)

  for _ = 2, FieldPlayer.WALL_BUMP_TICKS do
    p:updateFixed({})
  end
  p:updateFixed({})
  Assert.isFalse(p:presentationState().locomotionActive, "a released bump ends after sixteen updates")
  Assert.isNil(p:takeInputMovementStart())
end

function T.a_clear_direction_interrupts_a_bump_without_turning_and_release_lets_it_finish()
  local map = runtimeMap({ ["1:4"] = true, ["0:3"] = true })
  local p = player(map, 0, 4, 0, "east")
  p:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  p:takeInputMovementStart()
  p:updateFixed({ heldDirection = "north", pressedDirection = "north" })
  Assert.equal(p.facing, "east", "a blocked direction waits for the bump to end")
  Assert.isNil(p:takeInputMovementStart())
  p:updateFixed({ heldDirection = "south", pressedDirection = "south" })
  Assert.equal(p.motion, "walking", "a clear direction steps at once")
  Assert.equal(p.facing, "south")
  local step = p:takeInputMovementStart()
  Assert.equal(step.kind, "step")
  Assert.isFalse(step.continuing, "a step out of a bump starts the footstep alternation over")

  local released = player(map, 0, 4, 0, "east")
  released:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  for _ = 2, FieldPlayer.WALL_BUMP_TICKS do
    released:updateFixed({})
    Assert.isTrue(released:presentationState().locomotionActive, "a released bump plays out")
  end
  released:updateFixed({ heldDirection = "west", pressedDirection = "west" })
  Assert.equal(
    released:takeInputMovementStart().kind,
    "bump",
    "a direction held as the bump ends bumps without turning"
  )
  Assert.equal(released.facing, "west")

  local idle = player(map, 0, 4, 0, "east")
  idle:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  for _ = 2, FieldPlayer.WALL_BUMP_TICKS + 1 do
    idle:updateFixed({})
  end
  Assert.isFalse(idle:presentationState().locomotionActive)
  idle:updateFixed({ heldDirection = "north", pressedDirection = "north" })
  Assert.equal(idle.motion, "turning", "a new direction after a settled bump turns first")
end

function T.consecutive_input_steps_report_continuity_and_turns_report_themselves()
  local map = runtimeMap(nil, {
    {
      id = 0,
      minX = 0,
      minZ = 0,
      maxX = 32,
      maxZ = 32,
      normal = { x = 0, y = 1, z = 0 },
      distance = 0,
      slopeClass = "flat",
    },
  })
  local p = player(map, 4, 4, 0, "east")
  p:updateFixed({ heldDirection = "south", pressedDirection = "south" })
  Assert.equal(p:takeInputMovementStart().kind, "turn")
  local first
  for _ = 1, 20 do
    p:updateFixed({ heldDirection = "south" })
    first = first or p:takeInputMovementStart()
    if first then
      break
    end
  end
  Assert.equal(first.kind, "step")
  Assert.isTrue(first.continuing, "a step straight out of a turn continues the alternation")
  Assert.equal(first.traversal, "walking")
  Assert.isFalse(first.running)
  local second
  for _ = 1, FieldPlayer.WALK_STEP_TICKS do
    p:updateFixed({ heldDirection = "south" }, true)
    second = second or p:takeInputMovementStart()
  end
  Assert.equal(second and second.kind, "step")
  Assert.isTrue(second.continuing)
  Assert.isTrue(second.running)
  Assert.equal(second.fieldZ, 5, "the start names the tile it leaves")
end

-- Retail TILE_BEHAVIOR_ICE.
local ICE = 32

-- An ice row along z = 4 from x = 5 through x = 9 on the flat east plate,
-- with a rock at x = 10.
local function iceMap(iceTiles, blocked)
  local map = runtimeMap(blocked or { ["10:4"] = true })
  map.collision.getLocal = function(_, x, z)
    local key = x .. ":" .. z
    local ice = iceTiles and iceTiles[key]
    if iceTiles == nil then
      ice = z == 4 and x >= 5 and x <= 9
    end
    return { blocked = map.collision:isBlockedLocal(x, z), behavior = ice and ICE or 0 }
  end
  return map
end

-- Runs updates without input until the player commits another tile,
-- returning that tile, the step's speed, and the updates it took.
local function slideTile(p, input)
  local startX, startZ = p.fieldX, p.fieldZ
  for ticks = 1, 32 do
    p:updateFixed(input or {})
    if p.fieldX ~= startX or p.fieldZ ~= startZ then
      return p.fieldX, p:movementTransaction().speed, ticks
    end
  end
  error("the slide stalled")
end

local function walkOnto(p, direction)
  p:updateFixed({ heldDirection = direction, pressedDirection = direction })
  while p.motion ~= "idle" do
    p:updateFixed({})
  end
end

-- ForcedMovement_Ice: a step onto ice slides on in the facing direction,
-- one fast four-update step per tile, ignoring input, with the animation
-- frozen and no input movement published, until the next tile is blocked:
-- the player stops on the ice and ordinary input moves it again.
function T.ice_slides_until_blocked_then_stops_on_the_ice()
  local p = player(iceMap(), 4, 4, 2, "east")
  walkOnto(p, "east")
  Assert.equal(p.fieldX, 5)
  p:takeInputMovementStart()
  Assert.isTrue(p:isForcedMoving(), "an arrival on ice is forced movement")
  for expectedX = 6, 9 do
    local x, speed, ticks = slideTile(p, { heldDirection = "north", pressedDirection = "north" })
    Assert.deepEqual({ x, speed, ticks }, { expectedX, "fast", 4 })
    Assert.equal(p.fieldZ, 4, "the slide ignores input")
    Assert.equal(p.facing, "east")
    Assert.isNil(p:takeInputMovementStart(), "a slide is not an input movement")
  end
  Assert.isTrue(p:presentationState().animationFrozen, "the slide froze the animation")
  p:updateFixed({ heldDirection = "north", pressedDirection = "north" })
  Assert.isFalse(p:isForcedMoving(), "the rock stopped the slide on the ice")
  Assert.isFalse(p:presentationState().animationFrozen)
  Assert.equal(p.motion, "turning", "the stopped player turns before it walks")

  local stopped = player(iceMap(), 9, 4, 2, "east")
  stopped:updateFixed({})
  stopped:updateFixed({})
  Assert.equal(stopped.fieldX, 9)
  stopped:updateFixed({ heldDirection = "east", pressedDirection = "east" })
  Assert.equal(stopped:takeInputMovementStart().kind, "bump", "the stopped player bumps the rock")
end

-- A stopped player (and a new one standing on ice) walks off ordinarily; a
-- walked step clears the stop, so the next ice tile slides again, and a
-- slide onto a floor tile ends there with the animation running again.
function T.ice_slides_off_onto_the_floor_and_a_walked_step_restarts_it()
  local p = player(iceMap(), 6, 4, 2, "west")
  p:updateFixed({})
  Assert.equal(p.motion, "idle", "a player placed on ice stands until it walks")
  Assert.isFalse(p:isForcedMoving())
  walkOnto(p, "west")
  Assert.equal(p.fieldX, 5)
  local x, speed, ticks = slideTile(p)
  Assert.deepEqual({ x, speed, ticks }, { 4, "fast", 4 }, "the slide carries onto the floor")
  Assert.isFalse(p:isForcedMoving())
  p:updateFixed({})
  Assert.equal(p.motion, "idle", "the floor ends the slide")
  Assert.isFalse(p:presentationState().animationFrozen)
end

-- Retail PlayerAvatar_GetFootStepKind: the slide leaves the avatar moving,
-- so a direction held as it ends on the floor walks without turning first.
function T.a_direction_held_as_a_slide_ends_walks_without_turning()
  local p = player(iceMap(), 6, 4, 2, "west")
  walkOnto(p, "west")
  slideTile(p)
  p:updateFixed({ heldDirection = "north" })
  Assert.equal(p.motion, "walking")
  Assert.equal(p.facing, "north")
end

-- Riding onto ice keeps the bike's speed level for the slide steps (speed
-- two and up: two updates), and the end of the slide clears it.
function T.a_bike_slides_at_its_speed_level_and_the_slide_end_clears_it()
  local p = player(iceMap({ ["7:4"] = true, ["8:4"] = true }, {}), 4, 4, 2, "east")
  p:setCycling(true)
  rideStep(p, "east")
  rideStep(p, "east")
  rideStep(p, "east")
  Assert.equal(p.fieldX, 7)
  local x, speed, ticks = slideTile(p)
  Assert.deepEqual({ x, speed, ticks }, { 8, "faster", 2 })
  x = slideTile(p)
  Assert.equal(x, 9)
  Assert.equal(rideStep(p, "east"), "slightly_fast", "the slide's end dropped the bike to its slowest step")
end

-- PlayerAvatar_AdjustSpeedForSlope: sliding down a slope speeds the slide
-- up one level per step; sliding up one at speed zero bounces the player
-- back down with a slow step, still facing up the slope.
function T.ice_slopes_speed_the_slide_up_or_bounce_it_back()
  local ramp = iceMap({ ["1:4"] = true, ["2:4"] = true })
  local down = player(ramp, 3, 4, 2, "west")
  walkOnto(down, "west")
  Assert.equal(down.fieldX, 2)
  local x, speed = slideTile(down)
  Assert.deepEqual({ x, speed }, { 1, "slightly_faster" })
  x, speed = slideTile(down)
  Assert.deepEqual({ x, speed }, { 0, "faster" })

  local up = player(ramp, 0, 4, 0, "east")
  walkOnto(up, "east")
  Assert.equal(up.fieldX, 1)
  local back, backSpeed, backTicks = slideTile(up)
  Assert.deepEqual({ back, backSpeed, backTicks }, { 0, "slow", 16 }, "the slope bounces the slide back")
  Assert.equal(up.facing, "east", "the bounce keeps facing up the slope")
  Assert.isFalse(up:isForcedMoving())
end

-- Spin-slide tiles (TILE_BEHAVIOR_SLIDE_*): stepping onto one starts the
-- spin-slide task, which steps tile to tile in each tile's own direction,
-- spinning between steps, until a STOP_SLIDING tile or a blocked direction
-- frees it. Input is ignored throughout.
local SLIDE_EAST, SLIDE_SOUTH, STOP_SLIDING = 64, 67, 77

local function spinMap(behaviors, blocked)
  local map = runtimeMap(blocked or { ["10:4"] = true })
  map.collision.getLocal = function(_, x, z)
    return { blocked = map.collision:isBlockedLocal(x, z), behavior = behaviors[x .. ":" .. z] or 0 }
  end
  return map
end

local function spinEvents(p, events)
  local drained = p:takeSpinSlideEvents()
  if drained ~= nil then
    for _, event in ipairs(drained) do
      events[#events + 1] = event
    end
  end
  return drained ~= nil
end

function T.spin_slide_carries_the_player_tile_to_tile_until_the_stop_tile()
  local p = player(spinMap({ ["5:4"] = SLIDE_EAST, ["6:4"] = SLIDE_EAST, ["7:4"] = SLIDE_SOUTH, ["7:5"] = STOP_SLIDING }), 4, 4, 2, "east")
  walkOnto(p, "east")
  Assert.equal(p.fieldX, 5)
  p:updateFixed({})
  Assert.isTrue(p:isForcedMoving(), "standing on a slide tile starts the spin-slide task")
  local events = {}
  local visited = { "5:4" }
  for _ = 1, 300 do
    local beforeX, beforeZ = p.fieldX, p.fieldZ
    p:updateFixed({ heldDirection = "north", pressedDirection = "north" })
    spinEvents(p, events)
    if p.fieldX ~= beforeX or p.fieldZ ~= beforeZ then
      visited[#visited + 1] = p.fieldX .. ":" .. p.fieldZ
    end
    if not p:isForcedMoving() and p.motion == "idle" then
      break
    end
  end
  Assert.deepEqual(visited, { "5:4", "6:4", "7:4", "7:5" }, "each slide tile sends the player its own way")
  Assert.equal(p.facing, "south", "the stop tile turns the player once counterclockwise from its spun facing")
  local kinds = {}
  for _, event in ipairs(events) do
    kinds[#kinds + 1] = event.kind .. ":" .. tostring(event.behavior)
  end
  Assert.deepEqual(kinds, { "start:64", "tile:64", "tile:67", "stop:nil" }, "the task publishes its start, tile and stop")

  -- With no STOP_SLIDING tile ahead, the same spent turns keep resolving
  -- straight on plain floor: the resolve direction is unchanged.
  local floorPlayer = player(spinMap({ ["5:4"] = SLIDE_EAST }), 4, 4, 2, "east")
  walkOnto(floorPlayer, "east")
  local visitedFloor = {}
  for _ = 1, 200 do
    local beforeX, beforeZ = floorPlayer.fieldX, floorPlayer.fieldZ
    floorPlayer:updateFixed({})
    if floorPlayer.fieldX ~= beforeX or floorPlayer.fieldZ ~= beforeZ then
      visitedFloor[#visitedFloor + 1] = floorPlayer.fieldX .. ":" .. floorPlayer.fieldZ
      if #visitedFloor >= 3 then
        break
      end
    end
  end
  Assert.deepEqual(visitedFloor, { "6:4", "7:4", "8:4" }, "on plain floor the spin keeps the slide direction")
end

function T.spin_slide_frees_itself_when_the_slide_direction_is_blocked()
  local p = player(spinMap({ ["5:4"] = SLIDE_EAST }, { ["6:4"] = true }), 4, 4, 2, "east")
  walkOnto(p, "east")
  local events = {}
  -- Start tick, then the step attempt against the blocked tile: the task
  -- does not free at once. It runs its countdown standing on the slide
  -- tile (rotating through north two ticks after the attempt) and frees
  -- only when the countdown resolves back onto the tile direction.
  p:updateFixed({})
  spinEvents(p, events)
  p:updateFixed({})
  spinEvents(p, events)
  Assert.isTrue(p:isForcedMoving(), "a blocked step attempt runs the spin countdown instead of freeing at once")
  Assert.equal(p.facing, "east", "the attempt faces the slide direction")
  Assert.equal(p.motion, "idle")
  p:updateFixed({})
  spinEvents(p, events)
  p:updateFixed({})
  spinEvents(p, events)
  p:updateFixed({})
  spinEvents(p, events)
  Assert.equal(p.facing, "north", "the countdown rotates the avatar while the blocked step plays out")
  for _ = 1, 30 do
    p:updateFixed({})
    spinEvents(p, events)
    if not p:isForcedMoving() and p.motion == "idle" then
      break
    end
  end
  Assert.equal(p.fieldX, 5, "the player never left the slide tile")
  Assert.equal(p.facing, "east", "the resolve frees the task facing the tile direction")
  Assert.isFalse(p:isForcedMoving(), "the blocked direction frees the task")
  local kinds = {}
  for _, event in ipairs(events) do
    kinds[#kinds + 1] = event.kind .. ":" .. tostring(event.behavior)
  end
  Assert.deepEqual(kinds, { "start:64", "tile:64", "stop:nil" }, "the task publishes its start, the resolving tile and its stop")
  -- Standing on the slide tile after the free never restarts the task: a
  -- spin starts only on a settled arrival, not on every idle tick.
  local restarted = {}
  for _ = 1, 30 do
    p:updateFixed({})
    spinEvents(p, restarted)
  end
  Assert.isFalse(p:isForcedMoving(), "the freed task does not restart while the player stands on the slide tile")
  Assert.deepEqual(restarted, {}, "no new spin publishes while standing on the freed slide tile")
  Assert.equal(p.fieldX, 5)
  Assert.equal(p.facing, "east")
end

-- The source spin-slide task ticks concurrently with the step it starts:
-- the countdown set at the step begin rotates the avatar mid-step at
-- +2/+4/+6, resolves on the destination tile at +7 as the step commits,
-- and the next step begins when the avatar is ready again at about +8.
-- A held direction onto the slide tile starts the task on the settled
-- arrival tick instead of walking on.
function T.spin_slide_ticks_concurrently_with_its_step()
  local p = player(spinMap({ ["5:4"] = SLIDE_EAST }), 4, 4, 2, "east")
  walkOnto(p, "east")
  Assert.equal(p.fieldX, 5)
  local events = {}
  local facingAtOffset = {}
  local stepBegin = nil
  local tick = 0
  while tick < 40 do
    tick = tick + 1
    p:updateFixed({ heldDirection = "east", pressedDirection = "east" })
    spinEvents(p, events)
    if stepBegin == nil and p.motion == "walking" then
      stepBegin = tick
    end
    if stepBegin ~= nil then
      facingAtOffset[tick - stepBegin] = p.facing
      if tick - stepBegin == 7 then
        Assert.equal(p.fieldX, 6, "the step commits on the resolve tick")
        Assert.equal(p.motion, "idle")
      end
      if tick - stepBegin == 8 then
        Assert.equal(p.motion, "walking", "the next step begins as soon as the avatar is ready")
        Assert.equal(p.facing, "east")
        break
      end
    end
  end
  Assert.isTrue(stepBegin ~= nil, "the held direction onto the slide tile starts the spin-slide step")
  Assert.equal(events[1].kind .. ":" .. tostring(events[1].behavior), "start:64", "the held arrival still publishes the task start")
  Assert.deepEqual(
    { facingAtOffset[0], facingAtOffset[2], facingAtOffset[4], facingAtOffset[6] },
    { "east", "north", "west", "south" },
    "the countdown rotations land mid-step at +2/+4/+6"
  )
end

-- A player placed or left standing on a slide tile without a settled
-- arrival never starts the task: trying again every idle tick would loop
-- a blocked slide forever.
function T.a_player_standing_on_a_slide_tile_without_arriving_never_starts_a_spin()
  local p = player(spinMap({ ["5:4"] = SLIDE_EAST }), 5, 4, 2, "east")
  for _ = 1, 20 do
    p:updateFixed({})
  end
  Assert.isFalse(p:isForcedMoving(), "standing on a slide tile is not a settled arrival")
  Assert.isNil(p:takeSpinSlideEvents(), "no spin publishes without an arrival")
  Assert.equal(p.fieldX, 5)
end

return { tests = T }
