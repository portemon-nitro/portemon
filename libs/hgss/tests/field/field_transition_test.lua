-- FieldTransition tests freeze the project fade cadence, black-only swap,
-- input lock, completion event, and arrival suppression. Map protection is
-- owned by the runtime: the transition never pins or unpins maps, aborting a
-- failed transition never touches loader protection, and a commit fault
-- after the black-frame ownership transfer begins is fatal (no transition
-- rollback). The explicit door choreography facts (sourceKind, sourceDoor,
-- destinationDoor) determine the destination-egress predicate at its read
-- sites. The door choreography pins the
-- HGSS event order -- open-start, open-finished, player-step-start,
-- player-step-finished, close-start, close-finished -- with the fade
-- orthogonal where HGSS overlaps it: the ingress begins only after the
-- source door finished opening, the destination egress begins only after
-- the destination door finished opening, and the close begins only after
-- the egress movement finished. Door-kind warps with an unresolvable door
-- or ingress step, and egress steps without a terrain destination, are
-- data-contract failures and raise; a door-kind warp with NO door resolver
-- is a headless caller stating it has no door choreography and degrades to a
-- plain fade. Pre-commit failures abort to a coherent idle state; post-commit
-- faults propagate without pretending to roll back ownership. An
-- environment-mode destination whose generated metadata is still compiling
-- holds the field on the metadata wait instead of failing at start. The warp
-- kind is passed down from the trigger record -- the transition never re-reads
-- the permission grid to classify the warp tile.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local FieldCamera = require("libs.hgss.src.field.FieldCamera")
local FieldTransition = require("libs.hgss.src.transition.FieldTransition")
local FieldTransitionFade = require("libs.hgss.src.transition.FieldTransitionFade")
local FieldTransitionProfile = require("libs.hgss.src.transition.FieldTransitionProfile")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")
local WarpSystem = require("libs.hgss.src.transition.WarpSystem")

local T = {}

-- One host update carrying one fixed tick.
local function step(transition)
  transition:beginHostUpdate()
  local moved = transition:updateFixed()
  transition:updateSourceFrame()
  return moved
end

function T.standard_fade_uses_the_source_frame_recurrence()
  local fade = FieldTransitionFade.new({ direction = "out" })
  local coefficients = {}
  for _ = 1, 6 do
    coefficients[#coefficients + 1] = fade:updateSourceFrame()
  end
  Assert.deepEqual(coefficients, { 2, 5, 7, 10, 13, 16 })
  Assert.isTrue(fade:status().completed)
end

function T.standard_fade_out_holds_its_terminal_state_idempotently()
  local fade = FieldTransitionFade.new({ direction = "out" })
  for _ = 1, 6 do
    fade:updateSourceFrame()
  end
  Assert.equal(fade:status().coefficient, 16)
  Assert.isTrue(fade:status().completed)
  Assert.equal(fade:updateSourceFrame(), 16, "a completed outward fade must hold full black")
  Assert.equal(fade:updateSourceFrame(), 16, "a completed outward fade must stay idempotent")
  Assert.isTrue(fade:status().completed)
end

function T.standard_fade_in_uses_the_reversed_recurrence_and_holds_its_terminal_state()
  local fade = FieldTransitionFade.new({ direction = "in" })
  Assert.equal(fade:status().coefficient, 16, "an entry fade starts fully black")
  local coefficients = {}
  for _ = 1, 6 do
    coefficients[#coefficients + 1] = fade:updateSourceFrame()
  end
  Assert.deepEqual(coefficients, { 14, 11, 9, 6, 3, 0 })
  Assert.isTrue(fade:status().completed)
  Assert.equal(fade:updateSourceFrame(), 0, "a completed entry fade must hold fully revealed")
  Assert.equal(fade:updateSourceFrame(), 0, "a completed entry fade must stay idempotent")
  Assert.isTrue(fade:status().completed)
end

function T.transition_exposes_profile_presentation_state()
  local transition = FieldTransition.new({
    loader = {
      requestWarp = function()
        return true
      end,
    },
    prepare = function() end,
    commit = function() end,
  })
  Assert.equal(type(transition.presentationStatus), "function")
end

function T.fixed_updates_do_not_mutate_the_source_fade()
  local transition = FieldTransition.new({
    loader = {
      requestWarp = function()
        return true
      end,
    },
    resolveDestination = function()
      return { destinationMap = { mapId = 60 }, fieldX = 0, fieldZ = 0, surfaceId = 0, worldY = 0 }
    end,
    prepare = function() end,
    commit = function() end,
  })
  transition:start({ mapId = 61 }, { warp = { index = 0, destinationMapId = 60, destinationWarpId = 0 } }, "south")
  transition:updateFixed()
  Assert.equal(transition:presentationStatus().coefficient, 0)
  transition:updateSourceFrame()
  Assert.equal(transition:presentationStatus().coefficient, 2)
  transition:updateFixed()
  Assert.equal(transition:presentationStatus().coefficient, 2)
  transition:updateSourceFrame()
  Assert.equal(transition:presentationStatus().coefficient, 5)
end

local function recordingLoader()
  local protections = {}
  return {
    protections = protections,
    requestWarp = function()
      return true
    end,
    protectMap = function(_, mapId, protected)
      protections[#protections + 1] = { mapId, protected }
    end,
  }
end

local function destinationResult()
  return { destinationMap = { mapId = 60 }, fieldX = 0, fieldZ = 0, surfaceId = 0, worldY = 0 }
end

-- The source map stub: the transition receives the warp kind from the trigger
-- record and never reads the map's permission grid, so the stub is just a map
-- identity and the environment profile selection reads.
local function sourceMap(environment)
  return { mapId = 61, fieldData = { transitionEnvironment = environment or "outdoors" } }
end

local function advanceTo(transition, phase, maxTicks)
  for _ = 1, maxTicks do
    if transition.phase == phase then
      return
    end
    step(transition)
  end
  Assert.equal(transition.phase, phase)
end

function T.fades_loads_swaps_while_black_and_completes()
  local source = sourceMap()
  local destination = { mapId = 60 }
  local warp = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0 }
  local protections, prepares, commits = {}, {}, {}
  local loader = {
    protectMap = function(_, mapId, protected)
      protections[#protections + 1] = { mapId, protected }
    end,
    requestWarp = function()
      return true
    end,
  }
  local transition = FieldTransition.new({
    loader = loader,
    resolveDestination = function()
      return {
        destinationMap = destination,
        fieldX = 684,
        fieldZ = 393,
        surfaceId = 0,
        worldY = 0,
        suppression = { mapId = 60, fieldX = 684, fieldZ = 393 },
      }
    end,
    prepare = function(result, facing)
      prepares[#prepares + 1] = { result = result, facing = facing }
      return { payload = result.destinationMap }
    end,
    commit = function(result, facing, prepared)
      commits[#commits + 1] = { result = result, facing = facing, prepared = prepared }
    end,
  })

  transition:start(source, { warp = warp, transition = { mode = "fixed", profile = 0 } }, "south")
  Assert.equal(transition.phase, "fade_out")
  Assert.isTrue(transition.locked)
  local coefficients = {}
  for _ = 1, 6 do
    step(transition)
    coefficients[#coefficients + 1] = transition:presentationStatus().coefficient
  end

  Assert.deepEqual(coefficients, { 2, 5, 7, 10, 13, 16 })
  Assert.equal(transition.phase, "fade_out", "the fixed stage consumes completion on the following tick")
  Assert.equal(transition.fadeAlpha, 1)
  Assert.equal(#prepares, 0)
  Assert.equal(#commits, 0)

  transition:updateFixed()
  Assert.equal(transition.phase, "load_destination")
  Assert.equal(transition.fadeAlpha, 1)
  transition:updateSourceFrame()
  Assert.equal(transition:presentationStatus().coefficient, 16)

  step(transition)
  Assert.equal(transition.phase, "swap_map")
  Assert.equal(#prepares, 1)
  Assert.equal(prepares[1].facing, "south")
  Assert.equal(#commits, 0)

  step(transition)
  Assert.equal(transition.phase, "fade_in")
  Assert.equal(transition.fadeAlpha, 14 / 16)
  Assert.equal(transition:presentationStatus().coefficient, 14)
  Assert.equal(#commits, 1)
  Assert.equal(commits[1].facing, "south")
  Assert.equal(commits[1].prepared.payload.mapId, 60)

  local ticks = 0
  while transition.phase ~= "idle" and ticks < 16 do
    step(transition)
    ticks = ticks + 1
  end
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  Assert.equal(transition.fadeAlpha, 0)
  Assert.deepEqual(transition:consumeCompleted(), {
    sourceMapId = 61,
    destinationMapId = 60,
    sourceWarpId = 0,
  })
  Assert.isNil(transition:consumeCompleted())
  Assert.deepEqual(protections, {})
end

-- The default resolver is WarpSystem.resolveDestination: a transition built
-- without a custom resolver must resolve a scripted direct warp record (the
-- production wiring FieldRuntime relies on) through the moved branch. The
-- loader needs no protectMap surface: protection is not transition-owned.
function T.default_resolver_handles_direct_warp_records()
  local destination = {
    mapId = 60,
    coordinateOrigin = { x = 672, z = 384 },
    fieldData = { events = { warps = {} } },
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
    },
    terrain = TerrainSurface.new({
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
      },
    }),
  }
  local loader = {
    load = function()
      return destination
    end,
    requestWarp = function()
      return true
    end,
  }
  local transition = FieldTransition.new({
    loader = loader,
    prepare = function() end,
    commit = function() end,
  })
  transition:start(
    sourceMap(),
    { warp = { index = 0, destinationMapId = 60, destinationWarpId = 0, x = 688, z = 392, direct = true } },
    "south"
  )
  advanceTo(transition, "swap_map", 32)
  Assert.equal(transition.phase, "swap_map")
  Assert.equal(transition.resolution.fieldX, 688)
  Assert.equal(transition.resolution.fieldZ, 392)
  Assert.equal(transition.resolution.destinationWarp.direct, true)
  Assert.deepEqual(transition.suppression, { mapId = 60, fieldX = 688, fieldZ = 392 })
end

-- The saved dynamic destination of a 0x100 anchor, read once at transition
-- start: the destination map, its anchor warp event, and the arrival facing.
local function savedDynamicWarp(overrides)
  local record = {
    map = "MAP_CELADON_CONDOMINIUMS_1F",
    fieldX = 5,
    fieldZ = 3,
    warpId = 0,
    direction = "west",
  }
  for key, value in pairs(overrides or {}) do
    record[key] = value
  end
  return record
end

local function dynamicAnchorDestination()
  return {
    mapId = 60,
    mapSymbol = "MAP_CELADON_CONDOMINIUMS_1F",
    coordinateOrigin = { x = 672, z = 384 },
    fieldData = {
      transitionEnvironment = "building",
      events = {
        warps = {
          {
            index = 0,
            x = 700,
            z = 400,
            destinationMapId = 0xFFF,
            destinationWarpId = WarpSystem.DYNAMIC_WARP_SENTINEL,
            y = 0,
          },
        },
      },
    },
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
    },
    terrain = TerrainSurface.new({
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
      },
    }),
  }
end

local function dynamicAnchorTrigger(overrides)
  local trigger = {
    warp = {
      index = 1,
      x = 4,
      z = 14,
      destinationMapId = 0xFFF,
      destinationWarpId = WarpSystem.DYNAMIC_WARP_SENTINEL,
    },
  }
  for key, value in pairs(overrides or {}) do
    trigger[key] = value
  end
  return trigger
end

-- A dynamic-warp anchor arrives where the saved destination points: the
-- destination map's anchor warp event is the arrival tile, and the saved
-- direction is the facing the arrival player is created with -- the source
-- copies LocalFieldData.dynamicWarp wholesale and creates the player from its
-- direction, so the trigger-derived facing never wins.
function T.dynamic_anchor_arrival_uses_the_saved_destination()
  local destination = dynamicAnchorDestination()
  local loader = {
    load = function(_, destinationMap)
      Assert.equal(destinationMap, "MAP_CELADON_CONDOMINIUMS_1F", "the saved destination names the map")
      return destination
    end,
    requestWarp = function()
      return true
    end,
  }
  local prepares, commits = {}, {}
  local transition = FieldTransition.new({
    loader = loader,
    dynamicWarp = function()
      return savedDynamicWarp()
    end,
    prepare = function(result, facing)
      prepares[#prepares + 1] = { result = result, facing = facing }
      return {}
    end,
    commit = function(result, facing)
      commits[#commits + 1] = { result = result, facing = facing }
    end,
  })
  transition:start(sourceMap(), dynamicAnchorTrigger(), "south")
  advanceTo(transition, "swap_map", 32)
  Assert.equal(transition.resolution.fieldX, 700)
  Assert.equal(transition.resolution.fieldZ, 400)
  Assert.equal(transition.resolution.destinationMap, destination)
  Assert.equal(transition.resolution.destinationWarp.index, 0, "the saved warp event is the arrival anchor")
  Assert.equal(transition.resolution.facing, "west")
  Assert.equal(prepares[1].facing, "west", "the saved direction is the arrival facing")
  local ticks = 0
  while transition.phase ~= "idle" and ticks < 32 do
    step(transition)
    ticks = ticks + 1
  end
  Assert.equal(transition.phase, "idle", "a dynamic arrival finishes like any other warp")
  Assert.equal(commits[1].facing, "west")
  Assert.deepEqual(transition:consumeCompleted(), {
    sourceMapId = 61,
    destinationMapId = 60,
    sourceWarpId = 1,
  })
end

-- Environment profile selection runs before destination resolution, so an
-- anchor must ask the loader about the map the saved record names: the 0xFFF
-- header it was triggered with names no map and selects no environment pair.
function T.dynamic_anchor_environment_profile_uses_the_saved_destination_map()
  local destination = dynamicAnchorDestination()
  local asked = {}
  local loader = {
    load = function(_, destinationMap)
      Assert.equal(destinationMap, destination.mapSymbol, "the saved destination names the map")
      return destination
    end,
    requestWarp = function()
      return true
    end,
    requestTransitionEnvironment = function(_, mapId)
      asked[#asked + 1] = mapId
      return true, destination.fieldData.transitionEnvironment
    end,
  }
  local transition = FieldTransition.new({
    loader = loader,
    dynamicWarp = function()
      return savedDynamicWarp()
    end,
    prepare = function()
      return {}
    end,
    commit = function() end,
  })
  transition:start(sourceMap("outdoors"), dynamicAnchorTrigger({ transition = { mode = "environment" } }), "south")
  Assert.deepEqual(asked, { "MAP_CELADON_CONDOMINIUMS_1F" }, "profile selection asks for the saved map, never 4095")
  Assert.equal(
    transition.profileId,
    FieldTransitionProfile.selectEnvironment("outdoors", destination.fieldData.transitionEnvironment),
    "the outdoors -> building pair selects the indoor profile"
  )
  advanceTo(transition, "swap_map", 32)
  Assert.equal(transition.resolution.fieldX, 700, "the saved destination still resolves its anchor tile")
end

-- A script-selected destination can still be compiling when its exit
-- triggers. The transition demands its environment metadata instead of reading
-- a not-yet-published record: the field stays locked with no map commit until
-- the loader publishes it, then the profile is selected and the start
-- choreography runs exactly once.
function T.cold_dynamic_destination_waits_for_its_environment_metadata()
  local destination = dynamicAnchorDestination()
  local published = false
  local asked, starts, prepares, commits = {}, 0, 0, 0
  local loader = {
    load = function()
      return destination
    end,
    requestWarp = function()
      return true
    end,
    requestTransitionEnvironment = function(_, mapId)
      asked[#asked + 1] = mapId
      if not published then
        return false
      end
      return true, destination.fieldData.transitionEnvironment
    end,
  }
  local transition = FieldTransition.new({
    loader = loader,
    dynamicWarp = function()
      return savedDynamicWarp()
    end,
    onStart = function()
      starts = starts + 1
    end,
    prepare = function()
      prepares = prepares + 1
      return {}
    end,
    commit = function()
      commits = commits + 1
    end,
  })
  transition:start(sourceMap("outdoors"), dynamicAnchorTrigger({ transition = { mode = "environment" } }), "south")
  Assert.deepEqual(asked, { "MAP_CELADON_CONDOMINIUMS_1F" }, "the pending demand names the saved destination map")
  Assert.equal(transition.phase, "await_destination_environment", "a cold destination holds the metadata wait")
  Assert.isTrue(transition.locked, "the metadata wait locks the field")
  Assert.isNil(transition.profileId, "no profile is guessed before its metadata publishes")
  Assert.equal(starts, 0, "the start callback waits for the selected profile")
  step(transition)
  Assert.equal(transition.phase, "await_destination_environment", "the wait persists until the record publishes")
  Assert.equal(commits, 0, "a pending metadata demand never commits a map")
  published = true
  step(transition)
  Assert.equal(
    transition.profileId,
    FieldTransitionProfile.selectEnvironment("outdoors", destination.fieldData.transitionEnvironment),
    "publication selects the environment profile"
  )
  Assert.equal(starts, 1, "the start callback runs once the profile is selected")
  advanceTo(transition, "idle", 64)
  Assert.equal(prepares, 1, "the destination prepares exactly once")
  Assert.equal(commits, 1, "the destination commits exactly once")
end

-- An environment-mode anchor with no established destination is an attributed
-- abort at profile selection: the transition never demands metadata for the
-- 0xFFF sentinel header and never begins its choreography.
function T.environment_anchor_without_a_saved_destination_aborts_before_the_wait()
  local loader = {
    requestWarp = function()
      return true
    end,
    requestTransitionEnvironment = function()
      error("an unset dynamic destination must not demand metadata")
    end,
  }
  local transition = FieldTransition.new({
    loader = loader,
    prepare = function()
      error("an unresolved dynamic destination must not prepare")
    end,
    commit = function()
      error("an unresolved dynamic destination must not commit")
    end,
  })
  transition:start(sourceMap(), dynamicAnchorTrigger({ transition = { mode = "environment" } }), "south")
  Assert.equal(transition.phase, "idle", "the missing destination aborts coherently")
  Assert.isFalse(transition.locked)
  local err = transition.error
  Assert.isTrue(Errors.is(err), "expected structured error")
  Assert.equal(assert(err).code, "FIELD_DYNAMIC_WARP_UNSET")
  Assert.equal(assert(err).context.sourceMapId, 61)
  Assert.equal(assert(err).context.sourceWarpId, 1)
end

-- The saved arrival facing becomes the transition's destination facing once
-- resolution finishes: prepare, commit, and the profile enter hook read the one
-- value, so a trigger-derived destination facing never overwrites it.
function T.the_saved_arrival_facing_wins_over_the_trigger_destination_facing()
  local destination = dynamicAnchorDestination()
  local loader = {
    load = function()
      return destination
    end,
    requestWarp = function()
      return true
    end,
  }
  local prepares, commits, entered = {}, {}, {}
  local transition
  transition = FieldTransition.new({
    loader = loader,
    dynamicWarp = function()
      return savedDynamicWarp()
    end,
    onProfile = function(_, phase)
      if phase == "enter" then
        entered[#entered + 1] = transition.destinationFacing
      end
    end,
    prepare = function(_, facing)
      prepares[#prepares + 1] = facing
      return {}
    end,
    commit = function(_, facing)
      commits[#commits + 1] = facing
    end,
  })
  transition:start(
    sourceMap(),
    dynamicAnchorTrigger({ destinationFacing = "east", transition = { mode = "fixed", profile = 0 } }),
    "south"
  )
  Assert.equal(transition.destinationFacing, "east", "the trigger facing holds until the destination resolves")
  advanceTo(transition, "idle", 32)
  Assert.equal(transition.phase, "idle", "the fixed-profile dynamic arrival completes")
  Assert.equal(transition.destinationFacing, "west", "the saved direction is the arrival facing")
  Assert.deepEqual(prepares, { "west" }, "the prepared player is created with the saved direction")
  Assert.deepEqual(commits, { "west" }, "the commit receives the saved direction")
  Assert.deepEqual(entered, { "west" }, "the enter profile hook reads the saved direction")
end

-- The posed player the panel spin drives: the spin needs facing, a numeric
-- height, and the quarter-turn it applies.
local function posedPlayer(facing)
  return {
    facing = facing,
    worldY = 0,
    turn = function(self, direction)
      self.facing = direction
    end,
  }
end

-- The panel departure spin turns the live player before the swap, but the
-- source entrance direction is the trigger-time facing the source records
-- when the warp triggers (FieldSystem_MapConnection calls
-- PlayerAvatar_GetFacingDirection). Resolution carries that snapshot, so the
-- arrival facing is unaffected by the spin.
function T.panel_departure_spin_keeps_the_trigger_time_source_facing()
  local destination = dynamicAnchorDestination()
  local player = posedPlayer("south")
  local loader = {
    load = function()
      return destination
    end,
    requestWarp = function()
      return true
    end,
  }
  local prepares, commits, spunFacingAtCommit = {}, {}, nil
  local transition
  transition = FieldTransition.new({
    loader = loader,
    player = player,
    dynamicWarp = function()
      return savedDynamicWarp({ direction = "east" })
    end,
    prepare = function(_, facing)
      prepares[#prepares + 1] = facing
      return { player = posedPlayer(facing) }
    end,
    commit = function(_, facing, prepared)
      commits[#commits + 1] = facing
      spunFacingAtCommit = player.facing
      transition.player = prepared.player
    end,
  })
  transition:start(sourceMap(), dynamicAnchorTrigger(), "south")
  advanceTo(transition, "swap_map", 64)
  Assert.equal(player.facing, "west", "the departure spin turned the live player a quarter turn per beat")
  Assert.equal(transition.resolution.sourceFacing, "south", "resolution keeps the trigger-time source facing")
  Assert.equal(transition.destinationFacing, "east", "the saved direction is the arrival facing")
  step(transition)
  Assert.equal(spunFacingAtCommit, "west", "the commit runs after the departure spin")
  Assert.deepEqual(prepares, { "east" })
  Assert.deepEqual(commits, { "east" }, "the commit receives the saved arrival facing")
  advanceTo(transition, "idle", 64)
  Assert.equal(transition.phase, "idle", "the panel arrival completes")
end

-- An anchor with no established destination is an attributed abort: the
-- transition never loads the sentinel header as a map and never commits.
function T.dynamic_anchor_without_a_saved_destination_aborts_before_the_swap()
  local loader = {
    load = function()
      error("an unset dynamic destination must not load a map")
    end,
    requestWarp = function()
      return true
    end,
  }
  local commits = 0
  local transition = FieldTransition.new({
    loader = loader,
    prepare = function() end,
    commit = function()
      commits = commits + 1
    end,
  })
  transition:start(sourceMap(), dynamicAnchorTrigger(), "south")
  advanceTo(transition, "load_destination", 32)
  step(transition)
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  Assert.equal(commits, 0, "an unresolved dynamic destination never swaps the map")
  local err = transition.error
  Assert.isTrue(Errors.is(err), "expected structured error")
  Assert.equal(assert(err).code, "FIELD_DYNAMIC_WARP_UNSET")
  Assert.equal(assert(err).context.sourceMapId, 61)
  Assert.equal(assert(err).context.sourceWarpId, 1)
end

-- A pending destination demand holds the covered transition: the source
-- stays authoritative and input stays locked while compilation continues,
-- and readiness runs the existing resolution/preparation/commit exactly
-- once. A demand failure uses the existing abort path.
function T.pending_destination_demand_holds_the_cover_until_ready()
  local gate = "pending"
  local prepares, commits = {}, {}
  local loader = {
    requestWarp = function()
      if gate == "pending" then
        return false
      end
      if gate == "error" then
        return false, "destination closure failed"
      end
      return true
    end,
  }
  local transition = FieldTransition.new({
    loader = loader,
    resolveDestination = function()
      return {
        destinationMap = { mapId = 60 },
        fieldX = 684,
        fieldZ = 393,
        surfaceId = 0,
        worldY = 0,
        suppression = { mapId = 60, fieldX = 684, fieldZ = 393 },
      }
    end,
    prepare = function(result)
      prepares[#prepares + 1] = result
      return {}
    end,
    commit = function(result, facing)
      commits[#commits + 1] = { result = result, facing = facing }
    end,
  })
  transition:start(
    sourceMap(),
    { warp = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  advanceTo(transition, "load_destination", 32)
  for _ = 1, 10 do
    step(transition)
    Assert.equal(transition.phase, "load_destination", "pending demand holds the covered transition")
    Assert.isTrue(transition.locked, "input stays locked while the destination compiles")
  end
  Assert.deepEqual(prepares, {}, "no preparation runs while the destination is pending")
  Assert.deepEqual(commits, {}, "no commit runs while the destination is pending")
  gate = "ready"
  advanceTo(transition, "idle", 32)
  Assert.equal(#prepares, 1, "readiness runs existing preparation exactly once")
  Assert.equal(#commits, 1, "readiness commits exactly once")
end

function T.destination_demand_failure_aborts_with_source_ownership()
  local transition = FieldTransition.new({
    loader = {
      requestWarp = function()
        return false, "destination closure failed"
      end,
    },
    resolveDestination = function()
      error("resolution must not run before demand readiness", 0)
    end,
    prepare = function()
      error("preparation must not run before demand readiness", 0)
    end,
    commit = function()
      error("commit must not run before demand readiness", 0)
    end,
  })
  transition:start(
    sourceMap(),
    { warp = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  advanceTo(transition, "idle", 32)
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  Assert.equal(tostring(transition.error), "destination closure failed")
  Assert.isNil(transition.sourceMap, "aborted demand keeps no source reference")
  Assert.deepEqual(transition.warpContext, {
    sourceMapId = 61,
    sourceWarpId = 0,
    destinationMapId = 60,
    destinationWarpId = 0,
  })
end

-- A failed resolution aborts to a coherent idle state: unlocked, source
-- state cleared, and the error recorded separately. Loader protection is
-- never touched, so an aborted transition can never release the current
-- source map's runtime-owned protection. A later start must run a full
-- transition to completion.
function T.resolve_failure_aborts_and_a_second_transition_succeeds()
  local loader = recordingLoader()
  local failures = 1
  local transition = FieldTransition.new({
    loader = loader,
    resolveDestination = function()
      if failures > 0 then
        failures = failures - 1
        error("resolve failed", 0)
      end
      return destinationResult()
    end,
    prepare = function() end,
    commit = function() end,
  })

  transition:start(
    sourceMap(),
    { warp = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  advanceTo(transition, "idle", 32)
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  Assert.equal(transition.fadeAlpha, 0)
  Assert.equal(tostring(transition.error), "resolve failed")
  Assert.isNil(transition.sourceMap)
  Assert.isNil(transition.sourceWarp)
  Assert.isNil(transition.resolution)
  Assert.isNil(transition:consumeCompleted())
  Assert.deepEqual(loader.protections, {}, "an aborted transition never touches map protection")

  transition:start(
    sourceMap(),
    { warp = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  advanceTo(transition, "idle", 32)
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  Assert.isNil(transition.error)
  Assert.deepEqual(transition:consumeCompleted(), {
    sourceMapId = 61,
    destinationMapId = 60,
    sourceWarpId = 0,
  })
  Assert.deepEqual(loader.protections, {})
end

-- A failed prepare aborts the same way: destination player/camera
-- construction is fallible preparation that must run while the source map
-- remains the authoritative current map, so a failure leaves source
-- protection untouched and records the error.
function T.prepare_failure_aborts_with_source_protection_untouched()
  local loader = recordingLoader()
  local transition = FieldTransition.new({
    loader = loader,
    resolveDestination = destinationResult,
    prepare = function()
      error("prepare failed", 0)
    end,
    commit = function() end,
  })
  transition:start(
    sourceMap(),
    { warp = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  advanceTo(transition, "idle", 32)
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  Assert.equal(tostring(transition.error), "prepare failed")
  Assert.isNil(transition.resolution)
  Assert.deepEqual(loader.protections, {})
end

function T.preparation_failure_disposes_transition_owned_resources()
  local releases = 0
  local staged = {
    release = function()
      releases = releases + 1
    end,
  }
  local disposedResolution
  local disposedPrepared
  local transition = FieldTransition.new({
    loader = recordingLoader(),
    resolveDestination = function()
      return {
        destinationMap = { mapId = 60 },
        fieldX = 0,
        fieldZ = 0,
        surfaceId = 0,
        worldY = 0,
        physical = { coverage = staged, replacement = true, state = "prepared" },
      }
    end,
    prepare = function()
      error("destination preparation failed", 0)
    end,
    disposePrepared = function(resolution, prepared)
      disposedResolution = resolution
      disposedPrepared = prepared
      resolution.physical.coverage:release()
      resolution.physical.state = "released"
    end,
    commit = function()
      error("preparation failure must not commit", 0)
    end,
  })

  transition:start(sourceMap(), { warp = { index = 0, destinationMapId = 60, destinationWarpId = 0 } }, "south")
  advanceTo(transition, "idle", 32)

  Assert.equal(releases, 1)
  Assert.notNil(disposedResolution)
  Assert.isNil(disposedPrepared)
  Assert.equal(transition.phase, "idle")
  Assert.equal(tostring(transition.error), "destination preparation failed")
end

-- A fault inside the commit (the irreversible black-frame ownership
-- transfer) is a fatal programming error: it propagates out of updateFixed
-- and the transition does not pretend to roll back arbitrary partially
-- mutated game state by aborting to idle.
function T.commit_fault_propagates_as_fatal()
  local loader = recordingLoader()
  local transition = FieldTransition.new({
    loader = loader,
    resolveDestination = destinationResult,
    prepare = function() end,
    commit = function()
      error("commit failed", 0)
    end,
  })
  transition:start(
    sourceMap(),
    { warp = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  advanceTo(transition, "swap_map", 32)
  Assert.equal(transition.phase, "swap_map")
  local ok, err = pcall(transition.updateFixed, transition)
  Assert.isFalse(ok)
  Assert.equal(tostring(err), "commit failed")
  Assert.equal(transition.phase, "swap_map")
  Assert.isNil(transition.error, "commit faults are not transition errors")
  Assert.deepEqual(loader.protections, {})
end

-- The failed-warp context is recorded with the error: the destination and
-- source ids survive the abort for diagnostics, separate from live state.
function T.abort_records_the_failed_warp_context()
  local loader = recordingLoader()
  local transition = FieldTransition.new({
    loader = loader,
    resolveDestination = function()
      error("resolve failed", 0)
    end,
    prepare = function() end,
    commit = function() end,
  })
  transition:start(
    sourceMap(),
    { warp = { index = 4, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 2 } },
    "south"
  )
  advanceTo(transition, "idle", 32)
  Assert.equal(transition.phase, "idle")
  Assert.deepEqual(transition.warpContext, {
    sourceMapId = 61,
    sourceWarpId = 4,
    destinationMapId = 60,
    destinationWarpId = 2,
  })
end
-- ---- door source/destination choreography ----

-- A door handle stub with the MapDoor contract: `instance` present for
-- animated doors (the transition waits on their clips), absent for static
-- ones (nothing to wait for). `advance(ticks)` simulates the session
-- advancing the scene's animated instances: an open or close clip lasts
-- `frames` ticks, and isFinished() reports false while it runs, true once
-- it reaches its end, and nil for a static door. Every clip event lands in
-- `events`, and in `trace` when one is shared across stubs.
local function doorStub(opts)
  opts = opts or {}
  local door = {
    instance = opts.animated ~= false and {} or nil,
    frames = opts.frames or 8,
    opened = 0,
    closed = 0,
    events = {},
    trace = opts.trace,
    role = nil,
    remaining = 0,
  }
  local function record(self, event)
    self.events[#self.events + 1] = event
    if self.trace then
      self.trace[#self.trace + 1] = event
    end
  end
  function door:open()
    self.opened = self.opened + 1
    if not self.instance then
      return
    end
    record(self, "open-start")
    self.role = "door.open"
    self.remaining = self.frames
  end
  function door:close()
    self.closed = self.closed + 1
    if not self.instance then
      return
    end
    record(self, "close-start")
    self.role = "door.close"
    self.remaining = self.frames
  end
  function door:advance(ticks)
    for _ = 1, ticks do
      if self.remaining > 0 then
        self.remaining = self.remaining - 1
        if self.remaining == 0 then
          record(self, self.role == "door.open" and "open-finished" or "close-finished")
        end
      end
    end
  end
  function door:isFinished()
    if not self.instance or not self.role then
      return nil
    end
    return self.remaining == 0
  end
  return door
end

-- A player stub with the locomotion contract the choreography drives:
-- scriptedStep begins a scripted walk lasting `stepTicks` ticks, updateFixed
-- advances it and reports the commit like FieldPlayer (true only on the
-- final tick), and the step start/finish land in `trace` when shared.
-- `stepTicks` may be a number or a per-step list (e.g. a short ingress and
-- a long egress), so a test can stretch only the step it is probing.
local function stubPlayer(opts)
  opts = opts or {}
  local p = {
    motion = "idle",
    facing = "south",
    steps = {},
    kinds = {},
    updates = 0,
    stepTicks = opts.stepTicks or 8,
    remaining = 0,
    trace = opts.trace,
    scriptedStep = function(self, direction, traversalKind)
      assert(self.motion == "idle", "cannot begin a scripted step while walking")
      self.steps[#self.steps + 1] = direction
      self.kinds[#self.kinds + 1] = traversalKind or "walk"
      local duration = self.stepTicks
      if type(duration) == "table" then
        duration = duration[#self.steps] or duration[#duration]
      end
      self.remaining = duration
      self.motion = "walking"
      self.facing = direction
      if self.trace then
        self.trace[#self.trace + 1] = "step-start"
      end
      return true
    end,
    beginTransitionStep = function(self, direction)
      return self:scriptedStep(direction)
    end,
    updateFixed = function(self)
      assert(self.motion == "walking", "the choreography advances a moving player")
      self.updates = self.updates + 1
      self.remaining = self.remaining - 1
      if self.remaining <= 0 then
        self.motion = "idle"
        self.remaining = 0
        if self.trace then
          self.trace[#self.trace + 1] = "step-finished"
        end
        return true
      end
      return false
    end,
  }
  return p
end

-- A choreography transition over stub maps: `opts.kind` is the trigger
-- classification passed down at start ("door" by default); `opts.doorAt`
-- resolves source/destination doors (nil for stair warps, which carry no
-- doors); playSound records the stair sound; the resolution carries a
-- coordinate suppression token.
local function transitionFixture(opts)
  opts = opts or {}
  local source = sourceMap()
  local destination = { mapId = 60 }
  local loader = opts.loader
    or {
      load = function()
        return destination
      end,
      protectMap = function() end,
      requestWarp = function()
        return true
      end,
    }
  local swaps = {}
  local sounds = {}
  local transition = FieldTransition.new({
    loader = loader,
    doorAt = opts.doorAt,
    onStart = opts.onStart,
    follower = opts.follower,
    playSound = function(soundId)
      sounds[#sounds + 1] = soundId
    end,
    resolveDestination = function()
      return {
        destinationMap = destination,
        destinationWarp = { x = 684, z = 393 },
        fieldX = 684,
        fieldZ = 393,
        surfaceId = 0,
        worldY = 0,
        suppression = { mapId = 60, fieldX = 684, fieldZ = 393 },
      }
    end,
    prepare = function(result)
      return result
    end,
    commit = function(result, facing)
      swaps[#swaps + 1] = { result = result, facing = facing }
    end,
  })
  if opts.player then
    transition.player = opts.player
  end
  return transition, source, destination, swaps, sounds
end

-- One choreography tick: the transition advances first, then the door
-- stubs' clips advance -- mirroring the session, which advances the
-- transition and then the scene's animated instances.
local function tick(transition, doors)
  step(transition)
  for _, door in ipairs(doors or {}) do
    door:advance(1)
  end
end

-- Advance the choreography until `predicate` holds or the tick budget runs
-- out; asserts the budget did not.
local function runUntil(transition, doors, predicate, maxTicks)
  local ticks = 0
  while not predicate() and ticks < maxTicks do
    tick(transition, doors)
    ticks = ticks + 1
  end
  Assert.isTrue(predicate(), "the choreography reaches the awaited state within the tick budget")
end

local DOOR_WARP = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0, y = 0 }

-- The warp trigger record the session hands to the transition: the classified
-- kind plus the warp. A plain fade passes kind nil ({ warp = warp }).
local function makeTrigger(kind, warp)
  return { kind = kind, warp = warp }
end

-- The full door warp as the review's ordered event trace: open-start,
-- open-finished, player-step-start, player-step-finished, close-start,
-- close-finished -- in that order on each side, with the swap between the
-- two sides and the fade orthogonal.
function T.door_choreography_runs_the_hgss_event_order()
  local trace = {}
  local sourceDoor = doorStub({ trace = trace })
  local destinationDoor = doorStub({ trace = trace })
  local player = stubPlayer({ trace = trace })
  local transition
  local source
  transition, source = transitionFixture({
    doorAt = function(runtimeMap)
      if runtimeMap == source then
        return sourceDoor
      end
      return destinationDoor
    end,
    player = player,
  })
  transition:start(source, makeTrigger("door", DOOR_WARP), "south")
  runUntil(transition, { sourceDoor, destinationDoor }, function()
    return transition.phase == "idle"
  end, 300)
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  local observedTrace = table.concat(trace, ",")
  Assert.equal(
    observedTrace,
    "open-start,open-finished,step-start,step-finished,"
      .. "open-start,open-finished,step-start,step-finished,"
      .. "close-start,close-finished",
    "the door choreography follows the HGSS event order (got: " .. observedTrace .. ")"
  )
end

function T.source_door_waits_for_the_open_before_the_ingress()
  local sourceDoor = doorStub()
  local player = stubPlayer()
  local transition
  local source
  local swaps
  local _
  transition, source, _, swaps = transitionFixture({
    doorAt = function(runtimeMap, _, _)
      if runtimeMap == source then
        return sourceDoor
      end
      return nil
    end,
    player = player,
  })
  transition:start(source, makeTrigger("door", DOOR_WARP), "south")
  Assert.equal(transition.phase, "fade_out")
  Assert.isTrue(transition.locked)
  Assert.equal(transition.sourceKind, "door")
  Assert.equal(transition.sourceDoor, sourceDoor)
  Assert.isNil(transition.destinationDoor, "the destination door is not resolved before load")
  Assert.equal(sourceDoor.opened, 1, "the source door opens at transition start")
  Assert.equal(sourceDoor.closed, 0, "the source door never closes on the source side")
  Assert.equal(#player.steps, 0, "the ingress waits for the door to finish opening")
  Assert.equal(player.motion, "idle")
  Assert.isNil(transition.destinationChoreo, "egress need is decided at load")

  -- The opening clip and ingress remain visible before the fade begins.
  for _ = 1, sourceDoor.frames do
    Assert.isFalse(step(transition), "the open wait reports no locomotion")
    sourceDoor:advance(1)
    Assert.equal(transition.phase, "fade_out")
    Assert.equal(transition.fadeAlpha, 0, "the source fade waits for the door opening and ingress")
    Assert.equal(#player.steps, 0, "the player does not step while the door opens")
    Assert.equal(player.updates, 0)
  end
  Assert.equal(sourceDoor.events[#sourceDoor.events], "open-finished", "the opening clip reached its end")
  Assert.equal(transition.fadeAlpha, 0, "the source remains visible before ingress")

  step(transition)
  Assert.deepEqual(player.steps, { "north" }, "the ingress begins only after the door finished opening")
  Assert.equal(player.motion, "walking")
  Assert.equal(transition.fadeAlpha, 0, "the ingress begins before the source fade")

  local walkingTicks = 0
  while player.motion == "walking" and walkingTicks < 64 do
    Assert.isTrue(step(transition), "a walking tick reports locomotion")
    sourceDoor:advance(1)
    walkingTicks = walkingTicks + 1
  end
  Assert.equal(walkingTicks, player.stepTicks, "the ingress walks a full step")

  -- The swap waits for the completed ingress at full black.
  runUntil(transition, { sourceDoor }, function()
    return transition.phase == "swap_map"
  end, 200)
  Assert.equal(transition.fadeAlpha, 1, "the map swaps only at full black")
  Assert.equal(player.motion, "idle", "the ingress finished before the swap")
  Assert.equal(#swaps, 0, "no swap before the choreography completes")
  step(transition)
  Assert.isTrue(transition.sourceKind == "door" or transition.destinationDoor ~= nil, "a door source always egresses")
  step(transition)
  Assert.equal(transition.phase, "fade_in")
  Assert.equal(#swaps, 1)
  Assert.equal(swaps[1].facing, "south")

  runUntil(transition, {}, function()
    return transition.phase == "idle"
  end, 200)
  Assert.isFalse(transition.locked)
  Assert.isNil(transition.sourceDoor)
  Assert.equal(sourceDoor.closed, 0, "the source door never closes; the map is discarded")
  Assert.deepEqual(
    player.steps,
    { "north", "south" },
    "the destination egress walks off the anchor even without a door"
  )
  Assert.equal(player.updates, 2 * player.stepTicks, "both scripted steps walk to completion")
  Assert.notNil(transition:consumeCompleted())
end

function T.door_choreography_requires_a_player_for_ingress()
  local sourceDoor = doorStub()
  local transition, source = transitionFixture({
    doorAt = function(runtimeMap)
      return runtimeMap.mapId == 61 and sourceDoor or nil
    end,
  })
  transition:start(source, makeTrigger("door", DOOR_WARP), "north")
  for _ = 1, sourceDoor.frames do
    step(transition)
    sourceDoor:advance(1)
  end

  local ok, err = pcall(step, transition)
  Assert.isFalse(ok, "a door ingress cannot run without a player")
  Assert.isTrue(tostring(err):find("door ingress player required", 1, true) ~= nil)
end

function T.destination_door_waits_for_the_open_then_the_egress_then_closes()
  -- The destination sequence is fully ordered: the door opens at the swap,
  -- the egress begins only after the opening finished, the close begins
  -- only after the egress movement finished (not at the end of the
  -- fade-in), and the close completion gates the unlock. The egress step
  -- is made longer than the fade-in so the close-vs-movement ordering is
  -- observable even when the movement outlasts the fade.
  local sourceDoor = doorStub()
  local destinationDoor = doorStub()
  -- A short ingress (so the current implementation reaches the swap at
  -- rest) and an egress longer than the fade-in, so the close-vs-movement
  -- ordering is observable even when the movement outlasts the fade.
  local player = stubPlayer({ stepTicks = { 8, 30 } })
  local transition
  local source
  transition, source = transitionFixture({
    doorAt = function(runtimeMap)
      if runtimeMap == source then
        return sourceDoor
      end
      return destinationDoor
    end,
    player = player,
  })
  transition:start(source, makeTrigger("door", DOOR_WARP), "south")
  runUntil(transition, { sourceDoor, destinationDoor }, function()
    return transition.phase == "swap_map"
  end, 200)
  Assert.equal(transition.destinationDoor, destinationDoor, "the destination door is resolved at load")
  step(transition)
  Assert.equal(transition.phase, "fade_in")
  Assert.equal(destinationDoor.opened, 1, "the destination door opens at the swap")
  Assert.equal(#player.steps, 1, "the egress waits for the destination door to finish opening")
  Assert.equal(player.motion, "idle")

  for _ = 1, destinationDoor.frames do
    tick(transition, { sourceDoor, destinationDoor })
    Assert.equal(#player.steps, 1, "the egress still waits while the door opens")
  end
  Assert.equal(
    destinationDoor.events[#destinationDoor.events],
    "open-finished",
    "the destination opening reached its end"
  )

  tick(transition, { sourceDoor, destinationDoor })
  Assert.deepEqual(player.steps, { "north", "south" }, "the egress begins after the destination door finished opening")
  Assert.equal(player.motion, "walking")

  -- The movement outlasts the fade-in: the close must still wait for it.
  runUntil(transition, { sourceDoor, destinationDoor }, function()
    return transition.fadeAlpha == 0
  end, 100)
  Assert.equal(player.motion, "walking", "the egress movement outlasts the fade-in")
  Assert.equal(destinationDoor.closed, 0, "the close waits for the egress movement, not the fade")

  runUntil(transition, { sourceDoor, destinationDoor }, function()
    return destinationDoor.closed == 1
  end, 100)
  Assert.equal(player.motion, "idle", "the close begins only after the egress movement finished")
  Assert.equal(transition.phase, "choreo_hold", "the close completion gates the unlock")
  Assert.isTrue(transition.locked, "input stays locked while the door closes")

  for _ = 1, destinationDoor.frames - 1 do
    tick(transition, { sourceDoor, destinationDoor })
    Assert.equal(transition.phase, "choreo_hold", "the unlock waits for the close animation")
  end
  tick(transition, { sourceDoor, destinationDoor })
  Assert.equal(destinationDoor.events[#destinationDoor.events], "close-finished", "the closing clip reached its end")
  tick(transition, { sourceDoor, destinationDoor })
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  Assert.notNil(transition:consumeCompleted())
end

function T.destination_door_alone_activates_the_choreography()
  -- The Elm Lab exit pattern: the source warp tile is an entrance (101), not
  -- a door, but the destination tile resolves a door -- the choreography
  -- activates at load and the destination sequence still runs in order.
  local destinationDoor = doorStub()
  local player = stubPlayer()
  local transition
  local source
  transition, source = transitionFixture({
    kind = "directional",
    doorAt = function(runtimeMap)
      if runtimeMap == source then
        return nil
      end
      return destinationDoor
    end,
    player = player,
  })
  transition:start(source, makeTrigger("directional", DOOR_WARP), "south")
  Assert.equal(transition.sourceKind, "directional", "an entrance source is not a door")
  Assert.equal(#player.steps, 0, "no ingress step without a source door")
  runUntil(transition, { destinationDoor }, function()
    return transition.phase == "swap_map"
  end, 100)
  Assert.equal(transition.fadeAlpha, 1)
  step(transition)
  Assert.equal(transition.phase, "fade_in")
  Assert.equal(destinationDoor.opened, 1, "the destination door opens at the swap")
  Assert.equal(#player.steps, 0, "the egress waits for the destination door to finish opening")
  Assert.equal(player.motion, "idle")

  for _ = 1, destinationDoor.frames do
    tick(transition, { destinationDoor })
    Assert.equal(#player.steps, 0, "the egress still waits while the door opens")
  end
  tick(transition, { destinationDoor })
  Assert.deepEqual(player.steps, { "south" }, "the egress begins after the door finished opening")

  runUntil(transition, { destinationDoor }, function()
    return transition.phase == "idle"
  end, 100)
  Assert.equal(destinationDoor.closed, 1, "the door closes after the egress")
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  Assert.notNil(transition:consumeCompleted())
end

function T.static_destination_door_does_not_block_the_unlock()
  local sourceDoor = doorStub()
  local staticDoor = doorStub({ animated = false })
  -- A short ingress and an egress longer than the fade-in, so the
  -- close-vs-movement ordering is observable for the static door too.
  local player = stubPlayer({ stepTicks = { 8, 30 } })
  local transition
  local source
  transition, source = transitionFixture({
    doorAt = function(runtimeMap)
      if runtimeMap == source then
        return sourceDoor
      end
      return staticDoor
    end,
    player = player,
  })
  transition:start(source, makeTrigger("door", DOOR_WARP), "south")
  runUntil(transition, { sourceDoor }, function()
    return transition.phase == "swap_map"
  end, 200)
  step(transition)
  Assert.equal(transition.phase, "fade_in")
  -- A static door (no animation) has nothing to wait for: the egress begins
  -- at the swap.
  Assert.deepEqual(player.steps, { "north", "south" }, "the egress begins at the swap for a static door")

  runUntil(transition, {}, function()
    return transition.fadeAlpha == 0
  end, 100)
  Assert.equal(player.motion, "walking", "the egress movement outlasts the fade-in")
  Assert.equal(staticDoor.closed, 0, "the close waits for the egress movement, not the fade")

  runUntil(transition, {}, function()
    return transition.phase == "idle"
  end, 100)
  Assert.equal(player.motion, "idle", "the static egress finishes before unlock")
  Assert.equal(staticDoor.closed, 0, "a static destination has no close animation to attempt")
  Assert.isFalse(transition.locked, "a static destination has nothing to wait for")
end

function T.missing_source_door_is_a_data_contract_failure()
  local transition
  local source
  transition, source = transitionFixture({
    doorAt = function()
      return nil
    end,
    player = stubPlayer(),
  })
  local ok, err = pcall(transition.start, transition, source, makeTrigger("door", DOOR_WARP), "south")
  Assert.isFalse(ok, "a door-kind warp without a resolvable door raises")
  Assert.equal(type(err) == "table" and err.code or err, "MAP_TRANSITION_UNRESOLVED_SOURCE_DOOR")
end

function T.failed_ingress_step_is_a_data_contract_failure()
  -- The ingress step is attempted only after the source door finished
  -- opening, so the failure surfaces when the choreography reaches the
  -- ingress -- not at transition start. The failure aborts to a coherent
  -- idle state: unlocked, the source pin released, and the error recorded
  -- with its warp context for FieldRuntime reporting.
  local loader = recordingLoader()
  local sourceDoor = doorStub()
  local transition
  local source
  transition, source = transitionFixture({
    loader = loader,
    doorAt = function(runtimeMap)
      if runtimeMap == source then
        return sourceDoor
      end
      return nil
    end,
    player = {
      motion = "idle",
      facing = "south",
      scriptedStep = function()
        return false
      end,
    },
  })
  local okStart, errStart = pcall(transition.start, transition, source, makeTrigger("door", DOOR_WARP), "south")
  Assert.isTrue(okStart, "the door opens before the ingress is attempted")
  Assert.isNil(errStart)
  for _ = 1, sourceDoor.frames do
    tick(transition, { sourceDoor })
  end
  local ok, err = pcall(transition.updateFixed, transition)
  Assert.isFalse(ok, "an ingress step with no terrain destination raises")
  Assert.equal(type(err) == "table" and err.code or err, "MAP_TRANSITION_INGRESS_FAILED")
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  Assert.equal(transition.fadeAlpha, 0)
  Assert.equal(transition.error.code, "MAP_TRANSITION_INGRESS_FAILED")
  Assert.deepEqual(transition.warpContext, {
    sourceMapId = 61,
    sourceWarpId = 0,
    destinationMapId = 60,
    destinationWarpId = 0,
  })
  Assert.isNil(transition:consumeCompleted())
  Assert.equal(transition.error, err)
  Assert.deepEqual(loader.protections, {}, "a pre-commit failure does not touch runtime-owned protection")
end

function T.failed_egress_step_is_a_data_contract_failure()
  -- The egress step is attempted only after the destination door finished
  -- opening, so the failure surfaces when the choreography reaches it on the
  -- destination side -- not at the swap. Because this is after the ownership
  -- commit, it propagates as a fatal fault instead of pretending to roll back.
  local loader = recordingLoader()
  local sourceDoor = doorStub()
  local destinationDoor = doorStub()
  local player = stubPlayer()
  local innerStep = player.scriptedStep
  player.scriptedStep = function(self, direction)
    if #self.steps == 1 then
      return false
    end
    return innerStep(self, direction)
  end
  local transition
  local source
  transition, source = transitionFixture({
    loader = loader,
    doorAt = function(runtimeMap)
      if runtimeMap == source then
        return sourceDoor
      end
      return destinationDoor
    end,
    player = player,
  })
  transition:start(source, makeTrigger("door", DOOR_WARP), "south")
  runUntil(transition, { sourceDoor, destinationDoor }, function()
    return transition.phase == "swap_map"
  end, 200)
  step(transition)
  Assert.equal(transition.phase, "fade_in")
  for _ = 1, destinationDoor.frames do
    tick(transition, { sourceDoor, destinationDoor })
  end
  local ok, err = pcall(transition.updateFixed, transition)
  Assert.isFalse(ok, "an egress step with no terrain destination raises")
  Assert.equal(type(err) == "table" and err.code or err, "MAP_TRANSITION_EGRESS_FAILED")
  Assert.equal(transition.phase, "choreo_hold")
  Assert.isNil(transition.error)
  Assert.isTrue(transition.locked)
  Assert.isNil(transition:consumeCompleted())
  Assert.deepEqual(loader.protections, {}, "a post-commit fault does not transfer map ownership")
end

-- A throwing source door:open() occurs before the commit, so it aborts to a
-- coherent idle state without touching runtime-owned map protection. The
-- error propagates, and a later start can run a full choreography.
function T.source_door_open_failure_aborts_idle_without_touching_map_protection()
  local loader = recordingLoader()
  local sourceDoor = doorStub()
  local originalOpen = sourceDoor.open
  local opens = 0
  sourceDoor.open = function(self)
    opens = opens + 1
    if opens == 1 then
      error("door open failed", 0)
    end
    originalOpen(self)
  end
  local transition
  local source
  transition, source = transitionFixture({
    loader = loader,
    doorAt = function(runtimeMap)
      if runtimeMap == source then
        return sourceDoor
      end
      return nil
    end,
    player = stubPlayer(),
  })
  local ok, _ = pcall(transition.start, transition, source, makeTrigger("door", DOOR_WARP), "south")
  Assert.isFalse(ok, "a throwing source door open propagates out of start")
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  Assert.equal(transition.fadeAlpha, 0)
  Assert.equal(tostring(transition.error), "door open failed")
  Assert.deepEqual(transition.warpContext, {
    sourceMapId = 61,
    sourceWarpId = 0,
    destinationMapId = 60,
    destinationWarpId = 0,
  })
  Assert.isNil(transition.sourceMap)
  Assert.deepEqual(loader.protections, {})

  transition:start(source, makeTrigger("door", DOOR_WARP), "south")
  runUntil(transition, { sourceDoor }, function()
    return transition.phase == "idle"
  end, 300)
  Assert.isFalse(transition.locked)
  Assert.notNil(transition:consumeCompleted())
end

-- Destination choreography starts after the irreversible commit. A throwing
-- door open propagates without pretending to restore the source state.
function T.destination_door_open_failure_propagates_after_commit()
  local loader = recordingLoader()
  local sourceDoor = doorStub()
  local destinationDoor = doorStub()
  local originalOpen = destinationDoor.open
  local opens = 0
  destinationDoor.open = function(self)
    opens = opens + 1
    if opens == 1 then
      error("door open failed", 0)
    end
    originalOpen(self)
  end
  local player = stubPlayer()
  local transition
  local source
  transition, source = transitionFixture({
    loader = loader,
    doorAt = function(runtimeMap)
      if runtimeMap == source then
        return sourceDoor
      end
      return destinationDoor
    end,
    player = player,
  })
  transition:start(source, makeTrigger("door", DOOR_WARP), "south")
  runUntil(transition, { sourceDoor }, function()
    return transition.phase == "swap_map"
  end, 200)
  local ok, err = pcall(transition.updateFixed, transition)
  Assert.isFalse(ok, "a throwing destination door open propagates out of the swap tick")
  Assert.equal(tostring(err), "door open failed")
  Assert.equal(transition.phase, "swap_map")
  Assert.isTrue(transition.locked)
  Assert.equal(transition.fadeAlpha, 1)
  Assert.isNil(transition.error)
  Assert.notNil(transition.sourceMap)
  Assert.notNil(transition.resolution)
  Assert.deepEqual(loader.protections, {})
end

-- A throwing destination close is also post-commit and therefore fatal; live
-- state remains in its current transition phase for diagnostics.
function T.destination_door_close_failure_propagates_after_commit()
  local loader = recordingLoader()
  local sourceDoor = doorStub()
  local destinationDoor = doorStub()
  local originalClose = destinationDoor.close
  local closes = 0
  destinationDoor.close = function(self)
    closes = closes + 1
    if closes == 1 then
      error("door close failed", 0)
    end
    originalClose(self)
  end
  local player = stubPlayer()
  local transition
  local source
  transition, source = transitionFixture({
    loader = loader,
    doorAt = function(runtimeMap)
      if runtimeMap == source then
        return sourceDoor
      end
      return destinationDoor
    end,
    player = player,
  })
  transition:start(source, makeTrigger("door", DOOR_WARP), "south")
  -- The close is attempted on the tick that completes the egress movement.
  runUntil(transition, { sourceDoor, destinationDoor }, function()
    return #player.steps == 2 and player.motion == "walking" and player.remaining == 1
  end, 200)
  local ok, err = pcall(transition.updateFixed, transition)
  Assert.isFalse(ok, "a throwing destination door close propagates out of the choreography")
  Assert.equal(tostring(err), "door close failed")
  Assert.equal(transition.phase, "choreo_hold")
  Assert.isTrue(transition.locked)
  Assert.isNil(transition.error)
  Assert.notNil(transition.sourceMap)
  Assert.notNil(transition.resolution)
  Assert.deepEqual(loader.protections, {})
end

-- Completion leaves map protection entirely to the runtime owner.
function T.finish_does_not_touch_map_protection()
  local protections = {}
  local loader = {
    protectMap = function(_, mapId, protected)
      protections[#protections + 1] = { mapId, protected }
      if not protected then
        error("release failed", 0)
      end
    end,
    requestWarp = function()
      return true
    end,
  }
  local transition = FieldTransition.new({
    loader = loader,
    resolveDestination = destinationResult,
    prepare = function() end,
    commit = function() end,
  })
  transition:start(
    sourceMap(),
    { warp = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  advanceTo(transition, "idle", 32)
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  Assert.isNil(transition.error)
  Assert.notNil(transition:consumeCompleted())
  Assert.deepEqual(protections, {})
end

function T.door_warps_skip_coordinate_suppression()
  local sourceDoor = doorStub()
  local transition
  local source
  transition, source = transitionFixture({
    player = stubPlayer(),
    doorAt = function(runtimeMap)
      if runtimeMap == source then
        return sourceDoor
      end
      return nil
    end,
  })
  transition:start(source, makeTrigger("door", DOOR_WARP), "south")
  runUntil(transition, { sourceDoor }, function()
    return transition.phase == "load_destination"
  end, 200)
  Assert.isNil(transition.suppression, "door warps re-arm immediately after egress")
end

function T.generic_warps_keep_coordinate_suppression()
  local transition, source = transitionFixture({ kind = "generic", player = stubPlayer() })
  transition:start(
    source,
    makeTrigger("generic", { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0, y = 0 }),
    "north"
  )
  advanceTo(transition, "swap_map", 32)
  Assert.deepEqual(transition.suppression, { mapId = 60, fieldX = 684, fieldZ = 393 })
end

function T.plain_warps_never_drive_the_player()
  local player = stubPlayer()
  local transition, source = transitionFixture({ kind = "generic", player = player })
  transition:start(
    source,
    makeTrigger("generic", { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0, y = 0 }),
    "north"
  )
  local ticks = 0
  while transition.phase ~= "idle" and ticks < 32 do
    Assert.isFalse(step(transition), "a plain fade never reports locomotion")
    ticks = ticks + 1
  end
  Assert.equal(#player.steps, 0)
  Assert.equal(player.updates, 0)
  Assert.equal(transition.phase, "idle")
  Assert.equal(transition.sourceKind, "generic")
end

-- ---- stair choreography ----

-- Stairs require a player (human decision): production FieldRuntime always
-- binds one before any start, so a stair warp without a player is a
-- programming fault -- it aborts loudly to a coherent idle state, never a
-- silent degradation into an ordinary fade.
function T.stair_warp_without_a_player_raises_and_aborts()
  local loader = recordingLoader()
  local transition
  local source
  transition, source = transitionFixture({ loader = loader, kind = "stairs" })
  local ok, err = pcall(transition.start, transition, source, makeTrigger("stairs", DOOR_WARP), "west")
  Assert.isFalse(ok, "a stair warp without a player raises")
  Assert.isTrue(tostring(err):find("stair transition step required", 1, true) ~= nil, tostring(err))
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  Assert.equal(transition.fadeAlpha, 0)
  Assert.isNil(transition.sourceMap)
  Assert.deepEqual(loader.protections, {})
end

function T.stair_source_climb_drives_the_player_locked_movement()
  -- Profile 3 owns the locked source step. It must not fall back to a
  -- duplicate presentation movement.
  local player = stubPlayer()
  local transition, source, _, _, sounds = transitionFixture({ kind = "stairs", player = player })
  transition:start(source, makeTrigger("stairs", DOOR_WARP), "west")
  Assert.isNil(transition.sourceDoor, "stairs never activate the door choreography")
  Assert.equal(transition.sourceKind, "stairs")
  Assert.equal(player.motion, "walking", "the source stair transition starts the locked step")
  Assert.deepEqual(player.steps, { "west" })
  for _ = 1, player.stepTicks do
    step(transition)
  end
  Assert.equal(#sounds, 1, "the stair sound fires when the source step completes")
  Assert.equal(
    sounds[1],
    FieldTransitionProfile.ROUTINE_FAMILIES[FieldTransitionProfile.HORIZONTAL_STAIRS].exitSound,
    "the HGSS stair-climb sound id"
  )
  Assert.equal(player.motion, "idle", "the source step finished")
  Assert.equal(transition.phase, "fade_out", "the climb finishes inside the fade")
end

function T.stair_source_step_failure_aborts_with_ingress_error()
  local player = {
    motion = "idle",
    beginTransitionStep = function()
      return false
    end,
  }
  local transition, source = transitionFixture({ kind = "stairs", player = player })
  local ok, err = pcall(transition.start, transition, source, makeTrigger("stairs", DOOR_WARP), "west")
  Assert.isFalse(ok)
  Assert.equal(type(err) == "table" and err.code or err, "MAP_TRANSITION_INGRESS_FAILED")
  Assert.equal(transition.error.code, "MAP_TRANSITION_INGRESS_FAILED")
  Assert.equal(transition.phase, "idle")
  Assert.isFalse(transition.locked)
  Assert.isFalse(transition.fadeStarted)
  Assert.deepEqual(transition.suppression, nil)
end

function T.plain_warps_never_play_the_stair_choreography()
  local player = stubPlayer()
  local transition, source, _, _, sounds = transitionFixture({ kind = "generic", player = player })
  transition:start(source, {
    kind = "generic",
    warp = DOOR_WARP,
    transition = { mode = "panel" },
  }, "north")
  advanceTo(transition, "idle", 32)
  Assert.equal(transition.phase, "idle")
  Assert.equal(transition.sourceKind, "generic")
  Assert.deepEqual(sounds, {}, "plain warps play no stair sound")
  Assert.deepEqual(player.steps, {})
end

-- The onStart callback fires exactly once per transition start, before any
-- ownership change (the beginWarp pre-fade hook the runtime binds); a second
-- start fires it again, and a raising callback aborts the start coherently
-- (the same pre-commit failure path as destination preparation).
function T.on_start_callback_fires_once_per_transition_start_before_ownership_changes()
  local starts = 0
  local transition, source = transitionFixture({})
  transition.onStart = function(cbSource, trigger, facing)
    starts = starts + 1
    Assert.equal(cbSource, source, "the callback receives the source map")
    Assert.equal(trigger.warp.x, 4, "the callback receives the warp trigger")
    Assert.equal(facing, "south", "the callback receives the facing")
  end
  transition:start(source, makeTrigger("generic", DOOR_WARP), "south")
  Assert.equal(starts, 1, "the callback fires exactly once for the first start")
  -- Complete the first transition back to idle before starting a second one:
  -- the transition is single-flight, so a second start is legal only after
  -- the first runs its full fade cycle.
  advanceTo(transition, "idle", 32)
  Assert.equal(transition.phase, "idle", "the completed transition returns to idle")
  transition:start(source, makeTrigger("generic", DOOR_WARP), "south")
  Assert.equal(starts, 2, "a second start fires the callback again")
end

function T.a_raising_on_start_callback_aborts_the_start_coherently()
  local transition, source = transitionFixture({
    onStart = function()
      error("injected onStart failure")
    end,
  })
  transition:start(source, makeTrigger("generic", DOOR_WARP), "south")
  Assert.equal(transition.phase, "idle", "a failed onStart aborts back to idle")
  Assert.isFalse(transition.locked)
  Assert.notNil(transition.error, "the abort records the callback failure")
  Assert.notNil(transition.warpContext, "the abort records the warp context")
end

-- A door-kind warp with no door resolver at all must fail the same way a
-- resolver that returns no door fails: it is missing semantic door data, not
-- a valid "headless, no choreography" composition. It must not degrade to a
-- plain fade while still emitting the door-open sound and completing the
-- swap, because that observes audio without proving semantic door ingress.
-- A door-kind warp from a scene-less active map waits for the source
-- visual instead of failing door resolution: the wait locks the field
-- without fading, and once the visual realizes the full source map
-- resolves the door and the fade begins. A source visual failure aborts
-- to idle before any ownership changes.
function T.door_warp_from_a_sceneless_source_waits_for_its_visual()
  local sourceDoor = doorStub()
  local fullSource = { mapId = 61, scene = { type = "indoor" } }
  local visualReady = false
  local visualFailure = nil
  local demands = {}
  local loads = 0
  local transition, source = transitionFixture({
    loader = {
      protectMap = function() end,
      requestWarp = function()
        return true
      end,
      derivedAssets = {
        requestField = function(mapId, urgency)
          demands[#demands + 1] = { mapId = mapId, urgency = urgency }
          return visualReady, visualFailure
        end,
      },
      load = function(_, mapId)
        Assert.equal(mapId, 61, "the wait realizes the source visual")
        if not visualReady then
          error("field 61 is not ready", 0)
        end
        loads = loads + 1
        return fullSource
      end,
    },
    doorAt = function(runtimeMap)
      if runtimeMap == fullSource then
        return sourceDoor
      end
      return nil
    end,
    player = stubPlayer(),
  })
  Assert.isNil(source.scene, "the fixture source starts scene-less")
  transition:start(source, makeTrigger("door", DOOR_WARP), "south")
  Assert.equal(transition.phase, "await_source_visual", "a scene-less door source waits for its visual")
  Assert.isTrue(transition.locked, "the visual wait locks the field")
  Assert.equal(#demands, 1, "the wait enrolls the source visual once")
  Assert.equal(demands[1].mapId, 61, "the wait names the source map")
  Assert.equal(demands[1].urgency, "required", "the wait holds required urgency")
  Assert.equal(transition.fadeAlpha, 0, "no fade starts while the visual is pending")
  step(transition)
  Assert.equal(transition.phase, "await_source_visual", "a pending visual keeps waiting")
  Assert.equal(loads, 0, "no visual load runs while pending")
  visualReady = true
  step(transition)
  Assert.equal(transition.phase, "fade_out", "the fade begins once the visual realizes")
  Assert.equal(loads, 1, "the realized source loads exactly once")
  Assert.equal(transition.sourceDoor, sourceDoor, "the realized source resolves its door")
  Assert.equal(sourceDoor.opened, 1, "the source door opens at transition start")
end

function T.door_visual_wait_failure_aborts_before_ownership_changes()
  local transition, source = transitionFixture({
    loader = {
      protectMap = function() end,
      requestWarp = function()
        return true
      end,
      derivedAssets = {
        requestField = function()
          return false, "injected visual failure"
        end,
      },
      load = function()
        error("no visual load runs behind a failed visual", 0)
      end,
    },
    player = stubPlayer(),
  })
  local ok, err = pcall(transition.start, transition, source, makeTrigger("door", DOOR_WARP), "south")
  Assert.isFalse(ok, "a failed source visual fails the warp loudly")
  Assert.isTrue(string.find(tostring(err), "injected visual failure", 1, true) ~= nil, "the visual cause is preserved")
  Assert.equal(transition.phase, "idle", "a failed visual wait returns to idle")
  Assert.isFalse(transition.locked, "a failed visual wait releases the field")
end

-- A presented door-kind warp whose generated roles exist but whose live
-- instance is not yet attached must wait for its visual instead of playing
-- a semantic-only timer with no motion: the wait locks the field without
-- fading or opening, and once the presentation attaches the fade begins
-- with the live open. Headless compositions omit waitsForDoorVisual and
-- keep the legacy semantic-timer path.
function T.door_with_roles_but_no_instance_waits_for_its_visual_when_presented()
  local sourceDoor = doorStub({ animated = false })
  sourceDoor.entry = { roles = { open = { frameCount = 8 }, close = { frameCount = 8 } } }
  local player = stubPlayer()
  local source = {
    mapId = 61,
    scene = { type = "outdoor" },
    fieldData = { transitionEnvironment = "outdoors" },
  }
  local transition = FieldTransition.new({
    loader = {
      requestWarp = function()
        return true
      end,
    },
    doorAt = function()
      return sourceDoor
    end,
    playSound = function() end,
    resolveDestination = function()
      return {
        destinationMap = { mapId = 60 },
        destinationWarp = { x = 684, z = 393 },
        fieldX = 684,
        fieldZ = 393,
        surfaceId = 0,
        worldY = 0,
      }
    end,
    prepare = function() end,
    commit = function() end,
    waitsForDoorVisual = true,
    player = player,
  })
  transition:start(source, makeTrigger("door", DOOR_WARP), "south")
  Assert.equal(
    transition.phase,
    "await_source_visual",
    "a role-bearing door without its live instance waits for its visual"
  )
  Assert.isTrue(transition.locked, "the door visual wait locks the field")
  Assert.equal(sourceDoor.opened, 0, "no door opens while its visual is pending")
  Assert.equal(transition.fadeAlpha, 0, "no fade starts while the door visual is pending")
  step(transition)
  Assert.equal(
    transition.phase,
    "await_source_visual",
    "a still-detached door keeps waiting"
  )
  Assert.equal(sourceDoor.opened, 0, "the pending visual still opens nothing")
  sourceDoor.instance = {}
  step(transition)
  Assert.equal(transition.phase, "fade_out", "the fade begins once the live instance attaches")
  Assert.equal(sourceDoor.opened, 1, "the attached door opens at transition start")
end

function T.absent_door_resolver_is_a_data_contract_failure_not_a_synthetic_success()
  local transition, source, _, swaps, sounds = transitionFixture({ player = stubPlayer() })
  local ok, err = pcall(transition.start, transition, source, makeTrigger("door", DOOR_WARP), "north")
  Assert.isFalse(ok, "a door-kind warp with no door resolver must not silently succeed")
  Assert.equal(type(err) == "table" and err.code or err, "MAP_TRANSITION_UNRESOLVED_SOURCE_DOOR")
  Assert.equal(#sounds, 0, "no synthetic door-open sound may be emitted when door data cannot resolve")
  Assert.equal(#swaps, 0, "no map swap may occur when door data cannot resolve")
end

-- ---- outdoor white-fade camera recurrence ----

-- Outdoor exits tilt the live camera while the white fade runs. These tests
-- drive a real camera through production-shaped transition routing, so only
-- the observed projection, fade, and sound behavior is frozen here.

local function cameraProfile()
  return {
    projectionType = "perspective",
    distanceTiles = 10,
    angleXRaw = -8192,
    angleYRaw = 0,
    halfFovRadians = math.rad(15),
    fullVerticalFovRadians = math.rad(30),
    nearTiles = 1,
    farTiles = 100,
    targetOffsetTiles = { x = 0, y = 0, z = 0 },
  }
end

local function copyMatrix(values)
  local copy = {}
  for index = 1, 16 do
    copy[index] = values[index]
  end
  return copy
end

local function sameProjection(a, b)
  for index = 1, 16 do
    if a[index] ~= b[index] then
      return false
    end
  end
  return true
end

---@param camera table
local function requireRawPort(camera)
  Assert.equal(
    type(camera.rawPerspective),
    "function",
    "the outdoor white fade needs the live raw perspective angle reader"
  )
  Assert.equal(
    type(camera.adjustRawPerspective),
    "function",
    "the outdoor white fade needs the live raw perspective angle stepper"
  )
end

---@param camera table
---@return integer|nil
local function rawOrNil(camera)
  if type(camera.rawPerspective) == "function" then
    local raw = camera:rawPerspective()
    Assert.equal(raw % 1, 0, "the live angle stays in whole raw units")
    return raw
  end
  return nil
end

local OUTDOOR_WARP = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0 }
local OUTDOOR_WHITE = 0x7FFF

---@return table
local function outdoorFixture(opts)
  opts = opts or {}
  local camera = FieldCamera.new(cameraProfile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  local swaps = {}
  local sounds = {}
  local transition = FieldTransition.new({
    loader = opts.loader or {
      requestWarp = function()
        return true
      end,
    },
    resolveDestination = opts.resolveDestination or function()
      return {
        destinationMap = { mapId = 60 },
        destinationWarp = { x = 4, z = 14 },
        fieldX = 684,
        fieldZ = 393,
        surfaceId = 0,
        worldY = 0,
        suppression = { mapId = 60, fieldX = 684, fieldZ = 393 },
      }
    end,
    prepare = function()
      return {}
    end,
    commit = function(result, facing, prepared)
      swaps[#swaps + 1] = { result = result, facing = facing, prepared = prepared }
    end,
    playSound = function(soundId)
      sounds[#sounds + 1] = soundId
    end,
    cameraAdjust = function(profileId, adjustment, player)
      -- Production-shaped camera routing: the transition reanchors the live
      -- camera through its own adjustment entry point and gets the handle
      -- back for its source-frame angle choreography.
      if player and type(camera.setTransitionPlayer) == "function" then
        camera:setTransitionPlayer(player)
      end
      camera:adjustTransition(profileId, adjustment)
      return camera
    end,
    doorAt = opts.doorAt,
    clock = opts.clock,
  })
  if opts.player then
    transition.player = opts.player
  end
  return {
    camera = camera,
    transition = transition,
    swaps = swaps,
    sounds = sounds,
    source = { mapId = 61 },
  }
end

---@param fixture table
---@param kind string|nil
---@param profileId integer
local function startFixedProfile(fixture, kind, profileId)
  fixture.transition:start(fixture.source, {
    kind = kind or "generic",
    warp = OUTDOOR_WARP,
    transition = { mode = "fixed", profile = profileId },
  }, "south")
end

-- Outdoor exits tilt the live camera on the source-frame clock while the
-- white fade runs: every frame that advances the fade steps the angle down,
-- and fixed updates or read-only queries alone move nothing.
function T.outdoor_exit_tilts_the_live_camera_on_the_source_frame_clock()
  local fixture = outdoorFixture()
  local camera = fixture.camera
  local transition = fixture.transition
  startFixedProfile(fixture, "generic", 5)
  Assert.equal(transition.phase, "fade_out", "the outdoor transition starts in its exit fade")
  Assert.equal(transition:presentationStatus().color, OUTDOOR_WHITE, "the outdoor exit fade stays white")
  Assert.deepEqual(
    fixture.sounds,
    { FieldTransitionProfile.ROUTINE_FAMILIES[5].exitSound },
    "the outdoor exit keeps its stair sound"
  )

  local settled = copyMatrix(camera:projection())
  for _ = 1, 3 do
    transition:updateFixed()
  end
  Assert.isTrue(sameProjection(copyMatrix(camera:projection()), settled), "fixed updates alone never tilt the camera")
  Assert.equal(transition:presentationStatus().coefficient, 0, "fixed updates alone never advance the fade")
  camera:projection()
  camera:billboardProjection()
  transition:presentationStatus()
  Assert.isTrue(sameProjection(copyMatrix(camera:projection()), settled), "read-only queries never tilt the camera")

  local frames = {}
  for _ = 1, 16 do
    if transition.phase ~= "fade_out" then
      break
    end
    local beforeCoefficient = transition:presentationStatus().coefficient
    local beforeProjection = copyMatrix(camera:projection())
    frames[#frames + 1] = { raw = rawOrNil(camera) }
    transition:updateFixed()
    transition:updateSourceFrame()
    frames[#frames].advanced = transition:presentationStatus().coefficient ~= beforeCoefficient
    if frames[#frames].advanced then
      Assert.isFalse(
        sameProjection(copyMatrix(camera:projection()), beforeProjection),
        "every fade-advancing exit frame must tilt the live projection"
      )
    end
  end
  Assert.equal(transition.phase, "load_destination", "the exit fade runs to full cover")
  local advancedFrames = 0
  for _, frame in ipairs(frames) do
    if frame.advanced then
      advancedFrames = advancedFrames + 1
    end
  end
  Assert.equal(advancedFrames, 6, "the white exit fade runs six source frames")
  requireRawPort(camera)
  for index = 1, #frames - 1 do
    local before = frames[index].raw
    local after = frames[index + 1].raw
    Assert.notNil(before, "the live angle stays observable across the exit")
    Assert.notNil(after, "the live angle stays observable across the exit")
    assert(before ~= nil and after ~= nil)
    if frames[index].advanced then
      Assert.equal(after - before, -12, "an advancing exit frame subtracts twelve raw units")
    else
      Assert.equal(after - before, 0, "an idle exit frame steps nothing")
    end
  end
  local first = frames[1].raw
  local last = frames[#frames].raw
  Assert.notNil(first, "the live angle stays observable across the exit")
  Assert.notNil(last, "the live angle stays observable across the exit")
  assert(first ~= nil and last ~= nil)
  Assert.equal(last - first, -12 * advancedFrames, "the exit total matches its stepped frames")
end

-- Outdoor enters reveal from below the destination angle: the swap applies
-- the below-start offset, every reveal frame restores part of it, and the
-- finished transition leaves the destination angle exact.
function T.outdoor_enter_starts_below_destination_and_restores_it_exactly()
  local fixture = outdoorFixture()
  local camera = fixture.camera
  local transition = fixture.transition
  startFixedProfile(fixture, "generic", 5)
  advanceTo(transition, "swap_map", 64)
  local destination = rawOrNil(camera)
  local coveredProjection = copyMatrix(camera:projection())
  -- Swap on the fixed tick only: the scenario observes the reveal start
  -- before any source-frame advance consumes a fade/camera step.
  transition:updateFixed()
  Assert.equal(transition.phase, "fade_in", "the swap reveals through the enter fade")
  Assert.equal(transition:presentationStatus().color, OUTDOOR_WHITE, "the outdoor reveal stays white")
  Assert.equal(#fixture.swaps, 1, "the covered swap commits exactly once")
  Assert.isFalse(
    sameProjection(copyMatrix(camera:projection()), coveredProjection),
    "the outdoor reveal must start from a moved live projection"
  )
  Assert.notNil(destination, "the destination angle is observable at the swap")
  requireRawPort(camera)
  assert(destination ~= nil)
  Assert.equal(camera:rawPerspective(), destination - 96, "the reveal starts 96 raw units below destination")
  local frames = {}
  for _ = 1, 16 do
    if transition.phase ~= "fade_in" then
      break
    end
    local beforeCoefficient = transition:presentationStatus().coefficient
    local before = camera:rawPerspective()
    transition:updateFixed()
    transition:updateSourceFrame()
    frames[#frames + 1] = {
      delta = camera:rawPerspective() - before,
      advanced = transition:presentationStatus().coefficient ~= beforeCoefficient,
    }
  end
  local advancedFrames = 0
  for _, frame in ipairs(frames) do
    if frame.advanced then
      advancedFrames = advancedFrames + 1
      Assert.equal(frame.delta, 16, "an advancing reveal frame restores sixteen raw units")
    else
      Assert.equal(frame.delta, 0, "an idle reveal frame steps nothing")
    end
  end
  Assert.equal(advancedFrames, 6, "the white reveal runs six source frames")
  Assert.equal(camera:rawPerspective(), destination, "the reveal restores the destination angle exactly")
  advanceTo(transition, "idle", 64)
  Assert.equal(camera:rawPerspective(), destination, "completion never leaves a reveal offset")
  Assert.isTrue(
    sameProjection(copyMatrix(camera:projection()), coveredProjection),
    "the restored angle restores the projection"
  )
end

-- Ordinary, cave, and covered swaps never move the live camera: the outdoor
-- recurrence belongs to profile 5 alone.
function T.ordinary_cave_and_covered_swaps_leave_the_live_camera_untouched()
  for _, profileId in ipairs({ 0, 4 }) do
    local fixture = outdoorFixture()
    local camera = fixture.camera
    local transition = fixture.transition
    startFixedProfile(fixture, "generic", profileId)
    local settled = copyMatrix(camera:projection())
    for _ = 1, 64 do
      if transition.phase == "idle" then
        break
      end
      step(transition)
      Assert.isTrue(
        sameProjection(copyMatrix(camera:projection()), settled),
        "profile " .. profileId .. " must not move the live camera"
      )
    end
    Assert.equal(transition.phase, "idle", "profile " .. profileId .. " still completes")
  end
  local covered = outdoorFixture()
  local settledCovered = copyMatrix(covered.camera:projection())
  covered.transition:startCoveredSwap(
    covered.source,
    { warp = { index = 0, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  for _ = 1, 32 do
    if covered.transition.phase == "idle" then
      break
    end
    step(covered.transition)
    Assert.isTrue(
      sameProjection(copyMatrix(covered.camera:projection()), settledCovered),
      "covered swaps bypass the camera recurrence"
    )
  end
  Assert.equal(covered.transition.phase, "idle", "the covered swap still completes")
  Assert.notNil(covered.transition:consumeCompleted(), "the covered swap still reports completion")
end

-- A failing outdoor enter keeps no reveal offset: the destination angle
-- captured at the swap is restored before the failure leaves the transition.
function T.aborted_outdoor_enter_restores_the_captured_destination_angle()
  local door = {
    instance = {},
    role = nil,
    remaining = 0,
    open = function(self)
      self.role = "open"
      self.remaining = 4
    end,
    close = function(_)
      error("injected destination door close failure", 0)
    end,
    isFinished = function(self)
      if self.role == nil then
        return nil
      end
      return self.remaining == 0
    end,
    advance = function(self)
      if self.remaining > 0 then
        self.remaining = self.remaining - 1
      end
    end,
  }
  local player = {
    motion = "idle",
    remaining = 0,
    renderPosition = function()
      return { x = 0, y = 0, z = 0 }
    end,
    scriptedStep = function(self)
      self.motion = "walking"
      self.remaining = 8
      return true
    end,
    updateFixed = function(self)
      self.remaining = self.remaining - 1
      if self.remaining <= 0 then
        self.motion = "idle"
      end
      return true
    end,
  }
  local fixture = outdoorFixture({
    player = player,
    doorAt = function(runtimeMap)
      if runtimeMap.mapId == 60 then
        return door
      end
      return nil
    end,
  })
  local camera = fixture.camera
  local transition = fixture.transition
  startFixedProfile(fixture, "generic", 5)
  advanceTo(transition, "swap_map", 64)
  local destination = rawOrNil(camera)
  local coveredProjection = copyMatrix(camera:projection())
  step(transition)
  Assert.equal(transition.phase, "fade_in", "the swap reveals through the enter fade")
  Assert.isFalse(
    sameProjection(copyMatrix(camera:projection()), coveredProjection),
    "the outdoor reveal must start from a moved live projection"
  )
  Assert.notNil(destination, "the destination angle is observable at the swap")
  requireRawPort(camera)
  assert(destination ~= nil)
  local raised = nil
  for _ = 1, 200 do
    local ok, err = pcall(function()
      transition:updateFixed()
    end)
    if not ok then
      raised = err
      break
    end
    transition:updateSourceFrame()
    door:advance()
    if transition.phase == "idle" then
      break
    end
  end
  Assert.notNil(raised, "the failing destination close must surface")
  Assert.isTrue(
    string.find(tostring(raised), "injected destination door close failure", 1, true) ~= nil,
    "the close cause is preserved"
  )
  Assert.equal(camera:rawPerspective(), destination, "the aborted reveal restores the captured destination angle")
  Assert.isTrue(
    sameProjection(copyMatrix(camera:projection()), coveredProjection),
    "the restored angle restores the projection"
  )
  Assert.isTrue(transition.locked, "a post-swap failure keeps the field locked")
  Assert.isNil(transition.error, "a post-swap failure is not a coherent abort")
end

-- The post-commit preview branch: an eligible ordinary warp runs the pure
-- preview substate instead of the ordinary enter choreography; an ineligible
-- or covered warp is unchanged. The selector is injected by the coordinator
-- and consulted once, after the single commit, with the original source map.
local function previewTransition(options)
  options = options or {}
  local source = { mapId = 61, fieldData = { transitionEnvironment = "outdoors" } }
  local destination = { mapId = 60, fieldData = { transitionEnvironment = "cave" } }
  local events = {}
  local player = options.player
    or {
      motion = "idle",
      updateFixed = function()
        return false
      end,
      beginTransitionStep = function()
        error("the preview branch must not begin the ordinary destination step", 2)
      end,
      scriptedStep = function()
        error("the preview branch must not run the ordinary door egress", 2)
      end,
    }
  local transition = FieldTransition.new({
    loader = {
      requestWarp = function()
        return true
      end,
    },
    player = player,
    resolveDestination = function()
      return {
        destinationMap = destination,
        destinationWarp = { x = 4, z = 4 },
        fieldX = 4,
        fieldZ = 4,
        surfaceId = 0,
        worldY = 10,
      }
    end,
    prepare = function(result)
      return { destinationMap = result.destinationMap }
    end,
    commit = function()
      events[#events + 1] = "commit"
    end,
    onProfile = function(_, phase)
      events[#events + 1] = "profile:" .. phase
    end,
    selectPreview = options.selectPreview and function(sourceMap, destinationMap, profileId)
      events[#events + 1] = "select"
      return options.selectPreview(sourceMap, destinationMap, profileId)
    end or nil,
  })
  return transition, { source = source, destination = destination, events = events, player = player }
end

local function startPreviewWarp(transition, source, profileId)
  transition:start(source, {
    warp = { index = 0, x = 4, z = 14, destinationMapId = 60, destinationWarpId = 0 },
    transition = { mode = "fixed", profile = profileId or 0 },
  }, "south")
end

local function requirePreviewPhase()
  Assert.equal(FieldTransition.PHASES.preview, "preview", "the transition must declare its preview substate")
end

local function eligiblePreviewTransition()
  requirePreviewPhase()
  local transition, ctx = previewTransition({
    selectPreview = function(_, _, profileId)
      return { imageKey = "preview.day", timeSlot = 1, profileId = profileId }
    end,
  })
  startPreviewWarp(transition, ctx.source)
  advanceTo(transition, FieldTransition.PHASES.preview, 64)
  return transition
end

function T.the_preview_phase_is_declared_for_the_transition_contract()
  Assert.equal(FieldTransition.PHASES.preview, "preview", "the transition declares its preview substate")
end

function T.an_eligible_ordinary_warp_selects_a_preview_only_after_commit()
  requirePreviewPhase()
  local transition, ctx = previewTransition({
    selectPreview = function(_, _, profileId)
      return { imageKey = "preview.day", timeSlot = 1, profileId = profileId }
    end,
  })
  startPreviewWarp(transition, ctx.source)
  Assert.isNil(transition:presentationStatus().preview, "no preview exists before the destination commits")
  advanceTo(transition, FieldTransition.PHASES.preview, 64)
  Assert.equal(transition.phase, FieldTransition.PHASES.preview, "the committed swap branches into the preview state")

  local commitIndex, selectIndex
  for index, event in ipairs(ctx.events) do
    if event == "commit" then
      commitIndex = index
    elseif event == "select" then
      selectIndex = index
    end
  end
  Assert.notNil(commitIndex, "the committed warp runs its single commit")
  Assert.notNil(selectIndex, "the committed warp consults the selector")
  Assert.isTrue(commitIndex < selectIndex, "the selector runs only after the commit")

  local status = transition:presentationStatus()
  local preview = status.preview
  Assert.notNil(preview, "the transition publishes its preview status")
  Assert.equal(preview.imageKey, "preview.day", "the selected semantic image key is published")
  Assert.equal(preview.timeSlot, 1, "the sampled time slot is published")
  Assert.equal(preview.stage, "fade_in", "the preview opens on its black cover")
  Assert.isNil(transition.fade, "the preview branch creates no ordinary fade")
  Assert.isNil(status.overlay, "the retired out-fade cannot cover the preview")
  Assert.isTrue(transition.locked, "the field stays locked through the preview")
  for _, event in ipairs(ctx.events) do
    Assert.isFalse(event == "profile:enter", "the preview branch must not run the ordinary enter dispatch")
  end

  local guard = 0
  while transition:presentationStatus().preview ~= nil and guard < 200 do
    step(transition)
    guard = guard + 1
  end
  Assert.isNil(transition:presentationStatus().preview, "the preview image stops showing before the field reveals")
  Assert.equal(
    transition.phase,
    FieldTransition.PHASES.fade_in,
    "the field fades in only after the preview image stops showing"
  )
  local reveal = transition:presentationStatus()
  Assert.equal(reveal.direction, "in", "the post-preview reveal is a fade-in")
  Assert.equal(reveal.color, 0, "the post-preview fade-in reveals the field from black")
  Assert.isTrue(transition.locked, "the field stays locked until the fade-in completes")
  Assert.notNil(reveal.overlay, "the fade-in covers the field while it reveals")
  Assert.isTrue(
    reveal.overlay.a > 0 and reveal.overlay.a <= 1,
    "the fade-in starts covered and thins toward the field"
  )

  advanceTo(transition, "idle", 200)
  Assert.equal(transition.phase, "idle", "the preview and its fade-in complete")
  Assert.isFalse(transition.locked, "completion releases the field input lock")
  Assert.isNil(transition:presentationStatus().preview, "the preview clears on completion")
  Assert.deepEqual(
    transition:consumeCompleted(),
    { sourceMapId = 61, destinationMapId = 60, sourceWarpId = 0 },
    "the preview completes through the ordinary completion token"
  )
  Assert.isNil(transition:consumeCompleted(), "the preview completes exactly one token")
end

function T.an_unlisted_destination_keeps_the_ordinary_enter_fade()
  local consulted = 0
  local transition, ctx = previewTransition({
    selectPreview = function()
      consulted = consulted + 1
      return nil
    end,
  })
  startPreviewWarp(transition, ctx.source)
  advanceTo(transition, FieldTransition.PHASES.fade_in, 64)
  Assert.equal(
    transition.phase,
    FieldTransition.PHASES.fade_in,
    "an unlisted destination keeps the ordinary enter fade"
  )
  Assert.equal(consulted, 1, "the selector is consulted exactly once per committed warp")
  Assert.isNil(transition:presentationStatus().preview, "an ineligible warp publishes no preview")
  Assert.notNil(transition.fade, "the ordinary arrival owns its own fade")
  advanceTo(transition, "idle", 200)
  Assert.equal(transition.phase, "idle", "the ordinary arrival still completes")
end

function T.a_covered_scripted_swap_never_selects_a_preview()
  local transition, ctx = previewTransition({
    selectPreview = function()
      error("a covered scripted swap must not select a preview", 2)
    end,
  })
  transition:startCoveredSwap(
    ctx.source,
    { warp = { index = 0, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  advanceTo(transition, "idle", 64)
  Assert.equal(transition.phase, "idle", "the covered swap still completes")
  for _, event in ipairs(ctx.events) do
    Assert.isFalse(event == "select", "a covered scripted swap never selects a preview")
  end
end

function T.a_selector_failure_after_commit_propagates_and_keeps_the_lock()
  local transition, ctx = previewTransition({
    selectPreview = function()
      error("the local clock hour is unavailable", 0)
    end,
  })
  startPreviewWarp(transition, ctx.source)
  advanceTo(transition, "swap_map", 64)
  local ok, err = pcall(function()
    step(transition)
  end)
  Assert.isFalse(ok, "a post-commit selector failure must propagate")
  Assert.isTrue(string.find(tostring(err), "the local clock hour is unavailable", 1, true) ~= nil)
  local commits = 0
  for _, event in ipairs(ctx.events) do
    if event == "commit" then
      commits = commits + 1
    end
  end
  Assert.equal(commits, 1, "the destination commits exactly once")
  Assert.isTrue(transition.locked, "a post-commit failure keeps the field locked")
  Assert.isNil(transition.error, "a post-commit failure is not a coherent pre-commit abort")
end

function T.a_fresh_action_during_the_fade_in_does_not_shorten_the_hold()
  local transition = eligiblePreviewTransition()
  Assert.equal(transition:presentationStatus().preview.stage, "fade_in", "the preview opens on its cover")
  transition:updateFixed({ actionPressed = true })
  transition:updateSourceFrame()
  local guard = 0
  while transition:presentationStatus().preview.stage == "fade_in" and guard <= 16 do
    transition:updateSourceFrame()
    guard = guard + 1
  end
  Assert.equal(transition:presentationStatus().preview.stage, "hold", "the preview reaches its hold")
  local hold = 0
  while transition:presentationStatus().preview.stage == "hold" and hold <= 40 do
    transition:updateSourceFrame()
    hold = hold + 1
  end
  Assert.equal(transition:presentationStatus().preview.stage, "blend_out", "the hold releases into the blend")
  Assert.isTrue(hold >= 29, "a press during the cover must not shorten the hold (" .. hold .. ")")
end

function T.an_action_held_from_before_the_hold_does_not_auto_skip_it()
  local transition = eligiblePreviewTransition()
  local reachedHold = false
  for _ = 1, 20 do
    local preview = transition:presentationStatus().preview
    Assert.notNil(preview, "the preview is still running while the hold is reached")
    if preview.stage == "hold" then
      reachedHold = true
      break
    end
    transition:updateFixed({ actionPressed = true })
    transition:updateSourceFrame()
  end
  Assert.isTrue(reachedHold, "the preview reaches its hold")
  local hold = 0
  while transition:presentationStatus().preview.stage == "hold" and hold <= 40 do
    transition:updateFixed({})
    transition:updateSourceFrame()
    hold = hold + 1
  end
  Assert.equal(transition:presentationStatus().preview.stage, "blend_out", "the hold releases into the blend")
  Assert.isTrue(hold >= 29, "the Action held across the cover must not skip the hold (" .. hold .. ")")
end

function T.a_fresh_action_during_the_hold_shortens_the_wait()
  local transition = eligiblePreviewTransition()
  local guard = 0
  while transition:presentationStatus().preview.stage ~= "hold" and guard <= 16 do
    transition:updateSourceFrame()
    guard = guard + 1
  end
  Assert.equal(transition:presentationStatus().preview.stage, "hold", "the preview reaches its hold")
  transition:updateFixed({ actionPressed = true })
  transition:updateSourceFrame()
  Assert.equal(transition:presentationStatus().preview.stage, "blend_out", "a fresh A ends the remaining hold")
end

function T.an_action_during_the_blend_cannot_force_an_immediate_reveal()
  local transition = eligiblePreviewTransition()
  local guard = 0
  while transition:presentationStatus().preview.stage ~= "hold" and guard <= 16 do
    transition:updateSourceFrame()
    guard = guard + 1
  end
  transition:updateFixed({ actionPressed = true })
  transition:updateSourceFrame()
  Assert.equal(transition:presentationStatus().preview.stage, "blend_out", "a fresh A ends the hold")
  local blend = 0
  while
    transition:presentationStatus().preview ~= nil
    and transition:presentationStatus().preview.stage == "blend_out"
    and blend <= 24
  do
    transition:updateFixed({ actionPressed = true })
    transition:updateSourceFrame()
    blend = blend + 1
  end
  Assert.isNil(transition:presentationStatus().preview, "the blend still completes on its own clock")
  Assert.equal(
    transition.phase,
    FieldTransition.PHASES.fade_in,
    "completing the image blend starts the field fade-in instead of revealing the field"
  )
  Assert.isTrue(blend >= 14, "Action during the reveal cannot force the world sooner (" .. blend .. ")")
end

-- The profile8 preview arrival is preview-owned: it descends through the
-- player's coherent vertical return (eight fixed ticks, from the pre-offset
-- anchor) and faces south during the reveal blend, never the generic
-- destination return/step pair.
function T.a_profile8_preview_owns_its_arrival_without_the_generic_destination_return()
  requirePreviewPhase()
  local observed = {}
  local player = {
    motion = "idle",
    durationTicks = 16,
    progress = 0,
    updateFixed = function(self)
      if self.motion ~= "transition" then
        return false
      end
      self.progress = self.progress + 1
      if self.progress >= self.durationTicks then
        self.motion = "idle"
        self.progress = 0
      end
      return true
    end,
    beginTransitionLadderDownExit = function(self)
      self.motion = "transition"
      self.progress = 0
      self.durationTicks = 16
      return true
    end,
    beginTransitionVerticalReturn = function(self, anchorY, durationTicks)
      observed.verticalReturn = { anchorY = anchorY, durationTicks = durationTicks }
      observed.stageAtReturn = observed.currentStage()
      self.motion = "transition"
      self.progress = 0
      self.durationTicks = durationTicks or 16
      return true
    end,
    beginTransitionStep = function(self, direction)
      observed.step = direction
      self.motion = "walking"
      return true
    end,
    turn = function(self, direction)
      observed.turn = direction
      return true
    end,
    scriptedStep = function()
      error("the preview arrival runs no door egress", 2)
    end,
  }
  local transition, ctx = previewTransition({
    player = player,
    selectPreview = function(_, _, profileId)
      return { imageKey = "preview.day", timeSlot = 1, profileId = profileId }
    end,
  })
  observed.currentStage = function()
    local status = transition:presentationStatus().preview
    return status and status.stage or nil
  end
  startPreviewWarp(transition, ctx.source, FieldTransitionProfile.LADDER_DOWN)
  advanceTo(transition, "idle", 220)
  Assert.equal(transition.phase, "idle", "the profile8 preview completes")
  Assert.notNil(observed.verticalReturn, "the preview arrival descends through the player-owned vertical return")
  Assert.equal(observed.verticalReturn.anchorY, 10, "the return targets the pre-offset destination anchor")
  Assert.equal(
    observed.verticalReturn.durationTicks,
    8,
    "the source's sixteen 60Hz increments become eight fixed ticks"
  )
  Assert.equal(observed.stageAtReturn, "blend_out", "the vertical return runs during the reveal blend")
  Assert.equal(observed.turn, "south", "the arrival faces south")
  Assert.isNil(observed.step, "the preview branch must not append the generic destination step")
end

-- An ordinary door arrival rejoins the follower twice: once at the swap
-- onto the destination map (retail MoveToPlayer onto the committed tile,
-- hidden until the first trail step) and once more when the destination
-- egress step finishes (the egress-end teleport). The ingress keeps the
-- ordinary walk kind so the follower trails the way in; the egress runs
-- as a transition step so it never queues a trail step of its own.
function T.door_arrival_rejoins_the_follower_at_the_swap_and_at_the_egress_end()
  local sourceDoor = doorStub()
  local destinationDoor = doorStub()
  local player = stubPlayer()
  local rejoins = {}
  local transition, source = transitionFixture({
    doorAt = function(runtimeMap)
      if runtimeMap == source then
        return sourceDoor
      end
      return destinationDoor
    end,
    player = player,
    follower = {
      isPresent = function()
        return true
      end,
      recall = function() end,
      rejoin = function(reason)
        rejoins[#rejoins + 1] = reason
      end,
    },
  })
  transition:start(source, makeTrigger("door", DOOR_WARP), "south")
  runUntil(transition, { sourceDoor, destinationDoor }, function()
    return transition.phase == "idle"
  end, 400)
  Assert.equal(transition.phase, "idle", "the door transition completes with a follower present")
  Assert.deepEqual(rejoins, { "warp", "egress" }, "the arrival rejoins at the swap and at the egress end")
  Assert.deepEqual(player.steps, { "north", "south" }, "the choreography walks the ingress and the egress")
  Assert.deepEqual(
    player.kinds,
    { "walk", "transition" },
    "the ingress feeds the follower trail while the egress never does"
  )
end

-- The swap-time and egress-end rejoins are presence-gated: no present
-- partner means no rejoin calls and the choreography still completes.
function T.door_arrival_without_a_present_follower_never_rejoins()
  local sourceDoor = doorStub()
  local destinationDoor = doorStub()
  local player = stubPlayer()
  local rejoins = {}
  local transition, source = transitionFixture({
    doorAt = function(runtimeMap)
      if runtimeMap == source then
        return sourceDoor
      end
      return destinationDoor
    end,
    player = player,
    follower = {
      isPresent = function()
        return false
      end,
      recall = function()
        error("no recall without a present partner", 2)
      end,
      rejoin = function()
        rejoins[#rejoins + 1] = true
      end,
    },
  })
  transition:start(source, makeTrigger("door", DOOR_WARP), "south")
  runUntil(transition, { sourceDoor, destinationDoor }, function()
    return transition.phase == "idle"
  end, 400)
  Assert.equal(transition.phase, "idle", "the door transition completes without a present follower")
  Assert.deepEqual(rejoins, {}, "no rejoin fires without a present partner")
  Assert.deepEqual(player.steps, { "north", "south" }, "the choreography still walks without a follower")
end

-- A covered swap stages the destination's physical window under the cover and
-- advances it a bounded number of steps per tick instead of building it in the
-- frame that finishes loading; the resolution then runs against the finished
-- window and the commit happens only after it is ready.
function T.covered_swap_advances_the_destination_stage_across_cover_ticks()
  local advances = {}
  local ready = false
  local stageReleased = 0
  local fixture
  fixture = outdoorFixture({
    produceDestination = nil,
    loader = {
      requestWarp = function()
        return true
      end,
    },
    resolveDestination = function()
      -- The swap adopts the staged window exactly as production does; the
      -- transition's ownership ends with that transfer.
      Assert.notNil(fixture.transition:takeDestinationStage(), "the resolution adopts the staged destination")
      return {
        destinationMap = { mapId = 60 },
        destinationWarp = { x = 4, z = 14 },
        fieldX = 684,
        fieldZ = 393,
        surfaceId = 0,
        worldY = 0,
        suppression = { mapId = 60, fieldX = 684, fieldZ = 393 },
      }
    end,
  })
  fixture.transition.produceDestination = function()
    return {
      advance = function(_, units)
        advances[#advances + 1] = units
        if #advances >= 3 then
          ready = true
        end
        return ready and 1 or 0
      end,
      isReady = function()
        return ready
      end,
      release = function()
        stageReleased = stageReleased + 1
      end,
    }
  end
  local prepared = 0
  fixture.transition.prepare = function()
    prepared = prepared + 1
    return {}
  end
  fixture.transition:startCoveredSwap(
    fixture.source,
    { warp = { index = 0, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  for _ = 1, 16 do
    if fixture.transition.phase == "idle" then
      break
    end
    step(fixture.transition)
  end
  Assert.equal(#advances, 3, "the destination window was staged over three cover ticks")
  Assert.equal(prepared, 1, "preparation runs once, after the staged window is ready")
  Assert.equal(#fixture.swaps, 1, "the swap commits once")
  Assert.equal(stageReleased, 0, "a committed stage is not released")
end

-- The staging slice belongs to one host update: catch-up fixed ticks of the
-- same update share it and yield once it is spent, while the next host update
-- starts a fresh slice. Source tick timing is never held back by the yield.
function T.destination_slice_is_shared_by_the_fixed_ticks_of_one_host_update()
  local now = 0
  local advances = 0
  local fixture = outdoorFixture({
    clock = function()
      return now
    end,
  })
  fixture.transition.produceDestination = function()
    return {
      advance = function()
        advances = advances + 1
        now = now + 0.005
        return 1
      end,
      isReady = function()
        return false
      end,
      release = function() end,
    }
  end
  fixture.transition:startCoveredSwap(
    fixture.source,
    { warp = { index = 0, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  fixture.transition:beginHostUpdate()
  fixture.transition:updateFixed()
  Assert.equal(fixture.transition.phase, "load_destination", "the covered swap reaches destination staging")
  local firstTick = advances
  Assert.isTrue(firstTick >= 1, "the first drive of a host update stages")
  fixture.transition:updateFixed()
  fixture.transition:updateFixed()
  Assert.equal(advances, firstTick, "catch-up ticks of the same host update yield once the slice is spent")
  fixture.transition:beginHostUpdate()
  fixture.transition:updateFixed()
  Assert.isTrue(advances > firstTick, "the next host update starts a fresh slice")
end

-- Destination readiness is demanded once per transition: once the required
-- closure is ready, later cover ticks advance that immutable destination instead
-- of re-running the logical selection, the exit walk, and the metadata read.
function T.covered_swap_demands_destination_readiness_once()
  local requests = 0
  local advances = 0
  local fixture = outdoorFixture({
    produceDestination = nil,
    loader = {
      requestWarp = function()
        requests = requests + 1
        -- A settled closure must never be re-interrogated: a repeated demand
        -- here would report a stale failure this warp cannot act on.
        if requests > 1 then
          return false, "destination demand repeated"
        end
        return true
      end,
    },
  })
  fixture.transition.produceDestination = function()
    return {
      advance = function()
        advances = advances + 1
        return 0
      end,
      isReady = function()
        return advances >= 3
      end,
      release = function() end,
    }
  end
  fixture.transition:startCoveredSwap(
    fixture.source,
    { warp = { index = 0, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  for _ = 1, 16 do
    if fixture.transition.phase == "idle" then
      break
    end
    step(fixture.transition)
  end
  Assert.equal(requests, 1, "the destination closure is demanded exactly once")
  Assert.isTrue(advances >= 3, "every later cover tick advances the staged destination")
  Assert.equal(#fixture.swaps, 1, "the swap still commits once")
end

-- A destination stage that fails mid-cover releases what it built, aborts to the
-- coherent idle state, and never commits.
function T.aborted_covered_swap_releases_partial_destination_stage()
  local stageReleased = 0
  local fixture = outdoorFixture()
  fixture.transition.produceDestination = function()
    return {
      advance = function()
        error("synthetic destination staging failure", 0)
      end,
      isReady = function()
        return false
      end,
      release = function()
        stageReleased = stageReleased + 1
      end,
    }
  end
  fixture.transition:startCoveredSwap(
    fixture.source,
    { warp = { index = 0, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  for _ = 1, 4 do
    if fixture.transition.phase == "idle" then
      break
    end
    step(fixture.transition)
  end
  Assert.equal(fixture.transition.phase, "idle", "the staging failure aborts to idle")
  Assert.isTrue(
    tostring(fixture.transition.error):find("synthetic destination staging failure", 1, true) ~= nil,
    "the staging failure keeps its cause"
  )
  Assert.equal(stageReleased, 1, "the partial destination stage is released exactly once")
  Assert.equal(#fixture.swaps, 0, "a failed stage never commits")
end

-- A destination stage is owned by the transition until the swap adopts it. A
-- resolution failure after the stage finished releases it through the abort
-- path, so the window and its cell work never survive a failed warp; a field
-- teardown mid-stage releases it through the same owner exactly once.
function T.a_staged_destination_is_released_through_its_owner_until_adopted()
  local stageReleased = 0
  local fixture = outdoorFixture({
    resolveDestination = function()
      error("synthetic resolution failure", 0)
    end,
  })
  fixture.transition.produceDestination = function()
    return {
      advance = function()
        return 0
      end,
      isReady = function()
        return true
      end,
      release = function()
        stageReleased = stageReleased + 1
      end,
    }
  end
  fixture.transition:startCoveredSwap(
    fixture.source,
    { warp = { index = 0, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  for _ = 1, 8 do
    if fixture.transition.phase == "idle" then
      break
    end
    step(fixture.transition)
  end
  Assert.equal(fixture.transition.phase, "idle", "the resolution failure aborts to idle")
  Assert.equal(stageReleased, 1, "an unadopted finished stage is released exactly once")
  Assert.equal(#fixture.swaps, 0, "a failed resolution never commits")

  -- Teardown while the destination is still staging: the same owner drops it.
  local midStageReleased = 0
  local teardownFixture = outdoorFixture()
  teardownFixture.transition.produceDestination = function()
    return {
      advance = function()
        return 0
      end,
      isReady = function()
        return false
      end,
      release = function()
        midStageReleased = midStageReleased + 1
      end,
    }
  end
  teardownFixture.transition:startCoveredSwap(
    teardownFixture.source,
    { warp = { index = 0, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  step(teardownFixture.transition)
  teardownFixture.transition:releaseDestinationStage()
  teardownFixture.transition:releaseDestinationStage()
  Assert.equal(midStageReleased, 1, "field teardown releases the mid-stage destination exactly once")
end

-- A pending destination keeps the covered swap under the cover: the source map
-- and the input lock stay until the staged window is ready, the destination
-- plan is applied exactly once, and an aborted stage releases exactly once.
-- Covered ticks drive the stage one integral unit at a time under the measured
-- slice instead of spending a fixed multi-unit batch per tick.
function T.pending_destination_with_resumable_aggregate_state_stays_covered_until_ready()
  local advances = {}
  local pendingCalls = 2
  local progressed = 0
  local needed = 3
  local ready = false
  local stageReleased = 0
  local plan = { anchorX = 2, anchorZ = 2 }
  local requests = 0
  local resolveCalls = 0
  local observedPlan = nil
  local prepared = 0
  local fixture
  fixture = outdoorFixture({
    produceDestination = nil,
    loader = {
      requestWarp = function()
        requests = requests + 1
        return true
      end,
    },
    resolveDestination = function(_, _, _, _, destinationPlan)
      resolveCalls = resolveCalls + 1
      observedPlan = destinationPlan
      -- The swap adopts the staged window exactly as production does; the
      -- transition's ownership ends with that transfer.
      Assert.notNil(fixture.transition:takeDestinationStage(), "the resolution adopts the staged destination")
      return {
        destinationMap = { mapId = 60 },
        destinationWarp = { x = 4, z = 14 },
        fieldX = 684,
        fieldZ = 393,
        surfaceId = 0,
        worldY = 0,
        suppression = { mapId = 60, fieldX = 684, fieldZ = 393 },
      }
    end,
  })
  local source = fixture.source
  fixture.transition.prepare = function()
    prepared = prepared + 1
    return {}
  end
  fixture.transition.produceDestination = function()
    return {
      plan = plan,
      advance = function(_, units)
        advances[#advances + 1] = units
        if pendingCalls > 0 then
          -- The worker data is not available yet: no progress, still pending.
          pendingCalls = pendingCalls - 1
          return 0
        end
        progressed = progressed + 1
        if progressed >= needed then
          ready = true
        end
        return 1
      end,
      isReady = function()
        return ready
      end,
      release = function()
        stageReleased = stageReleased + 1
      end,
    }
  end
  fixture.transition:startCoveredSwap(
    source,
    { warp = { index = 0, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  -- The pending ticks hold the cover: no swap, no preparation, source kept.
  step(fixture.transition)
  Assert.equal(fixture.transition.phase, "load_destination", "a pending destination keeps the cover")
  Assert.isTrue(fixture.transition.locked, "the input lock holds while the destination pends")
  Assert.equal(#fixture.swaps, 0, "no swap commits while the destination pends")
  Assert.equal(prepared, 0, "no preparation runs while the destination pends")
  Assert.isTrue(fixture.transition.sourceMap == source, "the source map stays until the staged window is ready")
  for _ = 1, 16 do
    if fixture.transition.phase == "idle" then
      break
    end
    step(fixture.transition)
  end
  Assert.equal(fixture.transition.phase, "idle", "the staged destination completes the covered swap")
  Assert.equal(#fixture.swaps, 1, "the destination commits exactly once")
  Assert.equal(prepared, 1, "preparation runs once, after the staged window is ready")
  Assert.equal(resolveCalls, 1, "the destination plan is applied exactly once")
  Assert.isTrue(observedPlan == plan, "resolution sees the staged destination plan")
  Assert.equal(requests, 1, "destination readiness is demanded exactly once")
  Assert.equal(stageReleased, 0, "a committed stage is not released")

  -- Abort variant: a stage that fails mid-cover releases what it built once
  -- and never commits.
  local abortReleased = 0
  local abortFixture = outdoorFixture()
  local abortCalls = 0
  abortFixture.transition.produceDestination = function()
    return {
      advance = function()
        abortCalls = abortCalls + 1
        if abortCalls > 1 then
          error("synthetic resumable staging failure", 0)
        end
        return 0
      end,
      isReady = function()
        return false
      end,
      release = function()
        abortReleased = abortReleased + 1
      end,
    }
  end
  abortFixture.transition:startCoveredSwap(
    abortFixture.source,
    { warp = { index = 0, destinationMapId = 60, destinationWarpId = 0 } },
    "south"
  )
  for _ = 1, 4 do
    if abortFixture.transition.phase == "idle" then
      break
    end
    step(abortFixture.transition)
  end
  Assert.equal(abortFixture.transition.phase, "idle", "the staging failure aborts to idle")
  Assert.equal(abortReleased, 1, "the partial resumable stage is released exactly once")
  Assert.equal(#abortFixture.swaps, 0, "a failed stage never commits")
end

return { tests = T }
