-- Ephemeral route-controller contract: one request's bounded plans, single
-- ordinary intents, commit observation, final identity rechecks, and shared
-- budgets. Fixture maps reuse the flat-map shape; the controller drives the
-- real production planner, never a stub search.

local Assert = require("tests.support.Assert")
local FieldNavigation = require("libs.hgss.src.field.FieldNavigation")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")

local T = {}

local function flatPlate(id, height)
  return {
    id = id,
    minX = 0,
    minZ = 0,
    maxX = 32,
    maxZ = 32,
    normal = { x = 0, y = 1, z = 0 },
    distance = height,
    slopeClass = "flat",
  }
end

local function fakeMap(blocked, warps)
  return {
    mapId = 60,
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function(_, x, z)
        return x >= 0 and x < 32 and z >= 0 and z < 32
      end,
      isBlockedLocal = function(_, x, z)
        return blocked ~= nil and blocked[x .. ":" .. z] or false
      end,
    },
    terrain = TerrainSurface.new({ plates = { flatPlate(0, 0) } }),
    fieldData = { events = { warps = warps or {}, coordinates = {} } },
  }
end

---@param map table fixture map
---@param player table live player fields (mutated by the test to simulate commits)
---@param overrides table? query overrides
local function queryFor(map, player, overrides)
  local query = {
    idle = true,
    player = player,
    map = map,
    mapId = map.mapId,
    occupancy = function()
      return nil
    end,
    mode = nil,
    isTerminal = function(fieldX, fieldZ)
      for _, warp in ipairs(map.fieldData.events.warps) do
        if warp.x == fieldX and warp.z == fieldZ then
          return true
        end
      end
      return false
    end,
    isIntendedEntry = function()
      return false
    end,
    isLiveIntendedEntry = function()
      return false
    end,
    resolveIntent = function()
      return nil
    end,
    resolveSurface = function()
      return nil
    end,
    actorTile = function()
      return nil
    end,
    resolveDirection = function(direction)
      local delta = direction == "east" and { 1, 0 }
        or direction == "west" and { -1, 0 }
        or direction == "south" and { 0, 1 }
        or { 0, -1 }
      local fieldX, fieldZ = player.fieldX + delta[1], player.fieldZ + delta[2]
      if map.collision:isBlockedLocal(fieldX, fieldZ) then
        return nil
      end
      if not map.collision:containsLocal(fieldX, fieldZ) then
        if map.coverage ~= nil then
          return { kind = "step", fieldX = fieldX, fieldZ = fieldZ, surfaceId = nil }
        end
        local probe = map.probePhysicalCell
        if probe == nil then
          return nil
        end
        local cell = probe(map, fieldX, fieldZ, player.surfaceId)
        if cell == nil or cell.collision == nil or cell.collision.blocked then
          return nil
        end
      end
      return { kind = "step", fieldX = fieldX, fieldZ = fieldZ, surfaceId = player.surfaceId }
    end,
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      query[key] = value
    end
  end
  return query
end

local function playerAt(fieldX, fieldZ, facing)
  return { fieldX = fieldX, fieldZ = fieldZ, surfaceId = 0, worldY = 0, facing = facing or "south" }
end

-- Drives one emitted direction edge: applies the landing to the fake player
-- and reports the commit back, like the session's ordinary commit path.
local function driveEdge(navigation, query, intent)
  Assert.notNil(intent, "an edge intent must be available while the route runs")
  Assert.notNil(intent.direction, "a route edge is a single ordinary direction")
  Assert.isNil(intent.heldDirection, "the controller never synthesizes held keys")
  local player = query.player
  if intent.direction == "east" then
    player.fieldX = player.fieldX + 1
  elseif intent.direction == "west" then
    player.fieldX = player.fieldX - 1
  elseif intent.direction == "south" then
    player.fieldZ = player.fieldZ + 1
  else
    player.fieldZ = player.fieldZ - 1
  end
  player.facing = intent.direction
  navigation:observeCommit({ fieldX = player.fieldX, fieldZ = player.fieldZ, surfaceId = player.surfaceId })
end

-- Production admits at most one bounded search slice per fixed tick, so a
-- route intent may settle after several nil ticks. Tests that wait for the
-- next intent drive those slice ticks without weakening their call bound.
local function awaitIntent(navigation, query, maxCalls, label)
  maxCalls = maxCalls or 512
  local calls = 0
  while calls < maxCalls do
    local intent = navigation:nextIntent(query)
    calls = calls + 1
    if intent ~= nil then
      return intent
    end
    if not navigation:isActive() then
      return nil
    end
  end
  error((label or "navigation") .. " did not settle within " .. maxCalls .. " tick calls", 2)
end

function T.walk_request_emits_single_edges_and_ends_on_arrival()
  local map = fakeMap()
  local player = playerAt(4, 0, "east")
  local query = queryFor(map, player)
  local navigation = FieldNavigation.new()
  Assert.isTrue(
    navigation:request({ kind = "tile", fieldX = 6, fieldZ = 0, surfaceId = 0, marker = { x = 1, y = 2, z = 3 } })
  )
  Assert.isTrue(navigation:isActive())
  Assert.notNil(navigation:markerTarget(), "a marker triple rides the active request")
  local edges = 0
  local peak = { searches = 0, edges = 0 }
  while edges < 10 do
    local intent = awaitIntent(navigation, query, 512, "walk route edge")
    if intent == nil then
      break
    end
    driveEdge(navigation, query, intent)
    edges = edges + 1
    local snapshot = navigation:budgetSnapshot()
    peak.searches = math.max(peak.searches, snapshot.searches)
    peak.edges = math.max(peak.edges, snapshot.edges)
  end
  Assert.equal(edges, 2, "the corridor walks exactly two ordinary edges")
  Assert.equal(player.fieldX, 6)
  Assert.isFalse(navigation:isActive(), "a consumed walk route ends quietly")
  Assert.isNil(navigation:markerTarget(), "the marker clears with the request")
  Assert.equal(peak.edges, 2, "two executed edges counted while active")
  Assert.equal(peak.searches, 1, "one search planned the request")
  local cleared = navigation:budgetSnapshot()
  Assert.equal(cleared.searches, 0, "cancel clears the request-local budgets")
  Assert.equal(cleared.edges, 0)
end

function T.no_intent_while_the_player_is_busy()
  local map = fakeMap()
  local player = playerAt(4, 0, "east")
  local query = queryFor(map, player)
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 6, fieldZ = 0, surfaceId = 0 }))
  query.idle = false
  Assert.isNil(navigation:nextIntent(query), "a committed step finishes before the next auto edge")
  Assert.isTrue(navigation:isActive(), "waiting never cancels the request")
end

function T.commit_mismatch_replans_inside_shared_budgets()
  local map = fakeMap()
  local player = playerAt(4, 0, "east")
  local query = queryFor(map, player)
  local navigation = FieldNavigation.new({ maxSearches = 3 })
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 8, fieldZ = 0, surfaceId = 0 }))
  local intent = navigation:nextIntent(query)
  Assert.notNil(intent, "the first edge emits")
  -- The world disagrees with the prediction (a blocker the probe missed):
  -- report a landing that matches nothing planned.
  navigation:observeCommit({ fieldX = 4, fieldZ = 1, surfaceId = 0 })
  local calls = 0
  local peakSearches = 1
  while navigation:isActive() and calls < 20 do
    local next = navigation:nextIntent(query)
    if next == nil then
      break
    end
    calls = calls + 1
    peakSearches = math.max(peakSearches, navigation:budgetSnapshot().searches)
    -- Every replan re-emits from the same unmoved player, so every commit
    -- mismatches again: the shared search budget must still terminate this.
    navigation:observeCommit({ fieldX = 4, fieldZ = 1, surfaceId = 0 })
  end
  Assert.isFalse(navigation:isActive(), "a stalled route ends instead of looping")
  Assert.equal(peakSearches, 3, "stalls consume exactly the shared search budget, then end")
end

function T.repeated_refused_edges_replan_only_within_the_search_budget()
  local query = queryFor(fakeMap(), playerAt(4, 0, "east"))
  local navigation = FieldNavigation.new({ maxSearches = 2 })
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 8, fieldZ = 0, surfaceId = 0 }))
  for attempt = 1, 2 do
    local intent = navigation:nextIntent(query)
    Assert.notNil(intent, "each bounded plan may submit one edge")
    navigation:observeRefusal()
    Assert.equal(navigation:budgetSnapshot().searches, attempt, "a refused edge spends one bounded replan")
  end
  Assert.isNil(navigation:nextIntent(query), "search exhaustion ends the stalled request")
  Assert.isFalse(navigation:isActive(), "refused movement never retries forever")
  Assert.isTrue(navigation:takeFailure(), "the exhausted route publishes one terminal failure")
  Assert.isFalse(navigation:takeFailure(), "a route failure is consumed once")
end

function T.replacing_a_partial_route_with_an_exact_route_clears_partial_state()
  local map = fakeMap({ ["6:0"] = true })
  local player = playerAt(4, 0, "east")
  local query = queryFor(map, player)
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 6, fieldZ = 0, surfaceId = 0 }))
  Assert.notNil(awaitIntent(navigation, query, 512, "partial route edge"), "the partial plan emits its reachable edge")
  navigation:observeRefusal()
  map.collision.isBlockedLocal = function()
    return false
  end
  local first = awaitIntent(navigation, query, 512, "replacement exact route edge")
  Assert.notNil(first, "the replacement exact plan emits from the unchanged player")
  driveEdge(navigation, query, first)
  driveEdge(navigation, query, assert(awaitIntent(navigation, query, 512, "replacement second edge")))
  Assert.isNil(navigation:nextIntent(query), "arrival consumes the completed exact walk")
  Assert.isFalse(navigation:isActive(), "the replacement route ends on arrival")
  Assert.isFalse(navigation:takeFailure(), "the old partial classification cannot fail an exact replacement")
end

function T.interaction_arrives_turns_and_acts_exactly_once()
  local map = fakeMap(nil, { { x = 6, z = 1 } })
  local player = playerAt(6, 3, "south")
  local actorPos = { fieldX = 7, fieldZ = 1 }
  local query = queryFor(map, player, {
    actorTile = function(actorId)
      Assert.equal(actorId, "npc:1")
      return { fieldX = actorPos.fieldX, fieldZ = actorPos.fieldZ }
    end,
    resolveIntent = function(fieldX, fieldZ, _, _, facing)
      if (fieldX == 6 and fieldZ == 1 and facing == "east") or (fieldX == 8 and fieldZ == 1 and facing == "west") then
        return { kind = "object", object = { actorId = "npc:1" } }
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "actor", actorId = "npc:1", fieldX = 7, fieldZ = 1 }))
  local edges = 0
  local sawTurn, sawAction = false, false
  while edges < 20 do
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    if intent.direction ~= nil then
      driveEdge(navigation, query, intent)
    elseif intent.turn ~= nil then
      sawTurn = true
      Assert.equal(intent.turn, "west", "the terminal approach is skipped for the ordinary alternative")
      Assert.isNil(intent.direction, "a turn-only intent never steps")
      player.facing = intent.turn
    elseif intent.action == true then
      sawAction = true
      player.facing = query.player.facing
    else
      error("unexpected intent shape")
    end
    edges = edges + 1
  end
  Assert.isTrue(sawTurn, "a misaligned approach turns before acting")
  Assert.isTrue(sawAction, "the confirmed approach acts exactly once")
  Assert.isFalse(navigation:isActive(), "the request retires after its single action")
  Assert.isNil(navigation:nextIntent(query), "no second action follows")
end

function T.interaction_search_excludes_terminal_approaches_and_fails_without_an_alternative()
  local map = fakeMap(nil, { { x = 6, z = 1 } })
  local player = playerAt(6, 3, "south")
  local query = queryFor(map, player, {
    actorTile = function()
      return { fieldX = 7, fieldZ = 1 }
    end,
    resolveIntent = function(fieldX, fieldZ, _, _, facing)
      if (fieldX == 6 and fieldZ == 1 and facing == "east") or (fieldX == 8 and fieldZ == 1 and facing == "west") then
        return { kind = "object", object = { actorId = "npc:1" } }
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  navigation:request({ kind = "actor", actorId = "npc:1", fieldX = 7, fieldZ = 1 })
  local acted = false
  for _ = 1, 256 do
    if not navigation:isActive() then
      break
    end
    local intent = awaitIntent(navigation, query, 512, "interaction alternative intent")
    if intent == nil then
      break
    elseif intent.direction ~= nil then
      driveEdge(navigation, query, intent)
    elseif intent.action then
      acted = true
    elseif intent.turn ~= nil then
      player.facing = intent.turn
    end
  end
  Assert.isTrue(acted, "the ordinary alternative is admitted and interacted with")

  map.fieldData.events.warps[#map.fieldData.events.warps + 1] = { x = 8, z = 1 }
  player.fieldX, player.fieldZ = 6, 3
  navigation:request({ kind = "actor", actorId = "npc:1", fieldX = 7, fieldZ = 1 })
  for _ = 1, 256 do
    if not navigation:isActive() then
      break
    end
    local intent = awaitIntent(navigation, query, 512, "terminal-only interaction intent")
    if intent == nil then
      break
    elseif intent.direction ~= nil then
      driveEdge(navigation, query, intent)
    elseif intent.action then
      Assert.fail("a terminal-only interaction approach must never emit Action")
    elseif intent.turn ~= nil then
      player.facing = intent.turn
    end
  end
  Assert.isFalse(navigation:isActive(), "no legal terminal approach ends within its bounded request")
  Assert.isTrue(navigation:takeFailure(), "the unavailable interaction is reported as a failed request")
end

function T.tile_interaction_rejects_a_different_live_event_at_the_same_coordinates()
  local map = fakeMap()
  local player = playerAt(4, 1, "east")
  local query = queryFor(map, player, {
    resolveIntent = function()
      return {
        kind = "background",
        mapId = map.mapId,
        targetFieldX = 5,
        targetFieldZ = 1,
        targetSurfaceId = 0,
        scriptId = 12,
        background = { eventIndex = 4, type = 1, direction = 6 },
      }
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 5, fieldZ = 1, surfaceId = 0 }))
  local goal = assert(navigation:_buildGoal(query))
  local original = query.resolveIntent(4, 1, 0, 0, "east")
  Assert.isTrue(goal.interact.match(original), "the selected background event identity remains admissible")
  local changed = {
    kind = "background",
    mapId = map.mapId,
    targetFieldX = 5,
    targetFieldZ = 1,
    scriptId = 12,
    background = { eventIndex = 5, type = 1, direction = 6 },
  }
  Assert.isFalse(goal.interact.match(changed), "a replacement event on the tile is not the tapped target")
end

function T.final_action_requires_live_identity_or_it_replans()
  local map = fakeMap()
  local player = playerAt(6, 1, "east")
  local query = queryFor(map, player, {
    actorTile = function()
      return { fieldX = 7, fieldZ = 1 }
    end,
    resolveIntent = function()
      -- The actor left before arrival: the live query confirms nothing.
      return nil
    end,
  })
  local navigation = FieldNavigation.new({ maxSearches = 2 })
  Assert.isTrue(navigation:request({ kind = "actor", actorId = "npc:1", fieldX = 7, fieldZ = 1 }))
  local acted = false
  local calls = 0
  while navigation:isActive() and calls < 64 do
    local intent = awaitIntent(navigation, query, 512, "stale action route intent")
    if intent == nil then
      break
    end
    calls = calls + 1
    if intent.action == true then
      acted = true
    elseif intent.turn ~= nil then
      player.facing = intent.turn
    elseif intent.direction ~= nil then
      driveEdge(navigation, query, intent)
    end
  end
  Assert.isFalse(acted, "a moved target never receives the planned action")
  Assert.isFalse(navigation:isActive(), "the stale request ends inside its budgets")
end

function T.partial_approach_walks_but_never_acts()
  local map = fakeMap({ ["6:1"] = true, ["7:0"] = true, ["5:1"] = true, ["6:2"] = true })
  local player = playerAt(6, 0, "south")
  local query = queryFor(map, player, {
    resolveIntent = function()
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 6, fieldZ = -1, surfaceId = 0 }))
  local acted = false
  local calls = 0
  while navigation:isActive() and calls < 10 do
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    calls = calls + 1
    if intent.action == true then
      acted = true
    elseif intent.direction ~= nil then
      driveEdge(navigation, query, intent)
    end
  end
  Assert.isFalse(acted, "a partial result never carries a final action")
end

function T.entry_goal_emits_its_terminal_direction_once()
  local map = fakeMap(nil, { { x = 5, z = 0 } })
  local player = playerAt(4, 1, "east")
  local entryChecks = 0
  local query = queryFor(map, player, {
    isIntendedEntry = function(standX, standZ, facing, targetX, targetZ)
      entryChecks = entryChecks + 1
      return standX == 5 and standZ == 1 and facing == "north" and targetX == 5 and targetZ == 0
    end,
    isLiveIntendedEntry = function(direction, targetX, targetZ)
      return player.fieldX == 5 and player.fieldZ == 1 and direction == "north" and targetX == 5 and targetZ == 0
    end,
    resolveDirection = function(direction)
      if direction == "north" then
        return nil
      end
      if direction == "east" then
        return { kind = "step", fieldX = player.fieldX + 1, fieldZ = player.fieldZ, surfaceId = player.surfaceId }
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new({ maxSearches = 1 })
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 5, fieldZ = 0 }))
  local terminal = nil
  local calls = 0
  while navigation:isActive() and calls < 10 do
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    calls = calls + 1
    if intent.direction ~= nil then
      if player.fieldX == 5 and player.fieldZ == 1 then
        terminal = intent.direction
        -- The ordinary transition claims the tick; the request retires
        -- without a commit observation.
        navigation:cancel()
      else
        driveEdge(navigation, query, intent)
      end
    end
  end
  Assert.equal(terminal, "north", "the intended entry leaves via its directional edge")
  Assert.isTrue(entryChecks > 0, "the warp stand resolves through the intended-entry query")
end

function T.entry_terminal_is_rejected_when_the_live_input_path_no_longer_admits_it()
  local map = fakeMap(nil, { { x = 5, z = 0 } })
  local player = playerAt(4, 1, "east")
  local query = queryFor(map, player, {
    isIntendedEntry = function(standX, standZ, facing, targetX, targetZ)
      return standX == 5 and standZ == 1 and facing == "north" and targetX == 5 and targetZ == 0
    end,
    isLiveIntendedEntry = function()
      return false
    end,
  })
  local navigation = FieldNavigation.new({ maxSearches = 1 })
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 5, fieldZ = 0 }))
  local sawWrongEntry = false
  for _ = 1, 8 do
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    if player.fieldX == 5 and player.fieldZ == 1 then
      sawWrongEntry = intent.direction == "north"
      break
    end
    driveEdge(navigation, query, intent)
  end
  Assert.isFalse(sawWrongEntry, "a stale or suppressed live trigger never receives a route edge")
  Assert.isFalse(navigation:isActive(), "the bounded request retires after live admission fails")
end

function T.standing_input_warp_is_an_entry_goal_at_its_own_coordinate()
  local map = fakeMap(nil, { { x = 4, z = 1 } })
  local player = playerAt(4, 1, "south")
  local query = queryFor(map, player, {
    isIntendedEntry = function(standX, standZ, facing, targetX, targetZ)
      return standX == 4 and standZ == 1 and facing == "east" and targetX == 4 and targetZ == 1
    end,
    isLiveIntendedEntry = function(direction, targetX, targetZ)
      return direction == "east" and targetX == 4 and targetZ == 1
    end,
  })
  local navigation = FieldNavigation.new({ maxSearches = 1 })
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 4, fieldZ = 1 }))
  local entry = navigation:nextIntent(query)
  Assert.equal(entry.direction, "east", "standing transitions do not assume a one-tile landing")
end

function T.stalled_entry_route_steps_onto_its_target_through_live_admission()
  -- A tapped standing warp reached from afar still completes when the
  -- live player resolves the warp tile differently than the planning
  -- probe: the walk ends at the entrance stand, the live step onto the
  -- target follows, and the live-admitted terminal fires -- instead of
  -- replanning to death and failing quietly in front of the stairs.
  local map = fakeMap(nil, { { x = 8, z = 8 } })
  local player = playerAt(5, 8, "east")
  local query = queryFor(map, player, {
    isIntendedEntry = function(standX, standZ, facing, targetX, targetZ)
      return standX == 8 and standZ == 8 and facing == "west" and targetX == 8 and targetZ == 8
    end,
    isLiveIntendedEntry = function(direction, targetX, targetZ)
      return player.fieldX == 8 and player.fieldZ == 8 and direction == "west" and targetX == 8 and targetZ == 8
    end,
    resolveDirection = function(direction)
      local delta = direction == "east" and { 1, 0 }
        or direction == "west" and { -1, 0 }
        or direction == "south" and { 0, 1 }
        or { 0, -1 }
      local fieldX, fieldZ = player.fieldX + delta[1], player.fieldZ + delta[2]
      if map.collision:isBlockedLocal(fieldX, fieldZ) then
        return nil
      end
      if fieldX == 8 and fieldZ == 8 then
        -- The live player resolves the warp tile on its own surface while
        -- the probe planned another: ordinary admission would reject this
        -- final approach and replan until the budgets run out.
        return { kind = "step", fieldX = 8, fieldZ = 8, surfaceId = 99 }
      end
      return { kind = "step", fieldX = fieldX, fieldZ = fieldZ, surfaceId = player.surfaceId }
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 8, fieldZ = 8, surfaceId = 0 }))
  local directions = {}
  local calls = 0
  while navigation:isActive() and calls < 20 do
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    calls = calls + 1
    Assert.notNil(intent.direction, "a stalled entry completes through ordinary edges only")
    directions[#directions + 1] = intent.direction .. "@" .. player.fieldX .. "," .. player.fieldZ
    if player.fieldX == 8 and player.fieldZ == 8 then
      -- The live-admitted terminal claims the tick; the request retires
      -- without a commit observation.
      navigation:cancel()
    else
      driveEdge(navigation, query, intent)
    end
  end
  Assert.deepEqual(directions, { "east@5,8", "east@6,8", "east@7,8", "west@8,8" })
  Assert.deepEqual({ player.fieldX, player.fieldZ }, { 8, 8 })
  Assert.isFalse(navigation:takeFailure(), "a completed entry never reports a failure")
end

function T.entry_final_step_survives_live_surface_divergence()
  -- The probe plans the warp tile on one surface while the live player
  -- resolves another: the diverged final approach still steps on through
  -- live admission instead of replanning itself to death at the stand.
  local map = fakeMap(nil, { { x = 8, z = 8 } })
  local player = playerAt(7, 8, "east")
  local query = queryFor(map, player, {
    isIntendedEntry = function(standX, standZ, facing, targetX, targetZ)
      return standX == 8 and standZ == 8 and facing == "west" and targetX == 8 and targetZ == 8
    end,
    isLiveIntendedEntry = function(direction, targetX, targetZ)
      return player.fieldX == 8 and player.fieldZ == 8 and direction == "west" and targetX == 8 and targetZ == 8
    end,
    resolveDirection = function(direction)
      if direction == "east" and player.fieldX == 7 and player.fieldZ == 8 then
        return { kind = "step", fieldX = 8, fieldZ = 8, surfaceId = 99 }
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new({ maxSearches = 1 })
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 8, fieldZ = 8, surfaceId = 0 }))
  local first = navigation:nextIntent(query)
  Assert.notNil(first, "the diverged final approach still emits without a replan")
  Assert.equal(first.direction, "east")
  -- The commit lands on the live surface, dropping the stale plan; the
  -- next tick completes through the live-admitted terminal.
  player.fieldX, player.fieldZ = 8, 8
  player.facing = "east"
  navigation:observeCommit({ fieldX = 8, fieldZ = 8, surfaceId = 99 })
  local terminal = navigation:nextIntent(query)
  Assert.notNil(terminal, "the arrival stand still fires its live terminal")
  Assert.equal(terminal.direction, "west")
  navigation:cancel()
  Assert.isFalse(navigation:takeFailure(), "a completed entry never reports a failure")
end

function T.stalled_entry_with_a_stale_live_trigger_emits_nothing()
  -- Live verification stays mandatory: a suppressed or stale trigger never
  -- completes the entry, even when the walk already reached its stand.
  local map = fakeMap(nil, { { x = 5, z = 0 } })
  local player = playerAt(5, 1, "east")
  local query = queryFor(map, player, {
    isIntendedEntry = function(standX, standZ, facing, targetX, targetZ)
      return standX == 5 and standZ == 1 and facing == "north" and targetX == 5 and targetZ == 0
    end,
    isLiveIntendedEntry = function()
      return false
    end,
  })
  local navigation = FieldNavigation.new({ maxSearches = 1 })
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 5, fieldZ = 0 }))
  local emitted = 0
  for _ = 1, 8 do
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    emitted = emitted + 1
  end
  Assert.equal(emitted, 0, "a stale live trigger never completes the entry")
  Assert.isFalse(navigation:isActive())
  Assert.isTrue(navigation:takeFailure())
end

function T.seamless_handoff_rebases_the_stable_target()
  local map = fakeMap()
  local player = playerAt(4, 0, "east")
  local query = queryFor(map, player)
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 6, fieldZ = 0, surfaceId = 0 }))
  Assert.notNil(navigation:nextIntent(query), "the route plans")
  -- A settled seamless handoff under a new map identity rebases the stable
  -- target instead of ending the request.
  query.mapId = 61
  map.mapId = 61
  local intent = navigation:nextIntent(query)
  Assert.notNil(intent, "the rebased target replans after the handoff")
  local budgets = navigation:budgetSnapshot()
  Assert.equal(budgets.continuations, 1, "the handoff consumes one bounded continuation")
  Assert.equal(budgets.searches, 2, "the continuation replans inside the search budget")
  navigation:cancel()
end

-- A resident fringe where the physical probe answers past the collision
-- window: mirrors the production region edge (a real committed step plus
-- the engine recenter is the only way past it).
local function fringeMap()
  local plate = flatPlate(0, 0)
  plate.cellKey = "c0"
  plate.sourceSurfaceId = 0
  local map = fakeMap(nil, nil)
  map.terrain = TerrainSurface.new({ plates = { plate } })
  map.coverage = {
    containsGlobal = function(_, x, _)
      return x < 32
    end,
    mapHeaderAt = function(_, x)
      return x < 32 and 60 or nil
    end,
  }
  map.probePhysicalCell = function(_, _, _, _)
    return { surfaceId = nil, cellKey = "edge", sourceSurfaceId = 0, worldY = 0, collision = { blocked = false } }
  end
  return map
end

function T.region_edge_crossing_emits_and_continues_after_settle()
  local map = fringeMap()
  local player = playerAt(30, 0, "east")
  local query = queryFor(map, player)
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 40, fieldZ = 0 }))
  local crossed = false
  local peak = { continuations = 0, searches = 0 }
  local calls = 0
  while navigation:isActive() and calls < 12 do
    local intent = awaitIntent(navigation, query, 512, "region edge route intent")
    if intent == nil then
      break
    end
    calls = calls + 1
    local snapshot = navigation:budgetSnapshot()
    peak.continuations = math.max(peak.continuations, snapshot.continuations)
    peak.searches = math.max(peak.searches, snapshot.searches)
    Assert.notNil(intent.direction, "fringe intents stay ordinary edges")
    if player.fieldX < 31 then
      driveEdge(navigation, query, intent)
    else
      -- The region-edge crossing commits beyond the resident window: the
      -- settled handoff arrives under a new map identity with recentered
      -- coverage, exactly like the engine rebase.
      crossed = true
      player.fieldX = 33
      query.mapId = 61
      map.mapId = 61
      map.coordinateOrigin = { x = 2, z = 0 }
      navigation:observeCommit({ fieldX = 33, fieldZ = 0, surfaceId = nil })
    end
  end
  Assert.isTrue(crossed, "the route must reach the region edge")
  Assert.isTrue(peak.continuations <= 2, "seamless continuations stay within shared limits")
  Assert.isTrue(peak.searches <= 3, "continuation replans stay within the search budget")
end

function T.moving_actor_replans_and_vanished_actor_ends()
  local map = fakeMap()
  local player = playerAt(4, 1, "east")
  local actorPos = { fieldX = 7, fieldZ = 1 }
  local query = queryFor(map, player, {
    actorTile = function()
      if actorPos == nil then
        return nil
      end
      return { fieldX = actorPos.fieldX, fieldZ = actorPos.fieldZ }
    end,
    resolveIntent = function(fieldX, fieldZ, _, _, facing)
      if actorPos ~= nil and fieldX == actorPos.fieldX - 1 and fieldZ == actorPos.fieldZ and facing == "east" then
        return { kind = "object", object = { actorId = "npc:1" } }
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "actor", actorId = "npc:1", fieldX = 7, fieldZ = 1 }))
  local first = navigation:nextIntent(query)
  Assert.notNil(first, "the first plan emits against the live tile")
  local searchesBefore = navigation:budgetSnapshot().searches
  actorPos = { fieldX = 9, fieldZ = 1 }
  local second = navigation:nextIntent(query)
  Assert.notNil(second, "a moved actor replans instead of chasing stale coordinates")
  Assert.isTrue(navigation:budgetSnapshot().searches > searchesBefore, "the actor move consumes a bounded replan")
  actorPos = nil
  local calls = 0
  while navigation:isActive() and calls < 10 do
    if navigation:nextIntent(query) == nil then
      break
    end
    calls = calls + 1
  end
  Assert.isFalse(navigation:isActive(), "a vanished actor ends the request")
end

function T.executed_edges_never_exceed_the_request_budget()
  local map = fakeMap()
  local player = playerAt(4, 0, "east")
  local query = queryFor(map, player)
  local navigation = FieldNavigation.new({ maxEdges = 1 })
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 10, fieldZ = 0, surfaceId = 0 }))
  local edges = 0
  local calls = 0
  while navigation:isActive() and calls < 10 do
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    calls = calls + 1
    if intent.direction ~= nil then
      driveEdge(navigation, query, intent)
      edges = edges + 1
    end
  end
  Assert.isTrue(edges <= 1, "executed movement edges respect the request cap")
  Assert.isFalse(navigation:isActive(), "an edge-exhausted request ends")
end

function T.partial_arrival_with_a_live_facing_warp_executes_it()
  local blocked = {}
  for z = 0, 31 do
    blocked["6:" .. z] = true
  end
  local map = fakeMap(blocked, { { x = 6, z = 1 } })
  local player = playerAt(4, 1, "east")
  local query = queryFor(map, player, {
    liveWarpTarget = function(direction)
      if player.fieldX == 5 and player.fieldZ == 1 and direction == "east" then
        return { fieldX = 6, fieldZ = 1 }
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 8, fieldZ = 1, surfaceId = 0 }))
  local first = awaitIntent(navigation, query, 512, "partial arrival edge")
  Assert.notNil(first, "the partial plan emits its reachable walk edge")
  driveEdge(navigation, query, first)
  Assert.equal(player.fieldX, 5)
  local warp = awaitIntent(navigation, query, 512, "arrival warp edge")
  Assert.notNil(warp, "the arrival tile offers its live warp instead of failing")
  Assert.equal(warp.direction, "east")
  Assert.isNil(warp.heldDirection, "the warp edge never synthesizes held keys")
  -- The ordinary transition claims the warp edge: no commit observation follows.
  Assert.isNil(navigation:nextIntent(query), "the warp edge retires the request")
  Assert.isFalse(navigation:isActive())
  Assert.isFalse(navigation:takeFailure(), "a completed walk-then-warp reports no failure")
end

function T.partial_arrival_prefers_current_facing_then_fixed_order()
  local blocked = { ["3:1"] = true, ["5:1"] = true, ["4:0"] = true, ["4:2"] = true }
  local map = fakeMap(blocked, nil)
  local function warpQuery(player)
    return queryFor(map, player, {
      liveWarpTarget = function(direction)
        if direction == "north" or direction == "east" then
          return { fieldX = 9, fieldZ = 9 }
        end
        return nil
      end,
    })
  end
  local south = playerAt(4, 1, "south")
  local southNavigation = FieldNavigation.new()
  Assert.isTrue(southNavigation:request({ kind = "tile", fieldX = 8, fieldZ = 1, surfaceId = 0 }))
  local southWarp = southNavigation:nextIntent(warpQuery(south))
  Assert.notNil(southWarp, "a boxed arrival tile still offers its live warp")
  Assert.equal(southWarp.direction, "north", "a facing with no warp falls through to fixed order")
  local east = playerAt(4, 1, "east")
  local eastNavigation = FieldNavigation.new()
  Assert.isTrue(eastNavigation:request({ kind = "tile", fieldX = 8, fieldZ = 1, surfaceId = 0 }))
  local eastWarp = eastNavigation:nextIntent(warpQuery(east))
  Assert.notNil(eastWarp)
  Assert.equal(eastWarp.direction, "east", "the current facing wins when it warps")
end

function T.partial_arrival_without_a_live_warp_still_fails()
  local blocked = { ["3:1"] = true, ["5:1"] = true, ["4:0"] = true, ["4:2"] = true }
  local map = fakeMap(blocked, nil)
  local player = playerAt(4, 1, "south")
  local query = queryFor(map, player, {
    liveWarpTarget = function()
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 8, fieldZ = 1, surfaceId = 0 }))
  Assert.isNil(navigation:nextIntent(query), "no walk and no warp ends the request")
  Assert.isFalse(navigation:isActive())
  Assert.isTrue(navigation:takeFailure(), "an unreachable tap with no warp still reports failure")
end

function T.unreachable_adjacent_tap_turns_to_face_the_tapped_tile()
  local blocked = { ["5:1"] = true, ["4:1"] = true }
  local map = fakeMap(blocked, nil)
  local player = playerAt(4, 0, "east")
  local query = queryFor(map, player)
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 5, fieldZ = 1, surfaceId = 0 }))
  local step = awaitIntent(navigation, query, 512, "partial adjacent walk edge")
  Assert.equal(step.direction, "east", "the partial route walks to the closest reachable tile")
  driveEdge(navigation, query, step)
  Assert.equal(player.fieldX, 5)
  Assert.equal(player.fieldZ, 0)
  local turn = awaitIntent(navigation, query, 512, "adjacent arrival facing turn")
  Assert.notNil(turn, "arriving beside the unreachable tapped tile turns toward it")
  Assert.equal(turn.turn, "south", "the player faces the adjacent tapped tile")
  Assert.isNil(turn.direction, "the facing turn never steps")
  player.facing = turn.turn
  Assert.isNil(navigation:nextIntent(query), "the facing turn retires the unfinished route")
  Assert.isFalse(navigation:isActive())
  Assert.isTrue(navigation:takeFailure(), "the unreachable tap still reports failure after facing it")
end

function T.partial_arrival_steps_into_an_active_script_trigger_then_stops()
  -- A single-row corridor: the rows above and below are walled off, so
  -- the only walkable path to the goal crosses the terminal tile.
  local blocked = {}
  for x = 0, 31 do
    blocked[x .. ":0"] = true
    blocked[x .. ":2"] = true
  end
  local map = fakeMap(blocked, nil)
  local player = playerAt(4, 1, "east")
  local query = queryFor(map, player, {
    isTerminal = function(fieldX, fieldZ)
      return fieldX == 6 and fieldZ == 1
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 8, fieldZ = 1, surfaceId = 0 }))
  local first = navigation:nextIntent(query)
  Assert.notNil(first, "the partial plan emits its reachable walk edge")
  driveEdge(navigation, query, first)
  Assert.equal(player.fieldX, 5)
  local trigger = navigation:nextIntent(query)
  Assert.notNil(trigger, "the arrival tile steps into the script trigger instead of stopping before it")
  Assert.equal(trigger.direction, "east")
  Assert.isNil(trigger.heldDirection, "the trigger edge never synthesizes held keys")
  driveEdge(navigation, query, trigger)
  Assert.equal(player.fieldX, 6, "navigation stops after stepping into the trigger zone")
  Assert.isNil(navigation:nextIntent(query), "the trigger step retires the request")
  Assert.isFalse(navigation:isActive())
  Assert.isFalse(navigation:takeFailure(), "a completed walk-then-trigger reports no failure")
end

function T.malformed_requests_are_refused()
  local navigation = FieldNavigation.new()
  Assert.isFalse(navigation:request(nil), "a missing target is refused")
  Assert.isFalse(navigation:request({ kind = "tile", fieldX = 1.5, fieldZ = 0 }), "fractional tiles are refused")
  Assert.isFalse(navigation:request({ kind = "actor", fieldX = 1, fieldZ = 0 }), "actors need identity")
  Assert.isFalse(navigation:request({ kind = "warp", fieldX = 1, fieldZ = 0 }), "unknown kinds are refused")
  Assert.isFalse(navigation:isActive())
end

function T.replacement_request_supersedes_the_pending_route()
  local map = fakeMap()
  local player = playerAt(4, 0, "east")
  local query = queryFor(map, player)
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 6, fieldZ = 0, surfaceId = 0 }))
  Assert.notNil(navigation:nextIntent(query), "the first route plans")
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 4, fieldZ = 2, surfaceId = 0 }))
  local budgets = navigation:budgetSnapshot()
  Assert.equal(budgets.searches, 0, "replacement restarts the shared budgets")
  Assert.equal(budgets.edges, 0)
end

function T.tile_tap_on_a_counter_talks_to_the_guard_behind_it()
  -- The border-guard pattern: the tapped counter tile (4,13) is faced
  -- from the south stand (4,14), and the resolver answers with the
  -- guard's tile one step beyond the counter.
  local map = fakeMap()
  local player = playerAt(4, 16, "north")
  local query = queryFor(map, player, {
    resolveIntent = function(fieldX, fieldZ, _, _, facing)
      if fieldX == 4 and fieldZ == 14 and facing == "north" then
        return {
          kind = "object",
          mapId = 60,
          targetFieldX = 4,
          targetFieldZ = 12,
          targetSurfaceId = 0,
          object = { actorId = "guard:1", objectEventId = 1, spriteId = 7 },
        }
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 4, fieldZ = 13, surfaceId = 0 }))
  local acted = false
  local calls = 0
  while navigation:isActive() and calls < 20 do
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    calls = calls + 1
    if intent.action == true then
      acted = true
    elseif intent.direction ~= nil then
      driveEdge(navigation, query, intent)
    elseif intent.turn ~= nil then
      player.facing = intent.turn
    end
  end
  Assert.isTrue(acted, "the counter tap walks up and acts across the counter")
  Assert.equal(player.fieldX, 4)
  Assert.equal(player.fieldZ, 14)
  Assert.isFalse(navigation:isActive())
end

function T.actor_tap_on_a_guard_behind_a_counter_acts_across_it()
  -- Tapping the guard sprite itself (actor target) must behave like
  -- tapping the counter: the counter tile is blocked, so the route uses
  -- the distance-2 stand in front of the counter and the resolver's
  -- counter extension answers from there.
  local map = fakeMap({ ["4:13"] = true })
  local player = playerAt(4, 16, "north")
  local guardIntent = function()
    return {
      kind = "object",
      mapId = 60,
      targetFieldX = 4,
      targetFieldZ = 12,
      targetSurfaceId = 0,
      object = { actorId = "guard:1", objectEventId = 1, spriteId = 7 },
    }
  end
  local query = queryFor(map, player, {
    actorTile = function(actorId)
      Assert.equal(actorId, "guard:1")
      return { fieldX = 4, fieldZ = 12 }
    end,
    resolveIntent = function(fieldX, fieldZ, _, _, facing)
      if fieldX == 4 and fieldZ == 14 and facing == "north" then
        return guardIntent()
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "actor", actorId = "guard:1", fieldX = 4, fieldZ = 12 }))
  local acted = false
  local calls = 0
  while navigation:isActive() and calls < 20 do
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    calls = calls + 1
    if intent.action == true then
      acted = true
    elseif intent.direction ~= nil then
      driveEdge(navigation, query, intent)
    elseif intent.turn ~= nil then
      player.facing = intent.turn
    end
  end
  Assert.isTrue(acted, "the guard tap walks to the counter front and acts across it")
  Assert.equal(player.fieldX, 4)
  Assert.equal(player.fieldZ, 14)
  Assert.isFalse(navigation:isActive())
end

function T.tile_tap_on_a_guard_tile_behind_a_counter_acts_across_it()
  -- The Nurse Joy pattern: the tap lands on the guard's own floor tile
  -- (the picker falls through to terrain when the sprite rect is
  -- missed), the counter tile between is blocked, and the resolver
  -- answers from the counter-front stand two steps away.
  local map = fakeMap({ ["4:13"] = true })
  local player = playerAt(4, 16, "north")
  local query = queryFor(map, player, {
    resolveIntent = function(fieldX, fieldZ, _, _, facing)
      if fieldX == 4 and fieldZ == 14 and facing == "north" then
        return {
          kind = "object",
          mapId = 60,
          targetFieldX = 4,
          targetFieldZ = 12,
          targetSurfaceId = 0,
          object = { actorId = "guard:1", objectEventId = 1, spriteId = 7 },
        }
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 4, fieldZ = 12, surfaceId = 0 }))
  local acted = false
  local calls = 0
  while navigation:isActive() and calls < 20 do
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    calls = calls + 1
    if intent.action == true then
      acted = true
    elseif intent.direction ~= nil then
      driveEdge(navigation, query, intent)
    elseif intent.turn ~= nil then
      player.facing = intent.turn
    end
  end
  Assert.isTrue(acted, "the guard tile tap walks to the counter front and acts across it")
  Assert.equal(player.fieldX, 4)
  Assert.equal(player.fieldZ, 14)
  Assert.isFalse(navigation:isActive())
end

function T.tile_tap_on_plain_ground_beside_an_npc_does_not_route_around_it()
  -- Tapping empty ground south of an NPC must not walk around the NPC to
  -- talk from the far side: the one-step object extension is the counter
  -- entry, so a positively non-counter tile only ever answers for its
  -- own tile.
  local map = fakeMap()
  local player = playerAt(5, 8, "north")
  local query = queryFor(map, player, {
    isCounterTile = function()
      return false
    end,
    resolveIntent = function(fieldX, fieldZ, _, _, facing)
      if fieldX == 5 and fieldZ == 4 and facing == "south" then
        return {
          kind = "object",
          mapId = 60,
          targetFieldX = 5,
          targetFieldZ = 5,
          targetSurfaceId = 0,
          object = { actorId = "npc:1", objectEventId = 1, spriteId = 7 },
        }
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 5, fieldZ = 6, surfaceId = 0 }))
  local acted = false
  local calls = 0
  while navigation:isActive() and calls < 20 do
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    calls = calls + 1
    if intent.action == true then
      acted = true
    elseif intent.direction ~= nil then
      driveEdge(navigation, query, intent)
    elseif intent.turn ~= nil then
      player.facing = intent.turn
    end
  end
  Assert.isFalse(acted, "empty ground beside an NPC never borrows its interaction")
  Assert.isFalse(navigation:isActive())
end

function T.unreachable_tap_beyond_a_standing_warp_steps_on_then_warps()
  -- East/west (and south) entrances need a press from the warp tile
  -- itself: a tap beyond the wall first walks onto the warp tile without
  -- retiring, then the next tick fires the press instead of cancelling.
  local blocked = {}
  for z = 0, 31 do
    blocked["6:" .. z] = true
  end
  blocked["5:1"] = nil -- the standing warp tile stays walkable
  local map = fakeMap(blocked, nil)
  local player = playerAt(3, 1, "east")
  local onWarp = false
  local query = queryFor(map, player, {
    isTerminal = function(fieldX, fieldZ)
      return fieldX == 5 and fieldZ == 1
    end,
    isWarpTile = function(fieldX, fieldZ)
      return fieldX == 5 and fieldZ == 1
    end,
    liveWarpTarget = function(direction)
      if player.fieldX == 5 and player.fieldZ == 1 and direction == "east" then
        return { fieldX = 6, fieldZ = 1 }
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 8, fieldZ = 1, surfaceId = 0 }))
  local first = awaitIntent(navigation, query, 512, "unreachable warp walk edge")
  Assert.notNil(first, "the partial plan emits its reachable walk edge")
  driveEdge(navigation, query, first)
  Assert.equal(player.fieldX, 4)
  local warpStep = awaitIntent(navigation, query, 512, "warp parking edge")
  Assert.notNil(warpStep, "the arrival walks onto the warp tile instead of stopping before it")
  Assert.equal(warpStep.direction, "east")
  driveEdge(navigation, query, warpStep)
  Assert.equal(player.fieldX, 5, "navigation parks on the warp tile with the request alive")
  Assert.isTrue(navigation:isActive(), "the warp step must not retire before the press")
  onWarp = player.fieldX == 5
  local press = awaitIntent(navigation, query, 512, "parked warp press")
  Assert.notNil(press, "the parked warp tile fires its press on the next tick")
  Assert.equal(press.direction, "east")
  Assert.isTrue(onWarp)
  navigation:cancel()
  Assert.isFalse(navigation:takeFailure(), "the walk-then-warp arrival reports no failure")
end

function T.script_trigger_arrival_still_retires_after_its_step()
  -- The warp/step split must not change coordinate arrivals: stepping
  -- into a script zone still retires the request on the next sighting.
  local blocked = {}
  for x = 0, 31 do
    blocked[x .. ":0"] = true
    blocked[x .. ":2"] = true
  end
  local map = fakeMap(blocked, nil)
  local player = playerAt(4, 1, "east")
  local query = queryFor(map, player, {
    isTerminal = function(fieldX, fieldZ)
      return fieldX == 6 and fieldZ == 1
    end,
    isWarpTile = function()
      return false
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 8, fieldZ = 1, surfaceId = 0 }))
  local first = navigation:nextIntent(query)
  Assert.notNil(first)
  driveEdge(navigation, query, first)
  local trigger = navigation:nextIntent(query)
  Assert.notNil(trigger)
  driveEdge(navigation, query, trigger)
  Assert.isNil(navigation:nextIntent(query), "the trigger step retires the request")
  Assert.isFalse(navigation:isActive())
end

function T.assisted_interaction_request_acts_only_on_its_confirmed_identity()
  local map = fakeMap()
  local player = playerAt(4, 0, "east")
  local intent = {
    kind = "background",
    mapId = 60,
    targetFieldX = 6,
    targetFieldZ = 0,
    targetSurfaceId = 0,
    scriptBankId = nil,
    scriptId = "sign",
    background = { eventIndex = 3, type = 1, direction = 0 },
  }
  local query = queryFor(map, player, {
    resolveIntent = function(fieldX, fieldZ, _, _, facing)
      if fieldX == 5 and fieldZ == 0 and facing == "east" then
        return intent
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  local target = {
    kind = "tile",
    fieldX = 6,
    fieldZ = 0,
    surfaceId = 0,
    assistance = { kind = "interaction", identity = intent, feedback = "ordinary" },
  }
  Assert.isTrue(navigation:request(target), "the assisted interaction request is admitted")
  local copied = assert(navigation.target, "an admitted request keeps its target")
  Assert.notNil(copied.assistance, "the selected identity survives the request copy")
  local first = navigation:nextIntent(query)
  Assert.notNil(first, "the confirmed approach plans")
  Assert.equal(first.direction, "east")
  driveEdge(navigation, query, first)
  Assert.equal(player.fieldX, 5, "the route walks to the confirming stand")
  local action = navigation:nextIntent(query)
  Assert.notNil(action, "the matching live intent produces the final Action")
  Assert.isTrue(action.action, "the last edge is the Action, not another step")
  Assert.isNil(navigation:nextIntent(query), "the Action retires the request")
  Assert.isFalse(navigation:isActive())
  Assert.isFalse(navigation:takeFailure(), "a completed assisted interaction reports no failure")
  -- The chosen identity no longer confirms: no substituted Action, no
  -- plain walk onto the tile, just the bounded failure.
  query.resolveIntent = function()
    return nil
  end
  Assert.isTrue(navigation:request(target), "a second assisted request is admitted")
  Assert.isNil(awaitIntent(navigation, query, 512, "unconfirmed assisted selection"), "an unconfirmed selection never acts")
  Assert.isFalse(navigation:isActive(), "the unconfirmed selection ends")
  Assert.isTrue(navigation:takeFailure(), "the unconfirmed selection reports failure")
end

function T.assisted_actor_request_tracks_a_moving_npc_by_stable_identity()
  local map = fakeMap()
  local player = playerAt(4, 0, "east")
  local actorPos = { fieldX = 6, fieldZ = 0 }
  local function actorIntent(fieldX, fieldZ)
    return {
      kind = "object",
      mapId = map.mapId,
      targetFieldX = fieldX,
      targetFieldZ = fieldZ,
      targetSurfaceId = 0,
      scriptBankId = nil,
      scriptId = "talk",
      object = { actorId = "npc:1", objectEventId = 7, spriteId = 3 },
    }
  end
  local reference = actorIntent(6, 0)
  local query = queryFor(map, player, {
    actorTile = function(actorId)
      Assert.equal(actorId, "npc:1")
      return { fieldX = actorPos.fieldX, fieldZ = actorPos.fieldZ }
    end,
    resolveIntent = function(fieldX, fieldZ, _, _, facing)
      if
        fieldX == actorPos.fieldX - 1
        and fieldZ == actorPos.fieldZ
        and facing == "east"
        or fieldX == actorPos.fieldX + 1
          and fieldZ == actorPos.fieldZ
          and facing == "west"
      then
        return actorIntent(actorPos.fieldX, actorPos.fieldZ)
      end
      return nil
    end,
    standSample = function(fieldX, fieldZ)
      if map.collision:containsLocal(fieldX, fieldZ) and not map.collision:isBlockedLocal(fieldX, fieldZ) then
        return { surfaceId = 0, worldY = 0 }
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  local target = {
    kind = "actor",
    actorId = "npc:1",
    fieldX = 6,
    fieldZ = 0,
    assistance = { kind = "interaction", identity = reference, feedback = "interaction" },
  }
  Assert.isTrue(navigation:request(target), "the assisted actor request is admitted")
  -- The NPC steps before planning and again mid-route: identity follows
  -- the live tile, never the captured coordinates.
  actorPos = { fieldX = 7, fieldZ = 0 }
  local acted = false
  local steps = 0
  while steps < 20 do
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    if intent.direction ~= nil then
      driveEdge(navigation, query, intent)
      steps = steps + 1
      if steps == 1 then
        actorPos = { fieldX = 8, fieldZ = 0 }
      end
    elseif intent.action == true then
      acted = true
      Assert.equal(query.player.facing ~= nil, true, "the final action has a facing player")
      Assert.isNil(navigation:nextIntent(query), "the Action retires the assisted actor request")
      break
    elseif intent.turn ~= nil then
      player.facing = intent.turn
    else
      error("unexpected assisted actor intent shape")
    end
  end
  Assert.isTrue(acted, "a near tap on a moving NPC still produces exactly one ordinary Action")
  Assert.isFalse(navigation:isActive(), "the assisted actor request retires after its Action")
  -- A replacement actor on the original tile is a different identity and
  -- must never be interacted with.
  local impostor = actorIntent(6, 0)
  impostor.object = { actorId = "npc:2", objectEventId = 8, spriteId = 3 }
  local goal = nil
  local probeNavigation = FieldNavigation.new()
  Assert.isTrue(
    probeNavigation:request({
      kind = "actor",
      actorId = "npc:1",
      fieldX = 8,
      fieldZ = 0,
      assistance = { kind = "interaction", identity = reference, feedback = "interaction" },
    })
  )
  actorPos = { fieldX = 8, fieldZ = 0 }
  query.resolveIntent = function()
    return impostor
  end
  -- Rebuild the goal against the live tile, then confirm the impostor
  -- intent does not match the selected NPC identity.
  local liveGoal = probeNavigation:_buildGoal(query)
  Assert.notNil(liveGoal, "the assisted actor goal builds against the live tile")
  Assert.isFalse(liveGoal.match(impostor), "a replacement actor on the original tile is rejected")
  -- The full route never acts for the impostor: the assisted request
  -- admits the selected identity only, so no Action fires.
  local impostorActed = false
  local impostorCalls = 0
  while probeNavigation:isActive() and impostorCalls < 256 do
    local intent = awaitIntent(probeNavigation, query, 512, "impostor actor intent")
    if intent == nil then
      break
    end
    impostorCalls = impostorCalls + 1
    if intent.direction ~= nil then
      driveEdge(probeNavigation, query, intent)
    elseif intent.action == true then
      impostorActed = true
      break
    elseif intent.turn ~= nil then
      player.facing = intent.turn
    else
      error("unexpected impostor intent shape")
    end
  end
  Assert.isFalse(impostorActed, "the impostor route produces no Action")
  Assert.isFalse(probeNavigation:isActive(), "the impostor request retires without acting")
end

function T.assisted_step_warp_losing_eligibility_mid_route_never_walks_onto_its_tile()
  local map = fakeMap()
  local player = playerAt(4, 0, "east")
  local warpLive = true
  local query = queryFor(map, player, {
    stepWarp = function(fieldX, fieldZ, _)
      if warpLive and fieldX == 6 and fieldZ == 0 then
        return { fieldX = 6, fieldZ = 0, mapId = map.mapId, entry = "step" }
      end
      return nil
    end,
    isTerminal = function(fieldX, fieldZ)
      -- The tile stops reporting as a terminal once the warp lifts,
      -- like a removed warp event mid-request.
      return warpLive and fieldX == 6 and fieldZ == 0
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({
    kind = "tile",
    fieldX = 6,
    fieldZ = 0,
    surfaceId = 0,
    assistance = {
      kind = "warp",
      identity = { mapId = map.mapId, fieldX = 6, fieldZ = 0, entry = "step" },
      feedback = "entrance",
    },
  }))
  local first = navigation:nextIntent(query)
  Assert.notNil(first, "the selected step-warp plans while eligible")
  if first.direction ~= nil then
    driveEdge(navigation, query, first)
  end
  -- The warp lifts mid-route: no fallback walk onto the tile, no warp
  -- without a transition, just the bounded failure.
  warpLive = false
  local sawWalkOntoTile = false
  for _ = 1, 20 do
    if not navigation:isActive() then
      break
    end
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    if intent.direction ~= nil then
      if query.player.fieldX + 1 == 6 and intent.direction == "east" then
        sawWalkOntoTile = true
      end
      driveEdge(navigation, query, intent)
    end
  end
  Assert.isFalse(sawWalkOntoTile, "an ineligible step-warp never degrades into a plain walk onto its tile")
  Assert.isFalse(navigation:isActive(), "the ineligible warp ends the assisted request")
  Assert.isTrue(navigation:takeFailure(), "the ineligible warp reports failure instead of retargeting")
end

function T.assisted_entry_goal_rejects_a_changed_live_warp()
  local map = fakeMap()
  local player = playerAt(5, 0, "east")
  local query = queryFor(map, player, {
    isIntendedEntry = function()
      return true
    end,
    isLiveIntendedEntry = function()
      return true
    end,
    liveWarpTarget = function()
      return { fieldX = 9, fieldZ = 0 }
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({
    kind = "tile",
    fieldX = 6,
    fieldZ = 0,
    surfaceId = 0,
    assistance = {
      kind = "warp",
      identity = { mapId = 60, fieldX = 6, fieldZ = 0, entry = "input" },
      feedback = "entrance",
    },
  }))
  Assert.isNil(navigation:nextIntent(query), "a changed live warp never crosses")
  Assert.isFalse(navigation:isActive(), "the changed warp ends the request")
  Assert.isTrue(navigation:takeFailure(), "the changed warp reports failure instead of retargeting")
end

function T.exact_ordinary_interaction_is_protected_but_never_attracts()
  local map = fakeMap()
  local player = playerAt(9, 9, "south")
  local ordinary = {
    kind = "background",
    mapId = map.mapId,
    targetFieldX = 10,
    targetFieldZ = 10,
    targetSurfaceId = 0,
    scriptBankId = nil,
    scriptId = "ordinary-event",
    background = { eventIndex = 3, type = 0, direction = 4 },
  }
  local query = queryFor(map, player, {
    resolveIntent = function()
      return ordinary
    end,
    standSample = function()
      return { surfaceId = 0, worldY = 0 }
    end,
  })
  local classification =
    FieldNavigation.classifyTarget(query, { kind = "tile", fieldX = 10, fieldZ = 10, surfaceId = 0 })
  Assert.equal(classification.kind, "interaction", "an exact ordinary event keeps its semantic interaction")
  Assert.isNil(classification.strength, "an ordinary event carries no assist strength for nearby taps")
end

function T.conflicted_exact_interaction_is_protected_but_never_attracts()
  local map = fakeMap()
  local player = playerAt(9, 9, "south")
  local function signpost(eventIndex)
    return {
      kind = "background",
      mapId = map.mapId,
      targetFieldX = 10,
      targetFieldZ = 10,
      targetSurfaceId = 0,
      scriptBankId = nil,
      scriptId = "signpost",
      background = { eventIndex = eventIndex, type = 1, direction = 4 },
    }
  end
  local query = queryFor(map, player, {
    resolveIntent = function(fieldX)
      if fieldX == 9 then
        return signpost(7)
      end
      return signpost(8)
    end,
    standSample = function()
      return { surfaceId = 0, worldY = 0 }
    end,
  })
  local classification =
    FieldNavigation.classifyTarget(query, { kind = "tile", fieldX = 10, fieldZ = 10, surfaceId = 0 })
  Assert.equal(classification.kind, "interaction", "an ambiguous exact target keeps its semantic interaction")
  Assert.isNil(classification.strength, "an ambiguous target never qualifies a nearby snap")
end

function T.recognized_signpost_keeps_its_strong_assistance()
  local map = fakeMap()
  local player = playerAt(9, 9, "south")
  local sign = {
    kind = "background",
    mapId = map.mapId,
    targetFieldX = 10,
    targetFieldZ = 10,
    targetSurfaceId = 0,
    scriptBankId = nil,
    scriptId = "signpost",
    background = { eventIndex = 7, type = 1, direction = 4 },
  }
  local query = queryFor(map, player, {
    resolveIntent = function()
      return sign
    end,
    standSample = function()
      return { surfaceId = 0, worldY = 0 }
    end,
  })
  local classification =
    FieldNavigation.classifyTarget(query, { kind = "tile", fieldX = 10, fieldZ = 10, surfaceId = 0 })
  Assert.equal(classification.kind, "interaction", "a signpost classifies as an interaction")
  Assert.equal(classification.strength, "strong", "a signpost keeps its strong assistance")
end

function T.selected_step_warp_never_converts_into_a_live_input_entry()
  local map = fakeMap()
  local player = playerAt(4, 0, "east")
  local query = queryFor(map, player, {
    isIntendedEntry = function()
      return true
    end,
    stepWarp = function(fieldX, fieldZ, _)
      if fieldX == 6 and fieldZ == 0 then
        return { fieldX = 6, fieldZ = 0, mapId = map.mapId, entry = "step" }
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({
    kind = "tile",
    fieldX = 6,
    fieldZ = 0,
    surfaceId = 0,
    assistance = {
      kind = "warp",
      identity = { mapId = map.mapId, fieldX = 6, fieldZ = 0, entry = "step" },
      feedback = "entrance",
    },
  }))
  local goal = navigation:_buildGoal(query)
  Assert.notNil(goal, "the step warp keeps its goal while an input entry is live")
  Assert.equal(goal.kind, "tile", "a selected step warp never becomes an input-entry goal")
end

function T.collected_interaction_tile_fails_without_repeated_walks()
  local map = fakeMap()
  local player = playerAt(4, 0, "east")
  local query = queryFor(map, player, {
    resolveIntent = function()
      return nil
    end,
    standSample = function(fieldX, fieldZ)
      if map.collision:containsLocal(fieldX, fieldZ) and not map.collision:isBlockedLocal(fieldX, fieldZ) then
        return { surfaceId = 0, worldY = 0 }
      end
      return nil
    end,
  })
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({
    kind = "tile",
    fieldX = 6,
    fieldZ = 0,
    surfaceId = 0,
    assistance = {
      kind = "interaction",
      identity = {
        kind = "background",
        mapId = map.mapId,
        targetFieldX = 6,
        targetFieldZ = 0,
        targetSurfaceId = 0,
        scriptBankId = nil,
        scriptId = "hidden-item",
        background = {
          eventIndex = 2,
          type = 2,
          direction = 4,
          hiddenItem = { itemId = 1, quantity = 1, flagId = 900 },
        },
      },
      feedback = "ordinary",
    },
  }))
  Assert.isNil(awaitIntent(navigation, query, 512, "collected interaction tile"), "a collected tile offers no interaction")
  Assert.isFalse(navigation:isActive(), "the collected tile ends the assisted request")
  Assert.isTrue(navigation:takeFailure(), "the collected tile reports failure instead of walking there")
  Assert.equal(
    navigation:budgetSnapshot().searches,
    1,
    "one bounded search fails instead of replanning walks onto the tile"
  )
end

function T.replacement_request_drops_the_selected_identity()
  local map = fakeMap()
  local player = playerAt(4, 0, "east")
  local query = queryFor(map, player)
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({
    kind = "tile",
    fieldX = 6,
    fieldZ = 0,
    surfaceId = 0,
    assistance = { kind = "warp", identity = { fieldX = 6, fieldZ = 0 }, feedback = "entrance" },
  }))
  Assert.notNil(navigation.target.assistance, "the assisted request carries its identity")
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 6, fieldZ = 0, surfaceId = 0 }))
  Assert.isNil(navigation.target.assistance, "a raw replacement carries no selected identity")
  Assert.isNil(navigation.target.marker and navigation.target.marker.feedback, "the marker copy loses its feedback tag")
end

function T.assisted_request_never_falls_back_to_another_terminal_on_partial_route()
  local map = fakeMap({ ["6:0"] = true, ["7:0"] = true }, { { x = 9, z = 0 } })
  local player = playerAt(4, 0, "east")
  local query = queryFor(map, player)
  local navigation = FieldNavigation.new()
  local target = {
    kind = "tile",
    fieldX = 9,
    fieldZ = 0,
    surfaceId = 0,
    assistance = { kind = "warp", identity = { fieldX = 9, fieldZ = 0 }, feedback = "entrance" },
  }
  Assert.isTrue(navigation:request(target), "an assisted warp request is admitted like a raw request")
  local copied = assert(navigation.target, "an admitted request keeps its target")
  Assert.notNil(copied.assistance, "the assisted identity survives the request copy")
  Assert.equal(copied.assistance.kind, "warp")
  for _ = 1, 20 do
    if not navigation:isActive() then
      break
    end
    local intent = navigation:nextIntent(query)
    if intent == nil then
      break
    end
    if intent.direction ~= nil then
      driveEdge(navigation, query, intent)
      Assert.isTrue(
        player.fieldX ~= 9 or player.fieldZ ~= 0,
        "an assisted partial route never steps onto an unvalidated terminal"
      )
    end
  end
  Assert.isNil(navigation.warpCrossing, "no opportunistic warp edge escapes an assisted request")
  Assert.isTrue(navigation:takeFailure(), "an unreachable assisted warp reports failure instead of retargeting")
end

local function walledTargetQuery()
  local blocked = {}
  for z = 0, 31 do
    blocked["6:" .. z] = true
  end
  local map = fakeMap(blocked)
  local player = playerAt(4, 1, "east")
  return queryFor(map, player), player
end

function T.planning_work_is_bounded_per_tick_and_completes_progressively()
  local query, player = walledTargetQuery()
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 8, fieldZ = 1, surfaceId = 0 }))
  local first = navigation:nextIntent(query)
  Assert.isNil(first, "a search larger than one slice yields no intent while it plans")
  Assert.isTrue(navigation:isActive(), "pending planning keeps the request active")
  local perTick = assert(FieldNavigation.MAX_EXPANDED_PER_TICK, "navigation publishes its per-tick search bound")
  local lastExpanded = navigation:budgetSnapshot().expanded
  Assert.isTrue(lastExpanded > 0, "the first slice does real search work")
  Assert.isTrue(lastExpanded <= perTick, "the first slice respects the per-tick search bound")
  local intent = nil
  local calls = 1
  while intent == nil and navigation:isActive() and calls < 128 do
    intent = navigation:nextIntent(query)
    calls = calls + 1
    local expanded = navigation:budgetSnapshot().expanded
    Assert.isTrue(expanded - lastExpanded <= perTick, "each tick bounds search work")
    lastExpanded = expanded
  end
  Assert.notNil(intent, "bounded planning still finishes and emits its reachable edge")
  Assert.isTrue(calls > 2, "the large search spans multiple ticks")
  Assert.equal(intent.direction, "east")
  Assert.deepEqual({ player.fieldX, player.fieldZ }, { 4, 1 })
end

function T.replacing_a_request_mid_search_discards_in_progress_work()
  local query, player = walledTargetQuery()
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 8, fieldZ = 1, surfaceId = 0 }))
  Assert.isNil(navigation:nextIntent(query), "the large search is still in progress")
  Assert.isTrue(navigation:budgetSnapshot().expanded > 0, "the in-progress search spent work")
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 5, fieldZ = 1, surfaceId = 0 }))
  Assert.equal(navigation:budgetSnapshot().expanded, 0, "a replacement drops the in-progress search budgets")
  Assert.equal(navigation:budgetSnapshot().searches, 0)
  local intent = navigation:nextIntent(query)
  Assert.notNil(intent, "the replacement plans from scratch")
  Assert.equal(intent.direction, "east")
  driveEdge(navigation, query, intent)
  Assert.equal(player.fieldX, 5)
  Assert.isNil(navigation:nextIntent(query), "the replacement route ends on arrival")
  Assert.isFalse(navigation:isActive())
end

function T.player_move_mid_search_restarts_from_the_current_start()
  local query, player = walledTargetQuery()
  local navigation = FieldNavigation.new()
  Assert.isTrue(navigation:request({ kind = "tile", fieldX = 8, fieldZ = 1, surfaceId = 0 }))
  Assert.isNil(navigation:nextIntent(query), "the large search is still pending")
  Assert.equal(navigation:budgetSnapshot().searches, 1, "the pending search started once")
  -- A script or transition moves the player without ordinary route input.
  player.fieldX = 5
  local intent = nil
  local calls = 0
  while calls < 128 do
    intent = navigation:nextIntent(query)
    calls = calls + 1
    if intent ~= nil or not navigation:isActive() then
      break
    end
  end
  Assert.isNil(intent, "a moved player never receives an edge planned from the old start")
  Assert.isFalse(navigation:isActive(), "the restarted bounded search settles without a stale route")
  Assert.isTrue(navigation:takeFailure(), "the moved start has no walkable progress")
  Assert.equal(navigation:budgetSnapshot().searches, 2, "the stale pending search is replaced by one fresh search")
end

return { tests = T }
