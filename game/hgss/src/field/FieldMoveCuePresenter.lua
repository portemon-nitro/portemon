-- Borrowed field-move presentation port over the live cue service.

local FieldMoveCuePresenter = {}

---@class FieldMoveCuePresentationPort
---@field startCutIn fun(self: FieldMoveCuePresentationPort, slot: integer, variant: string?): integer
---@field isBlockingCueFinished fun(self: FieldMoveCuePresentationPort, id: integer): boolean
---@field admitCutIn fun(self: FieldMoveCuePresentationPort, id: integer)
---@field cancelBlockingCue fun(self: FieldMoveCuePresentationPort, id: integer): boolean
---@field takeFlyFadeLease fun(self: FieldMoveCuePresentationPort): integer?
---@field cancelCompletedFlyFade fun(self: FieldMoveCuePresentationPort, id: integer): boolean
---@field restoreFlyPlayer fun(self: FieldMoveCuePresentationPort)
---@field startFieldEffect fun(self: FieldMoveCuePresentationPort, request: table<string, unknown>): integer
---@field setFieldEffectAnchorMode fun(self: FieldMoveCuePresentationPort, id: integer, anchorMode: string)
---@field setFieldEffectFollowing fun(self: FieldMoveCuePresentationPort, id: integer, following: boolean)
---@field cancelEffect fun(self: FieldMoveCuePresentationPort, id: integer)
---@field startFollowerGesture fun(self: FieldMoveCuePresentationPort, gesture: string, a: integer?, b: integer?): integer
---@field startLanding fun(self: FieldMoveCuePresentationPort)
---@field landingClimbStarted fun(self: FieldMoveCuePresentationPort): boolean
---@field landingDone fun(self: FieldMoveCuePresentationPort): boolean
---@field cancelLanding fun(self: FieldMoveCuePresentationPort)

---@param runtime { scripts?: { fieldMoveCue?: FieldMoveCuePresentationPort } }
---@param admitCutIn? fun(cue: FieldMoveCuePresentationPort, id: integer)
---@return table<string, function>
function FieldMoveCuePresenter.new(runtime, admitCutIn)
  local cutInRequestId
  local completedCutInRequestId
  local cutInCanTransferFlyFade = false
  local followerFlashRequestId
  local followerJumpRequestId
  local presenter = {}

  ---@return FieldMoveCuePresentationPort
  local function cue()
    return assert(runtime.scripts and runtime.scripts.fieldMoveCue, "field moves require the live cue owner")
  end

  function presenter:startCutIn(request)
    assert(cutInRequestId == nil, "field move cut-ins cannot overlap")
    assert(completedCutInRequestId == nil, "the completed Fly cover must be transferred or canceled")
    cutInRequestId = cue():startCutIn(assert(request.slot, "cut-ins identify the selected party slot"), request.variant)
    cutInCanTransferFlyFade = request.variant == "fly" or request.variant == "fly_with_follower"
    if admitCutIn ~= nil then
      admitCutIn(cue(), cutInRequestId)
    end
  end

  function presenter:cutInDone()
    local id = assert(cutInRequestId, "cut-in completion requires an active request")
    local done = cue():isBlockingCueFinished(id)
    if done then
      cutInRequestId = nil
      if cutInCanTransferFlyFade then
        completedCutInRequestId = id
      end
      cutInCanTransferFlyFade = false
    end
    return done
  end

  function presenter:cancelCutIn()
    if cutInRequestId ~= nil then
      cue():cancelBlockingCue(cutInRequestId)
      cutInRequestId = nil
    end
    if completedCutInRequestId ~= nil then
      cue():cancelCompletedFlyFade(completedCutInRequestId)
      completedCutInRequestId = nil
    end
  end

  function presenter:takeFlyFadeLease()
    local lease = cue():takeFlyFadeLease()
    completedCutInRequestId = nil
    return lease
  end

  function presenter:restoreFlyPlayer()
    cue():restoreFlyPlayer()
  end

  function presenter:startFieldEffect(request)
    return cue():startFieldEffect(request)
  end

  function presenter:setFieldEffectAnchorMode(id, anchorMode)
    cue():setFieldEffectAnchorMode(id, anchorMode)
  end

  function presenter:setFieldEffectFollowing(id, following)
    cue():setFieldEffectFollowing(id, following)
  end

  function presenter:cancelFieldEffect(id)
    cue():cancelEffect(id)
  end

  function presenter:startFollowerFlash()
    assert(followerFlashRequestId == nil, "Teleport follower flashes cannot overlap")
    followerFlashRequestId = cue():startFollowerGesture("flash", 2, 1)
  end

  function presenter:followerFlashDone()
    local id = assert(followerFlashRequestId, "Teleport flash completion requires an active request")
    local done = cue():isBlockingCueFinished(id)
    if done then
      followerFlashRequestId = nil
    end
    return done
  end

  function presenter:cancelFollowerFlash()
    if followerFlashRequestId ~= nil then
      cue():cancelBlockingCue(followerFlashRequestId)
      followerFlashRequestId = nil
    end
  end

  function presenter:startFollowerJump(repeats)
    assert(followerJumpRequestId == nil, "Surf follower jumps cannot overlap")
    followerJumpRequestId = cue():startFollowerGesture("jump", repeats)
  end

  function presenter:followerJumpDone()
    local id = assert(followerJumpRequestId, "Surf jump completion requires an active request")
    local done = cue():isBlockingCueFinished(id)
    if done then
      followerJumpRequestId = nil
    end
    return done
  end

  function presenter:cancelFollowerJump()
    if followerJumpRequestId ~= nil then
      cue():cancelBlockingCue(followerJumpRequestId)
      followerJumpRequestId = nil
    end
  end

  function presenter:startLanding()
    cue():startLanding()
  end

  function presenter:landingClimbStarted()
    return cue():landingClimbStarted()
  end

  function presenter:landingDone()
    return cue():landingDone()
  end

  function presenter:cancelLanding()
    cue():cancelLanding()
  end

  return presenter
end

return FieldMoveCuePresenter
