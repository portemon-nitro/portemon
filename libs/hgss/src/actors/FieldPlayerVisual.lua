-- Presents the player with ROM-derived field graphics without taking any
-- movement authority from FieldPlayer.
--
-- FieldPlayer stays the only owner of the player's tile, surface, facing, and
-- step timing; this adapter reads that state, keeps the deterministic pose clock
-- the original advances once per field update while walking, and emits the same
-- ActorDrawRecord shape the object actors emit. The clock carries the gait phase
-- across tile boundaries and stops: standing aligns it down to the half-cycle
-- boundary (retail BillboardMotion_Stand), so the next step resumes with the
-- other stride, and only a facing change restarts it. Its interpolated world
-- position comes from
-- FieldPlayer:renderPosition, so the player and the camera continue to consume
-- one continuous position.
--
-- Pure domain module: no love dependency and no resource ownership. The caller
-- acquires the avatar's visual from FieldActorAssetProvider and hands it in.

local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")
local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")

local NORMAL_POSE_DELTA = MovementCalibration.poseProgressTicks({ action = "walk", speed = "normal" }, 1)
-- Retail BillboardObject_AlignSequenceFrameTo8: the half-cycle of the walk range.
local STAND_ALIGN_TICKS = 8

---@class FieldPlayerVisual.Source
---@field facing string
---@field animationPaused boolean
---@field presentationStateInto fun(self: unknown, out: { locomotionActive: boolean, gesturePose: string?, gestureTick: integer?, gestureOffsetY: number, ordinaryStepSpeed: "normal"|"run"|nil, scriptedPoseDelta: integer?, ordinaryPoseDelta: integer?, animationFrozen: boolean }): { locomotionActive: boolean, gesturePose: string?, gestureTick: integer?, gestureOffsetY: number, ordinaryStepSpeed: "normal"|"run"|nil, scriptedPoseDelta: integer?, ordinaryPoseDelta: integer?, animationFrozen: boolean }
---@field presentationState fun(self: unknown): { locomotionActive: boolean, gesturePose: string?, gestureTick: integer?, gestureOffsetY: number, ordinaryStepSpeed: "normal"|"run"|nil, scriptedPoseDelta: integer?, ordinaryPoseDelta: integer?, animationFrozen: boolean }
---@field clearGesturePresentation fun(self: unknown)
---@field renderPositionInto fun(self: unknown, out: { x: number, y: number, z: number }, alpha: number?): { x: number, y: number, z: number }
---@field renderPosition fun(self: unknown, alpha: number?): { x: number, y: number, z: number }

---@class FieldPlayerVisual.SourceInput
---@field facing string?
---@field animationPaused boolean?
---@field presentationState fun(self: FieldPlayerVisual.SourceInput): { locomotionActive: boolean, gesturePose: string?, gestureTick: integer?, gestureOffsetY: number, ordinaryStepSpeed: "normal"|"run"|nil, scriptedPoseDelta: integer?, ordinaryPoseDelta: integer?, animationFrozen: boolean }?
---@field clearGesturePresentation fun(self: FieldPlayerVisual.SourceInput)
---@field renderPosition fun(self: FieldPlayerVisual.SourceInput, alpha: number?): { x: number, y: number, z: number }

---@class FieldPlayerVisual.Options
---@field player unknown
---@field spriteId integer?
---@field playerAvatar FieldPlayerAvatarState? surf-phase owner supplying the presentation offset

---@class FieldPlayerVisual
---@field actorId string
---@field player FieldPlayerVisual.Source
---@field playerAvatar FieldPlayerAvatarState?
---@field spriteId integer?
---@field visible boolean
---@field pose string
---@field poseTick integer
---@field _drawRecord table<string, unknown>
---@field _playerPresentation table<string, unknown>
---@field _renderPosition { x: number, y: number, z: number }
---@field _avatarPresentation { playerOffset: { x: number, y: number, z: number }, surf: { active: boolean, bobbing: boolean, attachmentOffsetY: number, mountPosition: { x: number, y: number, z: number }? } }
---@field _held { pose: string, tick: integer, offsetX: number, offsetZ: number }? a pose an owner holds over the locomotion clock
local FieldPlayerVisual = {}
FieldPlayerVisual.__index = FieldPlayerVisual

FieldPlayerVisual.ACTOR_ID = "field:player"

---@param opts FieldPlayerVisual.Options
---@return FieldPlayerVisual
function FieldPlayerVisual.new(opts)
  assert(type(opts) == "table" and type(opts.player) == "table", "FieldPlayerVisual requires a FieldPlayer")
  local player = opts.player
  assert(type(player.facing) == "string", "FieldPlayerVisual requires player facing")
  assert(type(player.renderPositionInto) == "function", "FieldPlayerVisual requires renderPositionInto")
  assert(
    type(player.presentationStateInto) == "function" and type(player.clearGesturePresentation) == "function",
    "FieldPlayerVisual requires presentationStateInto and clearGesturePresentation"
  )
  ---@cast player FieldPlayerVisual.Source
  local self = setmetatable({
    actorId = FieldPlayerVisual.ACTOR_ID,
    player = player,
    playerAvatar = opts.playerAvatar,
    spriteId = nil,
    visible = true,
    pose = "idle",
    poseTick = 0,
    lastFacing = opts.player.facing,
    _drawRecord = { world = {} },
    _playerPresentation = {},
    _renderPosition = { x = 0, y = 0, z = 0 },
    _avatarPresentation = { playerOffset = { x = 0, y = 0, z = 0 }, surf = { active = false, attachmentOffsetY = 0 } },
    _held = nil,
  }, FieldPlayerVisual)
  self:setAvatar(opts.spriteId)
  return self
end

-- Switch which compiled graphic presents the player. The pose clock restarts so
-- a swap cannot display a frame index the new atlas does not have.
function FieldPlayerVisual:setAvatar(spriteId)
  if type(spriteId) ~= "number" then
    Errors.raise(
      FieldErrors.PLAYER_AVATAR_INVALID,
      "the player avatar requires a compiled spriteId",
      { spriteId = spriteId }
    )
  end
  self.player:clearGesturePresentation()
  self.spriteId = spriteId
  self.poseTick = 0
end

-- Called once per fixed simulation tick with `locomotionAtTickStart`, whether the
-- player was locomoting when the tick began. The animation clock advances on any
-- tick that touches locomotion -- including the commit tick that arrives at a
-- tile, which is why the caller captures the state before advancing the player
-- so the gait phase carries across tile boundaries. Standing aligns the clock
-- down to a multiple of STAND_ALIGN_TICKS (retail AlignSequenceFrameTo8), a
-- standing frame of the walk range; a facing change restarts the new range at
-- its first frame.
function FieldPlayerVisual:updateFixed(locomotionAtTickStart, ordinaryStepSpeedAtTickStart)
  local held = self._held
  if held ~= nil then
    self.pose, self.poseTick = held.pose, held.tick
    self.lastFacing = self.player.facing
    return
  end
  -- The ladder avatar has no locomotion state: its sprite's walk range is
  -- the ladder climb loop (retail PlayerDraw_UpdateLadder), advancing one
  -- frame per field update regardless of the player's step state.
  local avatar = self.playerAvatar
  if avatar ~= nil and avatar:visualState() == "ladder" then
    local facing = self.player.facing
    if self.lastFacing ~= facing then
      self.poseTick = 0
    end
    self.lastFacing = facing
    self.pose = "walk"
    self.poseTick = self.poseTick + NORMAL_POSE_DELTA
    return
  end
  local snapshot = self.player:presentationStateInto(self._playerPresentation)
  -- A slide freezes the animation (retail MAPOBJECTFLAG_UNK8) on the
  -- standing frame its walk step ended on.
  local walking = not self.player.animationPaused
    and not snapshot.animationFrozen
    and (locomotionAtTickStart == true or snapshot.locomotionActive == true)

  local facingChanged = self.lastFacing ~= self.player.facing
  if facingChanged then
    self.poseTick = 0
  end
  self.lastFacing = self.player.facing

  if walking then
    local ordinaryStepSpeed = ordinaryStepSpeedAtTickStart
    if ordinaryStepSpeed == nil then
      ordinaryStepSpeed = snapshot.ordinaryStepSpeed
    end
    -- Ordinary running plays the compiled run clip at the source one-tick
    -- cadence (retail Run advances one frame per update on the walk
    -- sequence); scripted motion keeps its own cadence on the walk clip.
    local poseDelta = NORMAL_POSE_DELTA
    local running = false
    if snapshot.scriptedPoseDelta ~= nil then
      poseDelta = snapshot.scriptedPoseDelta
    elseif snapshot.ordinaryPoseDelta ~= nil then
      -- Bike steps pedal the walk clip at their own speed's cadence.
      poseDelta = snapshot.ordinaryPoseDelta
    elseif ordinaryStepSpeed ~= nil then
      assert(ordinaryStepSpeed == "normal" or ordinaryStepSpeed == "run", "ordinary step has unsupported speed")
      running = ordinaryStepSpeed == "run"
    end
    self.pose = running and "run" or "walk"
    self.poseTick = self.poseTick + poseDelta
  else
    self.pose = "idle"
    self.poseTick = self.poseTick - self.poseTick % STAND_ALIGN_TICKS
  end
end

-- An owner animating the standing avatar itself (the fishing rod) holds
-- the clip, its tick, and a tile display offset each update; the
-- locomotion clock stays out until it releases the pose.
---@param pose string
---@param tick integer
---@param offsetX number
---@param offsetZ number
function FieldPlayerVisual:holdPose(pose, tick, offsetX, offsetZ)
  assert(type(pose) == "string" and type(tick) == "number" and tick % 1 == 0, "a held pose names its clip and tick")
  assert(type(offsetX) == "number" and type(offsetZ) == "number", "a held pose carries its display offset")
  local held = self._held or {}
  held.pose, held.tick, held.offsetX, held.offsetZ = pose, tick, offsetX, offsetZ
  self._held = held
  self.pose, self.poseTick = pose, tick
end

-- The display offset in tiles a held pose shifts the avatar by (the source
-- facing vector's X and Z); zero while no owner holds a pose.
---@return number x, number z
function FieldPlayerVisual:heldOffset()
  local held = self._held
  if held == nil then
    return 0, 0
  end
  return held.offsetX, held.offsetZ
end

function FieldPlayerVisual:releasePose()
  if self._held ~= nil then
    self._held = nil
    self:settle()
  end
end

-- Stop locomotion presentation at an explicit ownership handoff. This does
-- not alter the player's logical or render position.
function FieldPlayerVisual:settle()
  self.pose = "idle"
  self.poseTick = 0
  self.lastFacing = self.player.facing
end

---@param visible boolean whether the player belongs in the field presentation
function FieldPlayerVisual:setVisible(visible)
  assert(type(visible) == "boolean", "player visibility must be explicit")
  self.visible = visible
end

function FieldPlayerVisual:status()
  return { pose = self.pose, poseTick = self.poseTick }
end

-- `alpha` is the render interpolation factor of the current fixed step. The
-- avatar offset (surf bob) is presentation-only: it is added to the draw
-- record exactly once alongside the gesture offset and never touches the
-- player's logical coordinates.
function FieldPlayerVisual:drawRecord(alpha)
  local point = self.player:renderPositionInto(self._renderPosition, alpha)
  local snapshot = self.player:presentationStateInto(self._playerPresentation)
  local record = self._drawRecord
  local gestureOffsetY = snapshot.gestureOffsetY or 0
  local avatarOffset = self._avatarPresentation.playerOffset
  if self.playerAvatar then
    self.playerAvatar:presentationStateInto(self._avatarPresentation)
  else
    avatarOffset.x = 0
    avatarOffset.y = 0
    avatarOffset.z = 0
  end
  record.actorId = self.actorId
  record.spriteId = self.spriteId
  local held = self._held
  record.world.x = point.x + avatarOffset.x + (held and held.offsetX or 0)
  record.world.y = point.y + avatarOffset.y + gestureOffsetY
  record.world.z = point.z + avatarOffset.z + (held and held.offsetZ or 0)
  record.facing = self.player.facing
  record.pose = self.pose
  record.poseTick = self.poseTick
  record.gesturePose = snapshot.gesturePose
  record.gestureTick = snapshot.gestureTick
  record.visible = self.visible
  return record
end

return FieldPlayerVisual
