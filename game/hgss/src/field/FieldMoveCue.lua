-- The field-move cue service on the script services seam: the one place the
-- field-move scripts hand their presentation cues to (move cut-in, the
-- Cut/Rock Smash/Strength/Headbutt effect, follower gestures, emote marks).
-- Blocking cues (cut-in, follower gestures, emote marks) stay pending until
-- their owner reports completion; effects stay pending until an effect owner
-- completes the specific request. addFollowerMood is immediate: it moves the
-- follower's mood through the borrowed mon service.
-- Effect kinds 0..5 mirror the source Task_ScriptFieldMoveEffect dispatch:
-- 0 Cut at the player, 1 Rock Smash at the player, 2 Rock Smash at the
-- follower, 3 Cut at the follower, 4 Headbutt at the player, 5 Headbutt at
-- the follower. Gestures mirror the source follower interaction tasks:
-- jump (a = repeats), grow_shrink, flash (a = step, b = period). The emote
-- mark mirrors field_emote_mark.c: the exclamation over a smashed rock.

---@class FieldMoveEffectRequest
---@field move string
---@field loop boolean
---@field onFinished fun()?
---@field rotationDegrees number?
---@field anchorMode "actor"|"front"?
---@field rotationAxis "x"|"y"?
---@field offset table<string, number>?
---@field actor "player"|"follower"?
---@field followActor boolean?

---@class FieldMoveCue
---@field _blocking boolean
---@field _blockingRequest table<string, unknown>?
---@field _blockingCompletion fun()?
---@field _blockingContinuation fun()?
---@field _blockingEffectId integer?
---@field _nextBlockingId integer
---@field _gestureTask table<string, unknown>?
---@field _gesturePaused boolean
---@field _cutIn table<string, unknown>?
---@field _completedFlyFade { id: integer, lease: integer }?
---@field _cutInReadyId integer? the cut-in identity whose complete resource receipt was admitted
---@field _landing table<string, unknown>?
---@field _pendingEffects table[]
---@field _nextEffectId integer
---@field _effectDefinitions table<string, unknown>?
---@field _audio table<string, unknown>?
---@field _mons HgssMonService? the live mon service; required once a script moves the mood
---@field _context { actors: table<string, unknown>, followingMon: table<string, unknown>, player: table<string, unknown>, cameraOf: (fun(): table<string, unknown>)?, setPlayerVisible: (fun(visible: boolean))?, screenFade: table<string, function>? }?
local FieldMoveCue = {}
FieldMoveCue.__index = FieldMoveCue

local MovementCalibration = require("libs.hgss.src.script.tasks.MovementCalibration")
local SummaryModel = require("libs.hgss.src.ui.SummaryModel")
local FieldPlayerVisual = require("libs.hgss.src.actors.FieldPlayerVisual")
local FieldCameraZoom = require("libs.hgss.src.field.FieldCameraZoom")
local GESTURES = { jump = true, grow_shrink = true, flash = true }
local startBlockingCue
local function releaseFlyCameraZoom(cutIn)
  if cutIn.flyCameraZoom ~= nil then
    cutIn.flyCameraZoom:release()
    cutIn.flyCameraZoom = nil
  end
end
local EFFECTS = {
  { move = "cut", actor = "player" },
  { move = "rock_smash", actor = "player" },
  { move = "rock_smash", actor = "follower" },
  { move = "cut", actor = "follower" },
  { move = "headbutt", actor = "player" },
  { move = "headbutt", actor = "follower" },
}
local EFFECT_SOUNDS = {
  cut = "SEQ_SE_DP_FW015",
  rock_smash = "SEQ_SE_DP_FW088",
  headbutt = "SEQ_SE_GS_ZUTUKI",
  rock_debris = "SEQ_SE_DP_UG_023",
}
local HEADBUTT_OFFSETS = {
  north = { x = 0, y = 0, z = -0.5 },
  south = { x = 0, y = 0, z = 0.5 },
  west = { x = -0.5, y = 0, z = 0 },
  east = { x = 0.5, y = 0, z = 0 },
}
local TRAINER_JUMP_OFFSETS = { -12, -16, -20, -24, -26, -28, -28, -28, -26, -24, -22, -20 }

---@param value table<string, unknown>
---@return table<string, unknown>
local function copyRecord(value)
  local copy = {}
  for key, entry in pairs(value) do
    if type(entry) == "table" then
      copy[key] = copyRecord(entry)
    else
      copy[key] = entry
    end
  end
  return copy
end

---@param context table<string, unknown>?
---@param subject "player"|"follower"
---@return string? actorId
---@return { fieldX: number, fieldZ: number, worldY: number, facing: string, worldPosition?: { x: number?, y: number?, z: number? } }? anchor
local function actorAnchor(context, subject)
  if context == nil then
    return nil, nil
  end
  if subject == "player" then
    local player = assert(context.player, "field-move cue context requires the player")
    local anchor = assert(player:committedAnchor(), "field-move cues require the committed player anchor")
    return FieldPlayerVisual.ACTOR_ID,
      {
        fieldX = assert(anchor.fieldX, "player cue anchor requires field X"),
        fieldZ = assert(anchor.fieldZ, "player cue anchor requires field Z"),
        worldY = assert(anchor.worldY, "player cue anchor requires world height"),
        facing = assert(anchor.facing, "player cue anchor requires facing"),
        worldPosition = player:renderPositionInto({}, 1),
      }
  end
  local followingMon = assert(context.followingMon, "follower cues require the following-mon owner")
  local actors = assert(context.actors, "follower cues require the actor manager")
  local actorId = assert(followingMon:partnerActorId(), "follower cue requires an installed follower")
  local actor = assert(actors:getById(actorId), "follower cue actor is not live")
  local position = assert(actor:getFieldPosition(), "follower cue requires its committed position")
  local world = assert(actor:getWorldPosition(), "follower cue requires its world position")
  return actorId,
    {
      fieldX = assert(position.fieldX, "follower cue anchor requires field X"),
      fieldZ = assert(position.fieldZ, "follower cue anchor requires field Z"),
      worldY = assert(world.y, "follower cue anchor requires world height"),
      facing = assert(actor.facing, "follower cue anchor requires facing"),
      worldPosition = { x = world.x, y = world.y, z = world.z },
    }
end

local function releaseGesture(self, gesture)
  local actors = assert(self._context and self._context.actors)
  local actorId = gesture.actorId
  local actorLive = type(actors.getById) ~= "function" or actors:getById(actorId) ~= nil
  if actorLive then
    if gesture.action ~= nil then
      actors:cancelScriptedMovement(actorId)
    elseif gesture.kind == "grow_shrink" then
      actors:clearBillboardPresentationScale(actorId)
    elseif gesture.kind == "flash" then
      actors:clearPresentationPaletteFade(actorId)
    end
  end
  if self._gesturePaused then
    self._context.followingMon:setMovementPaused(false)
    self._gesturePaused = false
  end
end

---@param mons HgssMonService? the live mon service
---@param context { actors: table<string, unknown>, followingMon: table<string, unknown>, player: table<string, unknown>, cameraOf: (fun(): table<string, unknown>)? }? live field actors
---@param effectDefinitions table<string, unknown>? compiled script-move effects
---@param audio table<string, unknown>? field audio owner for source move cries
---@return FieldMoveCue
function FieldMoveCue.new(mons, context, effectDefinitions, audio)
  return setmetatable({
    _blocking = false,
    _blockingRequest = nil,
    _blockingContinuation = nil,
    _blockingEffectId = nil,
    _nextBlockingId = 0,
    _gestureTask = nil,
    _gesturePaused = false,
    _cutIn = nil,
    _completedFlyFade = nil,
    _cutInReadyId = nil,
    _hiddenFlyPlayer = false,
    _landing = nil,
    _pendingEffects = {},
    _nextEffectId = 0,
    _mons = mons,
    _context = context,
    _effectDefinitions = effectDefinitions,
    _audio = audio,
  }, FieldMoveCue)
end

---@param player table<string, unknown> the currently published field player
function FieldMoveCue:setPlayer(player)
  self._context = assert(self._context, "rebinding the field player requires a live cue context")
  self._context.player = player
end

---@param requestId integer admitted cut-in identity
function FieldMoveCue:admitCutIn(requestId)
  local request = assert(self._blockingRequest, "cut-in admission requires its live request")
  assert(request.kind == "cut_in" and request.id == requestId, "cut-in receipt matches the live request")
  assert(self._cutIn ~= nil and self._cutInReadyId == nil, "cut-in is pending one resource receipt")
  self._cutInReadyId = requestId
end

function FieldMoveCue:restoreFlyPlayer()
  if self._hiddenFlyPlayer then
    assert(self._context and self._context.setPlayerVisible, "Fly cleanup requires live player visibility")(true)
    self._hiddenFlyPlayer = false
  end
end

-- The Sweet Scent task waits for the selected lead's follower performance
-- before entering the shared Honey/Sweet Scent outcome task.
---@param partySlot integer
---@param avatarMode string
---@return integer request identity
function FieldMoveCue:startSweetScentPrelude(partySlot, avatarMode)
  assert(type(partySlot) == "number" and partySlot % 1 == 0 and partySlot >= 0 and partySlot <= 5)
  assert(type(avatarMode) == "string", "Sweet Scent reads the captured avatar state")
  local mons = assert(self._mons, "Sweet Scent presentation requires the mon service")
  local followingMon = self._context and self._context.followingMon
  local performer = avatarMode ~= "cycling"
    and avatarMode ~= "surfing"
    and partySlot == mons:leadAliveSlot()
    and followingMon ~= nil
    and followingMon:isPartnerVisible()
  if not performer then
    return self:startCutIn(partySlot)
  end

  local id = startBlockingCue(self, { kind = "sweet_scent_wait", partySlot = partySlot })
  local function continueSweetScentPrelude()
    local request = assert(self._blockingRequest, "Sweet Scent keeps its live task request")
    assert(request.id == id, "Sweet Scent continuation matches its task identity")
    request.kind = "sweet_scent_effect"
    local function finishSweetScentEffect()
      self:finishBlockingCue(id)
    end
    self._blockingEffectId = self:_startNamedEffect("sweet_scent", "follower", finishSweetScentEffect, nil, "actor")
  end
  self._blockingContinuation = continueSweetScentPrelude
  return id
end

---@param request table<string, unknown>
---@param onFinished fun()?
---@return integer request identity
local function startBlockingCueImplementation(self, request, onFinished)
  assert(not self._blocking, "field-move blocking cues cannot overlap")
  assert(onFinished == nil or type(onFinished) == "function", "blocking cue completion must be a function")
  self._nextBlockingId = self._nextBlockingId + 1
  request.id = self._nextBlockingId
  self._blocking = true
  self._blockingAge = 0
  self._blockingRequest = request
  self._blockingCompletion = onFinished
  return self._nextBlockingId
end
startBlockingCue = startBlockingCueImplementation

-- Play the move user's cut-in for a zero-based party slot. The cue stays
-- blocking until the presentation reports it finished.
---@param partySlot integer
---@param variant? string
---@return integer request identity
function FieldMoveCue:startCutIn(partySlot, variant)
  assert(
    type(partySlot) == "number" and partySlot % 1 == 0 and partySlot >= 0 and partySlot <= 5,
    "cut-in requires a zero-based party slot"
  )
  assert(
    variant == nil or variant == "fly" or variant == "fly_with_follower",
    "cut-in variant must be an ordinary banner or a source Fly departure"
  )
  local mon = self._mons and self._mons:partyMon(partySlot) or nil
  local id = startBlockingCue(self, {
    kind = "cut_in",
    variant = variant or "banner",
    partySlot = partySlot,
    mon = mon and {
      species = mon.species,
      form = mon.form,
      portraitSelector = SummaryModel.portraitSelectorFor(
        assert(self._mons, "cut-in mon service resolves portrait identity"):catalog(),
        mon
      ),
    } or nil,
  })
  self._cutIn = {
    id = id,
    variant = variant or "banner",
    phase = variant == "fly_with_follower" and (self._context ~= nil and "fly_follower_model" or "fly_follower_wait")
      or "open_width",
    tick = 0,
    sourceTick = 0,
    left = 254,
    top = 95,
    bottom = 97,
    speed = 2,
    monX = 296,
    monSpeed = 0,
    flyTick = 0,
    trainerSequence = variant == "fly_with_follower" and 1 or 6,
  }
  if variant == "fly_with_follower" and self._context ~= nil then
    self._cutIn.flyModelComplete = false
    local function markFlyModelComplete()
      if self._cutIn ~= nil and self._cutIn.id == id then
        self._cutIn.flyModelComplete = true
      end
    end
    self._cutIn.flyModelEffectId = self:startFieldEffect({
      move = "fly_with_follower",
      loop = false,
      onFinished = markFlyModelComplete,
      anchorMode = "actor",
      actor = "follower",
      followActor = false,
    })
  end
  self._cutInReadyId = nil
  return id
end

-- Play one follower gesture: jump (a = repeats), grow_shrink, flash (a = step, b = period).
-- The cue stays blocking until the presentation reports it finished.
---@param gesture string
---@param a integer?
---@param b integer?
---@return integer request identity
function FieldMoveCue:startFollowerGesture(gesture, a, b)
  assert(GESTURES[gesture] == true, "unknown follower gesture " .. tostring(gesture))
  assert(a == nil or type(a) == "number" and a % 1 == 0, "gesture argument a must be an integer")
  assert(b == nil or type(b) == "number" and b % 1 == 0, "gesture argument b must be an integer")
  if self._context ~= nil and gesture == "flash" then
    local followingMon = self._context.followingMon
    if a == 0 or not followingMon:isPartnerVisible() then
      self._nextBlockingId = self._nextBlockingId + 1
      return self._nextBlockingId
    end
    assert(type(a) == "number" and a > 0, "follower flash step must be positive")
    assert(type(b) == "number" and b >= 0, "follower flash period must be non-negative")
  end
  if self._context ~= nil and gesture == "jump" and not self._context.followingMon:canJumpOnSpot() then
    self._nextBlockingId = self._nextBlockingId + 1
    return self._nextBlockingId
  end
  local actorId, anchor = actorAnchor(self._context, "follower")
  if self._context ~= nil then
    actorId = assert(actorId, "live follower cues require an actor identity")
    anchor = assert(anchor, "live follower cues require an actor anchor")
  end
  if self._context ~= nil and gesture == "jump" then
    assert(type(a) == "number" and a > 0, "jump gestures require a positive repeat count")
  end
  local id = startBlockingCue(self, {
    kind = "follower_gesture",
    gesture = gesture,
    a = a,
    b = b,
    actorId = actorId,
    anchor = anchor,
  })
  if self._context ~= nil and gesture == "jump" then
    self:_startFollowerJump(id, assert(a))
  elseif self._context ~= nil and gesture == "grow_shrink" then
    self._gestureTask = { kind = gesture, actorId = actorId, tick = 0, cueId = id }
  elseif self._context ~= nil and gesture == "flash" then
    self._gestureTask = {
      kind = gesture,
      actorId = actorId,
      step = a,
      period = b,
      delay = 0,
      blend = 0,
      phase = "fade_to_white",
      cueId = id,
    }
  end
  return id
end

function FieldMoveCue:_startFollowerJump(id, repeats)
  local request = assert(self._blockingRequest, "follower jump requires its blocking cue")
  assert(request.id == id, "follower jump retains its cue identity")
  local actorId, anchor = actorAnchor(self._context, "follower")
  local followerAnchor = assert(anchor, "a performing follower jump has a committed anchor")
  request.actorId = assert(actorId)
  request.anchor = anchor
  self._gestureTask = {
    kind = "jump",
    actorId = actorId,
    facing = followerAnchor.facing,
    repeats = repeats,
    completed = 0,
    cueId = id,
  }
  assert(self._context and self._context.followingMon):setMovementPaused(true)
  self._gesturePaused = true
end

-- Start effect kind 0..5. The presentation completes one request at a time
-- after its source animation finishes.
---@param effect integer
---@param onFinished fun()?
---@return integer request identity
function FieldMoveCue:startEffect(effect, onFinished)
  assert(
    type(effect) == "number" and effect % 1 == 0 and effect >= 0 and effect < #EFFECTS,
    "unknown field-move effect " .. tostring(effect)
  )
  assert(onFinished == nil or type(onFinished) == "function", "effect completion callback must be callable")
  local semantic = assert(EFFECTS[effect + 1])
  return self:_startNamedEffect(semantic.move, semantic.actor, onFinished, effect, "front")
end

-- Start a world traversal model through the same compiled presenter as
-- script-owned move effects. Water effects follow the live player anchor;
-- their owner cancels a loop when the traversal settles.
---@param request FieldMoveEffectRequest
---@return integer requestId
function FieldMoveCue:startFieldEffect(request)
  local move = request.move
  local loop = request.loop
  local onFinished = request.onFinished
  local rotationDegrees = request.rotationDegrees
  local anchorMode = request.anchorMode
  local rotationAxis = request.rotationAxis
  local anchorOffset = request.offset
  local actor = request.actor
  local followActor = request.followActor
  assert(type(move) == "string" and move ~= "", "world effect names its compiled model")
  assert(type(loop) == "boolean", "world effect states whether its clips loop")
  assert(type(onFinished) == "function", "world effect owns its completion callback")
  assert(rotationDegrees == nil or type(rotationDegrees) == "number", "field effect rotation is numeric")
  assert(
    anchorMode == nil or anchorMode == "actor" or anchorMode == "front",
    "field effect has a supported actor anchor"
  )
  assert(
    rotationAxis == nil or rotationAxis == "x" or rotationAxis == "y",
    "field effect rotation has a supported axis"
  )
  assert(anchorOffset == nil or type(anchorOffset) == "table", "field effect offset is a record")
  assert(actor == nil or actor == "player" or actor == "follower", "field effect names its actor")
  assert(followActor == nil or type(followActor) == "boolean", "field effect follow state is explicit")
  local id =
    self:_startNamedEffect(move, actor or "player", onFinished, nil, anchorMode or "actor", loop, followActor ~= false)
  if rotationDegrees ~= nil then
    local effectRequest = assert(self._pendingEffects[#self._pendingEffects]).request
    effectRequest.rotationDegrees = rotationDegrees
    effectRequest.rotationAxis = rotationAxis or "x"
  end
  if anchorOffset ~= nil then
    local effectRequest = assert(self._pendingEffects[#self._pendingEffects]).request
    effectRequest.anchorOffset = copyRecord(anchorOffset)
  end
  return id
end

function FieldMoveCue:_startNamedEffect(move, actor, onFinished, effect, anchorMode, loop, followActor)
  assert(type(move) == "string" and move ~= "", "field effect names its compiled move")
  assert(actor == "player" or actor == "follower", "field effect names its actor")
  assert(onFinished == nil or type(onFinished) == "function", "effect completion callback must be callable")
  local sound = EFFECT_SOUNDS[move]
  if sound ~= nil and self._audio ~= nil then
    assert(type(self._audio.play) == "function", "field audio owns field-move impact sounds")
    self._audio:play(sound)
  end
  self._nextEffectId = self._nextEffectId + 1
  local modelKey, frameCount
  if self._effectDefinitions ~= nil then
    modelKey = assert(self._effectDefinitions.modelByMove[move], "compiled field effect is missing " .. move)
    local descriptor
    for _, model in ipairs(self._effectDefinitions.models) do
      if model.key == modelKey then
        descriptor = model
        break
      end
    end
    local animations = assert(descriptor, "compiled field effect model is missing " .. modelKey).animations
    frameCount = 0
    for _, animation in ipairs(animations) do
      local clipFrameCount = assert(animation.frameCount, "field effect clip requires a frame count")
      frameCount = math.max(frameCount, clipFrameCount)
    end
    assert(frameCount > 0 or loop == true, "non-looping field effects need at least one animated clip")
  end
  local actorId, anchor = actorAnchor(self._context, actor)
  local cameraStrike
  if move == "headbutt" and self._context ~= nil then
    local camera = assert(self._context.cameraOf, "Headbutt requires the live camera reader")()
    local _, playerAnchor = actorAnchor(self._context, "player")
    local offset = assert(HEADBUTT_OFFSETS[assert(playerAnchor).facing], "Headbutt reads the player's cardinal facing")
    assert(camera.startHeadbuttStrike, "the live field camera owns Headbutt strikes")(camera, offset)
    cameraStrike = camera
  end
  self._pendingEffects[#self._pendingEffects + 1] = {
    id = self._nextEffectId,
    request = {
      id = self._nextEffectId,
      kind = "field_move_effect",
      effect = effect,
      move = move,
      actor = actor,
      actorId = actorId,
      anchor = anchor,
      modelKey = modelKey,
      frameCount = frameCount,
      sourceFrame = 0,
      initialFramePending = true,
      loop = loop == true,
      followActor = followActor == true,
    },
    onFinished = onFinished,
    cameraStrike = cameraStrike,
  }
  if anchorMode ~= nil then
    self._pendingEffects[#self._pendingEffects].request.anchorMode = anchorMode
  end
  return self._nextEffectId
end

-- Complete one effect after its presenter reports the source clip finished.
---@param id integer
function FieldMoveCue:finishEffect(id)
  for index, effect in ipairs(self._pendingEffects) do
    if effect.id == id then
      table.remove(self._pendingEffects, index)
      if effect.cameraStrike ~= nil then
        assert(effect.cameraStrike.endHeadbuttStrike)(effect.cameraStrike)
      end
      if effect.onFinished ~= nil then
        effect.onFinished()
      end
      return
    end
  end
  error("field-move effect completion does not own request " .. tostring(id), 0)
end

-- The live model presenter reports completion by request identity. The
-- callback remains queued until the next field source tick so script state
-- changes only from the fixed-update owner.
---@param id integer
---@return boolean whether the active effect accepted the completion
function FieldMoveCue:reportEffectCompletion(id)
  for _, effect in ipairs(self._pendingEffects) do
    if effect.id == id then
      effect.presentationComplete = true
      return true
    end
  end
  return false
end

---@param id integer
---@return boolean
function FieldMoveCue:isEffectPending(id)
  for _, effect in ipairs(self._pendingEffects) do
    if effect.id == id then
      return true
    end
  end
  return false
end

-- Retire a canceled effect without publishing its script result. The cue
-- owner calls this on map replacement or script cancellation.
---@param id integer
function FieldMoveCue:cancelEffect(id)
  for index, effect in ipairs(self._pendingEffects) do
    if effect.id == id then
      table.remove(self._pendingEffects, index)
      if effect.cameraStrike ~= nil then
        assert(effect.cameraStrike.endHeadbuttStrike)(effect.cameraStrike)
      end
      return
    end
  end
end

-- Move a live actor-following model from its source lead-in tile to the
-- actor origin when the owner crosses the first Rock Climb hop.
---@param id integer
---@param anchorMode string
function FieldMoveCue:setFieldEffectAnchorMode(id, anchorMode)
  assert(anchorMode == "actor" or anchorMode == "front", "field effect has a supported actor anchor")
  for _, effect in ipairs(self._pendingEffects) do
    if effect.id == id then
      effect.request.anchorMode = anchorMode
      return
    end
  end
  error("field-move effect anchor update does not own request " .. tostring(id), 0)
end

---@param id integer effect identity
---@param following boolean whether this effect follows its actor
function FieldMoveCue:setFieldEffectFollowing(id, following)
  assert(type(following) == "boolean", "field effect follow state is boolean")
  for _, effect in ipairs(self._pendingEffects) do
    if effect.id == id then
      effect.request.followActor = following
      if following then
        effect.request.actorId, effect.request.anchor = actorAnchor(self._context, effect.request.actor)
      else
        local actorId, anchor = actorAnchor(self._context, effect.request.actor)
        effect.request.actorId = actorId
        effect.request.anchor = assert(anchor)
        if effect.request.actor == "player" then
          effect.request.anchor.worldPosition = assert(self._context and self._context.player):renderPositionInto({}, 1)
        else
          local actors = assert(self._context and self._context.actors)
          effect.request.anchor.worldPosition = actors:getById(assert(actorId)):getWorldPosition()
        end
      end
      return
    end
  end
end

-- Cancel one task-owned blocking cue and its chained 3D effect without
-- publishing completion into the script result variable.
---@param id integer
---@return boolean whether this cue owned the active blocking presentation
function FieldMoveCue:cancelBlockingCue(id)
  if not self._blocking or self._blockingRequest.id ~= id then
    return false
  end
  if self._blockingEffectId ~= nil then
    self:cancelEffect(self._blockingEffectId)
  end
  if self._cutIn ~= nil and self._cutIn.id == id then
    if self._cutIn.flyModelEffectId ~= nil then
      self:cancelEffect(self._cutIn.flyModelEffectId)
    end
    if self._cutIn.playerHidden == true then
      assert(self._context and self._context.setPlayerVisible, "Fly cancellation requires live player visibility")(true)
      self._hiddenFlyPlayer = false
    end
    if self._cutIn.flyFadeLease ~= nil then
      local screenFade =
        assert(self._context and self._context.screenFade, "Fly cancellation requires its screen-fade owner")
      screenFade:clearIfCurrent(self._cutIn.flyFadeLease)
    end
    releaseFlyCameraZoom(self._cutIn)
    self._cutIn = nil
    self._cutInReadyId = nil
  end
  self:cancelCompletedFlyFade(id)
  local gesture = self._gestureTask
  if gesture ~= nil and gesture.cueId == id then
    releaseGesture(self, gesture)
    self._gestureTask = nil
  end
  self._blockingEffectId = nil
  self._blockingCompletion = nil
  self._blockingContinuation = nil
  return self:finishBlockingCue(id)
end

-- Cancellation drops only presentation callbacks owned by this cue service.
function FieldMoveCue:cancelAll()
  local gesture = self._gestureTask
  if gesture ~= nil then
    releaseGesture(self, gesture)
  elseif self._gesturePaused then
    assert(self._context and self._context.followingMon):setMovementPaused(false)
    self._gesturePaused = false
  end
  if self._cutIn ~= nil then
    self:cancelBlockingCue(self._cutIn.id)
  end
  self:restoreFlyPlayer()
  if self._completedFlyFade ~= nil then
    self:cancelCompletedFlyFade(self._completedFlyFade.id)
  end
  self._gestureTask = nil
  self._blocking = false
  self._blockingAge = 0
  self._cutIn = nil
  self._cutInReadyId = nil
  if self._landing ~= nil then
    self:cancelLanding()
  end
  self._blockingRequest = nil
  self._blockingCompletion = nil
  self._blockingContinuation = nil
  self._blockingEffectId = nil
  for _, effect in ipairs(self._pendingEffects) do
    if effect.cameraStrike ~= nil then
      assert(effect.cameraStrike.endHeadbuttStrike)(effect.cameraStrike)
    end
  end
  self._pendingEffects = {}
end

function FieldMoveCue:takeFlyFadeLease()
  local completed = self._completedFlyFade
  if completed == nil then
    return nil
  end
  self._completedFlyFade = nil
  return completed.lease
end

function FieldMoveCue:cancelCompletedFlyFade(id)
  local completed = self._completedFlyFade
  if completed == nil or completed.id ~= id then
    return false
  end
  local screenFade =
    assert(self._context and self._context.screenFade, "Fly cancellation requires its screen-fade owner")
  screenFade:clearIfCurrent(completed.lease)
  self._completedFlyFade = nil
  return true
end

-- The field scripts' emote mark and its renderer share the fixed source
-- tick. Other blocking cues complete through their actor or cut-in owner.
function FieldMoveCue:updateFixed()
  local effectCount = #self._pendingEffects
  for index = effectCount, 1, -1 do
    local effect = self._pendingEffects[index]
    if effect.cameraStrike ~= nil then
      assert(effect.cameraStrike.advanceHeadbuttStrike)(effect.cameraStrike)
    end
    if effect.presentationComplete then
      self:finishEffect(effect.id)
    elseif effect.request.loop then
      effect.request.sourceFrame = effect.request.sourceFrame + 1
    elseif effect.request.frameCount ~= nil then
      if effect.request.initialFramePending then
        effect.request.initialFramePending = false
      elseif effect.request.sourceFrame < effect.request.frameCount then
        effect.request.sourceFrame = effect.request.sourceFrame + 1
      end
    end
  end
  local request = self._blockingRequest
  if self._landing ~= nil then
    self:_updateLandingFixed()
  end
  if request == nil then
    return
  end
  if request.kind == "sweet_scent_wait" then
    local followingMon = assert(self._context and self._context.followingMon)
    if not followingMon:isMovementSettled() then
      return
    end
    local partySlot = assert(request.partySlot)
    local grass = assert(self._mons):partyMonHasType(partySlot, "grass")
    if grass then
      self._mons:cheerFollowerOfType("grass")
    end
    if followingMon:canJumpOnSpot() then
      request.kind = "follower_gesture"
      request.gesture = "jump"
      request.a = grass and 2 or 1
      self:_startFollowerJump(request.id, request.a)
      return
    end
    local continuation = self._blockingContinuation
    self._blockingContinuation = nil
    assert(continuation, "Sweet Scent wait owns its effect continuation")()
    return
  end
  if request.kind == "cut_in" then
    if self._cutInReadyId ~= request.id then
      return
    end
    self:_updateCutInFixed()
    return
  end
  if request.kind == "follower_gesture" then
    self:_updateGestureFixed()
    return
  elseif request.kind ~= "emote_mark" then
    return
  end
  self._blockingAge = self._blockingAge + 1
  if self._blockingAge >= MovementCalibration.EMOTE_TICKS then
    self:finishBlockingCue()
  end
end

-- Fly landing phases advance on the same source clock as the field task.
function FieldMoveCue:startLanding()
  assert(self._landing == nil, "Fly landings cannot overlap")
  assert(self._context and self._context.setPlayerVisible, "Fly landing requires live player visibility")(false)
  self._landing = {
    phase = "swoop",
    tick = 0,
    climbed = false,
    done = false,
    centerX = 128,
    centerY = 111,
    radius = 192,
    radiusSpeed = 32,
    angle = 45,
    x = 263,
    y = 247,
    scale = 2,
    scaleSpeed = 0.25,
    rotation = 350,
  }
end

function FieldMoveCue:_updateLandingFixed()
  local landing = assert(self._landing)
  landing.tick = landing.tick + 1
  if landing.phase == "swoop" then
    landing.radius = math.max(0, landing.radius - landing.radiusSpeed)
    if landing.radiusSpeed > 0.5 then
      landing.radiusSpeed = landing.radiusSpeed - 1.75
    end
    landing.radiusSpeed = math.max(1, landing.radiusSpeed)
    local angle = landing.angle
    landing.angle = math.min(90, landing.angle + 4)
    landing.scale = math.max(1, landing.scale - 0.25)
    landing.x = landing.centerX + math.cos(math.rad(45)) * landing.radius
    landing.y = landing.centerY + math.sin(math.rad(angle)) * landing.radius
    if landing.radius == 0 then
      landing.phase = "climb"
      landing.tick = 0
      landing.radiusSpeed = 1.5
      landing.angle = 128
      landing.scaleSpeed = 0.25
    end
  elseif landing.phase == "climb" then
    landing.radius = landing.radius + landing.radiusSpeed
    landing.radiusSpeed = math.min(16, landing.radiusSpeed + 1)
    landing.x = landing.centerX + math.cos(math.rad(landing.angle)) * landing.radius
    landing.y = landing.centerY - math.sin(math.rad(128)) * landing.radius
    landing.angle = math.min(160, landing.angle + 1)
    landing.rotation = landing.rotation + 2
    if landing.y <= -16 then
      landing.climbed = true
      landing.phase = "flyaway_delay"
      landing.tick = 0
    end
  elseif landing.phase == "flyaway_delay" then
    if landing.tick == 20 then
      landing.phase = "flyaway"
      landing.tick = 0
      landing.centerX = 136
      landing.centerY = 79
      landing.radius = 128
      landing.radiusSpeed = 2
      landing.angle = 315
      landing.scale = 1
      landing.scaleSpeed = 0.125
      landing.rotation = 0
      landing.x = landing.centerX
      landing.y = landing.centerY
    end
  elseif landing.phase == "flyaway" then
    landing.radius = math.max(0, landing.radius - landing.radiusSpeed)
    if landing.radiusSpeed < 16 then
      landing.radiusSpeed = landing.radiusSpeed + 2
    end
    local angle = landing.angle
    landing.angle = math.max(180, landing.angle - 4)
    landing.scale = math.max(0.25, landing.scale - landing.scaleSpeed)
    landing.rotation = math.min(60, landing.rotation + 6)
    landing.x = landing.centerX + math.cos(math.rad(315)) * landing.radius
    landing.y = landing.centerY + math.sin(math.rad(angle)) * landing.radius
    if landing.radius == 0 then
      landing.phase = "show_player"
      landing.tick = 0
    end
  else
    if landing.tick == 8 then
      assert(self._context and self._context.setPlayerVisible, "Fly landing requires live player visibility")(true)
      self._hiddenFlyPlayer = false
    elseif landing.tick == 10 then
      landing.trainerHidden = true
    elseif landing.tick > 15 then
      landing.done = true
      self._landing = nil
      return
    end
  end
end

function FieldMoveCue:landingClimbStarted()
  return self._landing ~= nil and self._landing.phase ~= "swoop"
end

function FieldMoveCue:landingDone()
  return self._landing == nil
end

---@return table<string, unknown>? current source Fly landing sprites and arc phase
function FieldMoveCue:landingPresentation()
  local landing = self._landing
  if landing == nil then
    return nil
  end
  return {
    phase = landing.phase,
    tick = landing.tick,
    x = landing.x,
    y = landing.y,
    scale = landing.scale,
    rotationDegrees = landing.rotation,
    showFlyer = landing.phase == "swoop" or landing.phase == "climb" or landing.phase == "flyaway",
    showTrainer = landing.trainerHidden ~= true,
    trainerSequence = (landing.phase == "swoop" or landing.phase == "climb") and 2
      or landing.phase == "flyaway" and 6
      or 1,
  }
end

function FieldMoveCue:cancelLanding()
  if self._landing == nil then
    return
  end
  assert(self._context and self._context.setPlayerVisible, "Fly landing cancellation requires live player visibility")(
    true
  )
  self._hiddenFlyPlayer = false
  self._landing = nil
end

-- FieldMoveCutIn_Step* advances once per field source tick. The window
-- geometry and mon slide use the source step speeds; the request remains
-- live through the 15/8 tick waits, exit slide, and window close.
local function startFlyCameraZoom(self, cutIn)
  local cameraOf = assert(self._context and self._context.cameraOf, "Fly camera zoom requires the live camera")
  cutIn.flyCameraZoom = FieldCameraZoom.new(cameraOf())
  cutIn.flyCameraZoom:set("by", -491520, 12)
  cutIn.flyCameraZoomStarted = true
end

local function advanceFlyCameraZoom(cutIn)
  local zoom = cutIn.flyCameraZoom
  if zoom == nil then
    return
  end
  zoom:step()
  if cutIn.flyCameraZoomBack and zoom:isDone() then
    zoom:release()
    cutIn.flyCameraZoom = nil
  end
end

local function returnFlyCameraZoom(cutIn)
  if cutIn.flyCameraZoom ~= nil then
    cutIn.flyCameraZoomBack = true
    cutIn.flyCameraZoom:set("back", 0, 12)
  end
end

function FieldMoveCue:_updateCutInFixed()
  local cutIn = assert(self._cutIn, "a blocking cut-in owns its source animation")
  cutIn.sourceTick = cutIn.sourceTick + 1
  local phase = cutIn.phase
  if phase == "open_width" then
    cutIn.left = math.max(0, cutIn.left - 64)
    if cutIn.left == 0 then
      cutIn.phase = "open_height"
      cutIn.speed = 2
    end
  elseif phase == "open_height" then
    cutIn.top = math.max(56, cutIn.top - cutIn.speed)
    cutIn.bottom = math.min(136, cutIn.bottom + cutIn.speed)
    cutIn.speed = math.min(32, cutIn.speed + 2)
    if cutIn.top == 56 and cutIn.bottom == 136 then
      cutIn.phase = "wait_before_mon"
      cutIn.tick = 0
    end
  elseif phase == "wait_before_mon" then
    cutIn.tick = cutIn.tick + 1
    if cutIn.tick == 15 then
      cutIn.phase = "mon_slide_in"
      cutIn.monSpeed = -64
    end
  elseif phase == "mon_slide_in" then
    cutIn.monX = cutIn.monX + cutIn.monSpeed
    if cutIn.monX <= 160 then
      cutIn.monX = 192
      cutIn.phase = "mon_slow_down"
    end
  elseif phase == "mon_slow_down" then
    cutIn.monSpeed = cutIn.monSpeed / 2
    if cutIn.monSpeed > -2 then
      cutIn.monSpeed = -2
      if cutIn.variant ~= "fly_with_follower" and self._audio ~= nil then
        local mons = assert(self._mons, "a presented move cut-in requires the selected party mon")
        assert(type(self._audio.playCry) == "function", "field audio owns move cut-in cries")
        local request = assert(self._blockingRequest, "the live cut-in carries its party request")
        self._audio:playCry(mons:partyMonSpecies(assert(request.partySlot)), 0, assert(request.mon).form)
      end
      cutIn.phase = "wait_before_exit"
      cutIn.tick = 0
    end
    cutIn.monX = cutIn.monX + cutIn.monSpeed
  elseif phase == "wait_before_exit" then
    cutIn.tick = cutIn.tick + 1
    if cutIn.tick == 8 then
      cutIn.phase = "mon_slide_out"
      cutIn.monSpeed = -1
    end
  elseif phase == "mon_slide_out" then
    cutIn.monSpeed = math.max(-64, cutIn.monSpeed * 2)
    cutIn.monX = cutIn.monX + cutIn.monSpeed
    if cutIn.monX <= -40 then
      if cutIn.variant == "fly" then
        cutIn.phase = "fly_takeoff"
        cutIn.tick = 0
        cutIn.flyer = {
          originX = 128,
          originY = 88,
          x = 128,
          y = 88,
          distance = 0,
          speed = 2,
          angle = 180,
          scale = 0.25,
          rotation = 60,
          status = 0,
        }
        assert(self._context and self._context.setPlayerVisible, "Fly take-off requires live player visibility")(false)
        cutIn.playerHidden = true
        self._hiddenFlyPlayer = true
      else
        cutIn.phase = "close_window"
        cutIn.speed = 1
      end
    end
  elseif phase == "fly_follower_model" then
    if cutIn.flyModelComplete == true then
      cutIn.phase = "fly_follower_wait"
      cutIn.tick = 0
    end
  elseif phase == "fly_follower_wait" then
    cutIn.tick = cutIn.tick + 1
    if cutIn.tick == 20 then
      cutIn.phase = "fly_follower_departure"
      cutIn.tick = 0
      cutIn.flyTick = 0
      cutIn.flyer = {
        originX = 128,
        originY = 104,
        x = 128 + math.cos(math.rad(315)) * 192,
        y = 104 + math.sin(math.rad(225)) * 192,
        distance = 192,
        speed = 32,
        angle = 225,
        scale = 1.25,
        rotation = 315,
        status = 1,
      }
      cutIn.flyerStage = "swoop"
      cutIn.trainerY = cutIn.trainerY or 84
    end
  elseif phase == "fly_takeoff" then
    local flyer = assert(cutIn.flyer)
    flyer.distance = flyer.distance + flyer.speed
    if flyer.speed < 16 then
      flyer.speed = flyer.speed + 4
    end
    flyer.x = flyer.originX + math.cos(math.rad(315)) * flyer.distance
    flyer.y = flyer.originY + math.sin(math.rad(flyer.angle)) * flyer.distance
    flyer.angle = math.min(270, flyer.angle + 4)
    flyer.scale = math.min(1, flyer.scale + 0.125)
    flyer.rotation = math.max(0, flyer.rotation - 6)
    cutIn.flyTick = cutIn.flyTick + 1
    if flyer.y < -64 then
      flyer.status = 2
      cutIn.phase = "fly_wait_before_pickup"
      cutIn.tick = 0
      cutIn.trainerSequence = 1
    end
  elseif phase == "fly_wait_before_pickup" then
    cutIn.tick = cutIn.tick + 1
    if cutIn.tick == 20 then
      cutIn.phase = "fly_departure"
      cutIn.tick = 0
      cutIn.flyTick = 0
      cutIn.flyer.originX = 128
      cutIn.flyer.originY = 104
      cutIn.flyer.x = 128 + math.cos(math.rad(315)) * 192
      cutIn.flyer.y = 104 + math.sin(math.rad(225)) * 192
      cutIn.flyer.distance = 192
      cutIn.flyer.speed = 32
      cutIn.flyer.angle = 225
      cutIn.flyer.scale = 1.25
      cutIn.flyer.rotation = 315
      cutIn.flyer.status = 1
      cutIn.flyerStage = "swoop"
    end
  elseif phase == "fly_follower_departure" then
    local flyer = assert(cutIn.flyer)
    if cutIn.flyCameraZoomStarted ~= true then
      startFlyCameraZoom(self, cutIn)
    end
    advanceFlyCameraZoom(cutIn)
    cutIn.flyTick = cutIn.flyTick + 1
    if cutIn.flyerStage == "swoop" then
      if cutIn.flyTick >= 12 and cutIn.flyTick < 24 then
        cutIn.trainerY = 84 + TRAINER_JUMP_OFFSETS[cutIn.flyTick - 11]
      end
      flyer.distance = math.max(0, flyer.distance - flyer.speed)
      flyer.speed = math.max(1, flyer.speed - 1.5)
      flyer.x = flyer.originX + math.cos(math.rad(315)) * flyer.distance
      flyer.y = flyer.originY + math.sin(math.rad(flyer.angle)) * flyer.distance
      flyer.angle = math.min(270, flyer.angle + 4)
      flyer.scale = math.min(1.5, flyer.scale + 1 / 16)
      flyer.rotation = math.min(360, flyer.rotation + 8)
      cutIn.trainerScale = math.min(1.25, (cutIn.trainerScale or 1) + 1 / 32)
      if flyer.distance == 0 then
        flyer.status = 3
        cutIn.flyerStage = "flyaway"
        cutIn.trainerSequence = 3
        cutIn.trainerOffsetY = cutIn.trainerY - flyer.y
        returnFlyCameraZoom(cutIn)
        if cutIn.playerHidden ~= true then
          assert(self._context and self._context.setPlayerVisible, "Fly pickup requires live player visibility")(false)
          cutIn.playerHidden = true
          self._hiddenFlyPlayer = true
        end
        if self._audio ~= nil then
          self._audio:play("SEQ_SE_DP_FW019")
        end
        flyer.distance = 0
        flyer.speed = 0.5
        flyer.angle = 128
        flyer.originX, flyer.originY = flyer.x, flyer.y
      end
    elseif cutIn.flyerStage == "flyaway" then
      flyer.distance = flyer.distance + flyer.speed
      flyer.speed = math.min(16, flyer.speed + 1)
      flyer.x = flyer.originX + math.cos(math.rad(flyer.angle)) * flyer.distance
      flyer.y = flyer.originY + math.sin(math.rad(128)) * flyer.distance
      flyer.angle = math.min(135, flyer.angle + 1)
      flyer.scale = math.min(2, flyer.scale + 1 / 16)
      cutIn.trainerOffsetY = cutIn.trainerOffsetY - 1
      cutIn.trainerX = flyer.x
      cutIn.trainerY = flyer.y + assert(cutIn.trainerOffsetY)
      cutIn.trainerScale = math.min(2, (cutIn.trainerScale or 1.25) + 1 / 16)
      if flyer.y >= 230 then
        flyer.status = 2
        cutIn.phase = "finish"
      end
    end
  elseif phase == "fly_departure" then
    local flyer = assert(cutIn.flyer)
    if cutIn.flyCameraZoomStarted ~= true then
      startFlyCameraZoom(self, cutIn)
    end
    advanceFlyCameraZoom(cutIn)
    cutIn.flyTick = cutIn.flyTick + 1
    if cutIn.flyerStage == "swoop" then
      flyer.distance = math.max(0, flyer.distance - flyer.speed)
      if flyer.speed > 0.5 then
        flyer.speed = math.max(1, flyer.speed - 1.5)
      end
      flyer.x = flyer.originX + math.cos(math.rad(315)) * flyer.distance
      flyer.y = flyer.originY + math.sin(math.rad(flyer.angle)) * flyer.distance
      flyer.angle = math.min(270, flyer.angle + 4)
      flyer.scale = math.min(1.5, flyer.scale + 1 / 16)
      cutIn.trainerScale = math.min(1.25, (cutIn.trainerScale or 1) + 1 / 32)
      flyer.rotation = math.min(360, flyer.rotation + 8)
      if cutIn.flyTick >= 12 and cutIn.flyTick < 24 then
        cutIn.trainerY = 96 + TRAINER_JUMP_OFFSETS[cutIn.flyTick - 11]
      end
      if flyer.distance == 0 then
        flyer.status = 3
        cutIn.flyerStage = "flyaway"
        cutIn.trainerSequence = 3
        cutIn.trainerOffsetY = (cutIn.trainerY or 100) - flyer.y
        returnFlyCameraZoom(cutIn)
        if cutIn.playerHidden ~= true then
          assert(self._context and self._context.setPlayerVisible, "Fly pickup requires live player visibility")(false)
          cutIn.playerHidden = true
          self._hiddenFlyPlayer = true
        end
        cutIn.windowClosing = true
        cutIn.speed = 0.5
        flyer.distance = 0
        flyer.speed = 0.5
        flyer.angle = 128
        flyer.scaleSpeed = 1 / 16
        if self._audio ~= nil then
          self._audio:play("SEQ_SE_DP_FW019")
        end
      end
    elseif cutIn.flyerStage == "flyaway" then
      flyer.distance = flyer.distance + flyer.speed
      flyer.speed = math.min(16, flyer.speed + 1)
      flyer.x = flyer.originX + math.cos(math.rad(flyer.angle)) * flyer.distance
      flyer.y = flyer.originY + math.sin(math.rad(128)) * flyer.distance
      flyer.angle = math.min(135, flyer.angle + 1)
      flyer.scale = math.min(2, flyer.scale + flyer.scaleSpeed)
      cutIn.trainerOffsetY = cutIn.trainerOffsetY - 1
      cutIn.trainerX = flyer.x
      cutIn.trainerY = flyer.y + cutIn.trainerOffsetY
      cutIn.trainerScale = math.min(2, (cutIn.trainerScale or 1.25) + 1 / 16)
      if flyer.y >= 230 then
        flyer.status = 2
      end
    end
    if cutIn.windowClosing and cutIn.top < 95 and cutIn.bottom > 97 then
      cutIn.top = math.min(95, cutIn.top + cutIn.speed)
      cutIn.bottom = math.max(97, cutIn.bottom - cutIn.speed)
      cutIn.speed = math.min(16, cutIn.speed + 0.5)
    end
    if flyer.status == 2 and cutIn.top == 95 and cutIn.bottom == 97 then
      local screenFade =
        assert(self._context and self._context.screenFade, "ordinary Fly fade requires its screen owner")
      cutIn.flyFadeLease = screenFade:startFade({
        direction = "out",
        color = "white",
        duration = 6,
        speed = 1,
        screenScope = "main",
      })
      cutIn.phase = "fly_fade"
    end
  elseif phase == "fly_fade" then
    if assert(self._context and self._context.screenFade, "ordinary Fly fade requires its screen owner"):fadeDone() then
      cutIn.phase = "finish"
    end
  elseif phase == "close_window" then
    cutIn.top = math.min(95, cutIn.top + cutIn.speed)
    cutIn.bottom = math.max(97, cutIn.bottom - cutIn.speed)
    cutIn.speed = math.min(16, cutIn.speed + 4)
    if cutIn.top == 95 and cutIn.bottom == 97 then
      cutIn.phase = "finish"
    end
  elseif phase == "finish" then
    releaseFlyCameraZoom(cutIn)
    if cutIn.flyFadeLease ~= nil then
      assert(self._completedFlyFade == nil, "Fly cover handoff has one completed lease")
      self._completedFlyFade = { id = cutIn.id, lease = cutIn.flyFadeLease }
      cutIn.flyFadeLease = nil
    end
    self._cutIn = nil
    self._cutInReadyId = nil
    self:finishBlockingCue(cutIn.id)
  else
    error("unknown field-move cut-in phase " .. tostring(phase), 0)
  end
end

local function cutInPresentation(self)
  local cutIn = self._cutIn
  local request = self._blockingRequest
  if cutIn == nil or request == nil or request.kind ~= "cut_in" then
    return nil
  end
  return {
    id = cutIn.id,
    variant = cutIn.variant,
    mon = request.mon,
    left = cutIn.left,
    top = cutIn.top,
    bottom = cutIn.bottom,
    monX = cutIn.monX,
    phase = cutIn.phase,
    playerGender = cutIn.playerGender,
    trainerSequence = cutIn.trainerSequence,
    trainerTick = cutIn.phase:match("^fly_") and cutIn.flyTick or cutIn.sourceTick,
    scrollTick = cutIn.sourceTick,
    flyTick = cutIn.flyTick,
    showFlySprites = cutIn.variant == "fly" and cutIn.phase:match("^fly_") ~= nil and cutIn.phase ~= "fly_fade"
      or cutIn.variant == "fly_with_follower" and cutIn.flyer ~= nil,
    flyObjectsOutsideWindow = cutIn.variant == "fly"
      and (cutIn.phase == "fly_takeoff" or cutIn.phase == "fly_wait_before_pickup" or cutIn.phase == "fly_departure"),
    trainerX = cutIn.trainerX or 128,
    trainerY = cutIn.trainerY or (cutIn.variant == "fly_with_follower" and 84 or 96),
    trainerScale = cutIn.trainerScale,
    flyerX = cutIn.flyer and cutIn.flyer.x or nil,
    flyerY = cutIn.flyer and cutIn.flyer.y or nil,
    flyerScale = cutIn.flyer and cutIn.flyer.scale or nil,
    flyerRotation = cutIn.flyer and cutIn.flyer.rotation or 0,
  }
end

---@return table<string, unknown>? pending cut-in request to prepare
function FieldMoveCue:cutInAdmissionRequest()
  if self._cutInReadyId ~= nil then
    return nil
  end
  return cutInPresentation(self)
end

---@return table<string, unknown>? admitted drawable cut-in
function FieldMoveCue:cutInPresentation()
  local presentation = cutInPresentation(self)
  if presentation == nil or self._cutInReadyId ~= presentation.id then
    return nil
  end
  return presentation
end

-- The shared answer while no effect is pending: borrowed and read-only.
local NO_PRESENTATIONS = {}

---@return table[] live source-frame presentation snapshots; the empty list is shared and read-only
function FieldMoveCue:effectPresentations()
  if #self._pendingEffects == 0 then
    return NO_PRESENTATIONS
  end
  local requests = {}
  for index, effect in ipairs(self._pendingEffects) do
    local request = effect.request
    if request.modelKey ~= nil then
      if request.followActor then
        local actorId, anchor = actorAnchor(self._context, request.actor)
        request.actorId = actorId
        request.anchor = anchor
        if request.actor == "player" then
          local player = assert(self._context.player, "a following world effect requires the live player")
          anchor.worldPosition = player:renderPositionInto({}, 1)
        end
      end
      requests[index] = {
        id = request.id,
        effect = request.effect,
        move = request.move,
        actor = request.actor,
        actorId = request.actorId,
        anchor = request.anchor and copyRecord(request.anchor) or nil,
        modelKey = request.modelKey,
        anchorMode = request.anchorMode,
        anchorOffset = request.anchorOffset and copyRecord(request.anchorOffset) or nil,
        frameCount = request.frameCount,
        sourceFrame = request.sourceFrame,
        loop = request.loop,
        rotationDegrees = request.rotationDegrees,
        rotationAxis = request.rotationAxis,
      }
    end
  end
  return requests
end

function FieldMoveCue:_updateGestureFixed()
  local task = assert(self._gestureTask, "follower gesture request has no lifecycle owner")
  local actors = assert(self._context and self._context.actors, "follower gesture requires the actor manager")
  if task.kind == "grow_shrink" then
    task.tick = task.tick + 1
    local tick = task.tick
    if tick == 31 then
      actors:clearBillboardPresentationScale(task.actorId)
      self._gestureTask = nil
      self:finishBlockingCue()
      return
    end
    local scale = tick <= 10 and 1 + tick * 0.05 or tick <= 20 and 1.5 or 1.5 - (tick - 20) * 0.05
    actors:setBillboardPresentationScale(task.actorId, scale)
    if tick == 30 then
      actors:clearBillboardPresentationScale(task.actorId)
    end
    return
  elseif task.kind == "flash" then
    if task.phase == "end" then
      actors:clearPresentationPaletteFade(task.actorId)
      self._gestureTask = nil
      self:finishBlockingCue()
      return
    end
    if task.delay > 0 then
      task.delay = task.delay - 1
      return
    end
    if task.phase == "fade_to_white" then
      task.blend = math.min(16, task.blend + task.step)
      if task.blend == 16 then
        task.phase = "fade_back"
      end
    else
      task.blend = math.max(0, task.blend - task.step)
      if task.blend == 0 then
        task.phase = "end"
      end
    end
    actors:setPresentationPaletteFade(task.actorId, task.blend)
    task.delay = task.period
    return
  end

  local action = task.action
  if action == nil then
    if task.completed >= task.repeats * 2 then
      self._gestureTask = nil
      self._context.followingMon:setMovementPaused(false)
      self._gesturePaused = false
      local continuation = self._blockingContinuation
      self._blockingContinuation = nil
      if continuation ~= nil then
        continuation()
      else
        self:finishBlockingCue()
      end
      return
    end
    local descriptor = task.completed % 2 == 0
        and { action = "jump", direction = task.facing, distance = "zero", speed = "fast" }
      or { action = "delay", ticks = 4 }
    actors:beginScriptedAction(task.actorId, descriptor)
    task.action = { progress = 0, duration = MovementCalibration.actionTicks(descriptor) }
    action = task.action
  end
  action.progress = action.progress + 1
  actors:advanceScriptedAction(task.actorId, action.progress, action.duration)
  if action.progress == action.duration then
    actors:commitScriptedAction(task.actorId)
    task.action = nil
    task.completed = task.completed + 1
    if task.completed >= task.repeats * 2 then
      self._gestureTask = nil
      self._context.followingMon:setMovementPaused(false)
      self._gesturePaused = false
      local continuation = self._blockingContinuation
      self._blockingContinuation = nil
      if continuation ~= nil then
        continuation()
      else
        self:finishBlockingCue()
      end
    end
  end
end

---@return { actorId: string, anchor: table<string, unknown>, kind: string, tick: integer }?
function FieldMoveCue:emotePresentation()
  local request = self._blockingRequest
  if request == nil or request.kind ~= "emote_mark" then
    return nil
  end
  return {
    actorId = assert(request.actorId, "emote cue requires its actor identity"),
    anchor = copyRecord(assert(request.anchor, "emote cue requires its world anchor")),
    kind = "exclamation",
    tick = self._blockingAge,
  }
end

---@return table[] copied requests without completion callbacks
function FieldMoveCue:effectRequests()
  local requests = {}
  for index, effect in ipairs(self._pendingEffects) do
    local request = effect.request
    requests[index] = {
      id = request.id,
      kind = request.kind,
      effect = request.effect,
      move = request.move,
      actor = request.actor,
      actorId = request.actorId,
      anchor = request.anchor and copyRecord(request.anchor) or nil,
    }
  end
  return requests
end

---@return table<string, unknown>? the active blocking presentation request
function FieldMoveCue:blockingRequest()
  local request = self._blockingRequest
  if request == nil then
    return nil
  end
  local copy = {}
  for key, value in pairs(request) do
    copy[key] = type(value) == "table" and copyRecord(value) or value
  end
  return copy
end

-- Play the emote mark over the move user: the follower when it used the
-- move, else the player. The cue stays blocking until the presentation
-- reports it finished.
---@param onFollower boolean
---@param onFinished fun()?
---@return integer request identity
function FieldMoveCue:startEmoteMark(onFollower, onFinished)
  assert(type(onFollower) == "boolean", "the emote mark names its subject")
  local subject = onFollower and "follower" or "player"
  local actorId, anchor = actorAnchor(self._context, subject)
  return startBlockingCue(
    self,
    { kind = "emote_mark", subject = subject, actorId = actorId, anchor = anchor },
    onFinished
  )
end

-- ScrCmd_FollowMonAddMood: the follower's mood moves by a signed amount,
-- clamped by the mon service.
---@param amount integer
function FieldMoveCue:addFollowerMood(amount)
  assert(type(amount) == "number" and amount % 1 == 0, "follower mood amount must be an integer")
  assert(self._mons, "follower mood requires the mon service"):addFollowerMood(amount)
end

-- Report a started blocking cue finished. Idempotent: stands in for the
-- presentation, which calls this once its animation reports done.
---@param id integer? presenter-owned blocking request identity
---@return boolean whether the current cue was completed
function FieldMoveCue:finishBlockingCue(id)
  if not self._blocking then
    return false
  end
  if id ~= nil and self._blockingRequest.id ~= id then
    return false
  end
  local gesture = self._gestureTask
  if gesture ~= nil then
    releaseGesture(self, gesture)
  elseif self._gesturePaused then
    assert(self._context and self._context.followingMon):setMovementPaused(false)
    self._gesturePaused = false
  end
  self._blocking = false
  self._blockingAge = 0
  self._blockingRequest = nil
  self._gestureTask = nil
  local onFinished = self._blockingCompletion
  self._blockingCompletion = nil
  self._blockingContinuation = nil
  self._blockingEffectId = nil
  if onFinished then
    onFinished()
  end
  return true
end

---@return boolean
---@param id integer? request identity to observe
function FieldMoveCue:isBlockingCueFinished(id)
  if id ~= nil then
    local request = self._blockingRequest
    return request == nil or request.id ~= id
  end
  return not self._blocking
end

return FieldMoveCue
