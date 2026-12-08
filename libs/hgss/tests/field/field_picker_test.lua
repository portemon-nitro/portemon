-- Pure geometry tests for presented-frame picking: unprojection, plate math,
-- actor hit-testing, and the uncovered fallback. Synthetic planes plus the
-- real Matrix4 forward path; the host↔clip Y mapping is anchored on the
-- renderer's own convention (map.glsl negates clip Y for the Y-inverted
-- canvas, mirrored by projectSpriteBounds on the CPU), not on the picker's
-- inverse implementation.

local Assert = require("tests.support.Assert")
local FieldGrid = require("libs.hgss.src.world.FieldGrid")
local FieldPicker = require("libs.hgss.src.field.FieldPicker")
local GymMechanismGeometry = require("libs.hgss.src.field.GymMechanismGeometry")
local Matrix4 = require("libs.math.src.Matrix4")
local TerrainSurface = require("libs.hgss.src.world.TerrainSurface")

local T = {}

local function flatPlate(id, height, minX, maxX, minZ, maxZ)
  return {
    id = id,
    normal = { x = 0, y = 1, z = 0 },
    distance = height,
    minX = minX,
    maxX = maxX,
    minZ = minZ,
    maxZ = maxZ,
    walkable = true,
  }
end

local function terrainOf(plates)
  return TerrainSurface.new({ plates = plates })
end

-- Identity local/global mapping (map origin at zero): keeps the geometry
-- under test without a runtime map fake.
local function identityWorld(terrain, overrides)
  local world = {
    terrain = terrain,
    toField = function(localX, localZ)
      return localX, localZ
    end,
    toLocal = function(globalX, globalZ)
      return globalX, globalZ
    end,
    isUncovered = function()
      return false
    end,
    committedWorldY = 0,
    actorTile = function()
      return nil
    end,
    ownActorId = nil,
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      world[key] = value
    end
  end
  return world
end

local function frameWith(view, projection)
  return {
    frameId = 7,
    view = view,
    projection = projection,
    worldViewport = { x = 10, y = 20, width = 400, height = 300 },
    actors = {},
  }
end

local function perspectiveFrame()
  local view = Matrix4.lookAt({ 0, 9, 11 }, { 0, 0, 1 }, { 0, 1, 0 })
  local projection = Matrix4.perspective(math.rad(60), 400 / 300, 0.5, 100)
  return frameWith(view, projection)
end

local function translatedPitchFrame()
  local view = Matrix4.lookAt({ 12, 18, 9 }, { 8, 8, -1 }, { 0, 1, 0 })
  local projection = Matrix4.perspective(math.rad(60), 400 / 300, 0.5, 100)
  return frameWith(view, projection), { x = 12, y = 18, z = 9 }
end

local function cameraDepth(facts, point)
  local view = facts.view
  return -(view[3] * point.x + view[7] * point.y + view[11] * point.z + view[15])
end

-- Forward-projects a world point through the frame the way the renderer
-- presents it (raw clip, then the shader's Y negation into host pixels).
-- Independent anchor: Matrix4 forward ops plus the documented shader
-- convention, never the picker's own inverse.
local function projectHost(facts, x, y, z)
  local combined = Matrix4.multiply(facts.projection, facts.view)
  local clipX, clipY, _, clipW = Matrix4.transformVector4(combined, x, y, z, 1)
  Assert.isTrue(clipW > 0, "projected point must sit in front of the camera")
  local viewport = facts.worldViewport
  return viewport.x + ((clipX / clipW) * 0.5 + 0.5) * viewport.width,
    viewport.y + ((1 - clipY / clipW) * 0.5) * viewport.height
end

local function tileHost(facts, localX, localZ, height)
  local worldX, worldZ = FieldGrid.tileCenterToWorld(localX, localZ)
  return projectHost(facts, worldX, height or 0, worldZ)
end

-- Finds a tile whose centre presents inside the viewport (camera framing is
-- a fixture detail, not the contract under test).
local function visibleTile(facts, height)
  local viewport = facts.worldViewport
  for localZ = 0, 31 do
    for localX = 0, 31 do
      local worldX, worldZ = FieldGrid.tileCenterToWorld(localX, localZ)
      local combined = Matrix4.multiply(facts.projection, facts.view)
      local clipX, clipY, _, clipW = Matrix4.transformVector4(combined, worldX, height or 0, worldZ, 1)
      if clipW > 0 then
        local hostX = viewport.x + ((clipX / clipW) * 0.5 + 0.5) * viewport.width
        local hostY = viewport.y + ((1 - clipY / clipW) * 0.5) * viewport.height
        if
          hostX > viewport.x
          and hostX < viewport.x + viewport.width
          and hostY > viewport.y
          and hostY < viewport.y + viewport.height
        then
          return localX, localZ, hostX, hostY
        end
      end
    end
  end
  error("fixture camera presents no tile centre")
end

function T.perspective_tap_recovers_the_visible_tile()
  local facts = perspectiveFrame()
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local localX, localZ, hostX, hostY = visibleTile(facts, 0)
  local target = FieldPicker.pick(facts, hostX, hostY, identityWorld(terrain))
  Assert.notNil(target, "a visible terrain tap must pick a target")
  Assert.equal(target.kind, "tile")
  Assert.equal(target.fieldX, localX)
  Assert.equal(target.fieldZ, localZ)
  Assert.equal(target.surfaceId, 1)
end

function T.orthographic_tap_recovers_the_visible_tile()
  local view = Matrix4.lookAt({ 0, 10, 0.5 }, { 0, 0, 0 }, { 0, 0, -1 })
  local facts = frameWith(view, Matrix4.orthographic(-12, 12, -9, 9, 0.5, 100))
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local localX, localZ = 14, 15
  local hostX, hostY = tileHost(facts, localX, localZ, 0)
  local viewport = facts.worldViewport
  Assert.isTrue(
    hostX > viewport.x and hostX < viewport.x + viewport.width,
    "fixture tile must present inside the viewport"
  )
  local target = FieldPicker.pick(facts, hostX, hostY, identityWorld(terrain))
  Assert.notNil(target, "an orthographic terrain tap must pick a target")
  Assert.equal(target.kind, "tile")
  Assert.equal(target.fieldX, localX)
  Assert.equal(target.fieldZ, localZ)
end

function T.missing_or_out_of_viewport_facts_pick_nothing()
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local world = identityWorld(terrain)
  Assert.isNil(FieldPicker.pick(nil, 50, 50, world), "missing facts pick nothing")
  local facts = perspectiveFrame()
  local viewport = facts.worldViewport
  Assert.isNil(
    FieldPicker.pick(facts, viewport.x - 1, viewport.y + 10, world),
    "points left of the viewport pick nothing"
  )
  Assert.isNil(
    FieldPicker.pick(facts, viewport.x + 10, viewport.y + viewport.height + 1, world),
    "points below the viewport pick nothing"
  )
end

function T.singular_and_nonfinite_frames_pick_nothing()
  local view = Matrix4.identity()
  local singular = Matrix4.scale(0, 1, 1)
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local world = identityWorld(terrain)
  local facts = frameWith(view, singular)
  Assert.isNil(FieldPicker.pick(facts, 50, 50, world), "a singular frame picks nothing")
  local poisoned = Matrix4.identity()
  poisoned[3] = 0 / 0
  facts = frameWith(poisoned, Matrix4.identity())
  Assert.isNil(FieldPicker.pick(facts, 50, 50, world), "a non-finite frame picks nothing")
end

function T.near_parallel_plates_are_skipped()
  -- A top-down orthographic ray travels straight down: a vertical wall
  -- is exactly parallel to it, so the plate solver must skip the wall.
  local view = Matrix4.lookAt({ 0, 10, 0.001 }, { 0, 0, 0 }, { 0, 0, -1 })
  local facts = frameWith(view, Matrix4.orthographic(-12, 12, -9, 9, 0.5, 100))
  local wall = {
    id = 1,
    normal = { x = 1, y = 0, z = 0 },
    distance = 0,
    minX = -100,
    maxX = 100,
    minZ = -100,
    maxZ = 100,
    walkable = true,
  }
  local viewport = facts.worldViewport
  local hostX, hostY = viewport.x + viewport.width / 2, viewport.y + viewport.height / 2
  local target = FieldPicker.pick(facts, hostX, hostY, identityWorld(terrainOf({ wall })))
  Assert.isNil(target, "a near-parallel plate is not a terrain hit")
end

function T.front_surface_wins_overlapping_planes()
  local facts = perspectiveFrame()
  local floor = flatPlate(1, 0, -100, 100, -100, 100)
  local bridge = flatPlate(2, 2, -100, 100, -100, 100)
  local terrain = terrainOf({ floor, bridge })
  local _, _, hostX, hostY = visibleTile(facts, 2)
  local target = FieldPicker.pick(facts, hostX, hostY, identityWorld(terrain))
  Assert.notNil(target, "stacked planes must still pick a target")
  Assert.equal(target.kind, "tile")
  Assert.equal(target.surfaceId, 2, "the front bridge surface wins")
end

function T.duplicate_plane_records_resolve_to_the_first()
  local facts = perspectiveFrame()
  local first = flatPlate(5, 0, -100, 100, -100, 100)
  local duplicate = flatPlate(9, 0, -100, 100, -100, 100)
  local terrain = terrainOf({ first, duplicate })
  local _, _, hostX, hostY = visibleTile(facts, 0)
  local target = FieldPicker.pick(facts, hostX, hostY, identityWorld(terrain))
  Assert.notNil(target, "duplicate records must still pick a target")
  Assert.equal(target.surfaceId, 5, "the first same-plane record is canonical")
end

function T.shared_tile_boundary_is_deterministic()
  local facts = perspectiveFrame()
  local left = flatPlate(1, 0, -100, 0, -100, 100)
  local right = flatPlate(2, 0, 0, 100, -100, 100)
  local terrain = terrainOf({ left, right })
  local world = identityWorld(terrain)
  -- The shared boundary at permission-local x = 0 presents somewhere in
  -- the viewport for this fixture; both runs must agree.
  local combined = Matrix4.multiply(facts.projection, facts.view)
  local clipX, clipY, _, clipW = Matrix4.transformVector4(combined, 0 - 16, 0, 4 - 16, 1)
  local viewport = facts.worldViewport
  local hostX = viewport.x + ((clipX / clipW) * 0.5 + 0.5) * viewport.width
  local hostY = viewport.y + ((1 - clipY / clipW) * 0.5) * viewport.height
  local first = FieldPicker.pick(facts, hostX, hostY, world)
  local second = FieldPicker.pick(facts, hostX, hostY, world)
  Assert.notNil(first, "a boundary tap must pick a tile")
  Assert.notNil(second, "a repeated boundary tap must pick a tile")
  Assert.equal(first.fieldX, second.fieldX, "boundary resolution is deterministic in x")
  Assert.equal(first.fieldZ, second.fieldZ, "boundary resolution is deterministic in z")
end

function T.uncovered_fallback_needs_resident_confirmation()
  local facts = perspectiveFrame()
  local terrain = terrainOf({})
  local _, _, hostX, hostY = visibleTile(facts, 0)
  local viewport = facts.worldViewport
  Assert.isTrue(
    hostX > viewport.x and hostX < viewport.x + viewport.width,
    "fixture point must sit inside the viewport"
  )
  local world = identityWorld(terrain, {
    isUncovered = function()
      return true
    end,
  })
  local target = FieldPicker.pick(facts, hostX, hostY, world)
  Assert.notNil(target, "a confirmed uncovered cell is a legitimate target")
  Assert.equal(target.kind, "uncovered")
  local denied = FieldPicker.pick(facts, hostX, hostY, identityWorld(terrain))
  Assert.isNil(denied, "an unconfirmed cell picks nothing")
end

function T.uncovered_fallback_never_beats_a_nearer_terrain_hit()
  local facts = perspectiveFrame()
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local _, _, hostX, hostY = visibleTile(facts, 0)
  local world = identityWorld(terrain, {
    isUncovered = function()
      return true
    end,
  })
  local target = FieldPicker.pick(facts, hostX, hostY, world)
  Assert.notNil(target, "terrain must win when present")
  Assert.equal(target.kind, "tile")
end

function T.missing_coverage_picks_nothing()
  local facts = perspectiveFrame()
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local _, _, hostX, hostY = visibleTile(facts, 0)
  local world = identityWorld(terrain, {
    toField = function()
      return nil, nil
    end,
    toLocal = function()
      return nil, nil
    end,
  })
  Assert.isNil(FieldPicker.pick(facts, hostX, hostY, world), "no coverage means no target")
end

local function actorFacts(base, entries)
  local facts = {
    frameId = base.frameId,
    view = base.view,
    projection = base.projection,
    worldViewport = base.worldViewport,
    actors = entries,
  }
  return facts
end

function T.actor_hit_uses_live_identity_not_pixels()
  local facts = perspectiveFrame()
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local localX, localZ, hostX, hostY = visibleTile(facts, 0)
  -- The sprite rect covers the tap, but the live actor stands two tiles
  -- away: the target follows identity, not the pixel under the image.
  local viewport = facts.worldViewport
  local entries = {
    {
      actorId = "npc:1",
      x0 = viewport.x,
      y0 = viewport.y,
      x1 = viewport.x + viewport.width,
      y1 = viewport.y + viewport.height,
      ndcZ = 0,
      viewDepth = -1000,
    },
  }
  local world = identityWorld(terrain, {
    actorTile = function(actorId)
      Assert.equal(actorId, "npc:1")
      return { fieldX = localX + 2, fieldZ = localZ, worldY = 0 }
    end,
  })
  local target = FieldPicker.pick(actorFacts(facts, entries), hostX, hostY, world)
  Assert.notNil(target, "a valid actor hit must produce a target")
  Assert.equal(target.kind, "actor")
  Assert.equal(target.actorId, "npc:1")
  Assert.equal(target.fieldX, localX + 2, "the live actor tile wins, not the pixel tile")
  Assert.equal(target.fieldZ, localZ)
end

function T.hidden_and_own_actors_never_become_targets()
  local facts = perspectiveFrame()
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local _, _, hostX, hostY = visibleTile(facts, 0)
  local viewport = facts.worldViewport
  local entries = {
    {
      actorId = "ghost:1",
      x0 = viewport.x,
      y0 = viewport.y,
      x1 = viewport.x + 50,
      y1 = viewport.y + 50,
      ndcZ = 0,
      viewDepth = -1000,
    },
    {
      actorId = "player",
      x0 = viewport.x,
      y0 = viewport.y,
      x1 = viewport.x + 50,
      y1 = viewport.y + 50,
      ndcZ = 0,
      viewDepth = -1000,
    },
  }
  local world = identityWorld(terrain, {
    ownActorId = "player",
    actorTile = function()
      return nil
    end,
  })
  local target = FieldPicker.pick(actorFacts(facts, entries), hostX, hostY, world)
  Assert.notNil(target, "terrain under a hidden actor is still walkable")
  Assert.equal(target.kind, "tile", "hidden and own sprites fall through to terrain")
end

function T.occluded_actor_falls_through_to_terrain()
  local facts, eye = translatedPitchFrame()
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local localX, localZ, hostX, hostY = visibleTile(facts, 0)
  local viewport = facts.worldViewport
  local worldX, worldZ = FieldGrid.tileCenterToWorld(localX, localZ)
  local behind = {
    x = eye.x + (worldX - eye.x) * 1.5,
    y = eye.y + (0 - eye.y) * 1.5,
    z = eye.z + (worldZ - eye.z) * 1.5,
  }
  local entries = {
    {
      actorId = "npc:behind",
      x0 = viewport.x,
      y0 = viewport.y,
      x1 = viewport.x + viewport.width,
      y1 = viewport.y + viewport.height,
      ndcZ = 0,
      viewDepth = cameraDepth(facts, behind),
    },
  }
  local world = identityWorld(terrain, {
    actorTile = function()
      return { fieldX = localX, fieldZ = localZ, worldY = 0 }
    end,
  })
  local target = FieldPicker.pick(actorFacts(facts, entries), hostX, hostY, world)
  Assert.notNil(target, "an occluded actor still leaves terrain behind it")
  Assert.equal(target.kind, "tile", "a sprite behind the front terrain never wins")
end

function T.foreground_actor_uses_camera_forward_depth_over_pitched_terrain()
  local facts, eye = translatedPitchFrame()
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local localX, localZ, hostX, hostY = visibleTile(facts, 0)
  local worldX, worldZ = FieldGrid.tileCenterToWorld(localX, localZ)
  local foreground = {
    x = eye.x + (worldX - eye.x) * 0.5,
    y = eye.y + (0 - eye.y) * 0.5,
    z = eye.z + (worldZ - eye.z) * 0.5,
  }
  local viewport = facts.worldViewport
  local target = FieldPicker.pick(
    actorFacts(facts, {
      {
        actorId = "npc:foreground",
        x0 = viewport.x,
        y0 = viewport.y,
        x1 = viewport.x + viewport.width,
        y1 = viewport.y + viewport.height,
        ndcZ = 0,
        viewDepth = cameraDepth(facts, foreground),
      },
    }),
    hostX,
    hostY,
    identityWorld(terrain, {
      actorTile = function()
        return { fieldX = localX, fieldZ = localZ, worldY = 0 }
      end,
    })
  )
  Assert.notNil(target, "the visible foreground sprite has a target")
  Assert.equal(target.kind, "actor", "camera-forward depth lets the foreground actor beat terrain")
  Assert.equal(target.actorId, "npc:foreground")
end

function T.tap_outside_a_small_infront_actor_rect_falls_through_to_terrain()
  local facts = perspectiveFrame()
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local localX, localZ, hostX, hostY = visibleTile(facts, 0)
  -- A small sprite rect offset from the tap with nearer depth: without a
  -- tap-point containment check it would win every open-ground tap.
  local entries = {
    {
      actorId = "npc:near",
      x0 = hostX + 20,
      y0 = hostY + 20,
      x1 = hostX + 40,
      y1 = hostY + 40,
      ndcZ = 0,
      viewDepth = -1000,
    },
  }
  local world = identityWorld(terrain, {
    actorTile = function()
      return { fieldX = localX, fieldZ = localZ, worldY = 0 }
    end,
  })
  local target = FieldPicker.pick(actorFacts(facts, entries), hostX, hostY, world)
  Assert.notNil(target, "terrain under a missed sprite is still walkable")
  Assert.equal(target.kind, "tile", "a tap outside the sprite rect never routes to the actor")
end

function T.nearby_actor_probes_honor_depth_and_verified_identity()
  local facts = perspectiveFrame()
  local eye = { x = 0, y = 9, z = 11 }
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local localX, localZ, hostX, hostY = visibleTile(facts, 0)
  -- A small sprite rect just east of the tap, inside the probe radius.
  local rect = { x0 = hostX + 2, y0 = hostY - 10, x1 = hostX + 22, y1 = hostY + 10 }
  local worldX, worldZ = FieldGrid.tileCenterToWorld(localX, localZ)
  local function entry(actorId, depth)
    return {
      actorId = actorId,
      x0 = rect.x0,
      y0 = rect.y0,
      x1 = rect.x1,
      y1 = rect.y1,
      ndcZ = 0,
      viewDepth = depth,
    }
  end
  local world = identityWorld(terrain, {
    actorTile = function()
      return { fieldX = localX, fieldZ = localZ, worldY = 0 }
    end,
  })
  local raw = FieldPicker.pick(facts, hostX, hostY, world)
  Assert.notNil(raw, "the fixture tap must pick a target before nearby probing")
  Assert.equal(raw.kind, "tile", "the tap itself misses the sprite rect")
  local behind = {
    x = eye.x + (worldX - eye.x) * 1.5,
    y = eye.y + (0 - eye.y) * 1.5,
    z = eye.z + (worldZ - eye.z) * 1.5,
  }
  local occluded =
    FieldPicker.nearby(actorFacts(facts, { entry("npc:deep", cameraDepth(facts, behind)) }), hostX, hostY, world, raw)
  Assert.notNil(occluded, "an occluded sprite still yields a candidate list")
  for _, candidate in ipairs(occluded) do
    Assert.isTrue(
      candidate.target.kind ~= "actor",
      "a sprite behind the front terrain never becomes a nearby candidate"
    )
  end
  local foreground = {
    x = eye.x + (worldX - eye.x) * 0.5,
    y = eye.y + (0 - eye.y) * 0.5,
    z = eye.z + (worldZ - eye.z) * 0.5,
  }
  local visible = FieldPicker.nearby(
    actorFacts(facts, { entry("npc:near", cameraDepth(facts, foreground)) }),
    hostX,
    hostY,
    world,
    raw
  )
  Assert.notNil(visible, "a visible sprite yields nearby candidates")
  local actorDistance = nil
  for _, candidate in ipairs(visible) do
    if candidate.target.kind == "actor" and candidate.target.actorId == "npc:near" then
      if actorDistance == nil or candidate.distance < actorDistance then
        actorDistance = candidate.distance
      end
    end
  end
  Assert.notNil(actorDistance, "the verified sprite rect contributes its actor")
  Assert.near(actorDistance, 2, 0.6, "the actor keeps its nearest verified rect distance")
end

function T.nearest_actor_wins_draw_order_breaks_ties()
  local view = Matrix4.lookAt({ 0, 9, 11 }, { 0, 0, 1 }, { 0, 1, 0 })
  local projection = Matrix4.perspective(math.rad(60), 400 / 300, 0.5, 100)
  local facts = frameWith(view, projection)
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local _, _, hostX, hostY = visibleTile(facts, 0)
  local viewport = facts.worldViewport
  local function entry(actorId, depth)
    return {
      actorId = actorId,
      x0 = viewport.x,
      y0 = viewport.y,
      x1 = viewport.x + viewport.width,
      y1 = viewport.y + viewport.height,
      ndcZ = 0,
      viewDepth = depth,
    }
  end
  local world = identityWorld(terrain, {
    actorTile = function(actorId)
      return { fieldX = 3, fieldZ = 3, worldY = 0, id = actorId }
    end,
  })
  local near = FieldPicker.pick(actorFacts(facts, { entry("far", -500), entry("near", -1000) }), hostX, hostY, world)
  Assert.notNil(near)
  Assert.equal(near.actorId, "near", "the nearer sprite wins regardless of draw order")
  local tie =
    FieldPicker.pick(actorFacts(facts, { entry("first", -1000), entry("second", -1000) }), hostX, hostY, world)
  Assert.notNil(tie)
  Assert.equal(tie.actorId, "first", "exact ties keep stable draw order")
end

function T.projected_marker_round_trips_and_rejects_unpresentable_points()
  local facts = perspectiveFrame()
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local localX, localZ, hostX, hostY = visibleTile(facts, 0)
  local world = identityWorld(terrain)
  local target = FieldPicker.pick(facts, hostX, hostY, world)
  Assert.notNil(target, "fixture tap must pick a tile")
  Assert.equal(target.marker.fieldX, target.fieldX, "tile marker keeps the stable global x coordinate")
  Assert.equal(target.marker.fieldZ, target.fieldZ, "tile marker keeps the stable global z coordinate")
  local backX, backY = FieldPicker.reproject(target.marker, facts)
  Assert.notNil(backX, "a picked marker must reproject onto the eligible frame")
  Assert.near(backX, hostX, 1.5, "reprojected marker x matches the tap")
  Assert.near(backY, hostY, 1.5, "reprojected marker y matches the tap")
  Assert.isTrue(localX ~= nil, "fixture tile exists")
  local behind, _ = FieldPicker.reproject({ x = 0, y = 0, z = 5000 }, facts)
  Assert.isNil(behind, "points behind the camera never project")
  local outside, _ = FieldPicker.reproject({ x = 100000, y = 0, z = 100000 }, facts)
  Assert.isNil(outside, "points outside the viewport never project")
  local noFacts, _ = FieldPicker.reproject(target.marker, nil)
  Assert.isNil(noFacts, "a missing frame never projects")
end

function T.tile_marker_retains_the_physical_height_frame()
  local facts = perspectiveFrame()
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local _, _, hostX, hostY = visibleTile(facts, 0)
  local target = FieldPicker.pick(facts, hostX, hostY, identityWorld(terrain, { originY = 7 }))
  Assert.notNil(target)
  Assert.equal(target.marker.originY, 7, "the destination marker records its physical Y origin")
end

-- The Falkner gym's raised car wraps the map terrain in the dynamic-plate
-- projection: a tap anywhere on the map (the elevator ride ends on the
-- second floor) must still resolve to a tile instead of raising inside the
-- plate's identity query.
function T.pick_through_the_raised_violet_wrapper_resolves_a_tile()
  local facts = perspectiveFrame()
  local plates = { flatPlate(1, 0, -100, 100, -100, 100) }
  local map = {
    mapId = 135,
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function()
        return true
      end,
    },
    terrain = TerrainSurface.new({ plates = plates, schema = "test-terrain" }),
  }
  local geometry = GymMechanismGeometry.new()
  geometry:restoreViolet(true)
  geometry:bindMap(map)
  local localX, localZ, hostX, hostY = visibleTile(facts, 0)
  local target = FieldPicker.pick(facts, hostX, hostY, identityWorld(map.terrain))
  Assert.notNil(target, "a tap over the raised car must still pick a target")
  Assert.equal(target.kind, "tile")
  Assert.equal(target.fieldX, localX)
  Assert.equal(target.fieldZ, localZ)
end

function T.projected_tile_extent_uses_axis_lengths_not_components()
  -- An almost-horizontal projected axis with nonzero vertical drift still
  -- spans a meaningful host distance: Euclidean lengths (~16 and ~10)
  -- win over the smallest nonzero component (~0.1).
  local original = FieldPicker.reproject
  FieldPicker.reproject = function(marker, _)
    -- Tile centers for local (0,0), (1,0), (0,1) under the 32-tile cell.
    if marker.x == -15.5 and marker.z == -15.5 then
      return 100, 100
    end
    if marker.x == -14.5 and marker.z == -15.5 then
      return 116, 100.1
    end
    if marker.x == -15.5 and marker.z == -14.5 then
      return 100, 110
    end
    -- Nearby ring probes and actor probes have no verified target here.
    return nil, nil
  end
  local ok, result = pcall(function()
    local facts = perspectiveFrame()
    local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
    local world = identityWorld(terrain)
    local raw = { kind = "tile", fieldX = 0, fieldZ = 0, marker = { y = 0 } }
    local candidates = FieldPicker.nearby(facts, 100, 100, world, raw)
    Assert.notNil(candidates, "a valid press yields candidates")
    Assert.isTrue(#candidates > 0, "a tilted but sizable tile keeps forgiveness candidates")
    local extent = candidates[1].tileExtent
    Assert.notNil(extent, "candidates carry the projected tile extent")
    Assert.isTrue(extent > 5, "the extent follows axis lengths (~10), not the 0.1 component")
    Assert.isTrue(extent <= 12, "the extent stays within the configured cap")
  end)
  FieldPicker.reproject = original
  Assert.isTrue(ok, "tilted-axis extent uses vector lengths: " .. tostring(result))
end

function T.nearby_probe_enumeration_stays_bounded_and_deduplicated()
  Assert.isTrue(type(FieldPicker.nearby) == "function", "a bounded nearby geometry query extends the exact picker")
  local facts = perspectiveFrame()
  local terrain = terrainOf({ flatPlate(1, 0, -100, 100, -100, 100) })
  local world = identityWorld(terrain)
  local _, _, hostX, hostY = visibleTile(facts, 0)
  local raw = FieldPicker.pick(facts, hostX, hostY, world)
  Assert.notNil(raw, "the fixture tap must pick a target before nearby probing")
  local first = FieldPicker.nearby(facts, hostX, hostY, world, raw)
  Assert.notNil(first, "a valid press yields a candidate list, possibly empty")
  Assert.isTrue(#first <= 28, "at most 28 extra geometry probes serve one release")
  local seen = {}
  for _, candidate in ipairs(first) do
    Assert.notNil(candidate.target, "every candidate carries its stable geometry target")
    Assert.isTrue(
      type(candidate.distance) == "number" and candidate.distance >= 0 and candidate.distance <= 12,
      "candidate distances stay in host units within the configured screen tolerance"
    )
    local target = candidate.target
    local key = target.kind
      .. ":"
      .. tostring(target.actorId)
      .. ":"
      .. tostring(target.fieldX)
      .. ":"
      .. tostring(target.fieldZ)
    Assert.isNil(seen[key], "one stable target keeps exactly one smallest-distance entry")
    seen[key] = true
  end
  Assert.deepEqual(FieldPicker.nearby(facts, hostX, hostY, world, raw), first, "nearby probes repeat deterministically")
  Assert.isNil(
    FieldPicker.nearby(nil, hostX, hostY, world, raw),
    "an invalid frame yields no candidates instead of raising"
  )
end

return { tests = T }
