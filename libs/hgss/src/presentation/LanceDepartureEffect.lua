-- The source Fly-with-object presentation owner
-- (src/field/field_move_cut_in_effects.c::CutInFlyer). It owns the Dragonite
-- model players, trainer/flyer readiness and the flyer state producer. Script
-- waits read these states; they never advance status on the consumer's behalf.
--
-- Source origins (asm/field_move_effects_data.s, FX32_ONE = 4096):
-- gCutInFlyWithObjectTrainerPos = (0x00080000, 0x00054000) = (128, 84),
-- gCutInFlyerPickUpPos = (0x00080000, 0x00068000) = (128, 104).
-- Both add the trainer-relative offset (otherObject - player) before use.

local LanceDepartureEffect = {}
LanceDepartureEffect.__index = LanceDepartureEffect

-- Source-derived canonical origins, shared by initialization and every tick.
LanceDepartureEffect.TRAINER_ORIGIN_X = 128
LanceDepartureEffect.TRAINER_ORIGIN_Y = 84
LanceDepartureEffect.FLYER_ORIGIN_X = 128
LanceDepartureEffect.FLYER_ORIGIN_Y = 104

-- Native trainer animation sequences used by the cut-in: 1 for the swoop,
-- 3 after the pickup (CutInFlyer_PickUpTrainer). The stock swoop covers 192
-- pixels from speed 32 decaying by 1.5 per tick (clamped to at least 1), so
-- it lands in 7 ticks and never reaches the timer-12 jump that would start
-- sequence 5; the leaf therefore owns 1 and 3 and leaves the jump unstarted
-- for the stock trajectory.
LanceDepartureEffect.TRAINER_SWOOP_SEQUENCE = 1
LanceDepartureEffect.TRAINER_PICKUP_SEQUENCE = 3

-- Native camera zoom for the departure (field_camera_zoom.c): zoom by
-- FX32_CONST(-120) over 12 ticks at pickup setup, back over 12 at pickup.
-- The port's FieldCameraZoom consumes the same integer convention as the
-- warp landing zoom (FieldWarpSequence.LANDING_ZOOM_BY_FX32).
LanceDepartureEffect.CAMERA_ZOOM_BY_FX32 = -491520
LanceDepartureEffect.CAMERA_ZOOM_TICKS = 12

-- FieldMoveCutIn_StartFlyWithObject offsets the cut-in sprites by the
-- departing trainer's (playerObject) world position relative to the player:
-- offset.x is half-tile fx32 scaled to pixels, offset.z is full-tile.
-- Both the presented and headless compositions share this conversion.
---@param player { x: number, y: number, z: number } live player world position
---@param lance { x: number, y: number, z: number } departing trainer world position
---@return { x: number, z: number }
function LanceDepartureEffect.screenOffsetFor(player, lance)
  assert(type(player) == "table" and type(lance) == "table", "the departure offset needs both world positions")
  assert(type(player.x) == "number" and type(lance.x) == "number", "the departure offset needs world x")
  assert(type(player.z) == "number" and type(lance.z) == "number", "the departure offset needs world z")
  return { x = (lance.x - player.x) * 8, z = (lance.z - player.z) * 16 }
end

local function radians(degrees)
  return degrees * math.pi / 180
end

local function copyVector(vector)
  return { x = vector.x, y = vector.y, z = vector.z }
end

local function trainerBase(screenOffset)
  return {
    x = LanceDepartureEffect.TRAINER_ORIGIN_X + screenOffset.x,
    y = LanceDepartureEffect.TRAINER_ORIGIN_Y + screenOffset.z,
  }
end

local function flyerBase(screenOffset)
  return {
    x = LanceDepartureEffect.FLYER_ORIGIN_X + screenOffset.x,
    y = LanceDepartureEffect.FLYER_ORIGIN_Y + screenOffset.z,
  }
end

---@class LanceDepartureEffect.Options
---@field model table<string, unknown> presented model handle
---@field clipIds string[] source Dragonite animation clip ids (joint first, color second)
---@field trainerSequences table<integer, { frames: { duration: integer }[], playMode: string?, loopStartFrameIdx: integer? }> native seq -> recorded frames (1 and 3 required)
---@field screenOffset { x: number, z: number }? source object offset from the player
---@field onDispose (fun())? releases the presentation's prepared sprite resources

---@class LanceDepartureEffect
---@field private _model table<string, unknown>?
---@field private _clipIds string[]
---@field private _plays table<string, unknown>[]
---@field private _modelVisible boolean
---@field private _modelDone boolean
---@field private _modelPosition { x: number, y: number, z: number }
---@field private _spriteTransfer { active: boolean, ready: boolean, ticks: integer }
---@field private _flyTransfer { active: boolean, ready: boolean, ticks: integer }
---@field private _trainer { visible: boolean, sequence: integer, frame: integer, elapsed: integer, x: number, y: number, scale: number, rotation: number }
---@field private _trainerSequences table<integer, integer[]>
---@field private _trainerPlayback table<integer, { playMode: string, loopStart: integer }>
---@field private _screenOffset { x: number, z: number }
---@field private _onDispose (fun())?
---@field private _disposed boolean
---@field private _flyer table<string, unknown>?
---@param options LanceDepartureEffect.Options
---@return LanceDepartureEffect
function LanceDepartureEffect.new(options)
  assert(type(options) == "table" and options.model, "the departure effect needs its model handle")
  assert(type(options.clipIds) == "table" and #options.clipIds > 0, "the departure effect needs its model clips")
  -- The single authoritative trainer contract: sequences 1 and 3 are required
  -- states of one sprite, each frame owning its duration. Both the presented
  -- and headless compositions forward the generated record unchanged, so no
  -- parallel duration array or legacy fallback can drift between compositions.
  local raw = options.trainerSequences
  assert(type(raw) == "table", "the departure effect needs its trainer sequences")
  local sequences, playback = {}, {}
  for _, seq in ipairs({ LanceDepartureEffect.TRAINER_SWOOP_SEQUENCE, LanceDepartureEffect.TRAINER_PICKUP_SEQUENCE }) do
    local record = raw[seq]
    assert(type(record) == "table", "the departure is missing trainer sequence " .. seq)
    local frames = record.frames
    assert(type(frames) == "table" and #frames > 0, "trainer sequence " .. seq .. " needs its frames")
    local durations = {}
    for index, frame in ipairs(frames) do
      local duration = type(frame) == "table" and frame.duration or frame
      assert(
        type(duration) == "number" and duration >= 0 and duration % 1 == 0,
        "trainer sequence " .. seq .. " frame " .. index .. " duration is invalid"
      )
      durations[#durations + 1] = duration
    end
    local playMode = record.playMode or "forward_loop"
    assert(
      playMode == "forward" or playMode == "forward_loop",
      "trainer sequence " .. seq .. " play mode is unsupported: " .. tostring(playMode)
    )
    local loopStart = record.loopStartFrameIdx or 0
    assert(
      type(loopStart) == "number" and loopStart % 1 == 0 and loopStart >= 0 and loopStart < #durations,
      "trainer sequence " .. seq .. " loop start is invalid"
    )
    sequences[seq] = durations
    playback[seq] = { playMode = playMode, loopStart = loopStart + 1 }
  end
  local screenOffset = options.screenOffset or { x = 0, z = 0 }
  assert(type(screenOffset.x) == "number" and type(screenOffset.z) == "number", "departure screen offset is invalid")
  local base = trainerBase(screenOffset)
  return setmetatable({
    _model = options.model,
    _clipIds = options.clipIds,
    _plays = {},
    _modelVisible = false,
    _modelDone = false,
    _modelPosition = { x = 0, y = 0, z = 0 },
    _spriteTransfer = { active = false, ready = false, ticks = 0 },
    _flyTransfer = { active = false, ready = false, ticks = 0 },
    _trainer = {
      visible = false,
      sequence = LanceDepartureEffect.TRAINER_SWOOP_SEQUENCE,
      frame = 1,
      elapsed = 0,
      x = base.x,
      y = base.y,
      scale = 1,
      rotation = 0,
    },
    _trainerSequences = sequences,
    _trainerPlayback = playback,
    _screenOffset = screenOffset,
    _onDispose = options.onDispose,
    _disposed = false,
    _flyer = nil,
  }, LanceDepartureEffect)
end

function LanceDepartureEffect:loadSpriteGraphics()
  assert(not self._spriteTransfer.active, "trainer sprite transfer already started")
  self._spriteTransfer = { active = true, ready = false, ticks = 0 }
end

function LanceDepartureEffect:spritesReady()
  return self._spriteTransfer.ready
end

function LanceDepartureEffect:createTrainer()
  assert(self._spriteTransfer.ready, "trainer sprite resources are not ready")
  self._trainer.visible = true
  self._trainer.sequence = LanceDepartureEffect.TRAINER_SWOOP_SEQUENCE
  self._trainer.frame = 1
  self._trainer.elapsed = 0
end

-- Switch the trainer sprite to a source animation sequence, restarting its
-- frame clock exactly like Sprite_SetAnimCtrlSeq. The requested sequence
-- must be one of the published source sequences; there is no fallback
-- image or clock.
---@param sequence integer native trainer animation sequence
function LanceDepartureEffect:setTrainerSequence(sequence)
  assert(self._trainerSequences[sequence] ~= nil, "the departure owns no trainer sequence " .. tostring(sequence))
  self._trainer.sequence = sequence
  self._trainer.frame = 1
  self._trainer.elapsed = 0
end

function LanceDepartureEffect:trainerSequence()
  return self._trainer.sequence
end

function LanceDepartureEffect:showOtherObject(position)
  assert(not self._modelVisible, "the Dragonite model effect already owns the model")
  self._modelPosition = copyVector(position)
  self._plays = {}
  for _, id in ipairs(self._clipIds) do
    self._plays[#self._plays + 1] = self._model:play(id, { loopMode = "once" })
  end
  self._modelVisible = true
  self._modelDone = false
end

function LanceDepartureEffect:isModelDone()
  return self._modelDone
end

function LanceDepartureEffect:releaseModel()
  if self._model == nil then
    return
  end
  for _, handle in ipairs(self._plays) do
    self._model:stop(handle)
  end
  self._plays = {}
  self._modelVisible = false
  self._modelDone = true
  self._model:dispose()
  self._model = nil
end

function LanceDepartureEffect:loadFlyGraphics()
  assert(not self._flyTransfer.active, "flyer sprite transfer already started")
  self._flyTransfer = { active = true, ready = false, ticks = 0 }
end

function LanceDepartureEffect:flyerReady()
  return self._flyTransfer.ready
end

function LanceDepartureEffect:createFlyer()
  assert(self._flyTransfer.ready and self._flyer == nil, "CreateFlyer needs ready graphics and no live flyer")
  local base = flyerBase(self._screenOffset)
  self._flyer = {
    status = 0,
    phase = "hidden",
    distance = 0,
    speed = 0,
    angle = 225,
    rotation = 315,
    scale = 1.25,
    x = base.x,
    y = base.y,
    visible = false,
    trainerOffsetY = 0,
  }
end

function LanceDepartureEffect:flyerStatus()
  return self._flyer ~= nil and self._flyer.status or nil
end

function LanceDepartureEffect:startPickup()
  local flyer = assert(self._flyer, "StartFlyerPickUp needs a created flyer")
  assert(flyer.status == 0, "StartFlyerPickUp needs a hidden flyer")
  local base = flyerBase(self._screenOffset)
  flyer.status = 1
  flyer.phase = "swoop"
  flyer.distance = 192
  flyer.speed = 32
  flyer.angle = 225
  flyer.rotation = 315
  flyer.scale = 1.25
  flyer.x = base.x + math.cos(radians(315)) * flyer.distance
  flyer.y = base.y + math.sin(radians(225)) * flyer.distance
  flyer.visible = true
end

function LanceDepartureEffect:destroyFlyer()
  self._flyer = nil
end

local function advanceTransfer(transfer)
  if transfer.active and not transfer.ready then
    transfer.ticks = transfer.ticks + 1
    transfer.ready = transfer.ticks >= 1
  end
end

local function currentTrainerDurations(effect)
  local durations = effect._trainerSequences[effect._trainer.sequence]
  return assert(durations, "the departure owns no trainer sequence " .. tostring(effect._trainer.sequence))
end

local function currentTrainerPlayback(effect)
  local playback = effect._trainerPlayback[effect._trainer.sequence]
  return assert(playback, "the departure owns no trainer sequence " .. tostring(effect._trainer.sequence))
end

-- Source NNS G2D playback: forward plays once and holds its last frame,
-- forward_loop wraps to the recorded loop start. Stock sequences 1 and 3 are
-- single-frame forward play from loop start 0, so both readings coincide;
-- multi-frame fixtures exercise the loop path explicitly.
local function advanceTrainer(effect)
  local trainer = effect._trainer
  if not trainer.visible then
    return
  end
  local durations = currentTrainerDurations(effect)
  local playback = currentTrainerPlayback(effect)
  trainer.elapsed = trainer.elapsed + 1
  local advanced = 0
  while true do
    local duration = durations[trainer.frame]
    if duration > 0 and trainer.elapsed < duration then
      return
    end
    if duration > 0 then
      trainer.elapsed = trainer.elapsed - duration
    else
      trainer.elapsed = 0
    end
    if trainer.frame >= #durations then
      if playback.playMode == "forward" then
        trainer.frame = #durations
        trainer.elapsed = 0
        return
      end
      trainer.frame = playback.loopStart
    else
      trainer.frame = trainer.frame + 1
    end
    advanced = advanced + 1
    assert(advanced <= #durations, "trainer animation has no positive frame duration")
  end
end

local function advanceFlyerAway(effect, flyer)
  local base = flyerBase(effect._screenOffset)
  flyer.distance = flyer.distance + flyer.speed
  flyer.speed = math.min(16, flyer.speed + 1)
  -- Source computes the offset from the pre-increment angle, then advances it.
  local angleForOffset = flyer.angle
  local offsetX = math.cos(radians(angleForOffset)) * flyer.distance
  local offsetY = math.sin(radians(128)) * flyer.distance
  if flyer.angle < 135 then
    flyer.angle = math.min(135, flyer.angle + 1)
  end
  flyer.scale = math.min(2, flyer.scale + 1 / 16)
  local matrixX = base.x + offsetX
  local matrixY = base.y + offsetY
  if matrixY >= 230 then
    flyer.status = 2
    flyer.phase = "done"
  end
  local trainer = effect._trainer
  flyer.trainerOffsetY = flyer.trainerOffsetY - 1
  trainer.x = matrixX
  trainer.y = matrixY + flyer.trainerOffsetY
  trainer.scale = math.min(2, trainer.scale + 1 / 16)
  flyer.x = matrixX
  flyer.y = matrixY
end

local function advanceFlyer(effect)
  local flyer = effect._flyer
  if flyer == nil or not flyer.visible then
    return
  end
  if flyer.phase == "done" then
    return
  end
  if flyer.phase == "swoop" then
    local base = flyerBase(effect._screenOffset)
    flyer.distance = math.max(0, flyer.distance - flyer.speed)
    if flyer.speed > 0.5 then
      flyer.speed = flyer.speed - 1.5
    end
    if flyer.speed < 1 then
      flyer.speed = 1
    end
    -- Source computes offsets from the pre-increment angle, then advances it.
    local angleForOffset = flyer.angle
    local offsetX = math.cos(radians(315)) * flyer.distance
    local offsetY = math.sin(radians(angleForOffset)) * flyer.distance
    if flyer.angle < 270 then
      flyer.angle = math.min(270, flyer.angle + 4)
    end
    flyer.scale = math.min(1.5, flyer.scale + 1 / 16)
    flyer.rotation = math.min(360, flyer.rotation + 8)
    flyer.x = base.x + offsetX
    flyer.y = base.y + offsetY
    -- The trainer grows toward 1.25 during the swoop (native +0x80/tick).
    local trainer = effect._trainer
    trainer.scale = math.min(1.25, trainer.scale + 1 / 32)
    if flyer.distance == 0 then
      flyer.phase = "pickup"
    end
    return
  end
  if flyer.phase == "pickup" then
    -- CutInFlyer_PickUpTrainer returns TRUE so the first fly-away update runs
    -- in the same effect tick: switch the trainer sequence, publish status 3,
    -- and fall through to the away motion immediately.
    effect:setTrainerSequence(LanceDepartureEffect.TRAINER_PICKUP_SEQUENCE)
    flyer.status = 3
    flyer.phase = "away"
    flyer.trainerOffsetY = effect._trainer.y - flyer.y
    flyer.angle = 128
    flyer.distance = 0
    flyer.speed = 0.5
    advanceFlyerAway(effect, flyer)
    return
  end
  assert(flyer.phase == "away", "the flyer has a closed phase set")
  advanceFlyerAway(effect, flyer)
end

function LanceDepartureEffect:updateFixed()
  advanceTransfer(self._spriteTransfer)
  advanceTransfer(self._flyTransfer)
  if self._modelVisible then
    self._model:updateFixed()
    -- Native CutInModelEffect_Update gates completion on animation slot 1
    -- (member 0xa5 joint) only; the color channel may still be playing.
    local joint = self._plays[1]
    self._modelDone = joint == nil or joint.player:isComplete()
  end
  advanceTrainer(self)
  advanceFlyer(self)
end

function LanceDepartureEffect:snapshot()
  local trainer = self._trainer
  local flyer = self._flyer
  return {
    trainer = {
      visible = trainer.visible,
      sequence = trainer.sequence,
      frame = trainer.frame,
      x = trainer.x,
      y = trainer.y,
      scale = trainer.scale,
      rotation = trainer.rotation,
    },
    flyer = flyer ~= nil and {
      visible = flyer.visible,
      x = flyer.x,
      y = flyer.y,
      scale = flyer.scale,
      rotation = flyer.rotation,
    } or nil,
    model = self._modelVisible and {
      handle = self._model,
      x = self._modelPosition.x,
      y = self._modelPosition.y,
      z = self._modelPosition.z,
    } or nil,
  }
end

function LanceDepartureEffect:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self:releaseModel()
  self:destroyFlyer()
  self._trainer.visible = false
  self._spriteTransfer = { active = false, ready = false, ticks = 0 }
  self._flyTransfer = { active = false, ready = false, ticks = 0 }
  if self._onDispose ~= nil then
    self._onDispose()
    self._onDispose = nil
  end
end

return LanceDepartureEffect
