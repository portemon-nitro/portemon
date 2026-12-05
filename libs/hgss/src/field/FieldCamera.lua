-- FieldCamera is the pure gameplay camera for ROM-derived HGSS profiles. It
-- implements the camera behavior recovered from the retail ROM while routing Y movement through the original history ring.
-- Each fixed update keeps the previous eye/target so `view(alpha)` can
-- interpolate between simulation states, matching the player's interpolated
-- render position at lower simulation rates.
--
-- Matrix storage is constructor-owned: fixed updates and host-frame view and
-- projection preparation overwrite stable buffers and upload arrays instead of
-- allocating fresh vectors or matrices. Returned matrix arrays are live views;
-- callers must treat them as read-only until the next view calculation or
-- projection invalidation.

local CameraHistory = require("libs.hgss.src.field.CameraHistory")
local Matrix4 = require("libs.math.src.Matrix4")

-- HGSS renders billboards and field effects through a depth-biased copy of the
-- projection: the retail ROM copies the
-- active projection after drawing maps and props, bumps `_32` (the Z-row
-- translation) by `_22` (the Z-row scale) times `fieldSystem->unk11C = 8`
-- model units times cos(-camera.angle.x), draws FieldEffectManager_Render and
-- BillboardLists_Draw through it, then restores the original projection. The
-- pull lives entirely in the depth row, so billboards keep their screen
-- position and size but win depth ties against same-depth map geometry. With
-- 16 model units per tile, the 8 model units become 0.5 tiles.
local FIELD_BILLBOARD_DEPTH_OFFSET_TILES = 0.5

---@class FieldCamera
---@field cameraSourceY number
---@field cameraAppliedY number
---@field zoom number
---@field projectionType "perspective"|"orthographic"
---@field profile table<string, unknown>
---@field distance number
---@field near number
---@field far number
---@field sourceTarget { x: number, y: number, z: number }
---@field target { x: number, y: number, z: number }
---@field previousTarget { x: number, y: number, z: number }
---@field eye { x: number, y: number, z: number }
---@field previousEye { x: number, y: number, z: number }
---@field up { x: number, y: number, z: number }
---@field history table<string, unknown>
---@field historyEnabled boolean
---@field translation FieldCamera.Translation? the live source camera translation path
---@field canonicalAspect number
---@field projectionAspect number
---@field _rawPerspective integer -- live perspective half angle in Nintendo raw units (65536 per turn)
---@field _rawPerspectiveBase integer -- raw angle matching the profile half angle exactly
---@field _transitionDistanceTiles number
---@field _transitionAngleXRaw integer
---@field _transitionAngleYRaw integer
---@field _billboardDepthOffset number
---@field _projectionDirty boolean
---@field _projectionCache number[]
---@field _billboardProjectionCache number[]
---@field _headbuttStrike { offset: { x: number, y: number, z: number }, timer: integer, pulses: integer, shifted: boolean }?
---@field _viewBuffer Matrix4.Buffer
---@field _projectionBuffer Matrix4.Buffer
---@field _billboardProjectionBuffer Matrix4.Buffer
---@field _offsetBillboardProjectionBuffer Matrix4.Buffer
---@field _offsetBillboardProjectionArray number[]
---@field _viewArray number[]
---@field _projectionArray number[]
---@field _billboardProjectionArray number[]
local FieldCamera = {}
FieldCamera.__index = FieldCamera

---@class FieldCamera.TransitionState
---@field distanceTiles number
---@field angleXRaw integer
---@field angleYRaw integer
---@field rawPerspective integer
---@field eye {x: number, y: number, z: number}
---@field previousEye {x: number, y: number, z: number}
---@field target {x: number, y: number, z: number}
---@field previousTarget {x: number, y: number, z: number}

local TAU = 2 * math.pi

local function assertVectorComponents(vector, what)
  assert(type(vector) == "table", what .. " must be a table")
  assert(
    type(vector.x) == "number" and type(vector.y) == "number" and type(vector.z) == "number",
    what .. " must contain numeric x, y, and z"
  )
end

local function copyComponents(dst, src)
  dst.x, dst.y, dst.z = src.x, src.y, src.z
end

local function addDelta(vector, deltaX, deltaY, deltaZ)
  vector.x = vector.x + deltaX
  vector.y = vector.y + deltaY
  vector.z = vector.z + deltaZ
end

local function angleIndexToRadians(raw)
  return raw * TAU / 65536
end

local function halfFovToRaw(halfFovRadians)
  return math.floor(halfFovRadians * 65536 / TAU + 0.5)
end

-- The live perspective half angle tracks the profile value exactly until a
-- whole-raw-unit step moves it: the base float is kept alongside the integer
-- so an untouched camera derives its projection from the exact profile
-- value, while any stepped angle derives deterministically from the same
-- base plus its integer offset. Restoring the offset restores the exact
-- projection bits.
local function liveHalfFovRadians(camera)
  return camera.profile.halfFovRadians + (camera._rawPerspective - camera._rawPerspectiveBase) * (TAU / 65536)
end

local function writeEyeFromTarget(target, profile, out, distance, angleXRaw, angleYRaw)
  local cameraDistance = distance or profile.distanceTiles
  local angleX = angleIndexToRadians(angleXRaw or profile.angleXRaw)
  local yaw = angleIndexToRadians(angleYRaw or profile.angleYRaw)
  local horizontalDistance = cameraDistance * math.cos(angleX)
  out.x = target.x + math.sin(yaw) * horizontalDistance
  out.y = target.y + math.sin(-angleX) * cameraDistance
  out.z = target.z + math.cos(yaw) * horizontalDistance
end

local function freshUploadArray()
  return { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
end

local function validateProfile(profile)
  assert(type(profile) == "table", "camera profile is required")
  assert(
    profile.projectionType == "perspective" or profile.projectionType == "orthographic",
    "unsupported camera projection type"
  )
  assert(type(profile.distanceTiles) == "number" and profile.distanceTiles > 0, "camera distance must be positive")
  assert(type(profile.angleXRaw) == "number" and type(profile.angleYRaw) == "number", "camera angles are required")
  assert(type(profile.halfFovRadians) == "number" and profile.halfFovRadians > 0, "camera half FOV is required")
  assert(
    type(profile.fullVerticalFovRadians) == "number" and profile.fullVerticalFovRadians > 0,
    "camera full vertical FOV is required"
  )
  assert(
    type(profile.nearTiles) == "number"
      and type(profile.farTiles) == "number"
      and profile.nearTiles > 0
      and profile.farTiles > profile.nearTiles,
    "invalid camera clipping planes"
  )
  assertVectorComponents(profile.targetOffsetTiles, "camera target offset")
end

function FieldCamera.new(profile, options)
  validateProfile(profile)
  options = options or {}
  local canonicalAspect = options.canonicalAspect or (4 / 3)
  assert(canonicalAspect > 0, "canonical aspect must be positive")
  local initial = options.initialTarget or { x = 0, y = 0, z = 0 }
  assertVectorComponents(initial, "camera initial target")
  local sourceTarget = { x = initial.x, y = initial.y, z = initial.z }
  local offset = profile.targetOffsetTiles
  local target = {
    x = sourceTarget.x + offset.x,
    y = sourceTarget.y + offset.y,
    z = sourceTarget.z + offset.z,
  }
  local eye = { x = 0, y = 0, z = 0 }
  writeEyeFromTarget(target, profile, eye)
  local viewBuffer = Matrix4.newBuffer()
  local projectionBuffer = Matrix4.newBuffer()
  local billboardProjectionBuffer = Matrix4.newBuffer()
  local offsetBillboardProjectionBuffer = Matrix4.newBuffer()
  local viewArray = freshUploadArray()
  local projectionArray = freshUploadArray()
  local billboardProjectionArray = freshUploadArray()
  local offsetBillboardProjectionArray = freshUploadArray()
  return setmetatable({
    profile = profile,
    projectionType = profile.projectionType,
    distance = profile.distanceTiles,
    near = profile.nearTiles,
    far = profile.farTiles,
    sourceTarget = sourceTarget,
    cameraSourceY = sourceTarget.y,
    cameraAppliedY = sourceTarget.y,
    target = target,
    previousTarget = { x = target.x, y = target.y, z = target.z },
    eye = eye,
    previousEye = { x = eye.x, y = eye.y, z = eye.z },
    up = { x = 0, y = 1, z = 0 },
    history = CameraHistory.new(7, 6),
    historyEnabled = options.historyEnabled ~= false,
    translation = nil,
    canonicalAspect = canonicalAspect,
    projectionAspect = canonicalAspect,
    zoom = 1,
    _rawPerspective = halfFovToRaw(profile.halfFovRadians),
    _rawPerspectiveBase = halfFovToRaw(profile.halfFovRadians),
    _transitionDistanceTiles = profile.distanceTiles,
    _transitionAngleXRaw = profile.angleXRaw,
    _transitionAngleYRaw = profile.angleYRaw,
    _billboardDepthOffset = FIELD_BILLBOARD_DEPTH_OFFSET_TILES * math.cos(angleIndexToRadians(profile.angleXRaw)),
    _projectionDirty = true,
    _projectionCache = projectionArray,
    _billboardProjectionCache = billboardProjectionArray,
    _viewBuffer = viewBuffer,
    _projectionBuffer = projectionBuffer,
    _billboardProjectionBuffer = billboardProjectionBuffer,
    _offsetBillboardProjectionBuffer = offsetBillboardProjectionBuffer,
    _offsetBillboardProjectionArray = offsetBillboardProjectionArray,
    _viewArray = viewArray,
    _projectionArray = projectionArray,
    _billboardProjectionArray = billboardProjectionArray,
    _hasValidView = false,
    _lastViewEyeX = 0,
    _lastViewEyeY = 0,
    _lastViewEyeZ = 0,
    _lastViewTargetX = 0,
    _lastViewTargetY = 0,
    _lastViewTargetZ = 0,
    _lastViewUpX = 0,
    _lastViewUpY = 1,
    _lastViewUpZ = 0,
    _offsetCacheOffset = nil,
    _offsetCacheValid = false,
  }, FieldCamera)
end

---@return FieldCamera.TransitionState snapshot used to restore one source transition's camera changes
function FieldCamera:captureTransitionState()
  return {
    distanceTiles = self._transitionDistanceTiles,
    angleXRaw = self._transitionAngleXRaw,
    angleYRaw = self._transitionAngleYRaw,
    rawPerspective = self._rawPerspective,
    eye = { x = self.eye.x, y = self.eye.y, z = self.eye.z },
    previousEye = { x = self.previousEye.x, y = self.previousEye.y, z = self.previousEye.z },
    target = { x = self.target.x, y = self.target.y, z = self.target.z },
    previousTarget = { x = self.previousTarget.x, y = self.previousTarget.y, z = self.previousTarget.z },
  }
end

---@param pose {distanceFx32: integer, angleXRaw: integer, angleYRaw: integer, perspectiveRaw: integer}
function FieldCamera:setTransitionPose(pose)
  assert(type(pose) == "table", "source transition camera pose is required")
  -- The source Camera_SetDistance validates nothing: battle transitions
  -- legitimately drive the distance through zero and below (the cave
  -- routes close 1000 world units from a 666-unit field distance), so any
  -- finite integer fx32 target is accepted here exactly like the source.
  assert(
    type(pose.distanceFx32) == "number"
      and pose.distanceFx32 == pose.distanceFx32
      and pose.distanceFx32 ~= math.huge
      and pose.distanceFx32 ~= -math.huge
      and pose.distanceFx32 % 1 == 0,
    "source camera distance is integer fx32"
  )
  assert(type(pose.angleXRaw) == "number" and pose.angleXRaw % 1 == 0, "source camera pitch is an integer")
  assert(type(pose.angleYRaw) == "number" and pose.angleYRaw % 1 == 0, "source camera yaw is an integer")
  assert(type(pose.perspectiveRaw) == "number" and pose.perspectiveRaw % 1 == 0, "source perspective is an integer")
  self._transitionDistanceTiles = pose.distanceFx32 / 65536
  self._transitionAngleXRaw = pose.angleXRaw
  self._transitionAngleYRaw = pose.angleYRaw
  self.distance = self._transitionDistanceTiles
  self._rawPerspective = pose.perspectiveRaw
  self._billboardDepthOffset = FIELD_BILLBOARD_DEPTH_OFFSET_TILES
    * math.cos(angleIndexToRadians(self._transitionAngleXRaw))
  self._projectionDirty = true
  writeEyeFromTarget(
    self.target,
    self.profile,
    self.eye,
    self._transitionDistanceTiles,
    self._transitionAngleXRaw,
    self._transitionAngleYRaw
  )
  copyComponents(self.previousEye, self.eye)
end

-- The live eye distance in tiles (the source Camera_GetDistance value).
---@return number
function FieldCamera:distanceTiles()
  return self._transitionDistanceTiles
end

-- Moves the eye along the camera ray to a new distance from the target (the
-- source Camera_SetDistance, which validates nothing); angles and
-- perspective are untouched, and the previous eye stays so the render
-- interpolates across the change. Retail battle transitions drive this
-- through zero and below, so any finite target is accepted.
---@param distanceTiles number
function FieldCamera:setDistanceTiles(distanceTiles)
  assert(
    type(distanceTiles) == "number"
      and distanceTiles == distanceTiles
      and distanceTiles ~= math.huge
      and distanceTiles ~= -math.huge,
    "camera distance must be finite"
  )
  self._transitionDistanceTiles = distanceTiles
  self.distance = distanceTiles
  self._projectionDirty = true
  writeEyeFromTarget(
    self.target,
    self.profile,
    self.eye,
    distanceTiles,
    self._transitionAngleXRaw,
    self._transitionAngleYRaw
  )
end

---@param state FieldCamera.TransitionState state returned by captureTransitionState
function FieldCamera:restoreTransitionState(state)
  assert(type(state) == "table", "captured source camera state is required")
  self._transitionDistanceTiles = state.distanceTiles
  self._transitionAngleXRaw = state.angleXRaw
  self._transitionAngleYRaw = state.angleYRaw
  self.distance = state.distanceTiles
  self._rawPerspective = state.rawPerspective
  self._billboardDepthOffset = FIELD_BILLBOARD_DEPTH_OFFSET_TILES
    * math.cos(angleIndexToRadians(self._transitionAngleXRaw))
  self._projectionDirty = true
  copyComponents(self.eye, state.eye)
  copyComponents(self.previousEye, state.previousEye)
  copyComponents(self.target, state.target)
  copyComponents(self.previousTarget, state.previousTarget)
end

function FieldCamera:updateFixed(playerTarget)
  assertVectorComponents(playerTarget, "camera player target")
  local eye, target = self.eye, self.target
  local previousEye, previousTarget, sourceTarget = self.previousEye, self.previousTarget, self.sourceTarget
  previousEye.x, previousEye.y, previousEye.z = eye.x, eye.y, eye.z
  previousTarget.x, previousTarget.y, previousTarget.z = target.x, target.y, target.z
  local deltaX = playerTarget.x - sourceTarget.x
  local deltaY = playerTarget.y - sourceTarget.y
  local deltaZ = playerTarget.z - sourceTarget.z
  local appliedY = self.historyEnabled and self.history:push(deltaY) or deltaY
  target.x = target.x + deltaX
  target.y = target.y + appliedY
  target.z = target.z + deltaZ
  eye.x = eye.x + deltaX
  eye.y = eye.y + appliedY
  eye.z = eye.z + deltaZ
  sourceTarget.x, sourceTarget.y, sourceTarget.z = playerTarget.x, playerTarget.y, playerTarget.z
  self.cameraSourceY = playerTarget.y
  self.cameraAppliedY = target.y - self.profile.targetOffsetTiles.y
  local shake = self.shake
  if shake ~= nil then
    shake.step = shake.clock % shake.updatesPerRepeat
    shake.clock = shake.clock + 1
    if shake.clock >= shake.updatesPerRepeat then
      shake.clock = 0
      shake.repeats = shake.repeats - 1
      if shake.repeats <= 0 then
        self.shake = nil
      end
    end
  end
  self:_advanceTranslation()
end

---@class FieldCamera.Translation
---@field offset { x: number, y: number, z: number } the path's whole displacement
---@field ticks integer the source path duration in fixed ticks
---@field step integer the steps already applied
---@field applied { x: number, y: number, z: number } the displacement the path already moved

-- The source camera translation wrapper (src/camera_translation.c): a path
-- that displaces the camera from where it stands to `offset` away from it
-- over `ticks` frames, applying one whole-path step per frame
-- (calcPositionComponentStep), and reports completion once the last step
-- landed. The look-at target and the eye move together, so the shot keeps
-- its angle and distance for the whole path.
---@param offset { x: number, y: number, z: number }
---@param ticks integer
function FieldCamera:startTranslation(offset, ticks)
  assertVectorComponents(offset, "camera translation offset")
  assert(
    type(ticks) == "number" and ticks % 1 == 0 and ticks >= 1,
    "camera translation ticks must be a positive integer"
  )
  assert(self.translation == nil, "a camera translation path is already running")
  self.translation = {
    offset = { x = offset.x, y = offset.y, z = offset.z },
    ticks = ticks,
    step = 0,
    applied = { x = 0, y = 0, z = 0 },
  }
end

---@return boolean
function FieldCamera:isTranslationFinished()
  return self.translation == nil
end

-- Abandon the running path where it stands: the source deletes the wrapper,
-- which leaves the camera at the last step it applied.
function FieldCamera:abandonTranslation()
  self.translation = nil
end

-- One whole-path step of the running translation: the source's
-- calcPositionComponentStep keeps the total exact, because a component moves
-- by component*step/ticks - component*(step-1)/ticks on every frame.
function FieldCamera:_advanceTranslation()
  local translation = self.translation
  if translation == nil then
    return
  end
  local step = translation.step + 1
  local ticks = translation.ticks
  local offset, applied = translation.offset, translation.applied
  local previous = translation.step
  local dx = offset.x * step / ticks - offset.x * previous / ticks
  local dy = offset.y * step / ticks - offset.y * previous / ticks
  local dz = offset.z * step / ticks - offset.z * previous / ticks
  translation.step = step
  applied.x, applied.y, applied.z = applied.x + dx, applied.y + dy, applied.z + dz
  local target, eye = self.target, self.eye
  target.x, target.y, target.z = target.x + dx, target.y + dy, target.z + dz
  eye.x, eye.y, eye.z = eye.x + dx, eye.y + dy, eye.z + dz
  if step >= ticks then
    self.translation = nil
  end
end

-- Starts a screen shake over `spec`: amplitudes are fx32 world units
-- (sixteenths of a tile). The source copies the camera and shakes the copy,
-- so the oscillation reference is frozen here and never follows the live
-- camera afterwards. The source advances two shake ticks per update, so
-- each repeat lasts ceil(intervalTicks / 2) updates and the offset follows
-- sin(2 * pi * (2k + 1) / intervalTicks) within repeat update k.
---@param spec { amplitudeX: number, amplitudeY: number, intervalTicks: integer, count: integer }
function FieldCamera:startShake(spec)
  assert(type(spec) == "table", "camera shake requires a spec")
  assert(
    type(spec.amplitudeX) == "number" and spec.amplitudeX == spec.amplitudeX,
    "camera shake amplitudeX must be finite"
  )
  assert(
    type(spec.amplitudeY) == "number" and spec.amplitudeY == spec.amplitudeY,
    "camera shake amplitudeY must be finite"
  )
  assert(
    type(spec.intervalTicks) == "number" and spec.intervalTicks % 1 == 0 and spec.intervalTicks >= 1,
    "camera shake intervalTicks must be a positive integer"
  )
  assert(
    type(spec.count) == "number" and spec.count % 1 == 0 and spec.count >= 1,
    "camera shake count must be a positive integer"
  )
  self.shake = {
    amplitudeX = spec.amplitudeX / 16,
    amplitudeY = spec.amplitudeY / 16,
    period = spec.intervalTicks,
    updatesPerRepeat = math.ceil(spec.intervalTicks / 2),
    repeats = spec.count,
    step = 0,
    clock = 0,
    base = { x = self.target.x, y = self.target.y, z = self.target.z },
  }
end

-- The retail Headbutt effect offsets both camera position and target for two
-- source pulses. Keeping the displacement in the view owner leaves tracking,
-- transition, and unrelated camera motion untouched.
---@param offset { x: number, y: number, z: number } half-tile displacement toward the performer facing
function FieldCamera:startHeadbuttStrike(offset)
  assert(self._headbuttStrike == nil, "Headbutt camera strikes cannot overlap")
  assertVectorComponents(offset, "Headbutt camera offset")
  self._headbuttStrike = {
    offset = { x = offset.x, y = offset.y, z = offset.z },
    timer = 0,
    pulses = 0,
    shifted = false,
  }
end

function FieldCamera:advanceHeadbuttStrike()
  local strike = self._headbuttStrike
  if strike == nil or strike.pulses >= 2 then
    return
  end
  if strike.timer > 0 then
    strike.timer = strike.timer - 1
    return
  end
  strike.timer = 1
  strike.shifted = not strike.shifted
  if not strike.shifted then
    strike.pulses = strike.pulses + 1
  end
end

function FieldCamera:endHeadbuttStrike()
  self._headbuttStrike = nil
end

-- Applies a retail field cutscene camera pose while leaving the normal field
-- camera profile intact for restoration when the scene releases its lease.
function FieldCamera:setCutscenePose(target, distance, angleXRaw, perspectiveRaw, playerTarget, angleYRaw, near, far)
  assertVectorComponents(target, "cutscene camera target")
  assertVectorComponents(playerTarget, "cutscene camera player target")
  assert(type(distance) == "number" and distance > 0, "cutscene camera distance must be positive")
  assert(type(angleXRaw) == "number" and type(perspectiveRaw) == "number", "cutscene camera angles are required")
  copyComponents(self.previousTarget, self.target)
  copyComponents(self.previousEye, self.eye)
  copyComponents(self.target, target)
  self.distance = distance
  self.near, self.far = near or (150 / 16), far or (1700 / 16)
  local angleX = angleIndexToRadians(angleXRaw)
  local yaw = angleIndexToRadians(angleYRaw or self.profile.angleYRaw)
  local horizontalDistance = distance * math.cos(angleX)
  self.eye.x = target.x + math.sin(yaw) * horizontalDistance
  self.eye.y = target.y + math.sin(-angleX) * distance
  self.eye.z = target.z + math.cos(yaw) * horizontalDistance
  copyComponents(self.sourceTarget, playerTarget)
  self.cameraSourceY = playerTarget.y
  self.cameraAppliedY = target.y - self.profile.targetOffsetTiles.y
  self._rawPerspective = perspectiveRaw
  self._projectionDirty = true
end

-- Translate the local coordinate frame after physical coverage changes. This
-- is a coordinate-system event, not terrain motion, so it never writes the Y
-- history ring.
-- Mirrors the source Camera_SetHistoryEnabled: while disabled the Y ring
-- freezes (no push/pop) and the camera tracks the player directly; the
-- placement and transport owners below disable around their discontinuity
-- so a stale delayed Y cannot flush through a visible snap or carry.
---@param enabled boolean
function FieldCamera:setHistoryEnabled(enabled)
  assert(type(enabled) == "boolean", "camera history flag required")
  self.historyEnabled = enabled
end

-- Clears the Y delay line so a snap or a ride never replays pre-snap motion
-- while it settles. The source rebuilds the camera on map swaps (fresh
-- history); in-map placements and transports reuse the live camera and
-- must clear the line themselves.
function FieldCamera:resetHistory()
  self.history:reset()
end

function FieldCamera:rebase(deltaX, deltaY, deltaZ)
  assert(
    type(deltaX) == "number" and type(deltaY) == "number" and type(deltaZ) == "number",
    "camera rebase delta required"
  )
  addDelta(self.sourceTarget, deltaX, deltaY, deltaZ)
  addDelta(self.target, deltaX, deltaY, deltaZ)
  addDelta(self.previousTarget, deltaX, deltaY, deltaZ)
  addDelta(self.eye, deltaX, deltaY, deltaZ)
  addDelta(self.previousEye, deltaX, deltaY, deltaZ)
  self.cameraSourceY = self.cameraSourceY + deltaY
  self.cameraAppliedY = self.cameraAppliedY + deltaY
end

function FieldCamera:setProjectionAspect(aspect)
  assert(type(aspect) == "number" and aspect > 0, "projection aspect must be positive")
  if self.projectionAspect == aspect then
    return
  end
  self.projectionAspect = aspect
  self._projectionDirty = true
end

function FieldCamera:setZoom(zoom)
  assert(type(zoom) == "number" and zoom > 0, "camera zoom must be positive")
  if self.zoom == zoom then
    return
  end
  self.zoom = zoom
  self._projectionDirty = true
end

-- Applies the camera-side part of a non-ordinary field transition. The
-- transition family remains observable after the swap, while the camera
-- keeps ownership of its own adjustment state. This only reanchors the
-- camera to the transition player; timed angle choreography belongs to the
-- transition and reaches the camera through the raw perspective port below.
function FieldCamera:adjustTransition(profile, adjustment)
  assert(type(profile) == "number", "transition camera profile required")
  assert(type(adjustment) == "string", "transition camera adjustment required")
  local anchorX, anchorY, anchorZ = self.sourceTarget.x, self.sourceTarget.y, self.sourceTarget.z
  if self.transitionPlayer then
    local renderPosition = self.transitionPlayer:renderPosition()
    assertVectorComponents(renderPosition, "transition player render position")
    anchorX, anchorY, anchorZ = renderPosition.x, renderPosition.y, renderPosition.z
  end
  local sourceTarget = self.sourceTarget
  sourceTarget.x, sourceTarget.y, sourceTarget.z = anchorX, anchorY, anchorZ
  local offset = self.profile.targetOffsetTiles
  local target = self.target
  target.x = anchorX + offset.x
  target.y = anchorY + offset.y
  target.z = anchorZ + offset.z
  writeEyeFromTarget(target, self.profile, self.eye)
  copyComponents(self.previousTarget, target)
  copyComponents(self.previousEye, self.eye)
  self.cameraSourceY = anchorY
  self.cameraAppliedY = target.y - offset.y
  -- An in-map placement is a discontinuity like the source's
  -- Camera_SetFixedTarget snap: the delayed Y line must not replay
  -- pre-snap motion while the fresh anchor settles.
  self:resetHistory()
end

-- Observes the live perspective half angle in whole Nintendo raw units
-- (65536 per turn). Field transitions capture and restore this value
-- around their white-fade angle choreography.
---@return integer
function FieldCamera:rawPerspective()
  return self._rawPerspective
end

-- Steps the live perspective half angle by whole Nintendo raw units and
-- invalidates the world and billboard projections. Fractional,
-- non-finite, or non-numeric deltas are programming faults and raise
-- before moving anything.
---@param delta integer
function FieldCamera:adjustRawPerspective(delta)
  assert(
    type(delta) == "number" and delta == delta and delta ~= math.huge and delta ~= -math.huge,
    "raw perspective step must be a finite number"
  )
  assert(delta % 1 == 0, "raw perspective step must stay in whole raw units")
  self._rawPerspective = self._rawPerspective + delta
  self._projectionDirty = true
end

function FieldCamera:setTransitionPlayer(player)
  assert(type(player) == "table", "transition player required")
  self.transitionPlayer = player
end

function FieldCamera:collapseRenderInterpolation()
  copyComponents(self.previousTarget, self.target)
  copyComponents(self.previousEye, self.eye)
end

-- `alpha` is the render interpolation factor of the current fixed step: 0 shows
-- the state the previous fixed update left behind, 1 the latest one, and values
-- between are smoothed so the camera cannot jump between simulation ticks.
-- Returns the camera-owned live view array; its contents are overwritten by
-- the next `view` call, so callers must copy values they need to keep.
function FieldCamera:view(alpha)
  alpha = alpha == nil and 1 or math.max(0, math.min(1, alpha))
  local previousEye, eye = self.previousEye, self.eye
  local previousTarget, target = self.previousTarget, self.target
  local eyeX = previousEye.x + (eye.x - previousEye.x) * alpha
  local eyeY = previousEye.y + (eye.y - previousEye.y) * alpha
  local eyeZ = previousEye.z + (eye.z - previousEye.z) * alpha
  local targetX = previousTarget.x + (target.x - previousTarget.x) * alpha
  local targetY = previousTarget.y + (target.y - previousTarget.y) * alpha
  local targetZ = previousTarget.z + (target.z - previousTarget.z) * alpha
  local shake = self.shake
  if shake ~= nil then
    -- The frozen base replaces the interpolated live target: the shake is a
    -- hijacked camera copy, not a filter over the tracking camera.
    local phase = 2 * math.pi * (2 * shake.step + 1) / shake.period
    targetX = shake.base.x + math.sin(phase) * shake.amplitudeX
    targetY = shake.base.y + math.sin(phase) * shake.amplitudeY
    targetZ = shake.base.z
  end
  local strike = self._headbuttStrike
  if strike ~= nil and strike.shifted then
    eyeX, eyeY, eyeZ = eyeX + strike.offset.x, eyeY + strike.offset.y, eyeZ + strike.offset.z
    targetX, targetY, targetZ = targetX + strike.offset.x, targetY + strike.offset.y, targetZ + strike.offset.z
  end
  local up = self.up
  -- A zero-distance transition frame puts the eye exactly on the target
  -- (the source drives the distance through zero with no validation).
  -- There is no forward vector to look along, so keep the last valid view
  -- instead of faulting the launch on one degenerate frame.
  if eyeX == targetX and eyeY == targetY and eyeZ == targetZ then
    return self._viewArray
  end
  if
    self._hasValidView
    and eyeX == self._lastViewEyeX
    and eyeY == self._lastViewEyeY
    and eyeZ == self._lastViewEyeZ
    and targetX == self._lastViewTargetX
    and targetY == self._lastViewTargetY
    and targetZ == self._lastViewTargetZ
    and up.x == self._lastViewUpX
    and up.y == self._lastViewUpY
    and up.z == self._lastViewUpZ
  then
    return self._viewArray
  end
  Matrix4.lookAtInto(self._viewBuffer, eyeX, eyeY, eyeZ, targetX, targetY, targetZ, up.x, up.y, up.z)
  Matrix4.toArrayBufferInto(self._viewArray, self._viewBuffer)
  self._lastViewEyeX, self._lastViewEyeY, self._lastViewEyeZ = eyeX, eyeY, eyeZ
  self._lastViewTargetX, self._lastViewTargetY, self._lastViewTargetZ = targetX, targetY, targetZ
  self._lastViewUpX, self._lastViewUpY, self._lastViewUpZ = up.x, up.y, up.z
  self._hasValidView = true
  return self._viewArray
end

local function fillProjectionBuffer(out, camera, aspect, zoom)
  -- The perspective derives from the live half angle so transition angle
  -- choreography moves the real projection; an unstepped camera keeps the
  -- exact profile value (see liveHalfFovRadians).
  local liveHalfFov = liveHalfFovRadians(camera)
  if camera.projectionType == "perspective" then
    Matrix4.perspectiveInto(out, liveHalfFov * 2, aspect, camera.near, camera.far)
  else
    local halfY = math.tan(liveHalfFov) * camera.distance
    local halfX = halfY * aspect
    Matrix4.orthographicInto(out, -halfX, halfX, -halfY, halfY, camera.near, camera.far)
  end
  local m = out.m
  m[0] = m[0] * zoom
  m[5] = m[5] * zoom
  return out
end

function FieldCamera:_refreshProjectionCache()
  if not self._projectionDirty then
    return
  end

  fillProjectionBuffer(self._projectionBuffer, self, self.projectionAspect, self.zoom)
  Matrix4.toArrayBufferInto(self._projectionArray, self._projectionBuffer)
  Matrix4.copyInto(self._billboardProjectionBuffer, self._projectionBuffer)
  local billboard = self._billboardProjectionBuffer.m
  billboard[14] = billboard[14] + billboard[10] * self._billboardDepthOffset
  Matrix4.toArrayBufferInto(self._billboardProjectionArray, self._billboardProjectionBuffer)

  self._projectionCache = self._projectionArray
  self._billboardProjectionCache = self._billboardProjectionArray
  self._projectionDirty = false
  self._offsetCacheValid = false
  self._offsetCacheOffset = nil
end

-- The returned matrix is persistent camera-owned state. Callers must treat it
-- as immutable and read-only until the next projection invalidation.
---@return number[] projection matrix
function FieldCamera:projection()
  self:_refreshProjectionCache()
  return self._projectionCache
end

-- The projection field billboards draw through: the normal projection with the
-- DS's fixed depth pull added to the Z-row translation. Cos is even, so
-- cos(-angleX) and cos(angleX) agree and the profile's raw pitch is enough.
-- A map mechanism may supply the source's different projZOffset (Ecruteak uses
-- one model unit instead of the field default eight).
-- The returned matrix is persistent camera-owned state. Callers must treat it
-- as immutable and read-only until the next projection call.
---@param offsetTiles number? source projZOffset in tiles; nil uses the field default
---@return number[] billboard projection matrix
function FieldCamera:billboardProjection(offsetTiles)
  self:_refreshProjectionCache()
  if offsetTiles == nil or offsetTiles == FIELD_BILLBOARD_DEPTH_OFFSET_TILES then
    return self._billboardProjectionCache
  end
  assert(type(offsetTiles) == "number" and offsetTiles >= 0, "billboard projection offset must be non-negative")
  if self._offsetCacheValid and self._offsetCacheOffset == offsetTiles then
    return self._offsetBillboardProjectionArray
  end
  Matrix4.copyInto(self._offsetBillboardProjectionBuffer, self._projectionBuffer)
  local projection = self._offsetBillboardProjectionBuffer.m
  local depthOffset = self._billboardDepthOffset * (offsetTiles / FIELD_BILLBOARD_DEPTH_OFFSET_TILES)
  projection[14] = projection[14] + projection[10] * depthOffset
  Matrix4.toArrayBufferInto(self._offsetBillboardProjectionArray, self._offsetBillboardProjectionBuffer)
  self._offsetCacheOffset = offsetTiles
  self._offsetCacheValid = true
  return self._offsetBillboardProjectionArray
end

function FieldCamera:canonicalProjection()
  local buffer = Matrix4.newBuffer()
  fillProjectionBuffer(buffer, self, self.canonicalAspect, 1)
  return Matrix4.toArrayBuffer(buffer)
end

function FieldCamera:canonicalBillboardProjection()
  local projection = self:canonicalProjection()
  projection[15] = projection[15] + projection[11] * self._billboardDepthOffset
  return projection
end

FieldCamera.FIELD_BILLBOARD_DEPTH_OFFSET_TILES = FIELD_BILLBOARD_DEPTH_OFFSET_TILES

return FieldCamera
