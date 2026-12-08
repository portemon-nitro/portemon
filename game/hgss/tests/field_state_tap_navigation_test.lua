-- Presented-frame tap gesture lifecycle: press capture from the last
-- ordinary frame, single-lane mouse/touch ownership, drag and staleness
-- cancellation, one stable target per release, and the neutral destination
-- marker. The presented-frame facts are synthetic but layout-faithful; the
-- world geometry, picker, and session seams are real.

local Assert = require("tests.support.Assert")
local FieldGrid = require("libs.hgss.src.world.FieldGrid")
local FieldPicker = require("libs.hgss.src.field.FieldPicker")
local FieldState = require("game.hgss.src.field.FieldState")
local Matrix4 = require("libs.math.src.Matrix4")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")

local T = {}

local function flatTerrain()
  return TerrainSurface.new({
    plates = {
      {
        id = 0,
        minX = -100,
        minZ = -100,
        maxX = 100,
        maxZ = 100,
        normal = { x = 0, y = 1, z = 0 },
        distance = 0,
        walkable = true,
      },
    },
  })
end

local function fixtureMap()
  return {
    mapId = 61,
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function(_, x, z)
        return x >= -100 and x < 100 and z >= -100 and z < 100
      end,
      isBlockedLocal = function()
        return false
      end,
    },
    terrain = flatTerrain(),
  }
end

-- A top-down orthographic frame whose viewport matches the fake window, so
-- a forward-projected tile centre is the tap point the picker must recover.
local function fixtureFacts()
  local view = Matrix4.lookAt({ 0, 10, 0.001 }, { 0, 0, 0 }, { 0, 0, -1 })
  local projection = Matrix4.orthographic(-12, 12, -9, 9, 0.5, 100)
  return {
    frameId = 3,
    view = view,
    projection = projection,
    worldViewport = { x = 0, y = 0, width = 400, height = 300 },
    actors = {},
  }
end

local function tileHost(facts, localX, localZ)
  local worldX, worldZ = FieldGrid.tileCenterToWorld(localX, localZ)
  local combined = Matrix4.multiply(facts.projection, facts.view)
  local clipX, clipY, _, clipW = Matrix4.transformVector4(combined, worldX, 0, worldZ, 1)
  local viewport = facts.worldViewport
  return viewport.x + ((clipX / clipW) * 0.5 + 0.5) * viewport.width,
    viewport.y + ((1 - clipY / clipW) * 0.5) * viewport.height
end

local function inputFake(calls)
  local fake = {}
  function fake:pointerDown(id, x, y)
    calls[#calls + 1] = { "down", id, x, y }
  end
  function fake:pointerMove(id, x, y)
    calls[#calls + 1] = { "move", id, x, y }
  end
  function fake:pointerUp(id, x, y)
    calls[#calls + 1] = { "up", id, x, y }
  end
  return fake
end

---@param overrides table? runtime/session overrides
---@return table state, table calls, table requests, table map
local function gestureState(overrides)
  local calls = {}
  local requests = {}
  local map = fixtureMap()
  local session = {
    requestNavigation = function(_, target)
      requests[#requests + 1] = target
      return true
    end,
    inspectNavigationTarget = function()
      return { kind = "none" }
    end,
    navigationMarker = function()
      return nil
    end,
    cancelPendingMenu = function() end,
  }
  local runtime = {
    input = inputFake(calls),
    runtimeMap = map,
    player = { worldY = 0 },
    actors = {
      getById = function()
        return nil
      end,
    },
    viewport = { worldViewport = { x = 0, y = 0, width = 400, height = 300 } },
    session = session,
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      runtime[key] = value
    end
  end
  local state = setmetatable({
    runtime = runtime,
    _closedHudRevision = 0,
    _worldCapture = nil,
    _pickFrame = nil,
    _stalePointerTails = {},
    _menuPresses = {},
    _shortcutTabPresses = {},
    _suppressedHudPointers = {},
  }, FieldState)
  -- The C03 admission gate is covered by its own suites; these tests own
  -- the world lane behind it.
  state._acceptsWorldPointer = function()
    return true
  end
  state._pressClosedHud = function()
    return false
  end
  state._moveClosedHud = function()
    return false
  end
  state._releaseClosedHud = function()
    return false
  end
  state._routeBattlePointer = function()
    return false
  end
  return state, calls, requests, map
end

local function presentFrame(state, map, facts)
  state._pickFrame = {
    facts = facts,
    map = map,
    mapId = map.mapId,
    terrain = map.terrain,
    originX = map.coordinateOrigin.x,
    originZ = map.coordinateOrigin.z,
    physicalOriginX = map.physicalOrigin and map.physicalOrigin.x or nil,
    physicalOriginY = map.physicalOrigin and map.physicalOrigin.y or nil,
    physicalOriginZ = map.physicalOrigin and map.physicalOrigin.z or nil,
    hudRevision = state._closedHudRevision or 0,
  }
end

function T.press_captures_and_release_submits_the_stable_tile()
  local state, calls, requests, map = gestureState()
  local facts = fixtureFacts()
  presentFrame(state, map, facts)
  local hostX, hostY = tileHost(facts, 14, 15)
  state:mousepressed(hostX, hostY, 1)
  Assert.equal(#calls, 0, "a captured world press never reaches the input lane")
  state:mousereleased(hostX, hostY, 1)
  Assert.equal(#requests, 1, "one deliberate tap submits exactly one target")
  Assert.equal(requests[1].kind, "tile")
  Assert.equal(requests[1].fieldX, 14)
  Assert.equal(requests[1].fieldZ, 15)
  Assert.equal(#calls, 0, "a consumed release never reenters another owner")
end

function T.drag_cancels_the_route()
  local state, calls, requests, map = gestureState()
  local facts = fixtureFacts()
  presentFrame(state, map, facts)
  local hostX, hostY = tileHost(facts, 14, 15)
  state:mousepressed(hostX, hostY, 1)
  state:mousemoved(hostX + 40, hostY, 0, 0, false)
  state:mousereleased(hostX + 40, hostY, 1)
  Assert.equal(#requests, 0, "a drag is steering, not a tap")
  Assert.equal(#calls, 0, "a cancelled world gesture stays out of the input lane")
end

function T.second_pointer_never_becomes_a_second_route()
  local state, calls, requests, map = gestureState()
  local facts = fixtureFacts()
  presentFrame(state, map, facts)
  local hostX, hostY = tileHost(facts, 14, 15)
  state:mousepressed(hostX, hostY, 1)
  state:touchpressed(9, hostX, hostY)
  Assert.equal(#calls, 1, "the concurrent pointer keeps today's input behavior")
  Assert.equal(calls[1][1], "down")
  state:touchreleased(9, hostX, hostY)
  state:mousereleased(hostX, hostY, 1)
  Assert.equal(#requests, 1, "only the owning gesture submits a target")
end

function T.stale_generation_suppresses_the_release()
  local state, _, requests, map = gestureState()
  local facts = fixtureFacts()
  presentFrame(state, map, facts)
  local hostX, hostY = tileHost(facts, 14, 15)
  state:mousepressed(hostX, hostY, 1)
  state._closedHudRevision = (state._closedHudRevision or 0) + 1
  state:mousereleased(hostX, hostY, 1)
  Assert.equal(#requests, 0, "a C03 generation change voids the capture")
end

function T.map_replacement_suppresses_the_release()
  local state, _, requests, map = gestureState()
  local facts = fixtureFacts()
  presentFrame(state, map, facts)
  local hostX, hostY = tileHost(facts, 14, 15)
  state:mousepressed(hostX, hostY, 1)
  state.runtime.runtimeMap = fixtureMap()
  state:mousereleased(hostX, hostY, 1)
  Assert.equal(#requests, 0, "a replaced map voids the captured frame")
end

function T.same_map_resident_rebase_suppresses_a_captured_pick()
  local state, _, requests, map = gestureState()
  local facts = fixtureFacts()
  presentFrame(state, map, facts)
  local hostX, hostY = tileHost(facts, 14, 15)
  state:mousepressed(hostX, hostY, 1)
  map.coordinateOrigin = { x = 1, z = 2 }
  map.terrain = {}
  map.physicalOrigin = { x = 1, y = 3, z = 2 }
  state:mousereleased(hostX, hostY, 1)
  Assert.equal(#requests, 0, "a resident frame change invalidates an old presented pick")
end

function T.same_map_resident_rebase_rejects_a_stale_presented_press()
  local state, _, requests, map = gestureState()
  local facts = fixtureFacts()
  presentFrame(state, map, facts)
  local hostX, hostY = tileHost(facts, 14, 15)
  map.coordinateOrigin = { x = 1, z = 2 }
  map.terrain = {}
  map.physicalOrigin = { x = 1, y = 3, z = 2 }
  state:mousepressed(hostX, hostY, 1)
  state:mousereleased(hostX, hostY, 1)
  Assert.equal(#requests, 0, "a stale last-presented resident frame cannot start navigation")
end

function T.navigation_marker_rebases_its_sampled_height_with_the_resident_frame()
  local map = fixtureMap()
  map.coordinateOrigin = { x = 4, z = 5 }
  map.physicalOrigin = { x = 4, y = 3, z = 5 }
  local facts = fixtureFacts()
  local marker = { fieldX = 14, fieldZ = 15, x = 0, y = 5, z = 0, originY = 0 }
  local session = {
    navigationMarker = function()
      return marker
    end,
  }
  local state = setmetatable({
    runtime = { runtimeMap = map, session = session },
    _pickFrame = {
      facts = facts,
      map = map,
      terrain = map.terrain,
      fieldRegion = map.fieldRegion,
      terrainDependencyHash = map.terrainDependencyHash,
      originX = 4,
      originZ = 5,
      physicalOriginX = 4,
      physicalOriginY = 3,
      physicalOriginZ = 5,
    },
  }, FieldState)
  local centerX, centerZ = FieldGrid.tileCenterToWorld(10, 10)
  local expectedX, expectedY = FieldPicker.reproject({ x = centerX, y = 2, z = centerZ }, facts)
  local polygons = {}
  state:_drawNavigationMarker({
    getColor = function()
      return 1, 1, 1, 1
    end,
    getLineWidth = function()
      return 1
    end,
    setLineWidth = function() end,
    setColor = function() end,
    polygon = function(_, ...)
      polygons[#polygons + 1] = { ... }
    end,
  })
  Assert.notNil(expectedX, "the rebased destination remains projectable")
  Assert.equal(#polygons, 2, "the marker draws its two projected outlines")
  Assert.near(polygons[1][1] + 6, expectedX, 1e-9, "the marker uses the global tile's local X")
  Assert.near(polygons[1][2], expectedY, 1e-9, "the marker subtracts the new physical Y origin")
end

function T.viewport_change_suppresses_the_release()
  local state, _, requests, map = gestureState()
  local facts = fixtureFacts()
  presentFrame(state, map, facts)
  local hostX, hostY = tileHost(facts, 14, 15)
  state:mousepressed(hostX, hostY, 1)
  state.runtime.viewport = { worldViewport = { x = 0, y = 0, width = 800, height = 600 } }
  state:mousereleased(hostX, hostY, 1)
  Assert.equal(#requests, 0, "a resized viewport voids the captured geometry")
end

function T.owner_loss_at_release_suppresses_the_route()
  local state, _, requests, map = gestureState()
  local facts = fixtureFacts()
  presentFrame(state, map, facts)
  local hostX, hostY = tileHost(facts, 14, 15)
  state:mousepressed(hostX, hostY, 1)
  state._acceptsWorldPointer = function()
    return false
  end
  state:mousereleased(hostX, hostY, 1)
  Assert.equal(#requests, 0, "a modal or transition at release retires the gesture")
end

function T.press_without_a_presented_frame_falls_through()
  local state, calls, requests, _ = gestureState()
  state:mousepressed(100, 100, 1)
  Assert.equal(#calls, 1, "no selectable frame means today's input behavior")
  state:mousereleased(100, 100, 1)
  Assert.equal(#requests, 0)
end

function T.focus_loss_clears_frame_and_capture()
  local state, _, requests, map = gestureState()
  local facts = fixtureFacts()
  presentFrame(state, map, facts)
  local hostX, hostY = tileHost(facts, 14, 15)
  state:mousepressed(hostX, hostY, 1)
  Assert.notNil(state._worldCapture)
  -- A bare focus loss shares the HUD-cancellation seam.
  state:_cancelHudCaptures()
  Assert.isNil(state._worldCapture, "focus and geometry invalidation clear the capture")
  Assert.isNil(state._pickFrame, "focus and geometry invalidation clear the frame")
  state:mousereleased(hostX, hostY, 1)
  Assert.equal(#requests, 0)
end

function T.marker_draws_only_on_an_eligible_frame()
  local state = gestureState()
  local drawn = {}
  local lg = {
    getColor = function()
      return 1, 1, 1, 1
    end,
    getLineWidth = function()
      return 1
    end,
    setColor = function() end,
    setLineWidth = function() end,
    polygon = function(_, ...)
      drawn[#drawn + 1] = { ... }
    end,
  }
  local facts = fixtureFacts()
  -- Wire the marker through the session seam on the recording state.
  local marker = { x = 0, y = 0, z = 0 }
  state.runtime.session.navigationMarker = function()
    return marker
  end
  presentFrame(state, state.runtime.runtimeMap, facts)
  state:_drawNavigationMarker(lg)
  Assert.isTrue(#drawn > 0, "an eligible frame projects the neutral marker")
  -- A replaced map hides the marker instead of projecting stale geometry.
  state.runtime.runtimeMap = fixtureMap()
  drawn = {}
  -- NOTE: polygon is captured in the lg upvalue; rebuild counting via a fresh spy.
  local hidden = 0
  local lg2 = {
    getColor = function()
      return 1, 1, 1, 1
    end,
    getLineWidth = function()
      return 1
    end,
    setColor = function() end,
    setLineWidth = function() end,
    polygon = function()
      hidden = hidden + 1
    end,
  }
  state:_drawNavigationMarker(lg2)
  Assert.equal(hidden, 0, "a replaced map never shows a stale marker")
end

-- A resumed normal presentation replaces the pick record without ever
-- mutating the held historical facts: taps captured before the resume
-- keep resolving against the record they captured.
function T.resumed_presentation_replaces_facts_without_mutating_history()
  local state, _, _, map = gestureState()
  local first = fixtureFacts()
  presentFrame(state, map, first)
  local held = assert(state._pickFrame, "the first presentation publishes its pick record")
  local heldActors = held.facts.actors
  local second = fixtureFacts()
  second.frameId = 4
  presentFrame(state, map, second)
  Assert.isTrue(state._pickFrame.facts == second, "the resumed presentation publishes its own facts")
  Assert.isTrue(held.facts == first, "the held historical record is never mutated by later draws")
  Assert.isTrue(held.facts.actors == heldActors, "the held actor facts keep their identity across the resume")
end

function T.touch_just_outside_an_actor_rect_selects_the_actor_while_mouse_keeps_ground()
  local requests, inspections = {}, {}
  local session = {
    requestNavigation = function(_, target)
      requests[#requests + 1] = target
      return true
    end,
    inspectNavigationTarget = function(_, target)
      inspections[#inspections + 1] = target
      if target.kind == "actor" and target.actorId == "npc:near" then
        return { kind = "interaction", strength = "strong", identity = { actorId = "npc:near" } }
      end
      return { kind = "none" }
    end,
    navigationMarker = function()
      return nil
    end,
    cancelPendingMenu = function() end,
  }
  local actors = {
    getById = function(_, actorId)
      if actorId == "npc:near" then
        return { fieldX = 15, fieldZ = 15, worldY = 0 }
      end
      return nil
    end,
  }
  local function freshState()
    local state, _, _, map = gestureState({ session = session, actors = actors })
    local facts = fixtureFacts()
    local hostX, hostY = tileHost(facts, 14, 15)
    facts.actors = {
      {
        actorId = "npc:near",
        x0 = hostX + 6,
        y0 = hostY - 20,
        x1 = hostX + 26,
        y1 = hostY + 20,
        ndcZ = 0,
        viewDepth = -1000,
      },
    }
    presentFrame(state, map, facts)
    return state, hostX, hostY
  end
  local touchState, hostX, hostY = freshState()
  touchState:touchpressed(21, hostX, hostY)
  touchState:touchreleased(21, hostX, hostY)
  Assert.equal(#requests, 1, "one deliberate touch submits exactly one target")
  Assert.equal(requests[1].kind, "actor", "a touch just outside the sprite forgives toward the actor")
  Assert.equal(requests[1].actorId, "npc:near")
  local inspected = #inspections
  Assert.isTrue(inspected >= 1, "the touch consults the semantic classification")
  local mouseState, mouseX, mouseY = freshState()
  mouseState:mousepressed(mouseX, mouseY, 1)
  mouseState:mousereleased(mouseX, mouseY, 1)
  Assert.equal(#requests, 2, "the mouse tap submits its own target")
  Assert.equal(requests[2].kind, "tile", "the same point keeps its exact ground target for mouse")
  Assert.equal(#inspections, inspected, "the exact mouse lane never enters assistance")
end

function T.ambiguous_near_tie_keeps_raw_but_a_confident_winner_selects_its_actor()
  local requests = {}
  local session = {
    requestNavigation = function(_, target)
      requests[#requests + 1] = target
      return true
    end,
    inspectNavigationTarget = function(_, target)
      if target.kind == "actor" and (target.actorId == "npc:left" or target.actorId == "npc:right") then
        return { kind = "interaction", strength = "strong", identity = { actorId = target.actorId } }
      end
      return { kind = "none" }
    end,
    navigationMarker = function()
      return nil
    end,
    cancelPendingMenu = function() end,
  }
  local tiles = { ["npc:left"] = { fieldX = 13, fieldZ = 15 }, ["npc:right"] = { fieldX = 15, fieldZ = 15 } }
  local actors = {
    getById = function(_, actorId)
      local tile = tiles[actorId]
      if tile ~= nil then
        return { fieldX = tile.fieldX, fieldZ = tile.fieldZ, worldY = 0 }
      end
      return nil
    end,
  }
  local state, _, _, map = gestureState({ session = session, actors = actors })
  local facts = fixtureFacts()
  local hostX, hostY = tileHost(facts, 14, 15)
  facts.actors = {
    {
      actorId = "npc:left",
      x0 = hostX - 26,
      y0 = hostY - 20,
      x1 = hostX - 6,
      y1 = hostY + 20,
      ndcZ = 0,
      viewDepth = -1000,
    },
    {
      actorId = "npc:right",
      x0 = hostX + 6,
      y0 = hostY - 20,
      x1 = hostX + 26,
      y1 = hostY + 20,
      ndcZ = 0,
      viewDepth = -1000,
    },
  }
  presentFrame(state, map, facts)
  state:touchpressed(31, hostX, hostY)
  state:touchreleased(31, hostX, hostY)
  Assert.equal(#requests, 1, "the tied tap submits exactly one target")
  Assert.equal(requests[1].kind, "tile", "an ambiguous near tie keeps the raw ground target")
  state:touchpressed(32, hostX - 2, hostY)
  state:touchreleased(32, hostX - 2, hostY)
  Assert.equal(#requests, 2, "the confident tap submits exactly one target")
  Assert.equal(requests[2].kind, "actor", "a confident near tap selects its stable winner")
  Assert.equal(requests[2].actorId, "npc:left")
end

function T.assisted_hidden_selection_keeps_the_raw_marker_while_visible_marks_its_target()
  local requests = {}
  local mode = "hidden"
  local session = {
    requestNavigation = function(_, target)
      requests[#requests + 1] = target
      return true
    end,
    inspectNavigationTarget = function(_, target)
      if target.kind ~= "actor" or target.actorId ~= "npc:near" then
        return { kind = "none" }
      end
      if mode == "hidden" then
        return {
          kind = "interaction",
          strength = "moderate",
          identity = {
            actorId = "npc:near",
            mapId = 61,
            targetFieldX = 15,
            targetFieldZ = 15,
            background = { eventIndex = 1, hiddenItem = { flagId = 9 } },
          },
        }
      end
      if mode == "seen" then
        return {
          kind = "interaction",
          strength = "strong",
          identity = { actorId = "npc:near", mapId = 61, targetFieldX = 15, targetFieldZ = 15 },
        }
      end
      return {
        kind = "warp",
        strength = "moderate",
        identity = { mapId = 61, fieldX = 15, fieldZ = 15, entry = "input" },
      }
    end,
    navigationMarker = function()
      return nil
    end,
    cancelPendingMenu = function() end,
  }
  local actors = {
    getById = function(_, actorId)
      if actorId == "npc:near" then
        return { fieldX = 15, fieldZ = 15, worldY = 0 }
      end
      return nil
    end,
  }
  local function release()
    local state, _, _, map = gestureState({ session = session, actors = actors })
    local facts = fixtureFacts()
    local hostX, hostY = tileHost(facts, 14, 15)
    facts.actors = {
      {
        actorId = "npc:near",
        x0 = hostX + 6,
        y0 = hostY - 20,
        x1 = hostX + 26,
        y1 = hostY + 20,
        ndcZ = 0,
        viewDepth = -1000,
      },
    }
    presentFrame(state, map, facts)
    state:touchpressed(51, hostX, hostY)
    state:touchreleased(51, hostX, hostY)
    return hostX, hostY
  end
  release()
  Assert.equal(#requests, 1, "one hidden touch submits exactly one target")
  Assert.equal(requests[1].actorId, "npc:near", "the geometry target is unchanged")
  Assert.equal(requests[1].assistance.kind, "interaction")
  Assert.equal(requests[1].assistance.feedback, "ordinary", "hidden discoveries keep neutral feedback")
  Assert.equal(requests[1].marker.fieldX, 14, "the marker stays on the raw ground tile")
  Assert.equal(requests[1].marker.fieldZ, 15)
  local centerX, centerZ = FieldGrid.tileCenterToWorld(14, 15)
  Assert.equal(requests[1].marker.x, centerX, "the marker never snaps to the item position")
  Assert.equal(requests[1].marker.z, centerZ)
  Assert.isNil(requests[1].marker.feedback, "a neutral marker carries no feedback tag")
  mode = "seen"
  release()
  Assert.equal(#requests, 2)
  Assert.equal(requests[2].assistance.feedback, "interaction", "visible interactions mark their target")
  Assert.equal(requests[2].marker.fieldX, 15, "the visible marker snaps to the actor tile")
  mode = "warp"
  release()
  Assert.equal(#requests, 3)
  Assert.equal(requests[3].assistance.feedback, "entrance", "warps mark their entry")
  Assert.equal(requests[3].marker.fieldX, 15)
end

function T.touch_release_consults_bounded_assist_once_while_mouse_and_stale_gestures_never_do()
  local originalNearby = FieldPicker.nearby
  local nearbyCalls = 0
  FieldPicker.nearby = function()
    nearbyCalls = nearbyCalls + 1
    return {}
  end
  local ok, failure = xpcall(function()
    local state, _, requests, map = gestureState()
    local facts = fixtureFacts()
    presentFrame(state, map, facts)
    local hostX, hostY = tileHost(facts, 14, 15)
    state:touchpressed(41, hostX, hostY)
    state:touchreleased(41, hostX, hostY)
    Assert.equal(nearbyCalls, 1, "one valid touch release consults the bounded assist exactly once")
    Assert.equal(#requests, 1, "ordinary ground still submits its raw target once")
    Assert.equal(requests[1].kind, "tile")
    state:mousepressed(hostX, hostY, 1)
    state:mousereleased(hostX, hostY, 1)
    Assert.equal(nearbyCalls, 1, "the exact mouse lane never enters assistance")
    Assert.equal(#requests, 2)
    state:touchpressed(42, hostX, hostY)
    state:touchmoved(42, hostX + 40, hostY)
    state:touchreleased(42, hostX + 40, hostY)
    Assert.equal(#requests, 2, "a drag never submits a route")
    Assert.equal(nearbyCalls, 1, "a drag never probes")
    state:touchpressed(43, hostX, hostY)
    state._closedHudRevision = (state._closedHudRevision or 0) + 1
    state:touchreleased(43, hostX, hostY)
    Assert.equal(#requests, 2, "a stale generation retires the gesture")
    Assert.equal(nearbyCalls, 1, "a stale tail never probes")
  end, function(err)
    return err
  end)
  FieldPicker.nearby = originalNearby
  if not ok then
    error(failure, 0)
  end
end

function T.exact_ordinary_event_tap_keeps_its_interaction_beside_an_assistable_npc()
  local requests = {}
  local session = {
    requestNavigation = function(_, target)
      requests[#requests + 1] = target
      return true
    end,
    inspectNavigationTarget = function(_, target)
      -- An exact ordinary background event is resolver-confirmed but
      -- carries no assist strength; it must protect the raw tap without
      -- ever becoming a snap target itself.
      if target.kind == "tile" and target.fieldX == 14 and target.fieldZ == 15 then
        return {
          kind = "interaction",
          identity = {
            kind = "background",
            mapId = 61,
            targetFieldX = 14,
            targetFieldZ = 15,
            background = { eventIndex = 3, type = 0, direction = 4 },
          },
        }
      end
      if target.kind == "actor" and target.actorId == "npc:near" then
        return { kind = "interaction", strength = "strong", identity = { actorId = "npc:near" } }
      end
      return { kind = "none" }
    end,
    navigationMarker = function()
      return nil
    end,
    cancelPendingMenu = function() end,
  }
  local actors = {
    getById = function(_, actorId)
      if actorId == "npc:near" then
        return { fieldX = 15, fieldZ = 15, worldY = 0 }
      end
      return nil
    end,
  }
  local state, _, _, map = gestureState({ session = session, actors = actors })
  local facts = fixtureFacts()
  local hostX, hostY = tileHost(facts, 14, 15)
  facts.actors = {
    {
      actorId = "npc:near",
      x0 = hostX + 6,
      y0 = hostY - 20,
      x1 = hostX + 26,
      y1 = hostY + 20,
      ndcZ = 0,
      viewDepth = -1000,
    },
  }
  presentFrame(state, map, facts)
  state:touchpressed(61, hostX, hostY)
  state:touchreleased(61, hostX, hostY)
  Assert.equal(#requests, 1, "one exact touch submits exactly one target")
  Assert.equal(requests[1].kind, "tile", "the exact ordinary event keeps its raw tile")
  Assert.equal(requests[1].fieldX, 14)
  Assert.equal(requests[1].fieldZ, 15)
  Assert.isNil(requests[1].assistance, "the protected exact tap carries no snap identity")
end

function T.touch_never_snaps_to_an_actor_on_another_story()
  local requests = {}
  local session = {
    requestNavigation = function(_, target)
      requests[#requests + 1] = target
      return true
    end,
    inspectNavigationTarget = function(_, target)
      if target.kind == "actor" and target.actorId == "npc:far" then
        return { kind = "interaction", strength = "strong", identity = { actorId = "npc:far" } }
      end
      return { kind = "none" }
    end,
    navigationMarker = function()
      return nil
    end,
    cancelPendingMenu = function() end,
  }
  local actors = {
    getById = function(_, actorId)
      if actorId == "npc:far" then
        return { fieldX = 15, fieldZ = 15, worldY = 4, surfaceId = 1 }
      end
      return nil
    end,
  }
  local state, _, _, map = gestureState({ session = session, actors = actors })
  local facts = fixtureFacts()
  local hostX, hostY = tileHost(facts, 14, 15)
  facts.actors = {
    {
      actorId = "npc:far",
      x0 = hostX + 6,
      y0 = hostY - 20,
      x1 = hostX + 26,
      y1 = hostY + 20,
      ndcZ = 0,
      viewDepth = -1000,
    },
  }
  presentFrame(state, map, facts)
  state:touchpressed(62, hostX, hostY)
  state:touchreleased(62, hostX, hostY)
  Assert.equal(#requests, 1, "one touch submits exactly one target")
  Assert.equal(requests[1].kind, "tile", "an actor on another story never wins the snap")
  Assert.equal(requests[1].fieldX, 14)
  Assert.equal(requests[1].fieldZ, 15)
end

return { tests = T }
