-- FieldCamera exact eye placement, projection selection, and delayed Y follow.

local Assert = require("tests.support.Assert")
local FieldCamera = require("libs.hgss.src.field.FieldCamera")
local Matrix4 = require("libs.math.src.Matrix4")

local T = {}
local function approx(a, b, tolerance)
  return math.abs(a - b) < (tolerance or 1e-6)
end
local function angleIndexToRadians(raw)
  return raw * 2 * math.pi / 65536
end

local function profile(overrides)
  local value = {
    projectionType = "perspective",
    distanceTiles = 10,
    angleXRaw = -8192,
    angleYRaw = 0,
    halfFovRadians = math.rad(15),
    fullVerticalFovRadians = math.rad(30),
    nearTiles = 1,
    farTiles = 100,
    targetOffsetTiles = { x = 1, y = 2, z = 3 },
  }
  for key, replacement in pairs(overrides or {}) do
    value[key] = replacement
  end
  return value
end

local function newBarkProfile()
  return profile({
    distanceTiles = 0x0029AEC1 / 65536,
    angleXRaw = 0xDD62 - 0x10000,
    halfFovRadians = angleIndexToRadians(0x05C1),
    fullVerticalFovRadians = angleIndexToRadians(0x05C1) * 2,
    nearTiles = 0x00096000 / 65536,
    farTiles = 0x004B0000 / 65536,
    targetOffsetTiles = { x = 0, y = 0, z = 0 },
  })
end

function T.eye_uses_raw_angles_distance_and_effective_target()
  local camera = FieldCamera.new(profile(), { initialTarget = { x = 4, y = 5, z = 6 } })
  Assert.isTrue(approx(camera.target.x, 5) and approx(camera.target.y, 7) and approx(camera.target.z, 9))
  Assert.isTrue(approx(camera.eye.x, 5))
  Assert.isTrue(approx(camera.eye.y, 7 + math.sqrt(50)))
  Assert.isTrue(approx(camera.eye.z, 9 + math.sqrt(50)))
end

function T.fixed_update_applies_xz_immediately_and_delays_y_after_priming()
  local camera = FieldCamera.new(profile({ targetOffsetTiles = { x = 0, y = 0, z = 0 } }), {
    initialTarget = { x = 0, y = 0, z = 0 },
  })
  for tick = 1, 7 do
    camera:updateFixed({ x = tick, y = tick, z = tick * 2 })
  end
  camera:updateFixed({ x = 8, y = 8, z = 16 })
  Assert.equal(camera.target.x, 8)
  Assert.equal(camera.target.z, 16)
  Assert.equal(camera.target.y, 8)
  camera:updateFixed({ x = 9, y = 10, z = 18 })
  Assert.equal(camera.target.y, 9)
end

function T.orthographic_projection_uses_distance_and_half_angle()
  local camera = FieldCamera.new(
    profile({
      projectionType = "orthographic",
      distanceTiles = 20,
      halfFovRadians = math.rad(30),
    }),
    { initialTarget = { x = 0, y = 0, z = 0 }, canonicalAspect = 4 / 3 }
  )
  local halfY = math.tan(math.rad(30)) * 20
  local projection = camera:projection()
  Assert.isTrue(approx(projection[1], 1 / (halfY * 4 / 3)))
  Assert.isTrue(approx(projection[6], 1 / halfY))
end

function T.perspective_projection_preserves_vertical_fov_when_aspect_changes()
  local camera = FieldCamera.new(profile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  local canonical = camera:canonicalProjection()
  camera:setProjectionAspect(32 / 9)
  local wide = camera:projection()
  Assert.isTrue(approx(canonical[6], wide[6]), "vertical scale")
  Assert.isTrue(wide[1] < canonical[1], "wider horizontal extent")
end

function T.headbutt_strike_applies_two_source_tick_pulses_without_mutating_camera_tracking()
  local camera = FieldCamera.new(profile({ targetOffsetTiles = { x = 0, y = 0, z = 0 } }), {
    initialTarget = { x = 0, y = 0, z = 0 },
  })
  local baseline = {}
  for index, value in ipairs(camera:view()) do
    baseline[index] = value
  end
  camera:startHeadbuttStrike({ x = 0.5, y = 0, z = 0 })
  local first = false
  for tick = 1, 7 do
    camera:advanceHeadbuttStrike()
    local view = camera:view()
    local changed = false
    for index = 1, #view do
      changed = changed or not approx(view[index], baseline[index])
    end
    if tick == 1 or tick == 5 then
      Assert.isTrue(changed, "Headbutt applies each source offset pulse")
      first = first or changed
    elseif tick == 2 or tick == 6 then
      Assert.isTrue(changed, "each source pulse holds for its intervening tick")
    else
      Assert.isFalse(changed, "the camera returns between its two source pulses")
    end
  end
  Assert.isTrue(first)
  camera:endHeadbuttStrike()
  local restored = camera:view()
  for index = 1, #restored do
    Assert.isTrue(approx(restored[index], baseline[index]), "ending Headbutt restores the live camera view")
  end
end

function T.zoom_changes_projection_scale_without_moving_the_rom_camera()
  local camera = FieldCamera.new(profile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  local eye = { x = camera.eye.x, y = camera.eye.y, z = camera.eye.z }
  local canonical = camera:projection()
  local canonicalHorizontal, canonicalVertical = canonical[1], canonical[6]
  camera:setZoom(0.75)
  local zoomedOut = camera:projection()
  Assert.isTrue(approx(zoomedOut[1], canonicalHorizontal * 0.75))
  Assert.isTrue(approx(zoomedOut[6], canonicalVertical * 0.75))
  Assert.deepEqual(camera.eye, eye)
  Assert.throws(function()
    camera:setZoom(0)
  end)
end

-- Aspect/zoom invalidation must refresh the world and billboard projections
-- in place: repeated warmed reads and post-invalidation reads all observe the
-- same live array identity, with distinct identities between the two kinds.
function T.projection_caches_refresh_in_place_after_aspect_and_zoom_invalidations()
  local camera = FieldCamera.new(profile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  local projectionArray = camera:projection()
  local billboardArray = camera:billboardProjection()
  Assert.isFalse(projectionArray == billboardArray, "world and billboard projections are distinct arrays")
  Assert.equal(camera:projection(), projectionArray, "unchanged projection inputs reuse the projection array")
  Assert.equal(camera:billboardProjection(), billboardArray, "unchanged projection inputs reuse the billboard array")

  local beforeHorizontalScale = projectionArray[1]
  camera:setProjectionAspect(32 / 9)
  local wideProjection = camera:projection()
  local wideBillboard = camera:billboardProjection()
  Assert.equal(wideProjection, projectionArray, "aspect changes refresh the projection array without replacing it")
  Assert.equal(wideBillboard, billboardArray, "aspect changes refresh the billboard array without replacing it")
  Assert.isFalse(wideProjection[1] == beforeHorizontalScale, "aspect change recomputes the horizontal scale")
  camera:setProjectionAspect(32 / 9)
  Assert.equal(camera:projection(), projectionArray, "repeating the current aspect keeps the same array contents")
  Assert.equal(
    camera:billboardProjection(),
    billboardArray,
    "repeating the current aspect keeps the same billboard array contents"
  )

  local beforeZoomScale = wideProjection[1]
  camera:setZoom(0.75)
  local zoomedProjection = camera:projection()
  local zoomedBillboard = camera:billboardProjection()
  Assert.equal(zoomedProjection, projectionArray, "zoom changes refresh the projection array without replacing it")
  Assert.equal(zoomedBillboard, billboardArray, "zoom changes refresh the billboard array without replacing it")
  Assert.isTrue(
    approx(zoomedProjection[1], beforeZoomScale * 0.75),
    "zoom change recomputes the horizontal scale in place"
  )
  camera:setZoom(0.75)
  Assert.equal(camera:projection(), projectionArray, "repeating the current zoom keeps the same array contents")
  Assert.equal(
    camera:billboardProjection(),
    billboardArray,
    "repeating the current zoom keeps the same billboard array contents"
  )
end

-- Ecruteak's source projZOffset is one model unit (0.0625 tiles), versus
-- the ordinary field billboard pull of eight (0.5 tiles). Only the Z-row
-- translation changes; screen position and scale remain the world projection's.
function T.map_projection_offset_changes_only_the_billboard_depth_translation()
  local p = profile()
  local camera = FieldCamera.new(p, { initialTarget = { x = 0, y = 0, z = 0 } })
  local world = camera:projection()
  local ordinary = camera:billboardProjection()
  local gym = camera:billboardProjection(0.0625)
  local cosine = math.cos(angleIndexToRadians(p.angleXRaw))
  Assert.near(ordinary[15], world[15] + world[11] * 0.5 * cosine, 1e-9)
  Assert.near(gym[15], world[15] + world[11] * 0.0625 * cosine, 1e-9, "the gym uses one model unit")
  for index = 1, 14 do
    Assert.equal(gym[index], world[index], "only the projection Z translation changes")
  end
  Assert.equal(gym[16], world[16], "the projection W row is unchanged")
  Assert.isFalse(gym == ordinary, "the map-specific projection has its own camera-owned array")
  camera:setZoom(0.75)
  local zoomed = camera:billboardProjection(0.0625)
  Assert.near(
    zoomed[15],
    world[15] + world[11] * 0.0625 * cosine,
    1e-9,
    "custom offsets still follow zoom invalidation"
  )
end

-- Repeated warmed `view` calls must reuse one live array: the identity never
-- changes, only its 16 contents, and the contents match an independently
-- interpolated look-at at each sampled alpha.
function T.view_reuses_one_live_array_while_updating_its_contents_each_call()
  local camera = FieldCamera.new(profile({ targetOffsetTiles = { x = 0, y = 0, z = 0 } }), {
    initialTarget = { x = 0, y = 0, z = 0 },
  })
  camera:updateFixed({ x = 0, y = 0, z = 10 })
  local identity = camera:view(0)
  for _, alpha in ipairs({ 0, 0.25, 0.5, 0.75, 1 }) do
    local eyeX = camera.previousEye.x + (camera.eye.x - camera.previousEye.x) * alpha
    local eyeY = camera.previousEye.y + (camera.eye.y - camera.previousEye.y) * alpha
    local eyeZ = camera.previousEye.z + (camera.eye.z - camera.previousEye.z) * alpha
    local targetX = camera.previousTarget.x + (camera.target.x - camera.previousTarget.x) * alpha
    local targetY = camera.previousTarget.y + (camera.target.y - camera.previousTarget.y) * alpha
    local targetZ = camera.previousTarget.z + (camera.target.z - camera.previousTarget.z) * alpha
    local expected = Matrix4.lookAt({ eyeX, eyeY, eyeZ }, { targetX, targetY, targetZ }, { 0, 1, 0 })
    local view = camera:view(alpha)
    Assert.equal(view, identity, "view reuses one live array across calls")
    for index = 1, 16 do
      Assert.near(view[index], expected[index], 1e-9, "view component " .. index .. " at alpha " .. alpha)
    end
  end
end

-- Ordinary fixed updates mutate the camera's own vector storage; they must
-- never replace `eye`, `target`, `previousEye`, `previousTarget`, or
-- `sourceTarget` with a freshly allocated table.
function T.fixed_update_mutates_persistent_vector_storage_without_replacing_it()
  local camera = FieldCamera.new(profile({ targetOffsetTiles = { x = 0, y = 0, z = 0 } }), {
    initialTarget = { x = 0, y = 0, z = 0 },
  })
  local eye = camera.eye
  local target = camera.target
  local previousEye = camera.previousEye
  local previousTarget = camera.previousTarget
  local sourceTarget = camera.sourceTarget
  for tick = 1, 3 do
    camera:updateFixed({ x = tick, y = tick, z = tick * 2 })
    Assert.equal(camera.eye, eye, "eye storage identity is stable")
    Assert.equal(camera.target, target, "target storage identity is stable")
    Assert.equal(camera.previousEye, previousEye, "previousEye storage identity is stable")
    Assert.equal(camera.previousTarget, previousTarget, "previousTarget storage identity is stable")
    Assert.equal(camera.sourceTarget, sourceTarget, "sourceTarget storage identity is stable")
  end
end

-- The transition player's own render-position table must be copied into
-- persistent camera storage, not retained, and that storage must not be
-- replaced by the copy.
function T.transition_adjustment_copies_scalars_without_retaining_or_replacing_storage()
  local camera = FieldCamera.new(profile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  local sourceTarget = camera.sourceTarget
  local renderPosition = { x = 4, y = 5, z = 6 }
  camera:setTransitionPlayer({
    renderPosition = function()
      return renderPosition
    end,
  })
  camera:adjustTransition(3, "horizontal_stairs")
  Assert.equal(
    camera.sourceTarget,
    sourceTarget,
    "sourceTarget storage identity is stable across transition adjustment"
  )
  Assert.isFalse(camera.sourceTarget == renderPosition, "camera does not retain the player's own table")
  Assert.equal(camera.sourceTarget.x, 4)
  Assert.equal(camera.sourceTarget.y, 5)
  Assert.equal(camera.sourceTarget.z, 6)
end

-- Once the in-place `Matrix4.*Into` helpers exist, the camera's view output
-- must equal what they compute directly from the camera's own eye/target/up,
-- across perspective and orthographic profiles, after ordinary movement,
-- rebase, and collapsed interpolation.
function T.view_matches_in_place_lookAt_math_for_both_profile_kinds()
  local perspectiveCamera = FieldCamera.new(profile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  local orthographicCamera = FieldCamera.new(
    profile({ projectionType = "orthographic", distanceTiles = 20, halfFovRadians = math.rad(30) }),
    { initialTarget = { x = 0, y = 0, z = 0 } }
  )
  for _, camera in ipairs({ perspectiveCamera, orthographicCamera }) do
    camera:updateFixed({ x = 1, y = 2, z = 3 })
    camera:rebase(0.5, -0.25, 1)
    camera:collapseRenderInterpolation()
    local buffer = Matrix4.newBuffer()
    Matrix4.lookAtInto(
      buffer,
      camera.eye.x,
      camera.eye.y,
      camera.eye.z,
      camera.target.x,
      camera.target.y,
      camera.target.z,
      camera.up.x,
      camera.up.y,
      camera.up.z
    )
    local expected = camera:view(1)
    local actual = Matrix4.toArrayBuffer(buffer)
    for index = 1, 16 do
      Assert.near(actual[index], expected[index], 1e-9, "view component " .. index)
    end
  end
end

-- Once the in-place projection helpers exist, they must match the camera's
-- own projection math for both perspective and orthographic profiles at the
-- default (unzoomed) scale.
function T.projection_matches_in_place_projection_math_for_both_profile_kinds()
  local perspectiveCamera = FieldCamera.new(profile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  local perspectiveBuffer = Matrix4.newBuffer()
  Matrix4.perspectiveInto(
    perspectiveBuffer,
    perspectiveCamera.profile.fullVerticalFovRadians,
    perspectiveCamera.projectionAspect,
    perspectiveCamera.near,
    perspectiveCamera.far
  )
  local expectedPerspective = perspectiveCamera:projection()
  local actualPerspective = Matrix4.toArrayBuffer(perspectiveBuffer)
  for index = 1, 16 do
    Assert.near(actualPerspective[index], expectedPerspective[index], 1e-9, "perspective component " .. index)
  end

  local orthographicCamera = FieldCamera.new(
    profile({ projectionType = "orthographic", distanceTiles = 20, halfFovRadians = math.rad(30) }),
    { initialTarget = { x = 0, y = 0, z = 0 } }
  )
  local halfY = math.tan(math.rad(30)) * 20
  local halfX = halfY * orthographicCamera.projectionAspect
  local orthographicBuffer = Matrix4.newBuffer()
  Matrix4.orthographicInto(
    orthographicBuffer,
    -halfX,
    halfX,
    -halfY,
    halfY,
    orthographicCamera.near,
    orthographicCamera.far
  )
  local expectedOrthographic = orthographicCamera:projection()
  local actualOrthographic = Matrix4.toArrayBuffer(orthographicBuffer)
  for index = 1, 16 do
    Assert.near(actualOrthographic[index], expectedOrthographic[index], 1e-9, "orthographic component " .. index)
  end
end

function T.canonical_projection_ignores_runtime_aspect_and_zoom()
  local camera = FieldCamera.new(profile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  local canonical = camera:canonicalProjection()
  camera:setProjectionAspect(32 / 9)
  camera:setZoom(0.5)
  Assert.deepEqual(camera:canonicalProjection(), canonical)
end

function T.canonical_billboard_projection_keeps_the_native_aspect_and_depth_pull()
  local prof = profile()
  local camera = FieldCamera.new(prof, { initialTarget = { x = 0, y = 0, z = 0 } })
  camera:setProjectionAspect(16 / 9)
  camera:setZoom(0.5)

  local normal = camera:canonicalProjection()
  local billboard = camera:canonicalBillboardProjection()
  local angleX = angleIndexToRadians(prof.angleXRaw)
  local expectedDelta = normal[11] * FieldCamera.FIELD_BILLBOARD_DEPTH_OFFSET_TILES * math.cos(angleX)
  Assert.near(billboard[15], normal[15] + expectedDelta, 1e-9)
  for i = 1, 16 do
    if i ~= 15 then
      Assert.near(billboard[i], normal[i], 1e-9, "element " .. i .. " is unchanged")
    end
  end
end

-- The billboard projection is the world projection with the Z-row translation
-- pulled toward the camera (see FieldCamera:billboardProjection).
function T.billboard_projection_bumps_only_the_z_translation()
  local prof = profile()
  local camera = FieldCamera.new(prof, { initialTarget = { x = 0, y = 0, z = 0 } })
  local normal = camera:projection()
  local billboard = camera:billboardProjection()
  local angleX = angleIndexToRadians(prof.angleXRaw)
  local expectedDelta = normal[11] * FieldCamera.FIELD_BILLBOARD_DEPTH_OFFSET_TILES * math.cos(angleX)
  Assert.near(billboard[15], normal[15] + expectedDelta, 1e-9, "the Z-row translation gains the depth pull")
  for i = 1, 16 do
    if i ~= 15 then
      Assert.near(billboard[i], normal[i], 1e-9, "element " .. i .. " is unchanged")
    end
  end
  Assert.deepEqual(camera:projection(), normal, "the camera's own projection is untouched")
end

function T.billboard_projection_pulls_toward_the_camera_for_field_pitches()
  local camera = FieldCamera.new(newBarkProfile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  local normal = camera:projection()
  local billboard = camera:billboardProjection()
  Assert.isTrue(billboard[15] < normal[15], "the negative z-scale times a positive offset pulls the depth row down")
end

function T.billboard_projection_applies_to_orthographic_profiles_too()
  local prof = profile({
    projectionType = "orthographic",
    distanceTiles = 20,
    halfFovRadians = math.rad(30),
  })
  local camera = FieldCamera.new(prof, { initialTarget = { x = 0, y = 0, z = 0 }, canonicalAspect = 4 / 3 })
  local normal = camera:projection()
  local billboard = camera:billboardProjection()
  local angleX = angleIndexToRadians(prof.angleXRaw)
  Assert.near(
    billboard[15],
    normal[15] + normal[11] * FieldCamera.FIELD_BILLBOARD_DEPTH_OFFSET_TILES * math.cos(angleX),
    1e-9
  )
  Assert.near(billboard[12], normal[12], 1e-9, "the orthographic w row is untouched")
end

function T.history_can_be_disabled()
  local camera = FieldCamera.new(profile(), {
    initialTarget = { x = 0, y = 0, z = 0 },
    historyEnabled = false,
  })
  for tick = 1, 8 do
    camera:updateFixed({ x = 0, y = tick, z = 0 })
  end
  camera:updateFixed({ x = 0, y = 20, z = 0 })
  Assert.equal(camera.target.y, 22)
end

function T.view_interpolates_between_the_previous_and_current_states()
  local camera = FieldCamera.new(profile({ targetOffsetTiles = { x = 0, y = 0, z = 0 } }), {
    initialTarget = { x = 0, y = 0, z = 0 },
  })
  -- Before any fixed update, previous and current are the initial state, so
  -- every alpha renders the same view.
  local before = camera:view()
  Assert.deepEqual(camera:view(0), before, "alpha zero shows the previous state")
  Assert.deepEqual(camera:view(0.5), before, "no movement means nothing to interpolate")

  camera:updateFixed({ x = 0, y = 0, z = 10 })
  local after = Matrix4.lookAt(
    { camera.eye.x, camera.eye.y, camera.eye.z },
    { camera.target.x, camera.target.y, camera.target.z },
    { 0, 1, 0 }
  )
  Assert.deepEqual(camera:view(1), after, "alpha one shows the current state")
  Assert.deepEqual(camera:view(0), before, "alpha zero still shows the previous state")
  Assert.deepEqual(camera:view(), camera:view(1), "nil alpha defaults to the current state")

  local half = camera:view(0.5)
  local expected = Matrix4.lookAt({
    (camera.previousEye.x + camera.eye.x) / 2,
    (camera.previousEye.y + camera.eye.y) / 2,
    (camera.previousEye.z + camera.eye.z) / 2,
  }, {
    (camera.previousTarget.x + camera.target.x) / 2,
    (camera.previousTarget.y + camera.target.y) / 2,
    (camera.previousTarget.z + camera.target.z) / 2,
  }, { 0, 1, 0 })
  Assert.deepEqual(half, expected, "half alpha looks from the midpoint state")
  Assert.deepEqual(camera:view(-0.5), camera:view(0), "alpha clamps at zero")
  Assert.deepEqual(camera:view(1.5), camera:view(1), "alpha clamps at one")
end

function T.screen_shake_rumbles_the_look_target_then_releases_it()
  local camera = FieldCamera.new(profile({ targetOffsetTiles = { x = 0, y = 0, z = 0 } }), {
    initialTarget = { x = 0, y = 0, z = 0 },
  })
  camera:updateFixed({ x = 0, y = 0, z = 10 })
  camera:collapseRenderInterpolation()
  local function plainView()
    return Matrix4.lookAt({ camera.eye.x, camera.eye.y, camera.eye.z }, {
      camera.target.x,
      camera.target.y,
      camera.target.z,
    }, { 0, 1, 0 })
  end
  Assert.deepEqual(camera:view(1), plainView(), "no shake means no offset")
  camera:startShake({ amplitudeX = 16, amplitudeY = 8, intervalTicks = 4, count = 1 })
  -- Retail advances two source ticks per update: the first of two updates
  -- in a repeat peaks, the second returns through zero.
  camera:updateFixed({ x = 0, y = 0, z = 10 })
  local first = Matrix4.lookAt({ camera.eye.x, camera.eye.y, camera.eye.z }, {
    camera.target.x + 1,
    camera.target.y + 0.5,
    camera.target.z,
  }, { 0, 1, 0 })
  Assert.deepEqual(camera:view(1), first, "the first shake update peaks at full amplitude")
  camera:updateFixed({ x = 0, y = 0, z = 10 })
  Assert.deepEqual(camera:view(1), plainView(), "the shake releases the target once its count runs out")
  camera:updateFixed({ x = 0, y = 0, z = 10 })
  Assert.deepEqual(camera:view(1), plainView(), "a finished shake stays released")
end

function T.screen_shake_freezes_its_base_while_the_camera_tracks_on()
  local camera = FieldCamera.new(profile({ targetOffsetTiles = { x = 0, y = 0, z = 0 } }), {
    initialTarget = { x = 0, y = 0, z = 0 },
  })
  camera:updateFixed({ x = 0, y = 0, z = 10 })
  camera:collapseRenderInterpolation()
  -- The source copies the camera and shakes the copy: the oscillation
  -- reference never follows the live camera afterwards.
  camera:startShake({ amplitudeX = 16, amplitudeY = 8, intervalTicks = 4, count = 2 })
  camera:updateFixed({ x = 5, y = 7, z = 10 })
  local shaken = Matrix4.lookAt({ camera.eye.x, camera.eye.y, camera.eye.z }, { 1, 0.5, 10 }, { 0, 1, 0 })
  Assert.deepEqual(camera:view(1), shaken, "the shake holds its captured base while the camera moves on")
  camera:updateFixed({ x = 5, y = 7, z = 10 })
  camera:updateFixed({ x = 5, y = 7, z = 10 })
  camera:updateFixed({ x = 5, y = 7, z = 10 })
  local released = Matrix4.lookAt({ camera.eye.x, camera.eye.y, camera.eye.z }, { 5, 7, 10 }, { 0, 1, 0 })
  Assert.deepEqual(camera:view(1), released, "the shake restores the live camera after its count")
end

function T.new_bark_profile_uses_full_vertical_fov_and_exact_eye_orbit()
  local halfFov = angleIndexToRadians(0x05C1)
  local camera = FieldCamera.new(newBarkProfile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  Assert.isTrue(approx(camera.eye.x, 0))
  Assert.isTrue(approx(camera.eye.y, 31.305264, 1e-5))
  Assert.isTrue(approx(camera.eye.z, 27.521307, 1e-5))
  Assert.isTrue(approx(camera:canonicalProjection()[6], 1 / math.tan(halfFov)))
end

function T.view_reuses_effective_values_and_invalidates_on_real_change()
  local Matrix4 = require("libs.math.src.Matrix4")
  local camera = FieldCamera.new(profile({ targetOffsetTiles = { x = 0, y = 0, z = 0 } }), {
    initialTarget = { x = 0, y = 0, z = 0 },
  })
  local calls = 0
  local original = Matrix4.lookAtInto
  Matrix4.lookAtInto = function(...)
    calls = calls + 1
    return original(...)
  end
  local ok, err = pcall(function()
    camera:updateFixed({ x = 0, y = 0, z = 10 })
    camera:collapseRenderInterpolation()
    calls = 0
    local first = camera:view(1)
    Assert.equal(calls, 1, "the first view computes its matrix")
    local second = camera:view(1)
    Assert.equal(second, first, "equal effective inputs reuse the live view array")
    Assert.equal(calls, 1, "equal effective inputs skip matrix recomputation")
    local otherAlpha = camera:view(0.5)
    Assert.equal(otherAlpha, first, "a settled camera reuses its view at every alpha")
    Assert.equal(calls, 1, "interpolation over identical endpoints skips recomputation")
    camera:updateFixed({ x = 0, y = 0, z = 10 })
    Assert.equal(calls, 1, "a fixed update alone recomputes nothing")
    camera:view(1)
    Assert.equal(calls, 1, "identical endpoints reuse the cached view")
    camera:updateFixed({ x = 0, y = 0, z = 20 })
    camera:view(1)
    Assert.equal(calls, 2, "moved endpoints invalidate the cached view")
    camera:view(1)
    Assert.equal(calls, 2, "the moved view is then reused")
    camera:startShake({ amplitudeX = 16, amplitudeY = 8, intervalTicks = 4, count = 1 })
    camera:updateFixed({ x = 0, y = 0, z = 10 })
    camera:view(1)
    Assert.equal(calls, 3, "an active shake invalidates the cached view")
    camera:startHeadbuttStrike({ x = 0.5, y = 0, z = 0 })
    camera:advanceHeadbuttStrike()
    camera:view(1)
    Assert.equal(calls, 4, "an active strike invalidates the cached view")
    camera:endHeadbuttStrike()
    camera:rebase(1, 0, 0)
    camera:view(1)
    Assert.equal(calls, 5, "a rebase invalidates the cached view")
    local fresh = FieldCamera.new(profile({ targetOffsetTiles = { x = 0, y = 0, z = 0 } }), {
      initialTarget = { x = 0, y = 0, z = 0 },
    })
    fresh:updateFixed({ x = 0, y = 0, z = 10 })
    fresh:collapseRenderInterpolation()
    fresh:view(1)
    local settledCalls = calls
    local beforeZero = {}
    for index, value in ipairs(fresh:view(1)) do
      beforeZero[index] = value
    end
    Assert.equal(calls, settledCalls, "a settled fresh camera reuses its view")
    fresh:setDistanceTiles(0)
    local zeroView = fresh:view(1)
    Assert.deepEqual({ zeroView[1], zeroView[2] }, { beforeZero[1], beforeZero[2] }, "degenerate keeps last valid")
    Assert.equal(calls, settledCalls, "a degenerate frame performs no matrix computation")
  end)
  Matrix4.lookAtInto = original
  if not ok then
    error(err, 0)
  end
end

function T.repeated_custom_offsets_reuse_one_array_until_projection_changes()
  local camera = FieldCamera.new(profile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  local first = camera:billboardProjection(0.0625)
  local snapshot = {}
  for index = 1, 16 do
    snapshot[index] = first[index]
  end
  local second = camera:billboardProjection(0.0625)
  Assert.equal(second, first, "a repeated custom offset reuses its own array")
  for index = 1, 16 do
    Assert.equal(second[index], snapshot[index])
  end
  local fallback = camera:billboardProjection()
  Assert.isFalse(fallback == first, "the default projection never aliases the custom array")
  camera:setZoom(0.75)
  local afterZoom = camera:billboardProjection(0.0625)
  Assert.equal(afterZoom, first, "zoom refreshes the custom array in place")
  Assert.isFalse(afterZoom[1] == snapshot[1], "zoom invalidation recomputes the custom offset")
end

function T.transition_adjustment_reanchors_real_camera_pairs()
  local camera = FieldCamera.new(profile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  camera:setTransitionPlayer({
    renderPosition = function()
      return { x = 4, y = 5, z = 6 }
    end,
  })
  camera:adjustTransition(3, "horizontal_stairs")
  Assert.equal(camera.target.x, 5)
  Assert.equal(camera.target.y, 7)
  Assert.equal(camera.target.z, 9)
  Assert.deepEqual(camera.previousTarget, camera.target)
  Assert.deepEqual(camera.previousEye, camera.eye)
end

-- An in-map placement is a discontinuity: the delayed Y line must not replay
-- the walk that arrived at the warp while the fresh anchor settles, and the
-- placement owner can freeze the line around its snap like the source
-- Camera_SetHistoryEnabled pair.
function T.transition_adjustment_clears_the_delayed_y_line()
  local camera = FieldCamera.new(profile({ targetOffsetTiles = { x = 0, y = 0, z = 0 } }), {
    initialTarget = { x = 0, y = 0, z = 0 },
  })
  for tick = 1, 10 do
    camera:updateFixed({ x = 0, y = tick, z = 0 })
  end
  Assert.isTrue(camera.history.writes > 7, "the arrival walk primes the delay line")
  camera:setTransitionPlayer({
    renderPosition = function()
      return { x = 4, y = 5, z = 6 }
    end,
  })
  camera:adjustTransition(3, "horizontal_stairs")
  Assert.equal(camera.history.writes, 0, "the placement clears stale Y deltas")
  camera:updateFixed({ x = 4, y = 5, z = 6 })
  Assert.equal(camera.target.y, 5, "a settled anchor stays settled")
  camera:setHistoryEnabled(false)
  camera:updateFixed({ x = 4, y = 9, z = 6 })
  Assert.equal(camera.target.y, 9, "a disabled line tracks Y directly")
  camera:setHistoryEnabled(true)
  camera:resetHistory()
  camera:updateFixed({ x = 4, y = 9, z = 6 })
  Assert.equal(camera.target.y, 9, "a reset line restarts live before delaying again")
end

function T.elms_lab_profile_has_exact_canonical_orthographic_extents()
  local halfFov = angleIndexToRadians(0x0281)
  local camera = FieldCamera.new(
    profile({
      projectionType = "orthographic",
      distanceTiles = 0x0061B89B / 65536,
      angleXRaw = 0xDC82 - 0x10000,
      halfFovRadians = halfFov,
      fullVerticalFovRadians = halfFov * 2,
      nearTiles = 0x00096000 / 65536,
      farTiles = 0x006C7000 / 65536,
      targetOffsetTiles = { x = 0, y = 0, z = 0 },
    }),
    { initialTarget = { x = 0, y = 0, z = 0 } }
  )
  local projection = camera:canonicalProjection()
  Assert.isTrue(approx(1 / projection[6], 6.013033, 1e-5), "half-height")
  Assert.isTrue(approx(1 / projection[1], 8.017378, 1e-5), "half-width")
  Assert.isTrue(approx(camera.eye.y, 74.760933, 1e-5))
  Assert.isTrue(approx(camera.eye.z, 62.930273, 1e-5))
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
---@return integer
local function readRaw(camera)
  requireRawPort(camera)
  local raw = camera:rawPerspective()
  Assert.equal(raw % 1, 0, "the live angle stays in whole raw units")
  return raw
end

---@param camera table
---@param delta number
local function stepRaw(camera, delta)
  requireRawPort(camera)
  camera:adjustRawPerspective(delta)
end

-- The outdoor white fade observes and steps the live perspective angle in
-- whole Nintendo raw units. Every step moves the world and billboard
-- projections together, and the inverse step restores both exactly while
-- reusing the same live arrays.
function T.live_raw_perspective_angle_drives_world_and_billboard_projections()
  local settings = profile()
  local camera = FieldCamera.new(settings, { initialTarget = { x = 0, y = 0, z = 0 } })
  requireRawPort(camera)
  local rawUnit = 2 * math.pi / 65536
  local start = readRaw(camera)
  Assert.isTrue(
    math.abs(start * rawUnit - settings.halfFovRadians) <= rawUnit,
    "the live angle starts from the profile half angle"
  )
  local projectionArray = camera:projection()
  local billboardArray = camera:billboardProjection()
  local beforeProjection = copyMatrix(projectionArray)
  local beforeBillboard = copyMatrix(billboardArray)
  local verticalBefore = beforeProjection[6]

  stepRaw(camera, -12)
  Assert.equal(readRaw(camera), start - 12, "an exit step subtracts twelve raw units")
  Assert.equal(camera:projection(), projectionArray, "angle steps refresh the projection array in place")
  Assert.equal(camera:billboardProjection(), billboardArray, "angle steps refresh the billboard array in place")
  Assert.isFalse(
    sameProjection(copyMatrix(camera:projection()), beforeProjection),
    "an exit step moves the world projection"
  )
  Assert.isFalse(
    sameProjection(copyMatrix(camera:billboardProjection()), beforeBillboard),
    "an exit step moves the billboard projection"
  )
  Assert.isTrue(camera:projection()[6] > verticalBefore, "a smaller half angle narrows the view")

  stepRaw(camera, 12)
  Assert.equal(readRaw(camera), start, "the inverse step restores the live angle exactly")
  Assert.isTrue(
    sameProjection(copyMatrix(camera:projection()), beforeProjection),
    "the restored angle restores the world projection"
  )
  Assert.isTrue(
    sameProjection(copyMatrix(camera:billboardProjection()), beforeBillboard),
    "the restored angle restores the billboard projection"
  )
end

function T.transition_camera_pose_changes_live_eye_and_projection_and_restores_exactly()
  local camera = FieldCamera.new(newBarkProfile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  local initialEye = { x = camera.eye.x, y = camera.eye.y, z = camera.eye.z }
  local initialProjection = copyMatrix(camera:projection())
  local initialRawPerspective = camera:rawPerspective()
  local state = camera:captureTransitionState()

  camera:setTransitionPose({
    distanceFx32 = 0x0029AEC1,
    angleXRaw = 54786 - 65536,
    angleYRaw = 0,
    perspectiveRaw = 1600,
  })
  local movedProjection = copyMatrix(camera:projection())
  Assert.isTrue(camera.eye.y ~= initialEye.y or camera.eye.z ~= initialEye.z, "source pose moves the live eye")
  Assert.isTrue(not sameProjection(initialProjection, movedProjection), "source perspective changes projection")
  Assert.equal(camera:rawPerspective(), 1600, "source pose writes the raw perspective")

  camera:restoreTransitionState(state)
  Assert.deepEqual({ camera.eye.x, camera.eye.y, camera.eye.z }, { initialEye.x, initialEye.y, initialEye.z })
  Assert.deepEqual(camera:projection(), initialProjection, "restoration returns exact projection values")
  Assert.equal(camera:rawPerspective(), initialRawPerspective)
end

-- Fractional and non-finite deltas are programming faults: they raise before
-- moving anything, so the live angle and both projections stay put.
function T.raw_perspective_steps_reject_fractional_and_nonfinite_deltas()
  local camera = FieldCamera.new(profile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  requireRawPort(camera)
  local start = readRaw(camera)
  local beforeProjection = copyMatrix(camera:projection())
  local beforeBillboard = copyMatrix(camera:billboardProjection())
  for _, delta in ipairs({ 0.5, -12.5, 0 / 0, math.huge, -math.huge, "12" }) do
    local ok = pcall(stepRaw, camera, delta)
    Assert.isFalse(ok, "delta " .. tostring(delta) .. " must raise instead of stepping")
    Assert.equal(readRaw(camera), start, "a rejected delta keeps the live angle")
  end
  Assert.isTrue(
    sameProjection(copyMatrix(camera:projection()), beforeProjection),
    "rejected deltas keep the world projection"
  )
  Assert.isTrue(
    sameProjection(copyMatrix(camera:billboardProjection()), beforeBillboard),
    "rejected deltas keep the billboard projection"
  )
end

-- Collapsing render interpolation is history-quiet and idempotent: a freeze
-- edge settles the previous/current pair without recording a new history
-- entry, every alpha then samples the same view, and repeating the collapse
-- changes nothing further.
function T.collapse_leaves_history_and_view_untouched()
  local camera = FieldCamera.new(profile({ targetOffsetTiles = { x = 0, y = 0, z = 0 } }), {
    initialTarget = { x = 0, y = 0, z = 0 },
  })
  for tick = 1, 10 do
    camera:updateFixed({ x = tick, y = tick, z = tick * 2 })
  end
  local writes = camera.history.writes
  Assert.isTrue(writes > 0, "priming movement records history")
  local function snapshot(view)
    local copy = {}
    for i = 1, #view do
      copy[i] = view[i]
    end
    return copy
  end
  camera:collapseRenderInterpolation()
  Assert.equal(camera.history.writes, writes, "settling pushes no history entry")
  local settled = snapshot(camera:view(1))
  Assert.deepEqual(snapshot(camera:view(0)), settled, "alpha zero matches after settling")
  Assert.deepEqual(snapshot(camera:view(0.5)), settled, "half alpha matches after settling")
  camera:collapseRenderInterpolation()
  Assert.equal(camera.history.writes, writes, "repeating the collapse stays quiet")
  Assert.deepEqual(snapshot(camera:view(0.25)), settled, "the settled view survives a repeat")
  Assert.deepEqual(snapshot(camera:view(0.75)), settled, "every alpha keeps the settled view")
end

-- The source camera translation wrapper (src/camera_translation.c) moves the
-- look-at target and the eye together along a whole-path displacement and
-- reports completion only after the last frame landed.
function T.a_translation_path_moves_the_whole_camera_and_lands_exactly()
  local camera = FieldCamera.new(profile({ targetOffsetTiles = { x = 0, y = 0, z = 0 } }), {
    initialTarget = { x = 0, y = 0, z = 0 },
  })
  camera:updateFixed({ x = 0, y = 0, z = 10 })
  local startTargetX, startEyeX = camera.target.x, camera.eye.x
  local startDistance = {
    x = camera.eye.x - camera.target.x,
    y = camera.eye.y - camera.target.y,
    z = camera.eye.z - camera.target.z,
  }
  camera:startTranslation({ x = 50, y = 0, z = 58 }, 24)
  Assert.isFalse(camera:isTranslationFinished(), "the path owns the camera until it lands")
  local steps = 0
  while not camera:isTranslationFinished() do
    camera:updateFixed({ x = 0, y = 0, z = 10 })
    steps = steps + 1
    assert(steps < 100, "the translation path never finished")
  end
  Assert.equal(steps, 24, "the path takes its own source frame count")
  Assert.near(camera.target.x - startTargetX, 50, 1e-9, "the look-at target lands on the whole displacement")
  Assert.near(camera.target.z, 68, 1e-9)
  Assert.near(camera.eye.x - startEyeX, 50, 1e-9, "the eye travels with the target")
  Assert.near(camera.eye.x - camera.target.x, startDistance.x, 1e-9, "the shot keeps its angle")
  Assert.near(camera.eye.y - camera.target.y, startDistance.y, 1e-9)
  Assert.near(camera.eye.z - camera.target.z, startDistance.z, 1e-9)
  camera:updateFixed({ x = 0, y = 0, z = 10 })
  Assert.near(camera.target.x - startTargetX, 50, 1e-9, "a finished path leaves the camera where it landed")
end

-- A second path is refused while one runs, and the source's own abandon leaves
-- the camera at the step it reached.
function T.a_translation_path_is_abandoned_where_it_stands()
  local camera = FieldCamera.new(profile({ targetOffsetTiles = { x = 0, y = 0, z = 0 } }), {
    initialTarget = { x = 0, y = 0, z = 0 },
  })
  camera:updateFixed({ x = 0, y = 0, z = 10 })
  camera:startTranslation({ x = 4, y = 0, z = 0 }, 4)
  camera:updateFixed({ x = 0, y = 0, z = 10 })
  Assert.throws(function()
    camera:startTranslation({ x = 1, y = 0, z = 0 }, 4)
  end, "one camera translation path at a time")
  local reached = camera.target.x
  camera:abandonTranslation()
  Assert.isTrue(camera:isTranslationFinished(), "an abandoned path owns nothing")
  camera:updateFixed({ x = 0, y = 0, z = 10 })
  Assert.near(camera.target.x, reached, 1e-9, "the abandoned path moved nothing further")
  Assert.isTrue(reached > 0, "the abandoned path kept the step it applied")
end

-- Retail battle transitions drive the live distance through zero and below:
-- the cave routes close 1000 world units from a 666-unit field distance and
-- the plain routes close 500 units from small field distances, while the
-- source Camera_SetDistance validates nothing. The camera must accept any
-- finite transition target like the source instead of faulting the launch,
-- and the degenerate zero-distance frame must keep a readable view.
function T.transition_distance_targets_pass_through_zero_without_faulting()
  local camera = FieldCamera.new(newBarkProfile(), { initialTarget = { x = 0, y = 0, z = 0 } })
  camera:view(1)
  camera:setDistanceTiles(10.432)
  Assert.near(camera:distanceTiles(), 10.432, 1e-9, "a positive transition target lands")
  camera:setDistanceTiles(0)
  Assert.equal(camera:distanceTiles(), 0, "the zero crossing itself is a valid transition target")
  local zeroView = camera:view(1)
  Assert.equal(#zeroView, 16, "the zero-distance frame keeps a readable view")
  camera:setDistanceTiles(-20.8203125)
  Assert.near(camera:distanceTiles(), -20.8203125, 1e-9, "a cave close from a field distance lands past zero")
  camera:setTransitionPose({
    distanceFx32 = -100,
    angleXRaw = 0,
    angleYRaw = 0,
    perspectiveRaw = camera:rawPerspective(),
  })
  Assert.near(camera:distanceTiles(), -100 / 65536, 1e-12, "a computed camera pose lands past zero")
end

-- The live projection decomposes against the canonical one: the vertical
-- ratio is exactly the presentation zoom, and the horizontal ratio carries
-- the same zoom times the canonical-to-live aspect quotient, for both
-- projection families. Presentation framing relies on this decomposition,
-- never on a guessed world tile count.
function T.live_projection_decomposes_into_zoom_and_aspect_against_canonical()
  local cases = {
    { projectionType = "perspective" },
    { projectionType = "orthographic", distanceTiles = 20, halfFovRadians = math.rad(30) },
  }
  for _, case in ipairs(cases) do
    local camera = FieldCamera.new(profile(case), { initialTarget = { x = 0, y = 0, z = 0 } })
    local label = case.projectionType
    for _, aspect in ipairs({ 720 / 1600, 1, 1280 / 720 }) do
      for _, zoom in ipairs({ 0.24, 0.8, 1 }) do
        camera:setProjectionAspect(aspect)
        camera:setZoom(zoom)
        local live = camera:projection()
        local canonical = camera:canonicalProjection()
        Assert.near(
          live[6] / canonical[6],
          zoom,
          1e-9,
          label .. ": vertical presentation scale equals the zoom at aspect " .. aspect
        )
        Assert.near(
          live[1] / canonical[1],
          zoom * (4 / 3) / aspect,
          1e-9,
          label .. ": horizontal presentation scale carries the aspect quotient at aspect " .. aspect
        )
      end
    end
  end
end

-- True canonical containment, proved at the camera owner: every canonical
-- NDC corner maps through the capped tall-portrait presentation into the
-- central 4:3 reference rectangle, for both projection families.
function T.canonical_frustum_corners_map_inside_a_tall_reference()
  local cases = {
    { projectionType = "perspective" },
    { projectionType = "orthographic", distanceTiles = 20, halfFovRadians = math.rad(30) },
  }
  for _, case in ipairs(cases) do
    local camera = FieldCamera.new(profile(case), { initialTarget = { x = 0, y = 0, z = 0 } })
    camera:setProjectionAspect(720 / 1600)
    camera:setZoom(0.24)
    local live = camera:projection()
    local canonical = camera:canonicalProjection()
    local scaleX = live[1] / canonical[1]
    local scaleY = live[6] / canonical[6]
    for _, cornerX in ipairs({ -1, 1 }) do
      for _, cornerY in ipairs({ -1, 1 }) do
        local hostX = (cornerX * scaleX * 0.5 + 0.5) * 720
        local hostY = (1 - cornerY * scaleY) * 0.5 * 1600
        Assert.isTrue(
          hostX >= 0 and hostX <= 720,
          case.projectionType .. ": canonical horizontal edge stays inside the reference"
        )
        Assert.isTrue(
          hostY >= 530 and hostY <= 1070,
          case.projectionType .. ": canonical vertical edge stays inside the reference"
        )
      end
    end
  end
end

return { tests = T }
