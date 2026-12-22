-- Following-controller ownership: eligibility/active/visible/installed split,
-- committed-anchor trail queue, pause/wait settlement, transition
-- reconciliation, atomic lead replacement, and script queries. The actor
-- manager is real (the owned seam); the party service and player anchor
-- source are scriptable fakes at their documented contracts.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local FieldActorManager = require("libs.hgss.src.actors.FieldActorManager")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldPlayer = require("libs.hgss.src.actors.FieldPlayer")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")
local FieldActorFixture = require("tests.support.FieldActorFixture")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local FollowingMonController = require("libs.hgss.src.field.FollowingMonController")
local Personality = require("libs.mons.src.gen4.Personality")

local T = {}

local POLICY = {
  variableSprites = { first = 101, last = 117, variableBase = 0x4020 },
}

local function terrain()
  return TerrainSurface.new({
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
  })
end

local function runtimeMap(mapId)
  return {
    mapId = mapId or 61,
    mapSection = "test-section",
    mapSectionNativeId = 7,
    followMode = "ALLOW",
    coordinateOrigin = { x = 0, z = 0 },
    scene = {},
    fieldData = { events = { objects = {}, background = {}, warps = {}, coordinates = {} } },
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function()
        return false
      end,
      getLocal = function()
        return { blocked = false, behavior = 0 }
      end,
    },
    terrain = terrain(),
    terrainDependencyHash = "test-terrain",
    fieldRegion = {},
    cameraType = 0,
    mapSymbol = "test-map",
    release = function() end,
    updateAnimated = function() end,
  } --[[@as RuntimeFieldMap]]
end

local function fakeAssets(known)
  local assets = {
    references = {},
    knows = function(_, spriteId)
      return known[spriteId] == true
    end,
    acquire = function(self, spriteId)
      self.references[spriteId] = (self.references[spriteId] or 0) + 1
      return { spriteId = spriteId, visual = FieldActorFixture.visual(spriteId) }
    end,
    release = function(self, spriteId)
      local count = self.references[spriteId] or 0
      assert(count > 0, "unbalanced release of spriteId " .. spriteId)
      self.references[spriteId] = count - 1
    end,
  }
  return assets
end

local function mon(species, personality)
  return {
    species = species or "CHIKORITA",
    form = 0,
    personality = personality or 0x12345678,
    isEgg = false,
    condition = { status = 0, currentHp = 20 },
  }
end

local function service()
  return {
    _revision = 0,
    _slot = nil,
    _mons = {},
    partyRevision = function(self)
      return self._revision
    end,
    leadAliveSlot = function(self)
      return self._slot
    end,
    partyMon = function(self, slot)
      return self._mons[slot]
    end,
    partyCount = function(self)
      local count = 0
      for _ in pairs(self._mons) do
        count = count + 1
      end
      return count
    end,
    setLead = function(self, slot, record)
      self._slot = slot
      if slot ~= nil then
        self._mons[slot] = record
      end
      self._revision = self._revision + 1
    end,
    clearLead = function(self)
      self._slot = nil
      self._revision = self._revision + 1
    end,
  }
end

local function recordingTransition()
  local transition = { starts = 0, clears = 0, balls = {}, nextBallId = 0, instances = {} }
  function transition:start()
    transition.starts = transition.starts + 1
    transition.instances[#transition.instances + 1] = { preludeAge = 0 }
    return true
  end
  function transition:clear()
    transition.clears = transition.clears + 1
  end
  function transition:spawnBall(placement)
    transition.nextBallId = transition.nextBallId + 1
    local ball = {
      id = transition.nextBallId,
      fieldX = placement.fieldX,
      fieldZ = placement.fieldZ,
      worldY = placement.worldY,
      offset = { x = placement.offset.x, y = placement.offset.y, z = placement.offset.z },
      originalOffset = { x = placement.offset.x, z = placement.offset.z },
      large = placement.large,
      facing = placement.facing,
      timer = 0,
      visible = false,
    }
    transition.balls[ball.id] = ball
    return ball.id
  end
  function transition:clearBall(ballId)
    transition.balls[ballId] = nil
  end
  function transition:updateFixed()
    for _, instance in ipairs(transition.instances) do
      instance.preludeAge = instance.preludeAge + 1
      if instance.preludeAge >= 2 and transition.onReveal ~= nil then
        transition.onReveal()
      end
    end
    for _, ball in pairs(transition.balls) do
      ball.timer = ball.timer + 1
      if ball.large and ball.facing == "north" then
        ball.offset.z = ball.originalOffset.z - ball.timer / 4
      end
      ball.visible = ball.timer >= 4
      if ball.timer >= 20 then
        transition.balls[ball.id] = nil
      end
    end
  end
  return transition
end

local function world(options)
  options = options or {}
  local map = options.map or runtimeMap(61)
  local assets = fakeAssets({ [20153] = true, [20154] = true })
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })
  mgr:enterMap(map, FieldEventState.new())
  local player = FieldPlayer.new({
    currentMap = map,
    fieldX = options.fieldX or 4,
    fieldZ = options.fieldZ or 5,
    surfaceId = options.surfaceId == false and nil or options.surfaceId or 0,
    initialWorldY = options.initialWorldY,
    facing = options.facing or "south",
  })
  local svc = service()
  local catalog = CatalogFixture.makeCatalog()
  local transition = nil
  if not options.omitTransition then
    transition = options.transition or recordingTransition()
  end
  local controller = FollowingMonController.new({
    service = svc,
    catalog = catalog,
    actors = mgr,
    playerOf = function()
      return player
    end,
    transition = transition,
    inhibitState = options.inhibitState,
  })
  return {
    mgr = mgr,
    assets = assets,
    map = map,
    player = player,
    svc = svc,
    catalog = catalog,
    controller = controller,
    transition = transition,
  }
end

local function stepSouth(w)
  Assert.isTrue(w.player:tryStep("south"), "the fixture step must commit")
  for _ = 1, 10 do
    w.player:updateFixed({})
  end
  Assert.equal(w.player.motion, "idle", "the step must settle")
end

local function tick(w, count)
  for _ = 1, count or 1 do
    w.controller:update()
  end
end

-- Retire the old actor entry and rebind the player to a fresh destination
-- map, mirroring the production world-swap publication order the
-- controller observes.
local function enterMap(w, mapId)
  local nextMap = runtimeMap(mapId)
  w.mgr:enterMap(nextMap, FieldEventState.new())
  w.player.currentMap = nextMap
  return nextMap
end

-- A destination map whose (4,5) tile keeps a valid surface while the tile
-- directly north of it, (4,6), has no terrain surface at all. Collision
-- still covers both tiles, so only surface selection distinguishes them.
local function northHoleMap(mapId)
  local map = runtimeMap(mapId)
  map.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 32,
        maxZ = 6,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
    },
  })
  return map
end

-- A map whose player tile (4,5) has no terrain plate at all: a hidden birth
-- on the player tile is physically rejected until the terrain is repaired.
local function playerTileHoleMap(mapId)
  local map = runtimeMap(mapId)
  map.terrain = TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = 0,
        minZ = 0,
        maxX = 4,
        maxZ = 5,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        slopeClass = "flat",
      },
    },
  })
  return map
end

local function enterCustomMap(w, map)
  w.mgr:enterMap(map, FieldEventState.new())
  w.player.currentMap = map
  return map
end

-- Drives one scripted player walk through the same fixed-step epoch the
-- production runtime uses, then settles both actors. Returns the tile the
-- player vacated.
local function driveScriptedWalk(w, direction, speed)
  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  local duration = MovementCalibration.SPEED_TICKS[speed]
  w.player:beginScriptedAction({ action = "walk", direction = direction, speed = speed })
  w.controller:update()
  for progress = 1, duration do
    w.player:advanceScriptedAction(progress, duration)
    w.controller:update()
  end
  w.player:commitScriptedAction()
  for _ = 1, 12 do
    w.controller:update()
  end
  return vacated
end

-- One production-ordered ordinary tick: the session advances the player
-- (which starts the step inside the same update) and the follower observes
-- and advances afterwards. Answers true on the player's commit tick.
local function ordinaryTick(w, direction)
  w.player:updateFixed({ pressedDirection = direction })
  if w.player.motion == "idle" then
    return true
  end
  w.controller:update()
  return false
end

-- Drives one ordinary player step over its whole production epoch, holding
-- the follower update on the commit tick exactly like the runtime does when
-- a presented battle claims the field there.
local function driveOrdinaryStep(w, direction)
  for _ = 1, 32 do
    if ordinaryTick(w, direction) then
      return
    end
  end
  error("the fixture step never committed")
end

local function settleTrail(w)
  for _ = 1, 12 do
    w.controller:update()
  end
end

-- A lead swap arriving mid-trail reseats the replacement behind the player:
-- the presented battle that fainted the leader returns with the follower's
-- walk one tick short of its commit, and the new follower must neither start
-- a second tile behind nor catch up by teleporting a whole tile per step.
function T.lead_swap_mid_walk_reseats_the_replacement_and_keeps_interpolated_steps()
  local w = world()
  w.svc:setLead(0, mon("CHIKORITA", 0x12345678))
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  driveOrdinaryStep(w, "south")
  settleTrail(w)
  local resting = assert(w.mgr:getById(partnerId)):getFieldPosition()
  Assert.equal(resting.fieldZ, w.player.fieldZ - 1, "setup settles one tile behind the player")

  -- The next step is in flight when the battle takes the field; the walk is
  -- still owed when the field returns with the next alive mon installed.
  driveOrdinaryStep(w, "south")
  w.svc:setLead(1, mon("TOTODILE", 0x55667788))
  w.controller:update()
  local swapped = assert(w.mgr:getById(partnerId), "the replacement follower publishes in place")
  Assert.equal(
    swapped:getFieldPosition().fieldZ,
    w.player.fieldZ - 1,
    "the replacement follower stands behind the player, never a tile further back"
  )

  -- The following steps trail one tile with the walk's own interpolation:
  -- the follower never jumps a whole tile between fixed ticks.
  for _ = 1, 3 do
    local vacatedZ = w.player.fieldZ
    local startZ = swapped:getWorldPosition().z
    local sawIntermediate = false
    for _ = 1, 32 do
      local committed = ordinaryTick(w, "south")
      local worldZ = swapped:getWorldPosition().z
      Assert.isTrue(math.abs(worldZ - startZ) <= 1, "the follower travels at most one tile per step, never a teleport")
      if committed then
        break
      end
      if math.abs(worldZ - startZ) > 0 and math.abs(worldZ - startZ) < 1 then
        sawIntermediate = true
      end
    end
    Assert.isTrue(sawIntermediate, "the follower walk interpolates between its tiles")
    settleTrail(w)
    swapped = assert(w.mgr:getById(partnerId), "the follower survives the trail")
    Assert.equal(swapped:getFieldPosition().fieldZ, vacatedZ, "the follower settles on the vacated tile")
    Assert.isTrue(w.controller:isMovementSettled(), "the trail settles before the next step")
  end
  w.mgr:dispose()
end

-- A stationary follower owns no presentation action: idling never starts a
-- scripted movement, never leaves an in-flight obligation, and never makes
-- the controller report busy. The partner actor animates through its own
-- visual clock instead.
function T.stationary_follower_owns_no_presentation_action()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 3)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  Assert.isNil(w.controller._action, "a stationary follower holds no movement obligation")
  Assert.isTrue(w.controller:isMovementSettled(), "a stationary follower stays settled")
  local actor = assert(w.mgr:getById(partnerId), "the partner actor is required")
  Assert.equal(actor.pose, "idle", "a stationary follower presents idle, never locomotion")
  Assert.isNil(actor:scriptedMotionState(), "no scripted presentation owns the stationary partner")
  tick(w, 10)
  Assert.isNil(w.controller._action, "idle ticks start no presentation action")
  Assert.isTrue(w.controller:isMovementSettled(), "the follower stays settled while idle")
  w.mgr:dispose()
end

function T.hop_into_ball_runs_the_source_side_jump_shrink_and_release_sequence()
  local w = world({ fieldX = 4, fieldZ = 5, facing = "north" })
  w.svc:setLead(0, mon())
  tick(w, 2)
  w.transition.onReveal = function()
    w.mgr:show("field:partner")
  end
  local partnerId = assert(w.controller:partnerActorId(), "setup installs the partner")
  local actor = assert(w.mgr:getById(partnerId), "the partner actor is required")
  Assert.deepEqual(actor:getFieldPosition(), { fieldX = 4, fieldZ = 6 }, "the nurse hop starts south of the player")

  local function hopTick()
    w.controller:update()
    w.transition:updateFixed()
  end

  Assert.isTrue(w.controller:hopIntoBall(), "an active visible lead starts the hop")
  hopTick()
  Assert.deepEqual(
    actor:getFieldPosition(),
    { fieldX = 4, fieldZ = 6 },
    "the hop waits for settlement before classifying"
  )
  Assert.deepEqual(actor:getPresentationOffset(), { x = 0, y = 0, z = 0 }, "classification starts no jump vector")

  hopTick()
  for _ = 1, MovementCalibration.SPEED_TICKS.normal do
    hopTick()
  end
  Assert.equal(actor:getFieldPosition().fieldX, 3, "the south branch steps west before jumping")
  Assert.equal(actor:getFieldPosition().fieldZ, 6, "the west step keeps the south row")
  for _ = 1, MovementCalibration.SPEED_TICKS.normal do
    hopTick()
  end
  Assert.equal(actor:getFieldPosition().fieldX, 3, "the second aside step keeps the west column")
  Assert.equal(actor:getFieldPosition().fieldZ, 5, "the south branch then steps north beside the player")
  Assert.equal(actor.facing, "north", "the follower faces up before the jump")

  local expectedOffsets = {
    { x = 2 / 16, y = 1 / 16, z = -4 / 16 },
    { x = 4 / 16, y = 3 / 16, z = -8 / 16 },
    { x = 6 / 16, y = 5 / 16, z = -12 / 16 },
    { x = 8 / 16, y = 8 / 16, z = -14 / 16 },
    { x = 10 / 16, y = 11 / 16, z = -16 / 16 },
    { x = 12 / 16, y = 13 / 16, z = -18 / 16 },
    { x = 14 / 16, y = 15 / 16, z = -18 / 16 },
    { x = 16 / 16, y = 15 / 16, z = -18 / 16 },
  }
  for index, expected in ipairs(expectedOffsets) do
    hopTick()
    Assert.deepEqual(actor:getPresentationOffset(), expected, "hop vector update " .. index)
    Assert.equal(actor:getFieldPosition().fieldX, 3, "the jump never mutates the logical X tile")
    Assert.equal(actor:getFieldPosition().fieldZ, 5, "the jump never mutates the logical Z tile")
  end
  Assert.isTrue(actor:isVisible(), "the follower remains visible through all eight jump updates")
  Assert.equal(actor:getPresentationScale(), 1, "the jump itself does not shrink the follower")
  Assert.equal(next(w.transition.balls), nil, "the ball spawns on the state after the final jump update")

  hopTick()
  local ballId = assert(next(w.transition.balls), "the next state spawns the follower ball")
  local ball = assert(w.transition.balls[ballId])
  Assert.equal(ball.timer, 1, "the ball effect advances on its spawn tick")
  Assert.isFalse(ball.visible, "the ball is hidden during the first shrink update")
  Assert.equal(ball.fieldX, 3, "the ball keeps the follower's logical X tile")
  Assert.equal(ball.fieldZ, 5, "the ball keeps the follower's logical Z tile")
  Assert.deepEqual(
    ball.offset,
    { x = 1, y = 15 / 16, z = -18 / 16 + 6 / 16 - 1 / 4 },
    "the ball starts six model units south of the jumped follower and follows the large-mon pull"
  )
  Assert.equal(actor:getPresentationScale(), 1, "shrink update one keeps identity scale")

  for timer = 2, 4 do
    hopTick()
    Assert.equal(ball.timer, timer, "ball shrink timer " .. timer)
    Assert.equal(
      actor:getPresentationScale(),
      1 / timer,
      "shrink update " .. timer .. " uses the source reciprocal scale"
    )
    Assert.equal(
      actor:getPresentationOffset().z,
      -18 / 16 - timer / 4,
      "large follower pull accumulates through shrink update " .. timer
    )
  end
  Assert.isTrue(ball.visible, "the ball becomes visible on the fourth shrink update")
  Assert.isFalse(actor:isVisible(), "the follower hides on the fourth shrink update")

  for timer = 5, 19 do
    hopTick()
    Assert.equal(ball.timer, timer, "the task holds the ball through timer " .. timer)
    Assert.isTrue(ball.visible, "the ball stays visible through timer " .. timer)
    Assert.isFalse(actor:isVisible(), "the follower stays hidden through timer " .. timer)
    Assert.equal(actor:getPresentationScale(), 1 / 4, "the hidden hold keeps the final shrink scale")
  end

  hopTick()
  Assert.equal(next(w.transition.balls), nil, "the twentieth ball update removes the transient ball")
  Assert.deepEqual(
    actor:getFieldPosition(),
    { fieldX = 4, fieldZ = 5 },
    "the task then snaps the follower onto the player tile"
  )
  Assert.equal(actor.facing, "north", "the snap faces north")
  Assert.equal(actor:getPresentationScale(), 1, "the snap restores identity scale")
  Assert.deepEqual(actor:getPresentationOffset(), { x = 0, y = 0, z = 0 }, "the snap clears the render vector")
  Assert.isFalse(actor:isVisible(), "the snap leaves the follower hidden until its release")
  hopTick()
  Assert.equal(w.transition.starts, 0, "finishing the hop does not start the release effect early")

  stepSouth(w)
  Assert.isFalse(actor:isVisible(), "the follower stays hidden while waiting for the next player step")
  hopTick()
  Assert.equal(w.transition.starts, 1, "the next player step consumes the pending release-ball effect")
  Assert.isFalse(actor:isVisible(), "the release ball keeps the follower hidden through its two-tick prelude")
  hopTick()
  Assert.isTrue(actor:isVisible(), "the second release update reveals the follower")
  Assert.equal(w.transition.starts, 1, "later steps do not replay the release effect")
  w.mgr:dispose()
end

function T.hop_into_ball_side_branches_mirror_the_jump_without_walking_aside()
  for _, case in ipairs({
    { facing = "west", expectedX = -2 / 16, label = "east" },
    { facing = "east", expectedX = 2 / 16, label = "west" },
  }) do
    local w = world({ fieldX = 4, fieldZ = 5, facing = case.facing })
    w.svc:setLead(0, mon())
    tick(w, 2)
    local partnerId = assert(w.controller:partnerActorId(), "setup installs the partner")
    local actor = assert(w.mgr:getById(partnerId), "the partner actor is required")
    local start = actor:getFieldPosition()
    Assert.isTrue(w.controller:hopIntoBall(), "the " .. case.label .. " branch starts the hop")
    w.controller:update()
    w.controller:update()
    Assert.equal(actor.facing, "north", "the " .. case.label .. " branch faces north without an aside walk")
    Assert.deepEqual(actor:getFieldPosition(), start, "the " .. case.label .. " branch keeps its logical tile")
    w.controller:update()
    Assert.deepEqual(
      actor:getPresentationOffset(),
      { x = case.expectedX, y = 1 / 16, z = -4 / 16 },
      "the " .. case.label .. " branch mirrors the first jump vector"
    )
    w.mgr:dispose()
  end
end

function T.hop_into_ball_ignores_an_inactive_or_hidden_follower()
  local hidden = world({ facing = "north" })
  hidden.svc:setLead(0, mon())
  tick(hidden, 2)
  hidden.mgr:hide("field:partner")
  Assert.isFalse(hidden.controller:hopIntoBall(), "an already-hidden follower starts no hop")
  Assert.equal(hidden.transition.nextBallId, 0, "a hidden follower spawns no ball")
  hidden.mgr:dispose()

  local inactive = world()
  Assert.isFalse(inactive.controller:hopIntoBall(), "an inactive follower starts no hop")
  Assert.equal(inactive.transition.nextBallId, 0, "an inactive follower spawns no ball")
  inactive.mgr:dispose()
end

-- A restored game opens with the party already present. The follower
-- recreation follows retail FollowMon_InitMapObject/FollowMon_RecreateForMap:
-- the partner is born hidden on the player's own committed tile and is
-- revealed by the first observed trail step, never placed behind the player
-- where an adjacent non-walkable surface could hold it.
function T.initial_map_acquisition_recreates_hidden_on_the_player_tile()
  local w = world({ fieldX = 4, fieldZ = 5, facing = "north" })
  w.controller:rejoin("load")
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "the restored lead installs one partner")
  local actor = assert(w.mgr:getById(partnerId), "the reinstalled partner is a live actor")
  local position = actor:getFieldPosition()
  Assert.equal(position.fieldX, w.player.fieldX, "initial recreation uses the player column")
  Assert.equal(position.fieldZ, w.player.fieldZ, "initial recreation uses the player row")
  Assert.equal(actor.facing, "north", "initial recreation keeps the player facing")
  Assert.isFalse(actor:isVisible(), "initial recreation stays hidden until its first trail step")
  Assert.isTrue(w.controller:isMovementSettled(), "initial recreation starts no follower locomotion")

  driveOrdinaryStep(w, "north")
  settleTrail(w)
  actor = assert(w.mgr:getById(partnerId), "the partner survives the first step")
  Assert.isTrue(actor:isVisible(), "the first trail step reveals the recreated partner")
  Assert.equal(actor:getFieldPosition().fieldX, 4, "the revealed partner rests on the vacated tile")
  Assert.equal(actor:getFieldPosition().fieldZ, 5, "the revealed partner rests on the vacated tile")
  w.mgr:dispose()
end

function T.eligible_lead_installs_behind_the_player()
  local w = world()
  Assert.isFalse(w.controller:isActive(), "an empty party is not active")
  Assert.isNil(w.mgr:partnerId(), "an empty party installs nothing")
  w.svc:setLead(0, mon())
  tick(w, 2)
  Assert.isTrue(w.controller:isActive(), "the gifted lead is active")
  Assert.isTrue(w.controller:isVisible(), "the permitted map is visible")
  local id = w.mgr:partnerId()
  Assert.equal(id, "field:partner", "one partner installs")
  Assert.equal(w.controller:partnerActorId(), "field:partner", "the query reflects the actor")
  local actor = assert(w.mgr:getById("field:partner"))
  Assert.equal(actor.spriteId, 20153, "the Chikorita descriptor selects its visual")
  Assert.equal(actor:getFieldPosition().fieldX, 4, "initial placement is the tile behind the player")
  Assert.equal(actor:getFieldPosition().fieldZ, 4, "initial placement is the tile behind the player")
  Assert.equal(actor.facing, "south", "installation keeps the player facing")
  w.mgr:dispose()
end

function T.mid_map_lead_birth_installs_hidden_but_map_entry_stays_visible()
  local mapEntry = world()
  mapEntry.svc:setLead(0, mon())
  tick(mapEntry, 2)
  local visible = assert(mapEntry.mgr:getById("field:partner"), "a map-entry lead installs a partner")
  Assert.isTrue(visible:isVisible(), "normal map-entry reconstruction remains visible")
  mapEntry.mgr:dispose()

  local midMap = world()
  tick(midMap, 1)
  midMap.svc:setLead(0, mon())
  tick(midMap, 2)
  local hidden = assert(midMap.mgr:getById("field:partner"), "the mid-map lead birth installs a partner")
  Assert.isFalse(hidden:isVisible(), "a newly published mid-map lead starts hidden")
  midMap.mgr:dispose()
end

function T.hidden_birth_retries_after_placement_rejection()
  local map = playerTileHoleMap(61)
  local w = world({ map = map, fieldX = 4, fieldZ = 5, facing = "north", surfaceId = false, initialWorldY = 0 })
  tick(w, 1)
  w.svc:setLead(0, mon())
  tick(w, 1)
  Assert.isNil(w.mgr:partnerId(), "an unplaceable hidden birth remains unpublished")

  w.map.terrain = terrain()
  tick(w, 1)
  local actor = assert(w.mgr:getById("field:partner"), "the hidden birth retries on a later tick")
  Assert.isFalse(actor:isVisible(), "the retry keeps the hidden publication intent")
  Assert.equal(actor:getFieldPosition().fieldX, 4, "the retried hidden birth stands on the player column")
  Assert.equal(actor:getFieldPosition().fieldZ, 5, "the retried hidden birth stands on the player row")
  w.mgr:dispose()
end

function T.invalidated_hidden_birth_does_not_apply_to_a_replacement_lead()
  local map = playerTileHoleMap(61)
  local w = world({ map = map, fieldX = 4, fieldZ = 5, facing = "north", surfaceId = false, initialWorldY = 0 })
  tick(w, 1)
  w.svc:setLead(0, mon("CHIKORITA"))
  tick(w, 1)
  Assert.isNil(w.mgr:partnerId(), "the first lead is still waiting for placement")

  w.map.terrain = terrain()
  w.svc:setLead(0, mon("TOTODILE"))
  tick(w, 1)
  local actor = assert(w.mgr:getById("field:partner"), "the replacement lead publishes")
  Assert.isTrue(actor:isVisible(), "a replacement lead does not inherit stale hidden intent")
  w.mgr:dispose()
end

function T.partner_source_state_reads_the_generated_object_parameter_nibble()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  Assert.equal(w.controller:partnerSourceState(), 4, "the source state masks the generated object parameter")
  w.mgr:dispose()
end

function T.ineligible_leads_never_install()
  local w = world()
  w.svc:setLead(0, mon("EEVEE"))
  tick(w, 2)
  Assert.isFalse(w.controller:isActive(), "a lead without a follower visual is not active")
  Assert.isNil(w.mgr:partnerId(), "no visual installs no actor")
  w.svc:clearLead()
  tick(w, 2)
  Assert.isFalse(w.controller:isActive(), "an empty party is not active")
  Assert.isNil(w.mgr:partnerId(), "clearing installs nothing")
  w.mgr:dispose()
end

-- The live party query answers from current party state without waiting for
-- reconciliation: empty and ineligible parties read false, eligible leads
-- of either gender read true, and the query never installs, replaces, or
-- clears the reconciled lead.
function T.live_party_query_answers_without_touching_the_reconciled_lead()
  local w = world()
  Assert.isFalse(w.controller:isSourceActive(), "an empty party holds no live lead")
  Assert.isNil(w.controller._lead, "the query installs no reconciled lead")
  w.svc:setLead(0, mon("EEVEE"))
  Assert.isFalse(w.controller:isSourceActive(), "a lead without a follower visual holds no live lead")
  Assert.isNil(w.controller._lead, "an ineligible query still installs nothing")
  local malePid, femalePid
  for pid = 0, 600 do
    local gender = Personality.gender(31, pid)
    if gender == "male" and malePid == nil then
      malePid = pid
    end
    if gender == "female" and femalePid == nil then
      femalePid = pid
    end
  end
  assert(malePid ~= nil and femalePid ~= nil, "the fixture ratio must yield both genders")
  w.svc:setLead(0, mon("CHIKORITA", malePid))
  Assert.isTrue(w.controller:isSourceActive(), "an eligible male lead is live before reconciliation")
  Assert.isNil(w.controller._lead, "the query still installs no reconciled lead")
  w.svc:setLead(0, mon("CHIKORITA", femalePid))
  Assert.isTrue(w.controller:isSourceActive(), "an eligible female lead is live before reconciliation")
  Assert.isNil(w.controller._lead, "the query still installs no reconciled lead")
  tick(w, 2)
  local installed = assert(w.controller._lead, "reconciliation installs the lead")
  Assert.equal(installed.species, "CHIKORITA", "reconciliation keeps the live lead")
  Assert.isTrue(w.controller:isSourceActive(), "the installed lead stays live")
  w.svc:clearLead()
  Assert.isFalse(w.controller:isSourceActive(), "clearing the party reads inactive immediately")
  Assert.equal(w.controller._lead, installed, "the query never clears the reconciled lead")
  w.mgr:dispose()
end

function T.partner_replays_committed_anchors_and_settles()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  stepSouth(w)
  tick(w, 2)
  Assert.isFalse(w.controller:isMovementSettled(), "a queued anchor keeps the follower busy")
  tick(w, 30)
  local actor = assert(w.mgr:getById("field:partner"), "the partner survives the trail")
  Assert.equal(actor:getFieldPosition().fieldX, 4, "the partner replays the vacated tile")
  Assert.equal(actor:getFieldPosition().fieldZ, 5, "the partner replays the vacated tile")
  Assert.isTrue(w.controller:isMovementSettled(), "the drained queue settles")
  w.mgr:dispose()
end

function T.pause_retains_the_queue_and_resume_drains_it()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  w.controller:setMovementPaused(true)
  w.controller:setMovementPaused(true)
  stepSouth(w)
  tick(w, 20)
  local actor = assert(w.mgr:getById("field:partner"))
  Assert.equal(actor:getFieldPosition().fieldZ, 4, "a paused follower holds its tile")
  -- A paused queue is retained, not drained, so a wait issued while paused
  -- settles instead of hanging: settlement never means "queue empty" alone.
  Assert.isTrue(w.controller:isMovementSettled(), "a paused follower never hangs a wait")
  w.controller:setMovementPaused(false)
  tick(w, 30)
  actor = assert(w.mgr:getById("field:partner"))
  Assert.equal(actor:getFieldPosition().fieldZ, 5, "resume replays the retained anchor")
  Assert.isTrue(w.controller:isMovementSettled(), "the drained queue settles after resume")
  w.mgr:dispose()
end

function T.overlong_paused_queue_reconciles_instead_of_replaying()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  w.controller:setMovementPaused(true)
  for _ = 1, 10 do
    stepSouth(w)
    tick(w, 2)
  end
  Assert.equal(w.player.fieldZ, 15, "ten steps commit while paused")
  w.controller:setMovementPaused(false)
  tick(w, 40)
  local actor = assert(w.mgr:getById("field:partner"))
  Assert.equal(
    actor:getFieldPosition().fieldZ,
    14,
    "the overlong queue snaps behind the player instead of replaying stale anchors"
  )
  Assert.isTrue(w.controller:isMovementSettled(), "the reconciled queue settles")
  w.mgr:dispose()
end

-- The follower movement mode is controller-owned runtime state: a new
-- controller free-follows, each semantic mode sets without starting actor
-- movement by itself, repeats are idempotent, the latest set wins, and
-- anything outside the semantic trio is a programmer fault.
function T.movement_mode_defaults_to_free_follow()
  local w = world()
  Assert.equal(w.controller._movementType, "follow_player", "a new controller free-follows")
  Assert.isTrue(w.controller:isMovementSettled(), "a new controller has no in-flight movement")
  w.mgr:dispose()
end

function T.movement_mode_sets_start_no_actor_movement()
  for _, mode in ipairs({ "follow_player", "follow_transition_a", "follow_transition_b" }) do
    local w = world()
    w.svc:setLead(0, mon())
    tick(w, 2)
    local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
    local before = assert(w.mgr:getPosition(partnerId), "the partner position is required")
    w.controller:setMovementType(mode)
    w.controller:setMovementType(mode)
    Assert.equal(w.controller._movementType, mode, "a repeated set keeps the mode without faulting")
    local after = assert(w.mgr:getPosition(partnerId), "the partner survives the mode sets")
    Assert.equal(after.fieldX, before.fieldX, mode .. " must not displace the partner")
    Assert.equal(after.fieldZ, before.fieldZ, mode .. " must not displace the partner")
    Assert.isTrue(w.controller:isMovementSettled(), mode .. " must start no actor movement by itself")
    w.mgr:dispose()
  end
end

function T.movement_mode_keeps_the_latest_transition_identity()
  local w = world()
  w.controller:setMovementType("follow_transition_a")
  w.controller:setMovementType("follow_transition_b")
  Assert.equal(
    w.controller._movementType,
    "follow_transition_b",
    "the latest set wins even when both modes share transition behavior"
  )
  w.mgr:dispose()
end

-- An accepted mode set is a movement reset boundary: it cancels the
-- in-flight trail through the actor owner, clears the retained queue,
-- rebaselines player observation to the live transaction and commit, and
-- keeps the pause latch. Steps committed from a dropped start never replay,
-- while steps begun after the set trail fresh under the new mode.
function T.mode_change_clears_stale_trail_and_rebaselines_while_keeping_pause()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  local home = assert(w.mgr:getPosition(partnerId), "the partner position is required")

  Assert.isTrue(w.player:tryStep("south"), "the fixture step must start")
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "the trail starts while the player step is in flight")
  w.controller:setMovementType("follow_transition_a")
  Assert.equal(w.controller._movementType, "follow_transition_a", "the new mode stores")
  Assert.isNil(w.controller._action, "the accepted set holds no in-flight obligation")
  Assert.equal(#w.controller._queue, 0, "the accepted set clears the retained queue")
  Assert.isNil(
    assert(w.mgr:getById(partnerId), "the partner survives the mode set"):scriptedMotionState(),
    "the accepted set cancels the trail through the actor owner"
  )
  for _ = 1, 10 do
    w.player:updateFixed({})
  end
  Assert.equal(w.player.motion, "idle", "the player step still commits")
  tick(w, 20)
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the dropped step")
  Assert.equal(actor:getFieldPosition().fieldX, home.fieldX, "the dropped start never replays from its commit")
  Assert.equal(actor:getFieldPosition().fieldZ, home.fieldZ, "the dropped start never replays from its commit")
  Assert.isTrue(w.controller:isMovementSettled(), "the dropped step settles without movement")

  w.controller:setMovementPaused(true)
  Assert.isTrue(w.player:tryStep("south"), "the paused step must start")
  w.controller:update()
  Assert.equal(#w.controller._queue, 1, "the paused step retains its obligation")
  local queuedTx = assert(w.player:movementTransaction(), "the paused step publishes its transaction")
  w.controller:setMovementType("follow_transition_b")
  Assert.equal(w.controller._movementType, "follow_transition_b", "the second mode stores")
  Assert.equal(#w.controller._queue, 0, "the accepted set clears the paused obligation")
  Assert.isTrue(w.controller._paused, "the accepted set preserves the pause latch")
  Assert.equal(
    w.controller._lastMovementTransactionRevision,
    queuedTx.revision,
    "the accepted set rebaselines to the live transaction"
  )
  for _ = 1, 10 do
    w.player:updateFixed({})
  end
  Assert.equal(w.player.motion, "idle", "the paused player step still commits")
  tick(w, 5)
  Assert.equal(#w.controller._queue, 0, "the dropped commit never re-enqueues while paused")
  w.controller:setMovementPaused(false)
  tick(w, 5)
  actor = assert(w.mgr:getById(partnerId), "the partner survives the release")
  Assert.equal(actor:getFieldPosition().fieldX, home.fieldX, "release replays no dropped history")
  Assert.equal(actor:getFieldPosition().fieldZ, home.fieldZ, "release replays no dropped history")
  Assert.isTrue(w.controller:isMovementSettled(), "the follower stays settled after the release")
  w.mgr:dispose()
end

function T.movement_mode_rejects_values_outside_the_semantic_trio()
  local w = world()
  for _, bad in ipairs({ "jump", "follow_swimmer", "", "FOLLOW_PLAYER", "stationary" }) do
    Assert.throws(function()
      w.controller:setMovementType(bad)
    end, "an unknown mode must fail, got: " .. tostring(bad))
  end
  local raw = 48
  Assert.throws(function()
    w.controller:setMovementType(raw --[[@as string]])
  end, "a raw source selector must never reach the runtime setter")
  Assert.equal(w.controller._movementType, "follow_player", "a rejected set keeps the previous mode")
  w.mgr:dispose()
end

function T.teleport_snaps_the_partner_and_drops_stale_anchors()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  stepSouth(w)
  tick(w, 2)
  w.player:setScriptPosition({ fieldX = 20, fieldZ = 20 })
  tick(w, 3)
  local actor = assert(w.mgr:getById("field:partner"), "the partner survives the discontinuity")
  Assert.equal(actor:getFieldPosition().fieldX, 20, "the snap lands behind the player")
  Assert.equal(actor:getFieldPosition().fieldZ, 19, "the snap lands behind the player")
  Assert.isTrue(w.controller:isMovementSettled(), "stale anchors never replay after a snap")
  w.mgr:dispose()
end

function T.map_change_clears_the_queue_and_reinstalls()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  w.controller:setMovementPaused(true)
  tick(w, 2)
  Assert.isTrue(w.controller._paused, "ordinary same-map updates retain the object pause")
  stepSouth(w)
  tick(w, 2)
  local nextMap = runtimeMap(62)
  w.mgr:enterMap(nextMap, FieldEventState.new())
  w.player.currentMap = nextMap
  tick(w, 3)
  local actor = assert(w.mgr:getById("field:partner"), "the new map reinstalls the partner")
  Assert.equal(actor.mapId, 62, "the reinstalled actor belongs to the new map")
  Assert.isFalse(w.controller._paused, "map replacement clears the old object's pause")
  Assert.isTrue(w.controller:isMovementSettled(), "the old-map queue does not survive")
  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  stepSouth(w)
  tick(w, 20)
  actor = assert(w.mgr:getById("field:partner"), "the new follower remains installed")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "new-map follow reaches the vacated tile")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "new-map follow starts without an old pause")
  w.mgr:dispose()
end

-- The durable inhibit bit suppresses the follower on every reveal path and is
-- released at the source map-entry boundary, including a seamless connection:
-- the authored event's own hide never outlives the map it belongs to.
function T.the_source_map_entry_releases_the_durable_inhibit_bit()
  local FollowingMonState = require("libs.hgss.src.save.FollowingMonState")
  local inhibitState = FollowingMonState.new()
  local w = world({ inhibitState = inhibitState })
  w.svc:setLead(0, mon())
  tick(w, 2)
  Assert.equal(w.mgr:partnerId(), "field:partner", "the permitted map installs the follower")

  w.controller:setInhibited(true)
  tick(w, 2)
  Assert.isNil(w.mgr:partnerId(), "the inhibited follower never appears")
  Assert.isTrue(inhibitState:isInhibited(), "the durable bit keeps its written state")

  -- A party change on the same map still honors the bit.
  w.svc:setLead(0, mon("TOTODILE"))
  tick(w, 2)
  Assert.isNil(w.mgr:partnerId(), "a party change never reveals an inhibited follower")

  -- The next map entry releases the bit and republishes the follower.
  local nextMap = runtimeMap(62)
  w.mgr:enterMap(nextMap, FieldEventState.new())
  w.player.currentMap = nextMap
  tick(w, 3)
  Assert.isFalse(inhibitState:isInhibited(), "the source map entry clears the inhibit bit")
  Assert.equal(w.mgr:partnerId(), "field:partner", "the new map installs the follower again")
  w.mgr:dispose()
end

function T.party_swap_replaces_atomically_and_keeps_pause()
  local w = world()
  w.svc:setLead(0, mon("CHIKORITA"))
  tick(w, 2)
  w.controller:setMovementPaused(true)
  w.svc:setLead(0, mon("TOTODILE"))
  tick(w, 2)
  Assert.equal(w.mgr:partnerId(), "field:partner", "exactly one partner survives the swap")
  Assert.equal(w.mgr:getById("field:partner").spriteId, 20154, "the new lead visual publishes")
  Assert.equal(w.assets.references[20153] or 0, 0, "the old visual releases after publication")
  Assert.isTrue(w.controller:isMovementSettled(), "swap clears the queue without motion")
  w.controller:setMovementPaused(false)
  w.mgr:dispose()
end

-- A coordinate script resets the follower on the player's commit tick,
-- before the follower's own update commits its trail walk. Settling lands
-- the walk on its destination; rolling it back would leave the follower a
-- second tile behind with a permanent one-tile lag.
function T.reset_on_the_commit_tick_settles_the_walk_on_its_destination()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  driveOrdinaryStep(w, "south")
  settleTrail(w)
  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  driveOrdinaryStep(w, "south")
  w.controller:resetMovement()
  w.controller:update()
  local position = assert(w.mgr:getById("field:partner")):getFieldPosition()
  Assert.equal(position.fieldX, vacated.fieldX, "the settled walk lands on the vacated tile")
  Assert.equal(position.fieldZ, vacated.fieldZ, "the settled walk lands on the vacated tile")
  Assert.isTrue(w.controller:isMovementSettled(), "the reset leaves no trail obligation")
  settleTrail(w)
  position = assert(w.mgr:getById("field:partner")):getFieldPosition()
  Assert.equal(position.fieldZ, vacated.fieldZ, "no stale anchor replays after the reset")
  w.mgr:dispose()
end

-- A lead swap resets the follower the way a map change does: whatever trail
-- the old lead still owed is dropped and the replacement stands behind the
-- player. Setup pauses movement so the paused follower lags further back than
-- one tile, so a replayed backlog would be visible as a stale catch-up.
function T.lead_swap_from_a_paused_lag_drops_the_owed_trail()
  local w = world()
  w.svc:setLead(0, mon("CHIKORITA"))
  tick(w, 2)
  w.controller:setMovementPaused(true)
  stepSouth(w)
  tick(w, 2)
  stepSouth(w)
  tick(w, 2)
  local actor = assert(w.mgr:getById("field:partner"))
  Assert.equal(actor:getFieldPosition().fieldZ, 4, "setup: the paused follower lags behind its owed trail")

  w.svc:setLead(1, mon("TOTODILE", 0x55667788))
  tick(w, 1)
  actor = assert(w.mgr:getById("field:partner"), "the replacement publishes")
  Assert.equal(actor.spriteId, 20154, "the new lead visual publishes")
  Assert.equal(actor:getFieldPosition().fieldX, w.player.fieldX, "the replacement stands behind the player")
  Assert.equal(actor:getFieldPosition().fieldZ, w.player.fieldZ - 1, "the replacement stands behind the player")
  Assert.isTrue(w.controller:isMovementSettled(), "the replacement owes no trail")

  w.controller:setMovementPaused(false)
  tick(w, 30)
  actor = assert(w.mgr:getById("field:partner"))
  Assert.equal(actor:getFieldPosition().fieldZ, w.player.fieldZ - 1, "no stale trail replays after the swap")
  local vacatedZ = w.player.fieldZ
  driveOrdinaryStep(w, "south")
  settleTrail(w)
  actor = assert(w.mgr:getById("field:partner"))
  Assert.equal(actor:getFieldPosition().fieldZ, vacatedZ, "the next step trails exactly one tile")
  w.mgr:dispose()
end

function T.lost_lead_clears_without_ghosts()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  Assert.notNil(w.mgr:partnerId(), "setup installs the partner")
  w.svc:clearLead()
  tick(w, 2)
  Assert.isFalse(w.controller:isActive(), "a lost lead deactivates")
  Assert.isNil(w.mgr:partnerId(), "clearing removes the actor")
  Assert.equal(w.assets.references[20153] or 0, 0, "clearing releases the visual")
  w.mgr:dispose()
end

function T.script_queries_report_live_partner_and_settlement_state()
  local w = world()
  Assert.isFalse(w.controller:isActive(), "no partner means inactive")
  w.svc:setLead(0, mon())
  tick(w, 2)
  Assert.isTrue(w.controller:isActive(), "a lead installs the partner")
  Assert.isTrue(w.controller:isMovementSettled(), "an idle installed partner is settled")
  w.player:turn("north")
  w.controller:facePlayer()
  Assert.equal(w.mgr:getById("field:partner").facing, "south", "face turns the partner toward the player")
  w.mgr:dispose()
end

function T.cutscene_hide_reuses_next_step_latch_and_restores_only_captured_visibility()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local actorId = assert(w.controller:partnerActorId(), "setup installs the partner")
  local actor = assert(w.mgr:getById(actorId), "the partner actor is available")
  local position = actor:getWorldPosition()
  local lease = w.controller:hideUntilNextStep()
  Assert.isFalse(w.mgr:isVisible(actorId), "the cutscene hides the follower in place")
  Assert.isTrue(w.controller._rejoinHidden, "the cutscene arms the existing next-step reveal latch")
  local hiddenPosition = actor:getWorldPosition()
  Assert.equal(hiddenPosition.x, position.x, "hiding preserves world X")
  Assert.equal(hiddenPosition.y, position.y, "hiding preserves world Y")
  Assert.equal(hiddenPosition.z, position.z, "hiding preserves world Z")
  Assert.isTrue(w.controller:restoreCutsceneHide(lease), "the captured follower hide lease restores")
  Assert.isTrue(w.mgr:isVisible(actorId), "abort restores the previously visible follower")
  Assert.isFalse(w.controller._rejoinHidden, "abort restores the prior next-step latch")

  w.mgr:hide(actorId)
  local hiddenLease = w.controller:hideUntilNextStep()
  Assert.isTrue(w.controller:restoreCutsceneHide(hiddenLease), "a hidden follower lease restores")
  Assert.isFalse(w.mgr:isVisible(actorId), "abort preserves a follower that was already hidden")
  w.mgr:dispose()
end

function T.recall_without_an_installed_follower_is_a_noop()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  w.mgr.partnerId = function()
    return nil
  end
  Assert.isTrue(w.controller:isVisible(), "the map permits a follower")
  Assert.isNil(w.controller:partnerActorId(), "the lead has not installed a partner actor")
  Assert.isFalse(w.controller:recallToPlayer(), "recall requires an installed partner")
  w.mgr:dispose()
end

function T.traversal_recall_restores_the_captured_follower_placement()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local actorId = assert(w.controller:partnerActorId())
  local before = assert(w.mgr:getPosition(actorId))
  local facing = w.mgr:getFacing(actorId)
  local lease = assert(w.controller:recallToPlayerForTraversal())
  Assert.isTrue(w.controller:restoreTraversalRecall(lease))
  Assert.deepEqual(w.mgr:getPosition(actorId), before, "abort restores the original tile")
  Assert.equal(w.mgr:getFacing(actorId), facing, "abort restores the original facing")
  Assert.isTrue(w.mgr:isVisible(actorId), "abort restores the original visibility")
  w.mgr:dispose()
end

function T.traversal_recall_spawns_a_recall_ball_before_hiding()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local actorId = assert(w.controller:partnerActorId())
  local before = assert(w.mgr:getPosition(actorId))
  Assert.equal(next(w.transition.balls), nil, "no ball before the traversal recall")
  local lease = assert(w.controller:recallToPlayerForTraversal())
  local ballId = assert(lease.ballId, "the traversal recall retains its ball for cancellation")
  local ball = assert(w.transition.balls[ballId], "the traversal recall spawns its pokeball")
  Assert.equal(ball.fieldX, before.fieldX, "the ball keeps the follower's tile")
  Assert.equal(ball.fieldZ, before.fieldZ, "the ball keeps the follower's row")
  Assert.isFalse(w.controller:isPartnerVisible(), "the follower hides as the ball appears")
  Assert.isTrue(w.controller:restoreTraversalRecall(lease))
  Assert.equal(w.transition.balls[ballId], nil, "abort clears the transient ball")
  w.mgr:dispose()
end

function T.failed_replacement_raises_and_keeps_the_old_actor()
  local w = world()
  local assets = fakeAssets({ [20153] = true })
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })
  local map = runtimeMap(61)
  mgr:enterMap(map, FieldEventState.new())
  local player = FieldPlayer.new({ currentMap = map, fieldX = 4, fieldZ = 5, surfaceId = 0, facing = "south" })
  local svc = service()
  local controller = FollowingMonController.new({
    service = svc,
    catalog = CatalogFixture.makeCatalog(),
    actors = mgr,
    playerOf = function()
      return player
    end,
    transition = recordingTransition(),
  })
  svc:setLead(0, mon("CHIKORITA"))
  controller:update()
  controller:update()
  Assert.notNil(mgr:partnerId(), "setup installs the partner")
  -- TOTODILE carries a follower descriptor the actor set never compiled, so
  -- the replacement is a data failure, never a silent retry.
  svc:setLead(0, mon("TOTODILE"))
  local err = Assert.throws(function()
    controller:update()
  end)
  Assert.isTrue(Errors.is(err), "a missing replacement visual is a structured failure")
  Assert.equal(err.code, FieldErrors.ACTOR_PARTNER_VISUAL_MISSING, "the failure names the missing partner visual")
  Assert.equal(mgr:getById("field:partner").spriteId, 20153, "the old actor survives the failed acquisition")
  Assert.equal(assets.references[20153], 1, "the old visual keeps its single reference")
  mgr:dispose()
  w.mgr:dispose()
end

-- Ordinary following starts in the same fixed-step epoch as the player
-- step: once the player begins a normal walk, the follower is already
-- walking toward the vacated tile before the player commits, instead of
-- waiting a whole step and replaying the trail afterwards.
function T.ordinary_follow_starts_before_the_player_commits()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  local installed = assert(w.mgr:getById(partnerId), "the partner actor is required")
  local startWorldZ = installed:getWorldPosition().z
  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }

  Assert.isTrue(w.player:tryStep("south"), "the fixture step must start")
  Assert.isTrue(w.player.motion ~= "idle", "the player step is in flight")
  -- The same fixed-step epoch the production runtime uses: the player has
  -- resolved and begun, and following observes before the player advances.
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "the follower starts while the player step is still in flight")
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the step start")
  Assert.equal(actor.pose, "walk", "the follower walks while the player step is in flight")
  Assert.equal(actor.facing, "south", "the follower faces the vacated tile")

  -- Mid-step both actors are in flight on the same interval.
  for _ = 1, 3 do
    w.player:updateFixed({})
    w.controller:update()
  end
  Assert.isTrue(w.player.motion ~= "idle", "the player is still in flight mid-step")
  actor = assert(w.mgr:getById(partnerId), "the partner survives mid-step")
  Assert.equal(actor.pose, "walk", "the follower is still walking mid-step")
  Assert.isTrue(actor:getWorldPosition().z > startWorldZ, "the follower has visibly left its original tile")

  -- Both settle on the normal walk boundary with the follower on the tile
  -- the player vacated, not on the player destination.
  for _ = 1, 12 do
    if w.player.motion ~= "idle" then
      w.player:updateFixed({})
    end
    w.controller:update()
  end
  Assert.equal(w.player.motion, "idle", "the player step completes")
  Assert.equal(w.player.fieldZ, vacated.fieldZ + 1, "the player commits one tile south")
  actor = assert(w.mgr:getById(partnerId), "the partner survives the step")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "the follower targets the vacated tile")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "the follower targets the vacated tile")
  Assert.isTrue(w.controller:isMovementSettled(), "the ordinary follow settles")
  w.mgr:dispose()
end

-- Consuming a step at movement start must not make the later commit
-- revision replay the same vacated tile a second time. After one ordinary
-- follow completes, idle ticks stay settled, and a genuine discontinuity
-- still restores the follower behind the player.
function T.observed_step_is_never_replayed_from_the_commit()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }

  Assert.isTrue(w.player:tryStep("south"), "the fixture step must start")
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "the follower starts while the player step is still in flight")
  -- A second observation of the same started step is idempotent: the
  -- follower keeps its one in-flight walk instead of starting over.
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "a repeated observation starts no second walk")

  for _ = 1, 12 do
    if w.player.motion ~= "idle" then
      w.player:updateFixed({})
    end
    w.controller:update()
  end
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the step")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "the follower sits on the vacated tile")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "the follower sits on the vacated tile")
  Assert.isTrue(w.controller:isMovementSettled(), "the ordinary follow settles")

  -- The later commit revision must not enqueue the already-consumed tile
  -- again: idle ticks never restart the follower.
  tick(w, 10)
  actor = assert(w.mgr:getById(partnerId), "the partner survives idle ticks")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "no duplicate walk replays the consumed tile")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "no duplicate walk replays the consumed tile")
  Assert.isTrue(w.controller:isMovementSettled(), "the follower stays settled while idle")

  -- A genuine discontinuity still repairs through the existing snap path.
  w.player:setScriptPosition({ fieldX = 20, fieldZ = 20 })
  tick(w, 3)
  actor = assert(w.mgr:getById(partnerId), "the partner survives the discontinuity")
  Assert.equal(actor:getFieldPosition().fieldX, 20, "the snap lands behind the player")
  Assert.equal(actor:getFieldPosition().fieldZ, 19, "the snap lands behind the player")
  Assert.isTrue(w.controller:isMovementSettled(), "stale anchors never replay after a snap")
  w.mgr:dispose()
end

-- A follower attached after history seeds the current revision instead of
-- replaying the completed step: installing behind the settled player starts
-- no walk toward the old vacated tile.
function T.late_attach_ignores_completed_history()
  local w = world()
  stepSouth(w)
  Assert.equal(w.player.fieldZ, 6, "the pre-attach step commits before the follower exists")
  w.svc:setLead(0, mon())
  tick(w, 3)
  local partnerId = assert(w.mgr:partnerId(), "the late attach still installs the partner")
  local actor = assert(w.mgr:getById(partnerId), "the partner actor is required")
  Assert.equal(actor:getFieldPosition().fieldX, 4, "the late attach installs behind the settled player")
  Assert.equal(actor:getFieldPosition().fieldZ, 5, "the late attach installs behind the settled player")
  Assert.isTrue(w.controller:isMovementSettled(), "the completed step replays no walk")
  tick(w, 10)
  actor = assert(w.mgr:getById(partnerId), "the partner survives idle ticks")
  Assert.equal(actor:getFieldPosition().fieldX, 4, "idle ticks start no replay of the historical step")
  Assert.equal(actor:getFieldPosition().fieldZ, 5, "idle ticks start no replay of the historical step")
  Assert.isTrue(w.controller:isMovementSettled(), "the follower stays settled while idle")
  w.mgr:dispose()
end

-- A scripted walk in a transition movement mode trails exactly like an
-- ordinary walk: the follower starts toward the vacated tile in the same
-- fixed-step epoch the scripted step begins, walks (never jumps) while the
-- player step is in flight, and settles onto the vacated tile with the
-- same stable actor it installed.
function T.transition_mode_scripted_walk_starts_the_trail_before_the_player_commits()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  w.controller:setMovementType("follow_transition_a")
  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  local startWorldY = assert(w.mgr:getById(partnerId), "the partner actor is required"):getWorldPosition().y

  w.player:beginScriptedAction({ action = "walk", direction = "south", speed = "normal" })
  Assert.isTrue(w.player:isScriptedMoving(), "the scripted walk is in flight")
  -- The same fixed-step epoch the production runtime uses: the script has
  -- resolved and begun, and following observes before anything advances.
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "the follower starts while the scripted step is still in flight")
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the scripted step start")
  Assert.equal(actor.pose, "walk", "the follower walks while the scripted step is in flight")
  local motion = assert(actor:scriptedMotionState(), "the follower has an active presentation")
  Assert.equal(motion.action, "walk", "the scripted trail walks toward the vacated tile, never jumps")

  for progress = 1, 4 do
    w.player:advanceScriptedAction(progress, 8)
    w.controller:update()
  end
  actor = assert(w.mgr:getById(partnerId), "the partner survives mid-step")
  Assert.near(
    assert(actor:getWorldPosition().y, "the partner height is required"),
    assert(startWorldY, "the trail start height is required"),
    1e-9,
    "the trail holds its height mid-step instead of jumping"
  )
  for progress = 5, 8 do
    w.player:advanceScriptedAction(progress, 8)
    w.controller:update()
  end
  w.player:commitScriptedAction()
  for _ = 1, 12 do
    w.controller:update()
  end
  Assert.equal(w.player.fieldZ, vacated.fieldZ + 1, "the scripted step commits one tile south")
  actor = assert(w.mgr:getById(partnerId), "the partner survives the scripted step")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "the follower settles onto the vacated tile")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "the follower settles onto the vacated tile")
  Assert.equal(w.mgr:partnerId(), partnerId, "an adjacent scripted trail keeps the stable actor")
  Assert.isTrue(w.controller:isMovementSettled(), "the scripted follow settles")
  w.mgr:dispose()
end

-- A script that drives the partner actor itself (source ApplyMovement
-- obj_partner_poke) owns the actor's single action slot: an observed player
-- step must not start a second walk through the same actor, and the script's
-- own movement must survive untouched without leaving a stale trail.
function T.scripted_partner_motion_supersedes_the_observed_player_step()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  local scriptedStart = assert(w.mgr:getPosition(partnerId), "the partner position is required")
  local duration = MovementCalibration.actionTicks({ action = "walk", direction = "north", speed = "normal" })
  w.mgr:setFacing(partnerId, "north")
  w.mgr:beginScriptedAction(partnerId, { action = "walk", direction = "north", speed = "normal" })
  w.player:beginScriptedAction({ action = "walk", direction = "south", speed = "normal" })

  w.controller:update()
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the scripted step start")
  local motion = assert(actor:scriptedMotionState(), "the script's own motion stays active")
  Assert.equal(motion.action, "walk", "the script's walk remains the active action")
  Assert.equal(actor.facing, "north", "the script's facing is preserved")
  Assert.isNil(w.controller._action, "the follower controller starts no walk of its own")

  for progress = 1, duration do
    w.mgr:advanceScriptedAction(partnerId, progress, duration)
    w.player:advanceScriptedAction(progress, duration)
    w.controller:update()
  end
  w.mgr:commitScriptedAction(partnerId)
  w.player:commitScriptedAction()
  tick(w, 12)
  actor = assert(w.mgr:getById(partnerId), "the partner survives the scripted movement")
  Assert.equal(actor:getFieldPosition().fieldX, scriptedStart.fieldX, "the scripted motion keeps its column")
  Assert.equal(actor:getFieldPosition().fieldZ, scriptedStart.fieldZ - 1, "the scripted motion reaches its tile")
  Assert.isNil(w.controller._action, "no stale follower walk replays from the scripted player step")
  Assert.isTrue(w.controller:isMovementSettled(), "the scripted movement leaves no trail obligation")
  w.mgr:dispose()
end

-- The previous-tile transition mode steers the follower toward the tile the
-- player vacated and remembers the executed walk as the follower command:
-- one cardinal step at the transaction pace, no duplicate obligation, and a
-- descriptive command record that never holds a wait by itself.
function T.transition_a_steers_to_the_vacated_tile_and_remembers_the_follower_command()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  w.controller:setMovementType("follow_transition_a")
  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }

  w.player:beginScriptedAction({ action = "walk", direction = "south", speed = "normal" })
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "the transition step starts while the player step is in flight")
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the transition step start")
  Assert.equal(actor.pose, "walk", "the transition step walks toward the vacated tile")
  Assert.equal(actor.facing, "south", "the transition step faces the vacated tile")
  local motion = assert(actor:scriptedMotionState(), "the transition step has an active presentation")
  Assert.equal(motion.action, "walk", "the transition step walks toward the vacated tile, never jumps")
  Assert.equal(motion.speed, "normal", "the transition step keeps the transaction speed")

  for progress = 1, MovementCalibration.SPEED_TICKS.normal do
    w.player:advanceScriptedAction(progress, MovementCalibration.SPEED_TICKS.normal)
    w.controller:update()
  end
  w.player:commitScriptedAction()
  for _ = 1, 12 do
    w.controller:update()
  end
  actor = assert(w.mgr:getById(partnerId), "the partner survives the transition step")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "the follower settles onto the vacated tile")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "the follower settles onto the vacated tile")
  Assert.equal(#w.controller._queue, 0, "no duplicate obligation remains queued")
  Assert.isTrue(w.controller:isMovementSettled(), "the transition step settles")
  Assert.deepEqual(
    w.controller._lastFollowerCommand,
    { direction = "south", speed = "normal" },
    "the executed transition walk is remembered as the follower command"
  )
  Assert.isTrue(w.controller:isMovementSettled(), "the remembered command never holds a wait by itself")
  w.mgr:dispose()
end

-- Seeds an east/fast remembered command through two real scripted walks: an
-- east step whose trail walks south, then a north step whose trail walks
-- east at fast pace. Returns with the player standing north of the follower.
local function seedEastFastCommand(w)
  driveScriptedWalk(w, "east", "fast")
  driveScriptedWalk(w, "north", "fast")
end

-- The command-replay transition mode is observably distinct from
-- previous-tile steering: with an east/fast command remembered and the next
-- vacated tile lying north of the follower, replay steps east at fast pace
-- while steering steps north onto the vacated tile at the transaction pace.
function T.transition_b_replays_the_remembered_command_instead_of_steering()
  local replay = world()
  replay.svc:setLead(0, mon())
  tick(replay, 2)
  seedEastFastCommand(replay)
  local partnerId = assert(replay.mgr:partnerId(), "setup installs the partner")
  replay.controller:setMovementType("follow_transition_b")
  local followerStart = assert(replay.mgr:getPosition(partnerId), "the follower position is required")

  replay.player:beginScriptedAction({ action = "walk", direction = "north", speed = "normal" })
  replay.controller:update()
  Assert.isFalse(replay.controller:isMovementSettled(), "the replay starts while the player step is in flight")
  local actor = assert(replay.mgr:getById(partnerId), "the partner survives the replay start")
  local motion = assert(actor:scriptedMotionState(), "the replay has an active presentation")
  Assert.equal(motion.action, "walk", "the replay walks instead of steering toward the vacated tile")
  Assert.equal(motion.speed, "fast", "the replay keeps the remembered speed, not the transaction speed")
  Assert.equal(actor.facing, "east", "the replay faces the remembered direction, not the vacated tile")
  for progress = 1, MovementCalibration.SPEED_TICKS.normal do
    replay.player:advanceScriptedAction(progress, MovementCalibration.SPEED_TICKS.normal)
    replay.controller:update()
  end
  replay.player:commitScriptedAction()
  for _ = 1, 12 do
    replay.controller:update()
  end
  actor = assert(replay.mgr:getById(partnerId), "the partner survives the replay")
  Assert.equal(
    actor:getFieldPosition().fieldX,
    followerStart.fieldX + 1,
    "the replay steps east instead of onto the vacated tile"
  )
  Assert.equal(actor:getFieldPosition().fieldZ, followerStart.fieldZ, "the replay holds its row while stepping east")
  Assert.isTrue(replay.controller:isMovementSettled(), "the replay settles with no stale obligation")
  Assert.deepEqual(
    replay.controller._lastFollowerCommand,
    { direction = "east", speed = "fast" },
    "replaying preserves the remembered command"
  )
  replay.mgr:dispose()

  local steering = world()
  steering.svc:setLead(0, mon())
  tick(steering, 2)
  seedEastFastCommand(steering)
  local steeringId = assert(steering.mgr:partnerId(), "setup installs the partner")
  steering.controller:setMovementType("follow_transition_a")
  local steeringVacated = { fieldX = steering.player.fieldX, fieldZ = steering.player.fieldZ }
  steering.player:beginScriptedAction({ action = "walk", direction = "north", speed = "normal" })
  steering.controller:update()
  for progress = 1, MovementCalibration.SPEED_TICKS.normal do
    steering.player:advanceScriptedAction(progress, MovementCalibration.SPEED_TICKS.normal)
    steering.controller:update()
  end
  steering.player:commitScriptedAction()
  for _ = 1, 12 do
    steering.controller:update()
  end
  local steered = assert(steering.mgr:getById(steeringId), "the partner survives the steering step")
  Assert.equal(steered:getFieldPosition().fieldX, steeringVacated.fieldX, "steering settles onto the vacated tile")
  Assert.equal(steered:getFieldPosition().fieldZ, steeringVacated.fieldZ, "steering settles onto the vacated tile")
  Assert.isTrue(steering.controller:isMovementSettled(), "the steering step settles")
  steering.mgr:dispose()
end

-- A door arrival publishes the follower hidden on the player's tile and the
-- first trail step owns the reveal. That first step can be driven by a script
-- in a transition movement mode (the source scenes set the mode right before
-- walking the player), so the reveal cannot live only in free-follow steering:
-- here the follower already stands on the vacated tile and never needs to walk
-- to satisfy the obligation.
-- While the player rides the bike the follower is stowed (retail hides it
-- for the whole ride): no partner trails the bike, the lead stays active,
-- and dismounting installs it on the player's tile hidden until the player's
-- next step reveals it.
function T.stowed_follower_hides_for_the_ride_and_reappears_after_a_step()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 3)
  Assert.notNil(w.mgr:partnerId(), "setup installs the partner")
  w.controller:setStowed(true)
  tick(w)
  Assert.isNil(w.mgr:partnerId(), "a stowed follower leaves no partner on the map")
  Assert.isTrue(w.controller:isActive(), "the stowed lead stays active")
  Assert.isFalse(w.controller:isVisible(), "a stowed follower is not visible")
  driveOrdinaryStep(w, "south")
  Assert.isNil(w.mgr:partnerId(), "the ride never reinstalls the follower")
  w.controller:setStowed(false)
  tick(w)
  local partnerId = assert(w.mgr:partnerId(), "dismounting reinstalls the follower")
  local position = assert(w.mgr:getPosition(partnerId))
  Assert.deepEqual({ position.fieldX, position.fieldZ }, { w.player.fieldX, w.player.fieldZ })
  Assert.isFalse(w.mgr:isVisible(partnerId), "the follower stays hidden on the player's tile")
  driveOrdinaryStep(w, "south")
  settleTrail(w)
  Assert.isTrue(w.mgr:isVisible(partnerId), "the player's next step reveals the follower")
  w.mgr:dispose()
end

function T.arrival_rejoin_reveals_on_a_transition_mode_trail_step()
  for _, movementType in ipairs({ "follow_transition_a", "follow_transition_b" }) do
    local w = world()
    w.svc:setLead(0, mon())
    tick(w, 3)
    local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
    w.controller:rejoin("egress")
    Assert.isFalse(w.mgr:isVisible(partnerId), movementType .. " starts from the hidden arrival state")
    w.controller:setMovementType(movementType)
    driveScriptedWalk(w, "south", "normal")
    Assert.isTrue(w.mgr:isVisible(partnerId), movementType .. " must reveal the hidden arrival on its trail step")
    Assert.isTrue(w.controller:isMovementSettled(), movementType .. " settles after the scripted step")
    w.mgr:dispose()
  end
end

-- A committed follower step publishes its destination facts exactly once so
-- the composition can spawn that step's source terrain responses (tall grass)
-- at the follower's own tile. The manager owns the publication for every map
-- object; the partner's placement spec supplies the source shape nibble that
-- also disturbs the tile behind an east/west step.
function T.committed_follower_step_publishes_its_destination_facts_once()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 3)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  Assert.isNil(w.mgr:takeCommittedSteps(), "installation commits no step")

  local vacated = driveScriptedWalk(w, "south", "normal")
  local steps = assert(w.mgr:takeCommittedSteps(), "the completed follower step is observable")
  local commit
  for _, step in ipairs(steps) do
    if step.actorId == partnerId and step.fieldX == vacated.fieldX and step.fieldZ == vacated.fieldZ then
      commit = step
    end
  end
  Assert.notNil(commit, "the follower committed onto the vacated tile")
  Assert.equal(commit.mapId, 61)
  Assert.equal(commit.facing, "south")
  Assert.equal(commit.visible, true, "the visible partner reports its step")
  Assert.equal(commit.large, true, "the fixture lead carries a nonzero source shape nibble")
  Assert.isTrue(type(commit.worldY) == "number", "the committed step carries its world height")
  Assert.isNil(w.mgr:takeCommittedSteps(), "the observation is consumed exactly once")
  w.mgr:dispose()
end

-- An arriving walk start begins the real trail in the same update without
-- queueing behind anything stationary: the follower holds no presentation
-- action, so the trail starts at once.
function T.arriving_walk_start_begins_the_real_trail_in_the_same_update()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 3)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  local idle = assert(w.mgr:getById(partnerId), "the partner actor is required")
  Assert.equal(idle.pose, "idle", "the free stationary follower presents idle")
  Assert.isNil(idle:scriptedMotionState(), "no presentation action owns the stationary follower")
  Assert.isTrue(w.controller:isMovementSettled(), "the stationary follower is logically settled")

  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  Assert.isTrue(w.player:tryStep("south"), "the fixture step must start")
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "the arriving walk starts a real trail in the same update")
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the step start")
  local trail = assert(actor:scriptedMotionState(), "the trail has an active presentation")
  Assert.equal(trail.action, "walk", "the trail replaces the presentation instead of queueing behind it")

  for _ = 1, 12 do
    if w.player.motion ~= "idle" then
      w.player:updateFixed({})
    end
    w.controller:update()
  end
  Assert.equal(w.player.fieldZ, vacated.fieldZ + 1, "the player commits one tile south")
  actor = assert(w.mgr:getById(partnerId), "the partner survives the step")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "the follower targets the vacated tile")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "the follower targets the vacated tile")
  w.mgr:dispose()
end

-- A visible free follower idles while stationary: every tick presents
-- idle with no scripted action, logical coordinates never move, and the
-- controller stays settled and interactable.
function T.free_stationary_follower_idles_without_starting_movement()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 3)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  local home = assert(w.mgr:getPosition(partnerId), "the partner position is required")
  local homeWorldY = assert(w.mgr:getById(partnerId), "the partner actor is required"):getWorldPosition().y
  for _ = 1, 30 do
    w.controller:update()
    local actor = assert(w.mgr:getById(partnerId), "the partner survives stationary ticks")
    Assert.equal(actor.pose, "idle", "every stationary tick presents idle, never locomotion")
    Assert.isNil(actor:scriptedMotionState(), "stationary ticks start no movement action")
    Assert.equal(actor:getFieldPosition().fieldX, home.fieldX, "native idle never changes the logical tile")
    Assert.equal(actor:getFieldPosition().fieldZ, home.fieldZ, "native idle never changes the logical tile")
    Assert.isTrue(w.controller:isMovementSettled(), "native idle stays logically settled")
  end
  local after = assert(w.mgr:getById(partnerId), "the partner survives the idle ticks")
  Assert.equal(after:getFieldPosition().fieldX, home.fieldX, "repeated idle never displaces the logical tile")
  Assert.equal(after:getFieldPosition().fieldZ, home.fieldZ, "repeated idle never displaces the logical tile")
  Assert.near(
    assert(after:getWorldPosition().y, "the partner height is required"),
    assert(homeWorldY, "the idle start height is required"),
    1e-9,
    "native idle never changes the height anchor"
  )
  Assert.isTrue(w.controller:isMovementSettled(), "the idling follower stays settled")
  w.mgr:dispose()
end

-- Pausing keeps a real trail in flight to its normal commit: the trail
-- still walks while paused, and the paused follower holds afterwards. A
-- stationary follower pauses with no action either way.
function T.pausing_keeps_the_real_trail_in_flight()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 3)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  Assert.equal(
    assert(w.mgr:getById(partnerId), "the partner actor is required").pose,
    "idle",
    "setup presents native idle"
  )
  w.controller:setMovementPaused(true)
  w.controller:update()
  local held = assert(w.mgr:getById(partnerId), "the partner survives the pause")
  Assert.equal(held.pose, "idle", "pausing a stationary follower changes nothing visual")
  Assert.isNil(held:scriptedMotionState(), "no movement action exists while paused")
  Assert.isTrue(w.controller:isMovementSettled(), "a paused stationary follower never hangs a wait")

  w.controller:setMovementPaused(false)
  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  Assert.isTrue(w.player:tryStep("south"), "the fixture step must start")
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "the trail starts after release")
  w.controller:setMovementPaused(true)
  Assert.isFalse(w.controller:isMovementSettled(), "pausing keeps the in-flight trail live")
  for _ = 1, 12 do
    if w.player.motion ~= "idle" then
      w.player:updateFixed({})
    end
    w.controller:update()
  end
  Assert.equal(w.player.motion, "idle", "the player step completes")
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the paused trail")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "the in-flight trail reaches the vacated tile")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "the in-flight trail reaches the vacated tile")
  Assert.isTrue(w.controller:isMovementSettled(), "the committed trail settles even while paused")
  w.controller:setMovementPaused(false)
  w.mgr:dispose()
end

-- Settlement tracks real trails only: a stationary follower with an empty
-- queue is settled, a real trail is not, and a paused retained queue with
-- no trail in flight is settled so waits never hang.
function T.settlement_counts_only_real_trails()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 3)
  Assert.isTrue(w.controller:isMovementSettled(), "a stationary follower with an empty queue is settled")
  Assert.isTrue(w.player:tryStep("south"), "the fixture step must start")
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "a real trail is unsettled")
  for _ = 1, 12 do
    if w.player.motion ~= "idle" then
      w.player:updateFixed({})
    end
    w.controller:update()
  end
  Assert.isTrue(w.controller:isMovementSettled(), "the drained trail settles")
  w.controller:setMovementPaused(true)
  Assert.isTrue(w.player:tryStep("south"), "a paused step still starts")
  for _ = 1, 10 do
    w.player:updateFixed({})
  end
  Assert.equal(w.player.motion, "idle", "the paused player step completes")
  tick(w, 5)
  Assert.isTrue(w.controller:isMovementSettled(), "a paused retained queue with no trail is settled")
  w.controller:setMovementPaused(false)
  w.mgr:dispose()
end

-- A stationary follower stays eligible for event triggers while a real
-- trail stays movement-busy: native idle never makes the visible partner
-- logically moving.
function T.stationary_follower_stays_available_for_interaction()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 3)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  Assert.equal(
    assert(w.mgr:getById(partnerId), "the partner actor is required").pose,
    "idle",
    "setup presents native idle"
  )
  Assert.isTrue(w.controller:isMovementSettled(), "the stationary follower stays settled")
  Assert.isTrue(w.player:tryStep("south"), "the fixture step must start")
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "a real trail stays movement-busy")
  w.mgr:dispose()
end

-- Leaving free follow for a transition mode while paused starts no
-- movement, and returning to free follow while still paused starts none
-- either: release restarts nothing, since stationary followers hold no
-- presentation action.
function T.mode_change_starts_no_movement_while_paused_or_released()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 3)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  w.controller:setMovementPaused(true)
  w.controller:setMovementType("follow_transition_a")
  tick(w, 3)
  Assert.equal(
    assert(w.mgr:getById(partnerId), "the partner actor is required").pose,
    "idle",
    "no movement starts while paused"
  )
  w.controller:setMovementType("follow_player")
  tick(w, 3)
  Assert.equal(
    assert(w.mgr:getById(partnerId), "the partner actor is required").pose,
    "idle",
    "returning to free follow while paused starts nothing"
  )
  w.controller:setMovementPaused(false)
  tick(w, 2)
  Assert.equal(
    assert(w.mgr:getById(partnerId), "the partner actor is required").pose,
    "idle",
    "release starts no movement action either"
  )
  Assert.isNil(w.controller._action, "release leaves no movement obligation")
  w.mgr:dispose()
end

-- Map exit clears movement state and restores free follow for the next
-- actor ownership epoch, so a script-only transition mode never leaks
-- into unrelated free field after reconstruction.
function T.map_exit_clears_movement_and_restores_free_follow()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 3)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  Assert.equal(
    assert(w.mgr:getById(partnerId), "the partner actor is required").pose,
    "idle",
    "setup presents native idle"
  )
  w.controller:setMovementType("follow_transition_a")
  w.controller:handleMapExit()
  Assert.equal(
    w.controller._movementType,
    "follow_player",
    "map exit restores free follow for the next ownership epoch"
  )
  Assert.isTrue(w.controller:isMovementSettled(), "map exit leaves no movement behind")
  local nextMap = runtimeMap(62)
  w.mgr:enterMap(nextMap, FieldEventState.new())
  w.player.currentMap = nextMap
  tick(w, 3)
  local reinstalledId = assert(w.mgr:partnerId(), "the new map reinstalls the partner")
  local actor = assert(w.mgr:getById(reinstalledId), "the reinstalled partner is required")
  Assert.equal(actor.mapId, 62, "the reinstalled actor belongs to the new map")
  Assert.equal(actor.pose, "idle", "the new map resumes native idle with no movement action")
  Assert.isNil(actor:scriptedMotionState(), "the reinstalled partner holds no scripted motion")
  w.mgr:dispose()
end

-- A fast scripted player walk trails at its own pace instead of faulting:
-- the follower starts in the same epoch at the matching calibrated timing,
-- a run walk normalizes to the same fast follower timing, queued obligations
-- keep each step's own speed, and every trail settles onto the vacated tile.
function T.fast_scripted_walk_trails_at_its_own_pace_and_keeps_queued_speeds()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }

  w.player:beginScriptedAction({ action = "walk", direction = "south", speed = "fast" })
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "the follower starts while the fast step is still in flight")
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the fast step start")
  local motion = assert(actor:scriptedMotionState(), "the fast trail has an active presentation")
  Assert.equal(motion.action, "walk", "the fast trail walks toward the vacated tile")
  Assert.equal(motion.speed, "fast", "the follower preserves the fast semantic speed")
  Assert.equal(
    assert(w.controller._action, "the fast trail holds a movement obligation").duration,
    MovementCalibration.SPEED_TICKS.fast,
    "the fast trail uses its own calibrated duration"
  )
  for progress = 1, MovementCalibration.SPEED_TICKS.fast do
    w.player:advanceScriptedAction(progress, MovementCalibration.SPEED_TICKS.fast)
    w.controller:update()
  end
  w.player:commitScriptedAction()
  for _ = 1, 12 do
    w.controller:update()
  end
  actor = assert(w.mgr:getById(partnerId), "the partner survives the fast step")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "the fast trail settles onto the vacated tile")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "the fast trail settles onto the vacated tile")
  Assert.isTrue(w.controller:isMovementSettled(), "the fast trail settles")

  local runVacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  w.player:beginScriptedAction({ action = "walk", direction = "south", speed = "run" })
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "the follower starts while the run step is still in flight")
  local runner = assert(w.mgr:getById(partnerId), "the partner survives the run step start")
  local runMotion = assert(runner:scriptedMotionState(), "the run trail has an active presentation")
  Assert.equal(runMotion.speed, "fast", "a run player walk normalizes to fast follower timing")
  Assert.equal(
    assert(w.controller._action, "the run trail holds a movement obligation").duration,
    MovementCalibration.SPEED_TICKS.fast,
    "the normalized run trail uses the fast calibrated duration"
  )
  for progress = 1, MovementCalibration.SPEED_TICKS.run do
    w.player:advanceScriptedAction(progress, MovementCalibration.SPEED_TICKS.run)
    w.controller:update()
  end
  w.player:commitScriptedAction()
  for _ = 1, 12 do
    w.controller:update()
  end
  runner = assert(w.mgr:getById(partnerId), "the partner survives the run step")
  Assert.equal(
    runner:getFieldPosition().fieldX,
    runVacated.fieldX,
    "the normalized trail settles onto the vacated tile"
  )
  Assert.equal(
    runner:getFieldPosition().fieldZ,
    runVacated.fieldZ,
    "the normalized trail settles onto the vacated tile"
  )
  Assert.isTrue(w.controller:isMovementSettled(), "the normalized trail settles")

  w.controller:setMovementPaused(true)
  w.player:beginScriptedAction({ action = "walk", direction = "south", speed = "fast" })
  w.controller:update()
  for progress = 1, MovementCalibration.SPEED_TICKS.fast do
    w.player:advanceScriptedAction(progress, MovementCalibration.SPEED_TICKS.fast)
  end
  w.player:commitScriptedAction()
  tick(w, 1)
  w.player:beginScriptedAction({ action = "walk", direction = "south", speed = "normal" })
  w.controller:update()
  for progress = 1, MovementCalibration.SPEED_TICKS.normal do
    w.player:advanceScriptedAction(progress, MovementCalibration.SPEED_TICKS.normal)
  end
  w.player:commitScriptedAction()
  tick(w, 1)
  Assert.equal(#w.controller._queue, 2, "both paused steps retain their own obligation")
  Assert.equal(w.controller._queue[1].speed, "fast", "the first queued step keeps its own speed")
  Assert.equal(w.controller._queue[2].speed, "normal", "the second queued step keeps its own speed")
  w.controller:setMovementPaused(false)
  w.controller:update()
  Assert.equal(
    assert(w.controller._action, "the replayed head holds a movement obligation").duration,
    MovementCalibration.SPEED_TICKS.fast,
    "replay uses the head step speed, not the latest transaction"
  )
  for _ = 1, 60 do
    w.controller:update()
  end
  Assert.isTrue(w.controller:isMovementSettled(), "the queued trails settle")
  w.mgr:dispose()
end

-- A repeated set under the same mode is still a reset boundary for stale
-- work, but the live actor never retired: the queue and in-flight step
-- drop while the remembered walk survives, and the dropped commit never
-- replays after release.
function T.repeated_mode_set_drops_stale_work_but_keeps_the_last_walk()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  driveScriptedWalk(w, "south", "normal")
  Assert.deepEqual(
    w.controller._lastFollowerCommand,
    { direction = "south", speed = "normal" },
    "setup remembers the executed walk"
  )
  w.controller:setMovementPaused(true)
  w.player:beginScriptedAction({ action = "walk", direction = "south", speed = "fast" })
  w.controller:update()
  Assert.equal(#w.controller._queue, 1, "the paused step retains its obligation")
  w.controller:setMovementType("follow_player")
  Assert.equal(#w.controller._queue, 0, "a repeated set clears the retained obligation")
  Assert.isNil(w.controller._action, "a repeated set holds no in-flight obligation")
  Assert.deepEqual(
    w.controller._lastFollowerCommand,
    { direction = "south", speed = "normal" },
    "a repeated set keeps the remembered walk"
  )
  Assert.isTrue(w.controller._paused, "a repeated set preserves the pause latch")
  for progress = 1, MovementCalibration.SPEED_TICKS.fast do
    w.player:advanceScriptedAction(progress, MovementCalibration.SPEED_TICKS.fast)
  end
  w.player:commitScriptedAction()
  tick(w, 5)
  Assert.equal(#w.controller._queue, 0, "the dropped commit never re-enqueues")
  w.controller:setMovementPaused(false)
  tick(w, 5)
  Assert.deepEqual(
    w.controller._lastFollowerCommand,
    { direction = "south", speed = "normal" },
    "release replays no dropped history and keeps the walk"
  )
  Assert.isTrue(w.controller:isMovementSettled(), "the follower stays settled after the release")
  w.mgr:dispose()
end

-- Switching modes with queued replay work drops the queued replay but
-- keeps the remembered walk: queueing alone never publishes, and the new
-- mode starts clean from the live actor.
function T.switching_modes_drops_queued_replay_but_keeps_the_last_walk()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  driveScriptedWalk(w, "south", "normal")
  w.controller:setMovementType("follow_transition_b")
  w.controller:setMovementPaused(true)
  w.player:beginScriptedAction({ action = "walk", direction = "east", speed = "normal" })
  w.controller:update()
  Assert.equal(#w.controller._queue, 1, "the paused replay retains its obligation")
  Assert.equal(
    w.controller._queue[1].direction,
    "south",
    "the queued replay carries the remembered direction, not the player step"
  )
  Assert.deepEqual(
    w.controller._lastFollowerCommand,
    { direction = "south", speed = "normal" },
    "queueing a replay publishes nothing"
  )
  w.controller:setMovementType("follow_transition_a")
  Assert.equal(w.controller._movementType, "follow_transition_a", "the new mode stores")
  Assert.equal(#w.controller._queue, 0, "the mode switch clears the queued replay")
  Assert.deepEqual(
    w.controller._lastFollowerCommand,
    { direction = "south", speed = "normal" },
    "the mode switch keeps the remembered walk"
  )
  for progress = 1, MovementCalibration.SPEED_TICKS.normal do
    w.player:advanceScriptedAction(progress, MovementCalibration.SPEED_TICKS.normal)
  end
  w.player:commitScriptedAction()
  tick(w, 5)
  Assert.equal(#w.controller._queue, 0, "the dropped commit never re-enqueues under the new mode")
  w.controller:setMovementPaused(false)
  tick(w, 5)
  Assert.deepEqual(
    w.controller._lastFollowerCommand,
    { direction = "south", speed = "normal" },
    "release replays no dropped replay"
  )
  Assert.isTrue(w.controller:isMovementSettled(), "the follower stays settled after the release")
  w.mgr:dispose()
end

-- The remembered walk describes the live partner actor: losing the lead
-- or changing maps forgets it, and a fresh install remembers nothing
-- until a new real walk starts.
function T.retiring_the_partner_forgets_the_last_walk()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  driveScriptedWalk(w, "south", "normal")
  Assert.notNil(w.controller._lastFollowerCommand, "setup remembers the executed walk")
  w.svc:clearLead()
  tick(w, 2)
  Assert.isNil(w.controller._lastFollowerCommand, "losing the lead forgets the walk")
  Assert.isTrue(w.controller:isMovementSettled(), "the retired follower stays settled")
  w.svc:setLead(0, mon())
  tick(w, 2)
  Assert.notNil(w.mgr:partnerId(), "the new lead reinstalls the partner")
  Assert.isNil(w.controller._lastFollowerCommand, "a fresh install remembers nothing")
  driveScriptedWalk(w, "south", "normal")
  Assert.isNil(w.controller._lastFollowerCommand, "a step off the overlapping birth tile starts no walk")
  driveScriptedWalk(w, "south", "normal")
  Assert.deepEqual(
    w.controller._lastFollowerCommand,
    { direction = "south", speed = "normal" },
    "a new real walk is remembered again"
  )
  local nextMap = runtimeMap(62)
  w.mgr:enterMap(nextMap, FieldEventState.new())
  w.player.currentMap = nextMap
  tick(w, 3)
  Assert.notNil(w.mgr:partnerId(), "the new map reinstalls the partner")
  Assert.isNil(w.controller._lastFollowerCommand, "a map change forgets the walk")
  Assert.isTrue(w.controller:isMovementSettled(), "the reinstalled follower stays settled")
  w.mgr:dispose()
end

-- Settlement observes real obligations only: a remembered walk with an
-- empty queue is settled, and pausing a stationary follower changes
-- nothing.
function T.remembered_walk_never_holds_a_wait_by_itself()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  driveScriptedWalk(w, "south", "normal")
  Assert.notNil(w.controller._lastFollowerCommand, "setup remembers the executed walk")
  Assert.isTrue(w.controller:isMovementSettled(), "the remembered walk alone stays settled")
  w.controller:setMovementPaused(true)
  tick(w, 3)
  Assert.isTrue(w.controller:isMovementSettled(), "a paused stationary follower stays settled")
  w.controller:setMovementPaused(false)
  tick(w, 2)
  Assert.isTrue(w.controller:isMovementSettled(), "release starts no obligation from the memory")
  Assert.deepEqual(
    w.controller._lastFollowerCommand,
    { direction = "south", speed = "normal" },
    "idling never rewrites the remembered walk"
  )
  w.mgr:dispose()
end

-- A controller that never started a real walk seeds its first replay from
-- the live step and remembers exactly the walk the actor executes.
function T.first_replay_seeds_from_the_live_step()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  Assert.isNil(w.controller._lastFollowerCommand, "a fresh controller remembers nothing")
  w.controller:setMovementType("follow_transition_b")
  local vacated = driveScriptedWalk(w, "east", "normal")
  local actor = assert(w.mgr:getById(assert(w.mgr:partnerId(), "setup installs the partner")))
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX + 1, "the seeded replay steps with the live direction")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ - 1, "the seeded replay holds the live row")
  Assert.deepEqual(
    w.controller._lastFollowerCommand,
    { direction = "east", speed = "normal" },
    "the seeded walk becomes the remembered walk"
  )
  Assert.isTrue(w.controller:isMovementSettled(), "the seeded replay settles")
  w.mgr:dispose()
end

-- A rejected replay start publishes nothing: the placement rejection
-- reconciles through the discontinuity path, leaving no obligation and
-- no remembered walk behind.
function T.rejected_replay_start_publishes_nothing()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  w.controller:setMovementType("follow_transition_b")
  Assert.isNil(w.controller._lastFollowerCommand, "a fresh controller remembers nothing")
  local begin = w.mgr.beginScriptedAction
  w.mgr.beginScriptedAction = function()
    Errors.raise(FieldErrors.FIELD_COORDINATES_OUT_OF_COVERAGE, "test placement rejection", {})
  end
  w.player:beginScriptedAction({ action = "walk", direction = "east", speed = "normal" })
  w.controller:update()
  w.mgr.beginScriptedAction = begin
  Assert.isNil(w.controller._lastFollowerCommand, "a rejected start remembers nothing")
  Assert.isNil(w.controller._action, "a rejected start holds no in-flight obligation")
  Assert.equal(#w.controller._queue, 0, "a rejected start queues nothing")
  for progress = 1, MovementCalibration.SPEED_TICKS.normal do
    w.player:advanceScriptedAction(progress, MovementCalibration.SPEED_TICKS.normal)
  end
  w.player:commitScriptedAction()
  tick(w, 5)
  Assert.isNil(w.controller._lastFollowerCommand, "recovery publishes no walk on its own")
  w.mgr:dispose()
end

-- Failures the placement classifier does not recognize propagate to the
-- caller instead of reconciling, and no walk is remembered as though
-- movement began.
function T.unrelated_actor_failure_propagates_without_remembering()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  w.controller:setMovementType("follow_transition_b")
  local begin = w.mgr.beginScriptedAction
  w.mgr.beginScriptedAction = function()
    error("boom-test-failure")
  end
  w.player:beginScriptedAction({ action = "walk", direction = "east", speed = "normal" })
  local err = Assert.throws(function()
    w.controller:update()
  end)
  w.mgr.beginScriptedAction = begin
  Assert.isTrue(tostring(err):find("boom-test-failure", 1, true) ~= nil, "the unrelated failure propagates")
  Assert.isNil(w.controller._lastFollowerCommand, "a failed start remembers nothing")
  Assert.isNil(w.controller._action, "a failed start holds no in-flight obligation")
  w.mgr:dispose()
end

-- A slower remembered replay must not discard a later queued replay when it
-- completes: two fast player steps behind a normal remembered walk execute
-- both follower replays in order, and the final tile reflects both.
function T.transition_b_second_fast_replay_survives_first_replay_completion()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  driveScriptedWalk(w, "south", "normal")
  Assert.deepEqual(
    w.controller._lastFollowerCommand,
    { direction = "south", speed = "normal" },
    "setup remembers the normal walk"
  )
  w.controller:setMovementType("follow_transition_b")
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  local start = assert(w.mgr:getPosition(partnerId), "the follower position is required")
  local startX, startZ = start.fieldX, start.fieldZ

  w.player:beginScriptedAction({ action = "walk", direction = "east", speed = "fast" })
  w.controller:update()
  Assert.notNil(w.controller._action, "the first replay starts immediately")
  Assert.equal(#w.controller._queue, 0, "an immediate replay queues nothing")
  for progress = 1, MovementCalibration.SPEED_TICKS.fast do
    w.player:advanceScriptedAction(progress, MovementCalibration.SPEED_TICKS.fast)
    w.controller:update()
  end
  w.player:commitScriptedAction()
  w.controller:update()
  Assert.notNil(w.controller._action, "the normal replay is still in flight after the fast player step")

  w.player:beginScriptedAction({ action = "walk", direction = "east", speed = "fast" })
  w.controller:update()
  Assert.notNil(w.controller._action, "the first replay is still active when the second step starts")
  Assert.equal(#w.controller._queue, 1, "the second replay waits while the first is active")

  for progress = 1, MovementCalibration.SPEED_TICKS.fast do
    w.player:advanceScriptedAction(progress, MovementCalibration.SPEED_TICKS.fast)
    w.controller:update()
  end
  w.player:commitScriptedAction()
  for _ = 1, 40 do
    w.controller:update()
  end
  local actor = assert(w.mgr:getById(partnerId), "the partner survives both replays")
  Assert.equal(actor:getFieldPosition().fieldX, startX, "both replays hold the remembered column")
  Assert.equal(actor:getFieldPosition().fieldZ, startZ + 2, "both remembered replays execute in order")
  Assert.equal(#w.controller._queue, 0, "no pending replay remains")
  Assert.isNil(w.controller._action, "no replay remains in flight")
  Assert.isTrue(w.controller:isMovementSettled(), "both replays settle")
  w.mgr:dispose()
end

-- A queued head leaves the pending queue when its walk starts, not when an
-- action completes: starting the oldest obligation drains exactly it, the
-- later obligation keeps its order, and completing the active walk never
-- drops pending work.
function T.started_queue_head_leaves_pending_queue_at_start()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  w.controller:setMovementPaused(true)
  driveScriptedWalk(w, "south", "fast")
  driveScriptedWalk(w, "south", "normal")
  Assert.equal(#w.controller._queue, 2, "both paused steps retain their own obligation")
  Assert.equal(w.controller._queue[1].speed, "fast", "the first queued step keeps its own speed")
  Assert.equal(w.controller._queue[2].speed, "normal", "the second queued step keeps its own speed")

  w.controller:setMovementPaused(false)
  w.controller:update()
  local action = assert(w.controller._action, "the oldest queued walk starts on release")
  Assert.equal(
    action.duration,
    MovementCalibration.SPEED_TICKS.fast,
    "the started walk keeps the head step speed, not the latest transaction"
  )
  Assert.equal(#w.controller._queue, 1, "the started head is no longer pending")
  Assert.equal(w.controller._queue[1].speed, "normal", "the later obligation keeps its order")
  Assert.equal(w.controller._queue[1].fieldZ, 6, "the later obligation keeps its target")

  for _ = 1, 60 do
    if w.controller._action == nil then
      break
    end
    w.controller:update()
  end
  Assert.isNil(w.controller._action, "the first walk completes")
  Assert.equal(#w.controller._queue, 1, "completing the walk drops no pending obligation")
  w.controller:update()
  Assert.notNil(w.controller._action, "the later obligation starts next")
  Assert.equal(#w.controller._queue, 0, "starting the later walk drains it")
  for _ = 1, 60 do
    w.controller:update()
  end
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the drained queue")
  Assert.equal(actor:getFieldPosition().fieldX, 4, "both queued walks hold the remembered column")
  Assert.equal(actor:getFieldPosition().fieldZ, 6, "both queued walks replay in order")
  Assert.isTrue(w.controller:isMovementSettled(), "the drained queue settles")
  w.mgr:dispose()
end

-- After the old map retires through the controller exit signal, the
-- destination recreates the follower on the player's exact destination
-- tile and facing instead of one tile behind, and the entry itself starts
-- no follower locomotion.
function T.map_exit_reinstalls_on_the_player_tile_with_no_entry_motion()
  local w = world({ fieldX = 10, fieldZ = 7, facing = "west" })
  w.svc:setLead(0, mon())
  tick(w, 2)
  Assert.notNil(w.mgr:partnerId(), "setup installs the partner")
  w.controller:handleMapExit()
  Assert.isNil(w.mgr:partnerId(), "covered teardown clears the partner")
  enterMap(w, 62)
  tick(w, 3)
  local actor = assert(w.mgr:getById("field:partner"), "the destination reinstalls the partner")
  Assert.equal(actor.mapId, 62, "the reinstalled actor belongs to the destination map")
  local anchor = w.player:committedAnchor()
  Assert.equal(
    actor:getFieldPosition().fieldX,
    anchor.fieldX,
    "the follower recreates on the player destination tile, not behind it"
  )
  Assert.equal(
    actor:getFieldPosition().fieldZ,
    anchor.fieldZ,
    "the follower recreates on the player destination tile, not behind it"
  )
  Assert.equal(actor.facing, "west", "the follower keeps the player destination facing")
  Assert.isNil(actor:scriptedMotionState(), "the entry itself starts no follower locomotion")
  Assert.isTrue(w.controller:isMovementSettled(), "the reinstalled follower settles with no trail")
  w.mgr:dispose()
end

-- Selecting the player destination tile must not touch the behind tile:
-- when that tile has no terrain surface, the follower still installs on
-- the valid player anchor instead of raising the behind-tile failure.
function T.map_exit_never_requests_the_missing_behind_tile()
  local w = world({ fieldX = 4, fieldZ = 5, facing = "north" })
  w.svc:setLead(0, mon())
  tick(w, 2)
  Assert.notNil(w.mgr:partnerId(), "setup installs the partner")
  w.controller:handleMapExit()
  enterCustomMap(w, northHoleMap(62))
  tick(w, 3)
  local actor = assert(w.mgr:getById("field:partner"), "the follower installs on the valid player anchor")
  Assert.equal(
    actor:getFieldPosition().fieldX,
    4,
    "the follower recreates on the player tile despite the missing behind surface"
  )
  Assert.equal(
    actor:getFieldPosition().fieldZ,
    5,
    "the follower recreates on the player tile despite the missing behind surface"
  )
  Assert.equal(actor.facing, "north", "the follower keeps the player destination facing")
  Assert.isTrue(w.controller:isMovementSettled(), "the reinstalled follower settles with no trail")
  w.mgr:dispose()
end

-- A follower already standing on the tile the player vacates treats that
-- first ordinary step as satisfied: no walk starts, nothing queues, and
-- the player still commits one tile away.
function T.overlapped_first_step_consumes_the_vacated_tile_without_moving()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  -- Recreate the retail entry overlap through the public placement seam:
  -- the follower already shares the committed player tile.
  w.controller:repositionRelativeToPlayer(99, 1)
  local home = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  local overlapped = assert(w.mgr:getById(partnerId), "the partner actor is required")
  Assert.equal(overlapped:getFieldPosition().fieldX, home.fieldX, "setup overlaps the follower onto the player tile")
  Assert.equal(overlapped:getFieldPosition().fieldZ, home.fieldZ, "setup overlaps the follower onto the player tile")

  Assert.isTrue(w.player:tryStep("south"), "the fixture step must start")
  w.controller:update()
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the step start")
  Assert.equal(actor:getFieldPosition().fieldX, home.fieldX, "the satisfied vacated tile starts no follower walk")
  Assert.equal(actor:getFieldPosition().fieldZ, home.fieldZ, "the satisfied vacated tile starts no follower walk")
  Assert.isNil(actor:scriptedMotionState(), "the satisfied step starts no presentation action")
  Assert.equal(#w.controller._queue, 0, "the satisfied step queues no obligation")
  Assert.isTrue(w.controller:isMovementSettled(), "the satisfied step stays settled")

  for _ = 1, 12 do
    if w.player.motion ~= "idle" then
      w.player:updateFixed({})
    end
    w.controller:update()
  end
  Assert.equal(w.player.fieldZ, home.fieldZ + 1, "the player commits one tile south")
  actor = assert(w.mgr:getById(partnerId), "the partner survives the step")
  Assert.equal(actor:getFieldPosition().fieldX, home.fieldX, "the commit replays no walk onto the consumed tile")
  Assert.equal(actor:getFieldPosition().fieldZ, home.fieldZ, "the commit replays no walk onto the consumed tile")
  Assert.isTrue(w.controller:isMovementSettled(), "the follower stays settled after the commit")
  w.mgr:dispose()
end

-- The satisfied first step must not disable normal following: the next
-- genuine step walks the follower onto the newly vacated tile, one tile
-- behind the player, with the stable partner actor.
function T.second_step_resumes_the_ordinary_trail()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  w.controller:repositionRelativeToPlayer(99, 1)
  local home = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }

  Assert.isTrue(w.player:tryStep("south"), "the first fixture step must start")
  w.controller:update()
  for _ = 1, 12 do
    if w.player.motion ~= "idle" then
      w.player:updateFixed({})
    end
    w.controller:update()
  end
  Assert.equal(w.player.fieldZ, home.fieldZ + 1, "the first step commits one tile south")

  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  Assert.isTrue(w.player:tryStep("south"), "the second fixture step must start")
  w.controller:update()
  Assert.isFalse(w.controller:isMovementSettled(), "the second step starts a real trail")
  local walking = assert(w.mgr:getById(partnerId), "the partner survives the second step start")
  Assert.equal(walking.pose, "walk", "the resumed trail walks toward the vacated tile")
  for _ = 1, 12 do
    if w.player.motion ~= "idle" then
      w.player:updateFixed({})
    end
    w.controller:update()
  end
  Assert.equal(w.player.fieldZ, vacated.fieldZ + 1, "the second step commits one tile south")
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the second step")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "the resumed trail settles onto the vacated tile")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "the resumed trail settles onto the vacated tile")
  Assert.equal(w.mgr:partnerId(), partnerId, "the resumed trail keeps the stable actor")
  Assert.isTrue(w.controller:isMovementSettled(), "the resumed trail settles")
  w.mgr:dispose()
end

-- A new vacated tile stays owed while an older walk is still in flight,
-- even when the follower still reports that tile as its committed
-- position: the in-flight walk can move the follower away, so the new
-- target waits behind it and the follower finishes on the latest tile.
function T.ordinary_same_tile_start_retains_target_while_older_walk_is_active()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  w.controller:setMovementPaused(true)
  Assert.isTrue(w.player:tryStep("south"), "the first fixture step must start")
  w.controller:update()
  Assert.equal(#w.controller._queue, 1, "the paused step retains its obligation")
  for _ = 1, 10 do
    w.player:updateFixed({})
  end
  Assert.equal(w.player.motion, "idle", "the first step commits while paused")
  tick(w, 2)
  local current = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  w.mgr:setPosition(partnerId, { fieldX = current.fieldX, fieldZ = current.fieldZ })
  local parked = assert(w.mgr:getPosition(partnerId), "the follower position is required")
  Assert.equal(parked.fieldX, current.fieldX, "setup parks the follower on the player tile")
  Assert.equal(parked.fieldZ, current.fieldZ, "setup parks the follower on the player tile")

  w.controller:setMovementPaused(false)
  w.controller:update()
  Assert.notNil(w.controller._action, "the older obligation starts on release")
  Assert.equal(#w.controller._queue, 0, "the started head leaves the pending queue")

  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  local committed = assert(w.mgr:getPosition(partnerId), "the follower position is required")
  Assert.equal(committed.fieldX, vacated.fieldX, "the new step starts from the follower tile")
  Assert.equal(committed.fieldZ, vacated.fieldZ, "the new step starts from the follower tile")
  Assert.isTrue(w.player:tryStep("south"), "the second fixture step must start")
  w.controller:update()
  Assert.notNil(w.controller._action, "the older walk is still in flight")
  Assert.equal(#w.controller._queue, 1, "the new vacated tile waits behind the older walk")
  local retained = assert(w.controller._queue[1], "the retained target is required")
  Assert.equal(retained.fieldX, vacated.fieldX, "the retained target is the latest vacated tile")
  Assert.equal(retained.fieldZ, vacated.fieldZ, "the retained target is the latest vacated tile")

  for _ = 1, 12 do
    if w.player.motion ~= "idle" then
      w.player:updateFixed({})
    end
    w.controller:update()
  end
  Assert.equal(w.player.fieldZ, vacated.fieldZ + 1, "the player commits one tile south")
  for _ = 1, 40 do
    w.controller:update()
  end
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the retained trail")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "the follower finishes on the latest vacated tile")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "the follower finishes on the latest vacated tile")
  Assert.equal(#w.controller._queue, 0, "no pending obligation remains")
  Assert.isNil(w.controller._action, "no walk remains in flight")
  Assert.isTrue(w.controller:isMovementSettled(), "the retained trail settles")
  w.mgr:dispose()
end

-- A new vacated tile waits behind an older pending obligation instead of
-- reading the shared tile as satisfied: the queue keeps the older target
-- first and the latest vacated tile second, and the follower settles on
-- the latest tile after both execute in order.
function T.ordinary_same_tile_start_retains_target_behind_older_queue()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  w.controller:setMovementPaused(true)
  Assert.isTrue(w.player:tryStep("south"), "the first fixture step must start")
  w.controller:update()
  Assert.equal(#w.controller._queue, 1, "the paused step retains its obligation")
  for _ = 1, 10 do
    w.player:updateFixed({})
  end
  Assert.equal(w.player.motion, "idle", "the first step commits while paused")
  tick(w, 2)
  local older = assert(w.controller._queue[1], "the older obligation is required")
  local current = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  w.mgr:setPosition(partnerId, { fieldX = current.fieldX, fieldZ = current.fieldZ })
  local parked = assert(w.mgr:getPosition(partnerId), "the follower position is required")
  Assert.equal(parked.fieldX, current.fieldX, "setup parks the follower on the player tile")
  Assert.equal(parked.fieldZ, current.fieldZ, "setup parks the follower on the player tile")
  Assert.isNil(w.controller._action, "no walk starts while paused")
  Assert.equal(#w.controller._queue, 1, "the older obligation stays pending")

  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  Assert.isTrue(w.player:tryStep("south"), "the second fixture step must start")
  w.controller:update()
  Assert.equal(#w.controller._queue, 2, "the new target waits behind the older obligation")
  local first = assert(w.controller._queue[1], "the older obligation is required")
  Assert.equal(first.fieldX, older.fieldX, "the older obligation keeps its order")
  Assert.equal(first.fieldZ, older.fieldZ, "the older obligation keeps its order")
  local retained = assert(w.controller._queue[2], "the retained target is required")
  Assert.equal(retained.fieldX, vacated.fieldX, "the retained target is the latest vacated tile")
  Assert.equal(retained.fieldZ, vacated.fieldZ, "the retained target is the latest vacated tile")

  for _ = 1, 10 do
    w.player:updateFixed({})
  end
  Assert.equal(w.player.motion, "idle", "the second step commits while paused")
  tick(w, 2)
  Assert.equal(#w.controller._queue, 2, "the commit keeps both obligations while paused")
  w.controller:setMovementPaused(false)
  for _ = 1, 60 do
    w.controller:update()
  end
  Assert.equal(w.player.fieldZ, vacated.fieldZ + 1, "the player commits one tile south")
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the retained trail")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "the follower finishes on the latest vacated tile")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "the follower finishes on the latest vacated tile")
  Assert.equal(#w.controller._queue, 0, "no pending obligation remains")
  Assert.isNil(w.controller._action, "no walk remains in flight")
  Assert.isTrue(w.controller:isMovementSettled(), "the retained trail settles")
  w.mgr:dispose()
end

-- A queued coordinate obligation already occupied by the follower drains
-- as satisfied: no walk starts and no snap reinstalls the actor. A
-- direction-only replay head still executes its remembered walk.
function T.queued_same_tile_target_drains_without_movement()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  w.controller:repositionRelativeToPlayer(99, 1)
  local home = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  local before = assert(w.mgr:getById(partnerId), "the partner actor is required")

  -- A satisfied obligation enqueues nothing even while paused: the
  -- overlapped step is already complete, so no trail is retained.
  w.controller:setMovementPaused(true)
  Assert.isTrue(w.player:tryStep("south"), "the fixture step must start")
  w.controller:update()
  local held = assert(w.mgr:getById(partnerId), "the partner survives the satisfied step")
  Assert.equal(held:getFieldPosition().fieldX, home.fieldX, "the satisfied step starts no walk")
  Assert.equal(held:getFieldPosition().fieldZ, home.fieldZ, "the satisfied step starts no walk")
  Assert.isNil(held:scriptedMotionState(), "the satisfied step starts no presentation action")
  Assert.equal(#w.controller._queue, 0, "the satisfied step queues no obligation")
  for _ = 1, 12 do
    if w.player.motion ~= "idle" then
      w.player:updateFixed({})
    end
    w.controller:update()
  end
  Assert.equal(w.player.fieldZ, home.fieldZ + 1, "the player commits one tile south")
  Assert.equal(#w.controller._queue, 0, "the commit replays no walk onto the consumed tile")

  -- A genuinely-behind obligation still queues while paused. Parking the
  -- follower onto that head through the actor seam leaves a satisfied head
  -- for the queue driver while the player step stays in flight.
  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  Assert.isTrue(w.player:tryStep("south"), "the second fixture step must start")
  w.controller:update()
  Assert.equal(#w.controller._queue, 1, "the paused step retains its obligation")
  -- The player step stays in flight so the satisfied drain is observed
  -- before any commit could rebaseline the trail.
  w.mgr:setPosition(partnerId, { fieldX = vacated.fieldX, fieldZ = vacated.fieldZ })
  local moved = assert(w.mgr:getById(partnerId), "the partner actor is required")
  Assert.equal(moved:getFieldPosition().fieldX, vacated.fieldX, "setup parks the follower on the queued tile")
  Assert.equal(moved:getFieldPosition().fieldZ, vacated.fieldZ, "setup parks the follower on the queued tile")
  w.controller:setMovementPaused(false)
  w.controller:update()
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the drain")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "the satisfied head moves nothing")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "the satisfied head moves nothing")
  Assert.isNil(actor:scriptedMotionState(), "the satisfied head starts no presentation action")
  Assert.equal(#w.controller._queue, 0, "the satisfied head leaves no obligation")
  Assert.equal(w.mgr:getById(partnerId), before, "the satisfied head reinstalls no actor")
  Assert.isTrue(w.controller:isMovementSettled(), "the drained queue settles")
  for _ = 1, 12 do
    if w.player.motion ~= "idle" then
      w.player:updateFixed({})
    end
    w.controller:update()
  end
  Assert.equal(w.player.fieldZ, vacated.fieldZ + 1, "the player commits one tile south")
  actor = assert(w.mgr:getById(partnerId), "the partner survives the commit")
  Assert.equal(actor:getFieldPosition().fieldX, vacated.fieldX, "the commit replays no walk onto the drained tile")
  Assert.equal(actor:getFieldPosition().fieldZ, vacated.fieldZ, "the commit replays no walk onto the drained tile")
  Assert.isTrue(w.controller:isMovementSettled(), "the follower stays settled after the commit")
  w.mgr:dispose()

  local replay = world()
  replay.svc:setLead(0, mon())
  tick(replay, 2)
  driveScriptedWalk(replay, "south", "normal")
  Assert.deepEqual(
    replay.controller._lastFollowerCommand,
    { direction = "south", speed = "normal" },
    "setup remembers the executed walk"
  )
  replay.controller:setMovementType("follow_transition_b")
  local replayId = assert(replay.mgr:partnerId(), "setup installs the partner")
  local replayStart = assert(replay.mgr:getPosition(replayId), "the follower position is required")
  replay.controller:setMovementPaused(true)
  replay.player:beginScriptedAction({ action = "walk", direction = "east", speed = "normal" })
  replay.controller:update()
  Assert.equal(#replay.controller._queue, 1, "the paused replay retains its obligation")
  replay.controller:setMovementPaused(false)
  replay.controller:update()
  local walker = assert(replay.mgr:getById(replayId), "the partner survives the replay start")
  local motion = assert(walker:scriptedMotionState(), "the replay head still executes its walk")
  Assert.equal(motion.action, "walk", "the replay head walks instead of draining as satisfied")
  Assert.equal(walker.facing, "south", "the replay keeps the remembered direction")
  for progress = 1, MovementCalibration.SPEED_TICKS.normal do
    replay.player:advanceScriptedAction(progress, MovementCalibration.SPEED_TICKS.normal)
    replay.controller:update()
  end
  replay.player:commitScriptedAction()
  for _ = 1, 12 do
    replay.controller:update()
  end
  walker = assert(replay.mgr:getById(replayId), "the partner survives the replay")
  Assert.equal(walker:getFieldPosition().fieldX, replayStart.fieldX, "the replay holds its column")
  Assert.equal(walker:getFieldPosition().fieldZ, replayStart.fieldZ + 1, "the replay steps the remembered walk")
  Assert.isTrue(replay.controller:isMovementSettled(), "the replay settles")
  replay.mgr:dispose()
end

-- A map ownership change without the controller exit signal keeps the
-- existing behind-player publication: only the exit-teardown path recreates
-- the follower on the player tile.
function T.direct_map_change_without_exit_keeps_behind_player_placement()
  local w = world({ fieldX = 10, fieldZ = 7, facing = "west" })
  w.svc:setLead(0, mon())
  tick(w, 2)
  Assert.notNil(w.mgr:partnerId(), "setup installs the partner")
  enterMap(w, 62)
  tick(w, 3)
  local actor = assert(w.mgr:getById("field:partner"), "the new map reinstalls the partner")
  Assert.equal(actor.mapId, 62, "the reinstalled actor belongs to the new map")
  Assert.equal(actor:getFieldPosition().fieldX, 11, "a direct map change still installs behind the west-facing player")
  Assert.equal(actor:getFieldPosition().fieldZ, 7, "a direct map change still installs behind the west-facing player")
  Assert.isTrue(w.controller:isMovementSettled(), "the reinstalled follower settles")
  w.mgr:dispose()
end

-- The recall geometry classification reads committed tiles: a follower
-- south of the player mirrors into the walk pair, while east or west of the
-- player skips straight to facing. Results are fresh value tables.
function T.recall_geometry_classifies_committed_tiles()
  local south = world({ fieldX = 4, fieldZ = 5, facing = "north" })
  south.svc:setLead(0, mon())
  tick(south, 2)
  local southResult = south.controller:classifyRecallGeometry()
  Assert.deepEqual(southResult, { mirror = true, nextState = 2 }, "south of player mirrors into the walk pair")
  southResult.mirror = false
  Assert.deepEqual(
    south.controller:classifyRecallGeometry(),
    { mirror = true, nextState = 2 },
    "classification answers a fresh value, never retained state"
  )
  south.mgr:dispose()

  local east = world({ fieldX = 4, fieldZ = 5, facing = "west" })
  east.svc:setLead(0, mon())
  tick(east, 2)
  Assert.deepEqual(
    east.controller:classifyRecallGeometry(),
    { mirror = false, nextState = 3 },
    "east of player skips the walks without mirroring"
  )
  east.mgr:dispose()

  local west = world({ fieldX = 4, fieldZ = 5, facing = "east" })
  west.svc:setLead(0, mon())
  tick(west, 2)
  Assert.deepEqual(
    west.controller:classifyRecallGeometry(),
    { mirror = true, nextState = 3 },
    "west of player skips the walks while mirroring"
  )
  west.mgr:dispose()
end

-- The exact-tile rejoin birth (partner overlapping the player until
-- the first trail step) classifies with the south branch.
function T.recall_geometry_classifies_the_exact_tile_overlap()
  local w = world({ fieldX = 4, fieldZ = 5, facing = "north" })
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  w.mgr:setPosition(partnerId, { fieldX = 4, fieldZ = 5 }, { scripted = true })
  Assert.deepEqual(
    w.controller:classifyRecallGeometry(),
    { mirror = true, nextState = 2 },
    "overlapping the player mirrors into the walk pair like the south branch"
  )
  w.mgr:dispose()
end

-- Any other committed geometry fails loudly instead of guessing a branch,
-- and a missing partner fails as not installed.
function T.recall_geometry_rejects_anything_outside_the_branches()
  local north = world({ fieldX = 4, fieldZ = 5, facing = "south" })
  north.svc:setLead(0, mon())
  tick(north, 2)
  local err = Assert.throws(function()
    north.controller:classifyRecallGeometry()
  end)
  Assert.isTrue(Errors.is(err), "north-of-player geometry is a structured failure")
  Assert.equal(err.code, FieldErrors.FOLLOWER_RECALL_GEOMETRY_INVALID, "the failure names the unsupported geometry")
  north.mgr:dispose()

  local diagonal = world({ fieldX = 4, fieldZ = 5, facing = "north" })
  diagonal.svc:setLead(0, mon())
  tick(diagonal, 2)
  local partnerId = assert(diagonal.mgr:partnerId(), "setup installs the partner")
  diagonal.mgr:setPosition(partnerId, { fieldX = 5, fieldZ = 6 }, { scripted = true })
  local diagonalErr = Assert.throws(function()
    diagonal.controller:classifyRecallGeometry()
  end)
  Assert.isTrue(Errors.is(diagonalErr), "diagonal geometry is a structured failure")
  Assert.equal(
    diagonalErr.code,
    FieldErrors.FOLLOWER_RECALL_GEOMETRY_INVALID,
    "the failure names the unsupported geometry"
  )
  diagonal.mgr:dispose()

  local absent = world()
  local absentErr = Assert.throws(function()
    absent.controller:classifyRecallGeometry()
  end)
  Assert.isTrue(Errors.is(absentErr), "a missing partner is a structured failure")
  Assert.equal(absentErr.code, FieldErrors.ACTOR_PARTNER_NOT_INSTALLED, "the failure names the missing partner")
  absent.mgr:dispose()
end

-- The recall movement vocabulary walks west/north at normal speed
-- through the existing trail owner and snaps facing north instantly.
-- Anything outside the closed trio, including raw movement ids, faults.
function T.recall_movement_walks_and_faces_through_the_trail_owner()
  local w = world({ fieldX = 4, fieldZ = 5, facing = "north" })
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  local home = assert(w.mgr:getPosition(partnerId), "the partner position is required")
  Assert.equal(home.fieldX, 4, "setup installs south of the player")
  Assert.equal(home.fieldZ, 6, "setup installs south of the player")

  w.controller:startRecallMovement("walk_west")
  Assert.isFalse(w.controller:isMovementSettled(), "the recall walk starts unsettled")
  tick(w, MovementCalibration.SPEED_TICKS.normal + 2)
  Assert.isTrue(w.controller:isMovementSettled(), "the recall walk settles")
  local stepped = assert(w.mgr:getPosition(partnerId), "the partner survives the recall walk")
  Assert.equal(stepped.fieldX, 3, "the west walk steps one tile west")
  Assert.equal(stepped.fieldZ, 6, "the west walk holds its row")

  w.controller:startRecallMovement("walk_north")
  tick(w, MovementCalibration.SPEED_TICKS.normal + 2)
  local north = assert(w.mgr:getPosition(partnerId), "the partner survives the second walk")
  Assert.equal(north.fieldX, 3, "the north walk holds its column")
  Assert.equal(north.fieldZ, 5, "the north walk steps one tile north")
  Assert.isTrue(w.controller:isMovementSettled(), "the walk pair settles")

  w.controller:startRecallMovement("face_north")
  Assert.equal(w.mgr:getById(partnerId).facing, "north", "the facing snap turns north instantly")
  Assert.isTrue(w.controller:isMovementSettled(), "facing starts no movement")

  for _, bad in ipairs({ "walk_south", "walk_east", "face_south", "", 14, 12, 0 }) do
    Assert.throws(function()
      w.controller:startRecallMovement(bad --[[@as string]])
    end, "a recall movement outside the trio must fail, got: " .. tostring(bad))
  end
  w.mgr:dispose()
end

-- Recall vectors are presentation-only: eight cumulative absolute
-- runtime-tile offsets (native HGSS model units normalized by 16 at the
-- recall-task seam) never move the logical tile, and clearing zeroes the
-- render displacement.
function T.recall_offset_moves_presentation_without_touching_logic()
  local w = world({ fieldX = 4, fieldZ = 5, facing = "north" })
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  local home = assert(w.mgr:getPosition(partnerId), "the partner position is required")
  local actor = assert(w.mgr:getById(partnerId), "the partner actor is required")
  Assert.deepEqual(actor:getPresentationOffset(), { x = 0, y = 0, z = 0 }, "setup holds no vector displacement")

  local nativeY = { 1, 2, 2, 3, 3, 2, 2, 0 }
  local nativeZ = { 4, 4, 4, 2, 2, 2, 0, 0 }
  local x, y, z = 0, 0, 0
  local first = nil
  local fourth = nil
  for index = 1, 8 do
    x = x - 2 / 16
    y = y + nativeY[index] / 16
    z = z - nativeZ[index] / 16
    w.controller:setRecallPresentationOffset({ x = x, y = y, z = z })
    Assert.deepEqual(
      actor:getPresentationOffset(),
      { x = x, y = y, z = z },
      "vector update " .. index .. " applies its absolute offset"
    )
    if index == 1 then
      first = { x = x, y = y, z = z }
    end
    if index == 4 then
      fourth = { x = x, y = y, z = z }
    end
    local logical = assert(w.mgr:getPosition(partnerId), "the partner position is required")
    Assert.equal(logical.fieldX, home.fieldX, "vector update " .. index .. " never moves the logical tile")
    Assert.equal(logical.fieldZ, home.fieldZ, "vector update " .. index .. " never moves the logical tile")
  end
  Assert.deepEqual(first, { x = -2 / 16, y = 1 / 16, z = -4 / 16 }, "the first step normalizes native units to tiles")
  Assert.deepEqual(
    fourth,
    { x = -8 / 16, y = 8 / 16, z = -14 / 16 },
    "an intermediate step stays on the normalized tile scale"
  )
  Assert.deepEqual(
    actor:getPresentationOffset(),
    { x = -1, y = 15 / 16, z = -18 / 16 },
    "the final vector lands one tile west and just under one tile up"
  )
  Assert.equal(w.mgr:partnerId(), partnerId, "the vector sequence keeps the stable actor")

  w.controller:clearRecallPresentationOffset()
  Assert.deepEqual(actor:getPresentationOffset(), { x = 0, y = 0, z = 0 }, "clear zeroes the displacement")
  w.controller:clearRecallPresentationOffset()
  Assert.deepEqual(actor:getPresentationOffset(), { x = 0, y = 0, z = 0 }, "clear stays idempotent")
  w.mgr:dispose()
end

-- The final player-relative snap clears any task-owned vector displacement
-- while placing the partner on the player tile facing north.
function T.final_reposition_clears_the_recall_offset()
  local w = world({ fieldX = 4, fieldZ = 5, facing = "north" })
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  w.controller:setRecallPresentationOffset({ x = -1, y = 15 / 16, z = -18 / 16 })
  local actor = assert(w.mgr:getById(partnerId), "the partner actor is required")
  Assert.deepEqual(
    actor:getPresentationOffset(),
    { x = -1, y = 15 / 16, z = -18 / 16 },
    "setup holds a vector displacement"
  )
  w.controller:repositionRelativeToPlayer(4, 0)
  Assert.deepEqual(actor:getPresentationOffset(), { x = 0, y = 0, z = 0 }, "the snap clears the displacement")
  local placed = assert(w.mgr:getPosition(partnerId), "the partner survives the snap")
  Assert.equal(placed.fieldX, 4, "the snap lands on the player tile")
  Assert.equal(placed.fieldZ, 5, "the snap lands on the player tile")
  Assert.equal(w.mgr:getById(partnerId).facing, "north", "the snap faces north")
  w.mgr:dispose()
end

-- Partner actor visibility reports the render flag, unlike the
-- map-permission visibility: a hidden mid-map birth reads hidden while the
-- map still permits followers.
function T.partner_visibility_reports_the_actor_flag()
  local absent = world()
  Assert.isFalse(absent.controller:isPartnerVisible(), "no partner reads hidden")
  absent.mgr:dispose()

  local entry = world()
  entry.svc:setLead(0, mon())
  tick(entry, 2)
  Assert.isTrue(entry.controller:isPartnerVisible(), "a map-entry publication reads visible")
  entry.mgr:dispose()

  local birth = world()
  tick(birth, 1)
  birth.svc:setLead(0, mon())
  tick(birth, 2)
  Assert.isTrue(birth.controller:isVisible(), "the permitted map still allows followers")
  Assert.isFalse(birth.controller:isPartnerVisible(), "a hidden mid-map birth reads hidden")
  birth.mgr:dispose()
end

-- The recall transition owner is a required collaborator: construction
-- without it faults instead of silently dropping the pending transition.
function T.construction_requires_its_transition_collaborator()
  local map = runtimeMap(61)
  local assets = fakeAssets({ [20153] = true, [20154] = true })
  local mgr = FieldActorManager.new({ assets = assets, policy = POLICY })
  mgr:enterMap(map, FieldEventState.new())
  local player = FieldPlayer.new({
    currentMap = map,
    fieldX = 4,
    fieldZ = 5,
    surfaceId = 0,
    facing = "south",
  })
  Assert.throws(function()
    FollowingMonController.new({
      service = service(),
      catalog = CatalogFixture.makeCatalog(),
      actors = mgr,
      playerOf = function()
        return player
      end,
    })
  end, "construction without the transition collaborator must fault")
  mgr:dispose()
end

-- An armed recall runs the shared transition exactly once on the next real
-- follower walk; the consuming walk still reaches its tile and later walks
-- stay ordinary.
function T.armed_recall_runs_the_transition_once_on_the_next_real_walk()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  w.controller:armRecallTransition()
  local vacated = driveScriptedWalk(w, "south", "normal")
  Assert.equal(w.transition.starts, 1, "the first real walk starts the transition once")
  local placed = assert(w.mgr:getPosition(partnerId), "the partner survives the consuming walk")
  Assert.equal(placed.fieldX, vacated.fieldX, "the consuming walk still reaches the vacated tile")
  Assert.equal(placed.fieldZ, vacated.fieldZ, "the consuming walk still reaches the vacated tile")
  driveScriptedWalk(w, "south", "normal")
  Assert.equal(w.transition.starts, 1, "the next walk starts no second transition")
  w.mgr:dispose()
end

-- Merely queueing an obligation while paused never consumes the armed
-- recall: only the later real walk starts the transition.
function T.queued_obligations_wait_for_their_walk_before_consuming_recall()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  local home = assert(w.mgr:getPosition(partnerId), "the partner position is required")
  w.controller:armRecallTransition()
  w.controller:setMovementPaused(true)
  driveScriptedWalk(w, "south", "normal")
  Assert.equal(w.transition.starts, 0, "merely queueing an obligation starts nothing")
  local queued = assert(w.mgr:getPosition(partnerId), "the partner survives the paused walk")
  Assert.equal(queued.fieldX, home.fieldX, "the paused follower holds its tile")
  Assert.equal(queued.fieldZ, home.fieldZ, "the paused follower holds its tile")
  w.controller:setMovementPaused(false)
  tick(w, 20)
  Assert.equal(w.transition.starts, 1, "the drained walk consumes the armed transition once")
  w.mgr:dispose()
end

-- Pause and movement-mode resets never disarm a pending recall on their
-- own; the next real walk still consumes it exactly once.
function T.recall_survives_pause_and_mode_resets_until_a_real_walk()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  assert(w.mgr:partnerId(), "setup installs the partner")
  w.controller:armRecallTransition()
  w.controller:setMovementPaused(true)
  w.controller:setMovementPaused(false)
  w.controller:setMovementType("follow_player")
  driveScriptedWalk(w, "south", "normal")
  Assert.equal(w.transition.starts, 1, "pause and mode resets never disarm the pending transition")
  driveScriptedWalk(w, "south", "normal")
  Assert.equal(w.transition.starts, 1, "the latch stays one-shot after the reset survival")
  w.mgr:dispose()
end

-- A teleport discontinuity replaces the source partner object, so an
-- unconsumed recall never leaks onto the reinstalled follower.
function T.teleport_discontinuity_drops_an_unconsumed_recall()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  w.controller:armRecallTransition()
  w.player:setScriptPosition({ fieldX = 20, fieldZ = 20 })
  tick(w, 3)
  local actor = assert(w.mgr:getById("field:partner"), "the partner survives the discontinuity")
  Assert.equal(actor:getFieldPosition().fieldX, 20, "setup snaps behind the player")
  Assert.equal(actor:getFieldPosition().fieldZ, 19, "setup snaps behind the player")
  local vacated = driveScriptedWalk(w, "south", "normal")
  local placed = assert(w.mgr:getPosition("field:partner"), "the partner follows after the snap")
  Assert.equal(placed.fieldX, vacated.fieldX, "a real walk runs after the discontinuity")
  Assert.equal(placed.fieldZ, vacated.fieldZ, "a real walk runs after the discontinuity")
  Assert.equal(w.transition.starts, 0, "the discontinuity drops the unconsumed transition")
  w.mgr:dispose()
end

-- Map exit retires the source partner object, so an unconsumed recall never
-- leaks onto the next map's reinstalled follower.
function T.map_exit_drops_an_unconsumed_recall()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  w.controller:armRecallTransition()
  w.controller:handleMapExit()
  local nextMap = runtimeMap(62)
  w.mgr:enterMap(nextMap, FieldEventState.new())
  w.player.currentMap = nextMap
  tick(w, 3)
  local partnerId = assert(w.mgr:partnerId(), "the new map reinstalls the partner")
  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  stepSouth(w)
  tick(w, 20)
  local placed = assert(w.mgr:getPosition(partnerId), "the new follower follows on the new map")
  Assert.equal(placed.fieldX, vacated.fieldX, "a real walk runs after the map change")
  Assert.equal(placed.fieldZ, vacated.fieldZ, "a real walk runs after the map change")
  Assert.equal(w.transition.starts, 0, "map exit drops the unconsumed transition")
  w.mgr:dispose()
end

---@param mgr table
---@param actorId string
---@return table
local function drawRecordFor(mgr, actorId)
  for _, record in ipairs(mgr:drawRecords()) do
    if record.actorId == actorId then
      return record
    end
  end
  error("actor " .. actorId .. " has no draw record")
end

-- Recall scale is presentation-only: it never moves the logical tile, it
-- reaches the partner draw record, and clearing restores identity.
function T.recall_scale_stays_presentation_only_and_reaches_draw_records()
  local w = world({ fieldX = 4, fieldZ = 5, facing = "north" })
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  local home = assert(w.mgr:getPosition(partnerId), "the partner position is required")
  w.controller:setRecallPresentationScale(0.25)
  local logical = assert(w.mgr:getPosition(partnerId), "the partner survives the scale")
  Assert.equal(logical.fieldX, home.fieldX, "recall scale never moves the logical tile")
  Assert.equal(logical.fieldZ, home.fieldZ, "recall scale never moves the logical tile")
  Assert.equal(drawRecordFor(w.mgr, partnerId).presentationScale, 0.25, "the draw record carries the recall scale")
  w.mgr:setPresentationPaletteFade(partnerId, 8)
  Assert.equal(
    drawRecordFor(w.mgr, partnerId).presentationPaletteFade,
    8,
    "the draw record carries the live follower flash"
  )
  w.mgr:clearPresentationPaletteFade(partnerId)
  Assert.equal(drawRecordFor(w.mgr, partnerId).presentationPaletteFade, 0, "clearing restores the original palette")
  w.controller:clearRecallPresentationScale()
  Assert.equal(drawRecordFor(w.mgr, partnerId).presentationScale, 1, "clearing restores the identity scale")
  w.mgr:dispose()
end

function T.jump_on_spot_matches_the_retail_species_gate()
  local w = world({ fieldX = 4, fieldZ = 5, facing = "north" })
  w.svc:setLead(0, mon("CHIKORITA"))
  tick(w, 2)
  local lead = assert(w.controller._lead, "the follower lead is installed")
  lead.species = "DIGLETT"
  Assert.isFalse(w.controller:canJumpOnSpot())
  lead.species = "DUGTRIO"
  Assert.isFalse(w.controller:canJumpOnSpot())
  lead.species = "CHIKORITA"
  Assert.isTrue(w.controller:canJumpOnSpot())
  w.mgr:dispose()
end

-- A world whose tile (ledgeX, ledgeZ) is a ledge of the given behavior.
local function ledgeWorld(options, behavior, ledgeX, ledgeZ)
  local w = world(options)
  w.map.collision.getLocal = function(_, x, z)
    if x == ledgeX and z == ledgeZ then
      return { blocked = false, behavior = behavior }
    end
    return { blocked = false, behavior = 0 }
  end
  w.svc:setLead(0, mon())
  tick(w, 2)
  return w
end

local function jumpLedge(w, direction)
  Assert.isTrue(w.player:tryStep(direction), "the ledge jump starts")
  Assert.equal(w.player.motion, "jumping", "the player is jumping")
  w.controller:update()
  for _ = 1, FieldPlayer.LEDGE_JUMP_TICKS do
    w.player:updateFixed({})
    w.controller:update()
  end
  tick(w, 40)
end

-- A ledge jump is a trail step, never a discontinuity: the follower walks
-- (never jumps) toward the tile the player left as soon as the jump starts,
-- keeps its stable actor, and rests there until the player moves again.
function T.ledge_jump_trails_by_walking_and_rests_on_the_vacated_tile()
  local w = ledgeWorld(nil, MetatileBehavior.BEHAVIOR.JUMP_SOUTH, 4, 6)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")

  Assert.isTrue(w.player:tryStep("south"), "the ledge jump starts")
  w.controller:update()
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the jump start")
  local motion = assert(actor:scriptedMotionState(), "the follower starts trailing with the jump")
  Assert.equal(motion.action, "walk", "the follower walks toward the vacated tile, never jumps")
  Assert.equal(motion.speed, "slow", "the follower trails the jump at the slow walk pace")
  for _ = 1, FieldPlayer.LEDGE_JUMP_TICKS do
    w.player:updateFixed({})
    w.controller:update()
  end
  tick(w, 40)

  Assert.equal(w.player.fieldZ, 7, "the player lands two tiles south")
  Assert.equal(w.mgr:partnerId(), partnerId, "the jump keeps the stable actor instead of snapping")
  actor = assert(w.mgr:getById(partnerId), "the partner survives the jump")
  Assert.equal(actor:getFieldPosition().fieldX, 4, "the follower trails in the player's column")
  Assert.equal(actor:getFieldPosition().fieldZ, 5, "the follower rests on the tile the player jumped from")
  Assert.isTrue(w.controller:isMovementSettled(), "the trail settles")
  w.mgr:dispose()
end

-- The player's next step closes the two-tile gap: the first step crosses the
-- ledge tile one speed notch faster than the player, the second reaches the
-- player's previous tile at the player's pace.
function T.step_after_a_southward_ledge_jump_catches_up_with_a_faster_first_step()
  local w = ledgeWorld(nil, MetatileBehavior.BEHAVIOR.JUMP_SOUTH, 4, 6)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  jumpLedge(w, "south")

  Assert.isTrue(w.player:tryStep("south"), "the follow-up step starts")
  w.controller:update()
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the follow-up step start")
  local motion = assert(actor:scriptedMotionState(), "the follower starts the catch-up")
  Assert.equal(motion.action, "walk", "the catch-up walks")
  Assert.equal(motion.speed, "fast", "the first catch-up step is one notch faster than the player's walk")
  for _ = 1, 16 do
    w.player:updateFixed({})
    w.controller:update()
  end
  tick(w, 40)

  Assert.equal(w.mgr:partnerId(), partnerId, "the catch-up keeps the stable actor")
  actor = assert(w.mgr:getById(partnerId), "the partner survives the catch-up")
  Assert.equal(actor:getFieldPosition().fieldX, 4, "the follower stays in the player's column")
  Assert.equal(actor:getFieldPosition().fieldZ, 7, "the follower reaches the tile the player left")
  Assert.isTrue(w.controller:isMovementSettled(), "the catch-up settles")
  w.mgr:dispose()
end

-- A northward jump records no speed hint, so the same two-tile catch-up runs
-- at the player's own pace.
function T.step_after_a_northward_ledge_jump_catches_up_at_the_player_pace()
  local w = ledgeWorld({ fieldZ = 8, facing = "north" }, MetatileBehavior.BEHAVIOR.JUMP_NORTH, 4, 7)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  jumpLedge(w, "north")
  Assert.equal(w.player.fieldZ, 6, "the player lands two tiles north")

  Assert.isTrue(w.player:tryStep("north"), "the follow-up step starts")
  w.controller:update()
  local actor = assert(w.mgr:getById(partnerId), "the partner survives the follow-up step start")
  local motion = assert(actor:scriptedMotionState(), "the follower starts the catch-up")
  Assert.equal(motion.speed, "normal", "a northward jump leaves the first catch-up step at the player's pace")
  for _ = 1, 16 do
    w.player:updateFixed({})
    w.controller:update()
  end
  tick(w, 40)

  Assert.equal(w.mgr:partnerId(), partnerId, "the catch-up keeps the stable actor")
  actor = assert(w.mgr:getById(partnerId), "the partner survives the catch-up")
  Assert.equal(actor:getFieldPosition().fieldZ, 6, "the follower reaches the tile the player left")
  Assert.isTrue(w.controller:isMovementSettled(), "the catch-up settles")
  w.mgr:dispose()
end

-- A reinstall that lands mid-step reveals on that step: the map change
-- resets movement observation to the no-transaction sentinel, so the live
-- step counts as new and clears the arrival hide instead of being
-- swallowed as already-seen history (which would hide the follower until
-- a second step).
function T.map_change_mid_step_reveals_the_hidden_arrival_on_its_first_step()
  local w = world()
  w.svc:setLead(0, mon())
  tick(w, 2)
  local partnerId = assert(w.mgr:partnerId(), "setup installs the partner")
  Assert.isTrue(w.controller:isPartnerVisible(), "setup installs the partner visible")
  -- The production swap retires the actor map, and a scripted walk is
  -- already in flight on the new map before the controller observes the
  -- change: a reinstall landing mid-step. The swap-time warp rejoin hides
  -- the arrival on the committed tile.
  enterMap(w, 62)
  local vacated = { fieldX = w.player.fieldX, fieldZ = w.player.fieldZ }
  local duration = MovementCalibration.SPEED_TICKS.normal
  w.player:beginScriptedAction({ action = "walk", direction = "south", speed = "normal" })
  w.controller:rejoin("warp")
  w.controller:update()
  local hidden = assert(w.mgr:getById(partnerId), "the new map reinstalls the partner")
  Assert.isTrue(
    w.controller:isPartnerVisible(),
    "the live step on the new map re-shows the follower instead of waiting for a second one"
  )
  Assert.isNil(hidden:scriptedMotionState(), "a follower already on the vacated tile starts no walk")
  for progress = 1, duration do
    w.player:advanceScriptedAction(progress, duration)
    w.controller:update()
  end
  w.player:commitScriptedAction()
  tick(w, 12)
  Assert.isTrue(w.controller:isMovementSettled(), "the follower trail settles after the map change")
  hidden = assert(w.mgr:getById(partnerId), "the partner survives the map change")
  Assert.equal(hidden:getFieldPosition().fieldX, vacated.fieldX, "the revealed follower trails onto the vacated tile")
  Assert.equal(hidden:getFieldPosition().fieldZ, vacated.fieldZ, "the revealed follower trails onto the vacated tile")
  w.mgr:dispose()
end

-- The durable inhibit bit is not a movement pause: it keeps the partner out of
-- the world whichever path would reveal it (party change, map entry, rejoin, or
-- the ordinary reconciliation), and clearing it republishes the same follower
-- in the same tick the clearing script ran.
function T.the_inhibit_bit_suppresses_the_partner_until_it_is_cleared()
  local FollowingMonState = require("libs.hgss.src.save.FollowingMonState")
  local state = FollowingMonState.new()
  local w = world({ inhibitState = state })
  w.svc:setLead(0, mon())
  tick(w, 2)
  Assert.notNil(w.mgr:partnerId(), "the follower publishes while the bit is clear")
  w.controller:setInhibited(true)
  Assert.isTrue(state:isInhibited(), "the bit is the durable owner write")
  Assert.isNil(w.mgr:partnerId(), "setting the bit clears the visible partner at once")
  tick(w, 3)
  Assert.isNil(w.mgr:partnerId(), "no reconciliation publishes the partner again")
  Assert.isTrue(w.controller:isInhibited())
  w.svc:setLead(0, mon("TOTODILE", 0x22222222))
  tick(w, 2)
  Assert.isNil(w.mgr:partnerId(), "a party change while inhibited reveals nothing")
  w.controller:setInhibited(false)
  Assert.isFalse(state:isInhibited())
  Assert.notNil(w.mgr:partnerId(), "clearing the bit republishes the same follower")
  tick(w, 1)
  Assert.notNil(w.mgr:partnerId())
end

return { tests = T }
